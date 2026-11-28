#!/usr/bin/env bash
set -euo pipefail

# Tests for ci-deploy.sh forced command script.
# Tests validation logic by sourcing the script with mock docker/curl/logger/chown.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/ci-deploy.sh"

PASS=0
FAIL=0
TOTAL=0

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

# #10136: resolve_inngest_link writes /mnt/data/inngest-link/inngest-ca.pem and inngest-link.env (mkdir -p first). /mnt/data is
# absent on the runner, so every deploy subshell (they inherit this export) writes under a scratch dir instead, in a
# subdirectory that does NOT exist yet so the resolver's own mkdir -p is on the path of every deploy test.
INNGEST_LINK_TEST_DIR="$(mktemp -d)"
export INNGEST_LINK_DIR="$INNGEST_LINK_TEST_DIR/inngest-link"

# #10934: the unified curl mock answers the https self-gate (`*8443/health*`) from the SAME measured profile table and `-w` printer the
# resolver suite uses (test-fixtures/curl-w-profiles.sh), selected by MOCK_IL_SELFGATE_PROFILE (default ok200). An unknown profile or
# write-out variable exits 99 and drops the sentinel; a closing row asserts it was never dropped. The scratch dir is the one above
# (removed by the EXIT trap below): no new mktemp.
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
# The footer removes this on the normal path, ~5100 lines below; the trap covers every `set -e`
# abort in between, so a failing run cannot leak the file into the shared /tmp tmpfs (#6734).
# #10453 review (A11): the canary probe scratch files (ci-deploy.sh CANARY_PROBE_TMPDIR) and the SDK Bash smoke ledger default to
# fixed paths (/tmp/canary-*, /mnt/data/...). Sibling runs of this suite, or a deploy next to one, then read each other's
# files, which is what made the canary-health rows flake under load. Every deploy this suite runs gets a private dir; rows that
# need their own ledger re-export SDK_BASH_SMOKE_STATE_FILE after this.
CANARY_PROBE_TMPDIR="$(mktemp -d)"   # split from export so SC2155 doesn't mask mktemp's rc
export CANARY_PROBE_TMPDIR
SDK_BASH_SMOKE_STATE_FILE="$CANARY_PROBE_TMPDIR/sdk-bash-smoke.json"
export SDK_BASH_SMOKE_STATE_FILE
trap 'rm -f "$MOCK_SLEEP_CAP_MARKER"; rm -rf "$INNGEST_LINK_TEST_DIR" "${CANARY_PROBE_TMPDIR:?}"' EXIT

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
  yes "$pad_line" | head -n 40000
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
        _cs_san="https://github.com/jikig-ai/soleur/.github/workflows/reusable-release.yml@${MOCK_COSIGN_SAN_REF:-refs/heads/main}"
        if [[ -n "$_cs_re" ]] && ! [[ "$_cs_san" =~ $_cs_re ]]; then
          echo "Error: none of the expected identities matched what was in the certificate" >&2; exit 1
        fi
        if [[ -n "$_cs_ref" && "$_cs_ref" != "${MOCK_COSIGN_WF_REF:-refs/heads/main}" ]]; then
          echo "Error: expected GitHub Workflow Ref not found in certificate" >&2; exit 1
        fi
        if [[ -n "$_cs_repo" && "$_cs_repo" != "${MOCK_COSIGN_WF_REPO:-jikig-ai/soleur}" ]]; then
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
        echo "ghcr.io/jikig-ai/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
        [[ "${MOCK_ZOT_CONFIGURED:-}" == "1" ]] && \
          echo "10.0.1.30:5000/jikig-ai/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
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
  *":9000/hooks/deploy-peer"*)
    # #8743: the fan-out POST target. 202 = the peer ACCEPTED the trigger (the
    # contract fan_out_to_peers reads). MOCK_CURL_DEPLOY_PEER_CODE overrides for
    # the degraded arm (e.g. 500 → ok_peer_fanout_degraded).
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
  create_mock_seq "$mock_dir"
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

echo "=== ci-deploy.sh tests ==="
echo ""

echo "--- Happy path ---"
assert_exit "web-platform deploy succeeds" 0 \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# PR-F follow-up (#3960): inngest component branch.
#
# The inngest branch in ci-deploy.sh now extracts the script + ENV vars from
# the OCI image and runs the script on the HOST (not in a container), because
# the Alpine base image lacks `systemctl`. The branch routes through:
#   docker pull → docker create → docker cp → docker inspect → docker rm → sudo
# Each of these is exercised below.
#
# Image mismatch: an attacker-style image suffix injection should be rejected.
assert_exit_contains "inngest: wrong image rejected" 1 "invalid image" \
  "deploy inngest ghcr.io/attacker/soleur-inngest-bootstrap v1.0.0"

# Branch routing in trace mode: verify the inngest branch actually invokes
# `docker pull` (the first observable docker call). Default mode exits 0
# unconditionally; trace mode emits DOCKER_TRACE:<subcmd> markers we can
# assert against. The branch routes pull → create → cp → inspect → rm → sudo,
# but the mock docker's trace output for `inspect` doesn't contain the ENV
# vars the script greps for (INNGEST_CLI_VERSION, INNGEST_CLI_SHA256), so
# the branch exits with "inngest_image_env_missing" after `cp`. The pull
# marker is reliable; a deeper test would need a richer docker-inspect mock.
assert_inngest_docker_trace() {
  local description="$1"
  local cmd="deploy inngest ghcr.io/jikig-ai/soleur-inngest-bootstrap v1.0.0"
  TOTAL=$((TOTAL + 1))

  local output
  output=$(
    export MOCK_DOCKER_MODE="trace"
    export SSH_ORIGINAL_COMMAND="$cmd"
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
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
    export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    # #8077 D3: the default mock unit is quiesced (inactive+disabled) and the deploy arm refuses
    # it before the pull — arm an enabled unit so this row still exercises the pull routing.
    export MOCK_SYSTEMCTL_ENABLED_STATE=enabled
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" 2>&1 || true
  )

  # The inngest branch's first observable docker call is `pull`. If we see
  # the trace marker, the branch routed correctly.
  if printf '%s' "$output" | grep -cF "DOCKER_TRACE:pull" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_TRACE:pull found)"
    echo "        output: $output"
  fi
}

assert_inngest_docker_trace "inngest deploy routes through docker pull (trace mode)"

echo ""
echo "--- #10479: host :443 pre-swap check ---"
h443_deploy() {
  # $1 = scenario name; the remaining args are VAR=value pairs exported for the mocks.
  local name="$1"; shift
  H443_DIR="$(mktemp -d)"
  H443_OUT="$(
    export CI_DEPLOY_STATE="$H443_DIR/state"
    for kv in "$@"; do export "$kv"; done
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  )" && H443_RC=0 || H443_RC=$?
  H443_REASON="$(jq -r '.reason' "$H443_DIR/state" 2>/dev/null)"
  H443_TRACE="$(printf '%s\n' "$H443_OUT" | { grep '^DOCKER_TRACE:' || true; } | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//')"
  rm -rf "$H443_DIR"
}
h443_check() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == ok ]]; then PASS=$((PASS + 1)); echo "  PASS: $1"; else FAIL=$((FAIL + 1)); echo "  FAIL: $1 (rc=$H443_RC reason=$H443_REASON trace=$H443_TRACE)"; fi
}

h443_deploy in-use MOCK_SS_443=1
[[ "$H443_RC" -ne 0 && "$H443_REASON" == host_443_in_use && "$H443_TRACE" == "image|pull|stop|rm|run" ]] \
  && h443_check "host :443 held by something else: refused (host_443_in_use) after the plugin seed, before the canary starts or the old container stops" ok \
  || h443_check "host :443 held by something else: refused (host_443_in_use) after the plugin seed, before the canary starts or the old container stops" bad

h443_deploy unavailable MOCK_SS_FAIL=1
[[ "$H443_RC" -ne 0 && "$H443_REASON" == host_443_check_unavailable && "$H443_TRACE" == "image|pull|stop|rm|run" ]] \
  && h443_check "ss unavailable: fails CLOSED (host_443_check_unavailable), canary never started, old container untouched" ok \
  || h443_check "ss unavailable: fails CLOSED (host_443_check_unavailable), canary never started, old container untouched" bad

h443_deploy owned MOCK_SS_443=1 MOCK_DOCKER_PORT_RC=0
[[ "$H443_RC" -eq 0 && "$H443_TRACE" == "image|pull|stop|rm|run|run|exec|stop|rm|stop|rm|ps|run" ]] \
  && h443_check "the running prod container already owns :443 (docker port succeeds): a redeploy proceeds" ok \
  || h443_check "the running prod container already owns :443 (docker port succeeds): a redeploy proceeds" bad

h443_deploy free
[[ "$H443_RC" -eq 0 && "$H443_TRACE" == "image|pull|stop|rm|run|run|exec|stop|rm|stop|rm|ps|run" ]] \
  && h443_check "nothing on :443: the deploy proceeds" ok \
  || h443_check "nothing on :443: the deploy proceeds" bad

echo "--- Empty/missing command ---"
assert_exit_contains "empty command rejected" 1 "no command provided" ""

echo ""
echo "--- Field count validation ---"
assert_exit_contains "single word rejected" 1 "expected 4 fields, got 1" "whoami"

assert_exit_contains "two fields rejected" 1 "expected 4 fields, got 2" "deploy web-platform"

assert_exit_contains "three fields rejected" 1 "expected 4 fields, got 3" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform"

assert_exit_contains "five fields rejected (extra arg)" 1 "expected 4 fields, got 5" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0 extra-arg"

echo ""
echo "--- Action validation ---"
assert_exit_contains "unknown action rejected" 1 "unknown action" \
  "exec web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- Component validation ---"
assert_exit_contains "unknown component rejected" 1 "unknown component" \
  "deploy unknown-svc ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- Image allowlist (exact match, not prefix) ---"
assert_exit_contains "suffix injection rejected" 1 "invalid image" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-attacker-repo v1.0.0"

assert_exit_contains "arbitrary image rejected" 1 "invalid image" \
  "deploy web-platform evil-image:latest v1.0.0"

echo ""
echo "--- Tag format validation ---"
assert_exit_contains "latest tag rejected" 1 "invalid tag format" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform latest"

assert_exit_contains "tag without v prefix rejected" 1 "invalid tag format" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform 1.0.0"

assert_exit_contains "tag with extra suffix rejected" 1 "invalid tag format" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0-rc1"

echo ""
echo "--- Adversarial input (shell injection) ---"
assert_exit_contains "command substitution in tag rejected" 1 "invalid tag format" \
  'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform $(whoami)'

assert_exit_contains "semicolon injection in tag rejected" 1 "invalid tag format" \
  'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0;id'

assert_exit_contains "backtick injection in tag rejected" 1 "invalid tag format" \
  'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform `whoami`'

assert_exit_contains "newline injection rejected" 1 "expected 4 fields" \
  $'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0\nwhoami'

assert_exit_contains "pipe injection in tag rejected" 1 "invalid tag format" \
  'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0|id'

echo ""
echo "--- Docker prune before pull ---"

assert_prune_before_pull() {
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output
  local actual_exit
  output=$(run_deploy_traced "$cmd" 2>&1) && actual_exit=0 || actual_exit=$?

  # Check that DOCKER_TRACE:image appears before DOCKER_TRACE:pull in output
  local prune_line pull_line
  prune_line=$(printf '%s\n' "$output" | { grep -n "DOCKER_TRACE:image" || true; } | sed -n '1p' | cut -d: -f1)
  pull_line=$(printf '%s\n' "$output" | { grep -n "DOCKER_TRACE:pull" || true; } | sed -n '1p' | cut -d: -f1)

  if [[ "$actual_exit" -eq 0 ]] && [[ -n "$prune_line" ]] && [[ -n "$pull_line" ]] && [[ "$prune_line" -lt "$pull_line" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (prune_line=$prune_line pull_line=$pull_line exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_prune_before_pull "web-platform: prune runs before pull" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- Disk space pre-flight check ---"

assert_disk_space_rejection() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(export MOCK_DF_LOW=1; run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 1 ]] && printf '%s\n' "$output" | grep -cF "insufficient disk space" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: low disk space rejects deploy"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: low disk space rejects deploy (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_disk_space_rejection

echo ""
echo "--- Canary rollback (web-platform) ---"

assert_canary_trace_order() {
  # Verify canary deploy produces correct Docker trace ordering.
  local description="$1"
  local cmd="$2"
  local expected_order="$3"  # pipe-separated trace markers, e.g., "image|pull|stop|rm|run|stop|rm|run|stop|rm"
  local extra_env="${4:-}"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    eval "$extra_env"
    run_deploy_traced "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # Extract ordered DOCKER_TRACE lines
  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  if [[ "$traces" == "$expected_order" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        expected traces: $expected_order"
    echo "        actual traces:   $traces"
    echo "        exit: $actual_exit"
  fi
}

# Canary success: prune → pull → stop(stale canary) → rm(stale canary) →
#   run(#8743 plugin-mount seed, container-side) → run(canary) →
#   bwrap sandbox check (docker exec) → stop(canary) → rm(canary) [#5669 memory-dwell:
#   torn down BEFORE the drain] → stop(old) → rm(old) →
#   ps(ADR-027 single-replica assertion) → run(prod)
# (#5669/ADR-078: the post-success canary teardown was removed — the canary is now
#  torn down before the cron drain gate, so it no longer appears after run(prod).
#  #8743: the seed is ONE `docker run -u 0` — its DOCKER_TRACE:run marker IS
#  visible because the run's stdout carries PLUGIN_SEED_PROBE to journald.)
assert_canary_trace_order "canary success: correct docker trace order" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "image|pull|stop|rm|run|run|exec|stop|rm|stop|rm|ps|run"

# Canary failure / rollback: prune → pull → stop(stale) → rm(stale) → run(canary) →
#   logs(canary) → stop(canary) → rm(canary)
# Old container is NOT stopped or removed.
assert_canary_rollback() {
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_CURL_CANARY_FAIL=1
    run_deploy_traced "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # Expected: system|pull|stop|rm|run|run|stop|rm
  # (prune, pull, stale canary cleanup [stop, rm], #8743 seed run, canary run, canary stop, canary rm)
  # Note: docker logs is piped to logger so its trace marker is consumed.
  # Crucially: only 2 stop/rm pairs (stale cleanup + canary cleanup), NOT 3 (no old production stop/rm)
  local expected="image|pull|stop|rm|run|run|stop|rm"

  if [[ "$actual_exit" -eq 1 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        expected traces: $expected (exit 1)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_canary_rollback "canary failure: rollback preserves old container" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# Layered canary probe set (#3014): /health success alone is not enough — the
# probe must also exercise /login (public route) and /dashboard (auth-required)
# and reject any rendered body containing the error.tsx sentinel string. These
# tests cover the failure modes the legacy /health-only probe missed.
assert_canary_layered_rollback() {
  local description="$1"
  local fail_var="$2"  # e.g., MOCK_CURL_LOGIN_5XX
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export "$fail_var"=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # Expected on rollback (CANARY_HEALTHY=false): no swap to prod.
  # image|pull|stop|rm|run|run|stop|rm — same shape as the existing rollback
  # test plus the #8743 container-side seed run before the canary run.
  local expected="image|pull|stop|rm|run|run|stop|rm"

  if [[ "$actual_exit" -eq 1 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        expected traces: $expected (exit 1)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_canary_layered_rollback \
  "layered canary: /login 5xx → rollback (no swap)" \
  "MOCK_CURL_LOGIN_5XX"

assert_canary_layered_rollback \
  "layered canary: /dashboard 5xx → rollback (no swap)" \
  "MOCK_CURL_DASH_5XX"

assert_canary_layered_rollback \
  "layered canary: /dashboard renders error.tsx sentinel in body → rollback" \
  "MOCK_CURL_DASH_ERROR_BODY"

assert_canary_layered_rollback \
  "layered canary: /login returns empty body → rollback" \
  "MOCK_CURL_LOGIN_EMPTY"

assert_canary_layered_rollback \
  "layered canary: Layer 3 JWT-claims check fails → rollback" \
  "MOCK_LAYER3_FAIL"

# Wire assert (#9217): the Layer 3 failure output reaches the logger mock on stdin (`$CANARY_LAYER_3_SCRIPT ... 2>&1 | logger -t TAG -p
# user.warning`), so the mock's first-statement drain really ran. ${KNOB:-default}: an exported-empty knob must not compare "" with "".
assert_layer3_logger_stdin() {
  TOTAL=$((TOTAL + 1))
  local d got want="${MOCK_LAYER3_LINE:-canary-bundle-claim-check: simulated bad JWT}"
  d=$(mktemp -d)
  ( export MOCK_LAYER3_FAIL=1 MOCK_LOGGER_STDIN_FILE="$d/logger.stdin"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 ) || true
  got="$(cat "$d/logger.stdin" 2>/dev/null || true)"
  if [[ "$got" == *"$want"* ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: layered canary: the logger mock received the Layer 3 failure output on stdin (drained first)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: layered canary: the logger mock received the Layer 3 failure output on stdin (drained first)"
    echo "        want to contain: $want"
    echo "        got:             $got"
  fi
  rm -rf "$d"
}
assert_layer3_logger_stdin

# Docker pull failure: no canary started
assert_pull_failure() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_PULL_FAIL=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # Should only have prune and pull (which fails), then script exits
  local expected="image|pull"

  if [[ "$actual_exit" -ne 0 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: docker pull failure: no canary started"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: docker pull failure: no canary started"
    echo "        expected traces: $expected (exit != 0)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_pull_failure

# #6396: pull_failure_event carries tags.host_id so a deploy-path `image pull failed` is host-
# attributable from Sentry alone (PR #6395 had to cross-reference the release aggregate JSON to
# pin it to web-2). Assert the wiring at the source, scoped to the pull_failure_event body: the
# payload builder must thread the readonly HOST_ID global (empty-safe) into the tags object.
# Runtime HOST_ID resolution is unit-tested (host-identity.test.ts) and its docker-run injection
# is proven by assert_soleur_host_id above; this guards the ONE remaining seam — host_id reaching
# the pull_failure_event Sentry payload. Body-scoped so an unrelated `host_id` (e.g. the other
# Sentry emits, which do NOT tag host_id) cannot satisfy it vacuously.
assert_pull_failure_host_id() {
  TOTAL=$((TOTAL + 1))
  local body
  body="$(awk '/^pull_failure_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  if printf '%s' "$body" | grep -cE -- >/dev/null '--arg h "\$\{HOST_ID:-\}"' \
     && printf '%s' "$body" | grep -cE 'host_id: \$h' >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: pull_failure_event threads --arg h \"\${HOST_ID:-}\" into tags.host_id (#6396)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: pull_failure_event must pass --arg h \"\${HOST_ID:-}\" AND put host_id: \$h in tags (#6396)"
  fi
}

assert_pull_failure_host_id

# Canary crash on start: docker run fails for canary
assert_canary_crash() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_RUN_FAIL_CANARY=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # prune, pull, stale cleanup (stop, rm), #8743 seed run, canary run (fails)
  # → script exits via set -e
  local expected="image|pull|stop|rm|run|run"

  if [[ "$actual_exit" -ne 0 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: canary crash on start: no health check, old untouched"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: canary crash on start: no health check, old untouched"
    echo "        expected traces: $expected (exit != 0)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_canary_crash

# Production start failure after canary success
assert_prod_start_failure() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_RUN_FAIL_PROD=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # prune, pull, stale cleanup (stop, rm), #8743 seed run, canary run (ok),
  # canary health ok,
  # bwrap sandbox check, #5669 pre-drain canary teardown (stop, rm), old stop,
  # old rm, ADR-027 ps assertion (empty in this mock mode), prod run (fails),
  # production_start_failed defensive canary teardown (stop, rm)
  local expected="image|pull|stop|rm|run|run|exec|stop|rm|stop|rm|ps|run|stop|rm"

  if [[ "$actual_exit" -ne 0 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: production start failure after canary success"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: production start failure after canary success"
    echo "        expected traces: $expected (exit != 0)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_prod_start_failure

echo ""
echo "--- #8743: container-side plugin-mount seed ---"
# #8743 (fchmodat2 EPERM on a foreign-uid mount tree): the seed is ONE
# container-side `docker run --rm --name soleur-plugin-seed -u 0 --entrypoint /bin/sh -v <mount>:/plugin-mount`
# that probes, clears, `cp -a`s and writes .seed-complete INSIDE the image —
# replacing the host-side `docker create` + `docker cp` + `docker rm` whose
# deploy-uid untar could not touch a root/1001-owned tree. These rows pin the
# argv shape (root user, pinned interpreter, the mount binding, SEED_TAG env),
# the probe-before-mutate order, the absence of every remnant of the old
# three-call form, and the unchanged plugin_seed_copy_failed abort contract.

assert_seed_run_argv() {
  TOTAL=$((TOTAL + 1))
  local d output actual_exit argv
  d=$(mktemp -d)
  output=$(
    export MOCK_SEED_ARGV_LOG="$d/seed-argv"
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?
  argv="$(cat "$d/seed-argv" 2>/dev/null || true)"
  rm -rf "$d"
  if [[ "$actual_exit" -eq 0 && "$(printf '%s\n' "$argv" | wc -l)" -eq 1 ]] \
     && grep -qF 'run --rm --name soleur-plugin-seed -u 0 --entrypoint /bin/sh -v ' <<<"$argv" \
     && grep -qF ':/plugin-mount -e SEED_TAG=v1.0.0 ' <<<"$argv" \
     && grep -qF '@sha256:' <<<"$argv" \
     && grep -qF ' -c ' <<<"$argv" \
     && grep -qF 'PLUGIN_SEED_PROBE' <<<"$argv" \
     && grep -qF 'find "$DST" -mindepth 1 -delete' <<<"$argv" \
     && grep -qF 'cp -a /opt/soleur/plugin/. "$DST"/' <<<"$argv" \
     && grep -qF '.seed-complete' <<<"$argv"; then
    PASS=$((PASS + 1))
    echo "  PASS: seed is one container-side docker run: --rm --name soleur-plugin-seed -u 0 --entrypoint /bin/sh, -v <mount>:/plugin-mount, -e SEED_TAG, verified-digest ref, probe→clear→cp -a→sentinel argv (#8743)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: seed docker run argv wrong (exit=$actual_exit)"
    echo "        argv: $argv"
  fi
}
assert_seed_run_argv

# The probe must precede the mutation inside the -c script — an in-surface
# discriminator emitted into journald (→ Better Stack) BEFORE the tree is
# touched, because web-2's true mount ownership cannot be read off-box.
assert_seed_probe_order() {
  TOTAL=$((TOTAL + 1))
  local probe_before
  # The -c script is one physical line (the docker-run-tuple census cannot
  # tokenize a quote spanning continuation lines), so order is pinned
  # INTRA-line: PLUGIN_SEED_PROBE must appear before the find -delete on it.
  probe_before=$(grep -cE 'PLUGIN_SEED_PROBE dst_owner=.*find "\$DST" -mindepth 1 -delete' "$DEPLOY_SCRIPT" || true)
  if [[ "$probe_before" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: PLUGIN_SEED_PROBE emits before the find -delete inside the seed container script"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: PLUGIN_SEED_PROBE must precede the find -delete in the seed -c line (matches=$probe_before)"
  fi
}
assert_seed_probe_order

# No remnant of the old host-side extract survives in the deploy path — the
# `docker cp`/`docker create` on soleur-plugin-seed and the host-side
# .seed-complete write are all gone (cloud-init.yml keeps its own root seed;
# that file is out of scope here).
assert_no_host_side_seed() {
  TOTAL=$((TOTAL + 1))
  local body
  body=$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" || true)
  if ! grep -qF 'docker cp soleur-plugin-seed' <<<"$body" \
     && ! grep -qF 'docker create --name soleur-plugin-seed' <<<"$body" \
     && ! grep -qF 'find "$PLUGIN_MOUNT_DIR" -mindepth 1 -delete' <<<"$body" \
     && ! grep -qF '"$PLUGIN_MOUNT_DIR/.seed-complete"' <<<"$body"; then
    PASS=$((PASS + 1))
    echo "  PASS: no host-side docker cp/create/-delete/.seed-complete remnant survives on soleur-plugin-seed (#8743)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: a host-side seed remnant survives in ci-deploy.sh"
  fi
}
assert_no_host_side_seed

# Failure path: a seed run that exits non-zero aborts the deploy with the SAME
# reason the docker cp failure used — plugin_seed_copy_failed — and the canary
# never runs.
assert_seed_failure_aborts() {
  TOTAL=$((TOTAL + 1))
  local d output actual_exit reason exitc
  d=$(mktemp -d)
  output=$(
    export MOCK_DOCKER_SEED_RUN_FAIL=1
    export CI_DEPLOY_STATE="$d/ci-deploy.state"
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?
  read_state_reason_and_exit "$d/ci-deploy.state" reason exitc
  local seed_seen canary_after=0
  seed_seen=$(printf '%s\n' "$output" | grep -c '^DOCKER_TRACE:run$' || true)
  rm -rf "$d"
  # exit 1, reason=plugin_seed_copy_failed, and exactly the ONE seed run marker
  # (the canary `run` must never appear after the abort).
  if [[ "$actual_exit" -ne 0 && "$reason" == "plugin_seed_copy_failed" && "$exitc" == "1" && "$seed_seen" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: seed run failure aborts with plugin_seed_copy_failed and never reaches the canary (#8743)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: seed failure path (exit=$actual_exit reason=$reason state_exit=$exitc seed_runs=$seed_seen)"
    echo "        output: $output"
  fi
}
assert_seed_failure_aborts

# Shape guard (review finding, #8743): the seed's `find -delete` runs as
# container root on the bind source, so an env-derived PLUGIN_MOUNT_DIR that is
# not /mnt/data/.../plugins/soleur must be REFUSED — marker on stderr,
# reason=plugin_seed_mount_unsafe, and no seed docker run issued at all. The
# row CANNOT ride run_deploy/run_deploy_traced: both overwrite PLUGIN_MOUNT_DIR
# with their own mktemp path, so the unsafe value has to be set inside a
# bespoke subshell (and the guard re-armed — this file exports
# PLUGIN_MOUNT_DIR_ALLOW_UNSAFE=1 for the tmpdir redirects everywhere else).
assert_seed_mount_unsafe() {
  TOTAL=$((TOTAL + 1))
  local d output actual_exit reason exitc seed_seen
  d=$(mktemp -d)
  output=$(
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
    create_base_mocks "$MOCK_DIR"
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    export MOCK_SEED_ARGV_LOG="$d/seed-argv"
    export CI_DEPLOY_STATE="$d/ci-deploy.state" CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export PLUGIN_MOUNT_DIR="$d/evil-mount" PLUGIN_MOUNT_DIR_ALLOW_UNSAFE=0
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    MOCK_DOCKER_MODE=trace bash "$DEPLOY_SCRIPT" 2>&1
  ) && actual_exit=0 || actual_exit=$?
  read_state_reason_and_exit "$d/ci-deploy.state" reason exitc
  seed_seen="$(wc -l < "$d/seed-argv" 2>/dev/null || echo 0)"
  rm -rf "$d"
  if [[ "$actual_exit" -ne 0 && "$reason" == "plugin_seed_mount_unsafe" && "$exitc" == "1" \
     && "$seed_seen" == "0" ]] \
     && grep -qF 'PLUGIN_SEED_MOUNT_UNSAFE' <<<"$output"; then
    PASS=$((PASS + 1))
    echo "  PASS: unsafe PLUGIN_MOUNT_DIR refuses the seed with plugin_seed_mount_unsafe before any docker run (#8743)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: mount guard (exit=$actual_exit reason=$reason state_exit=$exitc seed_runs=$seed_seen)"
    echo "        output: $output"
  fi
}
assert_seed_mount_unsafe

echo ""
echo "--- #8743 Phase 2: write_state persists fanout_peers ---"
# The peers map on /hooks/deploy-status (cat-deploy-state.sh peers_json) reads
# `fanout_peers` off this state file, so write_state must persist the EFFECTIVE
# fan-out set: SOLEUR_DEPLOY_PEERS minus self, blank entries stripped — the same
# filter fan_out_to_peers applies. A deploy-peer-received run carries no
# SOLEUR_DEPLOY_PEERS, so the key must be ABSENT there (the merge stays inert —
# no recursion). The 202 arm in the curl mock makes the peer-accept leg reach
# `ok` rather than `ok_peer_fanout_degraded`.

FPEERS_DIR="$(mktemp -d)"
jq -n '[{id:"deploy-peer","trigger-rule":{match:{type:"payload-hmac-sha256",secret:"fixture-fanout-secret",parameter:{source:"header",name:"X-Signature-256"}}}}]' \
  > "$FPEERS_DIR/hooks.json"

assert_fanout_peers_state() {
  local description="$1" peers_val="$2" want="$3"
  TOTAL=$((TOTAL + 1))
  local d out rc
  d=$(mktemp -d)
  out=$(
    export SOLEUR_DEPLOY_PEERS="$peers_val" SOLEUR_HOOKS_JSON="$FPEERS_DIR/hooks.json" \
      CI_DEPLOY_STATE="$d/state"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1
  ) && rc=0 || rc=$?
  local got absent
  got="$(jq -r '.fanout_peers // "<absent>"' "$d/state" 2>/dev/null || echo "<absent>")"
  rm -rf "$d"
  if [[ "$want" == "<absent>" ]]; then
    absent=0; [[ "$got" == "<absent>" ]] && absent=1
    if [[ "$absent" == "1" ]]; then
      PASS=$((PASS + 1)); echo "  PASS: $description"
    else
      FAIL=$((FAIL + 1)); echo "  FAIL: $description (fanout_peers should be ABSENT, got '$got')"
    fi
  elif [[ "$got" == "$want" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $description (want fanout_peers='$want', got '$got')"
  fi
}

assert_fanout_peers_state \
  "fanout_peers persisted for a fan-out deploy (reason ok on a 202 accept)" \
  "10.9.9.9" "10.9.9.9"
assert_fanout_peers_state \
  "fanout_peers drops self (127.0.0.1) and blank entries" \
  "127.0.0.1, 10.9.9.9,," "10.9.9.9"
assert_fanout_peers_state \
  "fanout_peers ABSENT on a no-peers run (the deploy-peer-received shape)" \
  "" "<absent>"
assert_fanout_peers_state \
  "fanout_peers ABSENT when every peer filtered to self" \
  "127.0.0.1" "<absent>"

# Self-filter parity pin (review finding): write_state's comment claims the
# self-IP filter is "THE SAME ONE fan_out_to_peers applies" — pin that claim
# mechanically. The probe pipeline must be byte-identical in both functions
# (exactly 2 occurrences), and each loop's member-test must use the same
# `*" <ip> "*` containment shape (one per function — `$peer` in
# fan_out_to_peers, `$_fp` in write_state).
assert_self_filter_parity() {
  TOTAL=$((TOTAL + 1))
  local probes member_tests
  probes=$(grep -cF "ip -4 -o addr show 2>/dev/null | awk '{print \$4}' | cut -d/ -f1 | tr '\n' ' '" "$DEPLOY_SCRIPT" || true)
  member_tests=$(printf '%s\n' "$(grep -oE '\*"[[:space:]]\$[a-z_]+[[:space:]]"\*' "$DEPLOY_SCRIPT" | sort -u | tr '\n' ' ')" )
  if [[ "$probes" == "2" && "$member_tests" == *'$peer '* && "$member_tests" == *'$_fp '* ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: write_state self-IP filter is shape-identical to fan_out_to_peers' (probe ×2, *\" <var> \"* member test in each)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: self-IP filter drift (probes=$probes member_tests=[$member_tests]) — write_state's comment claims parity with fan_out_to_peers"
  fi
}
assert_self_filter_parity
rm -rf "$FPEERS_DIR"

# Flock rejects concurrent deploy
assert_flock_rejection() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_FLOCK_CONTENDED=1
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 1 ]] && printf '%s\n' "$output" | grep -cF "another deploy in progress" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: flock rejects concurrent deploy"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: flock rejects concurrent deploy (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_flock_rejection

echo ""
echo "--- Doppler hardening (resolve_env_file) ---"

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

# #8036 1c: the "Doppler CLI not installed" and "DOPPLER_TOKEN not set" arms of
# `resolve_env_file` are STRUCTURALLY UNREACHABLE THROUGH A FULL DEPLOY, and both rows that
# drove them are re-pointed here rather than left asserting an outcome that can no longer occur.
#
# WHY: resolve_env_file runs AFTER the pull. With zot the only registry, and its URL and
# credential both read from Doppler, a host with no Doppler CLI (or no DOPPLER_TOKEN) cannot
# activate the gate, and there is no GHCR fallback to carry it further — so the deploy ends at
# `image_pull_failed` before resolve_env_file is entered. The new terminal behaviour, INCLUDING
# that the Doppler-shaped cause is still named, is asserted behaviourally by
# `_assert_doppler_pull_terminal` in the state-reason block below.
#
# WHAT SURVIVES HERE is the property those two rows were really protecting and which no
# behavioural row can now reach: the arms are still FAIL-CLOSED. A future edit that made either
# of them fall back to a local `.env` would be invisible to every other test in this file, and
# that fallback is the actual hazard (`no fallback to /mnt/data/.env`, asserted just below,
# covers the same class from the other side). This is a source-level guard, stated as one:
# it pins that the messages and their `exit 1`s are still there, not that they still fire.
assert_doppler_arms_still_failclosed() {
  TOTAL=$((TOTAL + 1))
  local body bad=""
  body="$(awk '/^resolve_env_file\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  [[ -n "$body" ]] || bad="${bad} resolve_env_file-not-found"
  printf '%s' "$body" | grep -cF 'Doppler CLI not installed' >/dev/null || bad="${bad} missing-cli-message"
  printf '%s' "$body" | grep -cF 'DOPPLER_TOKEN environment variable not set' >/dev/null || bad="${bad} missing-token-message"
  # Fail-closed: neither arm may reach a local env file. Anchored on the redirect/source shapes,
  # not on the bare word ".env", which the surrounding rationale comments also contain.
  printf '%s' "$body" | grep -cE '(^|[^#]*)(\. |source )[^|]*\.env' >/dev/null && bad="${bad} sources-a-local-env"
  if [[ -z "$bad" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: resolve_env_file's doppler-absent and token-absent arms are present and fail-closed (source guard; unreachable through a full deploy since #8036 1c)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: resolve_env_file doppler arms:${bad}"
  fi
}

assert_doppler_arms_still_failclosed

# Test: Doppler download fails -> exit with error (no .env fallback)
assert_doppler_download_fails() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(
    export MOCK_DOPPLER_DOWNLOAD_FAIL=1
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 1 ]] && printf '%s\n' "$output" | grep -cF "Failed to download secrets from Doppler:" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: doppler download failure exits with error"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: doppler download failure exits with error (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_doppler_download_fails

# Test: Doppler download fails -> error message includes actual Doppler error
assert_doppler_error_logged() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(
    export MOCK_DOPPLER_DOWNLOAD_FAIL=1
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 1 ]] && printf '%s\n' "$output" | grep -cF "read-only file system" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: doppler error message included in output"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: doppler error message included in output (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_doppler_error_logged

# Test: No fallback to /mnt/data/.env in any failure case
assert_no_env_fallback() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  # With Doppler missing, the old code would fall back to /mnt/data/.env
  # The new code must never reference /mnt/data/.env
  output=$(
    export MOCK_DOPPLER_MISSING=1
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if ! printf '%s\n' "$output" | grep -cF "/mnt/data/.env" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: no fallback to /mnt/data/.env"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: no fallback to /mnt/data/.env (output references .env)"
    echo "        output: $output"
  fi
}

assert_no_env_fallback

# Test: Doppler works -> deploy succeeds
assert_doppler_success() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 0 ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: doppler success deploys successfully"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: doppler success deploys successfully (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_doppler_success

# --- #5933 Item 4: image signature verify (ENFORCE default since #6129; WARN override) ---
# WARN mode (explicit IMAGE_VERIFY_MODE=warn override) must NEVER block a healthy deploy on a verify failure —
# these two pass IDENTICALLY with or without the gate, so the ENFORCE test below
# is what proves the gate is actually load-bearing (WARN and ENFORCE diverge on
# the SAME MOCK_COSIGN_VERIFY_FAIL input).
assert_verify_warn_does_not_block() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_VERIFY_FAIL=1; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?
  if [[ "$actual_exit" -eq 0 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: WARN cosign verify FAIL does not block the deploy (#5933 Item 4)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: WARN cosign verify FAIL blocked the deploy (exit=$actual_exit)"; echo "        output: $output"
  fi
}
assert_verify_warn_does_not_block

assert_inspect_warn_does_not_block() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(export IMAGE_VERIFY_MODE=warn MOCK_INSPECT_NO_DIGEST=1; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?
  if [[ "$actual_exit" -eq 0 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: WARN inspect_failed (no RepoDigest) does not block the deploy (#5933 Item 4)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: WARN inspect_failed blocked the deploy (exit=$actual_exit)"; echo "        output: $output"
  fi
}
assert_inspect_warn_does_not_block

# ENFORCE mode MUST block the SAME verify failure (proves the gate is load-bearing,
# not vacuous) and keep the old container live via final_write_state 1.
assert_verify_enforce_blocks() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit sf reason exitc
  sf=$(mktemp)
  output=$(export IMAGE_VERIFY_MODE=enforce MOCK_COSIGN_VERIFY_FAIL=1 CI_DEPLOY_STATE="$sf"; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?
  read_state_reason_and_exit "$sf" reason exitc
  rm -f "$sf"
  if [[ "$actual_exit" -ne 0 && "$reason" == "cosign_verify_failed" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: ENFORCE cosign verify FAIL blocks the deploy (reason=$reason — gate is load-bearing)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: ENFORCE verify fail did not block as expected (exit=$actual_exit reason=$reason)"; echo "        output: $output"
  fi
}
assert_verify_enforce_blocks

# #6129: ENFORCE is the DEFAULT (no IMAGE_VERIFY_MODE set), a transient verifier-image pull failure
# is retried ONCE and the deploy proceeds, a persistent one blocks after exactly 2 attempts, a
# cosign-side failure is never retried, and an unknown mode value fails CLOSED.
assert_verify_6129() {
  local label="$1" envs="$2" want_ok="$3" want_attempts="$4" want_reason="$5"
  TOTAL=$((TOTAL + 1))
  local output actual_exit sf af reason exitc attempts
  sf=$(mktemp); af=$(mktemp)
  output=$(unset IMAGE_VERIFY_MODE; eval "export $envs"; export MOCK_COSIGN_ATTEMPTS_FILE="$af" CI_DEPLOY_STATE="$sf"; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?
  read_state_reason_and_exit "$sf" reason exitc
  attempts="$(wc -l < "$af" | tr -d ' ')"
  rm -f "$sf" "$af"
  if { [[ "$want_ok" == 1 && "$actual_exit" -eq 0 ]] || [[ "$want_ok" == 0 && "$actual_exit" -ne 0 && "$reason" == "$want_reason" ]]; } \
     && [[ "$attempts" == "$want_attempts" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: #6129 $label (exit=$actual_exit attempts=$attempts${reason:+ reason=$reason})"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: #6129 $label (exit=$actual_exit attempts=$attempts reason=$reason; want ok=$want_ok attempts=$want_attempts)"; echo "        output: $output"
  fi
}
assert_verify_6129 "default mode blocks a signature failure, no retry" "MOCK_COSIGN_VERIFY_FAIL=1" 0 1 cosign_verify_failed
assert_verify_6129 "transient verifier pull failure retried once, deploy proceeds" "MOCK_COSIGN_PULL_FAIL=once" 1 2 ""
assert_verify_6129 "persistent verifier pull failure blocks after 2 attempts" "MOCK_COSIGN_PULL_FAIL=always" 0 2 cosign_verify_failed
assert_verify_6129 "unknown mode value (ENFORCE) fails closed" "IMAGE_VERIFY_MODE=ENFORCE MOCK_COSIGN_VERIFY_FAIL=1" 0 1 cosign_verify_failed

# --- #6005 Design B′: cosign invocation shape + SENTRY-before-verify ordering -----
# The verify `docker run` MUST run `--network host` (host-egress .sig fetch, ADR-087),
# mount the deploy docker config :ro (private-pull auth) and the pinned trusted root
# :ro, and pass `--offline --trusted-root` (offline verify). SENTRY_* MUST already be
# in the script env at verify time (the Phase-3 early Doppler fetch ran first → the
# WARN telemetry is not dark, which is the whole point of this ENFORCE-prep issue).
assert_bprime_cosign_invocation() {
  TOTAL=$((TOTAL + 1))
  local argsfile args sentry ok=1
  argsfile=$(mktemp)
  ( export MOCK_COSIGN_ARGS_FILE="$argsfile"; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 ) || true
  args=$(grep '^COSIGN_VERIFY_ARGS:' "$argsfile" 2>/dev/null | head -1) || true
  sentry=$(grep '^SENTRY_AT_VERIFY:' "$argsfile" 2>/dev/null | head -1) || true
  rm -f "$argsfile"
  [[ -n "$args" ]] || ok=0
  printf '%s' "$args" | grep -cF -- >/dev/null '--network host' || ok=0
  # T-1a-2 (#8036 P2): the :ro mount is the DEPLOY config specifically — the anonymous CLI config
  # the verifier-image pull now uses must never replace the credential the in-container .sig
  # fetch authenticates with. (#8037: mounted where DOCKER_CONFIG points, never /root/.docker —
  # see T-8037-1 below for why.)
  printf '%s' "$args" | grep -cF -- >/dev/null "-v $DEPLOY_DOCKER_CONFIG_DIR/config.json:/cosign-docker/config.json:ro" || ok=0
  printf '%s' "$args" | grep -cE -- >/dev/null '-v [^ ]+:/etc/cosign/trusted_root\.json:ro' || ok=0
  printf '%s' "$args" | grep -cF -- >/dev/null '--offline' || ok=0
  printf '%s' "$args" | grep -cF -- >/dev/null '--trusted-root=/etc/cosign/trusted_root.json' || ok=0
  # SENTRY_* set at verify time (not the UNSET sentinel) — telemetry not dark.
  [[ -n "$sentry" && "$sentry" != "SENTRY_AT_VERIFY:UNSET" ]] || ok=0
  if [[ "$ok" == "1" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: B′ cosign run (--network host + config/trusted-root :ro mounts + --offline --trusted-root) and SENTRY set before verify (#6005)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: B′ cosign invocation/ordering (#6005)"; echo "        args: $args"; echo "        sentry: $sentry"
  fi
}
assert_bprime_cosign_invocation

# T-8037-1: the in-container .sig fetch must actually READ the mounted credential. The pinned
# cosign image runs as uid 65532 (home /home/nonroot) with no HOME/DOCKER_CONFIG set, so a mount
# at /root/.docker/config.json is never consulted (measured: a bogus credsStore there is ignored,
# the same file at /home/nonroot/.docker is read), and the fetch goes out anonymous — zot 401,
# `result=verify_failed` on the first post-#8456 deploy. And `docker login` writes the file 0600
# as the deploy user, so uid 65532 cannot read it even at the right path (measured: `permission
# denied`). The property, asserted on the ARGV rather than one spelling of it:
#   (a) the container runs as the invoking uid:gid — the owner of the 0600 file;
#   (b) DOCKER_CONFIG is set, exactly once, and a :ro mount of the deploy config lands at
#       "$DOCKER_CONFIG/config.json" — derived from the argv, so the two cannot drift apart;
#   (c) nothing is mounted under /root/.docker, there is exactly one user flag in EITHER form
#       (-u / --user; a second would supersede the first), exactly one DOCKER_CONFIG env in any
#       form (-e / --env / --env=), and no --env-file (which could re-point it invisibly).
assert_cosign_reads_mounted_config() {
  TOTAL=$((TOTAL + 1))
  local argsfile args dc n_user n_dc ok=1 why=""
  argsfile=$(mktemp)
  ( export MOCK_COSIGN_ARGS_FILE="$argsfile"; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 ) || true
  args=$(grep '^COSIGN_VERIFY_ARGS:' "$argsfile" 2>/dev/null | head -1) || true
  rm -f "$argsfile"
  [[ -n "$args" ]] || { ok=0; why="no verify argv captured"; }
  n_user=$( { printf '%s' "$args" | grep -oE -- '(^| )(-u|--user)( |=)' || true; } | wc -l | tr -d ' ')
  [[ "$n_user" == "1" ]] || { ok=0; why="$why; --user count=$n_user"; }
  [[ " $args " == *" --user $(id -u):$(id -g) "* ]] || { ok=0; why="$why; --user is not the invoking uid:gid"; }
  n_dc=$( { printf '%s' "$args" | grep -oE -- '(^| )(-e|--env)( |=)DOCKER_CONFIG=' || true; } | wc -l | tr -d ' ')
  [[ "$n_dc" == "1" ]] || { ok=0; why="$why; -e DOCKER_CONFIG count=$n_dc"; }
  dc=$(printf '%s' "$args" | sed -n 's/.*-e DOCKER_CONFIG=\([^ ]*\).*/\1/p')
  [[ "$dc" == /* ]] || { ok=0; why="$why; DOCKER_CONFIG not absolute ($dc)"; }
  [[ " $args " == *" -v $DEPLOY_DOCKER_CONFIG_DIR/config.json:$dc/config.json:ro "* ]] \
    || { ok=0; why="$why; deploy config not mounted at \$DOCKER_CONFIG/config.json"; }
  [[ "$args" != *"/root/.docker"* ]] || { ok=0; why="$why; a /root/.docker mount survives"; }
  [[ " $args " != *" --env-file"* ]] || { ok=0; why="$why; an --env-file could re-point DOCKER_CONFIG unseen"; }
  if [[ "$ok" == "1" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-8037-1 cosign runs as the config owner and DOCKER_CONFIG points at the mounted deploy config (#8037)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-8037-1 cosign would not read the mounted credential:${why}"; echo "        args: $args"
  fi
}
assert_cosign_reads_mounted_config

# --- #8036 1a: the cosign VERIFIER-IMAGE pull is anonymous -------------------------------------
# The docker CLI resolves the implicit `$COSIGN_IMAGE` pull's credentials from its own
# DOCKER_CONFIG. A dead ghcr.io inline auth in the deploy config turned the pull of a PUBLIC image
# into a 401 (cosign_absent on every deploy). ci-deploy.sh now hands the verify run an isolated
# anonymous `{"auths":{},"credHelpers":{"ghcr.io":""}}` config + `env -u DOCKER_AUTH_CONFIG`; the deploy config stays on the :ro mount.
# Every canary below is synthesized (cq-test-fixtures-synthesized-only).
COSIGN_ANON_CANARY="canary-ghcr-auth-5d2b"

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

# run_cosign_anon_capture <workdir> [extra]: one full deploy with a PRIVATE deploy config dir
# ($workdir/deploy-cfg, seeded by the caller) and both the cosign argv recorder and the journald
# sink captured. $2 is eval'd inside the subshell (arms the failure seams). Writes the deploy rc
# to $workdir/rc; never aborts the suite.
run_cosign_anon_capture() {
  local d="$1" extra="${2:-}" rc=0
  assert_fixture_dir "$d"
  : > "$d/cosign.args"; : > "$d/logger.txt"
  ( export DEPLOY_DOCKER_CONFIG_DIR="$d/deploy-cfg" MOCK_COSIGN_ARGS_FILE="$d/cosign.args" \
      MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt" MOCK_COSIGN_CANARY="$COSIGN_ANON_CANARY"
    eval "$extra"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" ) >"$d/out.txt" 2>&1 || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}
# seed_canary_deploy_cfg <workdir>: a deploy config holding an inline ghcr.io canary auth.
seed_canary_deploy_cfg() {
  mkdir -p "$1/deploy-cfg"
  # #8036 1c: the canary is keyed on the ZOT registry, not on ghcr.io. It used to be a ghcr.io
  # auth, and `sweep_stale_registry_auth` now DELETES exactly that key on every deploy — so by
  # verify time the fixture had scrubbed itself and T-1a-3's positive control ("the canary IS in
  # the deploy config, so its absence from the pull's view is a measurement") was false. The
  # property under test is registry-agnostic: NO credential from the mounted deploy config may be
  # visible to the anonymous verifier-image pull. Keying it on the credential that actually
  # persists post-1c makes the control true again and tests the live case rather than a retired
  # one. (The ghcr.io half of the hazard is still covered: the DOCKER_AUTH_CONFIG canary the
  # caller exports alongside this one is a ghcr.io auth and must also be invisible.)
  printf '{"auths":{"10.0.1.30:5000":{"auth":"%s"}}}\n' "$COSIGN_ANON_CANARY" > "$1/deploy-cfg/config.json"
}
# _anon_field <argsfile> <key>: the value of one `ANON_CFG_AT_VERIFY` key (empty if absent).
_anon_field() {
  grep '^ANON_CFG_AT_VERIFY:' "$1" 2>/dev/null | sed -n '1p' | tr ' :' '\n\n' | sed -n "s/^$2=//p" | sed -n '1p'
}

# T-1a-1 (P1) + T-1a-3 (the canary is not visible to the pull) — one deploy, two assertions.
T1A_DIR="$(mktemp -d)"
seed_canary_deploy_cfg "$T1A_DIR"
run_cosign_anon_capture "$T1A_DIR" "export DOCKER_AUTH_CONFIG='{\"auths\":{\"ghcr.io\":{\"auth\":\"$COSIGN_ANON_CANARY\"}}}'"
T1A_DC="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$T1A_DIR/cosign.args" | sed -n '1p')"
TOTAL=$((TOTAL + 1))
if [[ -n "$T1A_DC" && "$T1A_DC" != "UNSET" && "$T1A_DC" == /* \
      && "$T1A_DC" != "$T1A_DIR/deploy-cfg" && "${T1A_DC%/}" != "$T1A_DIR/deploy-cfg" \
      && "$(_anon_field "$T1A_DIR/cosign.args" isdir)" == "1" \
      && "$(_anon_field "$T1A_DIR/cosign.args" has_config_json)" == "1" \
      && "$(_anon_field "$T1A_DIR/cosign.args" config_is_anon)" == "1" \
      && "$(_anon_field "$T1A_DIR/cosign.args" auth_config_env)" == "unset" \
      && "$(cat "$T1A_DIR/rc")" == "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-1 verify run gets an absolute, existing, non-deploy DOCKER_CONFIG holding exactly the anonymous config with DOCKER_AUTH_CONFIG unset (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-1 anonymous verifier config (#8036 1a) rc=$(cat "$T1A_DIR/rc")"
  sed 's/^/        /' "$T1A_DIR/cosign.args"
fi
TOTAL=$((TOTAL + 1))
# Positive control on the SAME run: the canary IS in the deploy config (the :ro mount source), so
# its absence from what the pull can read is a measurement, not an unarmed fixture.
if grep -qF "$COSIGN_ANON_CANARY" "$T1A_DIR/deploy-cfg/config.json" \
   && grep -qx 'CANARY_VISIBLE_AT_VERIFY:0' "$T1A_DIR/cosign.args"; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-3 neither the deploy-config ghcr.io canary nor a DOCKER_AUTH_CONFIG canary is visible to the verifier-image pull (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-3 a credential canary is visible to the verifier-image pull (#8036 1a)"
  sed 's/^/        /' "$T1A_DIR/cosign.args"
fi
rm -rf "$T1A_DIR"

# H2 (Guard 2 must-PASS): a deploy config holding ONLY a zot auths entry (no ghcr.io key) — the
# verify still sees the empty anonymous config, not some narrower "ghcr-only" rewrite of it.
T1A_DIR="$(mktemp -d)"
mkdir -p "$T1A_DIR/deploy-cfg"
printf '{"auths":{"10.0.1.30:5000":{"auth":"%s"}}}\n' "$COSIGN_ANON_CANARY" > "$T1A_DIR/deploy-cfg/config.json"
run_cosign_anon_capture "$T1A_DIR" ""
TOTAL=$((TOTAL + 1))
if [[ "$(_anon_field "$T1A_DIR/cosign.args" config_is_anon)" == "1" ]] \
   && grep -qx 'CANARY_VISIBLE_AT_VERIFY:0' "$T1A_DIR/cosign.args" \
   && [[ "$(cat "$T1A_DIR/rc")" == "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: H2 zot-only deploy config: the verify still sees the empty anonymous config (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: H2 zot-only deploy config (#8036 1a)"; sed 's/^/        /' "$T1A_DIR/cosign.args"
fi
rm -rf "$T1A_DIR"

# T-1a-4: the anonymous dir is removed after BOTH the verify-ok and the verify-fail arms. The
# recorded path is the one the mock saw at verify time, so this is the dir actually used.
assert_anon_dir_removed() {
  local label="$1" extra="$2" want_rc="${3:-0}" d dc
  TOTAL=$((TOTAL + 1))
  d="$(mktemp -d)"
  seed_canary_deploy_cfg "$d"
  run_cosign_anon_capture "$d" "$extra"
  dc="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$d/cosign.args" | sed -n '1p')"
  if [[ -n "$dc" && "$dc" == /* && "$dc" != "$d/deploy-cfg" && ! -e "$dc" \
        && -f "$d/deploy-cfg/config.json" && "$(cat "$d/rc")" == "$want_rc" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-1a-4 anonymous verifier config dir removed after the $label arm; deploy config untouched (#8036 1a)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-4 anonymous dir after the $label arm (dc=$dc exists=$([[ -e "$dc" ]] && echo y || echo n) rc=$(cat "$d/rc"))"
  fi
  rm -rf "$d"
}
assert_anon_dir_removed "verify-ok" ""
assert_anon_dir_removed "verify-fail" "export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_VERIFY_FAIL=1"
# #6129: ENFORCE is the default, so its verify-fail arm (deploy exits 1) must clean up too.
assert_anon_dir_removed "verify-fail (enforce default)" "export MOCK_COSIGN_VERIFY_FAIL=1" 1

# T-1a-5a: the primary `mktemp -d` fails (the named seam, NOT a mktemp stub — ci-deploy.sh calls
# mktemp ~20 times). The fallback dir is recreated (a PRE-SEEDED one holding a real-looking auth is
# wiped), is not $DOCKER_CONFIG, holds exactly the anonymous config, and is removed afterwards. No
# fail-open line: the fallback succeeded.
T1A_DIR="$(mktemp -d)"
seed_canary_deploy_cfg "$T1A_DIR"
mkdir -p "$T1A_DIR/deploy-cfg/anon-cosign"
printf '{"auths":{"ghcr.io":{"auth":"%s"}}}\n' "$COSIGN_ANON_CANARY" > "$T1A_DIR/deploy-cfg/anon-cosign/config.json"
run_cosign_anon_capture "$T1A_DIR" "export SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=1"
T1A_DC="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$T1A_DIR/cosign.args" | sed -n '1p')"
TOTAL=$((TOTAL + 1))
if [[ "$T1A_DC" == "$T1A_DIR/deploy-cfg/anon-cosign" \
      && "$(_anon_field "$T1A_DIR/cosign.args" config_is_anon)" == "1" \
      && "$(_anon_field "$T1A_DIR/cosign.args" auth_config_env)" == "unset" ]] \
   && grep -qx 'CANARY_VISIBLE_AT_VERIFY:0' "$T1A_DIR/cosign.args" \
   && ! grep -qF 'anon_config=unavailable' "$T1A_DIR/logger.txt" \
   && [[ ! -e "$T1A_DIR/deploy-cfg/anon-cosign" && -f "$T1A_DIR/deploy-cfg/config.json" && "$(cat "$T1A_DIR/rc")" == "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-5 mktemp failure → fallback dir recreated (pre-seeded auth wiped), not \$DOCKER_CONFIG, anonymous config, removed after (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-5 fallback dir (dc=$T1A_DC rc=$(cat "$T1A_DIR/rc"))"; sed 's/^/        /' "$T1A_DIR/cosign.args"
fi
rm -rf "$T1A_DIR"

# T-1a-5b: the fallback ALSO fails → the content check cannot pass → a LOGGED fail-open to today's
# behaviour: `IMAGE_VERIFY_PREP: anon_config=unavailable` reaches journald, the verify still runs
# (against the deploy config, as before #8036), and the deploy completes.
T1A_DIR="$(mktemp -d)"
seed_canary_deploy_cfg "$T1A_DIR"
run_cosign_anon_capture "$T1A_DIR" "export SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=all"
T1A_DC="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$T1A_DIR/cosign.args" | sed -n '1p')"
TOTAL=$((TOTAL + 1))
if grep -qF 'IMAGE_VERIFY_PREP: anon_config=unavailable' "$T1A_DIR/logger.txt" \
   && [[ "$T1A_DC" == "$T1A_DIR/deploy-cfg" && -f "$T1A_DIR/deploy-cfg/config.json" && "$(cat "$T1A_DIR/rc")" == "0" ]] \
   && ! grep -qF 'anon_config=unavailable' "$T1A_DIR/out.txt"; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-5 content check fails → logged fail-open (anon_config=unavailable via logger only), verify still runs, deploy exits 0 (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-5 fail-open (dc=$T1A_DC rc=$(cat "$T1A_DIR/rc"))"; sed 's/^/        /' "$T1A_DIR/logger.txt" | grep -F IMAGE_VERIFY || true
fi
rm -rf "$T1A_DIR"

# T-1a-5c: the CONTENT check, driven on its own. The fallback dir is a real, absolute, non-symlink
# directory that cannot be wiped or rewritten (0555, so the recreate fails) and still holds a
# credential. Every structural check passes; only the byte comparison stands between the canary
# and the verifier-image pull. As root, DAC override lets the wipe succeed, so the row is skipped.
if [[ "$(id -u)" -ne 0 ]]; then
  T1A_DIR="$(mktemp -d)"
  seed_canary_deploy_cfg "$T1A_DIR"
  mkdir -p "$T1A_DIR/deploy-cfg/anon-cosign"
  printf '{"auths":{"ghcr.io":{"auth":"%s"}}}\n' "$COSIGN_ANON_CANARY" > "$T1A_DIR/deploy-cfg/anon-cosign/config.json"
  chmod 555 "$T1A_DIR/deploy-cfg/anon-cosign"
  run_cosign_anon_capture "$T1A_DIR" "export SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=1"
  T1A_DC="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$T1A_DIR/cosign.args" | sed -n '1p')"
  TOTAL=$((TOTAL + 1))
  if [[ -d "$T1A_DIR/deploy-cfg/anon-cosign" && "$T1A_DC" == "$T1A_DIR/deploy-cfg" && "$(cat "$T1A_DIR/rc")" == "0" ]] \
     && grep -qF 'IMAGE_VERIFY_PREP: anon_config=unavailable' "$T1A_DIR/logger.txt"; then
    PASS=$((PASS + 1)); echo "  PASS: T-1a-5c a valid dir with the WRONG content is refused (logged unavailable), never handed to the pull (#8036 1a)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-5c wrong-content anon dir (dc=$T1A_DC rc=$(cat "$T1A_DIR/rc"))"
  fi
  chmod -R u+rwx "$T1A_DIR" 2>/dev/null || true
  rm -rf "$T1A_DIR"
fi

# T-1a-7: the verify `docker run` is the ONE $COSIGN_IMAGE site, and it carries `--quiet` (the cold
# pull's "Unable to find image" line must not reach the stderr classifier) and closes FD 200 (#5062).
T1A7_JOINED="$(awk '/^[[:space:]]*#/ { next } { line = buf $0 } /\\[[:space:]]*$/ { sub(/\\[[:space:]]*$/, "", line); buf = line " "; next } { print line; buf = "" }' "$DEPLOY_SCRIPT" \
  | grep -F '"${verify_env[@]}" docker run ' || true)"
TOTAL=$((TOTAL + 1))
if [[ "$(printf '%s\n' "$T1A7_JOINED" | grep -c .)" == "1" \
      && "$T1A7_JOINED" == *'docker run --rm --network host --quiet '* \
      && "$T1A7_JOINED" == *' >/dev/null 2>"$err" 200>&-; then'* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-7 the one verify docker run carries --quiet and closes FD 200 (#8036 1a, #5062)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-7 verify docker run: --quiet / 200>&- missing, or not exactly one site"
fi
unset T1A7_JOINED

# T-1a-6: verify_image_signature runs inside VERIFIED_REF="$(…)", so its stdout IS the ref the
# deploy runs. Executed (not grepped): the function is extracted and called under the production
# `set -euo pipefail`, against the same docker/logger mocks, on every arm — ok, verify-fail (WARN),
# fallback dir, fail-open. Each capture must be EXACTLY the repo digest: any new stdout line
# anywhere in the new code corrupts it.
T1A6_DIR="$(mktemp -d)"
mkdir -p "$T1A6_DIR/bin" "$T1A6_DIR/deploy-cfg"
create_docker_mock "$T1A6_DIR/bin"
create_mock_logger "$T1A6_DIR/bin"
{
  awk '/^_cosign_anon_cleanup\(\) \{/,/^\}/' "$DEPLOY_SCRIPT"
  awk '/^verify_image_signature\(\) \{/,/^\}/' "$DEPLOY_SCRIPT"
} > "$T1A6_DIR/fn.sh"
cat > "$T1A6_DIR/harness.sh" <<'HARNESS'
set -euo pipefail
LOG_TAG="ci-deploy"; IMAGE_VERIFY_MODE="warn"; ZOT_REGISTRY_URL=""
COSIGN_IMAGE="gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870"
COSIGN_TRUSTED_ROOT_HOST="/nonexistent/trusted_root.json"
COSIGN_IDENTITY_REGEXP='^x$'; COSIGN_OIDC_ISSUER='https://issuer.invalid'
COSIGN_WORKFLOW_REF='refs/heads/main'; COSIGN_WORKFLOW_REPOSITORY='jikig-ai/soleur'
DEPLOY_DOCKER_CONFIG_DIR="$T1A6_DIR/deploy-cfg"; export DOCKER_CONFIG="$DEPLOY_DOCKER_CONFIG_DIR"
GHCR_DOCKER_CONFIG="$DOCKER_CONFIG/config.json"
cosign_verify_event() { :; }
# shellcheck source=/dev/null
. "$T1A6_DIR/fn.sh"
# #8609: the production call site's capture form — rc 3 is the WARN fail-open (runnable, NOT
# verified), which the caller must be able to tell from rc 0 without aborting under set -e.
vrc=0
ref="$(verify_image_signature "ghcr.io/jikig-ai/soleur-web-platform:v1.0.0")" || vrc=$?
printf '%s' "$ref" > "$T1A6_DIR/ref"
printf '%s' "$vrc" > "$T1A6_DIR/vrc"
HARNESS
T1A6_WANT="ghcr.io/jikig-ai/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
T1A6_BAD=""
for _arm in "ok|0|" "verify-fail|3|MOCK_COSIGN_VERIFY_FAIL=1" "fallback|0|SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=1" "fail-open|0|SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=all"; do
  _name="${_arm%%|*}"; _env="${_arm#*|}"; _wvrc="${_env%%|*}"; _env="${_env#*|}"
  rm -f "$T1A6_DIR/ref" "$T1A6_DIR/vrc"
  _hrc=0
  # shellcheck disable=SC2086  # _env is one NAME=value word (or empty) by construction above
  env ${_env:+"$_env"} T1A6_DIR="$T1A6_DIR" PATH="$T1A6_DIR/bin:$TEST_PATH_BASE" \
    bash "$T1A6_DIR/harness.sh" >/dev/null 2>&1 || _hrc=$?
  _got="$(cat "$T1A6_DIR/ref" 2>/dev/null || true)"
  _gvrc="$(cat "$T1A6_DIR/vrc" 2>/dev/null || true)"
  if [[ "$_hrc" -ne 0 || "$_got" != "$T1A6_WANT" || "$_gvrc" != "$_wvrc" ]]; then T1A6_BAD="${T1A6_BAD} ${_name}(rc=${_hrc} verify_rc=${_gvrc} want=${_wvrc} ref=[${_got}])"; fi
done
TOTAL=$((TOTAL + 1))
if [[ -z "$T1A6_BAD" && -s "$T1A6_DIR/fn.sh" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-6 VERIFIED_REF is exactly the repo digest on the ok / verify-fail / fallback / fail-open arms — no new stdout (#8036 1a); verify-fail alone returns 3 (#8609)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-6 VERIFIED_REF corrupted or harness aborted:${T1A6_BAD}"
fi
rm -rf "$T1A6_DIR"
unset _arm _name _env _hrc _got

# Guard 2 — set identity: every docker invocation in ci-deploy.sh that names $COSIGN_IMAGE is
# the ONE verify run, and it carries the anonymous-config env prefix. Continuation lines are
# JOINED first (the image sits on a continuation line of the `docker run`), whole-line comments
# and the `readonly COSIGN_IMAGE=` declaration are excluded, and the remaining references are
# counted. A second pull/run site added later is a second member and fails here until it is
# routed through the same prefix. The one sanctioned exception, the fail-open, must be LOGGED.
G2_JOINED="$(awk '
  /^[[:space:]]*#/ { next }
  { line = buf $0 }
  /\\[[:space:]]*$/ { sub(/\\[[:space:]]*$/, "", line); buf = line " "; next }
  { print line; buf = "" }
' "$DEPLOY_SCRIPT")"
G2_REFS="$(printf '%s\n' "$G2_JOINED" | grep -E '\$\{?COSIGN_IMAGE\}?' | grep -vE '^[[:space:]]*readonly[[:space:]]+COSIGN_IMAGE=' || true)"
G2_N="$(printf '%s' "$G2_REFS" | grep -c . || true)"
TOTAL=$((TOTAL + 1))
# Glob matches, not `printf | grep -q`: under pipefail an early-exiting `grep -q` SIGPIPEs the
# printf of this multi-KB string and the row flakes RED (observed once while writing it).
if [[ "$G2_N" == "1" \
      && "$G2_REFS" == *'"${verify_env[@]}" docker run --rm --network host'* \
      && "$G2_JOINED" == *'verify_env+=("DOCKER_CONFIG=$anon_dir")'* \
      && "$G2_JOINED" == *'logger -t "$LOG_TAG" "IMAGE_VERIFY_PREP: anon_config=unavailable'* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: Guard 2 set identity: exactly one \$COSIGN_IMAGE docker site, carrying the anonymous-config prefix; fail-open is logged (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: Guard 2 set identity: $G2_N \$COSIGN_IMAGE site(s), or the prefix / logged fail-open is missing (#8036 1a)"
  printf '%s\n' "$G2_REFS" | cut -c1-160 | sed 's/^/        /'
fi
unset G2_JOINED G2_REFS G2_N

# ADR-087 rejects widening the shared container egress allowlist — ghcr.io reach is
# confined to the ephemeral host-net verifier. Guard against a regression that adds
# ghcr.io back into cron-egress-allowlist.txt.
assert_no_ghcr_allowlist_widening() {
  TOTAL=$((TOTAL + 1))
  local allowlist
  allowlist="$(dirname "$DEPLOY_SCRIPT")/cron-egress-allowlist.txt"
  if [[ -f "$allowlist" ]] && grep -qiE '(^|[^a-z0-9.-])ghcr\.io' "$allowlist"; then
    FAIL=$((FAIL + 1)); echo "  FAIL: ghcr.io must NOT be in cron-egress-allowlist.txt (ADR-087 host-net design) (#6005)"
  else
    PASS=$((PASS + 1)); echo "  PASS: ghcr.io absent from cron-egress-allowlist.txt (ADR-087 — no container allowlist widening) (#6005)"
  fi
}
assert_no_ghcr_allowlist_widening

# AC (#6129): the default is ENFORCE, flipped after the #6122 zot soak passed. warn is an
# explicit override only; a revert to a warn default must red here.
TOTAL=$((TOTAL + 1))
if grep -qE '^IMAGE_VERIFY_MODE="\$\{IMAGE_VERIFY_MODE:-enforce\}"' "$DEPLOY_SCRIPT" \
   && grep -qE '^case "\$IMAGE_VERIFY_MODE" in enforce\|warn\) ;; \*\) IMAGE_VERIFY_MODE=enforce ;; esac$' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1)); echo "  PASS: IMAGE_VERIFY_MODE default is 'enforce' and an unknown value fails closed (#6129)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: IMAGE_VERIFY_MODE default must be 'enforce' (#6129)"
fi

echo ""
echo "--- AppArmor profile on docker run ---"

assert_apparmor_profile() {
  # Verify that docker run commands include --security-opt apparmor=soleur-bwrap
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    run_deploy "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # Check that all DOCKER_RUN_ARGS lines contain apparmor=soleur-bwrap
  local run_lines
  run_lines=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -v ':/plugin-mount' || true)

  if [[ -z "$run_lines" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_RUN_ARGS lines found)"
    echo "        output: $output"
    return
  fi

  local all_have_apparmor=true
  while IFS= read -r line; do
    if ! printf '%s\n' "$line" | grep -cF "apparmor=soleur-bwrap" >/dev/null; then
      all_have_apparmor=false
      break
    fi
  done <<< "$run_lines"

  if [[ "$all_have_apparmor" == "true" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (docker run missing --security-opt apparmor=soleur-bwrap)"
    echo "        docker run lines:"
    printf '%s\n' "$run_lines" | head -5
  fi
}

assert_apparmor_profile "web-platform: docker run has apparmor=soleur-bwrap" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- Inngest link on docker run (#10136, Guard 1: the resolver chokepoint) ---"

# Default path (flag absent): BOTH app starts carry the resolver's http value, the CA env and the read-only CA volume, and the
# resolver wrote the placeholder + link env under the scratch dir. The unit suite (inngest-link-resolver.test.sh) owns the
# flag/CA/self-gate matrix; these rows prove the WIRING into the real deploy flow.
TOTAL=$((TOTAL + 1))
IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace"; rm -f "$INNGEST_LINK_DIR"/inngest-*; rmdir "$INNGEST_LINK_DIR" 2>/dev/null || true; run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
IL_RUNS=$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)
IL_OK=1
[[ "$IL_RUNS" -eq 2 ]] || IL_OK=0
[[ "$(printf '%s\n' "$IL_OUT" | grep '^DOCKER_RUN_ARGS:' | grep -cF -- '-e INNGEST_BASE_URL=http://10.0.1.40:8288')" -eq 2 ]] || IL_OK=0
[[ "$(printf '%s\n' "$IL_OUT" | grep '^DOCKER_RUN_ARGS:' | grep -cF -- '-e NODE_EXTRA_CA_CERTS=/etc/soleur/inngest-ca.pem')" -eq 2 ]] || IL_OK=0
[[ "$(printf '%s\n' "$IL_OUT" | grep '^DOCKER_RUN_ARGS:' | grep -cF -- '-v /mnt/data/inngest-link/inngest-ca.pem:/etc/soleur/inngest-ca.pem:ro')" -eq 2 ]] || IL_OK=0
[[ -f "$INNGEST_LINK_DIR/inngest-ca.pem" && ! -s "$INNGEST_LINK_DIR/inngest-ca.pem" ]] || IL_OK=0
[[ "$(cat "$INNGEST_LINK_DIR/inngest-link.env" 2>/dev/null)" == $'INNGEST_LINK_URL=http://10.0.1.40:8288\nINNGEST_LINK_SCHEME=http\nINNGEST_LINK_CACERT=' ]] || IL_OK=0
if [[ "$IL_OK" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: flag absent: canary + prod get INNGEST_BASE_URL=http://10.0.1.40:8288, NODE_EXTRA_CA_CERTS and the :ro CA volume; placeholder + http link env written"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: flag absent wiring (rc=$IL_RC runs=$IL_RUNS)"; printf '%s\n' "$IL_OUT" | grep -E 'DOCKER_RUN_ARGS|INNGEST_LINK|DEPLOY_ABORT' | head -6
fi

# Flag on, the CA secret unusable (the mock serves a non-PEM value): the deploy FAILS before any container is touched - no
# `docker run`, no stop of the serving container, no http downgrade - and the reason names the resolver.
TOTAL=$((TOTAL + 1))
IL_DIR=$(mktemp -d)
printf 'DOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nINNGEST_LINK_TLS=1\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n' > "$IL_DIR/prd.env"
IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_GAK_PRD_BODY="$IL_DIR/prd.env" CI_DEPLOY_STATE="$IL_DIR/state.json"; run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
IL_OK=1
[[ "$IL_RC" -ne 0 ]] || IL_OK=0
[[ "$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)" -eq 0 ]] || IL_OK=0
[[ "$(jq -r '.reason' "$IL_DIR/state.json" 2>/dev/null)" == inngest_link_ca_invalid ]] || IL_OK=0
if [[ "$IL_OK" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: flag on + unusable CA: exit non-zero, reason=inngest_link_ca_invalid, no docker run (the old container keeps serving)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: flag on + unusable CA (rc=$IL_RC reason=$(jq -r '.reason' "$IL_DIR/state.json" 2>/dev/null))"; printf '%s\n' "$IL_OUT" | grep -E 'DOCKER_|DEPLOY_ABORT|INNGEST_LINK' | head -6
fi

# A snapshot bound to another project (a mis-bound token) fails the deploy instead of reading "flag absent".
TOTAL=$((TOTAL + 1))
printf 'DOPPLER_PROJECT=soleur-inngest\nDOPPLER_CONFIG=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n' > "$IL_DIR/prd.env"
IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_GAK_PRD_BODY="$IL_DIR/prd.env" CI_DEPLOY_STATE="$IL_DIR/state2.json"; run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
if [[ "$IL_RC" -ne 0 && "$(jq -r '.reason' "$IL_DIR/state2.json" 2>/dev/null)" == inngest_link_scope_mismatch && "$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: a snapshot bound to another Doppler project fails the deploy (reason=inngest_link_scope_mismatch), no docker run"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: scope guard wiring (rc=$IL_RC reason=$(jq -r '.reason' "$IL_DIR/state2.json" 2>/dev/null))"
fi
rm -rf "$IL_DIR"

# --- the flag-ON path and the new trust-anchor ordering through the REAL deploy flow (resolver + canary layer 5 + both docker runs) ---
# A throwaway CA:FALSE certificate with the real profile (synthesized here, never committed; cq-test-fixtures-synthesized-only).
IL_DIR=$(mktemp -d)
IL_CERT_OK=0
if command -v openssl >/dev/null 2>&1 \
   && openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$IL_DIR/k.pem" -out "$IL_DIR/good.pem" -days 30 -subj /CN=il-test \
        -addext subjectAltName=IP:10.0.1.40 -addext basicConstraints=critical,CA:FALSE -addext extendedKeyUsage=serverAuth >/dev/null 2>&1 \
   && printf 'keyUsage=keyCertSign\n' > "$IL_DIR/kcs.ext" \
   && openssl req -new -key "$IL_DIR/k.pem" -out "$IL_DIR/kcs.csr" -subj /CN=il-kcs >/dev/null 2>&1 \
   && openssl x509 -req -in "$IL_DIR/kcs.csr" -signkey "$IL_DIR/k.pem" -out "$IL_DIR/kcs.pem" -days 30 -extfile "$IL_DIR/kcs.ext" >/dev/null 2>&1; then
  IL_CERT_OK=1
fi
IL_GOOD_B64="$(base64 -w0 < "$IL_DIR/good.pem" 2>/dev/null)"
IL_KCS_B64="$(base64 -w0 < "$IL_DIR/kcs.pem" 2>/dev/null)"
IL_GOOD_FP="$(openssl x509 -in "$IL_DIR/good.pem" -noout -fingerprint -sha256 2>/dev/null)"

# il_deploy <label> <flag line or ''> <ca b64 or ''> [extra KEY=VALUE env for the deploy subshell...]
# Sets IL_OUT, IL_RC, IL_RUNLOG (the docker run lines), IL_LOG (logger capture), IL_STATE (state json path).
il_deploy() {
  local label="$1" flag="$2" ca="$3"; shift 3
  rm -rf "$INNGEST_LINK_DIR"
  if [[ -n "${IL_PRESEED_CA:-}" ]]; then mkdir -p "$INNGEST_LINK_DIR"; cp "$IL_PRESEED_CA" "$INNGEST_LINK_DIR/inngest-ca.pem"; fi
  IL_STATE="$IL_DIR/$label.state"; IL_RUNLOG="$IL_DIR/$label.runs"; IL_LOG="$IL_DIR/$label.log"
  : > "$IL_RUNLOG"; : > "$IL_LOG"; rm -f "$IL_RUNLOG".eff* "$IL_RUNLOG".inspect
  {
    printf 'KEY=value\nDOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nDOPPLER_ENVIRONMENT=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n'
    [[ -n "$flag" ]] && printf '%s\n' "$flag"
    [[ -n "$ca" ]] && printf 'INNGEST_TLS_CA=%s\n' "$ca"
    # IL_SNAP_EXTRA: extra snapshot lines (newline-separated), e.g. a pinned INNGEST_BASE_URL the Doppler config carries
    [[ -n "${IL_SNAP_EXTRA:-}" ]] && printf '%s\n' "$IL_SNAP_EXTRA"
  } > "$IL_DIR/$label.env"
  IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_CANARY=1 MOCK_IL_RUN_LOG="$IL_RUNLOG" MOCK_GAK_PRD_BODY="$IL_DIR/$label.env" \
      CI_DEPLOY_STATE="$IL_STATE" MOCK_LOGGER_CAPTURE_FILE="$IL_LOG" "$@"
      run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
}
il_runs() { grep -c '^' "$IL_RUNLOG" || true; }
il_url_clean() { # <expected url>: every docker run line has EXACTLY ONE INNGEST_BASE_URL, equal to <expected>, and no other scheme survived
  local n; n="$(il_runs)"
  [[ "$n" -ge 1 ]] || return 1
  [[ "$(grep -c -- "-e INNGEST_BASE_URL=$1 " "$IL_RUNLOG")" -eq "$n" ]] || return 1
  [[ "$(grep -o -- 'INNGEST_BASE_URL=' "$IL_RUNLOG" | wc -l | tr -d ' ')" -eq "$n" ]] || return 1
}
# il_effective_clean <url> <ca path>: every run in the log (canary and prod) carries, in its EFFECTIVE env (<log>.eff<N>: the env-file
# lines plus the -e pairs, as Docker keeps them), exactly one INNGEST_BASE_URL= equal to <url> and exactly one NODE_EXTRA_CA_CERTS=
# equal to <ca path>. il_url_clean reads the -e flags only; this is the view `docker inspect` reports.
il_effective_clean() {
  local n i f; n="$(il_runs)"
  [[ "$n" -ge 1 ]] || return 1
  for ((i = 1; i <= n; i++)); do
    f="$IL_RUNLOG.eff$i"
    [[ -r "$f" ]] || return 1
    [[ "$(grep -c '^INNGEST_BASE_URL=' "$f")" -eq 1 && "$(grep -cxF "INNGEST_BASE_URL=$1" "$f")" -eq 1 ]] || return 1
    [[ "$(grep -c '^NODE_EXTRA_CA_CERTS=' "$f")" -eq 1 && "$(grep -cxF "NODE_EXTRA_CA_CERTS=$2" "$f")" -eq 1 ]] || return 1
  done
}

TOTAL=$((TOTAL + 1))
if [[ "$IL_CERT_OK" -ne 1 ]]; then
  FAIL=$((FAIL + 1)); echo "  FAIL: IL flag-on rows need openssl to synthesize the throwaway certificates"
else
  il_deploy on "INNGEST_LINK_TLS=1" "$IL_GOOD_B64"
  IL_OK=1
  [[ "$IL_RC" -eq 0 ]] || IL_OK=0
  [[ "$(il_runs)" -eq 2 ]] || IL_OK=0
  il_url_clean "https://10.0.1.40:8443" || IL_OK=0
  grep -qF 'http://10.0.1.40:8288' "$IL_RUNLOG" && IL_OK=0
  grep -qF 'class=canary_ok' "$IL_LOG" || IL_OK=0
  grep -qF 'class=resolved level=info state=https_flag scheme=https' "$IL_LOG" || IL_OK=0
  [[ "$(cat "$INNGEST_LINK_DIR/inngest-link.env" 2>/dev/null)" == "INNGEST_LINK_URL=https://10.0.1.40:8443"$'\n'"INNGEST_LINK_SCHEME=https"$'\n'"INNGEST_LINK_CACERT=$INNGEST_LINK_DIR/inngest-ca.pem" ]] || IL_OK=0
  [[ "$(openssl x509 -in "$INNGEST_LINK_DIR/inngest-ca.pem" -noout -fingerprint -sha256 2>/dev/null)" == "$IL_GOOD_FP" ]] || IL_OK=0
  [[ "$(cat "$INNGEST_LINK_DIR/last-scheme" 2>/dev/null)" == https ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + valid CA: canary AND prod run with INNGEST_BASE_URL=https://10.0.1.40:8443 exactly once (not clobbered), canary layer 5 passed, CA installed, last-scheme=https"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: flag-on happy path (rc=$IL_RC runs=$(il_runs))"; grep -o -- '-e INNGEST_BASE_URL=[^ ]*' "$IL_RUNLOG" | head -4; grep -E 'INNGEST_LINK|DEPLOY_ABORT' "$IL_LOG" | head -6
  fi

  # the canary result is HONOURED: a negative control that is accepted (a container trusting everything) ends the deploy before the swap
  TOTAL=$((TOTAL + 1))
  il_deploy neg "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_IL_NEG=inngest_link_canary_neg=accepted
  IL_OK=1
  [[ "$IL_RC" -ne 0 ]] || IL_OK=0
  [[ "$(il_runs)" -eq 1 ]] || IL_OK=0   # the canary only: no production container was started
  grep -qF 'class=canary_failed level=error check=negative_control cause=accepted' "$IL_LOG" || IL_OK=0
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == canary_inngest_link_failed ]] || IL_OK=0
  [[ ! -e "$INNGEST_LINK_DIR/last-scheme" ]] || IL_OK=0   # the scheme is recorded only after the production container started
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + negative control accepted: deploy fails (reason=canary_inngest_link_failed), only the canary was started, last-scheme not recorded, event carries check=negative_control cause=accepted"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: canary result not honoured (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"
  fi

  TOTAL=$((TOTAL + 1))
  il_deploy pos "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" "MOCK_IL_POS=inngest_link_canary health=fail:ECONNREFUSED events=ok send=ok registry=ok"
  IL_OK=1
  [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 1 ]] || IL_OK=0
  grep -qF 'class=canary_failed level=error check=health cause=ECONNREFUSED' "$IL_LOG" || IL_OK=0
  # a failing in-container check keeps the generic reason; only the inspect check carries canary_inngest_link_inspect_failed
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == canary_inngest_link_failed ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + a failing in-container check: deploy fails before the swap, the event names check=health cause=ECONNREFUSED"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: failing positive check not honoured (rc=$IL_RC runs=$(il_runs))"
  fi

  # --- #10934: the self-gate failure event names the stage the LAST attempt reached (phase=, tcp=, tls=, verify=) ---
  # End to end through the real deploy flow with the unified curl mock answering from the shared measured profile table. req_reset is
  # the incident signature (rc 56, TLS completed and verified, no HTTP status): the gate fails (3 attempts), nothing is started, the
  # reason stays the constant token, and the ONE event line is exactly the anchored grammar with phase=request tcp=3 tls=3 verify=0.
  TOTAL=$((TOTAL + 1))
  rm -f "$CURL_W_SENTINEL"
  il_deploy sg-reset "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_IL_SELFGATE_PROFILE=req_reset
  IL_SG_LINE="$(grep -F 'class=selfgate_failed' "$IL_LOG" | sed -E 's/^-t [^ ]+ //' || true)"
  IL_OK=1
  [[ "$IL_RC" -ne 0 ]] || IL_OK=0
  [[ "$(il_runs)" -eq 0 ]] || IL_OK=0   # no container of any kind was started
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == inngest_link_selfgate_failed ]] || IL_OK=0
  [[ "$(printf '%s\n' "$IL_SG_LINE" | grep -c '^')" -eq 1 ]] || IL_OK=0
  [[ "$IL_SG_LINE" == 'INNGEST_LINK: class=selfgate_failed level=error rc=56 http=000 attempts=3 phase=request tcp=3 tls=3 verify=0' ]] || IL_OK=0
  # CTO R2: the stage is ALSO a closed-enum key of the deploy state (the run-log reason stays the constant token above)
  [[ "$(jq -r '.inngest_link_selfgate_phase' "$IL_STATE" 2>/dev/null)" == request ]] || IL_OK=0
  [[ ! -e "$CURL_W_SENTINEL" ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + the incident signature (TLS verified, rc 56): deploy fails (reason=inngest_link_selfgate_failed), no docker run, the event reads phase=request tcp=3 tls=3 verify=0, and the deploy state carries inngest_link_selfgate_phase=request"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: self-gate failure event (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null) state_phase=$(jq -r '.inngest_link_selfgate_phase' "$IL_STATE" 2>/dev/null)) line=[$IL_SG_LINE] sentinel=$(head -n1 "$CURL_W_SENTINEL" 2>/dev/null)"
  fi

  # a healthy listener whose -w line is SHORT (rc 0, code 200, the later fields missing) still passes the gate: the verdict is decided
  # from the exit code and the first token before any other field is looked at
  TOTAL=$((TOTAL + 1))
  rm -f "$CURL_W_SENTINEL"
  il_deploy sg-short "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_IL_SELFGATE_PROFILE=raw_short3@0
  IL_OK=1
  [[ "$IL_RC" -eq 0 ]] || IL_OK=0
  [[ "$(il_runs)" -eq 2 ]] || IL_OK=0   # the canary and the production container were started: the gate passed
  il_url_clean "https://10.0.1.40:8443" || IL_OK=0
  grep -qF 'class=selfgate_failed' "$IL_LOG" && IL_OK=0
  # a passing gate leaves no phase key in the deploy state (ABSENT, the cat-deploy-state convention)
  [[ "$(jq 'has("inngest_link_selfgate_phase")' "$IL_STATE" 2>/dev/null)" == false ]] || IL_OK=0
  [[ ! -e "$CURL_W_SENTINEL" ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + a healthy listener with a short -w line (rc 0, code 200): the gate passes, both containers start, and the deploy state has no inngest_link_selfgate_phase key"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: a short -w line from a healthy listener (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"; grep -E 'selfgate' "$IL_LOG" | head -3
  fi

  # flag ABSENT: the canary layer is a no-op even when the container mock would fail every check, and the value stays http, once per run
  TOTAL=$((TOTAL + 1))
  il_deploy off "" "$IL_GOOD_B64" MOCK_IL_NEG=inngest_link_canary_neg=accepted "MOCK_IL_POS=garbage"
  IL_OK=1
  [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 ]] || IL_OK=0
  il_url_clean "http://10.0.1.40:8288" || IL_OK=0
  grep -qE 'class=canary_(ok|failed)' "$IL_LOG" && IL_OK=0
  # security F1: the Doppler CA is neither read from the snapshot nor installed with the flag absent
  [[ -f "$INNGEST_LINK_DIR/inngest-ca.pem" && ! -s "$INNGEST_LINK_DIR/inngest-ca.pem" ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag absent: canary layer 5 does not run, both runs keep INNGEST_BASE_URL=http://10.0.1.40:8288 once, the snapshot CA is NOT installed (empty placeholder)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: flag-absent wiring with a hostile container mock (rc=$IL_RC runs=$(il_runs))"; grep -o -- '-e INNGEST_BASE_URL=[^ ]*' "$IL_RUNLOG" | head -4
  fi

  # a hostile CA in the snapshot (keyCertSign, no basicConstraints) cannot fail - or reach - a flag-absent deploy
  TOTAL=$((TOTAL + 1))
  il_deploy hostile "" "$IL_KCS_B64"
  if [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 && ! -s "$INNGEST_LINK_DIR/inngest-ca.pem" ]] && ! grep -qF 'class=ca_invalid' "$IL_LOG"; then
    PASS=$((PASS + 1)); echo "  PASS: flag absent + hostile snapshot CA: the deploy succeeds and nothing is installed or even validated"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: hostile CA touched a flag-absent deploy (rc=$IL_RC runs=$(il_runs))"
  fi

  # flag on + the same hostile CA: refused by the validator, nothing started
  TOTAL=$((TOTAL + 1))
  il_deploy hostile-on "INNGEST_LINK_TLS=1" "$IL_KCS_B64"
  if [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 0 && "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == inngest_link_ca_invalid ]] && grep -qF 'class=ca_invalid level=error' "$IL_LOG" && grep -qF 'why=ca' "$IL_LOG"; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + keyCertSign CA: refused (reason=inngest_link_ca_invalid why=ca), no container started"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: hostile CA with the flag on (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"
  fi

  # --- #10136: the canary inspect check sees the EFFECTIVE env (env-file lines plus -e pairs, as Docker keeps them) ---
  # T1: the Doppler snapshot carries its own INNGEST_BASE_URL. Docker keeps both entries in Config.Env, so without the env-file scrub
  # the canary's inspect check counts 2 and fails with the cause unnamed. Both the flag-on and the flag-off deploy must run the
  # scrub (one code path), and every run (canary and prod) must carry exactly one of each pinned name in its effective env.
  for IL_ARM in on off; do
    TOTAL=$((TOTAL + 1))
    if [[ "$IL_ARM" == on ]]; then IL_T1_FLAG="INNGEST_LINK_TLS=1"; IL_T1_URL="https://10.0.1.40:8443"; else IL_T1_FLAG=""; IL_T1_URL="http://10.0.1.40:8288"; fi
    IL_SNAP_EXTRA="INNGEST_BASE_URL=http://10.0.1.40:8288" il_deploy "t1-$IL_ARM" "$IL_T1_FLAG" "$IL_GOOD_B64"
    IL_OK=1
    [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 ]] || IL_OK=0
    il_effective_clean "$IL_T1_URL" "/etc/soleur/inngest-ca.pem" || IL_OK=0
    grep -qE 'class=env_scrubbed level=info removed=1$' "$IL_LOG" || IL_OK=0
    # the scrub removes the two pinned names only: every other snapshot line reaches the container
    grep -qx 'KEY=value' "$IL_RUNLOG.eff1" && grep -q '^INNGEST_TLS_CA=' "$IL_RUNLOG.eff1" || IL_OK=0
    if [[ "$IL_ARM" == on ]]; then
      grep -qx 'INNGEST_LINK_TLS=1' "$IL_RUNLOG.eff1" || IL_OK=0
      grep -qF 'class=canary_ok' "$IL_LOG" || IL_OK=0
      # harness sentinel: the mocked inspect must carry the env-file lines (a mock that reported the -e pairs only would make this row vacuous)
      grep -qx 'KEY=value' "$IL_RUNLOG.inspect" || IL_OK=0
    fi
    if [[ "$IL_OK" -eq 1 ]]; then
      PASS=$((PASS + 1)); echo "  PASS: snapshot pins INNGEST_BASE_URL (flag $IL_ARM): scrubbed (env_scrubbed removed=1), canary and prod each carry exactly one INNGEST_BASE_URL and one NODE_EXTRA_CA_CERTS in their effective env"
    else
      FAIL=$((FAIL + 1)); echo "  FAIL: snapshot-pinned INNGEST_BASE_URL (flag $IL_ARM; rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"; grep -E 'INNGEST_LINK' "$IL_LOG" | head -4
    fi
  done

  # T3 (characterization): a NODE_EXTRA_CA_CERTS line in the snapshot is the existing overlay refusal, before any container starts
  TOTAL=$((TOTAL + 1))
  IL_SNAP_EXTRA="NODE_EXTRA_CA_CERTS=/tmp/x" il_deploy t3 "INNGEST_LINK_TLS=1" "$IL_GOOD_B64"
  if [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 0 && "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == github_app_key_env_hijack ]]; then
    PASS=$((PASS + 1)); echo "  PASS: snapshot NODE_EXTRA_CA_CERTS: refused by the overlay (github_app_key_env_hijack), no container started"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: snapshot NODE_EXTRA_CA_CERTS not refused (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"
  fi

  # T5: strictness is kept - a REAL duplicate (a second http URL reaching the canary's Config.Env) still fails the canary, and the event names why
  TOTAL=$((TOTAL + 1))
  il_deploy t5 "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" "MOCK_IL_INSPECT_EXTRA=INNGEST_BASE_URL=http://10.0.1.40:8288"
  IL_OK=1
  [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 1 ]] || IL_OK=0
  grep -qF 'class=canary_failed level=error check=inspect cause=url_count url_lines=2 url_https=1 ca_lines=1 ca_ok=1' "$IL_LOG" || IL_OK=0
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == canary_inngest_link_inspect_failed ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: a real duplicate INNGEST_BASE_URL still fails the canary: check=inspect cause=url_count with the counts, reason canary_inngest_link_inspect_failed, only the canary started"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: real duplicate not named (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"; grep -E 'check=inspect' "$IL_LOG" | head -3
  fi

  # T6: a failed `docker inspect` is its own cause - never "none", never a wrong count
  TOTAL=$((TOTAL + 1))
  il_deploy t6 "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_IL_INSPECT_FAIL=1
  IL_OK=1
  [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 1 ]] || IL_OK=0
  grep -qF 'class=canary_failed level=error check=inspect cause=inspect_failed url_lines=0 url_https=0 ca_lines=0 ca_ok=0' "$IL_LOG" || IL_OK=0
  grep -qF 'cause=none' "$IL_LOG" && IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: docker inspect failing: check=inspect cause=inspect_failed with zero counts, no cause=none"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: failed inspect not named (rc=$IL_RC runs=$(il_runs))"; grep -E 'check=inspect' "$IL_LOG" | head -3
  fi

  # T8a / T8b: the scrub cannot write. A strict (flag on) deploy aborts before any container starts; a non-strict one logs the error
  # and continues with the env-file untouched, so a persistent scrub fault can never block a rollback or a hotfix.
  TOTAL=$((TOTAL + 1))
  IL_SNAP_EXTRA="INNGEST_BASE_URL=http://10.0.1.99:8288" il_deploy t8a "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_SCRUB_MKTEMP_FAIL=1
  IL_OK=1
  [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 0 ]] || IL_OK=0
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == inngest_env_scrub_failed ]] || IL_OK=0
  grep -qE 'class=env_scrub_failed level=error stage=write$' "$IL_LOG" || IL_OK=0
  # the Better Stack copy of the abort (the logger line), not only the state reason
  grep -qF 'DEPLOY_ABORT: the env-file scrub failed (inngest_env_scrub_failed)' "$IL_LOG" || IL_OK=0
  [[ ! -e "$INNGEST_LINK_DIR/last-scheme" ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + scrub cannot write: aborts (reason=inngest_env_scrub_failed, stage=write), no container started, last-scheme not recorded"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: strict scrub failure not an abort (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"
  fi
  TOTAL=$((TOTAL + 1))
  IL_SNAP_EXTRA="INNGEST_BASE_URL=http://10.0.1.99:8288" il_deploy t8b "" "$IL_GOOD_B64" MOCK_SCRUB_MKTEMP_FAIL=1
  IL_OK=1
  [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 ]] || IL_OK=0
  grep -qE 'class=env_scrub_failed level=error stage=write$' "$IL_LOG" || IL_OK=0
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" != inngest_env_scrub_failed ]] || IL_OK=0
  # the env-file reached the containers unchanged: the snapshot's own line is still there (the -e pair follows it)
  grep -qxF 'INNGEST_BASE_URL=http://10.0.1.99:8288' "$IL_RUNLOG.eff1" || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag off + scrub cannot write: the error is logged and the deploy continues with the env-file unchanged"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: non-strict scrub failure blocked or changed the deploy (rc=$IL_RC runs=$(il_runs))"
  fi

  # userimpact F1: a snapshot WITHOUT the Doppler metadata lines must not fail every deploy while the flag is absent
  TOTAL=$((TOTAL + 1))
  printf 'KEY=value\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n' > "$IL_DIR/nometa.env"
  rm -rf "$INNGEST_LINK_DIR"; : > "$IL_DIR/nometa.runs"; : > "$IL_DIR/nometa.log"
  IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_RUN_LOG="$IL_DIR/nometa.runs" MOCK_GAK_PRD_BODY="$IL_DIR/nometa.env" CI_DEPLOY_STATE="$IL_DIR/nometa.state" MOCK_LOGGER_CAPTURE_FILE="$IL_DIR/nometa.log"
      run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
  if [[ "$IL_RC" -eq 0 && "$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)" -eq 2 ]] && grep -qF 'class=scope_unverified level=warning' "$IL_DIR/nometa.log"; then
    PASS=$((PASS + 1)); echo "  PASS: snapshot without DOPPLER_PROJECT/CONFIG lines + flag absent: the deploy proceeds on http with a scope_unverified warning"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: a metadata-less snapshot broke the flag-absent deploy (rc=$IL_RC)"
  fi

  # on->off: the stale pinned CA is emptied only AFTER the new container started. A canary that fails (the old https container is still
  # the live one) leaves the OLD bytes at the path, so a restart of that container still mounts the pin; a successful deploy empties it.
  TOTAL=$((TOTAL + 1))
  IL_PRESEED_CA="$IL_DIR/good.pem" il_deploy stale-fail "" "" MOCK_CURL_CANARY_FAIL=1
  if [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 1 ]] && [[ "$(openssl x509 -in "$INNGEST_LINK_DIR/inngest-ca.pem" -noout -fingerprint -sha256 2>/dev/null)" == "$IL_GOOD_FP" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag off + canary fails: the previously pinned CA is still at the bind-source path (the live https container's restart keeps its trust anchor)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: the stale pinned CA was reset before the production container started (rc=$IL_RC runs=$(il_runs) size=$(wc -c < "$INNGEST_LINK_DIR/inngest-ca.pem" 2>/dev/null))"
  fi
  TOTAL=$((TOTAL + 1))
  IL_PRESEED_CA="$IL_DIR/good.pem" il_deploy stale-ok "" ""
  if [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 && -f "$INNGEST_LINK_DIR/inngest-ca.pem" && ! -s "$INNGEST_LINK_DIR/inngest-ca.pem" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag off + successful deploy: the stale pinned CA is replaced by the empty placeholder after the production container started"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: the stale pinned CA survived a successful flag-off deploy (rc=$IL_RC runs=$(il_runs) size=$(wc -c < "$INNGEST_LINK_DIR/inngest-ca.pem" 2>/dev/null))"
  fi

  # security P2: a metadata-less snapshot with the flag absent on a host that last ran https is a wrong-token/partial download,
  # not an `off`: the deploy FAILS CLOSED (no container started) and the evidence in last-scheme survives
  TOTAL=$((TOTAL + 1))
  printf 'KEY=value\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n' > "$IL_DIR/partial.env"
  rm -rf "$INNGEST_LINK_DIR"; mkdir -p "$INNGEST_LINK_DIR"; printf 'https\n' > "$INNGEST_LINK_DIR/last-scheme"
  : > "$IL_DIR/partial.runs"; : > "$IL_DIR/partial.log"
  IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_RUN_LOG="$IL_DIR/partial.runs" MOCK_GAK_PRD_BODY="$IL_DIR/partial.env" CI_DEPLOY_STATE="$IL_DIR/partial.state" MOCK_LOGGER_CAPTURE_FILE="$IL_DIR/partial.log"
      run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
  if [[ "$IL_RC" -ne 0 && "$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)" -eq 0 \
        && "$(jq -r '.reason' "$IL_DIR/partial.state" 2>/dev/null)" == inngest_link_scope_mismatch \
        && "$(cat "$INNGEST_LINK_DIR/last-scheme" 2>/dev/null)" == https ]] && grep -qF 'field=unverified previous=https' "$IL_DIR/partial.log"; then
    PASS=$((PASS + 1)); echo "  PASS: unverifiable scope + flag absent + last-scheme=https: the deploy fails closed (inngest_link_scope_mismatch), no container started, last-scheme untouched"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: unverified scope after https did not fail closed (rc=$IL_RC reason=$(jq -r '.reason' "$IL_DIR/partial.state" 2>/dev/null))"
  fi

  # security F4: https -> http is signalled through the real flow (first run and http->http are covered by the unit suite)
  TOTAL=$((TOTAL + 1))
  il_deploy down "" ""
  : > "$IL_DIR/down.log"; mkdir -p "$INNGEST_LINK_DIR"; printf 'https\n' > "$INNGEST_LINK_DIR/last-scheme"
  IL_STATE="$IL_DIR/down.state"; IL_RUNLOG="$IL_DIR/down.runs"; IL_LOG="$IL_DIR/down.log"; : > "$IL_RUNLOG"
  IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_RUN_LOG="$IL_RUNLOG" MOCK_GAK_PRD_BODY="$IL_DIR/down.env" CI_DEPLOY_STATE="$IL_STATE" MOCK_LOGGER_CAPTURE_FILE="$IL_LOG"
      run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
  if [[ "$IL_RC" -eq 0 ]] && grep -qF 'class=https_to_http level=warning' "$IL_LOG" && [[ "$(cat "$INNGEST_LINK_DIR/last-scheme" 2>/dev/null)" == http ]]; then
    PASS=$((PASS + 1)); echo "  PASS: a host that last resolved https and now resolves http emits https_to_http (warning) without failing the deploy"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: https->http not signalled through the deploy flow (rc=$IL_RC)"
  fi
fi
rm -rf "$IL_DIR"

# #10934: the shared curl profile printer refused nothing during any flag-on deploy of this suite (an unknown profile or write-out variable
# exits 99 and drops the sentinel; the deploy would only have seen one more failed gate attempt)
TOTAL=$((TOTAL + 1))
if [[ ! -e "$CURL_W_SENTINEL" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: the shared curl profile printer refused no profile or write-out variable in this suite"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the shared curl profile printer refused: $(head -n1 "$CURL_W_SENTINEL")"
fi

echo ""
echo "--- tmpfs /tmp on docker run (closes #2473) ---"

assert_tmpfs_flag() {
  # Verify every docker run line contains --tmpfs /tmp:…size=256m AND that
  # noexec is NOT on the tmpfs argument. The negative check locks the
  # regression class documented in Research Reconciliation row 5: Docker's
  # default --tmpfs set applies noexec, which silently breaks git credential
  # helpers in /tmp/git-cred-<uuid> (randomCredentialPath in github-app.ts,
  # consumed by workspace.ts / session-sync.ts / push-branch.ts).
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    run_deploy "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local run_lines
  run_lines=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -v ':/plugin-mount' || true)

  if [[ -z "$run_lines" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_RUN_ARGS lines found)"
    echo "        output: $output"
    return
  fi

  local all_have_tmpfs=true
  local any_has_noexec=false
  while IFS= read -r line; do
    # Positive: --tmpfs /tmp:<opts with size=256m>
    if ! printf '%s\n' "$line" | grep -cE -- >/dev/null "--tmpfs /tmp:[^ ]*size=256m"; then
      all_have_tmpfs=false
    fi
    # Negative: no noexec on the /tmp tmpfs argument specifically.
    if printf '%s\n' "$line" | grep -cE -- >/dev/null "--tmpfs /tmp:[^ ]*noexec"; then
      any_has_noexec=true
    fi
  done <<< "$run_lines"

  if [[ "$all_have_tmpfs" == "true" ]] && [[ "$any_has_noexec" == "false" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    if [[ "$all_have_tmpfs" != "true" ]]; then
      echo "  FAIL: $description (missing --tmpfs /tmp:…size=256m on some docker run)"
    fi
    if [[ "$any_has_noexec" == "true" ]]; then
      echo "  FAIL: $description (tmpfs has noexec — breaks git credential helper)"
    fi
    echo "        docker run lines:"
    printf '%s\n' "$run_lines" | head -5 | sed 's/^/    /'
  fi
}

assert_tmpfs_flag "web-platform: docker run has --tmpfs /tmp:size=256m without noexec" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- CRON_WORKSPACE_ROOT on docker run (#4684/#4689) ---"

assert_cron_workspace_root() {
  # Verify every docker run line carries -e CRON_WORKSPACE_ROOT=/workspaces.
  # Crons mkdtemp their ephemeral clone workspace under this root; in prod it
  # must be the roomy /mnt/data/workspaces volume, NOT the 256 MB /tmp tmpfs,
  # or a git clone of the ~100 MB soleur tree ENOSPCs. The assertion spans ALL
  # docker run lines (canary AND prod) — scoping it to one line would let a
  # canary/prod environment skew ship silently. (The `.cron` subdir isolation
  # was reverted in the #4886 follow-up — a deploy-critical-path mkdir on a full
  # volume deadlocked the deploy; cron-workspace-gc sweeps /workspaces directly,
  # guarded by the `soleur-` prefix. Dedicated-volume isolation deferred to #4891.)
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    run_deploy "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local run_lines
  run_lines=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -v ':/plugin-mount' || true)

  if [[ -z "$run_lines" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_RUN_ARGS lines found)"
    echo "        output: $output"
    return
  fi

  local all_have_root=true
  while IFS= read -r line; do
    if ! printf '%s\n' "$line" | grep -cF -- >/dev/null "-e CRON_WORKSPACE_ROOT=/workspaces"; then
      all_have_root=false
      break
    fi
  done <<< "$run_lines"

  if [[ "$all_have_root" == "true" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (docker run missing -e CRON_WORKSPACE_ROOT=/workspaces)"
    echo "        docker run lines:"
    printf '%s\n' "$run_lines" | head -5 | sed 's/^/    /'
  fi
}

assert_cron_workspace_root "web-platform: docker run has -e CRON_WORKSPACE_ROOT=/workspaces" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- SOLEUR_HOST_ID on docker run (#5274 Phase 3, ADR-068) ---"

assert_soleur_host_id() {
  # Verify EVERY docker run line (canary AND prod) carries -e SOLEUR_HOST_ID=<id> —
  # the per-user worktree write-lease's placement authority (host-identity.ts). A
  # canary/prod skew (one host-id-tagged, one not) would let a lease-mismatch ship
  # silently once the git-data flag flips. Uses SOLEUR_HOST_ID_OVERRIDE so the id is
  # deterministic (the on-host metadata/machine-id resolution is unit-tested in
  # host-identity.test.ts; here we prove the INJECTION reaches both containers).
  local description="$1"
  local cmd="$2"
  local expected="host-under-test-42"

  TOTAL=$((TOTAL + 1))

  local output
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    export SOLEUR_HOST_ID_OVERRIDE="$expected"
    run_deploy "$cmd" 2>&1
  ) || true

  local run_lines
  run_lines=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -v ':/plugin-mount' || true)

  if [[ -z "$run_lines" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_RUN_ARGS lines found)"
    return
  fi

  local all_have_id=true
  while IFS= read -r line; do
    if ! printf '%s\n' "$line" | grep -cF -- >/dev/null "-e SOLEUR_HOST_ID=${expected}"; then
      all_have_id=false
      break
    fi
  done <<< "$run_lines"

  if [[ "$all_have_id" == "true" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (docker run missing -e SOLEUR_HOST_ID=${expected})"
    printf '%s\n' "$run_lines" | head -5 | sed 's/^/    /'
  fi
}

assert_soleur_host_id "web-platform: docker run has -e SOLEUR_HOST_ID on both canary and prod" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- egress-token mount and reaper flag on the PROD docker run ---"

assert_prod_egress_tokens() {
  # The deploy-started PROD container must bind-mount the host session-token dir and set
  # SOLEUR_EGRESS_REAPER=1 (the fresh-host start in cloud-init.yml has both). Without the
  # mount the forwarder's mkdir fails EACCES inside the container and an entitled web-egress
  # session degrades to zero egress. The canary gets neither (ADR-278 canary isolation; pinned
  # by docker-run-tuple.test.sh K26a-b). The prod line is told apart by its exact --name word with
  # a trailing space, because the canary name begins with the same text.
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    run_deploy "$cmd" 2>&1
  ) || true

  local prod_line
  prod_line=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -F -- "--name soleur-web-platform " || true)

  if [[ -z "$prod_line" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no prod DOCKER_RUN_ARGS line found)"
    return
  fi

  local missing=""
  if ! grep -qF -- "-v /var/lib/soleur/egress-tokens:/var/lib/soleur/egress-tokens " <<<"$prod_line"; then
    missing="${missing} egress-tokens mount"
  fi
  if ! grep -qF -- "-e SOLEUR_EGRESS_REAPER=1 " <<<"$prod_line"; then
    missing="${missing} SOLEUR_EGRESS_REAPER=1"
  fi

  if [[ -z "$missing" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (prod docker run missing:${missing})"
    printf '%s\n' "$prod_line" | head -2 | sed 's/^/    /'
  fi
}

assert_prod_egress_tokens "web-platform: prod docker run mounts the egress-tokens dir and sets SOLEUR_EGRESS_REAPER=1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- Deploy fan-out loop-prevention (#5274 Phase 3, ADR-068) ---"
# The 2-host fan-out is loop-safe ONLY if the /hooks/deploy-peer hook does NOT
# receive the peer list — otherwise a forwarded deploy would re-fan (A->B->A...).
# The invariant lives in hooks.json.tmpl: /hooks/deploy passes SOLEUR_DEPLOY_PEERS,
# /hooks/deploy-peer does NOT. Parsed structurally (jq over each hook's
# pass-environment envnames) so a future edit that leaks peers into deploy-peer
# fails CI. Template exprs (${jsonencode(...)}) are neutralised to valid JSON first.
HOOKS_TMPL="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hooks.json.tmpl"
if [[ -f "$HOOKS_TMPL" ]]; then
  rendered="$(sed -E 's/\$\{jsonencode\([^)]*\)\}/"REDACTED"/g' "$HOOKS_TMPL")"
  deploy_env="$(printf '%s' "$rendered" | jq -r '.[] | select(.id=="deploy") | (.["pass-environment-to-command"] // [])[].envname' 2>/dev/null)"
  peer_env="$(printf '%s' "$rendered" | jq -r '.[] | select(.id=="deploy-peer") | (.["pass-environment-to-command"] // [])[].envname' 2>/dev/null)"

  TOTAL=$((TOTAL + 1))
  if printf '%s\n' "$deploy_env" | grep -cx "SOLEUR_DEPLOY_PEERS" >/dev/null; then
    PASS=$((PASS + 1)); echo "  PASS: /hooks/deploy passes SOLEUR_DEPLOY_PEERS (fan-out trigger)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: /hooks/deploy is missing SOLEUR_DEPLOY_PEERS — fan-out would never fire"
  fi

  TOTAL=$((TOTAL + 1))
  if printf '%s\n' "$peer_env" | grep -cx "SOLEUR_DEPLOY_PEERS" >/dev/null; then
    FAIL=$((FAIL + 1)); echo "  FAIL: /hooks/deploy-peer passes SOLEUR_DEPLOY_PEERS — a forwarded deploy would RE-FAN (loop)"
  else
    PASS=$((PASS + 1)); echo "  PASS: /hooks/deploy-peer does NOT pass SOLEUR_DEPLOY_PEERS (loop-prevented)"
  fi
else
  echo "  SKIP: hooks.json.tmpl not found at $HOOKS_TMPL"
fi

echo ""
echo "--- Bwrap canary sandbox check ---"

assert_bwrap_canary_check() {
  # Verify that a bwrap check runs against the canary container after health check.
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="bwrap-trace"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 0 ]] && printf '%s\n' "$output" | grep -cF "BWRAP_CANARY_CHECK" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: bwrap canary sandbox check runs during deploy"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: bwrap canary sandbox check runs during deploy (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_bwrap_canary_check

assert_bwrap_canary_failure_rollback() {
  # Verify that bwrap check failure triggers canary rollback.
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="bwrap-fail"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -ne 0 ]] && printf '%s\n' "$output" | grep -ciF "sandbox" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: bwrap canary failure triggers rollback"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: bwrap canary failure triggers rollback (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_bwrap_canary_failure_rollback

echo ""
echo "--- #8016 Guard 2: the blocking probe's recorded argv ---"

# A bwrap spawned by `docker exec` is a child of the short-lived runc exec parent. --die-with-parent
# arms PR_SET_PDEATHSIG(SIGKILL) on it and races that parent's exit, so a healthy sandbox is
# SIGKILLed at startup (rc=137, empty stderr, container still running) on a few to ~11% of deploys.
# See knowledge-base/project/learnings/bug-fixes/2026-10-01-docker-exec-pdeathsig-race-sigkills-bwrap-probe.md
# The assertion reads the argv the script actually SENT (mock hook), not a grep of its source, so
# a refactor that moves or builds the statement cannot hide the flag.
assert_bwrap_probe_argv() {
  local mode="$1" label="$2"
  TOTAL=$((TOTAL + 1))

  local d log output actual_exit
  d=$(mktemp -d); log="$d/bwrap-argv.log"; : > "$log"
  output=$(
    export MOCK_DOCKER_MODE="$mode"
    export MOCK_DOCKER_ARGV_LOG="$log"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # EXACT match on exactly ONE recorded line, deliberately. The #4932 lesson is that an argv ADDITION
  # (--unshare-user --proc /proc) rolled back every deploy, and the #8016 lesson is that a PDEATHSIG
  # arm under docker exec SIGKILLs the probe; a token-presence check passes both (extra flags, a
  # setpriv prefix, a second bwrap exec carrying all the tokens). Any intended change to the probe
  # argv is a conscious edit of EXPECTED here.
  local expected="exec soleur-web-platform-canary bwrap --new-session --dev /dev --unshare-pid --bind / / -- true"
  local contents n_lines
  contents=$(cat "$log" 2>/dev/null || true)
  n_lines=$(printf '%s\n' "$contents" | grep -c . || true)

  if [[ -z "$contents" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label: no bwrap docker exec was recorded (the checks below would be vacuous; exit=$actual_exit)"
    echo "        output: $output"
  elif [[ "$n_lines" -ne 1 ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label: expected exactly one bwrap docker exec, recorded $n_lines (a second one can mask a changed probe)"
    echo "        argv log: $contents"
  elif [[ "$contents" == *"--die-with-parent"* || "$contents" == *"--pdeathsig"* ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label: probe argv arms PDEATHSIG (race under docker exec)"
    echo "        argv log: $contents"
  elif [[ "$contents" != "$expected" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label: probe argv differs from the pinned argv"
    echo "        expected: $expected"
    echo "        argv log: $contents"
  else
    PASS=$((PASS + 1))
    echo "  PASS: $label: probe argv is exactly the pinned argv (no PDEATHSIG arm, capability tokens intact)"
  fi
  rm -rf "$d"
}

assert_bwrap_probe_argv "bwrap-trace" "G2 trace mode"
assert_bwrap_probe_argv "bwrap-fail" "G2 fail mode"

echo ""
echo "--- #8016 Guard 1: no PDEATHSIG-arming flag on a docker-exec bwrap statement ---"

# Every statement (backslash continuations joined, full-line comments dropped, trailing
# ` # ...` comments stripped) that contains `docker exec` AND bwrap as a COMMAND token AND
# --die-with-parent / --pdeathsig. `soleur-bwrap` (the AppArmor / seccomp option names on
# `docker run`) is not a command token. SCOPE, stated plainly: a lexical tripwire over the literal
# spellings in non-test infra/**/*.sh. It does NOT see a flag carried in a variable, array or heredoc,
# a non-.sh carrier, or the faithful-canary replay (sandbox-canary.mjs spawns bwrap from a long-lived
# node parent via spawnSync, which is safe). The exact probe argv is pinned by Guard 2, not here.
bwrap_exec_flag_violations() {
  local f
  for f in "$@"; do
    awk -v file="$f" -v q="'" '
      function flush(   s, t, re) {
        if (stmt == "") return
        s = stmt; stmt = ""
        t = s
        sub(/[[:space:]]+#.*$/, "", t)
        re = "(^|[[:space:];|&(/\"" q "])bwrap([[:space:]\"" q "]|$)"
        if (t ~ /docker[^|;&]*[[:space:]]exec[[:space:]]/ && t ~ re && t ~ /(--die-with-parent|--pdeathsig)/)
          printf "%s:%d: %s\n", file, startline, s
      }
      /^[[:space:]]*#/ { next }
      {
        line = $0
        if (stmt == "") startline = NR
        if (line ~ /\\[[:space:]]*$/) { sub(/\\[[:space:]]*$/, "", line); stmt = stmt " " line; next }
        stmt = stmt " " line
        flush()
      }
      END { flush() }
    ' "$f"
  done
}

assert_bwrap_flag_guard() {
  local d out n f
  d=$(mktemp -d)

  # Real tree: every non-test shell script under infra/ (recursive) must be clean.
  TOTAL=$((TOTAL + 1))
  local -a files=()
  while IFS= read -r -d '' f; do files+=("$f"); done < <(find "$SCRIPT_DIR" -type f -name '*.sh' ! -name '*.test.sh' -print0)
  if [[ ${#files[@]} -lt 1 ]]; then
    FAIL=$((FAIL + 1)); echo "  FAIL: G1 real tree: scanned zero files (vacuous)"
  elif out=$(bwrap_exec_flag_violations "${files[@]}"); [[ -n "$out" ]]; then
    FAIL=$((FAIL + 1)); echo "  FAIL: G1 real tree: a docker-exec bwrap statement arms PDEATHSIG:"; printf '        %s\n' "$out"
  else
    PASS=$((PASS + 1)); echo "  PASS: G1 real tree: ${#files[@]} infra scripts, no docker-exec bwrap statement arms PDEATHSIG"
  fi

  # Must-flag fixtures: the matcher is proven to see each shape, so an empty or broken matcher goes RED.
  printf '%s\n' 'docker exec c bwrap \' '  --new-session --die-with-parent \' '  -- true' > "$d/cont.sh"
  printf '%s\n' 'docker exec c setpriv --pdeathsig SIGKILL bwrap --dev /dev -- true' > "$d/setpriv.sh"
  printf '%s\n' 'docker -H ssh://h container exec c bwrap --die-with-parent -- true' > "$d/dockerH.sh"
  printf '%s\n' 'docker exec a bwrap --dev /dev -- true' \
    'docker exec b bwrap --die-with-parent -- true' \
    'docker exec c bwrap --die-with-parent -- true' > "$d/two.sh"

  TOTAL=$((TOTAL + 1))
  out=$(bwrap_exec_flag_violations "$d/cont.sh")
  if [[ -n "$out" ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 flags the flag on a backslash-continuation line"
  else FAIL=$((FAIL + 1)); echo "  FAIL: G1 missed --die-with-parent on a continuation line"; fi

  TOTAL=$((TOTAL + 1))
  out=$(bwrap_exec_flag_violations "$d/setpriv.sh")
  if [[ -n "$out" ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 flags the equivalent --pdeathsig form"
  else FAIL=$((FAIL + 1)); echo "  FAIL: G1 missed --pdeathsig"; fi

  TOTAL=$((TOTAL + 1))
  out=$(bwrap_exec_flag_violations "$d/dockerH.sh")
  if [[ -n "$out" ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 flags docker -H <host> container exec"
  else FAIL=$((FAIL + 1)); echo "  FAIL: G1 missed docker -H <host> container exec"; fi

  TOTAL=$((TOTAL + 1))
  out=$(bwrap_exec_flag_violations "$d/two.sh")
  n=$(printf '%s\n' "$out" | grep -c . || true)
  if [[ "$n" -eq 2 ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 reports both violating statements (does not stop at the first)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: G1 reported $n violations for a file with 2 (expected 2)"; fi

  # Must-PASS inputs that differ from the real tree: none of these may be flagged.
  # `soleur-bwrap` is an option/file NAME, not the command token: this fixture carries `docker exec` AND
  # the flag, so it is flagged unless the matcher insists on bwrap as a command token.
  printf '%s\n' 'docker exec c cat /etc/apparmor.d/soleur-bwrap --die-with-parent' > "$d/run.sh"
  printf '%s\n' '# docker exec c bwrap --die-with-parent -- true (a comment is not a statement)' > "$d/comment.sh"
  printf '%s\n' 'bwrap --die-with-parent --dev /dev -- true' > "$d/host.sh"
  local pass_case
  for pass_case in run comment host; do
    TOTAL=$((TOTAL + 1))
    out=$(bwrap_exec_flag_violations "$d/$pass_case.sh")
    if [[ -z "$out" ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 does not flag the $pass_case input"
    else FAIL=$((FAIL + 1)); echo "  FAIL: G1 false positive on the $pass_case input: $out"; fi
  done
  rm -rf "$d"
}

assert_bwrap_flag_guard

echo ""
echo "--- #2640 Guard 1: cross-workspace isolation canary probe (report-only dark-launch) ---"

# run_cwi_deploy [extra_env]: one web-platform deploy with every probe-
# observation channel pinned under a fresh dir the function creates itself —
# mktemp-rooted INSIDE the function so every artifact path is provably absolute
# for the fixture-relative ratchet (a param-passed dir is not). The dir is
# reported on the LAST stdout line as `CWI_ARTIFACT_DIR=<path>` for the caller to
# parse out; it survives the run's ephemeral MOCK_DIR. extra_env is eval'd
# inside the subshell AFTER the default exports (so a row can re-pin
# WORKSPACE_ISOLATION_STATE_FILE for multi-run soak rows, or arm
# MOCK_CWI_PROBE_RC / MOCK_CWI_PROBE_OUT / MOCK_CWI_PROBE_ERR /
# MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST). The SENTRY_* triple is armed so the page
# arm is reachable; on a healthy deploy nothing else POSTs to /store/.
run_cwi_deploy() {
  local extra_env="${1:-}"
  local d src
  d=$(mktemp -d)
  (
    export WORKSPACE_ISOLATION_STATE_FILE="$d/wi-state.json"
    # Redirects run on the LITERAL path, never through the *_LOG/_CAPTURE_FILE
    # vars: MOCK_LOGGER_CAPTURE_FILE is bound elsewhere in this file to roots the
    # fixture-relative ratchet cannot prove absolute, so a redirect through the
    # var would inherit that taint. $d is mktemp-rooted in this function.
    export MOCK_CWI_LOG="$d/cwi-argv.log"; : > "$d/cwi-argv.log"
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"; : > "$d/logger.txt"
    export MOCK_SENTRY_CAPTURE_FILE="$d/sentry.txt"; : > "$d/sentry.txt"
    export SENTRY_INGEST_DOMAIN="sentry.invalid" SENTRY_PROJECT_ID="1" SENTRY_PUBLIC_KEY="cwi-mock-key"
    eval "$extra_env"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && src=0 || src=$?
  printf 'CWI_ARTIFACT_DIR=%s\n' "$d"
  # Return the SUBSHELL's rc — the deploy's real exit code — not printf's. A
  # caller's `&& rc=0 || rc=$?` must measure whether the DEPLOY succeeded; an
  # unconditional-0 return would make every rc assertion in the CWI rows
  # vacuous (the CWI-4 report-only claim especially).
  return "$src"
}

# The probe is report-only (wg-dark-launch-deploy-gates): it execs the direct
# tier of test/sandbox-isolation.test.ts inside the canary between
# run_faithful_sandbox_canary and the prod swap, classifies the docker-exec rc
# (0 → pass; 124 host-timeout → workspace_isolation_timeout; 125/126/127 infra →
# canary_infra_error; other non-zero → workspace_isolation_failed), persists the
# verdict + soak accumulators to WORKSPACE_ISOLATION_STATE_FILE, logs one
# WORKSPACE_ISOLATION: journald line per run, and pages Sentry ONLY on the two
# red verdicts — while `|| true` keeps it from ever rolling back a deploy.
assert_cross_workspace_isolation() {
  local d out rc
  out=$(run_cwi_deploy "") && rc=0 || rc=$?
  d=$(printf '%s\n' "$out" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)

  # CWI-1: the vitest exec reaches the canary exactly once, with the pinned argv.
  # EXACT match on exactly ONE recorded line, deliberately — the #8016 Guard 2
  # convention: a token-presence check passes dropped flags AND injected ones, so
  # any intended argv change is a conscious edit of EXPECTED here.
  TOTAL=$((TOTAL + 1))
  local expected log_contents n_lines
  expected="exec -w /app soleur-web-platform-canary /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=/tmp CI=true SOLEUR_ISOLATION_TEST_HOST=1 SOLEUR_ISOLATION_TIERS=direct SOLEUR_ISOLATION_IN_IMAGE=1 /usr/local/bin/vitest run --config test/vitest.canary.config.ts --no-color"
  log_contents=$(cat "$d/cwi-argv.log" 2>/dev/null || true)
  n_lines=$(printf '%s\n' "$log_contents" | grep -c . || true)
  if [[ "$rc" -eq 0 && "$n_lines" -eq 1 && "$log_contents" == "$expected" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-1 the vitest exec reaches the canary once with the pinned argv"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-1 the vitest exec record (rc=$rc, lines=$n_lines)"
    echo "        expected: $expected"
    echo "        argv log: $log_contents"
    echo "        deploy output (tail):"; printf '%s\n' "$out" | tail -n 20 | sed 's/^/          /'
  fi

  # CWI-2: ordering — the probe's echo precedes the swap echo in deploy output
  # (the call site sits inside CANARY_HEALTHY, before github_app_key_canary_check
  # and the prod swap; a probe moved after `docker run ... soleur-web-platform`
  # re-orders these lines).
  TOTAL=$((TOTAL + 1))
  local probe_line swap_line
  probe_line=$(printf '%s\n' "$out" | { grep -n "Workspace isolation probe" || true; } | sed -n '1p' | cut -d: -f1)
  swap_line=$(printf '%s\n' "$out" | { grep -n "Canary passed, swapping to production" || true; } | sed -n '1p' | cut -d: -f1)
  if [[ -n "$probe_line" && -n "$swap_line" && "$probe_line" -lt "$swap_line" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-2 the probe runs between the faithful canary and the prod swap"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-2 probe/swap ordering (probe_line=$probe_line swap_line=$swap_line)"
    echo "        deploy output (tail):"; printf '%s\n' "$out" | tail -n 25 | sed 's/^/          /'
  fi

  # CWI-3: the green path — verdict=pass, the soak accumulators start
  # (consecutive_pass=1, first_pass_at set), one WORKSPACE_ISOLATION journald
  # line, and NO Sentry page (a green probe never pages). NOTE: sentry.txt is
  # never literally empty — the zot pull posts an unrelated info event — so the
  # no-page check is a zero COUNT of the probe's own event, not an empty file.
  TOTAL=$((TOTAL + 1))
  local v3 cp3 fp3 jrnl3 s3
  v3=$(jq -r '.verdict // ""' "$d/wi-state.json" 2>/dev/null || echo "")
  cp3=$(jq -r '.consecutive_pass // -1' "$d/wi-state.json" 2>/dev/null || echo -1)
  fp3=$(jq -r '.first_pass_at // 0' "$d/wi-state.json" 2>/dev/null || echo 0)
  jrnl3=$(grep -cF 'WORKSPACE_ISOLATION: verdict=pass' "$d/logger.txt" || true)
  s3=$(grep -ci 'workspace.isolation' "$d/sentry.txt" || true)
  if [[ "$rc" -eq 0 && "$v3" == "pass" && "$cp3" == "1" && "$fp3" =~ ^[0-9]+$ && "$fp3" -gt 0 && "$jrnl3" -ge 1 && "$s3" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-3 pass records verdict=pass, starts the soak (consecutive_pass=1, first_pass_at set), logs WORKSPACE_ISOLATION, pages nothing"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-3 green path (rc=$rc verdict=$v3 cp=$cp3 fp=$fp3 journald_lines=$jrnl3 wi_sentry_events=$s3)"
    echo "        state file:"; { cat "$d/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
    echo "        sentry:"; sed 's/^/          /' "$d/sentry.txt"
  fi

  # CWI-4/5: MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST=1 (the deploy-gate contract's
  # vitest-FAIL arm) — the deploy STILL exits 0 (the `|| true` is load-bearing —
  # this probe must never gate during dark-launch), the verdict reads
  # workspace_isolation_failed, and a Sentry event fires (op=workspace-isolation).
  local d2 out2 rc2 v2 s2 jrnl2
  out2=$(run_cwi_deploy "export MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST=1") && rc2=0 || rc2=$?
  d2=$(printf '%s\n' "$out2" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v2=$(jq -r '.verdict // ""' "$d2/wi-state.json" 2>/dev/null || echo "")
  jrnl2=$(grep -cF 'WORKSPACE_ISOLATION_FAIL: verdict=workspace_isolation_failed' "$d2/logger.txt" || true)

  TOTAL=$((TOTAL + 1))
  if [[ "$rc2" -eq 0 && "$v2" == "workspace_isolation_failed" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-4 a vitest FAIL still exits 0 (report-only) and records workspace_isolation_failed"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-4 vitest FAIL must not abort the deploy (rc=$rc2 verdict=$v2)"
    echo "        deploy output (tail):"; printf '%s\n' "$out2" | tail -n 20 | sed 's/^/          /'
  fi

  TOTAL=$((TOTAL + 1))
  s2=$(grep -ci 'workspace.isolation' "$d2/sentry.txt" || true)
  # The page TEXT is the operator-facing contract, not just its firing: it must
  # carry the report-only qualifier — a workspace_isolation_failed page means
  # "the suspect image IS live; nothing auto-rolled back" and an operator woken
  # at 3am must read that from the alert itself (review finding: the qualifier
  # previously lived only on the journald line, which does not page).
  local s2_ro
  s2_ro=$(grep -c 'report-only canary; deploy NOT rolled back' "$d2/sentry.txt" || true)
  if [[ "$s2" -ge 1 && "$jrnl2" -ge 1 && "$s2_ro" -ge 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-5 a failed verdict pages Sentry (op=workspace-isolation), logs WORKSPACE_ISOLATION_FAIL, and the page text says report-only/NOT-rolled-back"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-5 red verdict must page with the report-only qualifier (sentry_hits=$s2 fail_lines=$jrnl2 qualifier_lines=$s2_ro)"
    echo "        sentry:"; sed 's/^/          /' "$d2/sentry.txt"
    echo "        journald capture:"; sed 's/^/          /' "$d2/logger.txt"
  fi

  # CWI-6: rc 127 (a canary image predating the vitest tooling) — infra, never a
  # verdict: canary_infra_error is recorded and NOTHING pages. This is the
  # deploy-order coupling window the classification exists for.
  local d3 out3 rc3 v6 s6
  out3=$(run_cwi_deploy "export MOCK_CWI_PROBE_RC=127") && rc3=0 || rc3=$?
  d3=$(printf '%s\n' "$out3" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v6=$(jq -r '.verdict // ""' "$d3/wi-state.json" 2>/dev/null || echo "")
  s6=$(grep -ci 'workspace.isolation' "$d3/sentry.txt" || true)

  TOTAL=$((TOTAL + 1))
  if [[ "$rc3" -eq 0 && "$v6" == "canary_infra_error" && "$s6" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-6 rc 127 (vitest absent) records canary_infra_error and pages nothing"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-6 rc-127 arm (rc=$rc3 verdict=$v6 wi_sentry_events=$s6)"
    echo "        state file:"; { cat "$d3/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
    echo "        sentry:"; sed 's/^/          /' "$d3/sentry.txt"
    echo "        deploy output (tail):"; printf '%s\n' "$out3" | tail -n 20 | sed 's/^/          /'
  fi

  # CWI-7: rc 124 — the host `timeout` cap fired on a wedged suite. A RED verdict
  # (workspace_isolation_timeout) that DOES page, distinguished from infra.
  local d4 out4 rc4 v7 s7
  out4=$(run_cwi_deploy "export MOCK_CWI_PROBE_RC=124") && rc4=0 || rc4=$?
  d4=$(printf '%s\n' "$out4" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v7=$(jq -r '.verdict // ""' "$d4/wi-state.json" 2>/dev/null || echo "")
  s7=$(grep -ci 'workspace.isolation' "$d4/sentry.txt" || true)

  TOTAL=$((TOTAL + 1))
  if [[ "$rc4" -eq 0 && "$v7" == "workspace_isolation_timeout" && "$s7" -gt 0 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-7 rc 124 (host timeout) records workspace_isolation_timeout and pages"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-7 rc-124 arm (rc=$rc4 verdict=$v7 wi_sentry_events=$s7)"
    echo "        state file:"; { cat "$d4/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
    echo "        sentry:"; sed 's/^/          /' "$d4/sentry.txt"
    echo "        deploy output (tail):"; printf '%s\n' "$out4" | tail -n 20 | sed 's/^/          /'
  fi

  # CWI-8: the on-host soak accumulation (the promotion follow-through is a
  # stateless GET keyed on these counters — mirroring write_sandbox_canary_state):
  # pass,pass → consecutive_pass=2; canary_infra_error → HOLD (a hiccup is a
  # non-signal); a red verdict → reset both accumulators to 0. The state file is
  # re-pinned OUTSIDE the per-run artifact dir via extra_env so all four deploys
  # accumulate onto one file.
  local d5 cp8 fp8 cp8r fp8r fp8_first
  d5=$(mktemp -d)
  run_cwi_deploy "export WORKSPACE_ISOLATION_STATE_FILE=\"$d5/wi-state.json\"" >/dev/null 2>&1 || true
  fp8_first=$(jq -r '.first_pass_at // 0' "$d5/wi-state.json" 2>/dev/null || echo 0)
  run_cwi_deploy "export WORKSPACE_ISOLATION_STATE_FILE=\"$d5/wi-state.json\"" >/dev/null 2>&1 || true
  run_cwi_deploy "export WORKSPACE_ISOLATION_STATE_FILE=\"$d5/wi-state.json\"; export MOCK_CWI_PROBE_RC=127" >/dev/null 2>&1 || true
  cp8=$(jq -r '.consecutive_pass // -1' "$d5/wi-state.json" 2>/dev/null || echo -1)
  fp8=$(jq -r '.first_pass_at // 0' "$d5/wi-state.json" 2>/dev/null || echo 0)
  run_cwi_deploy "export WORKSPACE_ISOLATION_STATE_FILE=\"$d5/wi-state.json\"; export MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST=1" >/dev/null 2>&1 || true
  cp8r=$(jq -r '.consecutive_pass // -1' "$d5/wi-state.json" 2>/dev/null || echo -1)
  fp8r=$(jq -r '.first_pass_at // -1' "$d5/wi-state.json" 2>/dev/null || echo -1)

  TOTAL=$((TOTAL + 1))
  if [[ "$fp8_first" =~ ^[0-9]+$ && "$fp8_first" -gt 0 && "$cp8" == "2" && "$fp8" == "$fp8_first" && "$cp8r" == "0" && "$fp8r" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-8 the soak accumulator increments on pass, HOLDS on canary_infra_error, resets on a red verdict"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-8 soak accumulation (after 2x pass + infra: cp=$cp8 fp=$fp8 first_fp=$fp8_first; after red: cp=$cp8r fp=$fp8r)"
    echo "        state file:"; { cat "$d5/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # CWI-9: ledger-aliasing guard (mirrors OUTER_LEDGER_ALIAS) — pointing
  # WORKSPACE_ISOLATION_STATE_FILE at the sandbox-canary ledger skips the probe
  # entirely: zero vitest execs, the alias warn logged, deploy still succeeds.
  local d6 out6 rc6 n9 w9
  out6=$(run_cwi_deploy "export SANDBOX_CANARY_STATE_FILE=\"\$d/wi-state.json\"") && rc6=0 || rc6=$?
  d6=$(printf '%s\n' "$out6" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  n9=$(grep -c . "$d6/cwi-argv.log" 2>/dev/null || true)
  w9=$(grep -c 'WORKSPACE_ISOLATION_STATE_FILE aliases' "$d6/logger.txt" 2>/dev/null || true)

  TOTAL=$((TOTAL + 1))
  if [[ "$rc6" -eq 0 && "$n9" == "0" && "$w9" -ge 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-9 an aliased WORKSPACE_ISOLATION_STATE_FILE skips the probe (no exec, warn logged)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-9 alias guard (rc=$rc6 exec_lines=$n9 warn_lines=$w9)"
    echo "        argv log:"; { cat "$d6/cwi-argv.log" 2>/dev/null || true; } | sed 's/^/          /'
    echo "        journald capture:"; { cat "$d6/logger.txt" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # The reverse direction of the same aliasing class (detected but the probe's
  # skip alone used to be the whole mitigation): the canary writer still ran
  # first and wrote ITS verdict into the aliased file — the `ledger` stamp is
  # what makes the foreign content detectable (cat-deploy-state's reader
  # refuses a present-but-foreign stamp, so this pollution can never inflate
  # the workspace_isolation soak).
  local l9
  l9=$(jq -r '.ledger // ""' "$d6/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$l9" == "sandbox-canary" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-9b the foreign writer's verdict into the aliased file carries its own ledger stamp"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-9b aliased file must carry the FOREIGN ledger stamp (ledger=$l9)"
    echo "        state file:"; { cat "$d6/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # CWI-10: vacuous-green guard — vitest rc 0 with NO nonzero-passed marker in
  # stdout (a future skip-knob/tier regression running zero tests) is a RED
  # verdict, not a pass. rc-only classification would promote a suite that
  # measured nothing.
  local d7 out7 rc7 v10 r10
  # ($'...' quoting so \n lands as a real newline — the mock's `printf '%s'`
  # does not interpret escapes, and a single-line blob would test nothing.)
  out7=$(run_cwi_deploy "export MOCK_CWI_PROBE_OUT=\$' Test Files  1 skipped (1)\n      Tests  0 passed (0)'") && rc7=0 || rc7=$?
  d7=$(printf '%s\n' "$out7" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v10=$(jq -r '.verdict // ""' "$d7/wi-state.json" 2>/dev/null || echo "")
  r10=$(jq -r '.reason // ""' "$d7/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$rc7" -eq 0 && "$v10" == "workspace_isolation_failed" && "$r10" == "vacuous_green_no_tests_passed" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-10 an rc-0 run with no nonzero-passed marker records vacuous_green, not pass"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-10 vacuous green must be RED (rc=$rc7 verdict=$v10 reason=$r10)"
    echo "        state file:"; { cat "$d7/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # CWI-10b: ANSI-resilience — vitest colors its summary even under env -i +
  # CI=true, and the escapes interleave BETWEEN "Tests" and the count
  # (`Tests  \e[1m\e[32m13 passed`). --no-color (argv, pinned by CWI-1) is the
  # source fix; the sed strip inside the function is the belt that must keep a
  # colored pass green — a passing suite may never read vacuous (#9860, the
  # first deploy carrying a loadable config reported exactly that).
  local d7b out7b rc7b v10b r10b
  out7b=$(run_cwi_deploy "export MOCK_CWI_PROBE_OUT=\$' Test Files  1 passed (1)\n      Tests  \e[1m\e[32m13 passed\e[39m\e[2m | \e[22m\e[33m4 skipped\e[39m\e[90m (17)\e[39m'") && rc7b=0 || rc7b=$?
  d7b=$(printf '%s\n' "$out7b" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v10b=$(jq -r '.verdict // ""' "$d7b/wi-state.json" 2>/dev/null || echo "")
  r10b=$(jq -r '.reason // ""' "$d7b/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$rc7b" -eq 0 && "$v10b" == "pass" && "$r10b" == "ok" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-10b an ANSI-colored pass summary still reads pass, not vacuous_green"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-10b ANSI-colored pass must be pass (rc=$rc7b verdict=$v10b reason=$r10b)"
    echo "        state file:"; { cat "$d7b/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # CWI-11: the reason channel is load-bearing diagnostics, not a formatter —
  # on a red verdict it carries vitest's first FAIL line from STDOUT (where the
  # reporter writes detail); with no FAIL-shaped stdout line it falls back to
  # the exec's first stderr line. Both arms sanitize through _cred_err_tail.
  local d8 out8 rc8 r11a
  out8=$(run_cwi_deploy "export MOCK_CWI_PROBE_RC=1; export MOCK_CWI_PROBE_OUT=\$'Test Files  1 failed (1)\n FAIL  test/sandbox-isolation.test.ts > FR3 sibling read crossed workspaces\n      Tests  5 passed | 1 failed (6)'") && rc8=0 || rc8=$?
  d8=$(printf '%s\n' "$out8" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  r11a=$(jq -r '.reason // ""' "$d8/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$rc8" -eq 0 && "$r11a" == *"FR3 sibling read crossed workspaces"* ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-11a a red verdict's reason carries the vitest FAIL line from stdout"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-11a reason must carry the stdout FAIL line (reason=$r11a)"
  fi

  local d9 out9 rc9 r11b
  out9=$(run_cwi_deploy "export MOCK_CWI_PROBE_RC=1; export MOCK_CWI_PROBE_OUT=''; export MOCK_CWI_PROBE_ERR='OCI runtime exec failed: marker-stderr-cause'") && rc9=0 || rc9=$?
  d9=$(printf '%s\n' "$out9" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  r11b=$(jq -r '.reason // ""' "$d9/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$rc9" -eq 0 && "$r11b" == *"marker-stderr-cause"* ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-11b with no FAIL-shaped stdout the reason falls back to docker's first stderr line"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-11b reason must carry the stderr fallback line (reason=$r11b)"
  fi

  # CWI-12: the host-side `timeout` cap wraps the exec in SOURCE — it cannot be
  # exercised through the mock (timeout wraps `docker`, never enters the
  # recorded argv), so it is pinned statically like the suite's other
  # real-tree greps. Dropping the wrapper is the exact regression it exists to
  # prevent (a wedged in-container vitest hanging the deploy).
  TOTAL=$((TOTAL + 1))
  if grep -qF 'timeout "$WORKSPACE_ISOLATION_TIMEOUT" docker exec -w /app' "$DEPLOY_SCRIPT"; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-12 the host-side timeout wraps the probe's docker exec (static source pin)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-12 timeout wrapper absent from the probe's docker exec"
  fi

  # No rm -rf on the parsed artifact dirs: they are sed-parsed paths (a
  # call-unresolved root the fixture-relative ratchet cannot prove), and each is
  # a mktemp dir under the runner's /tmp lifecycle anyway. $d5 is provable.
  rm -rf "$d5"
}

assert_cross_workspace_isolation

echo ""
echo "--- #10453: deploy-time SDK Bash smoke (report-only dark-launch, canary container only) ---"

# run_sbs_deploy [extra_env]: one web-platform deploy with every observation channel pinned under a fresh mktemp dir created
# INSIDE the function (so every artifact path is provably absolute for the fixture-relative ratchet). The dir is reported on the
# LAST stdout line as `SBS_ARTIFACT_DIR=<path>`. extra_env is eval'd inside the subshell AFTER the defaults (so a row can re-pin
# SDK_BASH_SMOKE_STATE_FILE for multi-run soak rows or arm MOCK_SMOKE_*). The SENTRY_* triple is armed so the page arm is reachable.
run_sbs_deploy() {
  local extra_env="${1:-}"
  local d src
  d=$(mktemp -d)
  (
    export SDK_BASH_SMOKE_STATE_FILE="$d/sb-state.json"
    export MOCK_SMOKE_LOG="$d/smoke-argv.log"; : > "$d/smoke-argv.log"
    export MOCK_EXEC_ALL_LOG="$d/exec-all.log"; : > "$d/exec-all.log"
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"; : > "$d/logger.txt"
    export MOCK_SENTRY_CAPTURE_FILE="$d/sentry.txt"; : > "$d/sentry.txt"
    export MOCK_CANARY_DIAG_LOG="$d/diag.log"; : > "$d/diag.log"
    export SENTRY_INGEST_DOMAIN="sentry.invalid" SENTRY_PROJECT_ID="1" SENTRY_PUBLIC_KEY="sbs-mock-key"
    eval "$extra_env"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && src=0 || src=$?
  printf 'SBS_ARTIFACT_DIR=%s\n' "$d"
  return "$src"
}

# sbs_check <id> <description> <0|1 condition-rc> [detail]: one counted row.
sbs_check() {
  TOTAL=$((TOTAL + 1))
  if [[ "$3" == "0" ]]; then PASS=$((PASS + 1)); echo "  PASS: $1 $2"
  else FAIL=$((FAIL + 1)); echo "  FAIL: $1 $2"; [[ -n "${4:-}" ]] && printf '        %s\n' "$4"; fi
  return 0
}
sbs_dir() { printf '%s\n' "$1" | sed -n 's/^SBS_ARTIFACT_DIR=//p' | tail -1; }
sbs_jq() { jq -r "$2" "$1" 2>/dev/null || echo "<unreadable>"; }
# Count the Sentry events in a capture file (a stream of pretty-printed JSON objects) matching a jq select expression.
sbs_sentry_events() { jq -s "[.[] | select($2)] | length" "$1" 2>/dev/null || echo "<unreadable>"; }
# Count lines of a file matching a fixed string (0 when the file is empty).
sbs_count() { local n; n=$({ grep -cF -- "$2" "$1" 2>/dev/null || true; }); printf '%s' "${n:-0}"; }

assert_sdk_bash_smoke() {
  local out rc d verdict
  local swap_msg="Canary passed, swapping to production"

  # SBS-1: green path. The probe runs ONCE with the pinned envelope; the ledger carries verdict, coverage and the soak
  # accumulators in ONE record; one SDK_BASH_SMOKE row; no page, no Sentry event; the deploy continues to the swap.
  out=$(run_sbs_deploy "") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  local probe_lines exec_line expected_re
  probe_lines=$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)
  exec_line=$({ grep 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true; } | head -n 1)
  expected_re='^exec -w /app soleur-web-platform-canary /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=/home/soleur APP=/app SMOKE=1 NONCE=[0-9a-f]{32} ANTHROPIC_API_KEY=decoy-api-key-sentinel node /app/infra/lib/sdk-bash-probe.mjs$'
  sbs_check "SBS-1a" "the probe is exec'd once in the canary under env -i with the pinned allowlist, decoy key, real HOME and a 32-hex nonce (no -u, no -e)" \
    "$([[ "$rc" -eq 0 && "$probe_lines" -eq 1 && "$exec_line" =~ $expected_re ]] && echo 0 || echo 1)" "rc=$rc lines=$probe_lines argv: $exec_line"
  sbs_check "SBS-1b" "a green smoke records verdict=pass, coverage, the soak accumulators and the ledger stamp in one record; one SDK_BASH_SMOKE row; no page" \
    "$([[ "$(sbs_jq "$d/sb-state.json" '[.verdict,.coverage,.consecutive_pass,(.first_pass_at>0),.consecutive_infra_error,.ledger]|@tsv')" == $'pass\tsdk_wrapper_shim_prodtuple\t1\ttrue\t0\tsdk-bash-smoke' \
        && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE: verdict=pass')" == 1 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  local smoke_line swap_line faith_line
  smoke_line=$(printf '%s\n' "$out" | { grep -n "SDK Bash smoke (non-blocking)" || true; } | sed -n '1p' | cut -d: -f1)
  swap_line=$(printf '%s\n' "$out" | { grep -n "$swap_msg" || true; } | sed -n '1p' | cut -d: -f1)
  faith_line=$(printf '%s\n' "$out" | { grep -n "Faithful sandbox canary (non-blocking)" || true; } | sed -n '1p' | cut -d: -f1)
  sbs_check "SBS-1c" "the smoke runs after the faithful canary and before the prod swap" \
    "$([[ -n "$smoke_line" && -n "$swap_line" && -n "$faith_line" && "$faith_line" -lt "$smoke_line" && "$smoke_line" -lt "$swap_line" ]] && echo 0 || echo 1)" \
    "faithful=$faith_line smoke=$smoke_line swap=$swap_line"
  # F4 (CTO ruling 2026-10-19): the smoke runs AFTER the GitHub App key gate, the last gate before promotion, so it cannot fail that
  # gate (an OOM or a lingering post-124 probe in the memory-capped canary) and roll back a healthy deploy. MOCK_EXEC_ALL_LOG sees
  # every docker exec in order: the key probe's exec must precede the smoke's presence read.
  local key_ln smoke_ln
  key_ln=$({ grep -n 'github-app-key-probe' "$d/exec-all.log" || true; } | head -n 1 | cut -d: -f1)
  smoke_ln=$({ grep -n 'sdk-bash-probe.mjs' "$d/exec-all.log" || true; } | head -n 1 | cut -d: -f1)
  sbs_check "SBS-1c2" "the smoke's first exec comes AFTER the GitHub App key gate's exec (the smoke can no longer fail that gate)" \
    "$([[ -n "$key_ln" && -n "$smoke_ln" && "$key_ln" -lt "$smoke_ln" ]] && echo 0 || echo 1)" "key=$key_ln smoke=$smoke_ln"
  sbs_check "SBS-1d" "only the CANARY container is exec'd for the smoke (the live prod container, present in the mock, is never exec'd with the probe or the presence/HOME pre-exec), and the smoke makes exactly TWO execs: the one capped pre-exec and the probe" \
    "$([[ -s "$d/smoke-argv.log" ]] && ! grep -qE 'exec (-w /app )?soleur-web-platform( |$)' "$d/smoke-argv.log" && [[ "$(grep -cE 'exec (-w /app )?soleur-web-platform-canary ' "$d/smoke-argv.log" || true)" -eq 2 \
        && "$(grep -c '|| exit 66; printf %s' "$d/smoke-argv.log" || true)" -eq 1 ]] && echo 0 || echo 1)" \
    "$(tr '\n' '|' < "$d/smoke-argv.log")"
  sbs_check "SBS-1e" "no -u, -e or --env-file reaches the probe exec (the envelope is env -i only)" \
    "$([[ "$(grep 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" | grep -cE ' (-u|-e|--env-file|--user)[ =]' || true)" == 0 ]] && echo 0 || echo 1)"

  # SBS-2: a sandbox failure pages (ONE journald row in the alert's shape), resets the soak, never rolls back, then the DIAG bundle.
  local d2 s2 fail_line
  d2=$(mktemp -d)
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d2/sb.json\"" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d2/sb.json\"" >/dev/null 2>&1 || true
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d2/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"apply-seccomp: unshare(CLONE_NEWUSER): Operation not permitted\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  fail_line=$({ grep -F 'SANDBOX_CANARY_FAIL:' "$d/logger.txt" || true; } | head -n 1)
  sbs_check "SBS-2a" "a failed smoke exits 0 (no rollback), the deploy still swaps, and the verdict is recorded with the soak reset" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d2/sb.json" '[.verdict,.consecutive_pass,.first_pass_at,.consecutive_infra_error]|@tsv')" == $'sdk_bash_smoke_failed\t0\t0\t0' ]] && echo 0 || echo 1)" \
    "rc=$rc state: $(cat "$d2/sb.json" 2>/dev/null)"
  sbs_check "SBS-2b" "the page is ONE journald row: SANDBOX_CANARY_FAIL: verdict=sandbox_broken reason=sdk_bash_smoke_failed: <detail> ... (op=sandbox-canary;" \
    "$([[ "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL:')" == 1 && "$fail_line" == *'SANDBOX_CANARY_FAIL: verdict=sandbox_broken reason=sdk_bash_smoke_failed: apply-seccomp: unshare(CLONE_NEWUSER): Operation not permitted sdk= (op=sandbox-canary; report-only canary, never gated)'* ]] && echo 0 || echo 1)" \
    "row: $fail_line"
  s2=$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')
  sbs_check "SBS-2c" "the Sentry event is posted with op=sandbox-canary and verdict=sandbox_broken, level error" \
    "$([[ "$s2" == 1 && "$(jq -s -r '[.[] | select(.tags.op == "sandbox-canary")][0] | [.level,.tags.op,.tags.verdict,.tags.feature] | @tsv' "$d/sentry.txt" 2>/dev/null)" == $'error\tsandbox-canary\tsandbox_broken\tagent-sandbox' ]] && echo 0 || echo 1)" \
    "$(head -c 300 "$d/sentry.txt")"
  local pg dg
  pg=$({ grep -n 'SANDBOX_CANARY_FAIL:' "$d/logger.txt" || true; } | head -n 1 | cut -d: -f1); dg=$({ grep -n 'SOLEUR_CANARY_SANDBOX_DIAG:' "$d/logger.txt" || true; } | head -n 1 | cut -d: -f1)
  sbs_check "SBS-2d" "the bounded DIAG bundle follows the page (every row carries trigger=sdk_smoke)" \
    "$([[ -n "$pg" && -n "$dg" && "$pg" -lt "$dg" && "$(grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$d/logger.txt" | grep -vc 'trigger=sdk_smoke' || true)" == 0 ]] && echo 0 || echo 1)" "page=$pg diag=$dg"
  # SBS-3: a host-timeout (rc 124) is a Bash failure ONLY when the probe printed SDK_BASH_DISPATCHED (Bash was handed to the SDK);
  # before that it is a daemon stall or a wedged node start, which is smoke_infra_error and never pages (the #4941 class).
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=124; export MOCK_SMOKE_OUT='SDK_BASH_DISPATCHED'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3a" "docker exec rc 124 AFTER SDK_BASH_DISPATCHED is sdk_bash_smoke_failed host_timeout_150s, pages once, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "sdk_bash_smoke_failed host_timeout_150s" && "$(sbs_count "$d/logger.txt" 'reason=sdk_bash_smoke_failed: host_timeout_150s')" == 1 ]] && echo 0 || echo 1)" \
    "rc=$rc state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=124; export MOCK_SMOKE_OUT=''") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3b" "docker exec rc 124 BEFORE any SDK_BASH_DISPATCHED is smoke_infra_error host_timeout_before_dispatch: no page, no Sentry event, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error host_timeout_before_dispatch" \
        && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
    "rc=$rc state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=124; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3c" "rc 124 with output but WITHOUT the dispatched marker is still before-dispatch (a stray result line is not the marker)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == host_timeout_before_dispatch ]] && echo 0 || echo 1)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=0; export MOCK_SMOKE_OUT=\$'SDK_BASH_DISPATCHED\nSDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3d" "the dispatched marker does not disturb the result parse: marker line + a pass line (rc 0) is a pass" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .coverage')" == "pass sdk_wrapper_shim_prodtuple" ]] && echo 0 || echo 1)" "state: $(cat "$d/sb-state.json" 2>/dev/null)"

  # SBS-3e (A10 b): a non-zero rc whose output carries the dispatch marker LINE is a Bash failure (Bash was handed to the SDK and the
  # run died after that) EXCEPT 137/143 (SIGKILL / SIGTERM: the OOM killer, a container stop), which are infra: probe_killed_rc_N,
  # no page. The same rc without the marker is the infra class it always was.
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=137; export MOCK_SMOKE_OUT='SDK_BASH_DISPATCHED'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3e" "rc 137 (SIGKILL: the OOM killer) AFTER SDK_BASH_DISPATCHED is smoke_infra_error probe_killed_rc_137: no page, no Sentry event, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_killed_rc_137" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 \
        && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
    "rc=$rc state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=143; export MOCK_SMOKE_OUT='SDK_BASH_DISPATCHED'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3e2" "rc 143 (SIGTERM) AFTER SDK_BASH_DISPATCHED is smoke_infra_error probe_killed_rc_143, no page" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_killed_rc_143" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=137; export MOCK_SMOKE_OUT='xSDK_BASH_DISPATCHEDx'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3e3" "rc 137 with a STRAY substring xSDK_BASH_DISPATCHEDx (not the marker line) is smoke_infra_error probe_rc_137, not the killed mapping and not a page" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_rc_137" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=2; export MOCK_SMOKE_OUT='SDK_BASH_DISPATCHED'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3e4" "any OTHER non-zero rc after the marker (rc 2) stays sdk_bash_smoke_failed probe_rc_2_after_dispatch and pages once" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "sdk_bash_smoke_failed probe_rc_2_after_dispatch" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 1 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=137; export MOCK_SMOKE_OUT=''") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3f" "the same rc 137 WITHOUT the marker stays smoke_infra_error probe_rc_137: no page, no Sentry event" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_rc_137" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=1; export MOCK_SMOKE_OUT=\$'SDK_BASH_DISPATCHED\nSDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3g" "a non-zero rc after the marker is never a pass, even when a pass-shaped result line is also in the output" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "sdk_bash_smoke_failed probe_rc_1_after_dispatch" && "$(sbs_jq "$d/sb-state.json" '.consecutive_pass')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"

  # SBS-4: infra classes never page and never roll back: docker rc 125/126/127, any other probe rc, rc 0 without a result line.
  local rcv
  for rcv in 125 126 127; do
    out=$(run_sbs_deploy "export MOCK_SMOKE_RC=$rcv; export MOCK_SMOKE_OUT=''; export MOCK_SMOKE_ERR='docker: Error response from daemon: marker-cause-$rcv'") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    sbs_check "SBS-4/$rcv" "docker exec rc $rcv is smoke_infra_error docker_exec_rc_$rcv carrying docker's first stderr line; no page, no Sentry event, deploy continues" \
      "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict')" == smoke_infra_error && "$(sbs_jq "$d/sb-state.json" '.reason')" == "docker_exec_rc_${rcv}: docker: Error response from daemon: marker-cause-$rcv" \
          && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
      "rc=$rc state: $(cat "$d/sb-state.json" 2>/dev/null)"
  done
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=1; export MOCK_SMOKE_OUT=''; export MOCK_SMOKE_ERR='node: bad things happened'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-4/probe-crash" "a probe that crashed (rc 1, no result line) is smoke_infra_error probe_rc_1, not a Bash verdict" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_rc_1: node: bad things happened" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_OUT='no result here'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-4/no-line" "rc 0 without a SDK_BASH_RESULT line is smoke_infra_error no_result_line (never a pass)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error no_result_line" ]] && echo 0 || echo 1)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"surprise\",\"reason\":\"x\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-4/unknown-verdict" "a verdict outside the three known values is smoke_infra_error, not a pass or a page" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict')" == smoke_infra_error && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)"

  # SBS-5: image/script ordering. New script + old image: the probe file is absent -> probe_absent (never failed, never a rollback).
  out=$(run_sbs_deploy "export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5a" "new script + old image: probe_absent, no probe exec, no page, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict')" == smoke_infra_error && "$(sbs_jq "$d/sb-state.json" '.reason')" == probe_absent* \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_PROBE_ABSENT=1; export MOCK_SMOKE_ABSENT_ERR='Error response from daemon: No such container: soleur-web-platform-canary'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5b" "prod container present, canary absent: the smoke records probe_absent with docker's cause and never execs the live prod container" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == "probe_absent: Error response from daemon: No such container: soleur-web-platform-canary" ]] && ! grep -qE 'exec (-w /app )?soleur-web-platform ' "$d/smoke-argv.log" && echo 0 || echo 1)" \
    "$(tr '\n' '|' < "$d/smoke-argv.log")"
  out=$(run_sbs_deploy "export MOCK_SMOKE_HOME=''") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5c" "an unresolvable container HOME is smoke_infra_error container_home_unresolved (the probe is not exec'd with a guessed HOME)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == container_home_unresolved && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 ]] && echo 0 || echo 1)"

  # SBS-5k: the shared verdict lib (sdk-bash-verdict.sh) is absent while this script is present: the two ship through different
  # channels (apply-deploy-pipeline-fix.yml vs the web_bash_synthetic install blocks), so a host can run the new script before the
  # lib lands. The smoke must be an explicit, non-blocking HOLD (smoke_infra_error verdict_lib_absent), never a pass and never a
  # rollback. The lib is hidden by running a COPY of ci-deploy.sh from a directory that lacks it (there is no env override of the
  # lib path: this script is root). A host-wide /usr/local/bin copy would defeat the row, so it is skipped there with a reason.
  if [[ -e /usr/local/bin/sdk-bash-verdict.sh ]]; then
    echo "  SKIP: SBS-5k (a real /usr/local/bin/sdk-bash-verdict.sh exists on this machine: the lib cannot be hidden)"
  else
    local nolib_dir nolib_mut_dir
    nolib_dir=$(mktemp -d); nolib_mut_dir=$(mktemp -d)
    cp "$DEPLOY_SCRIPT" "$nolib_dir/ci-deploy.sh"
    # the mutant: the else branch (lib absent) reports a green pass instead (mutant C02 of the test-design review)
    python3 - "$DEPLOY_SCRIPT" "$nolib_mut_dir/ci-deploy.sh" <<'PY2'
import sys
s = open(sys.argv[1]).read()
old = 'verdict="smoke_infra_error"; reason="verdict_lib_absent"; coverage=""'
assert s.count(old) == 1, "verdict_lib_absent branch not found exactly once"
open(sys.argv[2], "w").write(s.replace(old, 'verdict="pass"; reason="ok"; coverage="sdk_wrapper_shim_prodtuple"'))
PY2
    out=$(run_sbs_deploy "DEPLOY_SCRIPT='$nolib_dir/ci-deploy.sh'") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    nolib_ok() {  # <out> <dir> <rc>: the lib-absent smoke is a HOLD: ledger verdict, no page, no Sentry event, deploy continues
      [[ "$3" -eq 0 && "$1" == *"$swap_msg"* && "$(sbs_jq "$2/sb-state.json" '.verdict')" == smoke_infra_error \
        && "$(sbs_jq "$2/sb-state.json" '.reason')" == verdict_lib_absent && "$(sbs_jq "$2/sb-state.json" '.coverage // ""')" == "" \
        && "$(sbs_count "$2/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_count "$2/logger.txt" 'SDK_BASH_SMOKE: verdict=smoke_infra_error reason=verdict_lib_absent')" == 1 ]]
    }
    sbs_check "SBS-5k" "lib absent: smoke_infra_error verdict_lib_absent in the ledger and the SDK_BASH_SMOKE row, no page, deploy continues (no rollback)" \
      "$(nolib_ok "$out" "$d" "$rc" && echo 0 || echo 1)" "state: $(cat "$d/sb-state.json" 2>/dev/null)"
    out=$(run_sbs_deploy "DEPLOY_SCRIPT='$nolib_mut_dir/ci-deploy.sh'") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    sbs_check "SBS-5k/mutant" "mutation: a lib-absent branch that reports a pass is caught by SBS-5k (the predicate is false for it)" \
      "$(nolib_ok "$out" "$d" "$rc" && echo 1 || echo 0)" "state: $(cat "$d/sb-state.json" 2>/dev/null)"
    sbs_check "SBS-5l" "ci-deploy.sh has no environment override of the lib path: the lib is found only next to the script or in /usr/local/bin" \
      "$([[ "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cE 'SDK_BASH_VERDICT_LIB:-|-z "\$\{SDK_BASH_VERDICT_LIB' || true)" == 0 \
          && "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cE '^SDK_BASH_VERDICT_LIB=""$' || true)" == 1 ]] && echo 0 || echo 1)"
    rm -rf "$nolib_dir" "$nolib_mut_dir"
  fi

  # SBS-5d: no weak nonce. When /dev/urandom cannot supply one the smoke is an infra error, never a $RANDOM-derived nonce.
  out=$(run_sbs_deploy "export MOCK_OD_FAIL=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5d" "no usable /dev/urandom nonce is smoke_infra_error nonce_unavailable (the probe is not exec'd with a weak nonce), no page, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error nonce_unavailable" \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"

  # SBS-5f (A10 a): the pre-exec is ONE exec under the host cap. An absent probe answers rc 66 (no docker stderr: reason is exactly
  # probe_absent); a cap that fires in the pre-exec is an infra error that never dispatched; neither exec's the probe.
  out=$(run_sbs_deploy "export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5f" "rc 66 from the pre-exec is smoke_infra_error with the bare reason probe_absent (no cause to append), a single pre-exec, no probe exec" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_absent" && "$(grep -c '|| exit 66; printf %s' "$d/smoke-argv.log" || true)" == 1 \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_PREEXEC_RC=124; export MOCK_SMOKE_ABSENT_ERR='docker: stalled'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5g" "the host cap firing in the pre-exec is smoke_infra_error host_timeout_before_dispatch, never failed and never a page; the probe is not exec'd" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict')" == smoke_infra_error && "$(sbs_jq "$d/sb-state.json" '.reason')" == host_timeout_before_dispatch* \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  # SBS-5i: the pre-exec rc matrix. ONLY rc 66 is probe_absent; docker's own 125/126/127 and any other non-zero rc (a missing
  # container answers 1) are smoke_infra_error preflight_rc_<N> carrying docker's first stderr line; 124 is the cap. None pages.
  local prc
  for prc in 125 126 127 1; do
    out=$(run_sbs_deploy "export MOCK_SMOKE_PREEXEC_RC=$prc; export MOCK_SMOKE_ABSENT_ERR='docker: preflight-cause-$prc'") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    sbs_check "SBS-5i/$prc" "pre-exec rc $prc is smoke_infra_error preflight_rc_$prc with docker's first stderr line (NOT probe_absent); no page, the probe is not exec'd" \
      "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error preflight_rc_${prc}: docker: preflight-cause-$prc" \
          && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
      "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  done
  out=$(run_sbs_deploy "export MOCK_SMOKE_PREEXEC_RC=66; export MOCK_SMOKE_ABSENT_ERR=''") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5i/66" "pre-exec rc 66 (via the generic rc mock) is the one probe_absent answer" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_absent" ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  # SBS-5j: the pre-exec cap FIRES (a real `timeout` kills a hanging pre-exec) under a 1 s scaled cap; the whole deploy stays far below
  # the 150 s probe cap that used to also bound the pre-exec.
  local t_pre0 t_pre1
  t_pre0=$(date +%s)
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_PREEXEC_TIMEOUT=1; export MOCK_SMOKE_PREEXEC_HANG=25") && rc=0 || rc=$?
  t_pre1=$(date +%s)
  d=$(sbs_dir "$out")
  sbs_check "SBS-5j" "a hanging pre-exec is killed by SDK_BASH_SMOKE_PREEXEC_TIMEOUT (1 s): smoke_infra_error host_timeout_before_dispatch: preflight, in well under the probe cap, no probe exec" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error host_timeout_before_dispatch: preflight" && $((t_pre1 - t_pre0)) -lt 20 \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 ]] && echo 0 || echo 1)" \
    "elapsed=$((t_pre1 - t_pre0))s state: $(cat "$d/sb-state.json" 2>/dev/null)"
  # SBS-5h (A10 c): the probe_absent cause is scrubbed BEFORE it is cut to 120 chars. An env VALUE straddling the cut is the case a
  # cut-first order leaks (the truncated prefix no longer equals the value, so the value arm cannot match it any more).
  local sbs_secret="SbsSecretValue0123456789ABCDEFGHIJKLMNOP" sbs_prd sbs_err
  sbs_prd=$(mktemp)
  printf 'KEY=value\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\nSBS_LEAK_PROBE=%s\n' "$sbs_secret" > "$sbs_prd"
  sbs_err="Error response from daemon: $(printf 'p%.0s' $(seq 1 60)) ${sbs_secret} tail"
  out=$(run_sbs_deploy "export MOCK_GAK_PRD_BODY=\"$sbs_prd\"; export MOCK_SMOKE_PROBE_ABSENT=1; export MOCK_SMOKE_ABSENT_ERR='$sbs_err'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5h" "an env value straddling the 120-char cut of docker's cause never reaches the ledger, journald or Sentry (scrub first, then cut)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == probe_absent:* && "$(sbs_jq "$d/sb-state.json" '.reason')" == *"<redacted:SBS_LEAK_PROBE>"* ]] \
        && ! grep -qF "${sbs_secret:0:10}" "$d/sb-state.json" "$d/logger.txt" "$d/sentry.txt" && echo 0 || echo 1)" \
    "reason: $(sbs_jq "$d/sb-state.json" '.reason')"
  rm -f "$sbs_prd"

  # SBS-5e: the smoke only runs while the canary is still healthy AFTER the key gate: a rejected key refuses promotion, and the smoke
  # neither runs nor writes its ledger (it is behind its own CANARY_HEALTHY check).
  out=$(run_sbs_deploy "export MOCK_GAK_PROBE_OUT='github_app_key_probe=rejected reason=http_401'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5e" "a rejected GitHub App key refuses promotion and the smoke does not run (no probe exec, no ledger), the key gate's exec did run" \
    "$([[ "$out" != *"$swap_msg"* && "$(grep -c 'github-app-key-probe' "$d/exec-all.log" || true)" -ge 1 && "$(grep -c 'sdk-bash-probe.mjs' "$d/exec-all.log" || true)" == 0 && ! -e "$d/sb-state.json" ]] && echo 0 || echo 1)" \
    "rc=$rc ledger: $(cat "$d/sb-state.json" 2>/dev/null) exec-all: $(tr '\n' '|' < "$d/exec-all.log" | head -c 400)"

  # SBS-6: coverage. A pass-shaped result with replay_only (or no) coverage is a HOLD: the counter does not move.
  local d6 cp6 fp6 fp6_first
  d6=$(mktemp -d)
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"" >/dev/null 2>&1 || true
  fp6_first=$(sbs_jq "$d6/sb.json" '.first_pass_at')
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\",\"coverage\":\"replay_only\"}'" >/dev/null 2>&1 || true
  cp6=$(sbs_jq "$d6/sb.json" '.consecutive_pass'); fp6=$(sbs_jq "$d6/sb.json" '.first_pass_at')
  sbs_check "SBS-6a" "a replay_only pass after two greens HOLDS the counter (smoke_infra_error coverage_replay_only, consecutive_pass stays 2, first_pass_at unchanged)" \
    "$([[ "$cp6" == 2 && "$fp6" == "$fp6_first" && "$(sbs_jq "$d6/sb.json" '[.verdict,.reason,.coverage,.consecutive_infra_error]|@tsv')" == $'smoke_infra_error\tcoverage_replay_only\treplay_only\t1' ]] && echo 0 || echo 1)" \
    "state: $(cat "$d6/sb.json" 2>/dev/null)"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\"}'" >/dev/null 2>&1 || true
  sbs_check "SBS-6b" "a pass line with NO coverage field is also a hold (consecutive_pass stays 2), and the infra counter keeps counting (2)" \
    "$([[ "$(sbs_jq "$d6/sb.json" '[.consecutive_pass,.consecutive_infra_error,.reason]|@tsv')" == $'2\t2\tcoverage_replay_only' ]] && echo 0 || echo 1)" "state: $(cat "$d6/sb.json" 2>/dev/null)"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"" >/dev/null 2>&1 || true
  sbs_check "SBS-6c" "a green after the holds resumes the soak (consecutive_pass 3, first_pass_at unchanged) and resets the infra counter" \
    "$([[ "$(sbs_jq "$d6/sb.json" '[.consecutive_pass,.consecutive_infra_error,.first_pass_at]|@tsv')" == "3"$'\t'"0"$'\t'"$fp6_first" ]] && echo 0 || echo 1)" "state: $(cat "$d6/sb.json" 2>/dev/null)"

  # SBS-7: the stale warning at 3 consecutive infra errors: a journald row and a Sentry WARNING, never the page marker.
  local d7 st1 st2 st3
  d7=$(mktemp -d)
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d7/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out"); st1=$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d7/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out"); st2=$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d7/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out"); st3=$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')
  sbs_check "SBS-7a" "no stale warning at 1 or 2 consecutive infra errors; the third emits SDK_BASH_SMOKE_STALE and a Sentry event at level warning" \
    "$([[ "$st1" == 0 && "$st2" == 0 && "$st3" == 1 && "$rc" -eq 0 && "$(sbs_jq "$d7/sb.json" '.consecutive_infra_error')" == 3 \
        && "$(jq -s -r '[.[] | select(.tags.event == "sdk_bash_smoke_stale")] | if length == 1 then (.[0] | [.level,.tags.op,.tags.event] | @tsv) else "n=" + (length|tostring) end' "$d/sentry.txt" 2>/dev/null)" == $'warning\tsandbox-canary\tsdk_bash_smoke_stale' ]] && echo 0 || echo 1)" \
    "stale rows: $st1/$st2/$st3 sentry: $(head -c 300 "$d/sentry.txt")"
  sbs_check "SBS-7b" "the stale warning is never the page: no SANDBOX_CANARY_FAIL row, no level-error event" \
    "$([[ "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary" and .level == "error"')" == 0 ]] && echo 0 || echo 1)"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d7/sb.json\"" >/dev/null 2>&1 || true
  sbs_check "SBS-7c" "a verdict after the infra errors resets consecutive_infra_error to 0 and starts the soak at 1" \
    "$([[ "$(sbs_jq "$d7/sb.json" '[.consecutive_infra_error,.consecutive_pass]|@tsv')" == $'0\t1' ]] && echo 0 || echo 1)"

  # SBS-8: ledger atomicity. A failed write can never leave (or report) a coverage-less pass.
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=/nonexistent-sbs-dir/sb.json") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-8a" "an unwritable ledger reports smoke_infra_error ledger_write_failed (never a pass), writes no file, logs the failure, and the deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$out" == *"SDK Bash smoke (non-blocking): verdict=smoke_infra_error reason=ledger_write_failed"* && ! -e /nonexistent-sbs-dir/sb.json \
        && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE: ledger_write_failed')" == 1 ]] && echo 0 || echo 1)"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=/nonexistent-sbs-dir/sb.json; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"boom\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-8b" "a ledger write failure does NOT silence a real failure: the page row is still emitted" \
    "$([[ "$rc" -eq 0 && "$(sbs_count "$d/logger.txt" 'reason=sdk_bash_smoke_failed: boom')" == 1 ]] && echo 0 || echo 1)"
  # The write is ONE record: the extra fields and the verdict land together (a reader never sees a verdict without coverage).
  sbs_check "SBS-8c" "the atomic write is a single write_sandbox_canary_state call carrying the extra-JSON argument (no second patch of the ledger)" \
    "$([[ "$(grep -cE '^[[:space:]]*write_sdk_bash_smoke_state "\$verdict" "\$reason" "\$extra"' "$DEPLOY_SCRIPT" || true)" == 1 \
        && "$(grep -cF 'write_sandbox_canary_state "$1" "$2" "" "$SDK_BASH_SMOKE_STATE_FILE" '"'sdk_bash_smoke_failed'"' "$SDK_BASH_SMOKE_LEDGER_STAMP" "${3:-}"' "$DEPLOY_SCRIPT" || true)" == 1 \
        && "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -vE '^[[:space:]]*#' | grep -cE '>[[:space:]]*"?\$SDK_BASH_SMOKE_STATE_FILE|(^|[[:space:]])mv[[:space:]]' || true)" == 0 ]] && echo 0 || echo 1)"

  # SBS-8d (A9): a failed ledger write also raises the stale warning (the counter cannot accumulate in a ledger that cannot be
  # written, so without this a persistent write failure is silent forever): prior counter + 1, reason ledger_write_failed, once.
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=/nonexistent-sbs-dir/sb.json") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-8d" "a failed ledger write emits ONE SDK_BASH_SMOKE_STALE row (consecutive_infra_error=1 last_reason=ledger_write_failed) and one warning-level Sentry event" \
    "$([[ "$rc" -eq 0 && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')" == 1 && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE: consecutive_infra_error=1 last_reason=ledger_write_failed')" == 1 \
        && "$(jq -s -r '[.[] | select(.tags.event == "sdk_bash_smoke_stale")] | if length == 1 then (.[0] | [.level,.extra.reason,.extra.consecutive_infra_error] | @tsv) else "n=" + (length|tostring) end' "$d/sentry.txt" 2>/dev/null)" == $'warning\tledger_write_failed\t1' \
        && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "$(grep -F 'SDK_BASH_SMOKE' "$d/logger.txt" | head -n 3 | tr '\n' '|')"
  # SBS-8d2: its own wording (the counter did NOT advance), not "N consecutive ... blind".
  sbs_check "SBS-8d2" "the ledger-write stale row and its Sentry message say the ledger write failed (consecutive_infra_error not advanced), not that the check is blind" \
    "$([[ "$(sbs_count "$d/logger.txt" 'SDK smoke ledger write failed (consecutive_infra_error not advanced)')" == 1 && "$(sbs_count "$d/logger.txt" 'deploys in a row')" == 0 \
        && "$(jq -s -r '[.[] | select(.tags.event == "sdk_bash_smoke_stale")] | .[0].message' "$d/sentry.txt" 2>/dev/null)" == "SDK smoke ledger write failed (consecutive_infra_error not advanced)" ]] && echo 0 || echo 1)" \
    "$(jq -s -r '[.[] | select(.tags.event == "sdk_bash_smoke_stale")] | .[0].message' "$d/sentry.txt" 2>/dev/null)"
  # With a prior counter (2 infra errors recorded) a failed write that follows reports 3, and does not ALSO emit the ordinary >=3 row.
  local d8 st8
  d8=$(mktemp -d)
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d8/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d8/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1" >/dev/null 2>&1 || true
  # Age the recorded verdict: the write read-back accepts a record from the same second as the run, and two mock deploys finish
  # within one, so without this the unchanged ledger would read as a landed write.
  jq '.checked_at = 1' "$d8/sb.json" > "$d8/sb.aged" && mv "$d8/sb.aged" "$d8/sb.json"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d8/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1; export MOCK_MV_FAIL_DEST=\"$d8/sb.json\"") && rc=0 || rc=$?
  d=$(sbs_dir "$out"); st8=$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')
  sbs_check "SBS-8e" "a failed write after two recorded infra errors reports consecutive_infra_error=3 with reason ledger_write_failed, exactly once (no double emit)" \
    "$([[ "$rc" -eq 0 && "$st8" == 1 && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE: consecutive_infra_error=3 last_reason=ledger_write_failed')" == 1 && "$(sbs_jq "$d8/sb.json" '.consecutive_infra_error')" == 2 ]] && echo 0 || echo 1)" \
    "stale rows: $st8 ledger: $(cat "$d8/sb.json" 2>/dev/null)"
  # A9 / data-integrity: a FAILED verdict whose write did not land must not leave the previous record behind (a stale
  # consecutive_pass would read as a soak this failure should have reset); an infra verdict leaves the prior record alone.
  local d9s
  d9s=$(mktemp -d)
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"" >/dev/null 2>&1 || true
  sbs_check "SBS-8f/precondition" "the prior ledger holds consecutive_pass 2 before the failing write (positive control for the rows below)" \
    "$([[ "$(sbs_jq "$d9s/sb.json" '.consecutive_pass')" == 2 ]] && echo 0 || echo 1)" "ledger: $(cat "$d9s/sb.json" 2>/dev/null)"
  # Age the recorded verdict: the removal is scoped to a record OLDER than this run (checked_at < t0), and two mock deploys finish
  # within one second of the third.
  jq '.checked_at = 1' "$d9s/sb.json" > "$d9s/sb.aged" && mv "$d9s/sb.aged" "$d9s/sb.json"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"; export MOCK_MV_FAIL_DEST=\"$d9s/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"boom\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-8f" "a sdk_bash_smoke_failed verdict whose write failed removes the stale record (no leftover consecutive_pass), still pages, deploy continues" \
    "$([[ "$rc" -eq 0 && ! -e "$d9s/sb.json" && "$(sbs_count "$d/logger.txt" 'reason=sdk_bash_smoke_failed: boom')" == 1 && "$out" == *"$swap_msg"* ]] && echo 0 || echo 1)" \
    "ledger: $(cat "$d9s/sb.json" 2>/dev/null)"
  # (M6 mutant) the failed-verdict + failed-write path ALSO raises the ledger-write stale row once, from the prior counter + 1.
  sbs_check "SBS-8f2" "a failed verdict whose write failed also raises ONE SDK_BASH_SMOKE_STALE row (ledger_write_failed, counter 1), so the lost write is not silent" \
    "$([[ "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')" == 1 && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE: consecutive_infra_error=1 last_reason=ledger_write_failed')" == 1 ]] && echo 0 || echo 1)" \
    "$(grep -F 'SDK_BASH_SMOKE' "$d/logger.txt" | head -n 4 | tr '\n' '|')"
  # The removal is guarded: a record under a FOREIGN ledger stamp, or one that is not older than this run (it landed), stays.
  local d9f
  d9f=$(mktemp -d)
  printf '{"verdict":"pass","ledger":"workspace-isolation","checked_at":1,"consecutive_pass":2}\n' > "$d9f/sb.json"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9f/sb.json\"; export MOCK_MV_FAIL_DEST=\"$d9f/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"boom\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  sbs_check "SBS-8f3" "a failed verdict whose write failed does NOT delete a record stamped by another ledger" \
    "$([[ "$rc" -eq 0 && -e "$d9f/sb.json" && "$(sbs_jq "$d9f/sb.json" '.ledger')" == workspace-isolation ]] && echo 0 || echo 1)" "ledger: $(cat "$d9f/sb.json" 2>/dev/null)"
  printf '{"verdict":"pass","ledger":"sdk-bash-smoke","checked_at":4102444800,"consecutive_pass":2}\n' > "$d9f/sb.json"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9f/sb.json\"; export MOCK_MV_FAIL_DEST=\"$d9f/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"boom\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  sbs_check "SBS-8f4" "a failed verdict whose write failed does NOT delete a record that is not older than this run (checked_at >= t0: it landed)" \
    "$([[ "$rc" -eq 0 && -e "$d9f/sb.json" && "$(sbs_jq "$d9f/sb.json" '.checked_at')" == 4102444800 ]] && echo 0 || echo 1)" "ledger: $(cat "$d9f/sb.json" 2>/dev/null)"
  rm -rf "$d9f"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"" >/dev/null 2>&1 || true
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"; export MOCK_MV_FAIL_DEST=\"$d9s/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  sbs_check "SBS-8g" "control: an infra verdict whose write failed leaves the previous record untouched (the removal is scoped to a failed verdict)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d9s/sb.json" '.consecutive_pass')" == 2 ]] && echo 0 || echo 1)" "ledger: $(cat "$d9s/sb.json" 2>/dev/null)"
  # One stamp: ci-deploy.sh has ONE readonly variable (every other use goes through it); cat-deploy-state.sh keeps its own literal
  # because it is a separate host script, so the two spellings are pinned equal here.
  local stamp_ci stamp_cat_n stamp_cat_ok
  stamp_ci=$(sed -n 's/^readonly SDK_BASH_SMOKE_LEDGER_STAMP="\(.*\)"$/\1/p' "$DEPLOY_SCRIPT")
  stamp_cat_n=$(grep -c 'sdk-bash-smoke"' "$(dirname "$DEPLOY_SCRIPT")/cat-deploy-state.sh" || true)
  stamp_cat_ok=$(grep -E 'canary_state_json "\$f" "sdk-bash-smoke"|\$stamp" == "sdk-bash-smoke"' "$(dirname "$DEPLOY_SCRIPT")/cat-deploy-state.sh" | grep -c . || true)
  sbs_check "SBS-8h" "the ledger stamp has one spelling in ci-deploy.sh (the readonly variable) and equals cat-deploy-state.sh's literal at both of its uses" \
    "$([[ "$stamp_ci" == "sdk-bash-smoke" && "$stamp_cat_n" -ge 2 && "$stamp_cat_ok" == 2 \
        && "$(grep -v '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -c "'sdk-bash-smoke'\|\"sdk-bash-smoke\"" || true)" == 1 ]] && echo 0 || echo 1)" \
    "ci=[$stamp_ci] cat-literals=$stamp_cat_n/$stamp_cat_ok"

  # SBS-9: scrubbing. A credential-shaped string in the probe's reason never reaches the ledger or journald (synthesized by concatenation).
  local fake_dp="dp.""st.""prd.""abcdefghijklmnop1234567890"
  out=$(run_sbs_deploy "export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"leak $fake_dp end\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-9" "a credential-shaped token in the reason is redacted before the ledger, the journald page and the Sentry event" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == *"dp.REDACTED"* ]] && ! grep -qF "$fake_dp" "$d/sb-state.json" "$d/logger.txt" "$d/sentry.txt" && echo 0 || echo 1)" \
    "reason: $(sbs_jq "$d/sb-state.json" '.reason')"

  # SBS-10: a fresh nonce per run.
  local n1 n2
  out=$(run_sbs_deploy "") && rc=0 || rc=$?; d=$(sbs_dir "$out")
  n1=$({ sed -n 's/.* NONCE=\([0-9a-f]*\) .*/\1/p' "$d/smoke-argv.log" || true; } | head -n 1)
  out=$(run_sbs_deploy "") && rc=0 || rc=$?; d=$(sbs_dir "$out")
  n2=$(sed -n 's/.* NONCE=\([0-9a-f]*\) .*/\1/p' "$d/smoke-argv.log" | head -n 1)
  sbs_check "SBS-10" "the nonce is fresh per run (two runs, two different 32-hex values)" \
    "$([[ "$n1" =~ ^[0-9a-f]{32}$ && "$n2" =~ ^[0-9a-f]{32}$ && "$n1" != "$n2" ]] && echo 0 || echo 1)" "n1=$n1 n2=$n2"

  # SBS-11: ledger-aliasing guard. Pointing the smoke ledger at another canary ledger skips the smoke entirely.
  local d11
  d11=$(mktemp -d)
  out=$(run_sbs_deploy "export SANDBOX_CANARY_STATE_FILE=\"$d11/shared.json\"; export SDK_BASH_SMOKE_STATE_FILE=\"$d11/shared.json\"") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-11" "an aliased SDK_BASH_SMOKE_STATE_FILE skips the smoke (no exec, warning logged, nothing written, deploy continues)" \
    "$([[ "$rc" -eq 0 && ! -s "$d/smoke-argv.log" && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STATE_FILE aliases another canary ledger')" == 1 ]] && ! grep -q sdk-bash-smoke "$d11/shared.json" 2>/dev/null && echo 0 || echo 1)"

  # SBS-12: static source pins (the host-side timeout cannot be seen through the mock; the call site and wiring are census-checked).
  sbs_check "SBS-12a" "the host-side timeout wraps the probe's docker exec in SOURCE (SDK_BASH_SMOKE_TIMEOUT, default 150, above the probe's 120 s internal cap)" \
    "$(grep -qF 'timeout "$SDK_BASH_SMOKE_TIMEOUT" docker exec -w /app "$ctr" /usr/bin/env -i' "$DEPLOY_SCRIPT" && grep -qF 'SDK_BASH_SMOKE_TIMEOUT="${SDK_BASH_SMOKE_TIMEOUT:-150}"' "$DEPLOY_SCRIPT" && echo 0 || echo 1)"
  # (comment-stripped: a commented-out copy of the line must not satisfy the pin)
  sbs_check "SBS-12a2" "the PRE-exec is capped by its OWN SDK_BASH_SMOKE_PREEXEC_TIMEOUT (default 20) in SOURCE, not by the 150 s probe cap" \
    "$([[ "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cF 'timeout "$SDK_BASH_SMOKE_PREEXEC_TIMEOUT" docker exec "$ctr" /bin/sh -c' || true)" == 1 \
        && "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cF 'SDK_BASH_SMOKE_PREEXEC_TIMEOUT="${SDK_BASH_SMOKE_PREEXEC_TIMEOUT:-20}"' || true)" == 1 \
        && "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cF 'timeout "$SDK_BASH_SMOKE_TIMEOUT" docker exec "$ctr" /bin/sh' || true)" == 0 ]] && echo 0 || echo 1)"
  sbs_check "SBS-12b" "the call site is exactly one 'run_sdk_bash_smoke || true' (no verdict may abort a deploy under set -e)" \
    "$([[ "$(grep -cE '^[[:space:]]*run_sdk_bash_smoke( \|\| true)?[[:space:]]*(#.*)?$' "$DEPLOY_SCRIPT" || true)" == 1 && "$(grep -cE '^[[:space:]]*run_sdk_bash_smoke \|\| true[[:space:]]*$' "$DEPLOY_SCRIPT" || true)" == 1 ]] && echo 0 || echo 1)"
  sbs_check "SBS-12c" "the smoke never targets the live prod container: every docker exec in run_sdk_bash_smoke names \$ctr (the canary) and nothing else" \
    "$([[ "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -vE '^[[:space:]]*#' | grep -E 'docker exec' | grep -vc '"\$ctr"' || true)" == 0 \
        && "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -c 'ctr="soleur-web-platform-canary"' || true)" == 1 ]] && echo 0 || echo 1)"
  # (the one `exit 66` allowed is the in-container pre-exec script inside the single-quoted `sh -c` string, not the deploy's own exit)
  sbs_check "SBS-12d" "the smoke function never calls final_write_state, exit, or rollback (no verdict changes the deploy outcome)" \
    "$([[ "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -vE '^[[:space:]]*#' | grep -vF "|| exit 66; printf %s" | grep -cE 'final_write_state|(^|[^a-z_])exit([^a-z_]|$)|rollback|docker (stop|rm)' || true)" == 0 ]] && echo 0 || echo 1)"
  # SBS-12e (F4): source ordering. The smoke call is AFTER the GitHub App key gate and is the first statement of its own
  # `if [[ "$CANARY_HEALTHY" == "true" ]]` block (a rejected key must skip it).
  local key_src smoke_src prev_line want_if
  want_if='if [[ "$CANARY_HEALTHY" == "true" ]]; then'
  key_src=$({ grep -n '^[[:space:]]*if \[\[ "\$CANARY_HEALTHY" == "true" \]\] && ! github_app_key_canary_check' "$DEPLOY_SCRIPT" || true; } | head -n 1 | cut -d: -f1)
  smoke_src=$({ grep -nE '^[[:space:]]*run_sdk_bash_smoke \|\| true[[:space:]]*$' "$DEPLOY_SCRIPT" || true; } | head -n 1 | cut -d: -f1)
  prev_line=$(sed -n "$((${smoke_src:-1} - 1))p" "$DEPLOY_SCRIPT" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  sbs_check "SBS-12e" "the call site is after the GitHub App key gate, directly inside its own CANARY_HEALTHY check" \
    "$([[ -n "$key_src" && -n "$smoke_src" && "$key_src" -lt "$smoke_src" && "$prev_line" == "$want_if" ]] && echo 0 || echo 1)" \
    "key=$key_src smoke=$smoke_src prev=[$prev_line]"
  # SBS-12f (F4): the dispatched marker is ONE literal in both files, next to `state.dispatched = true` in the probe.
  local probe_src
  probe_src="$(dirname "$DEPLOY_SCRIPT")/lib/sdk-bash-probe.mjs"
  # The 124 arm moved out of run_sdk_bash_smoke into the sourced lib shared with the runtime synthetic (ADR-079 "Addendum — 2026-10-22 (#10455 b)"):
  # the marker is read there, and the function reaches it through sdk_bash_map_result.
  local verdict_lib
  verdict_lib="$(dirname "$DEPLOY_SCRIPT")/sdk-bash-verdict.sh"
  sbs_check "SBS-12f" "SDK_BASH_DISPATCHED is printed by the probe beside state.dispatched = true and read by the 124 arm in the shared verdict lib the smoke calls (parity)" \
    "$([[ "$(grep -A1 'state\.dispatched = true;' "$probe_src" | grep -c 'SDK_BASH_DISPATCHED' || true)" -ge 1 \
        && "$(grep -cF 'SDK_BASH_DISPATCHED' "$verdict_lib" || true)" -ge 1 \
        && "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -cF 'sdk_bash_map_result' || true)" -ge 1 ]] && echo 0 || echo 1)"
  rm -rf "$d2" "$d6" "$d7" "$d8" "$d9s" "$d11"
}

assert_sdk_bash_smoke

echo ""
echo "--- Bwrap userns sysctl drift detector (non-blocking) ---"

assert_bwrap_userns_drift_detector_nonblocking() {
  # Follow-up to #4932/#4941: ci-deploy.sh must read the host sysctl
  # kernel.apparmor_restrict_unprivileged_userns after the prod container starts
  # and surface a drift WARN — but it must be NON-BLOCKING (detection only), so a
  # drift reading never rolls back a deploy the way the reverted #4932 gating
  # probe did. Source-level guard: the drift branch must use `logger`, and the
  # whole userns check must NOT call `final_write_state 1` or `exit` (anchored on
  # the unique message tokens; non-vacuous — neither token existed pre-#4941).
  TOTAL=$((TOTAL + 1))

  local block
  # Extract the userns check block: the logger lines from the first
  # BWRAP_USERNS_SYSCTL token through the trailing "Deploy succeeded".
  block=$(awk '/BWRAP_USERNS_SYSCTL/{f=1} f{print} /Deploy succeeded/{f=0}' "$DEPLOY_SCRIPT" 2>/dev/null)

  # `|| true`: grep -c exits 1 on zero matches, which would abort under set -e.
  local has_ok has_drift gates
  has_ok=$(printf '%s\n' "$block" | grep -cF "BWRAP_USERNS_SYSCTL_CHECK: ok" || true)
  has_drift=$(printf '%s\n' "$block" | grep -cF "BWRAP_USERNS_SYSCTL_DRIFT" || true)
  # Non-blocking: the block must not contain a failure-write or exit.
  gates=$(printf '%s\n' "$block" | grep -cE 'final_write_state 1|exit 1|exit 0' || true)

  if [[ "$has_ok" -ge 1 && "$has_drift" -ge 1 && "$gates" -eq 0 ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: userns sysctl drift detector present and non-blocking"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: userns drift detector must be present and non-blocking (ok=$has_ok drift=$has_drift gating_calls=$gates)"
  fi
}

assert_bwrap_userns_drift_detector_nonblocking

echo ""
echo "--- Env file cleanup on all exit paths ---"

assert_env_file_cleanup() {
  local description="$1"
  local extra_env="${2:-}"

  TOTAL=$((TOTAL + 1))

  # Tracker dir survives both the deploy process and test subshell
  local tracker_dir
  tracker_dir=$(mktemp -d)

  local output actual_exit
  output=$(
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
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
    export ENV_FILE_TRACKER="$tracker_dir/env_file_path"
    create_base_mocks "$MOCK_DIR"
    # Default docker mock already honors MOCK_DOCKER_RUN_FAIL_CANARY and returns
    # exit 0 for exec (the cleanup scenario never needs bwrap tracing).

    # Mock mktemp: create a real temp file but record its path to the tracker
    cat > "$MOCK_DIR/mktemp" << 'MOCK'
#!/bin/bash
tmpfile=$(/usr/bin/mktemp "$@")
if [[ -n "${ENV_FILE_TRACKER:-}" ]]; then
  echo "$tmpfile" > "$ENV_FILE_TRACKER"
fi
echo "$tmpfile"
MOCK
    chmod +x "$MOCK_DIR/mktemp"

    eval "$extra_env"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # Check: does the env file still exist?
  if [[ -f "$tracker_dir/env_file_path" ]]; then
    local env_file_path
    env_file_path=$(cat "$tracker_dir/env_file_path")
    if [[ ! -f "$env_file_path" ]]; then
      PASS=$((PASS + 1))
      echo "  PASS: $description"
    else
      FAIL=$((FAIL + 1))
      echo "  FAIL: $description (env file still exists: $env_file_path)"
      rm -f "$env_file_path"  # clean up leaked file
    fi
  else
    # No env file was ever created (e.g., failure before resolve_env_file)
    PASS=$((PASS + 1))
    echo "  PASS: $description (no env file created)"
  fi

  rm -rf "$tracker_dir"
}

assert_env_file_cleanup "canary crash cleans up env file" \
  "export MOCK_DOCKER_RUN_FAIL_CANARY=1"

assert_env_file_cleanup "successful deploy cleans up env file" ""

echo ""
echo "--- Deploy state file (#2185 observability) ---"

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

# Happy path -> reason="ok", exit_code=0
assert_state_contains "happy path writes reason=ok" "ok" "0"

# Low disk -> reason="insufficient_disk_space"
assert_state_contains "low disk writes reason=insufficient_disk_space" \
  "insufficient_disk_space" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DF_LOW=1"

# Flock contention -> reason="lock_contention"
assert_state_contains "flock contention writes reason=lock_contention" \
  "lock_contention" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_FLOCK_CONTENDED=1"

# Docker pull failure -> reason=image_pull_failed (#6005). The pull is now against a
# PRIVATE package (M2 SPOF), so a denial is caught explicitly and a scrubbed, no-SSH
# pull_failure_event fires before aborting — replacing the legacy "unhandled" EXIT-trap
# fallthrough (the #2202 follow-up this comment anticipated).
assert_state_contains "docker pull fail writes reason=image_pull_failed (#6005)" \
  "image_pull_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DOCKER_PULL_FAIL=1"

# Canary container run crash -> unhandled via set -e. Today's behavior: docker run
# failures for the canary container fall through to the EXIT trap as "unhandled"
# (no explicit canary_crashed handler). When the follow-up adds a canary_crashed
# reason, this assertion will fail and force a single-direction update.
assert_state_contains "canary container run crash writes reason=unhandled" \
  "unhandled" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DOCKER_RUN_FAIL_CANARY=1"

# Canary health probe failure -> reason=canary_health_failed (per-layer reason
# taxonomy added in #3014 — replaces the legacy generic canary_failed reason).
assert_state_contains "canary health failure writes reason=canary_health_failed" \
  "canary_health_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_CANARY_FAIL=1"

# Per-layer canary failure reasons — each layer fails independently and writes
# its own reason for incident attribution.
assert_state_contains "canary /login 5xx writes reason=canary_login_failed" \
  "canary_login_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_LOGIN_5XX=1"

assert_state_contains "canary /dashboard 5xx writes reason=canary_dashboard_5xx" \
  "canary_dashboard_5xx" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_DASH_5XX=1"

assert_state_contains "canary error-boundary marker in body writes reason=canary_error_boundary" \
  "canary_error_boundary" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_DASH_ERROR_BODY=1"

assert_state_contains "canary Layer 3 JWT-claims failure writes reason=canary_layer3_jwt_claims" \
  "canary_layer3_jwt_claims" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_LAYER3_FAIL=1"

# -- Command parsing reason coverage (#2202) --
# These validations run BEFORE flock and Doppler resolution, so run_deploy_traced
# (with its generic docker/doppler mocks) exercises them correctly.

# Empty SSH_ORIGINAL_COMMAND -> reason=command_missing
assert_state_contains "empty command writes reason=command_missing" \
  "command_missing" "1" \
  ""

# Wrong field count (not 4) -> reason=command_malformed
assert_state_contains "malformed command writes reason=command_malformed" \
  "command_malformed" "1" \
  "deploy"

# Unknown action verb -> reason=action_unknown
assert_state_contains "unknown action writes reason=action_unknown" \
  "action_unknown" "1" \
  "notify web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# Unknown component -> reason=component_unknown
assert_state_contains "unknown component writes reason=component_unknown" \
  "component_unknown" "1" \
  "deploy unknown-app ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# Wrong image for component -> reason=image_mismatch
assert_state_contains "wrong image writes reason=image_mismatch" \
  "image_mismatch" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-attacker-repo v1.0.0"

# Malformed semver tag -> reason=tag_malformed
assert_state_contains "bad tag writes reason=tag_malformed" \
  "tag_malformed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform latest"

# -- Doppler reason coverage (#2202), RE-ORDERED by #8036 1c --------------------------------
# Doppler reasons require run_deploy_doppler (restricted PATH + configurable doppler mock);
# pass it as the 6th arg to assert_state_contains.
#
# THE TERMINAL REASON MOVED, AND THAT IS A REAL CONSEQUENCE OF 1c, NOT A TEST DETAIL.
# `resolve_env_file` still classifies a Doppler failure into `doppler_unavailable` /
# `doppler_token_missing` / `doppler_fetch_failed`, and those arms are UNCHANGED. But it runs
# AFTER the pull, and after 1c the pull is the first thing a Doppler-less host cannot do: zot is
# the only registry, its URL and credential come from Doppler, and there is no GHCR fallback to
# carry the deploy to `resolve_env_file` any more. So the deploy now dies at the pull with
# `image_pull_failed`, and the three specific reasons are UNREACHABLE on the paths that used to
# produce them.
#
# That loses diagnostic specificity, so 1c pays it back where it is lost rather than accepting
# it: the terminal `pull_failure_event` carries `ZOT_GATE_STATUS`, and `zot_gate_and_login` emits
# a matching `ZOT_GATE_DEGRADED: reason=<measured>` journald line. The rows below assert BOTH —
# the new terminal reason AND that the cause is still named — because asserting only
# `image_pull_failed` would pass against a version that reports a credential problem as a bare
# registry outage, which is the regression this pairing exists to prevent.
#
# (Pre-1c these read `doppler_unavailable` / `doppler_token_missing` / `doppler_fetch_failed`
# with exit 1. The exit code is unchanged.)
_assert_doppler_pull_terminal() {
  local desc="$1" extra="$2" want_gate_reason="$3"
  TOTAL=$((TOTAL + 1))
  local sd sf out rc=0 reason exitc
  sd=$(mktemp -d); sf="$sd/ci-deploy.state"
  out=$(
    eval "$extra"
    export CI_DEPLOY_STATE="$sf"
    export MOCK_LOGGER_CAPTURE_FILE="$sd/logger.txt"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) || rc=$?
  read_state_reason_and_exit "$sf" reason exitc
  local gate_named=n
  grep -qF "ZOT_GATE_DEGRADED: reason=${want_gate_reason}" "$sd/logger.txt" 2>/dev/null && gate_named=y
  if [[ "$rc" -eq 1 && "$reason" == "image_pull_failed" && "$gate_named" == "y" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $desc"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $desc (rc=$rc reason=$reason gate_reason_named=$gate_named, want rc=1 / image_pull_failed / ${want_gate_reason})"
    grep -E 'ZOT_GATE|IMAGE_PULL' "$sd/logger.txt" 2>/dev/null | sed 's/^/          /' | head -5
  fi
  rm -rf "$sd"
}
_assert_doppler_pull_terminal \
  "missing doppler binary -> image_pull_failed, cause named no_doppler_binary (#8036 1c)" \
  "export MOCK_DOPPLER_MISSING=1" no_doppler_binary
_assert_doppler_pull_terminal \
  "unset DOPPLER_TOKEN -> image_pull_failed, cause named no_doppler_token (#8036 1c)" \
  "export MOCK_DOPPLER_TOKEN_UNSET=1" no_doppler_token
_assert_doppler_pull_terminal \
  "doppler fetch failure -> image_pull_failed, cause named cred_read_failed (#8036 1c)" \
  "export MOCK_DOPPLER_FAIL=1" cred_read_failed

# -- Bwrap sandbox verification failure (#2202) --
# canary_sandbox_failed is written when `docker exec soleur-web-platform-canary bwrap ...`
# fails after the canary is running and healthy. Needs a custom docker mock that accepts
# `run` and curl-health-check but fails on `exec ... bwrap`.
assert_canary_sandbox_failed_state() {
  TOTAL=$((TOTAL + 1))

  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"

  local output actual_exit
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local actual_reason actual_exit_code
  if [[ ! -f "$state_file" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: canary_sandbox_failed writes reason (state file was never written)"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

  if [[ "$actual_reason" == "canary_sandbox_failed" ]] && [[ "$actual_exit_code" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: bwrap sandbox failure writes reason=canary_sandbox_failed"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: bwrap sandbox failure writes reason=canary_sandbox_failed"
    echo "        expected: reason=canary_sandbox_failed exit_code=1"
    echo "        actual:   reason=$actual_reason exit_code=$actual_exit_code"
    echo "        state:    $(cat "$state_file")"
    echo "        output:   $output"
  fi

  rm -rf "$state_dir"
}

assert_canary_sandbox_failed_state

# -- #8016: the blocking bwrap probe must self-report --------------------------------
# The 2026-09-09 v0.264.6 rollback emitted exactly one journald line:
#   DEPLOY_ROLLBACK: bwrap sandbox non-functional in <registry>/<image>:v0.264.6
# and nothing else. `2>&1` inside the `if !` merged the probe's stderr into the
# script's stdout, which journald never sees, so the deploy rolled back leaving zero
# evidence of cause. These scenarios pin the fields that make the next occurrence
# self-diagnosing.
#
# Anchor discipline (cq-assert-anchor-not-bare-token): every assertion SELECTS the one
# line containing the rollback marker and then tests fields ON THAT LINE. A bare
# `grep -q err_chars` over the whole capture would pass on any line anywhere. A second
# DEPLOY_ROLLBACK emitter (canary-health) lives in the same file, which is why the
# selector is the full 'bwrap sandbox non-functional' phrase and never DEPLOY_ROLLBACK
# alone -- and why the match count is asserted to be exactly 1 rather than head -1'd
# (head -1 stops at the first match and makes the count assertion vacuous).
assert_blocking_probe_line() {
  local desc="$1" stderr_val="$2" rc_val="$3" sleep_val="$4"
  shift 4
  # remaining args: extended-regex field assertions applied to the SELECTED line
  TOTAL=$((TOTAL + 1))

  local d state_file logger_file output
  d=$(mktemp -d)
  state_file="$d/ci-deploy.state"
  logger_file="$d/logger.txt"
  : > "$logger_file"

  output=$(
    # These exports live INSIDE this subshell on purpose. Hoisting
    # MOCK_LOGGER_CAPTURE_FILE to file scope contaminates the four later scenarios
    # that arm their own capture file.
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    export MOCK_BWRAP_FAIL_STDERR="$stderr_val"
    export MOCK_BWRAP_FAIL_RC="$rc_val"
    [[ -n "$sleep_val" ]] && export MOCK_BWRAP_FAIL_SLEEP="$sleep_val"
    [[ -n "${MOCK_BWRAP_CSTATE:-}" ]] && export MOCK_BWRAP_CSTATE
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) || true

  local marker='DEPLOY_ROLLBACK: bwrap sandbox non-functional'
  local hits line
  hits=$(grep -cF "$marker" "$logger_file" || true)

  if [[ "$hits" != "1" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $desc (expected exactly 1 rollback line, got $hits)"
    echo "        journald capture:"; sed 's/^/          /' "$logger_file"
    # A zero-count here usually means the deploy aborted BEFORE the probe; without the
    # deploy's own output there is no evidence of why (review finding, #8026).
    echo "        deploy output (tail):"; printf '%s\n' "$output" | tail -n 25 | sed 's/^/          /'
    rm -rf "$d"
    return
  fi

  # `|| true`: the count assertion above guarantees exactly one match, so grep cannot
  # exit non-zero here -- but under `set -e` a capture of a grep that CAN return 1 is
  # the lint-shell-capture-exit S1 class, and the linter cannot see the count guard.
  line=$(grep -F "$marker" "$logger_file" || true)

  local pat failed=0
  for pat in "$@"; do
    if ! printf '%s' "$line" | grep -cE -- >/dev/null "$pat"; then
      failed=1
      echo "  (missing field pattern: $pat)"
    fi
  done

  if [[ "$failed" == "0" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $desc"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $desc"
    echo "        line: $line"
    echo "        deploy output (tail):"; printf '%s\n' "$output" | tail -n 25 | sed 's/^/          /'
  fi

  rm -rf "$d"
}

# INSTRUMENT CONTROL -- run FIRST, because every scenario below is scored through this
# helper. assert_blocking_probe_line decides its own pass/fail, which means it is disarmable
# INDEPENDENTLY of pass()/fail() and of any assertion-count floor: flipping its `failed=1` to
# `failed=0` silently voids every field anchor in four scenarios while TOTAL/PASS/FAIL still
# reconcile exactly. Measured -- that mutant survived the whole suite. This drives the helper
# with a pattern that CANNOT match and requires it to report failure.
assert_probe_helper_positive_control() {
  local _p0=$PASS _f0=$FAIL _t0=$TOTAL
  # Output suppressed: the inner call is SUPPOSED to fail, and an unsuppressed `FAIL:` line
  # here would be indistinguishable from a real failure to any log scanner.
  assert_blocking_probe_line \
    "(instrument control -- expected failure, unwound below)" \
    "bwrap: No permissions to create new namespace" 1 "" \
    'THIS_PATTERN_CANNOT_MATCH_ANY_ROLLBACK_LINE' >/dev/null 2>&1
  local _fired=$(( FAIL - _f0 ))
  # Unwind the control's own bookkeeping, then score the control itself.
  PASS=$_p0; FAIL=$_f0; TOTAL=$_t0
  TOTAL=$((TOTAL + 1))
  if [[ "$_fired" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 instrument control: assert_blocking_probe_line can still FAIL"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 instrument control: the helper did NOT fail on an unmatchable pattern"
    echo "        every #8016 field assertion below is therefore vacuous"
  fi
}
assert_probe_helper_positive_control

# -- #9871 / #9860: a failed canary must self-diagnose --------------------------------------
# Two production failures (v0.334.0: `bwrap: Unexpected capabilities`, then rc=126 `Operation not
# permitted`) were read off a 200-char stderr tail and cost hours of inference, because nothing recorded
# the container's capability sets, the binary's file caps, or the posture it ran under. On a sandbox
# failure ci-deploy.sh now runs ONE bounded read-only bundle inside the still-running canary and emits it
# as SOLEUR_CANARY_SANDBOX_DIAG lines (free text last, quote-bounded, credential-scrubbed) BEFORE the
# teardown. The bundle must never change the deploy's verdict: every row below that perturbs it
# (failing, hanging, flooding, journald down) re-asserts exit code, state reason and the unchanged
# rollback line against a baseline run.
DIAG_DEPLOY_CMD="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
DIAG_LINE_RE='^-t ci-deploy SOLEUR_CANARY_SANDBOX_DIAG: image=[^ ]+ trigger=(legacy|faithful|sdk_smoke) section=[a-z_0-9]+ val="[^"]*"$'

# run_diag_case <dir> [VAR=value ...]: one deploy in bwrap-fail mode. Sets DC_OUT DC_RC DC_REASON DC_EXIT and
# leaves $dir/{logger,seq,diaglog,klog,sudolog,ci-deploy.state}. Exports live in the subshell only.
run_diag_case() {
  local dc_dir="$1"; shift
  assert_fixture_dir "$dc_dir"
  : > "$dc_dir/logger"; : > "$dc_dir/seq"; : > "$dc_dir/diaglog"; : > "$dc_dir/klog"; : > "$dc_dir/sudolog"; rm -f "$dc_dir/ci-deploy.state"
  DC_OUT=$(
    export CI_DEPLOY_STATE="$dc_dir/ci-deploy.state" MOCK_DOCKER_MODE=bwrap-fail MOCK_LOGGER_CAPTURE_FILE="$dc_dir/logger" \
           MOCK_CANARY_SEQ_LOG="$dc_dir/seq" MOCK_CANARY_DIAG_LOG="$dc_dir/diaglog" MOCK_KLOG_LOG="$dc_dir/klog" \
           MOCK_SUDO_LOG="$dc_dir/sudolog"
    # shellcheck disable=SC2163  # each argument is a NAME=value pair; export "NAME=value" is valid
    for _kv in "$@"; do export "$_kv"; done
    run_deploy "$DIAG_DEPLOY_CMD" 2>&1
  ) && DC_RC=0 || DC_RC=$?
  DC_REASON=""; DC_EXIT=""
  if [[ -f "$dc_dir/ci-deploy.state" ]]; then read_state_reason_and_exit "$dc_dir/ci-deploy.state" DC_REASON DC_EXIT; fi
}

# diag_check <description> <status-of-the-condition> [detail]: one counted assertion.
diag_check() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $1"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $1"
    if [[ -n "${3:-}" ]]; then printf '%s\n' "$3" | sed 's/^/        /'; fi
  fi
}

# The ONE rollback line with its timing field removed (ms varies run to run; every other field is stable).
diag_rollback_line() { { grep -F 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$1" || true; } | sed -E 's/ ms=[0-9]+//'; }
diag_line_count() { { grep -cF 'SOLEUR_CANARY_SANDBOX_DIAG:' "$1" || true; }; }
# has_f / has_e <pattern> <haystack>: grep -q over a here-string, never `producer | grep -q` (pipefail + early exit).
has_f() { grep -qF -- "$1" <<<"$2"; }
has_e() { grep -qE -- "$1" <<<"$2"; }
# The DIAG section names in emission order, space-joined. The in-container list is the ONE constant both
# the mock's default body (D1c) and the REAL extracted script (D9) are pinned to, so the mock cannot drift.
D_SECTIONS="id proc lsm files caps prov direct_version direct_probe sdk_probe sdk_noproc kernel_ns"
# The emitter-minted rows, in emission order (#9860 added kdeny between kernel and done).
D_HOST_TAIL="host hostsec kernel kdeny done"
diag_sections() { { grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$1" || true; } | awk '{for (i = 1; i <= NF; i++) if ($i ~ /^section=/) { sub(/^section=/, "", $i); printf "%s ", $i; break }}' | sed 's/ $//'; }
# One `diag` entry per bundle exec in the sequence log (the exec argv spans many lines, so wc -l of diaglog is not a count).
diag_exec_count() { { grep -c '^diag$' "$1/seq" || true; }; }

# D8 -- INSTRUMENT CONTROL, run first: the line-shape regex must accept a well-formed line and reject two
# malformed ones, or every D1/D3/D4 shape assertion below is vacuous.
_d8_good='-t ci-deploy SOLEUR_CANARY_SANDBOX_DIAG: image=r/i:v1 trigger=legacy section=proc val="CapEff=0 Seccomp=2"'
_d8_bad1='-t ci-deploy SOLEUR_CANARY_SANDBOX_DIAG: image=r/i:v1 trigger=legacy section=proc val="a" tail=1'
_d8_bad2='-t ci-deploy SOLEUR_CANARY_SANDBOX_DIAG: image=r/i:v1 trigger=legacy section=proc val="a"b"'
_d8_ok=0
if has_e "$DIAG_LINE_RE" "$_d8_good" \
   && ! has_e "$DIAG_LINE_RE" "$_d8_bad1" \
   && ! has_e "$DIAG_LINE_RE" "$_d8_bad2"; then _d8_ok=1; fi
diag_check "#9871 D8 instrument control: the DIAG line-shape regex accepts a good line and rejects two malformed ones" "$((1 - _d8_ok))"
unset _d8_good _d8_bad1 _d8_bad2 _d8_ok

DIAGD=$(mktemp -d); assert_fixture_dir "$DIAGD"

# D1 -- a sandbox failure emits the bundle once, in order, in shape.
run_diag_case "$DIAGD"
D1_N=$(diag_line_count "$DIAGD/logger")
diag_check "#9871 D1a: a failed blocking probe still rolls back (exit 1, reason=canary_sandbox_failed)" \
  "$([[ "$DC_RC" == 1 && "$DC_REASON" == canary_sandbox_failed && "$DC_EXIT" == 1 ]] && echo 0 || echo 1)" "rc=$DC_RC reason=$DC_REASON exit=$DC_EXIT"
diag_check "#9871 D1b: exactly one diag exec is made (the log is non-empty first: no vacuous pass)" \
  "$([[ -s "$DIAGD/diaglog" && "$(diag_exec_count "$DIAGD")" == 1 ]] && echo 0 || echo 1)" "diag execs: $(diag_exec_count "$DIAGD")"
diag_check "#9871 D1c: the DIAG sections are exactly the eleven in-container names, then host, hostsec, kernel, kdeny, done, in order" \
  "$([[ "$(diag_sections "$DIAGD/logger")" == "$D_SECTIONS $D_HOST_TAIL" ]] && echo 0 || echo 1)" "sections: $(diag_sections "$DIAGD/logger") (lines: $D1_N)"
D1_BAD=$({ grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" || true; } | { grep -vE -- "$DIAG_LINE_RE" || true; })
diag_check "#9871 D1d: every DIAG line is shaped section=<name> val=\"...\" with the free text last and quote-bounded" \
  "$([[ -z "$D1_BAD" && "$D1_N" -ge 1 ]] && echo 0 || echo 1)" "$D1_BAD"
D1_RB=$({ grep -nF 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$DIAGD/logger" || true; } | head -n 1 | cut -d: -f1)
D1_FD=$({ grep -nF 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" || true; } | head -n 1 | cut -d: -f1)
diag_check "#9871 D1e: the bundle is emitted AFTER the DEPLOY_ROLLBACK line" \
  "$([[ -n "$D1_RB" && -n "$D1_FD" && "$D1_RB" -lt "$D1_FD" ]] && echo 0 || echo 1)" "rollback line $D1_RB, first diag line $D1_FD"
diag_check "#9871 D1f: the bundle runs BEFORE the canary is stopped and removed" \
  "$(awk '/^diag$/{d=1} /^stop$/&&d{s=1} /^rm$/&&d&&s{r=1} END{exit !(d&&s&&r)}' "$DIAGD/seq" && echo 0 || echo 1)" "$(tr '\n' ' ' < "$DIAGD/seq")"
# D1g runs against the mock that models real docker: a template that bundles the posture with a bare
# SecurityOpt gets the ~12 KB inline profile, `head -c` + the 200-char tail then keep only profile JSON and
# capadd/capdrop/priv/aa are GONE (the #9871 review P1). Split rows keep each field readable.
diag_check "#9871 D1g: the host row carries cap-add, cap-drop, privileged and the AppArmor profile; hostsec carries the AppArmor entry and a cut seccomp entry, not the inlined profile" \
  "$(grep -qE 'section=host val="capadd=\[\] capdrop=\[ALL\] priv=false aa=soleur-bwrap"$' "$DIAGD/logger" \
     && grep -qE "section=hostsec val=\"apparmor=soleur-bwrap seccomp=\{'defaultAction':'SCMP_ACT_ERRNO \"\$" "$DIAGD/logger" && echo 0 || echo 1)" \
  "$(grep -E 'section=(host|hostsec) ' "$DIAGD/logger" | cut -c1-260)"
diag_check "#9871 D1h: the diag exec targets exactly the canary container and carries no --privileged/-u/--user/-e/--env before the shell" \
  "$([[ "$(head -n 1 "$DIAGD/diaglog" | sed 's| /bin/sh -c.*||')" == "exec soleur-web-platform-canary" ]] && echo 0 || echo 1)" "$(head -n 1 "$DIAGD/diaglog" | cut -c1-120)"
diag_check "#9871 D1i: the bundle ends with a done row carrying the exec's exit status and line count" \
  "$(grep -qE 'section=done val="exec_rc=0 lines=11 capped=0 bytes=[0-9]+"$' "$DIAGD/logger" && echo 0 || echo 1)" "$(grep -F 'section=done' "$DIAGD/logger" | cut -c1-200)"
D1_BASE_RB=$(diag_rollback_line "$DIAGD/logger")

# D2 -- no failure, no bundle: neither a clean probe nor one that merely wrote to stderr.
for d2_mode in "clean|" "chatter|bwrap: warning namespace fallback engaged"; do
  d2_label="${d2_mode%%|*}"; d2_stderr="${d2_mode#*|}"
  run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 "MOCK_BWRAP_FAIL_STDERR=$d2_stderr"
  diag_check "#9871 D2 ($d2_label): a passing probe makes no diag exec and emits no DIAG line, and the deploy did not roll back" \
    "$([[ ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 && "$(diag_exec_count "$DIAGD")" == 0 && "$DC_REASON" != canary_sandbox_failed ]] && echo 0 || echo 1)" \
    "diaglog bytes=$(wc -c < "$DIAGD/diaglog" | tr -d ' ') diag lines=$(diag_line_count "$DIAGD/logger") execs=$(diag_exec_count "$DIAGD") reason=$DC_REASON"
done
unset d2_mode d2_label d2_stderr
# D2c -- the other failure direction: a canary that fails its /health check rolls back for a NON-sandbox reason and
# never reaches the bwrap probe, so no bundle may run. The rollback is asserted (a deploy that simply succeeded
# would also have no diag).
run_diag_case "$DIAGD" MOCK_CURL_CANARY_FAIL=1
diag_check "#9871 D2c: a canary /health failure rolls back without a diag exec or DIAG line" \
  "$([[ "$DC_RC" != 0 && "$DC_REASON" != canary_sandbox_failed && ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 && "$(diag_exec_count "$DIAGD")" == 0 ]] && echo 0 || echo 1)" \
  "rc=$DC_RC reason=$DC_REASON execs=$(diag_exec_count "$DIAGD") lines=$(diag_line_count "$DIAGD/logger")"

# D3 -- the bundle can never change the deploy's verdict.
diag_inert() {  # <description> [VAR=value ...]
  local desc="$1"; shift
  local t0=$SECONDS
  run_diag_case "$DIAGD" "$@"
  local took=$(( SECONDS - t0 ))
  diag_check "$desc" \
    "$([[ "$DC_RC" == 1 && "$DC_REASON" == canary_sandbox_failed && "$DC_EXIT" == 1 \
        && "$(diag_rollback_line "$DIAGD/logger")" == "$D1_BASE_RB" \
        && "$(awk '/^diag$/{d=1} /^stop$/&&d{s=1} /^rm$/&&d&&s{r=1} END{exit !(d&&s&&r)}' "$DIAGD/seq"; echo $?)" == 0 \
        && "$took" -lt 20 ]] && echo 0 || echo 1)" \
    "rc=$DC_RC reason=$DC_REASON exit=$DC_EXIT took=${took}s seq=$(tr '\n' ' ' < "$DIAGD/seq")"
}
diag_inert "#9871 D3a: a failing diag exec (rc=1) leaves exit code, state reason, rollback line and teardown unchanged" MOCK_CANARY_DIAG_RC=1
diag_inert "#9871 D3b: a hanging diag exec is cut at CANARY_DIAG_TIMEOUT and changes nothing else" MOCK_CANARY_DIAG_SLEEP=60 CANARY_DIAG_TIMEOUT=1
diag_inert "#9871 D3c: a 4 MB diag output is bounded and changes nothing else" MOCK_CANARY_DIAG_BIG=1
run_diag_case "$DIAGD" MOCK_CANARY_DIAG_BIG=1
diag_check "#9871 D3c2: a 4 MB diag output yields at most 16 in-container DIAG lines (plus host, hostsec, kernel, kdeny, done)" \
  "$([[ "$(diag_line_count "$DIAGD/logger")" -le 21 ]] && echo 0 || echo 1)" "lines: $(diag_line_count "$DIAGD/logger")"
D3C3_OUT=$(for _i in $(seq 1 40); do printf 'id n=%s\n' "$_i"; done)
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=$D3C3_OUT"
D3C3_SECS=$(diag_sections "$DIAGD/logger")
D3C3_EXP="$(printf 'id %.0s' $(seq 1 16))$D_HOST_TAIL"
diag_check "#9871 D3c3: 40 in-container lines are capped at exactly 16 rows and the done row reports lines=16 capped=1" \
  "$([[ "$D3C3_SECS" == "$D3C3_EXP" ]] && grep -qE 'section=done val="exec_rc=0 lines=16 capped=1 ' "$DIAGD/logger" && echo 0 || echo 1)" "sections: $D3C3_SECS"
unset D3C3_OUT D3C3_SECS D3C3_EXP _i
diag_inert "#9871 D3d: journald failing for the DIAG lines leaves exit code, state reason, rollback line and teardown unchanged" MOCK_LOGGER_FAIL_MATCH=SOLEUR_CANARY_SANDBOX_DIAG
diag_inert "#9871 D3e: a non-numeric CANARY_DIAG_TIMEOUT falls back to the default and changes nothing else" CANARY_DIAG_TIMEOUT=abc
diag_inert "#9871 D3f: a hung host-side docker inspect is cut at 3 s and changes nothing else" MOCK_INSPECT_SLEEP=60
diag_inert "#9871 D3g: a hung docker version is cut at 3 s and changes nothing else" MOCK_DOCKER_VERSION_SLEEP=60
run_diag_case "$DIAGD" MOCK_CANARY_DIAG_SLEEP=60 CANARY_DIAG_TIMEOUT=1
D3H_TO=$(grep -F 'section=done' "$DIAGD/logger" || true)
run_diag_case "$DIAGD" MOCK_CANARY_DIAG_RC=1
D3H_RC=$(grep -F 'section=done' "$DIAGD/logger" || true)
diag_check "#9871 D3h: the done row tells a timed-out exec (exec_rc=124) from a failing one (exec_rc=1) from a clean one" \
  "$([[ "$D3H_TO" == *'val="exec_rc=124 '* && "$D3H_RC" == *'val="exec_rc=1 '* ]] && echo 0 || echo 1)" "timeout: $D3H_TO | failing: $D3H_RC"
unset D3H_TO D3H_RC

# D4 -- the bundle is a credential sink: shapes are scrubbed from both egress paths.
D4_DP='dp.st.''prd.Fx9aQ2mZ7vTbL4nKc8RdYw3Hs5Jp'
D4_SK='sk_''live_Fx9aQ2mZ7vTbL4nKc8RdYw'
D4_GH='gh''p_Fx9aQ2mZ7vTbL4nKc8RdYw3Hs5JpQr1'
D4_JWT='ey''Jhbgcioijiuzi1nirx9.eyJzdWIiOiJmaXh0dXJlIn0.Fx9aQ2mZ7vTbL4nKc8RdYw'
D4_OUT=$(printf '%s\n' "proc tok=$D4_DP" "files k=$D4_SK" "caps g=$D4_GH" "prov j=$D4_JWT" 'lsm a" injected="1')
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=$D4_OUT"
D4_LEAK=0
for _f in "$D4_DP" "$D4_SK" "$D4_GH" "$D4_JWT"; do
  if grep -qF -- "$_f" "$DIAGD/logger" || has_f "$_f" "$DC_OUT"; then D4_LEAK=1; fi
done
diag_check "#9871 D4a: no credential-shaped fixture reaches the journald capture or the deploy stdout" "$D4_LEAK"
diag_check "#9871 D4b: the scrub left a REDACTED marker (it ran, rather than the fixtures never arriving)" \
  "$(has_f 'REDACTED' "$(grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" || true)" && echo 0 || echo 1)"
D4_BAD=$({ grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" || true; } | { grep -vE -- "$DIAG_LINE_RE" || true; })
diag_check "#9871 D4c: a doubled-quote injection in a section value cannot break the line shape" \
  "$([[ -z "$D4_BAD" && "$(diag_line_count "$DIAGD/logger")" -ge 4 ]] && echo 0 || echo 1)" "$D4_BAD"
# A token that straddles the 8192-byte read cut: nothing usable of it may survive on either sink.
D4_PAD=$(printf '%*s' 8169 '' | tr ' ' a)
D4_STRAD='dp.st.''prd.Zk3pQ8mWv2TbL9nKc4RdYw7Hs1JpXe'
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=proc ${D4_PAD}${D4_STRAD}"
diag_check "#9871 D4d: a token cut mid-way by the 8192-byte read leaves none of its secret part on either sink" \
  "$({ grep -qF -- 'Zk3pQ8mW' "$DIAGD/logger" || has_f 'Zk3pQ8mW' "$DC_OUT"; } && echo 1 || echo 0)"
unset D4_DP D4_SK D4_GH D4_JWT D4_OUT D4_LEAK D4_BAD D4_PAD D4_STRAD _f
# D4e -- the RETENTION direction: a scrubber that over-redacts destroys the very diagnostics (a missing shared
# object, a digest, a registry endpoint) the bundle exists to carry. Each is shaped like the risk.
D4E_OUT=$(printf '%s\n' 'files so=/usr/lib/x86_64-linux-gnu/libkeyring.so.1 bak=/etc/keystore.p12.bak' \
  'prov dig=sha256:9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08 reg=registry:5000')
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=$D4E_OUT"
D4E_MISS=""
for _f in '/usr/lib/x86_64-linux-gnu/libkeyring.so.1' '/etc/keystore.p12.bak' 'sha256:9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08' 'registry:5000'; do
  grep -qF -- "$_f" "$DIAGD/logger" || D4E_MISS="$D4E_MISS $_f"
done
diag_check "#9871 D4e: a path, a library name, a sha256 digest and a host:port survive the scrub verbatim" \
  "$([[ -z "$D4E_MISS" ]] && echo 0 || echo 1)" "missing:$D4E_MISS"
# D4f -- the env-value arm: a bare secret that matches NO shape rule is redacted only because it is in the deploy's
# env file. The control run (env file unarmed) must show it verbatim, or the armed run proves nothing.
D4F_VAL='Qm7xK2pV9dLw4TnR8sYb3HcZ'
D4F_BODY=$(mktemp "$DIAGD/envbody.XXXXXX")
printf 'DOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\nDIAG_PROBE_SECRET=%s\n' "$D4F_VAL" > "$D4F_BODY"
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=proc leaked=$D4F_VAL"
diag_check "#9871 D4f control: with the env file unarmed the bare value is NOT redacted (so the armed row below is a real measurement)" \
  "$(grep -qF -- "$D4F_VAL" "$DIAGD/logger" && echo 0 || echo 1)"
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=proc leaked=$D4F_VAL" "MOCK_GAK_PRD_BODY=$D4F_BODY"
diag_check "#9871 D4f: with the value in the deploy env file it reaches neither the journald capture nor the deploy stdout" \
  "$({ grep -qF -- "$D4F_VAL" "$DIAGD/logger" || has_f "$D4F_VAL" "$DC_OUT"; } && echo 1 || echo 0)"
unset D4E_OUT D4E_MISS D4F_VAL D4F_BODY _f
# D4g -- container output cannot mint a host-side row: only the emitter writes host/hostsec/kernel/kdeny/done, so a
# forged first word (or an exec error line) is demoted to section=raw instead of becoming a trusted-looking row.
D4G_OUT=$(printf '%s\n' 'host forged=1' 'hostsec forged=1' 'kernel forged=1' 'kdeny forged=1' 'done exec_rc=0 forged=1' 'kernel_nsX forged=1' 'unable to find user soleur')
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=$D4G_OUT"
D4G_SECS=$(diag_sections "$DIAGD/logger")
diag_check "#9871 D4g: forged host/hostsec/kernel/kdeny/done first words, a prefix of an allowed name and an exec error line all become section=raw; the real emitter rows stay unique" \
  "$([[ "$D4G_SECS" == "raw raw raw raw raw raw raw $D_HOST_TAIL" ]] && echo 0 || echo 1)" "sections: $D4G_SECS"
unset D4G_OUT D4G_SECS

# D5 -- source census over the bundle region.
D5_SRC=$(sed -n '/^# CANARY_DIAG_BEGIN/,/^# CANARY_DIAG_END/p' "$DEPLOY_SCRIPT")
diag_check "#9871 D5a: the census region is found and holds the three functions and the script (positive control)" \
  "$(has_e '^CANARY_DIAG_SCRIPT=' "$D5_SRC" && has_e '^_canary_diag_emit\(\)' "$D5_SRC" && has_e '^emit_canary_sandbox_diag\(\)' "$D5_SRC" && has_e '^_canary_kdeny_read\(\)' "$D5_SRC" && echo 0 || echo 1)"
D5_BAD=$(printf '%s\n' "$D5_SRC" | grep -vE '^[[:space:]]*#' | grep -nE '(^|[^A-Za-z0-9_.-])env([[:space:]]|$)|environ|export[[:space:]]|\.Config|\{\{[[:space:]]*json|die-with-parent|^[[:space:]]*set[[:space:]]|cmdline|compgen|declare[[:space:]]|printenv[[:space:]]+[^B[:space:]]' || true)
# Allowlist, not only a denylist: the printenv calls are EXACTLY the two literal names.
D5_PE=$(printf '%s\n' "$D5_SRC" | grep -vE '^[[:space:]]*#' | grep -oE 'printenv [A-Za-z_]+' | sort | tr '\n' ' ') || true
diag_check "#9871 D5b: the bundle never dumps the environment (no bare env, environ, cmdline, export -p, declare, .Config.Env), printenv names exactly BUILD_SHA and BUILD_VERSION, and it never sets shell options" \
  "$([[ -z "$D5_BAD" && "$D5_PE" == 'printenv BUILD_SHA printenv BUILD_VERSION ' && "$(printf '%s\n' "$D5_SRC" | grep -vE '^[[:space:]]*#' | grep -o 'printenv' | grep -c .)" == 2 ]] && echo 0 || echo 1)" "$D5_BAD | printenv: $D5_PE"
D5_LOGGERS=$(grep -c 'logger -t .*SOLEUR_CANARY_SANDBOX_DIAG' "$DEPLOY_SCRIPT" || true)
diag_check "#9871 D5c: the marker is emitted from exactly one logger call (inside _canary_diag_emit, which scrubs first)" \
  "$([[ "$D5_LOGGERS" == 1 ]] && has_f 'SOLEUR_CANARY_SANDBOX_DIAG' "$(grep -A8 '^_canary_diag_emit()' <<<"$D5_SRC")" && echo 0 || echo 1)" "logger calls: $D5_LOGGERS"
D5_CALLS=$(grep -nE '^[[:space:]]*(if .*; then )?emit_canary_sandbox_diag (legacy|faithful|sdk_smoke)' "$DEPLOY_SCRIPT" || true)
D5_CALLS_BAD=$(printf '%s\n' "$D5_CALLS" | grep -v '|| true' | grep -v '^$' || true)
diag_check "#9871 D5d: all three call sites (legacy, faithful, sdk_smoke) exist and each ends in '|| true' (a diag failure can never abort the deploy)" \
  "$([[ "$(printf '%s\n' "$D5_CALLS" | grep -c .)" == 3 && -z "$D5_CALLS_BAD" ]] && echo 0 || echo 1)" "calls: $D5_CALLS"
# D5e -- every docker call in the region is bounded: the three host-side ones by `timeout 3`, the exec by
# `timeout -k 3 "$CANARY_DIAG_TIMEOUT"`. The positive count keeps the census from passing over a region it cannot read.
D5_CODE=$(printf '%s\n' "$D5_SRC" | grep -vE '^[[:space:]]*#') || true
D5_HOST_UNB=$(printf '%s\n' "$D5_CODE" | grep -E 'docker (inspect|version)' | grep -vE 'timeout 3 docker (inspect|version)' || true)
D5_EXEC_UNB=$(printf '%s\n' "$D5_CODE" | grep -E 'docker exec' | grep -vF 'timeout -k 3 "$CANARY_DIAG_TIMEOUT" docker exec soleur-web-platform-canary ' || true)
D5_HOST_N=$(printf '%s\n' "$D5_CODE" | grep -cE 'timeout 3 docker (inspect|version)' || true)
diag_check "#9871 D5e: every docker call in the bundle is bounded (3 host-side timeout-3 calls, exec under timeout -k 3) and the exec read is capped at 8192 bytes" \
  "$([[ -z "$D5_HOST_UNB" && -z "$D5_EXEC_UNB" && "$D5_HOST_N" == 3 ]] && has_f '| head -c 8192; exit "${PIPESTATUS[0]}")"' "$D5_CODE" && echo 0 || echo 1)" "unbounded: $D5_HOST_UNB $D5_EXEC_UNB (host-side bounded: $D5_HOST_N)"
diag_check "#9871 D5f: CANARY_DIAG_TIMEOUT is length-bounded and clamped to 60 s with a 30 s fallback (no 64-bit wraparound), and the container shell reads its OWN /proc/\$\$/status, not the sed child's" \
  "$(has_f 'CANARY_DIAG_TIMEOUT="${CANARY_DIAG_TIMEOUT:-30}"' "$D5_SRC" && has_f '(( CANARY_DIAG_TIMEOUT <= 60 )) || CANARY_DIAG_TIMEOUT=30' "$D5_SRC" && has_f '=~ ^[1-9][0-9]?$ ]]' "$D5_SRC" && has_f '/proc/$$/status' "$D5_SRC" && ! has_f '/proc/self/status' "$D5_SRC" && echo 0 || echo 1)"
unset D5_SRC D5_BAD D5_PE D5_LOGGERS D5_CALLS D5_CALLS_BAD D5_CODE D5_HOST_UNB D5_EXEC_UNB D5_HOST_N

# D6 -- the faithful canary's sandbox_broken verdict emits the same bundle (the two triggers are mutually exclusive in one run), never gating.
D6_BROKEN='{"verdict":"sandbox_broken","reason":"bwrap_operation_not_permitted","sdkVersion":"0.3.284"}'
run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 MOCK_BWRAP_FAIL_STDERR= "MOCK_CANARY_REPLAY_OUT=$D6_BROKEN"
diag_check "#9871 D6a: a faithful sandbox_broken verdict (legacy probe green) emits the bundle once with trigger=faithful and does not roll back" \
  "$([[ "$(diag_exec_count "$DIAGD")" == 1 && "$(diag_sections "$DIAGD/logger")" == "$D_SECTIONS $D_HOST_TAIL" \
      && "$(grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" | grep -vc 'trigger=faithful' || true)" == 0 \
      && "$DC_REASON" != canary_sandbox_failed ]] && echo 0 || echo 1)" \
  "diag execs=$(diag_exec_count "$DIAGD") lines=$(diag_line_count "$DIAGD/logger") reason=$DC_REASON"
run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 MOCK_BWRAP_FAIL_STDERR= 'MOCK_CANARY_REPLAY_OUT={"verdict":"ok","reason":"ok","sdkVersion":"0.3.284"}'
diag_check "#9871 D6b: a faithful ok verdict emits no bundle" \
  "$([[ ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 ]] && echo 0 || echo 1)"
run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 MOCK_BWRAP_FAIL_STDERR= 'MOCK_CANARY_REPLAY_OUT={"verdict":"canary_infra_error","reason":"x"}'
diag_check "#9871 D6c: a faithful canary_infra_error verdict emits no bundle (no exec into a container that may not exist)" \
  "$([[ ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 ]] && echo 0 || echo 1)"
run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 MOCK_BWRAP_FAIL_STDERR= 'MOCK_CANARY_REPLAY_OUT={"verdict":"ok","reason":"ok"}' "MOCK_CANARY_REPLAY_OUTER_OUT=$D6_BROKEN"
diag_check "#10454 D6d: the outer-wrap canary is retired - no --replay-outer exec, no outer-wrap verdict line, no bundle; the faithful verdict WAS processed (positive control)" \
  "$([[ ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 && "$(grep -c '^replay-outer$' "$DIAGD/seq" || true)" == 0 ]] \
      && ! has_f 'Outer-wrap canary' "$DC_OUT" && has_f 'Faithful sandbox canary (non-blocking): verdict=ok' "$DC_OUT" && echo 0 || echo 1)" \
  "$(printf '%s' "$DC_OUT" | grep -aE 'canary.*verdict=' | head -n 4); seq: $(tr '\n' ' ' < "$DIAGD/seq")"
# D6f -- #10454 absence rows (ADR-079 addendum 2026-10-19): the outer-wrap function, call, ledger variables and
# alias block are gone from the deploy script, and the retirement comment names the reason at the former call site.
diag_check "#10454 D6f: ci-deploy.sh has no run_outer_wrap_canary, OUTER_WRAP_CANARY, OUTER_LEDGER_ALIAS or --replay-outer reference" \
  "$(grep -qE 'run_outer_wrap_canary|OUTER_WRAP_CANARY|OUTER_LEDGER_ALIAS|--replay-outer|sandbox-canary-outer-wrap' "$DEPLOY_SCRIPT" && echo 1 || echo 0)" \
  "$(grep -nE 'run_outer_wrap_canary|OUTER_WRAP_CANARY|OUTER_LEDGER_ALIAS|--replay-outer|sandbox-canary-outer-wrap' "$DEPLOY_SCRIPT" | head -n 5)"
# D6e -- the faithful bundle runs AFTER the Sentry page, so a slow bundle never delays it.
_d6_pg=$(grep -nF 'sandbox_canary_sentry_event "$verdict" "$reason" "$sdk_version" "$sentry_op" || true' "$DEPLOY_SCRIPT" | cut -d: -f1) || true
_d6_dg=$(grep -nE '^[[:space:]]*emit_canary_sandbox_diag faithful' "$DEPLOY_SCRIPT" | cut -d: -f1) || true
diag_check "#9871 D6e: the faithful bundle is emitted after the Sentry page, not before it" \
  "$([[ "$(printf '%s\n' "$_d6_pg" | grep -c .)" == 1 && "$(printf '%s\n' "$_d6_dg" | grep -c .)" == 1 && "$_d6_pg" -lt "$_d6_dg" ]] && echo 0 || echo 1)" "page line(s): $_d6_pg; diag line(s): $_d6_dg"
unset _d6_pg _d6_dg
# D10 -- #9860: the `kdeny` row. One bounded, scrubbed read of the HOST kernel stream (journal first, dmesg second),
# emitted after `kernel` and before `done`. It states which rung could read at all, because "could not read" and
# "read it, nothing there" are different facts and only the second is evidence. Synthesized fixtures only
# (cq-test-fixtures-synthesized-only); credential shapes are built by concatenation.
d10_row() { { grep -F 'section=kdeny' "$1/logger" || true; } | head -n 1; }
d10_val() { sed -E 's/^.*section=kdeny val="(.*)"$/\1/' <<<"$1"; }
# The verdict the row must never move: same exit, reason and rollback line as the D1 baseline run.
d10_verdict_ok() { [[ "$DC_RC" == 1 && "$DC_REASON" == canary_sandbox_failed && "$DC_EXIT" == 1 && "$(diag_rollback_line "$DIAGD/logger")" == "$D1_BASE_RB" ]]; }
D10_DENY_MOUNT='audit: type=1400 audit(1760000000.123:456): apparmor="DENIED" operation="mount" class="mount" info="failed flags match" error=-13 profile="soleur-bwrap" name="/newroot/proc/" pid=4242 comm="bwrap" fstype="proc" srcname="proc" flags="rw, nosuid, nodev, noexec"'
D10_DENY_OPEN='audit: type=1400 audit(1760000001.456:457): apparmor="DENIED" operation="open" class="file" profile="soleur-bwrap" name="/etc/tenant-secret-name.txt" pid=4243 comm="cat" requested_mask="r" denied_mask="r" fsuid=1001 ouid=0'
D10_HINT_J=$'Hint: You are currently not seeing messages from other users and the system.\n      Users in groups \'adm\', \'systemd-journal\' can see all messages.\n      Pass -q to turn off this notice.\nNo journal files were opened due to insufficient permissions.'
D10_HINT_D='dmesg: read kernel buffer failed: Operation not permitted'

run_diag_case "$DIAGD"
D10_ROW=$(d10_row "$DIAGD"); D10_VAL=$(d10_val "$D10_ROW")
diag_check "#9860 D10a: kdeny is emitted exactly once, between kernel and done, in shape, begins src=, and the MOCK readers (not the runner's own journalctl/dmesg) answered" \
  "$([[ "$(diag_sections "$DIAGD/logger")" == "$D_SECTIONS $D_HOST_TAIL" && "$(grep -cF 'section=kdeny' "$DIAGD/logger" || true)" == 1 \
      && "$D10_VAL" == src=* && -s "$DIAGD/klog" ]] && has_e "$DIAG_LINE_RE" "$D10_ROW" && has_f 'journalctl -k -n 400' "$(cat "$DIAGD/klog")" && echo 0 || echo 1)" \
  "row: $D10_ROW | klog: $(head -n 3 "$DIAGD/klog" | tr '\n' '|')"

run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT"
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10b: a realistic AppArmor mount denial in a READABLE stream reads j=ok (the line says DENIED, which must not read as unreadable), counts hits=1 mproc=1, and the fields are a closed key set: no name, comm, pid, srcname or timestamp" \
  "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total=1 hits=1 mproc=1 '* ]] && has_f "operation='mount'" "$D10_VAL" && has_f "profile='soleur-bwrap'" "$D10_VAL" && has_f "fstype='proc'" "$D10_VAL" \
      && has_f 'error=-13' "$D10_VAL" && ! has_e '(^| )(name|comm|pid|srcname|flags)=|audit\(|/newroot' "$D10_VAL" && d10_verdict_ok && echo 0 || echo 1)" "kdeny: $D10_VAL"

d10c() {  # <label> <anchored-regex-for-the-row-value> [VAR=value ...]
  local label="$1" re="$2"; shift 2
  run_diag_case "$DIAGD" "$@"
  local v; v=$(d10_val "$(d10_row "$DIAGD")")
  diag_check "#9860 D10c ($label): the ladder reports it and the deploy verdict is unchanged" \
    "$(has_e "$re" "$v" && d10_verdict_ok && echo 0 || echo 1)" "kdeny: $v | rc=$DC_RC reason=$DC_REASON"
}
d10c "readable, nothing denied" '^src=journal j=ok d''=skip total=[1-9][0-9]* hits=0 mproc=0$'
d10c "journal hint-only, dmesg answers" '^src=dmesg j=noaccess d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_J_ERR=1
d10c "journal SILENT-EMPTY (rc 0, no hint, no lines: the systemd 261 shape), dmesg answers" '^src=dmesg j=empty d''=ok total=[1-9][0-9]* hits=0 mproc=0$' MOCK_KLOG_J_OUT=
d10c "both rungs hint-only, the hint text arriving on STDERR as the real tools print it" '^src=none j=noaccess d''=noaccess total=0 hits=0 mproc=0$' "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_J_ERR=1 "MOCK_KLOG_D_OUT=$D10_HINT_D" MOCK_KLOG_D_ERR=1 MOCK_KLOG_D_RC=1
d10c "journalctl's own '-- No entries --' banner is not a kernel line: the journal reads empty, not ok" '^src=dmesg j=empty d''=ok total=[1-9][0-9]* hits=0 mproc=0$' 'MOCK_KLOG_J_OUT=-- No entries --'
d10c "a mount denial for a NON-procfs filesystem is a hit but not a procfs-mount denial" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=0 operation='mount' profile='soleur-bwrap' fstype='tmpfs' error=-13\$" \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000004.1:460): apparmor="DENIED" operation="mount" error=-13 profile="soleur-bwrap" fstype="tmpfs"'
d10c "a seccomp audit record (type 1326) counts as a hit, with only its allowlisted syscall field" \
  '^src=journal j=ok d''=skip total=1 hits=1 mproc=0 syscall=165$' \
  'MOCK_KLOG_J_OUT=audit: type=1326 audit(1760000002.1:458): auid=4294967295 uid=1001 pid=4244 comm="bwrap" exe="/usr/bin/bwrap" sig=0 arch=c000003e syscall=165 compat=0 ip=0x7f code=0x50000'
d10c "a complain-mode ALLOWED record (type 1400) is not a denial: it must not count as a hit" \
  '^src=journal j=ok d''=skip total=1 hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000003.1:459): apparmor="ALLOWED" operation="mount" profile="soleur-bwrap" fstype="proc"'
d10c "a flood of 12000 two-byte lines is capped at total=9999 so the counts can never grow the status head" \
  '^src=journal j=ok d''=skip total=9999 hits=0 mproc=0$' MOCK_KLOG_J_OUT=k MOCK_KLOG_J_REP=12000
d10c "a printk line that merely ECHOES tenant text carrying the markers is not an audit record: no hit, no fields" \
  '^src=journal j=ok d''=skip total=1 hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=bwrap[4242]: segfault at 0 ip 0 sp 0 error 4 in x apparmor="DENIED" operation="mount" info="TENANT TEXT" fstype="proc"'
d10c "an audit-looking line that is not at the start of the record (prefixed text) is not a hit either" \
  '^src=journal j=ok d''=skip total=1 hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=kernel: audit: type=1400 audit(1760000005.1:461): apparmor="DENIED" operation="mount" fstype="proc"'
d10c "a journal that prints error text and exits non-zero reads error (not ok), and the dmesg rung is still tried" \
  '^src=dmesg j=error d''=ok total=[1-9][0-9]* hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=Failed to add match: Invalid argument' MOCK_KLOG_J_RC=1
d10c "a tenant-chosen fstype that is not a short token is dropped from the fields (the rest of the record still reads)" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=0 operation='mount' profile='soleur-bwrap' error=-13\$" \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000006.1:462): apparmor="DENIED" operation="mount" error=-13 profile="soleur-bwrap" fstype="/srv/tenants/acme"'
d10c "journal silent-empty and dmesg refused" '^src=none j=empty d''=noaccess total=0 hits=0 mproc=0$' MOCK_KLOG_J_OUT= "MOCK_KLOG_D_OUT=$D10_HINT_D" MOCK_KLOG_D_ERR=1 MOCK_KLOG_D_RC=1
d10c "both binaries absent (rc 127)" '^src=none j=absent d''=absent total=0 hits=0 mproc=0$' MOCK_KLOG_J_OUT= MOCK_KLOG_J_RC=127 MOCK_KLOG_D_OUT= MOCK_KLOG_D_RC=127
d10c "an unrelated profile denial is a hit but NOT a procfs-mount denial, and the tenant file name stays out" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=0 operation='open' profile='soleur-bwrap' requested_mask='r' denied_mask='r'\$" "MOCK_KLOG_J_OUT=$D10_DENY_OPEN"

d10c "a journal that fails (rc 1) with NO hint and NO lines reads error, not empty, and the dmesg rung answers" \
  '^src=dmesg j=error d''=ok total=[1-9][0-9]* hits=0 mproc=0$' MOCK_KLOG_J_OUT= MOCK_KLOG_J_RC=1
d10c "a journal that exits non-zero AFTER printing an anchored denial still reports the denial (the line is a real record)" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=1 operation='mount' profile='soleur-bwrap' fstype='proc' error=-13 info='failed flags match'\$" \
  "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT" MOCK_KLOG_J_RC=1
d10c "a mount denial whose fstype has an UNBALANCED quote is a hit but not a procfs-mount denial, and the fstype field is dropped" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=0 operation='mount' profile='soleur-bwrap' error=-13\$" \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000013.1:474): apparmor="DENIED" operation="mount" error=-13 profile="soleur-bwrap" fstype="proc'
d10c "a complain-mode ALLOWED record whose free text contains 'type=1326 audit(' is still not a hit" \
  '^src=journal j=ok d''=skip total=1 hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000014.1:475): apparmor="ALLOWED" operation="mount" info="x type=1326 audit(1.2:3) y" profile="soleur-bwrap"'
# Newest-first selection: the stream is chronological (oldest first); tac makes the NEWEST line first and the fields come from it.
D10M_OLD_MNT='audit: type=1400 audit(1760000010.1:470): apparmor="DENIED" operation="mount" error=-13 profile="old-prof" fstype="proc"'
D10M_NEW_MNT='audit: type=1400 audit(1760000011.1:471): apparmor="DENIED" operation="mount" error=-13 profile="new-prof" fstype="proc"'
D10M_OLD_OPN='audit: type=1400 audit(1760000012.1:472): apparmor="DENIED" operation="open" profile="old-open" requested_mask="r"'
D10M_NEW_OPN='audit: type=1400 audit(1760000013.1:473): apparmor="DENIED" operation="open" profile="new-open" requested_mask="r"'
d10c "two mount denials: both count, and the reported fields come from the NEWEST" \
  "^src=journal j=ok d""=skip total=2 hits=2 mproc=2 operation='mount' profile='new-prof' fstype='proc' error=-13\$" \
  "MOCK_KLOG_J_OUT=$D10M_OLD_MNT"$'\n'"$D10M_NEW_MNT"
d10c "two non-mount denials: both count, mproc stays 0, and the fields come from the NEWEST" \
  "^src=journal j=ok d""=skip total=2 hits=2 mproc=0 operation='open' profile='new-open' requested_mask='r'\$" \
  "MOCK_KLOG_J_OUT=$D10M_OLD_OPN"$'\n'"$D10M_NEW_OPN"
d10c "an older mount denial beats a NEWER non-mount denial for the fields (the procfs-mount record is the evidence asked for)" \
  "^src=journal j=ok d""=skip total=2 hits=2 mproc=1 operation='mount' profile='old-prof' fstype='proc' error=-13\$" \
  "MOCK_KLOG_J_OUT=$D10M_OLD_MNT"$'\n'"$D10M_NEW_OPN"
unset D10M_OLD_MNT D10M_NEW_MNT D10M_OLD_OPN D10M_NEW_OPN

diag_inert "#9860 D10d: both kernel rungs hanging are each cut at 3 s and change nothing else (exit, reason, rollback line, teardown order, wall time)" MOCK_KLOG_J_SLEEP=60 MOCK_KLOG_D_SLEEP=60
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10d2: the row states the hang: src=none j=timeout d""=timeout" "$([[ "$D10_VAL" == 'src=none j=timeout d''=timeout total=0 hits=0 mproc=0' ]] && echo 0 || echo 1)" "kdeny: $D10_VAL"

diag_inert "#9860 D10e: a 4 MB journal stream ending in ONE denial is bounded and changes nothing else" MOCK_KLOG_J_BIG=1 "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT"
D10_VAL=$(d10_val "$(d10_row "$DIAGD")"); D10_TOTAL=$(sed -nE 's/^.* total=([0-9]+) .*$/\1/p' <<<"$D10_VAL")
diag_check "#9860 D10e2: the final denial still counts (newest lines are kept, not the oldest) and the stream was cut to the 64 KiB cap" \
  "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total='* && "$D10_VAL" == *' hits=1 mproc=1 '* && "${D10_TOTAL:-99999}" -le 700 ]] && echo 0 || echo 1)" "kdeny: $D10_VAL"
run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_D_BIG=1 "MOCK_KLOG_D_OUT=$D10_DENY_MOUNT"
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10e3: a 4 MB dmesg stream is cut to its newest 400 lines: src=dmesg total=400 and the final denial still counts" \
  "$([[ "$D10_VAL" == 'src=dmesg j=noaccess d''=ok total=400 hits=1 mproc=1 '* ]] && d10_verdict_ok && echo 0 || echo 1)" "kdeny: $D10_VAL"

run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_D_BIG=1 MOCK_KLOG_D_PAD=400 "MOCK_KLOG_D_OUT=$D10_DENY_MOUNT"
D10_VAL=$(d10_val "$(d10_row "$DIAGD")"); D10_TOTAL=$(sed -nE 's/^.* total=([0-9]+) .*$/\1/p' <<<"$D10_VAL")
diag_check "#9860 D10e4: when the newest 400 dmesg lines exceed the 64 KiB cap the cut keeps the NEWEST (the final denial still counts) rather than the oldest" \
  "$([[ "$D10_VAL" == 'src=dmesg j=noaccess d''=ok total='* && "$D10_VAL" == *' hits=1 mproc=1 '* && "${D10_TOTAL:-0}" -ge 100 && "${D10_TOTAL:-0}" -lt 400 ]] && d10_verdict_ok && echo 0 || echo 1)" "kdeny: $D10_VAL"

D10F_DP='dp.st.''prd.Fx9aQ2mZ7vTbL4nKc8RdYw3Hs5Jp'
D10F_SK='sk_''live_Fx9aQ2mZ7vTbL4nKc8RdYw'
D10F_JWT='ey''Jhbgcioijiuzi1nirx9.eyJzdWIiOiJmaXh0dXJlIn0.Fx9aQ2mZ7vTbL4nKc8RdYw'
D10F_LINE="audit: type=1400 audit(1760000007.1:463): apparmor=\"DENIED\" operation=\"mount\" info=\"$D10F_DP $D10F_SK\" error=-13 profile=\"$D10F_JWT\" fstype=\"proc\""
run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10F_LINE"
D10F_LEAK=0
for _f in "$D10F_DP" "$D10F_SK" "$D10F_JWT"; do
  if grep -qF -- "$_f" "$DIAGD/logger" || has_f "$_f" "$DC_OUT"; then D10F_LEAK=1; fi
done
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10f: credential shapes inside the kernel line's extracted fields reach neither the journald capture nor the deploy stdout, and REDACTED is on the kdeny row itself (the fixture arrived and was scrubbed)" \
  "$([[ "$D10F_LEAK" == 0 && "$D10_VAL" == *REDACTED* && "$D10_VAL" == *' hits=1 mproc=1 '* ]] && echo 0 || echo 1)" "kdeny: $D10_VAL"
run_diag_case "$DIAGD" 'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000008.1:464): apparmor="DENIED" operation="mount" info="plain words here" error=-13 profile="soleur-bwrap" fstype="proc"'
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10f control: the same line with a benign info value arrives verbatim (so the REDACTED assertion above measures the scrub, not an extraction that drops the field)" \
  "$(has_f "info='plain words here'" "$D10_VAL" && echo 0 || echo 1)" "kdeny: $D10_VAL"
unset D10F_DP D10F_SK D10F_JWT D10F_LINE D10F_LEAK _f

# D10g -- source census over the kernel reads. Positive controls first: the predicate must flag every sudo shape OTHER
# THAN the one pinned grant, an unbounded -w read, a /var/log read and an unbounded dmesg, and must NOT flag either
# compliant shape — the unprivileged rung or the single pinned privileged read — or a clean verdict on the real
# region proves nothing. #10045 changed the compliant shape: the journal rung FIRST tries the KDENY_KERNEL_STREAM
# grant (`timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat`, timeout OUTSIDE sudo)
# and falls back to the unprivileged read only on sudo's own denial signature (`sudo:`- or
# `Sorry,`-prefixed — the sudo-rs and GNU-sudo denial bodies).
D10G_PRIV='timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat'
# BRE-escaped twin for the sed-strip rules — escapes every non-word non-space character (the
# argv carries no BRE metachars today; over-escaping keeps the strip honest if it ever gains one).
D10G_PRIV_RE=$(printf '%s' "$D10G_PRIV" | sed 's/[^[:alnum:] ]/\\&/g')
d10g_flags() {  # <region-text>: prints every violation, nothing when clean
  local code stripped kern out=""
  code=$(printf '%s\n' "$1" | grep -vE '^[[:space:]]*#') || true
  # strip the ONE pinned privileged read FIRST — per-occurrence, not per-line: a second kernel
  # read smuggled onto the pinned read's own line survives into `stripped` and is censused below.
  stripped=$(sed "s|$D10G_PRIV_RE||g" <<<"$code")
  # every remaining kernel-read token — the boundaries exclude only word-characters (plus `)`
  # and `|` on the trailing side so `$(dmesg)` and `dmesg|x` are reads too), so a
  # path-qualified `/usr/bin/journalctl` read or one smuggled next to the stripped literal is
  # counted. `;` is deliberately NOT a trailing boundary: `for rung in journal dmesg; do`
  # would false-flag.
  kern=$(grep -E '(^|[^A-Za-z0-9_])(journalctl|dmesg)([[:space:]()|]|$)' <<<"$stripped" || true)
  # every kernel read is timeout -k 1 3-bounded: the unprivileged rungs or the ONE pinned privileged read
  out+=$(grep -vE 'timeout -k 1 3 (journalctl|dmesg)([[:space:]]|$)' <<<"$kern" | grep -v '^$' || true)
  out+=$(grep -E '(^|[[:space:]])-[fwW]([[:space:]]|$)|--follow' <<<"$kern" || true)
  # a follow flag inside ANY journalctl-bearing line — covers a drift that appends `-f` to the
  # granted argv (the suffix check below catches that drift shape as well)
  out+=$(grep -F 'journalctl' <<<"$code" | grep -E '(^|[[:space:]])-[fwW]([[:space:]]|$)|--follow' || true)
  # every sudo in the region must be exactly the pinned argv: after the strip, flag any
  # invocation-shaped `sudo` that remains (`sudo timeout`, `sudo dmesg`, a drifted argv).
  # `sudo:`-prefixed text is the denial signature the fallback discriminator reads, not an
  # invocation (trailing `:` is not [[:space:]] or end-of-line).
  out+=$(grep -E 'sudo([[:space:]]|$)|/var/log|audit\.log|ausearch' <<<"$stripped" || true)
  # the pinned literal must terminate the granted argv: whatever follows it on its own line is
  # the ` 2>&1` capture and nothing else — an appended flag (`-u sshd`, `-f`) or a second
  # command smuggled behind it leaves a non-conforming residual.
  out+=$(grep -F "$D10G_PRIV" <<<"$code" | sed "s|.*$D10G_PRIV_RE||" | grep -vE '^ 2>&1([[:space:]]|$)' || true)
  printf '%s' "$out"
}
D10G_CLEAN='  r="$(timeout -k 1 3 journalctl -k -n 400 --since=-5min --no-pager -o cat 2>&1 | tac | head -c 65536; exit "${PIPESTATUS[0]}")"'
D10G_CLEAN_PRIV='  r="$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat 2>&1 | tac | head -c 65536; exit "${PIPESTATUS[0]}")"'
# Each fixture is compliant on EVERY rule except the one it exists to prove, so deleting any single ban leaves exactly
# one fixture unflagged: a fixture that trips two rules would let the ban under test be removed unnoticed. The
# multi-rule fixtures below prove the pinned-argv gate discriminates: a sudo'd dmesg or a mid-argv drift is caught
# BOTH as an unrecognized kernel read AND as an unpinned sudo (the stripped kern census sees /usr/bin/-qualified
# binaries); a smuggled sibling read survives the strip into kern; a trailing drift survives into the suffix check.
D10G_NOSUDO='  x=$(sudo timeout -k 1 3 journalctl -k -n 400 --since=-5min)'
D10G_SUDODRIFT='  x=$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-10min --no-pager -o cat)'
D10G_SUDODMESG='  x=$(timeout -k 1 3 sudo -n /usr/bin/dmesg | tail -n 400)'
D10G_PRIVFOLLOW='  x=$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat -f | head -c 9)'
D10G_SMUGGLE='  x=$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat 2>&1); y=$(dmesg)'
D10G_SUFFIX='  x=$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat -u sshd 2>&1 | head -c 9)'
# journalctl-helper is a substring collision: `-` is not a kern trailing boundary, so the name
# is invisible to rules 1/2 and invisible to the sudo and suffix rules — it is the lone fixture
# proving the follow-flag-on-any-journalctl-line ban on its own (PRIVFOLLOW trips two rules).
D10G_HELPERF='  x=$(journalctl-helper -f | head -c 9)'
D10G_NOFOLLOW='  x=$(timeout -k 1 3 dmesg -w | head -c 9)'
D10G_NOVARLOG='  x=$(timeout -k 1 3 cat /var/log/audit/audit.log | head -c 9)'
D10G_NOTIMEOUT='  x=$(dmesg | tail -n 400)'
diag_check "#9860 D10g control: the census predicate flags a sudo'd read OUTSIDE the pinned grant, a drifted grant argv, a sudo'd dmesg, a follow flag inside the granted argv, a second read smuggled onto the pinned line, a trailing argv drift, a -w read, a /var/log read and an unbounded dmesg, and passes BOTH compliant shapes" \
  "$([[ -n "$(d10g_flags "$D10G_NOSUDO")" && -n "$(d10g_flags "$D10G_SUDODRIFT")" && -n "$(d10g_flags "$D10G_SUDODMESG")" && -n "$(d10g_flags "$D10G_PRIVFOLLOW")" && -n "$(d10g_flags "$D10G_SMUGGLE")" && -n "$(d10g_flags "$D10G_SUFFIX")" && -n "$(d10g_flags "$D10G_NOFOLLOW")" && -n "$(d10g_flags "$D10G_NOVARLOG")" && -n "$(d10g_flags "$D10G_NOTIMEOUT")" \
      && -n "$(d10g_flags "$D10G_HELPERF")" \
      && -z "$(d10g_flags "$D10G_CLEAN")" && -z "$(d10g_flags "$D10G_CLEAN_PRIV")" ]] && echo 0 || echo 1)"
unset D10G_NOSUDO D10G_SUDODRIFT D10G_SUDODMESG D10G_PRIVFOLLOW D10G_SMUGGLE D10G_SUFFIX D10G_HELPERF D10G_NOFOLLOW D10G_NOVARLOG D10G_NOTIMEOUT
D10G_SRC=$(sed -n '/^# CANARY_DIAG_BEGIN/,/^# CANARY_DIAG_END/p' "$DEPLOY_SCRIPT")
D10G_CODE=$(printf '%s\n' "$D10G_SRC" | grep -vE '^[[:space:]]*#') || true
D10G_JLINE=$(grep -E 'timeout -k 1 3 journalctl' <<<"$D10G_CODE" || true)
D10G_PLINE=$(grep -F "$D10G_PRIV" <<<"$D10G_CODE" || true)
D10G_DLINE=$(grep -E 'timeout -k 1 3 dmesg' <<<"$D10G_CODE" || true)
diag_check "#9860 D10g: the region has exactly three kernel reads, each bounded by timeout -k 1 3 — the pinned privileged journal attempt (#10045), the unprivileged journal fallback and dmesg; the privileged argv is the KDENY_KERNEL_STREAM grant verbatim with 2>&1 capture and newest-first bounds; the unprivileged journal carries -n 400 --since=-5min --no-pager -o cat newest-first; dmesg takes tail -n 400 BEFORE head -c 65536; no sudo beyond the pinned argv, /var/log, audit log, -f/-w/--follow" \
  "$([[ -z "$(d10g_flags "$D10G_SRC")" && "$(grep -c . <<<"$D10G_JLINE" || true)" == 1 && "$(grep -c . <<<"$D10G_PLINE" || true)" == 1 && "$(grep -c . <<<"$D10G_DLINE" || true)" == 1 \
      && "$D10G_JLINE" == *'journalctl -k -n 400 --since=-5min --no-pager -o cat '* && "$D10G_JLINE" == *'head -c 65536'* \
      && "$D10G_PLINE" == *'2>&1'* && "$D10G_PLINE" == *'head -c 65536'* \
      && "$(awk '{ a = index($0, "tail -n 400"); b = index($0, "head -c 65536"); print (a > 0 && b > a) ? 1 : 0 }' <<<"$D10G_DLINE")" == 1 ]] && echo 0 || echo 1)" \
  "violations: $(d10g_flags "$D10G_SRC") | journal: $D10G_JLINE | priv: $D10G_PLINE | dmesg: $D10G_DLINE"
diag_check "#9860 D10g2: kdeny is emitted from exactly one _canary_diag_emit call, through the single scrubbing emitter, and kdeny is not in the in-container allowlist" \
  "$([[ "$(grep -cF '_canary_diag_emit "$trigger" kdeny "$(_canary_kdeny_read)"' <<<"$D10G_CODE" || true)" == 1 && "$(grep -cE '_canary_diag_emit "\$trigger" kdeny' <<<"$D10G_CODE" || true)" == 1 ]] \
      && ! has_e '\^\(id\|[^)]*kdeny' "$D10G_CODE" && echo 0 || echo 1)"
# The closed key list is a claim made in THREE places (the awk, the runbook, and what the rows above exercise). Pin the code
# literal to the expected set AND to the runbook's spelling, so appending a key (a path-valued one, say) is a visible edit.
D10G_KEYS=$(sed -nE 's/.*split\("([a-z_ ]+)", K, " "\).*/\1/p' <<<"$D10G_CODE")
D10G_RB="$SCRIPT_DIR/../../../knowledge-base/engineering/operations/runbooks/canary-probe-set.md"
diag_check "#9860 D10g3: the kdeny field-key allowlist is exactly the documented closed set, spelled identically in the runbook" \
  "$([[ "$D10G_KEYS" == 'operation profile fstype error info requested_mask denied_mask syscall' && -f "$D10G_RB" ]] && has_f "(\`$D10G_KEYS\`)" "$(cat "$D10G_RB")" && echo 0 || echo 1)" "code keys: $D10G_KEYS"
unset D10G_CLEAN D10G_CLEAN_PRIV D10G_PRIV D10G_PRIV_RE D10G_SRC D10G_CODE D10G_JLINE D10G_PLINE D10G_DLINE D10G_KEYS D10G_RB

# D10h -- boundary: the status head must survive _cred_err_tail's 200-character tail even when the counts are
# multi-digit and every allowlisted field is at its longest.
D10H_LINE='audit: type=1400 audit(1760000009.1:465): apparmor="DENIED" operation="mount" info="'"$(printf 'i%.0s' $(seq 1 100))"'" error=-13 profile="'"$(printf 'p%.0s' $(seq 1 60))"'" fstype="proc" requested_mask="rw" denied_mask="rw" syscall=165'
run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10H_LINE" MOCK_KLOG_J_REP=400
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
D10_TOTAL=$(sed -nE 's/^.* total=([0-9]+) .*$/\1/p' <<<"$D10_VAL"); D10_HITS=$(sed -nE 's/^.* hits=([0-9]+) .*$/\1/p' <<<"$D10_VAL"); D10_MPROC=$(sed -nE 's/^.* mproc=([0-9]+)( .*)?$/\1/p' <<<"$D10_VAL")
diag_check "#9860 D10h: with 3-digit counts (every repeated denial counted: hits == total >= 100, mproc within one of it because head -c cuts the OLDEST line mid-record) and every field at its longest the row still begins src= (the 200-char tail does not eat the status head) and never exceeds 200 characters" \
  "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total='* && "${#D10_VAL}" -le 200 && "${D10_TOTAL:-0}" -ge 100 && "${D10_HITS:-x}" == "${D10_TOTAL:-y}" && "${D10_MPROC:-0}" -ge $(( ${D10_TOTAL:-1} - 1 )) ]] && echo 0 || echo 1)" "len=${#D10_VAL} kdeny: $D10_VAL"
D10_FIELDS=$(sed -nE 's/^src=[a-z]+ j=[a-z]+ d''=[a-z]+ total=[0-9]+ hits=[0-9]+ mproc=[0-9]+ (.*)$/\1/p' <<<"$D10_VAL")
diag_check "#9860 D10h2: the extracted fields are cut at exactly 130 characters (the worst case 61 + 130 stays under the 200-char tail)" \
  "$([[ "${#D10_FIELDS}" -eq 130 && "$D10_FIELDS" == operation=* ]] && echo 0 || echo 1)" "fields(${#D10_FIELDS}): $D10_FIELDS"
# D10k -- #10045: the privileged journal read (KDENY_KERNEL_STREAM) and the denial fallback. The journal rung FIRST
# attempts `timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat`; on a sudo-denial
# signature (non-zero rc + every non-blank captured line `sudo:`- or `Sorry,`-prefixed) it falls back to the
# pre-grant unprivileged read, so a grant-less host keeps today's verdicts instead of a new failure class. The
# sudolog/klog pair discriminates the arms arithmetically: a `journalctl` line in klog can come from EITHER path
# (both resolve to the same mock with the same argv), so  accepted privileged runs = (journalctl lines in sudolog)
# - (DENY markers)  and  unprivileged runs = (journalctl lines in klog) - accepted.
d10k_counts() {  # sets SJ (sudo journalctl attempts) SD (sudo denials) KJ (all journalctl runs) KD (dmesg runs)
  SJ=$(grep -c '/usr/bin/journalctl' "$DIAGD/sudolog" || true)
  SD=$(grep -c '^DENY$' "$DIAGD/sudolog" || true)
  KJ=$(grep -c '^journalctl ' "$DIAGD/klog" || true)
  KD=$(grep -c '^dmesg' "$DIAGD/klog" || true)
}

# grant present + a readable stream: the privileged arm answers, the unprivileged read never runs, dmesg stays skipped.
run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT"; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k1: the grant is exercised FIRST — exactly one sudo journalctl attempt, none denied, the only journalctl run is the privileged exec (zero unprivileged reads), dmesg stays skipped — and the stream reads src=journal j=ok" \
  "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total=1 hits=1 mproc=1 '* && "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 0 ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"

# grant present + the systemd-261 silent-empty shape: the privileged run classifies rc-0-no-lines as empty (not ok)
# and the dmesg rung proceeds — UNPRIVILEGED, it is never wrapped in sudo.
run_diag_case "$DIAGD" MOCK_KLOG_J_OUT=; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k2: grant present + journal silent-empty reads j=empty (not ok), the dmesg rung proceeds and is never elevated (zero dmesg in the sudo log)" \
  "$(has_e '^src=dmesg j=empty d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "$D10_VAL" && [[ "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 1 && -z "$(grep 'dmesg' "$DIAGD/sudolog" || true)" ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"

# grant absent under BOTH recorded denial bodies — sudo-rs' `sudo: deploy : command not allowed` and GNU sudo's
# unprefixed `Sorry, user deploy is not allowed to execute ...` — each on STDERR (rc 1, journalctl never exec'd):
# the fallback fires for either signature, and permission-denied unprivileged rungs then read the PRE-GRANT
# contract — src=none j=noaccess d=noaccess — not a new error class.
for DENY_SHAPE in rs gnu; do
  run_diag_case "$DIAGD" MOCK_SUDO_DENY=$DENY_SHAPE "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_J_ERR=1 "MOCK_KLOG_D_OUT=$D10_HINT_D" MOCK_KLOG_D_ERR=1 MOCK_KLOG_D_RC=1; d10k_counts
  D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
  diag_check "#10045 D10k3/$DENY_SHAPE: grant absent (denial on stderr, rc 1, journalctl never exec'd) + permission-denied unprivileged rungs reads the pre-grant src=none j=noaccess d=noaccess — the sole journalctl run was the unprivileged fallback" \
    "$([[ "$D10_VAL" == 'src=none j=noaccess d''=noaccess total=0 hits=0 mproc=0' && "$SJ" == 1 && "$SD" == 1 && "$KJ" == 1 && "$KD" == 1 ]] && d10_verdict_ok && echo 0 || echo 1)" \
    "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"
done

# grant absent but the unprivileged journal is READABLE (e.g. a host without dmesg_restrict): the denial falls back
# and the fallback reaches a working read — src=journal j=ok through the SAME stream the pre-grant reader used.
# Both denial bodies select the same arm — the denial is an arm selector, not a verdict.
for DENY_SHAPE in rs gnu; do
  run_diag_case "$DIAGD" MOCK_SUDO_DENY=$DENY_SHAPE "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT"; d10k_counts
  D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
  diag_check "#10045 D10k4/$DENY_SHAPE: grant denied but the unprivileged journal is readable: the fallback still reaches src=journal j=ok — the denial is an arm selector, not a verdict" \
    "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total=1 hits=1 mproc=1 '* && "$SJ" == 1 && "$SD" == 1 && "$KJ" == 1 && "$KD" == 0 ]] && d10_verdict_ok && echo 0 || echo 1)" \
    "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"
done
unset DENY_SHAPE

# sudo ACCEPTED the pinned argv but journalctl-under-root failed (rc 1, no lines, no hint): a denial is the ONLY
# fallback trigger, so this classifies j=error through the normal ladder with ZERO unprivileged journalctl runs
# (KJ - accepted-sudo-journalctl = 1 - (1 - 0) = 0) — never a re-read.
run_diag_case "$DIAGD" MOCK_KLOG_J_OUT= MOCK_KLOG_J_RC=1; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k5: sudo accepted the argv but journalctl-under-root exits rc 1 with no lines and no hint — j=error and NO unprivileged re-run (denial-vs-tool-failure discrimination)" \
  "$(has_e '^src=dmesg j=error d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "$D10_VAL" && [[ "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 1 && $(( KJ - SJ + SD )) -eq 0 ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"

# grant present + a `sudo:`-prefixed WARNING on the accepted run (stderr, merged by 2>&1):
# the warning is stripped before classification — it must NOT count as a journal line, so
# the silent-empty stream still reads j=empty (never phantom-ok) and dmesg proceeds.
run_diag_case "$DIAGD" MOCK_SUDO_WARN=1 MOCK_KLOG_J_OUT=; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k6: an accepted run's `sudo:` warning is stripped before counting — silent-empty still reads j=empty (the warning is not a journal line), dmesg proceeds unprivileged" \
  "$(has_e '^src=dmesg j=empty d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "$D10_VAL" && [[ "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 1 ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"

# grant present + warning + journalctl-under-root fails silently (rc 1, no lines): the warning
# alone is NOT a denial (no recognized denial phrase), so there is NO spurious fallback —
# the run classifies j=error through the normal ladder.
run_diag_case "$DIAGD" MOCK_SUDO_WARN=1 MOCK_KLOG_J_OUT= MOCK_KLOG_J_RC=1; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k7: a `sudo:` warning plus a silent journalctl-under-root failure does NOT masquerade as a denial — j=error and zero unprivileged re-runs (the phrase requirement kills the warning-only fallback edge)" \
  "$(has_e '^src=dmesg j=error d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "$D10_VAL" && [[ "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 1 && $(( KJ - SJ + SD )) -eq 0 ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"
unset -f d10k_counts; unset SJ SD KJ KD

unset D10H_LINE D10_ROW D10_VAL D10_TOTAL D10_HITS D10_MPROC D10_FIELDS D10_DENY_MOUNT D10_DENY_OPEN D10_HINT_J D10_HINT_D
unset -f d10_row d10_val d10_verdict_ok d10c d10g_flags

# D9 -- the REAL in-container script, EXECUTED (the mock never runs it): under sh and under bash it must print
# exactly the eleven pinned sections, one well-formed `name value` line each. D9c is the control for the checker.
D9_BODY=$(sed -n "/^CANARY_DIAG_SCRIPT='/,/'\$/p" "$DEPLOY_SCRIPT")
D9_SCRIPT=$(bash -c "$D9_BODY"'; printf "%s" "$CANARY_DIAG_SCRIPT"')
d9_names() { awk '{ if ($0 ~ /^[a-z_0-9]+ ./) printf "%s ", $1; else printf "BAD(%s) ", $0 }' | sed 's/ $//'; }
D9_SH=$(sh -c "$D9_SCRIPT" soleur-canary-diag 2>/dev/null | d9_names)
D9_BASH=$(bash -c "$D9_SCRIPT" soleur-canary-diag 2>/dev/null | d9_names)
D9_GUT=$(sh -c 'echo gutted' soleur-canary-diag 2>/dev/null | d9_names)
diag_check "#9871 D9a: the real container script, run under sh, prints exactly the eleven pinned sections, each well-formed" \
  "$([[ -n "$D9_SCRIPT" && "$D9_SH" == "$D_SECTIONS" ]] && echo 0 || echo 1)" "got: $D9_SH"
diag_check "#9871 D9b: the real container script, run under bash, prints exactly the eleven pinned sections" \
  "$([[ -n "$D9_SCRIPT" && "$D9_BASH" == "$D_SECTIONS" ]] && echo 0 || echo 1)" "got: $D9_BASH"
D9_PROC=$(grep -m1 '^proc ' < <(sh -c "$D9_SCRIPT" soleur-canary-diag 2>/dev/null) || true)
diag_check "#9871 D9d: the real script's sdk_probe carries the SDK flags and its proc row reports NoNewPrivs and Seccomp" \
  "$(has_f '--unshare-pid --proc /proc' "$(grep '^v=.*--unshare-user' <<<"$D9_SCRIPT" || true)" && has_f 'NoNewPrivs=' "$D9_PROC" && has_f 'Seccomp=' "$D9_PROC" && echo 0 || echo 1)" "proc: $D9_PROC"
# D11 -- #9860: sdk_noproc is sdk_probe WITHOUT --proc. If it carried --proc it would repeat sdk_probe and decide nothing.
D11_LINES=$(grep -E '^v=.*--unshare-user' <<<"$D9_SCRIPT" || true)
D11_NOPROC=$(grep -vF -- '--proc' <<<"$D11_LINES" || true)
D11_PROBE=$(grep -F -- '--proc /proc' <<<"$D11_LINES" || true)
# It must be a CONTROL: the same argv minus exactly ` --proc /proc`, with its own real exit code printed. Any second difference
# would confound the H6-H8 reading. The five `timeout 5` probes are what the CANARY_DIAG_TIMEOUT default (30) is sized against.
diag_check "#9860 D11: the real script's sdk_noproc argv is sdk_probe's argv minus exactly the ' --proc /proc' pair (so it carries --unshare-user --unshare-pid and no --proc), prints its own rc, and the script runs five timeout-5 probes" \
  "$([[ "$(grep -c . <<<"$D11_NOPROC" || true)" == 1 && "$(grep -c . <<<"$D11_PROBE" || true)" == 1 && "${D11_PROBE// --proc \/proc/}" == "$D11_NOPROC" \
      && "$(grep -vE '^[[:space:]]*#' <<<"$D9_SCRIPT" | grep -cE '=\$\(timeout 5 ' || true)" == 5 ]] && has_f '--unshare-user --unshare-pid' "$D11_NOPROC" \
      && has_f 'p sdk_noproc "rc=$r ' "$(grep -A1 -xF -- "$D11_NOPROC" <<<"$D9_SCRIPT" | tail -n 1)" && echo 0 || echo 1)" \
  "noproc: $D11_NOPROC | probe: $D11_PROBE"
unset D11_LINES D11_NOPROC D11_PROBE
diag_check "#9871 D9c control: a gutted script does NOT satisfy the D9 check (so D9a/D9b can fail)" \
  "$([[ "$D9_GUT" != "$D_SECTIONS" ]] && echo 0 || echo 1)"
unset D9_BODY D9_SCRIPT D9_SH D9_BASH D9_GUT D9_PROC
unset -f d9_names
unset D6_BROKEN D1_N D1_BAD D1_RB D1_FD D1_BASE_RB
rm -rf "$DIAGD"; unset DIAGD

# Scenario 1 -- SPOKEN: the probe failed and said why. The message must ride the line.
MOCK_BWRAP_CSTATE=running assert_blocking_probe_line \
  "#8016 spoken: rc + message ride the rollback line" \
  "bwrap: No permissions to create new namespace" 1 "" \
  'rc=1' 'ms=[0-9]{1,3} ' 'cstate=running ' 'err_chars=[0-9]+' \
  'bwrap_err="[^"]*No permissions to create new namespace[^"]*"$'

# Scenario 2 -- SILENT: the ACTUAL production shape. Zero bytes, signalled rc.
# This is the scenario that makes the <empty> sentinel load-bearing: without it,
# "bwrap failed silently" and "we discarded the message" render identically, and
# that distinction IS the diagnosis.
# cstate is asserted HERE specifically: rc=137 with zero bytes is the exact production
# shape, and cstate is the only field that separates "the container died" from "bwrap
# itself failed". Asserting it anywhere else would leave that discrimination unpinned.
MOCK_BWRAP_CSTATE=exited assert_blocking_probe_line \
  "#8016 silent: rc=137 with zero output renders the <empty> sentinel" \
  "" 137 "" \
  'rc=137' 'ms=[0-9]{1,3} ' 'cstate=exited ' 'err_chars=0' 'bwrap_err="<empty>"$'

# Scenario 3 -- PASS-WITH-CHATTER: rc=0 but the probe wrote to stderr.
# The deploy must NOT roll back, so there must be NO rollback line at all.
assert_probe_pass_chatter_reemits() {
  TOTAL=$((TOTAL + 1))
  local d state_file logger_file
  d=$(mktemp -d); state_file="$d/ci-deploy.state"; logger_file="$d/logger.txt"; : > "$logger_file"
  local output actual_exit
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    export MOCK_BWRAP_FAIL_STDERR="bwrap: warning namespace fallback engaged"
    export MOCK_BWRAP_FAIL_RC=0
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local rb; rb=$(grep -cF 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$logger_file" || true)
  # The probe passed, so the deploy must not have rolled back for a sandbox reason,
  # and the chatter must still have been re-emitted rather than swallowed.
  # SANDBOX_PROBE_OK is the pass-path liveness marker: without it, "no bwrap line in
  # journald" is ambiguous across five states, and a probe that silently stopped running is
  # indistinguishable from a healthy fleet. Deleting it left the suite green.
  local ok; ok=$(grep -cF 'SANDBOX_PROBE_OK' "$logger_file" || true)
  # The OK line must carry the chatter itself as a quote-bounded, LAST bwrap_err field --
  # `err_chars>0` alone says only THAT bwrap spoke, and the stdout copy lands untagged in
  # the webhook leg where no literal can find it (review finding, #8026).
  local ok_line; ok_line=$(grep -F 'SANDBOX_PROBE_OK' "$logger_file" || true)
  local ok_err=0
  printf '%s' "$ok_line" | grep -cE 'err_chars=[0-9]+ bwrap_err="[^"]*namespace fallback engaged"$' >/dev/null && ok_err=1
  if [[ "$rb" == "0" ]] && [[ "$ok" == "1" ]] && [[ "$ok_err" == "1" ]] && printf '%s' "$output" | grep -cF 'namespace fallback engaged' >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 pass-with-chatter: no rollback, probe output re-emitted AND carried on the OK line"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 pass-with-chatter: no rollback, probe output re-emitted AND carried on the OK line"
    echo "        rollback_lines=$rb probe_ok_markers=$ok ok_line_carries_bwrap_err=$ok_err exit=$actual_exit"
    echo "        ok_line: $ok_line"
    echo "        output: $output"
  fi
  rm -rf "$d"
}
assert_probe_pass_chatter_reemits

# Scenario 4 -- PURITY: the security gate. The canary runs with --env-file, so the
# production secret set lives in its Config.Env and is re-injected into EVERY
# docker exec. Capturing the probe's stream therefore opens a path from container
# env -> journald -> Vector -> Better Stack. Nothing secret-shaped, and no control
# byte that could forge a second journald record, may survive to any sink.
#
# The token fixtures are built by CONCATENATION so no contiguous secret-shaped
# literal exists in this source file -- GitHub Push Protection scans the diff and
# blocks the push on a synthesized value with a real token shape, even though it is
# entirely fake (cq-test-fixtures-synthesized-only).
assert_probe_output_purity() {
  TOTAL=$((TOTAL + 1))
  local d state_file logger_file
  d=$(mktemp -d); state_file="$d/ci-deploy.state"; logger_file="$d/logger.txt"; : > "$logger_file"

  local dp_tok sk_tok jwt_tok wh_tok dirty
  dp_tok="dp.""st.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
  sk_tok="sk_""live_AAAAAAAAAAAAAAAAAAAAAAAA"
  jwt_tok="eyJ""hbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.AAAAAAAAAAAA"
  wh_tok="whsec_""AAAAAAAAAAAAAAAAAAAAAAAA"
  # CR (forges a second journald record), a double quote (breaks the quoted field),
  # a non-ASCII byte, and a leak canary that must never appear in any sink.
  # $'...' is required for the non-ASCII leg: bash does NOT expand \x escapes inside
  # "..." , so the previous form put the 12 literal ASCII chars `caf\xc3\xa9` in the
  # fixture and that leg tested nothing.
  dirty="SENTINEL_LEAK_CANARY $(printf 'a\rb') \"quoted\" "$'caf\xc3\xa9'" $dp_tok $sk_tok $jwt_tok $wh_tok"

  local output
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    export MOCK_BWRAP_FAIL_STDERR="$dirty"
    export MOCK_BWRAP_FAIL_RC=1
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) || true

  local line problems=""
  line=$(grep -F 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$logger_file" || true)

  # Every raw token must be absent from BOTH sinks. This loop used to test only
  # $line while its comment claimed both -- and $output IS a sink: ci-deploy runs
  # under adnanh/webhook -v, so this script's stdout is captured and re-logged to
  # journald under SYSLOG_IDENTIFIER=webhook, which vector.toml allowlists. That
  # gap is exactly what let an unsanitized re-emit ship; the assertion that would
  # have caught it was the one asserting half of what it said.
  local t
  for t in "$dp_tok" "$sk_tok" "$jwt_tok" "$wh_tok"; do
    if printf '%s' "$line"   | grep -cF -- >/dev/null "$t"; then problems="$problems raw-token-in-journald"; fi
    if printf '%s' "$output" | grep -cF -- >/dev/null "$t"; then problems="$problems raw-token-in-stdout"; fi
  done
  # RETENTION, not absence. The canary is ordinary diagnostic text, and preserving
  # ordinary text is the sanitizer's JOB -- asserting its absence would demand
  # over-redaction. Every fixture here asserts a secret is REMOVED; without this
  # arm nothing catches _cred_err_tail becoming too aggressive and destroying the
  # diagnostic the whole change exists to produce. Direction axis, not content.
  if ! printf '%s' "$line" | grep -cF -- >/dev/null 'SENTINEL_LEAK_CANARY'; then
    problems="$problems diagnostic-text-destroyed-in-journald"
  fi
  # A CR must not survive into the journald line -- it would forge a second record.
  if printf '%s' "$line" | grep -c $'\r' >/dev/null; then problems="$problems CR-survived"; fi
  # The non-ASCII leg must ASSERT something (review finding, #8026): the two bytes of `é`
  # are blanked by `tr -c '[:print:]'` under LC_ALL=C, so no byte outside printable ASCII
  # may reach the journald line, and the `caf` prefix must survive as ordinary text.
  if LC_ALL=C grep -q '[^ -~]' <<<"$line"; then problems="$problems non-ascii-byte-in-journald"; fi
  if ! printf '%s' "$line" | grep -cF 'caf ' >/dev/null; then problems="$problems non-ascii-leg-shredded-neighbour"; fi
  # The field must remain parseable: bwrap_err is last, value carries no bare quote.
  if ! printf '%s' "$line" | grep -cE 'bwrap_err="[^"]*"$' >/dev/null; then problems="$problems err-field-unparseable"; fi

  if [[ -z "$problems" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 purity: no secret-shaped token, CR, or bare quote reaches any sink"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 purity: no secret-shaped token, CR, or bare quote reaches any sink"
    echo "        problems:$problems"
    echo "        line: $line"
  fi
  rm -rf "$d"
}
assert_probe_output_purity

# Scenario 5 -- TRUNCATION provenance. err_chars reports the PRE-sanitization length,
# so a 200-char field beside err_chars=4000 is visibly truncated. If err_chars were
# computed from the sanitized value it would report 200 beside a 200-char value and
# truncation would become permanently undetectable -- one field's provenance carries
# the whole property.
# The tail anchor is load-bearing twice over. `err_chars=4000` alone is computed from
# ${#BWRAP_ERR} and so is satisfied whether truncation happened or not (raising the clamp to
# 100000 passes) AND whether the helper keeps the head or the tail (the fixture is 4000
# identical X, so head and tail are indistinguishable by construction). Pinning a distinct
# TAILMARKER present + the head absent kills both mutants. The field is EXACTLY 200 chars
# (nothing in this fixture is redactable, so sanitized length == clamp): a `{1,200}` bound let
# a pre-clamp of 100 survive the battery, silently shrinking the diagnostic (#8026 review).
assert_blocking_probe_line \
  "#8016 truncation: err_chars is pre-sanitization AND the TAIL is what survives" \
  "HEADMARKER$(printf 'X%.0s' $(seq 1 4000))TAILMARKER" 1 "" \
  'err_chars=402[0-9]' 'bwrap_err="[^"]{200}"$' 'bwrap_err="[^"]*TAILMARKER"$'

# Scenario 6 -- SLOW: without this, ms has one value across the whole set and a
# hardcoded ms=0 would satisfy every other scenario. Bounded, never exact.
# 2.0s, not 1.1s: the fast scenarios now bound ms at <=3 digits (<1000), so the gap between
# fast-max and slow-min is 2x rather than touching, and no single hardcoded constant can
# satisfy both arms. A BOUND, never a pin -- pinning a wall-clock quantity would flake.
assert_blocking_probe_line \
  "#8016 slow probe: ms reflects real elapsed time (>=1000)" \
  "" 137 "2.0" \
  'ms=[1-9][0-9]{3,}'

# H4 -- the knobs must not leak into later scenarios. A hoisted export would
# contaminate the four later scenarios that arm their own MOCK_LOGGER_CAPTURE_FILE.
assert_probe_knobs_unset() {
  TOTAL=$((TOTAL + 1))
  if [[ -z "${MOCK_LOGGER_CAPTURE_FILE:-}" && -z "${MOCK_BWRAP_FAIL_STDERR:-}" \
     && -z "${MOCK_BWRAP_FAIL_RC:-}" && -z "${MOCK_BWRAP_FAIL_SLEEP:-}" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 probe scenario knobs did not leak to file scope"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 probe scenario knobs did not leak to file scope"
  fi
}
assert_probe_knobs_unset

# Production container start failure (after canary passes) -> reason=production_start_failed
assert_state_contains "production start failure writes reason=production_start_failed" \
  "production_start_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DOCKER_RUN_FAIL_PROD=1"

# Note: no_handler is unreachable without modifying ci-deploy.sh (requires a
# component allowlisted in ALLOWED_IMAGES but missing from the case statement).
# Skipped per #2202 scope.

# Issue #2199 fix 1: initial "running" write must happen AFTER command parsing,
# so tag/component are populated (not empty strings).
# We snapshot the state file mid-deploy by making `df` (called after the initial
# "running" write) copy the live state file to a side location before returning.
assert_initial_running_has_tag() {
  TOTAL=$((TOTAL + 1))

  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"
  local snapshot="$state_dir/running.snapshot"

  local output actual_exit
  output=$(
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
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
    export CI_DEPLOY_STATE="$state_file"
    export RUNNING_SNAPSHOT="$snapshot"
    create_base_mocks "$MOCK_DIR"

    # df runs immediately after the initial "running" write_state; snapshot state here.
    cat > "$MOCK_DIR/df" << 'MOCK'
#!/bin/bash
if [[ -n "${RUNNING_SNAPSHOT:-}" ]] && [[ -f "${CI_DEPLOY_STATE:-}" ]]; then
  cp "$CI_DEPLOY_STATE" "$RUNNING_SNAPSHOT"
fi
echo "Avail"
echo "20000000"
MOCK
    chmod +x "$MOCK_DIR/df"

    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ ! -f "$snapshot" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: initial running state snapshot was not captured"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  local snap_reason snap_exit snap_tag snap_component
  if command -v jq >/dev/null 2>&1; then
    snap_reason=$(jq -r '.reason // ""' "$snapshot" 2>/dev/null)
    snap_exit=$(jq -r '.exit_code // ""' "$snapshot" 2>/dev/null)
    snap_tag=$(jq -r '.tag // ""' "$snapshot" 2>/dev/null)
    snap_component=$(jq -r '.component // ""' "$snapshot" 2>/dev/null)
  else
    snap_reason=$(grep -oE '"reason":"[^"]*"' "$snapshot" | sed 's/.*:"\(.*\)"/\1/') || true
    snap_exit=$(grep -oE '"exit_code":-?[0-9]+' "$snapshot" | sed 's/.*://') || true
    snap_tag=$(grep -oE '"tag":"[^"]*"' "$snapshot" | sed 's/.*:"\(.*\)"/\1/') || true
    snap_component=$(grep -oE '"component":"[^"]*"' "$snapshot" | sed 's/.*:"\(.*\)"/\1/') || true
  fi

  if [[ "$snap_reason" == "running" ]] && [[ "$snap_exit" == "-1" ]] && \
     [[ "$snap_tag" == "v1.0.0" ]] && [[ "$snap_component" == "web-platform" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: initial running state has populated tag/component (tag=$snap_tag component=$snap_component)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: initial running state has populated tag/component"
    echo "        expected: reason=running exit_code=-1 tag=v1.0.0 component=web-platform"
    echo "        actual:   reason=$snap_reason exit_code=$snap_exit tag=$snap_tag component=$snap_component"
    echo "        snapshot: $(cat "$snapshot")"
  fi

  rm -rf "$state_dir"
}

assert_initial_running_has_tag

# Issue #2199 fix 3: a stale ${STATE_FILE}.final sentinel from a prior SIGKILLed
# run must not suppress the current run's failure reason. We pre-create the
# sentinel, trigger a known failure (low disk), and verify the explicit reason
# is still written (not silently dropped by the EXIT trap's "unhandled" guard).
assert_stale_sentinel_cleared() {
  TOTAL=$((TOTAL + 1))

  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"
  # Pre-create the stale sentinel as if a prior run was SIGKILLed.
  touch "${state_file}.final"

  local output actual_exit
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DF_LOW=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local actual_reason actual_exit_code
  if [[ ! -f "$state_file" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: stale sentinel test (state file was never written)"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

  if [[ "$actual_reason" == "insufficient_disk_space" ]] && [[ "$actual_exit_code" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: stale sentinel cleared; new run's explicit reason is preserved"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: stale sentinel cleared; new run's explicit reason is preserved"
    echo "        expected: reason=insufficient_disk_space exit_code=1"
    echo "        actual:   reason=$actual_reason exit_code=$actual_exit_code"
    echo "        state:    $(cat "$state_file")"
  fi

  rm -rf "$state_dir"
}

assert_stale_sentinel_cleared

# ADR-027 — pre-`docker run` single-replica assertion. When a leftover
# soleur-web-platform container is still running after docker stop|| rm
# masked a failure (|| true), the script must abort with a clear,
# ADR-027-referencing error rather than letting docker run produce a
# cryptic "name already in use".
echo ""
echo "--- ADR-027 pre-run single-replica assertion ---"

assert_adr027_pre_run_assertion() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="trace"
    export MOCK_DOCKER_PS_PROD_RUNNING=1
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # Three invariants must hold:
  # 1. Exit non-zero (assertion fired).
  # 2. Output names ADR-027 (operator can grep the doc).
  # 3. The production docker-run trace must NOT appear after the assertion —
  #    without this, a regression that fired the assertion but still ran the
  #    `docker run -d --name soleur-web-platform` would pass invariants 1&2
  #    while corrupting the deploy. The canary trace uses a -canary suffix and
  #    is permitted; the bare prod-name run is what we forbid.
  local prod_run_lines
  prod_run_lines=$(
    printf '%s\n' "$output" \
      | awk '/ADR-027/{found=1} found' \
      | grep -E 'DOCKER_TRACE:run' \
      | grep -vE -- '-canary' \
      || true
  )

  if [[ "$actual_exit" -ne 0 ]] \
    && printf '%s\n' "$output" | grep -cF "ADR-027" >/dev/null \
    && [[ -z "$prod_run_lines" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: leftover soleur-web-platform aborts deploy with ADR-027 message (no prod docker-run after abort)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: leftover soleur-web-platform aborts deploy with ADR-027 message"
    echo "        expected: non-zero exit AND output contains 'ADR-027' AND no prod 'docker run' after abort"
    echo "        actual exit: $actual_exit"
    echo "        prod_run_after_abort: $prod_run_lines"
    echo "        output: $output"
  fi
}

assert_adr027_pre_run_assertion

# SIGTERM trap (#3704). The trap pattern in ci-deploy.sh writes terminal
# state (exit_code=124 reason=timeout) when SIGTERM is delivered to the
# script's bash AND bash can run the trap. The latter holds when bash is
# between commands, in `wait`, or in shell logic — NOT during a hung
# foreground command (bash queues the trap until the foreground command
# returns). For the hung-foreground case, the wall-clock fallback is
# ci-deploy-wrapper.sh's `--kill-after=20s`, which sends SIGKILL after the
# 20s grace; the bash dies, no trap fires, the state stays at "running"
# until the workflow's pre-rerun probe sees `elapsed > 900s` and falls
# through (degraded-permissive). This is documented in the plan's Risks
# section.
#
# Two assertions:
#   1. STATIC: ci-deploy.sh has `set -m` AND the canonical TERM/INT trap.
#   2. RUNTIME: the trap pattern, exercised in an isolated reproduction
#      (bash script in `sleep & wait $!`), writes the expected state file
#      and exits 124. Covers the trap's correctness contract without
#      depending on ci-deploy.sh's specific code path.
echo ""
echo "--- SIGTERM trap (#3704) ---"

assert_ci_deploy_has_trap_installed() {
  TOTAL=$((TOTAL + 1))
  local found_set_m found_trap
  found_set_m=$(grep -cE '^set -m\b' "$DEPLOY_SCRIPT" || true)
  # Canonical trap shape: final_write_state 124 "timeout" followed by
  # pkill -P $$ and exit 124, bound to TERM/INT. We don't pin every
  # token (set -m vs trap order can shift), just the load-bearing parts.
  found_trap=$(grep -cE 'trap .*final_write_state 124 "timeout".*pkill -TERM -P .*TERM INT' "$DEPLOY_SCRIPT" || true)
  if [[ "$found_set_m" -ge 1 ]] && [[ "$found_trap" -ge 1 ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: ci-deploy.sh has 'set -m' and the canonical TERM/INT trap installed"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: trap-install static check (set -m matches: $found_set_m, trap matches: $found_trap)"
  fi
}

assert_ci_deploy_has_trap_installed

assert_trap_writes_timeout_state_in_isolation() {
  TOTAL=$((TOTAL + 1))
  local verdict
  verdict=$(
    set +e
    local mock_dir state_file repro pid i
    mock_dir=$(mktemp -d)
    state_file="$mock_dir/state"
    repro="$mock_dir/repro.sh"

    # Minimal reproduction of ci-deploy.sh's trap setup. Uses `sleep & wait`
    # so the TERM trap fires immediately (vs. foreground `sleep` which would
    # defer until the sleep returns — the production limitation called out
    # above). The trap line MUST be byte-identical to ci-deploy.sh's.
    cat > "$repro" <<REPRO
#!/usr/bin/env bash
set -euo pipefail
set -m
STATE_FILE="$state_file"
START_TS=\$(date +%s)
COMPONENT="web-platform"
IMAGE="test"
TAG="v1.0.0"
write_state() {
  local tmp
  tmp=\$(mktemp "\$STATE_FILE.XXXXXX") || return 0
  printf '{"start_ts":%d,"end_ts":%d,"exit_code":%d,"component":"%s","image":"%s","tag":"%s","reason":"%s"}\n' \\
    "\$START_TS" "\$(date +%s)" "\$1" "\$COMPONENT" "\$IMAGE" "\$TAG" "\$2" > "\$tmp"
  mv "\$tmp" "\$STATE_FILE"
}
final_write_state() {
  touch "\$STATE_FILE.final" 2>/dev/null || true
  write_state "\$1" "\$2"
}
trap 'final_write_state 124 "timeout"; trap - TERM INT; pkill -TERM -P \$\$ 2>/dev/null || true; exit 124' TERM INT
sleep 30 &
wait \$!
REPRO
    chmod +x "$repro"

    "$repro" &
    pid=$!

    # Let the script enter `wait` (interruptible builtin).
    sleep 0.3

    kill -TERM "$pid" 2>/dev/null || true

    # Wait up to 5s for the script to exit.
    for i in $(seq 1 50); do
      if ! kill -0 "$pid" 2>/dev/null; then break; fi
      sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -KILL "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      echo "FAIL: repro script did not exit within 5s after SIGTERM"
      rm -rf "$mock_dir"
      return 0
    fi
    wait "$pid" 2>/dev/null
    local exit_rc=$?

    # Verify state file
    if [[ ! -f "$state_file" ]]; then
      echo "FAIL: state file not written by trap (exit_rc=$exit_rc)"
      rm -rf "$mock_dir"
      return 0
    fi

    local actual_reason actual_exit_code
    read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

    # Verify no orphan sleep child (pkill -P $$ should have killed it).
    local orphan
    orphan=$(pgrep -P "$pid" 2>/dev/null || true)
    if [[ -n "$orphan" ]]; then
      kill -KILL $orphan 2>/dev/null || true
      echo "FAIL: orphan child PIDs survived pkill -P (pids: $orphan)"
      rm -rf "$mock_dir"
      return 0
    fi

    if [[ "$actual_reason" == "timeout" ]] && [[ "$actual_exit_code" == "124" ]] && [[ "$exit_rc" -eq 124 ]]; then
      echo "PASS: trap writes exit_code=124 reason=timeout, repro exits 124, no orphan children"
      rm -rf "$mock_dir"
      return 0
    else
      echo "FAIL: state/exit mismatch (expected reason=timeout exit_code=124 rc=124; got reason=$actual_reason exit_code=$actual_exit_code rc=$exit_rc)"
      rm -rf "$mock_dir"
      return 0
    fi
  )

  if [[ "$verdict" == PASS:* ]]; then
    PASS=$((PASS + 1))
    echo "  $verdict"
  else
    FAIL=$((FAIL + 1))
    echo "  $verdict"
  fi
}

assert_trap_writes_timeout_state_in_isolation

# --- Restart action tests (#4538) ---
echo ""
echo "--- Restart action ---"

# AC1: restart inngest succeeds with healthy server + registered functions
# #8077 D3: the default systemctl mock IS the quiesced shape (inactive + disabled), which the
# restart handler now refuses — every row that expects the restart to RUN arms an enabled unit.
assert_state_contains "restart inngest succeeds" \
  "success" "0" \
  "restart inngest _ latest" \
  "export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC2: restart of non-inngest component rejected
assert_state_contains "restart web-platform rejected" \
  "component_not_restartable" "1" \
  "restart web-platform _ latest"

# AC5(a): systemctl restart failure
assert_state_contains "restart inngest systemctl failure" \
  "inngest_restart_failed" "1" \
  "restart inngest _ latest" \
  "export MOCK_SYSTEMCTL_FAIL=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC5(b): restart with inngest health check failure
assert_state_contains "restart inngest health failure" \
  "inngest_health_failed" "1" \
  "restart inngest _ latest" \
  "export MOCK_CURL_INNGEST_HEALTH_FAIL=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# #4650 AC9, reframed #5159: the cron-plan check is now ADVISORY. A server that
# is /health-healthy but whose cron triggers are de-planned (H9b) no longer FAILS
# the deploy — a standalone inngest restart de-plans crons until a web-platform
# redeploy (modified:true sync) or the --poll-interval self-heal re-arms them, so
# failing the deploy on a de-planned registry would be a false negative. The
# Sentry cron monitors are the real safety net for persistent de-plans. The
# default mock returns a cron-triggered function, so the AC1 "restart inngest
# succeeds" test above exercises the cron-present path; this exercises the
# cron-absent path now resolving to `success`.
assert_state_contains "restart inngest succeeds when cron plan de-planned (advisory, #5159)" \
  "success" "0" \
  "restart inngest _ latest" \
  "export MOCK_CURL_INNGEST_FUNCTIONS_NOCRON=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# --- #8077 D3: restart / deploy-inngest refuse the QUIESCED unit shape ---------------------
# run_inngest_row <cmd> [extra_env]: one ci-deploy.sh run whose observation channels live
# OUTSIDE the runner's self-deleting MOCK_DIR. Sets ROW_DIR (row_verdict removes it), ROW_RC,
# ROW_OUT, ROW_REASON, ROW_EXIT, ROW_UNITV (the verb log filtered to capture + unit-state verbs,
# comma-joined, in order). $ROW_DIR/verbs is the full log; $ROW_DIR/logger the journald capture.
# The quiesce marker, persisted capture and boot id are pinned in $ROW_DIR (marker, capture.json,
# boot_id) BEFORE extra_env runs, so a row can pre-seed them and read them back after the run.
# Pass extra_env in SINGLE quotes when it names $ROW_DIR — it is eval'd inside the run subshell.
run_inngest_row() {
  local cmd="$1" extra_env="${2:-}"
  ROW_DIR=$(mktemp -d)
  printf '%s\n' "11111111-2222-4333-8444-555555555555" > "$ROW_DIR/boot_id"
  ROW_OUT=$(
    export INNGEST_QUIESCE_MARKER="$ROW_DIR/marker" INNGEST_CUTOVER_CAPTURE_FILE="$ROW_DIR/capture.json" INNGEST_BOOT_ID_FILE="$ROW_DIR/boot_id"
    eval "$extra_env"
    export CI_DEPLOY_STATE="$ROW_DIR/state" MOCK_SYSTEMCTL_LOG="$ROW_DIR/verbs" MOCK_LOGGER_CAPTURE_FILE="$ROW_DIR/logger"
    run_deploy_traced "$cmd" 2>&1
  ) && ROW_RC=0 || ROW_RC=$?
  ROW_REASON=""; ROW_EXIT=""
  if [[ -f "$ROW_DIR/state" ]]; then read_state_reason_and_exit "$ROW_DIR/state" ROW_REASON ROW_EXIT; fi
  ROW_UNITV=""
  if [[ -f "$ROW_DIR/verbs" ]]; then
    ROW_UNITV=$(grep -xE 'capture|disable|stop|start|restart|enable' "$ROW_DIR/verbs" | paste -sd, - || true)
  fi
}
# row_verdict <description> <ok 0|1> <detail>
row_verdict() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == "1" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $1"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $1 — $3"
    echo "        output: $(printf '%s' "$ROW_OUT" | tail -5)"
  fi
  rm -rf "$ROW_DIR"
}
# qs_write_marker <path> <epoch> [v]: a contract-§1 quiesce marker (the handler is the only prod
# writer; rows seed one to model "op=quiesce-web already ran").
qs_write_marker() {
  printf '{"v":%s,"epoch":%s,"boot_id":"11111111-2222-4333-8444-555555555555","host_id":"h","run_id":"r","capture_sha256":"%s","capture_count":0}\n' \
    "${3:-1}" "$2" "0000000000000000000000000000000000000000000000000000000000000000" > "$1"
}

# --- Harness self-test (#8077 review, mutation N_rowv2): the verdict helpers must still REJECT.
# A row_verdict forced to pass turns every row below into a tautology — the panel's mutation that
# also deleted the restart refusal's `exit 1` stayed fully green. Drive each helper that decides its
# own verdict ONCE with a must-fail input, snapshot/restore the counters, and record the outcome
# with a DIRECT counter write (never through the helper under test).
RV_SNAP_P=$PASS; RV_SNAP_F=$FAIL; RV_SNAP_T=$TOTAL
ROW_DIR=$(mktemp -d); ROW_OUT="selftest"
row_verdict "selftest: must-fail input" 0 "selftest" >/dev/null
RV_REJ_F=$((FAIL - RV_SNAP_F)); RV_REJ_P=$((PASS - RV_SNAP_P)); RV_REJ_DIR_GONE=0; [[ -d "$ROW_DIR" ]] || RV_REJ_DIR_GONE=1
ROW_DIR=$(mktemp -d)
row_verdict "selftest: must-pass input" 1 "selftest" >/dev/null
RV_ACC_P=$((PASS - RV_SNAP_P - RV_REJ_P)); RV_ACC_F=$((FAIL - RV_SNAP_F - RV_REJ_F))
assert_state_contains "selftest: impossible reason" "selftest_reason_that_never_exists" "1" "restart web-platform _ latest" >/dev/null
RV_ASC_F=$((FAIL - RV_SNAP_F - RV_REJ_F - RV_ACC_F))
assert_exit_contains "selftest: impossible text" 1 "selftest text that never appears" "restart web-platform _ latest" >/dev/null
RV_AEC_F=$((FAIL - RV_SNAP_F - RV_REJ_F - RV_ACC_F - RV_ASC_F))
PASS=$RV_SNAP_P; FAIL=$RV_SNAP_F; TOTAL=$RV_SNAP_T
TOTAL=$((TOTAL + 1))
if [[ "$RV_REJ_F" -eq 1 && "$RV_REJ_P" -eq 0 && "$RV_REJ_DIR_GONE" -eq 1 && "$RV_ACC_P" -eq 1 && "$RV_ACC_F" -eq 0 \
      && "$RV_ASC_F" -eq 1 && "$RV_AEC_F" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: harness self-test — row_verdict / assert_state_contains / assert_exit_contains each REJECT a must-fail input (and row_verdict accepts a must-pass one)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: harness self-test — a verdict helper cannot reject (row_verdict fail=$RV_REJ_F pass=$RV_REJ_P dir_gone=$RV_REJ_DIR_GONE; accept pass=$RV_ACC_P fail=$RV_ACC_F; assert_state_contains fail=$RV_ASC_F; assert_exit_contains fail=$RV_AEC_F)"
fi
unset RV_SNAP_P RV_SNAP_F RV_SNAP_T RV_REJ_F RV_REJ_P RV_REJ_DIR_GONE RV_ACC_P RV_ACC_F RV_ASC_F RV_AEC_F

# A marker written "now" (valid, 10 digits) — the quiesced state needs a marker newer than the
# unit's ActiveEnterTimestamp (the mock prints none by default, which is not void).
QS_NOW=$(date +%s)

# Guard 2 #1/#4/#5: the refused rows assert the verb log EXISTS (the handler's own is-active
# query wrote it) before asserting it carries no `restart` — an absent log would pass vacuously.
# Default mock unit: inactive + disabled. With a valid marker → quiesced; without → unattributed.
run_inngest_row "restart inngest _ latest" 'qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0
if [[ "$ROW_REASON" == "inngest_quiesced_restart_refused" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 \
      && -s "$ROW_DIR/verbs" ]] && grep -qx 'is-active' "$ROW_DIR/verbs" \
      && ! grep -qx 'restart' "$ROW_DIR/verbs" \
      && grep -qF 'INNGEST_RESTART_REFUSED: state=quiesced unit=inactive enabled=disabled' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart refuses a quiesced unit (inactive+disabled+marker) → inngest_quiesced_restart_refused, no restart verb" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC verbs=$(paste -sd, "$ROW_DIR/verbs" 2>/dev/null || echo '<no log>')"

run_inngest_row "restart inngest _ latest"
ok=0
if [[ "$ROW_REASON" == "inngest_disabled_unattributed_restart_refused" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 \
      && -s "$ROW_DIR/verbs" ]] && grep -qx 'is-active' "$ROW_DIR/verbs" \
      && ! grep -qx 'restart' "$ROW_DIR/verbs" \
      && grep -qF 'INNGEST_RESTART_REFUSED: state=disabled_unattributed unit=inactive enabled=disabled' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart refuses a disabled unit with NO marker → inngest_disabled_unattributed_restart_refused (distinct reason), no restart verb" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC verbs=$(paste -sd, "$ROW_DIR/verbs" 2>/dev/null || echo '<no log>')"

# Guard 2 #9 (deepen C1): a stop that ended in SIGKILL leaves failed+disabled — still quiesced, and
# the log names the OBSERVED unit state (failed), not a hardcoded "inactive".
run_inngest_row "restart inngest _ latest" 'export MOCK_SYSTEMCTL_ACTIVE_STATE=failed; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0
if [[ "$ROW_REASON" == "inngest_quiesced_restart_refused" && "$ROW_EXIT" == "1" && -s "$ROW_DIR/verbs" ]] \
      && ! grep -qx 'restart' "$ROW_DIR/verbs" \
      && grep -qF 'INNGEST_RESTART_REFUSED: state=quiesced unit=failed enabled=disabled' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart refuses a failed+disabled unit (the post-SIGKILL quiesce shape) and logs unit=failed" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV"

# Void rule: the unit entered active AFTER the marker epoch → the marker does not attribute it.
run_inngest_row "restart inngest _ latest" 'export MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d @'"$((QS_NOW + 60))"')"; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0
if [[ "$ROW_REASON" == "inngest_disabled_unattributed_restart_refused" && "$ROW_EXIT" == "1" && -s "$ROW_DIR/verbs" ]] \
      && ! grep -qx 'restart' "$ROW_DIR/verbs"; then ok=1; fi
row_verdict "restart: a marker older than the unit's ActiveEnterTimestamp is void → inngest_disabled_unattributed_restart_refused" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV"

# Guard 2 #3/#8/#10 + static/masked: every non-quiesced shape proceeds to its own restart verb.
for qs_en in enabled enabled-runtime static masked not-found; do
  run_inngest_row "restart inngest _ latest" "export MOCK_SYSTEMCTL_ENABLED_STATE=$qs_en"
  ok=0; if [[ "$ROW_REASON" == "success" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "restart" ]]; then ok=1; fi
  row_verdict "restart proceeds on is-enabled=$qs_en + inactive (not the quiesced shape) → success" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"
done
unset qs_en

# Guard 2 #2: ACTIVE + disabled is not the quiesced shape (even with a marker).
run_inngest_row "restart inngest _ latest" 'export MOCK_SYSTEMCTL_ACTIVE=1; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0; if [[ "$ROW_REASON" == "success" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "restart" ]]; then ok=1; fi
row_verdict "restart proceeds on an ACTIVE disabled unit → success" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# Guard 2 #6 / FR14: `deploy inngest` refuses BOTH non-running disabled states BEFORE the pull — the
# bootstrap it would run enables and restarts the unit. The logger marker is the positive control
# that the run reached the inngest arm (a validation exit would also show no pull).
for qs_case in "quiesced|qs_write_marker \"\$ROW_DIR/marker\" $QS_NOW" "disabled_unattributed|:"; do
  qs_want="${qs_case%%|*}"
  run_inngest_row "deploy inngest ghcr.io/jikig-ai/soleur-inngest-bootstrap v1.0.0" "${qs_case#*|}"
  if [[ "$qs_want" == quiesced ]]; then qs_reason=inngest_quiesced_deploy_refused; else qs_reason=inngest_disabled_unattributed_deploy_refused; fi
  ok=0
  if [[ "$ROW_REASON" == "$qs_reason" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
        && ! printf '%s' "$ROW_OUT" | grep -cF 'DOCKER_TRACE:pull' >/dev/null \
        && ! printf '%s' "$ROW_OUT" | grep -cF 'DOCKER_TRACE:create' >/dev/null \
        && grep -qF "INNGEST_DEPLOY_REFUSED: state=$qs_want unit=inactive enabled=disabled" "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
  row_verdict "deploy inngest _ <tag> refuses a $qs_want unit → $qs_reason, no DOCKER_TRACE:pull" "$ok" \
    "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"
done
unset qs_case qs_want qs_reason

# --- #11920: restart vector — the no-SSH egress-token-rotation lever ----------------------
# The arm runs `sudo /usr/bin/systemctl try-restart vector.service` — the EXACT argv of the
# already-live DROPIN_TRY_RESTART sudoers grant — then verifies is-active=active AND an
# ActiveEnterTimestamp advanced past a baseline taken BEFORE the verb (try-restart on an
# inactive unit is a silent exit-0 no-op: the VERIFY, not sudo rc, is the gate), and fans
# out AFTER the local verify passes (quiesce ordering). The inngest quiesce/health checks
# do NOT apply to vector.
echo ""
echo "--- Restart vector (#11920) ---"

# The grant argv is read back out of the shipped sudoers file — the lockstep pin is against
# the live grant, not a restated literal, so drifting EITHER side goes red. An empty read
# fails the assert arm (never vacuous).
VR_SUDOERS="$SCRIPT_DIR/deploy-inngest-bootstrap.sudoers"
VR_GRANT="$(grep -oE '/usr/bin/systemctl try-restart vector\.service' "$VR_SUDOERS" | head -1 || true)"

# Happy path + argv lockstep: active unit whose timestamp advances past the pre-verb baseline
# → success. The sudo log must carry the grant's exact argv line and never the plain
# `restart` argv (Guard 3 mutation 3 — argv drift is a sudo denial on a real host).
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SUDO_LOG="$ROW_DIR/sudo" MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d "@'"$((QS_NOW - 120))"'")"'
ok=0
if [[ -n "$VR_GRANT" && "$ROW_REASON" == "success" && "$ROW_EXIT" == "0" && "$ROW_RC" -eq 0 ]] \
     && grep -qx 'try-restart' "$ROW_DIR/verbs" \
     && grep -qxF "$VR_GRANT" "$ROW_DIR/sudo" \
     && ! grep -qxF '/usr/bin/systemctl restart vector.service' "$ROW_DIR/sudo" \
     && [[ "$(jq -r '.component // ""' "$ROW_DIR/state" 2>/dev/null)" == "vector" ]] \
     && grep -qF 'VECTOR_RESTART_VERIFY: ok' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector succeeds on an active unit — exact try-restart argv in the sudo log, component=vector frame" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC grant='$VR_GRANT' sudo=$(cat "$ROW_DIR/sudo" 2>/dev/null | tr '\n' '|')"

# try-restart itself denied/failed (rc≠0 — e.g. a host missing the DROPIN_TRY_RESTART grant)
# → vector_restart_failed BEFORE the verify.
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_TRY_RESTART_FAIL=1 MOCK_SUDO_LOG="$ROW_DIR/sudo"'
ok=0
if [[ "$ROW_REASON" == "vector_restart_failed" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qxF "$VR_GRANT" "$ROW_DIR/sudo" 2>/dev/null \
     && ! grep -qF 'VECTOR_RESTART_VERIFY: ok' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector: sudo/try-restart rc≠0 → vector_restart_failed (verify never reached)" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"

# Guard 3 mutation 5: a stub systemctl that exits 0 on try-restart while is-active reports
# inactive (the try-restart no-op on an inactive unit — silent by design). sudo rc alone
# would pass this; the VERIFY must catch it → vector_restart_unverified.
run_inngest_row "restart vector _ _" 'export MOCK_SUDO_LOG="$ROW_DIR/sudo"'
ok=0
if [[ "$ROW_REASON" == "vector_restart_unverified" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qx 'try-restart' "$ROW_DIR/verbs" \
     && grep -qF 'VECTOR_RESTART_VERIFY: is-active=inactive' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector: exit-0-but-inactive (try-restart no-op) → vector_restart_unverified" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"

# The second verify half: unit IS active but ActiveEnterTimestamp did not advance past the
# pre-verb baseline (accepted restart that did not actually re-enter active) → unverified.
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_TRY_RESTART_NOADVANCE=1 MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d "@'"$((QS_NOW - 120))"'")"'
ok=0
if [[ "$ROW_REASON" == "vector_restart_unverified" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qx 'try-restart' "$ROW_DIR/verbs" \
     && grep -qF 'VECTOR_RESTART_VERIFY: ActiveEnterTimestamp did not advance' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector: active but timestamp not advanced → vector_restart_unverified" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"

# Fan-out (Guard 3 mutation 2): with SOLEUR_DEPLOY_PEERS armed the SAME `restart vector _ _`
# forwards to every peer AFTER the local restart+verify pass — quiesce ordering, proven by
# the logger line order VERIFY:ok → FANOUT:accepted → SUCCESS.
VRF_DIR="$(mktemp -d)"
jq -n '[{id:"deploy-peer","trigger-rule":{match:{type:"payload-hmac-sha256",secret:"fixture-fanout-secret",parameter:{source:"header",name:"X-Signature-256"}}}}]' \
  > "$VRF_DIR/hooks.json"
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SUDO_LOG="$ROW_DIR/sudo" MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d "@'"$((QS_NOW - 120))"'")" SOLEUR_DEPLOY_PEERS="10.9.9.9" SOLEUR_HOOKS_JSON="'"$VRF_DIR"'/hooks.json"'
ok=0
_vln="$(grep -nF 'VECTOR_RESTART_VERIFY: ok' "$ROW_DIR/logger" 2>/dev/null | head -1 | cut -d: -f1 || true)"
_fln="$(grep -nF 'FANOUT: peer 10.9.9.9 accepted' "$ROW_DIR/logger" 2>/dev/null | head -1 | cut -d: -f1 || true)"
_sln="$(grep -nF 'SUCCESS: restart vector' "$ROW_DIR/logger" 2>/dev/null | head -1 | cut -d: -f1 || true)"
if [[ "$ROW_REASON" == "success" && "$ROW_EXIT" == "0" \
     && -n "$_vln" && -n "$_fln" && -n "$_sln" \
     && "$_vln" -lt "$_fln" && "$_fln" -lt "$_sln" ]]; then ok=1; fi
row_verdict "restart vector fans out to peers AFTER local restart+verify (VERIFY → FANOUT → SUCCESS ordering)" "$ok" \
  "reason=$ROW_REASON verify@$_vln fanout@$_fln success@$_sln"
unset _vln _fln _sln

# A peer that does NOT accept the forward fails the arm loud — mirrors the quiesce/enable
# arms' `*_peer_fanout_unaccepted` contract (the peer's own verdict is unreadable here).
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d "@'"$((QS_NOW - 120))"'")" SOLEUR_DEPLOY_PEERS="10.9.9.9" SOLEUR_HOOKS_JSON="'"$VRF_DIR"'/hooks.json" MOCK_CURL_DEPLOY_PEER_CODE=500'
ok=0
if [[ "$ROW_REASON" == "vector_peer_fanout_unaccepted" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qF 'FANOUT: peer 10.9.9.9 NOT accepted' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector: a non-accepted peer fan-out → vector_peer_fanout_unaccepted" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"
rm -rf "$VRF_DIR"; unset VRF_DIR VR_SUDOERS VR_GRANT

# Component scoping: the allowlist stays CLOSED — an inert component still refuses
# component_not_restartable (vector's addition did not widen it).
assert_state_contains "restart of an inert component rejected (component_not_restartable)" \
  "component_not_restartable" "1" \
  "restart grafana _ _"

# Quiesce-check scoping: the inngest-only refusal must NOT leak into the vector arm. Seed the
# quiesced-inngest shape (inactive+disabled+valid marker): if the refusal ran here it would
# exit inngest_quiesced_restart_refused BEFORE the verb — instead the vector arm still runs
# try-restart (a no-op on the inactive stub) and lands vector_restart_unverified on verify.
run_inngest_row "restart vector _ _" 'qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0
if [[ "$ROW_REASON" == "vector_restart_unverified" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qx 'try-restart' "$ROW_DIR/verbs" \
     && ! grep -qF 'INNGEST_RESTART_REFUSED' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector skips the inngest quiesce refusal (quiesced inngest shape + marker → arm still runs)" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"

# inngest_quiesce_state, driven DIRECTLY (the contract §2 tri-state): extracted from ci-deploy.sh by
# its definition line and run against the systemctl mock. Covers the marker-validity and void rules
# the handler rows reach only indirectly.
QSF_BODY=$(awk '/^inngest_quiesce_state\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT")
# qsf <expected> <description> <env...>: run the function once in a subshell with the given env.
qsf() {
  local want="$1" desc="$2"; shift 2
  local qd got
  qd=$(mktemp -d)
  create_mock_systemctl "$qd"
  got=$(
    export PATH="$qd:$TEST_PATH_BASE" INNGEST_QUIESCE_MARKER="$qd/marker"
    unset MOCK_SYSTEMCTL_FAIL
    unset MOCK_SYSTEMCTL_ACTIVE MOCK_SYSTEMCTL_ACTIVE_STATE MOCK_SYSTEMCTL_ENABLED_STATE MOCK_SYSTEMCTL_ACTIVE_ENTER MOCK_SYSTEMCTL_STATEFUL MOCK_SYSTEMCTL_LOG
    local kv
    for kv in "$@"; do
      case "$kv" in
        MARKER=*) printf '%s' "${kv#MARKER=}" > "$qd/marker" ;;
        MARKER_PATH=*) export INNGEST_QUIESCE_MARKER="${kv#MARKER_PATH=}" ;;
        *) export "${kv?}" ;;
      esac
    done
    eval "$QSF_BODY"
    inngest_quiesce_state
  ) || got="<rc=$?>"
  rm -rf "$qd"
  TOTAL=$((TOTAL + 1))
  if [[ -n "$QSF_BODY" && "$got" == "$want" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: inngest_quiesce_state: $desc → $want"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: inngest_quiesce_state: $desc → expected $want, got '${got}' (body extracted: ${#QSF_BODY} bytes)"
  fi
}
QSF_M="{\"v\":1,\"epoch\":$QS_NOW}"
qsf disabled_unattributed "inactive+disabled, no marker"
qsf quiesced "inactive+disabled + valid marker" "MARKER=$QSF_M"
qsf quiesced "failed+disabled + valid marker" MOCK_SYSTEMCTL_ACTIVE_STATE=failed "MARKER=$QSF_M"
qsf not_quiesced "active+disabled + valid marker" MOCK_SYSTEMCTL_ACTIVE=1 "MARKER=$QSF_M"
qsf not_quiesced "inactive+enabled + valid marker" MOCK_SYSTEMCTL_ENABLED_STATE=enabled "MARKER=$QSF_M"
qsf not_quiesced "inactive+static" MOCK_SYSTEMCTL_ENABLED_STATE=static
qsf not_quiesced "inactive+not-found" MOCK_SYSTEMCTL_ENABLED_STATE=not-found
qsf not_quiesced "activating+disabled" MOCK_SYSTEMCTL_ACTIVE_STATE=activating "MARKER=$QSF_M"
qsf disabled_unattributed "marker v=2" "MARKER={\"v\":2,\"epoch\":$QS_NOW}"
qsf disabled_unattributed "marker epoch is a string" "MARKER={\"v\":1,\"epoch\":\"$QS_NOW\"}"
qsf disabled_unattributed "marker epoch 8 digits" "MARKER={\"v\":1,\"epoch\":12345678}"
qsf disabled_unattributed "marker not JSON" "MARKER=not json"
qsf disabled_unattributed "ActiveEnterTimestamp AFTER marker epoch (void)" "MARKER=$QSF_M" "MOCK_SYSTEMCTL_ACTIVE_ENTER=$(date -d "@$((QS_NOW + 60))")"
qsf quiesced "ActiveEnterTimestamp BEFORE marker epoch" "MARKER=$QSF_M" "MOCK_SYSTEMCTL_ACTIVE_ENTER=$(date -d "@$((QS_NOW - 60))")"
qsf quiesced "ActiveEnterTimestamp n/a (after a reboot — not void)" "MARKER=$QSF_M" "MOCK_SYSTEMCTL_ACTIVE_ENTER=n/a"
unset QSF_M

# #4652 AC3: the `deploy inngest` SUCCESS path must gate on verify_inngest_health
# (the restart action already does — see the four restart tests above; the
# deploy path did NOT before #4652). verify_inngest_health's runtime behavior
# (healthy → success, /health-fail → inngest_health_failed, cron-deplaned →
# inngest_health_failed) is execution-tested via those restart-action tests.
# Driving the deploy-inngest path to its success branch would need a new
# docker-inspect ENV mode + a sudo-bootstrap stub (the existing trace test stops
# at inngest_image_env_missing) — out of scope here; instead assert the WIRING:
# in the deploy-inngest branch verify_inngest_health runs BEFORE the success
# state-write, with an inngest_health_failed branch between them.
# ORDERING DEPENDENCY: the `tail -1` anchors below assume the `deploy inngest`
# case arm appears AFTER the `restart inngest` arm in ci-deploy.sh (so the last
# verify_inngest_health / last inngest_health_failed belong to the deploy arm).
# That holds today; if the case arms are reordered, re-anchor these greps to the
# deploy-inngest block (e.g. via awk between the arm's case label and `;;`).
TOTAL=$((TOTAL + 1))
DI_VERIFY_LINE=$(grep -nE '^[[:space:]]*verify_inngest_health[[:space:]]*$' "$DEPLOY_SCRIPT" | tail -1 | cut -d: -f1) || true
DI_SUCCESS_LINE=$(grep -nE 'SUCCESS: inngest .* deployed' "$DEPLOY_SCRIPT" | head -1 | cut -d: -f1) || true
DI_FAIL_LINE=$(grep -nE 'final_write_state 1 "inngest_health_failed"' "$DEPLOY_SCRIPT" | tail -1 | cut -d: -f1) || true
if [[ -n "$DI_VERIFY_LINE" && -n "$DI_SUCCESS_LINE" && -n "$DI_FAIL_LINE" \
      && "$DI_VERIFY_LINE" -lt "$DI_FAIL_LINE" && "$DI_FAIL_LINE" -lt "$DI_SUCCESS_LINE" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: deploy inngest success path gates on verify_inngest_health (#4652 AC3 wiring)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: deploy inngest verify_inngest_health wiring (verify=$DI_VERIFY_LINE fail=$DI_FAIL_LINE success=$DI_SUCCESS_LINE)"
fi

# Existing deploy validation still rejects `deploy inngest restart latest`
# (image mismatch since "restart" != expected image)
assert_state_contains "deploy inngest restart latest rejected as image_mismatch" \
  "image_mismatch" "1" \
  "deploy inngest restart latest"

# --- Quiesce / enable action tests (#6178 — no-SSH web-host scheduler quiesce) ---
echo ""
echo "--- Quiesce / enable action (#6178, #8077 review contract §6) ---"

# AC-Q1 (re-dispatch): the unit is already in the quiesced shape (inactive + disabled + a valid
# marker) → no capture, marker untouched, verify → quiesced, exit 0. The verify is the gate.
run_inngest_row "quiesce inngest _ _" 'export MOCK_CURL_INNGEST_HEALTH_FAIL=1; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0; if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "disable,stop" ]]; then ok=1; fi
row_verdict "quiesce inngest re-dispatch on a quiesced unit succeeds (not-serving + not-enabled + marker)" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# AC-Q2: already-stopped idempotency — the sudo stop exits non-zero (absent/already-down)
# but is TOLERATED; the verify (health down, unit disabled) still declares quiesced.
run_inngest_row "quiesce inngest _ _" 'export MOCK_CURL_INNGEST_HEALTH_FAIL=1 MOCK_SYSTEMCTL_STOP_FAIL=1; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0; if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" ]] && grep -qF 'INNGEST_QUIESCE: stop returned non-zero' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "quiesce tolerates an already-stopped unit on re-dispatch (stop non-zero)" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# AC-Q5: still-serving fail-closed — an active enabled unit whose /health keeps answering after the
# stop (non-stateful mock) → inngest_still_serving, exit 1.
assert_state_contains "quiesce fails closed when inngest still serves (inngest_still_serving)" \
  "inngest_still_serving" "1" \
  "quiesce inngest _ _" \
  "export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-Q6: unit still ACTIVE despite /health down (arch P2-3) — a scheduler executing
# queued jobs can outlive /health; the is-active assertion catches it → inngest_still_serving.
assert_state_contains "quiesce fails closed when /health is down but the unit is still active" \
  "inngest_still_serving" "1" \
  "quiesce inngest _ _" \
  "export MOCK_CURL_INNGEST_HEALTH_FAIL=1 MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-Q7: non-inngest component rejected (mirror component_not_restartable).
assert_state_contains "quiesce web-platform rejected (component_not_quiescible)" \
  "component_not_quiescible" "1" \
  "quiesce web-platform _ _"

# --- #6921 D1b / Guard 5 + contract §6: quiesce captures an ACTIVE scheduler BEFORE it stops it ---
# Stateful mock: the unit starts active + ENABLED and serving; `disable` flips is-enabled to
# disabled, `stop` flips is-active to inactive and takes /health down — so the post-stop verify and
# the final shape check read the verbs this run issued, not a static fixture.
QC_ENV="export MOCK_SYSTEMCTL_STATEFUL=1 MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# Guard 5 #1/#4: order capture → disable → stop, then the marker binds the capture it was taken with.
QC_T0=$(date +%s)
run_inngest_row "quiesce inngest _ _" "$QC_ENV"
QC_T1=$(date +%s)
QC_SHA=$(sha256sum "$ROW_DIR/capture.json" 2>/dev/null | awk '{print $1}' || true)
QC_M_OK=0
if jq -e --arg sha "$QC_SHA" --argjson t0 "$QC_T0" --argjson t1 "$QC_T1" \
      '(keys_unsorted == ["v","epoch","boot_id","host_id","run_id","capture_sha256","capture_count"])
       and .v == 1 and (.epoch | type) == "number" and .epoch >= $t0 and .epoch <= $t1
       and .boot_id == "11111111-2222-4333-8444-555555555555"
       and (.host_id | type) == "string" and (.run_id | type) == "string" and (.run_id | length) > 0
       and ($sha | test("^[0-9a-f]{64}$")) and .capture_sha256 == $sha and .capture_count == 2' \
      "$ROW_DIR/marker" >/dev/null 2>&1; then QC_M_OK=1; fi
ok=0; if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "capture,disable,stop" && "$QC_M_OK" == 1 ]]; then ok=1; fi
row_verdict "quiesce (active) captures BEFORE disable+stop and writes the marker {v,epoch,boot_id,host_id,run_id,capture_sha256==sha256(capture),capture_count}" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV marker_ok=$QC_M_OK marker=$(cat "$ROW_DIR/marker" 2>/dev/null || echo '<none>') sha=$QC_SHA"

# Guard 5 #2/#5c: a failed capture stops NOTHING, writes no marker, and its cause reaches journald —
# redacted.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_FAIL=1"
ok=0
if [[ "$ROW_REASON" == "quiesce_capture_failed" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 && "$ROW_UNITV" == "capture" && ! -e "$ROW_DIR/marker" ]] \
      && grep -qE 'INNGEST_QUIESCE_CAPTURE_FAILED rc=1 stderr_tail=.*enumeration failed' "$ROW_DIR/logger" 2>/dev/null \
      && ! grep -qF 'MOCKLEAKVALUE123' "$ROW_DIR/logger"; then ok=1; fi
row_verdict "quiesce fails closed when the capture fails (quiesce_capture_failed) and stops NOTHING" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC unit_verbs=$ROW_UNITV logger=$(grep -F INNGEST_QUIESCE_CAPTURE "$ROW_DIR/logger" 2>/dev/null | sed -n '1p')"

# Capture stderr carrying a connection string is logged SCRUBBED (URI, user:pass@, password=).
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_FAIL=1 MOCK_REARM_CAPTURE_FAIL_TEXT='ERROR: capture: db down postgresql://u:Secret@h/db password=Hunter2x'"
QC_LINE=$(grep -F 'INNGEST_QUIESCE_CAPTURE_FAILED' "$ROW_DIR/logger" 2>/dev/null | sed -n '1p' || true)
ok=0
if [[ "$ROW_REASON" == "quiesce_capture_failed" && -n "$QC_LINE" && "$QC_LINE" == *"db down"* && "$QC_LINE" == *"redacted"* \
      && "$QC_LINE" != *Secret* && "$QC_LINE" != *postgresql://* && "$QC_LINE" != *Hunter2x* ]] \
      && ! grep -qF 'Secret' "$ROW_DIR/logger"; then ok=1; fi
row_verdict "quiesce capture stderr with postgresql://u:Secret@h/db is scrubbed before journald" "$ok" \
  "reason=$ROW_REASON line=$QC_LINE"

# Guard 5 #5b: the capture is bounded. The mock blocks 8 s against a 1 s bound; asserted as
# non-zero (not exactly 124 — dev boxes may carry uutils timeout) and nothing stopped.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_SLEEP=8 QUIESCE_CAPTURE_TIMEOUT=1"
QC_RC=$(grep -oE 'INNGEST_QUIESCE_CAPTURE_FAILED rc=[0-9]+' "$ROW_DIR/logger" 2>/dev/null | sed -n '1p' | grep -oE '[0-9]+$' || true)
ok=0
if [[ "$ROW_REASON" == "quiesce_capture_failed" && "$ROW_EXIT" == "1" && "$ROW_UNITV" == "capture" \
      && "$QC_RC" =~ ^[0-9]+$ && "$QC_RC" -ne 0 ]]; then ok=1; fi
row_verdict "quiesce capture is bounded (QUIESCE_CAPTURE_TIMEOUT) → quiesce_capture_failed, nothing stopped" "$ok" \
  "reason=$ROW_REASON capture_rc=${QC_RC:-<none>} unit_verbs=$ROW_UNITV"

# A capture that exits 0 but persists no capture file cannot be hashed into a marker → failed capture.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_NOFILE=1"
ok=0; if [[ "$ROW_REASON" == "quiesce_capture_failed" && "$ROW_UNITV" == "capture" && ! -e "$ROW_DIR/marker" ]]; then ok=1; fi
row_verdict "quiesce refuses a capture that persisted no file (quiesce_capture_failed, nothing stopped)" "$ok" \
  "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# Guard 5 #7: an empty capture (captured:0) is a capture — quiesce proceeds, marker count 0.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_EMPTY=1"
ok=0
if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "capture,disable,stop" ]] \
      && jq -e '.capture_count == 0' "$ROW_DIR/marker" >/dev/null 2>&1; then ok=1; fi
row_verdict "quiesce proceeds on an empty capture (captured:0, marker capture_count=0)" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# Marker write failure → quiesce_marker_write_failed, NOTHING stopped. The marker's parent is a
# regular file, so mktemp in it fails even as root.
run_inngest_row "quiesce inngest _ _" "$QC_ENV"'; : > "$ROW_DIR/notadir"; export INNGEST_QUIESCE_MARKER="$ROW_DIR/notadir/marker"'
ok=0
if [[ "$ROW_REASON" == "quiesce_marker_write_failed" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 && "$ROW_UNITV" == "capture" ]] \
      && [[ -z "$(find "$ROW_DIR" -maxdepth 1 -name 'notadir.*' -print -quit)" ]]; then ok=1; fi
row_verdict "quiesce: marker write failure → quiesce_marker_write_failed, no disable/stop" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV"

# Re-dispatch on a quiesced unit: no capture, and the marker is left BYTE-IDENTICAL (epoch must not move).
run_inngest_row "quiesce inngest _ _" 'export MOCK_SYSTEMCTL_STATEFUL=1; qs_write_marker "$ROW_DIR/marker" 1700000000; cp "$ROW_DIR/marker" "$ROW_DIR/marker.before"'
ok=0
if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && -s "$ROW_DIR/verbs" && "$ROW_UNITV" == "disable,stop" ]] \
      && cmp -s "$ROW_DIR/marker" "$ROW_DIR/marker.before" && jq -e '.epoch == 1700000000' "$ROW_DIR/marker" >/dev/null 2>&1; then ok=1; fi
row_verdict "quiesce re-dispatch on a quiesced unit: no capture, marker untouched (epoch unchanged) → quiesced" "$ok" \
  "reason=$ROW_REASON unit_verbs=$ROW_UNITV marker=$(cat "$ROW_DIR/marker" 2>/dev/null || echo '<none>')"

# Absent unit (web-2: is-enabled not-found, inactive): no capture, no marker → verify/fan-out → quiesced.
run_inngest_row "quiesce inngest _ _" "export MOCK_SYSTEMCTL_STATEFUL=1 MOCK_SYSTEMCTL_ENABLED_STATE=not-found"
ok=0
if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && -s "$ROW_DIR/verbs" && "$ROW_UNITV" != *capture* && ! -e "$ROW_DIR/marker" ]]; then ok=1; fi
row_verdict "quiesce on an absent unit (not-found + inactive) succeeds with no capture and no marker" "$ok" \
  "reason=$ROW_REASON unit_verbs=$ROW_UNITV marker_present=$([[ -e "$ROW_DIR/marker" ]] && echo yes || echo no)"

# Capture gate DIRECTION (contract §6): every non-capturable shape refuses BEFORE any disable/stop.
for qc_case in "failed|enabled|export MOCK_SYSTEMCTL_ACTIVE_STATE=failed MOCK_SYSTEMCTL_ENABLED_STATE=enabled" \
               "activating|disabled|export MOCK_SYSTEMCTL_ACTIVE_STATE=activating" \
               "deactivating|enabled|export MOCK_SYSTEMCTL_ACTIVE_STATE=deactivating MOCK_SYSTEMCTL_ENABLED_STATE=enabled" \
               "inactive|enabled|export MOCK_SYSTEMCTL_ENABLED_STATE=enabled" \
               "inactive|static|export MOCK_SYSTEMCTL_ENABLED_STATE=static" \
               "inactive|disabled|:"; do
  qc_a="${qc_case%%|*}"; qc_rest="${qc_case#*|}"; qc_e="${qc_rest%%|*}"; qc_env="${qc_rest#*|}"
  run_inngest_row "quiesce inngest _ _" "$qc_env"
  qc_st=not_quiesced; if [[ "$qc_a|$qc_e" == "inactive|disabled" ]]; then qc_st=disabled_unattributed; fi
  ok=0
  if [[ "$ROW_REASON" == "quiesce_capture_unavailable" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 && -s "$ROW_DIR/verbs" && -z "$ROW_UNITV" && ! -e "$ROW_DIR/marker" ]] \
        && grep -qF "INNGEST_QUIESCE_CAPTURE_UNAVAILABLE unit=$qc_a enabled=$qc_e state=$qc_st" "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
  row_verdict "quiesce on $qc_a+$qc_e ($qc_st) → quiesce_capture_unavailable, no capture/disable/stop" "$ok" \
    "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV logger=$(grep -F INNGEST_QUIESCE_CAPTURE_UNAVAILABLE "$ROW_DIR/logger" 2>/dev/null | sed -n '1p')"
done
unset qc_case qc_a qc_rest qc_e qc_env qc_st

# AC-Q4: GENUINE disable failure fail-closed (data-integrity P1-A) — disable fails AND is-enabled
# still reports `enabled` → the enabled-state assertion catches it → inngest_still_enabled, exit 1.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_SYSTEMCTL_DISABLE_FAIL=1"
ok=0; if [[ "$ROW_REASON" == "inngest_still_enabled" && "$ROW_EXIT" == "1" && "$ROW_UNITV" == "capture,disable,stop" ]]; then ok=1; fi
row_verdict "quiesce fails closed when the unit stays enabled (inngest_still_enabled)" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# AC-Q3 → contract §6 final shape: an active no-[Install] unit (is-enabled=static, disable non-zero)
# passes verify_inngest_quiesced (static cannot auto-start) but is NOT the shape any reader
# recognises → quiesced_shape_unrecognized, not `quiesced`.
run_inngest_row "quiesce inngest _ _" "export MOCK_SYSTEMCTL_STATEFUL=1 MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ENABLED_STATE=static MOCK_SYSTEMCTL_DISABLE_FAIL=1"
ok=0; if [[ "$ROW_REASON" == "quiesced_shape_unrecognized" && "$ROW_EXIT" == "1" && "$ROW_UNITV" == "capture,disable,stop" ]]; then ok=1; fi
row_verdict "quiesce of a static (no-[Install]) unit verifies not-serving but ends quiesced_shape_unrecognized" "$ok" \
  "reason=$ROW_REASON unit_verbs=$ROW_UNITV"
unset QC_ENV QC_RC QC_T0 QC_T1 QC_SHA QC_M_OK QC_LINE

# AC-E1: enable inngest = enable + start + verify-serving-and-enabled → enabled, exit 0.
# Default mock: /health 200 (serving); is-enabled=enabled (re-enable confirmed).
assert_state_contains "enable inngest succeeds (enable + start + verify serving+enabled)" \
  "enabled" "0" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-E2: enable is idempotent — an already-enabled unit (enable exits 0) still verifies → enabled.
assert_state_contains "enable is idempotent on an already-enabled unit" \
  "enabled" "0" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-E3: start failure fail-closed → inngest_start_failed, exit 1.
assert_state_contains "enable fails closed when start fails (inngest_start_failed)" \
  "inngest_start_failed" "1" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_START_FAIL=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-E4: enable failure fail-closed → inngest_enable_failed, exit 1.
assert_state_contains "enable fails closed when enable fails (inngest_enable_failed)" \
  "inngest_enable_failed" "1" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_ENABLE_FAIL=1"

# AC-E5: started but not serving (health fails) → inngest_reenable_unverified, exit 1.
assert_state_contains "enable fails closed when serving is unverified (inngest_reenable_unverified)" \
  "inngest_reenable_unverified" "1" \
  "enable inngest _ _" \
  "export MOCK_CURL_INNGEST_HEALTH_FAIL=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-E6: served but unit not enabled after enable (is-enabled=disabled) → inngest_reenable_unverified.
assert_state_contains "enable fails closed when the unit is not enabled afterward" \
  "inngest_reenable_unverified" "1" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_ENABLED_STATE=disabled"

# AC-E7: non-inngest component rejected.
assert_state_contains "enable web-platform rejected (component_not_enableable)" \
  "component_not_enableable" "1" \
  "enable web-platform _ _"

# Contract §6 enable: the capture is RETIRED (mv to .retired-<epoch>) and the marker REMOVED before
# enable/start. The mock's watch lines record both paths' existence AT the enable verb.
run_inngest_row "enable inngest _ _" 'export MOCK_SYSTEMCTL_ENABLED_STATE=enabled MOCK_SYSTEMCTL_WATCH="$ROW_DIR/marker $ROW_DIR/capture.json"; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"'; printf "[]" > "$ROW_DIR/capture.json"'
QE_SEQ=$(grep -E '^(enable|start|watch:.*)$' "$ROW_DIR/verbs" 2>/dev/null | paste -sd, - || true)
QE_RETIRED=$(find "$ROW_DIR" -maxdepth 1 -name 'capture.json.retired-*' -print 2>/dev/null | sed -n '1p')
ok=0
if [[ "$ROW_REASON" == "enabled" && "$ROW_EXIT" == "0" \
      && "$QE_SEQ" == "enable,watch:marker=absent,watch:capture.json=absent,start,watch:marker=absent,watch:capture.json=absent" \
      && -n "$QE_RETIRED" && "$QE_RETIRED" =~ \.retired-[0-9]{9,11}$ && ! -e "$ROW_DIR/marker" && ! -e "$ROW_DIR/capture.json" ]] \
      && grep -qF "INNGEST_ENABLE: retired capture=$QE_RETIRED marker_removed=true" "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "enable retires the capture and removes the marker BEFORE enable/start (logged)" "$ok" \
  "reason=$ROW_REASON seq=$QE_SEQ retired=${QE_RETIRED:-<none>} logger=$(grep -F INNGEST_ENABLE "$ROW_DIR/logger" 2>/dev/null | sed -n '1p')"

# Nothing to retire → capture=none marker_removed=false.
run_inngest_row "enable inngest _ _" "export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"
ok=0
if [[ "$ROW_REASON" == "enabled" ]] && grep -qF "INNGEST_ENABLE: retired capture=none marker_removed=false" "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "enable with no capture/marker logs capture=none marker_removed=false" "$ok" "reason=$ROW_REASON"

# A FAILED enable after the retire leaves inactive + disabled with no marker — which the tri-state
# must read as disabled_unattributed (the retire is not undone; op=rollback is re-dispatched).
QE_MARKER_AFTER=present
run_inngest_row "enable inngest _ _" 'export MOCK_SYSTEMCTL_ENABLE_FAIL=1; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"'; printf "[]" > "$ROW_DIR/capture.json"'
if [[ ! -e "$ROW_DIR/marker" ]]; then QE_MARKER_AFTER=absent; fi
QE_REASON="$ROW_REASON"
# The tri-state read against THIS row's marker path, before row_verdict removes $ROW_DIR.
qsf disabled_unattributed "after a failed enable (inactive+disabled, the row's marker path retired)" "MARKER_PATH=$ROW_DIR/marker"
ok=0; if [[ "$ROW_REASON" == "inngest_enable_failed" && "$ROW_UNITV" == "enable" && "$QE_MARKER_AFTER" == absent ]]; then ok=1; fi
row_verdict "enable failure after the retire: inngest_enable_failed with the marker already removed" "$ok" "reason=$QE_REASON unit_verbs=$ROW_UNITV marker=$QE_MARKER_AFTER"
unset QE_SEQ QE_RETIRED QE_MARKER_AFTER QE_REASON

# Contract §6 web-platform deploy health hint: a down inngest on a quiesced/disabled unit must NOT
# suggest restart-inngest-server.yml (the restart handler refuses exactly that shape).
for wh_case in "quiesced|qs_write_marker \"\$ROW_DIR/marker\" $QS_NOW" "disabled_unattributed|:" "not_quiesced|export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"; do
  wh_st="${wh_case%%|*}"
  run_inngest_row "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" "export MOCK_CURL_INNGEST_HEALTH_FAIL=1; ${wh_case#*|}"
  ok=0
  if [[ "$wh_st" == not_quiesced ]]; then
    if [[ "$ROW_EXIT" == "0" ]] && grep -qF 'INNGEST_WARN: inngest-server not reachable after deploy' "$ROW_DIR/logger" 2>/dev/null \
          && ! grep -qF 'INNGEST_HEALTH_CHECK: quiesced' "$ROW_DIR/logger"; then ok=1; fi
  else
    if [[ "$ROW_EXIT" == "0" ]] && grep -qF "INNGEST_HEALTH_CHECK: quiesced ($wh_st) — no restart hint" "$ROW_DIR/logger" 2>/dev/null \
          && ! grep -qF 'restart-inngest-server.yml' "$ROW_DIR/logger"; then ok=1; fi
  fi
  row_verdict "web-platform deploy with inngest down on a $wh_st unit → $([[ "$wh_st" == not_quiesced ]] && echo 'restart hint' || echo 'no restart hint')" "$ok" \
    "reason=$ROW_REASON exit=$ROW_EXIT logger=$(grep -E 'INNGEST_(WARN|HEALTH_CHECK)' "$ROW_DIR/logger" 2>/dev/null | head -2 | paste -sd'|' -)"
done
unset wh_case wh_st

# AC-Q8: PESSIMISTIC not-serving (all probes must fail) — a return-on-first-failure impl
# would falsely read quiesced. Bespoke: use a REAL multi-count seq (the shared mock returns
# only "1") so the verify loop runs >1 probe; health FAILS on probe 1 then SERVES on probe 2.
# The correct all-probes-must-fail impl continues past the probe-1 failure, sees the probe-2
# serve, and declares still-serving. A naive early-return-on-first-failure would wrongly
# declare quiesced after probe 1 (the unit is the re-dispatch shape: inactive + disabled + marker,
# so nothing else in the handler would stop it short of `quiesced`).
run_quiesce_pessimism() {
  (
    export SSH_ORIGINAL_COMMAND="quiesce inngest _ _"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$1"
    export INNGEST_QUIESCE_MARKER="$MOCK_DIR/quiesced-by-op"
    qs_write_marker "$INNGEST_QUIESCE_MARKER" "$QS_NOW"
    create_base_mocks "$MOCK_DIR"
    rm -f "$MOCK_DIR/seq"   # use the REAL multi-count seq, not the single-"1" mock
    # Small probe budget so the real multi-iteration loop stays fast.
    export QUIESCE_PROBE_ATTEMPTS=3 QUIESCE_PROBE_INTERVAL=0
    # Health: fail on probe 1, serve on probe 2 (counter file).
    export MOCK_CURL_INNGEST_HEALTH_COUNTER="$MOCK_DIR/hcount"
    export MOCK_CURL_INNGEST_HEALTH_SERVE_ON="2"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1
  )
}
TOTAL=$((TOTAL + 1))
PESS_STATE=$(mktemp)
# shellcheck disable=SC2034  # PESS_RC captured only to swallow expected non-zero under set -e; asserted via state file
run_quiesce_pessimism "$PESS_STATE" && PESS_RC=0 || PESS_RC=$?
read_state_reason_and_exit "$PESS_STATE" PESS_REASON PESS_EXIT
if [[ "$PESS_REASON" == "inngest_still_serving" && "$PESS_EXIT" == "1" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: quiesce verify is PESSIMISTIC (a serve on probe 2 blocks quiesced) — reason=$PESS_REASON"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: quiesce pessimism (expected inngest_still_serving/1; got $PESS_REASON/$PESS_EXIT)"
  echo "        state: $(cat "$PESS_STATE")"
fi
rm -f "$PESS_STATE"

# Wiring guard: `restart` STAYS PURE — it must NEVER fold in an enable/re-enable (a
# post-cutover restart-inngest-server.yml on a web host would otherwise re-arm the
# deliberately-disabled scheduler → double-fire; Premise #3 + security regression guard).
TOTAL=$((TOTAL + 1))
# Scope to the restart handler ONLY (it now precedes the quiesce/enable handlers, which
# legitimately DO enable/disable). Range: the restart handler comment → the quiesce handler comment.
RESTART_BLOCK=$(awk '/^# --- Restart action handler/,/^# --- Quiesce action handler/' "$DEPLOY_SCRIPT")
# Non-vacuity guard: if either marker comment is renamed the awk range is empty and the
# purity grep below passes for the WRONG reason. Prove the block was actually captured —
# non-empty AND containing the restart handler's own `systemctl restart` — before trusting
# the enable/disable-absence assertion.
TOTAL=$((TOTAL + 1))
if [[ -n "$RESTART_BLOCK" ]] && printf '%s\n' "$RESTART_BLOCK" | grep -cE 'systemctl restart' >/dev/null; then
  PASS=$((PASS + 1))
  echo "  PASS: restart-purity guard captured a non-empty block containing 'systemctl restart' (awk range not vacuous)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: restart-purity awk range captured empty/wrong block (marker renamed?) — the purity grep would pass vacuously"
fi
if ! printf '%s\n' "$RESTART_BLOCK" | grep -cE 'systemctl (enable|disable)' >/dev/null; then
  PASS=$((PASS + 1))
  echo "  PASS: restart handler stays pure (no enable/disable folded in) — #6178 regression guard"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: restart handler must NOT enable/disable inngest (re-arm footgun; Premise #3)"
fi

# Regression guard for #5062: the long-running foreground docker children
# (prune/pull) MUST close the FD-200 advisory lock (`200>&-`) so an orphaned
# child (bash SIGKILLed mid-`docker pull`, TERM trap never dispatched) cannot
# hold the flock past ci-deploy.sh's death and block all future deploys. A
# source-grep gate — a future edit that drops `200>&-` re-introduces the
# 40-min-stuck-lock class the v0.116.1 PIR documented.
TOTAL=$((TOTAL + 1))
# NB: #6122 wrapped BOTH pulls in pull_image_with_fallback (zot-primary + atomic GHCR
# fallback), so the pull is no longer a single literal `docker pull "$IMAGE:$TAG"`. The
# load-bearing INVARIANT is unchanged: EVERY real `docker pull` command must close
# FD-200. Assert the invariant (no pull command line lacks `200>&-`) rather than a brittle
# literal ref shape — matches command lines only (`docker pull`, `if docker pull`,
# `if ! docker pull`), so the `\`docker pull\`` mention inside verify's comment is
# excluded by the `^[[:space:]]*` anchor. A future edit dropping `200>&-` on any pull
# re-introduces the 40-min-stuck-lock class the v0.116.1 PIR documented.
_bad_pull="$(grep -nE '^[[:space:]]*(if (! )?)?docker pull ' "$DEPLOY_SCRIPT" | grep -v '200>&-' || true)"
if [[ -z "$_bad_pull" ]] \
   && grep -qE '^[[:space:]]*(if (! )?)?docker pull ' "$DEPLOY_SCRIPT" \
   && grep -qE '^[[:space:]]*docker image prune -af 200>&-' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1))
  echo "  PASS: long-running docker children close FD-200 lock (200>&-) — #5062 guard"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: docker pull/prune must close FD-200 via '200>&-' (#5062) — an orphaned pull would hold the deploy lock"
  [[ -n "$_bad_pull" ]] && echo "        pull line(s) missing 200>&-: $_bad_pull"
fi

echo ""
echo "--- #6122 zot-primary pull + atomic GHCR fallback + Edge B ---"

# Runs a web-platform deploy with zot CONFIGURED (MOCK_ZOT_CONFIGURED) and capture files
# for docker pull targets + cosign args. Echoes nothing; the caller greps the files.
run_deploy_zot() {
  local pull_file="$1" cosign_file="$2" extra="${3:-}"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    export MOCK_ZOT_CONFIGURED=1
    export MOCK_PULL_ARGS_FILE="$pull_file"
    export MOCK_COSIGN_ARGS_FILE="$cosign_file"
    eval "$extra"
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1 || true
  )
}

# T-ZOT-1: zot live + zot pull ok → the zot ref is pulled (never GHCR) and cosign verify
# carries --allow-insecure-registry (Edge B — plain-HTTP zot .sig fetch).
assert_zot_primary() {
  TOTAL=$((TOTAL + 1))
  local pf cf; pf=$(mktemp); cf=$(mktemp)
  run_deploy_zot "$pf" "$cf" ""
  if grep -q '^PULL:10.0.1.30:5000/jikig-ai/soleur-web-platform:v1.0.0$' "$pf" \
     && ! grep -q '^PULL:ghcr.io' "$pf" \
     && grep -q -- '--allow-insecure-registry' "$cf" \
     && grep -q -- '--trusted-root=/etc/cosign/trusted_root.json' "$cf" \
     && grep -q -- '--certificate-identity-regexp' "$cf"; then
    PASS=$((PASS + 1)); echo "  PASS: zot-primary pulls the zot ref + cosign --allow-insecure-registry + unchanged trust root/identity (Edge B, Phase 4)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: zot-primary (pulls=[$(tr '\n' ' ' < "$pf")] cosign_has_insecure=$(grep -qc -- '--allow-insecure-registry' "$cf" && echo y || echo n))"
  fi
  rm -f "$pf" "$cf"
}
assert_zot_primary

# T-ZOT-2, REWRITTEN for #8036 1c: zot live + zot pull FAILS -> THERE IS NO FALLBACK. The row it
# replaces asserted the atomic GHCR fallback pull; that branch is deleted, so its PASS condition
# is now a statement that the retirement did not happen. The inverse is the property worth
# holding, and it is the one that would catch the branch coming back.
assert_zot_no_fallback() {
  TOTAL=$((TOTAL + 1))
  local pf cf; pf=$(mktemp); cf=$(mktemp)
  run_deploy_zot "$pf" "$cf" "export MOCK_ZOT_PULL_FAIL=1"
  if grep -q '^PULL:10.0.1.30:5000/jikig-ai/soleur-web-platform:v1.0.0$' "$pf" \
     && ! grep -q '^PULL:ghcr.io/' "$pf"; then
    PASS=$((PASS + 1)); echo "  PASS: T-ZOT-2 a failed zot pull attempts NO ghcr.io pull -- the atomic fallback is retired (#8036 1c)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-ZOT-2 a ghcr.io pull was attempted after a zot miss (pulls=[$(tr '\n' ' ' < "$pf")])"
  fi
  rm -f "$pf" "$cf"
}
assert_zot_no_fallback

# T-ZOT-3, REWRITTEN for #8036 1c: zot DARK is now a TERMINAL state, not a fall-through. The row
# it replaces asserted "single GHCR pull, zot never attempted"; with no second registry the
# correct outcome is zero pulls of any kind past the gate, image_pull_failed, and the OLD
# container still live. MOCK_ZOT_DARK=1 is the explicit opt-out from the harness's new
# zot-armed default -- this row is ABOUT the dark gate, so it must set it rather than rely on
# an unset variable, which is what the default now fills.
assert_zot_dark_is_terminal() {
  TOTAL=$((TOTAL + 1))
  local pf st; pf=$(mktemp); st="${pf}.state"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$st"
    export MOCK_PULL_ARGS_FILE="$pf"
    export MOCK_ZOT_DARK=1
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1 || true
  )
  local zd_reason zd_exit
  read_state_reason_and_exit "$st" zd_reason zd_exit
  if ! grep -q '^PULL:' "$pf" && [[ "$zd_reason" == "image_pull_failed" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-ZOT-3 zot dark is terminal -- zero pulls of any registry, image_pull_failed, old container live (#8036 1c)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-ZOT-3 zot dark (reason=$zd_reason pulls=[$(tr '\n' ' ' < "$pf")])"
  fi
  rm -f "$pf" "$st"
}
assert_zot_dark_is_terminal

# --- #6122 Phase 4: cosign continuity (trust anchor unchanged) ---
# The zot migration must NOT alter the cosign trust anchor (ADR-096 G3 / task 4.2). Assert
# the pinned cosign image SHA (v3.1.1), the offline trusted-root flag, and the reusable-
# release identity regexp are still present verbatim — only --allow-insecure-registry is
# CONDITIONALLY added on the zot branch (proven by T-ZOT-1/T-ZOT-2 above, which also assert
# the trusted-root + identity flags ride BOTH the zot and the GHCR-fallback branch = 4.1).
TOTAL=$((TOTAL + 1))
if grep -qF 'gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870' "$DEPLOY_SCRIPT" \
   && grep -qF 'verify --offline' "$DEPLOY_SCRIPT" \
   && grep -qF -- '--trusted-root=/etc/cosign/trusted_root.json' "$DEPLOY_SCRIPT" \
   && grep -qF 'reusable-release' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1)); echo "  PASS: cosign trust anchor unchanged (pinned v3.1.1 SHA + offline trusted-root + identity regexp) — Phase 4 continuity"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: cosign trust anchor drifted (Phase 4 continuity)"
fi

# --- #8714 5.3b-iii: the verifier image is NOT pulled from ghcr.io ---------------------------------
# The ONE `readonly COSIGN_IMAGE=` line (column 0, so a comment naming a ref cannot satisfy it) must
# name a non-ghcr.io registry and carry EXACTLY the v3.1.1 digest the trust anchor was verified
# against: the registry moved, the bytes did not. A digest bump is a deliberate edit to this row.
TOTAL=$((TOTAL + 1))
T8714_DECL="$(grep -E '^readonly COSIGN_IMAGE=' "$DEPLOY_SCRIPT" || true)"
T8714_REF="$(printf '%s' "$T8714_DECL" | sed -n 's/^readonly COSIGN_IMAGE="\([^"]*\)".*$/\1/p')"
if [[ "$(printf '%s' "$T8714_DECL" | grep -c . || true)" == 1 \
      && "$T8714_REF" == */*@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870 \
      && "$T8714_REF" != ghcr.io/* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-8714-1 COSIGN_IMAGE is off ghcr.io and pinned to the unchanged v3.1.1 digest (#8714 5.3b-iii)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-8714-1 COSIGN_IMAGE declaration is on ghcr.io, not the v3.1.1 digest, or not exactly one line: [$T8714_DECL]"
fi

# T-8714-2: a failed verifier-image PULL classifies as cosign_absent, not verify_failed. The classifier
# is the if/elif chain in verify_image_signature, executed here on its real bytes against a stderr file
# per case. The positive cases are docker 29.7.2's MEASURED pull-error shape (the digest repeated twice,
# so the prefix falls outside the last 400 bytes) — one keyword per case. The negatives are the shapes a
# weaker implementation would mislabel: a daemon error that is NOT a pull failure, and a cosign-side
# error quoting a daemon-looking message from a hostile registry.
T8714_CHAIN="$(awk '/^  local result="verify_failed" tail$/{f=1} f{print} f&&/^  fi$/{exit}' "$DEPLOY_SCRIPT")"
T8714_BAD=""
T8714_N=0
_ref='gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870'
_pre="docker: Error response from daemon: failed to resolve reference \\\"$_ref\\\": failed to do request: Head \\\"https://gcr.io/v2/projectsigstore/cosign/manifests/sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870\\\": "
_run="\\nRun 'docker run --help' for more information\\n"
if [[ "$(printf '%s\n' "$T8714_CHAIN" | grep -c 'result="cosign_absent"' || true)" -lt 2 ]]; then
  T8714_BAD=" chain-not-extracted"
else
  while IFS='|' read -r _want _tail; do
    [[ -n "$_want" ]] || continue
    _err="$(mktemp)"; printf '%b' "$_tail" > "$_err"
    _got="$(err="$_err" bash -c "set -uo pipefail; f() { $T8714_CHAIN
      printf '%s' \"\$result\"; }; f" 2>/dev/null || true)"
    rm -f "$_err"; T8714_N=$((T8714_N + 1))
    [[ "$_got" == "$_want" ]] || T8714_BAD="${T8714_BAD} [${_tail:0:70}]->${_got:-<none>}(want ${_want})"
  done <<CASES
cosign_absent|${_pre}lookup gcr.io on 127.0.0.53:53: no such host${_run}
cosign_absent|${_pre}GET https://gcr.io/v2/token: toomanyrequests: rate exceeded${_run}
cosign_absent|${_pre}net/http: TLS handshake timeout${_run}
cosign_absent|${_pre}read tcp 10.0.0.2:4420->142.250.0.1:443: i/o timeout${_run}
cosign_absent|${_pre}net/http: request canceled (Client.Timeout exceeded while awaiting headers)${_run}
cosign_absent|${_pre}connect: connection refused (dial tcp 142.250.0.1:443)${_run}
cosign_absent|${_pre}received unexpected HTTP status: 503 Service Unavailable${_run}
cosign_absent|${_pre}read tcp 10.0.0.2:4420->142.250.0.1:443: read: connection reset by peer${_run}
cosign_absent|${_pre}context deadline exceeded${_run}
cosign_absent|Unable to find image '${_ref}' locally
unsigned|Error: no matching signatures: no signatures found
verify_failed|docker: Error response from daemon: failed to create task: OCI runtime create failed: mount /etc/cosign/trusted_root.json: no such file or directory${_run}
verify_failed|Error: GET http://10.0.1.30:5000/v2/: Error response from daemon: dial tcp 10.0.1.30:5000: connect: connection refused
CASES
fi
TOTAL=$((TOTAL + 1))
if [[ -z "$T8714_BAD" && "$T8714_N" -eq 13 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-8714-2 a verifier pull failure (DNS/429/5xx/TLS/i-o/reset/timeout/deadline/dial) is cosign_absent; a non-pull daemon error and a registry-quoted daemon message stay verify_failed"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-8714-2 classifier (cases run=$T8714_N of 13):${T8714_BAD}"
fi
unset T8714_DECL T8714_REF T8714_CHAIN T8714_BAD T8714_N _want _tail _got _err _ref _pre _run

# #6665: the two properties the inverted sleep-mock default rests on (see create_mock_sleep's
# header). Both are one-token edits away, so per ADR-139 they are pinned mechanically rather than
# asserted in prose. Neither is covered by the invocation cap: a real `seq` yields ~50 invocations
# (a tenth of the cap) and a bypassed `sleep` never reaches the mock to be counted at all.
echo ""
echo "--- #6665 sleep-mock preconditions (seq mock collapses loops; no sleep bypass) ---"
TOTAL=$((TOTAL + 1))
# (1) The seq mock must still collapse every loop to ONE iteration. Assert the GENERATED mock's
#     output, not its source text — that is the property the safety argument uses.
SEQ_PIN_DIR=$(mktemp -d)
create_mock_seq "$SEQ_PIN_DIR"
SEQ_PIN_OUT=$("$SEQ_PIN_DIR/seq" 1 10 | tr '\n' ' ' | sed 's/[[:space:]]*$//')
rm -rf "$SEQ_PIN_DIR"
# (2) No ABSOLUTE-PATH sleep may exist in ci-deploy.sh — that is the only form that escapes the
#     PATH shadow (measured: `command`/`exec`/`env sleep` all still hit the mock, so forbidding
#     them would ban harmless forms). Matches any absolute path ending in /sleep, not just
#     /bin and /usr/bin. Full-line comments are stripped and the match is anchored at a command
#     position: a body-grep for a bare substring goes falsely red the moment a comment in
#     ci-deploy.sh mentions /bin/sleep (cq-assert-anchor-not-bare-token — a comment is not inert).
SLEEP_BYPASS_COUNT=$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" \
  | grep -cE '(^|[;&|(]|[[:space:]])/[^[:space:];|&]*/sleep([[:space:]]|$)' || true)
if [[ "$SEQ_PIN_OUT" == "1" ]] && [[ "$SLEEP_BYPASS_COUNT" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: seq mock still collapses loops to one iteration, and ci-deploy.sh has no absolute-path sleep"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6665 sleep-mock precondition (seq mock emitted '$SEQ_PIN_OUT', expected '1'; absolute-path sleep count=$SLEEP_BYPASS_COUNT, expected 0). A real seq multiplies every retry loop's iterations under a free sleep; an absolute-path sleep pays real wall clock and never reaches the mock at all."
fi

# #6665: pin the DEFAULT-INSTALL itself — the property this whole change buys, and the one nothing
# else in this suite can see. Adding a single conjunct to create_base_mocks' condition (e.g.
# `&& [[ -n "${MOCK_SLEEP_LOG:-}" ]]` — exactly the opt-in shape #6525 had) leaves every assertion
# green with a byte-identical PASS name-set while the suite silently returns to ~9 minutes. Since
# the job ceiling is now 8 minutes, that regression would surface only as an intermittent
# deploy-script-tests cancellation with no red test naming the cause. T-6525-8 cannot serve as the
# canary: it sets MOCK_SLEEP_LOG, so it keeps its mock under precisely that mutation.
# Asserts the factory directly — no runner, no deploy, no wall clock.
echo ""
echo "--- #6665 sleep-mock install matrix (default ON; opt-out; recorder precedence) ---"
TOTAL=$((TOTAL + 1))
MI_DIR=$(mktemp -d)
( unset MOCK_SLEEP_REAL MOCK_SLEEP_LOG; create_base_mocks "$MI_DIR" ) >/dev/null 2>&1
MI_DEFAULT=$([[ -x "$MI_DIR/sleep" ]] && echo present || echo absent)
rm -rf "${MI_DIR:?}"/*
( export MOCK_SLEEP_REAL=1; unset MOCK_SLEEP_LOG; create_base_mocks "$MI_DIR" ) >/dev/null 2>&1
MI_OPTOUT=$([[ -x "$MI_DIR/sleep" ]] && echo present || echo absent)
rm -rf "${MI_DIR:?}"/*
( export MOCK_SLEEP_REAL=1 MOCK_SLEEP_LOG="$MI_DIR/log"; create_base_mocks "$MI_DIR" ) >/dev/null 2>&1
MI_RECORDER=$([[ -x "$MI_DIR/sleep" ]] && echo present || echo absent)
rm -rf "$MI_DIR"
if [[ "$MI_DEFAULT" == "present" && "$MI_OPTOUT" == "absent" && "$MI_RECORDER" == "present" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: sleep mock installs by DEFAULT, is suppressed by MOCK_SLEEP_REAL=1, and is reinstated when MOCK_SLEEP_LOG requests recording"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6665 install matrix (default=$MI_DEFAULT expected present; opt-out=$MI_OPTOUT expected absent; recorder-precedence=$MI_RECORDER expected present). default!=present means the suite has silently reverted to paying real sleep; opt-out!=absent means Scenario T2 can no longer attribute the speedup; recorder!=present means a test asking to record gets an empty log and fails on a missing channel."
fi

# #5145 / reframed #5159: the cron-plan loop owns its own (advisory) budget,
# distinct from the /health loop. Post-#5159 the cron-plan check is best-effort
# (crons re-arm async via redeploy or --poll-interval), so the budget is the
# narrower cron_max_attempts=10 rather than the old 40.
# Budget VALUES are runtime-untestable here: create_mock_seq collapses every
# loop to one iteration, so these are static source pins.
# #6665 CHANGED WHY THAT MOCK MATTERS — do not weaken it, but the old reason is
# gone. It used to be "the seq mock is what keeps this suite inside the job
# timeout"; since the no-op `sleep` mock became the default, the iterations it
# would add are nearly free in wall clock, so that deterrent no longer bites.
# What it now bounds is ITERATION COUNT under a free sleep: with sleep no-opped,
# a real `seq` turns every retry loop into an unbounded-in-CPU spin. The mock's
# output is pinned mechanically above (search "seq mock still collapses").
# (The old note also cited a "5-min job timeout"; the ceiling has since been
# 8 → 12 → 8 minutes — see infra-validation.yml. Numbers in prose rot; the pin
# does not.) Regression classes guarded:
#   - shared-budget collapse (cron loop reverting to $max_attempts)
#   - loop swap (the cron budget driving the FIRST loop instead of the second)
#   - curl-tail retune (--max-time 5 is the source of the drift guard's +5
#     term below; retuning it silently invalidates that arithmetic)
# The `seq` FORM pin is itself load-bearing: a C-style for ((...)) refactor
# would escape the seq mock and blow the 5-min CI timeout.
echo ""
echo "--- verify_inngest_health cron-plan budget (#5145) ---"
TOTAL=$((TOTAL + 1))
CRON_PIN_COUNT=$(grep -cE '^[[:space:]]*local cron_max_attempts=10\b' "$DEPLOY_SCRIPT" || true)
CRON_SEQ_COUNT=$(grep -cE 'seq 1 "\$cron_max_attempts"' "$DEPLOY_SCRIPT" || true)
HEALTH_SEQ_LINE=$(grep -nE 'seq 1 "\$max_attempts"' "$DEPLOY_SCRIPT" | sed -n '1p' | cut -d: -f1 || true)
CRON_SEQ_LINE=$(grep -nE 'seq 1 "\$cron_max_attempts"' "$DEPLOY_SCRIPT" | sed -n '1p' | cut -d: -f1 || true)
FUNCTIONS_CURL_LINE=$(grep -nE 'curl -sf --max-time 5 .*http://127\.0\.0\.1:8288/v0/gql' "$DEPLOY_SCRIPT" | sed -n '1p' | cut -d: -f1 || true)
# Probe pin scoped to the function region — a third `curl -sf --max-time 5`
# exists outside verify_inngest_health (the deploy-arm web-platform health
# probe), so a file-global count would be wrong.
VERIFY_FN_MAXTIME=$(awk '/^verify_inngest_health\(\) \{/,/^\}/' "$DEPLOY_SCRIPT" | grep -c 'curl -sf --max-time 5' || true)
if [[ "$CRON_PIN_COUNT" -eq 1 && "$CRON_SEQ_COUNT" -eq 1 \
      && -n "$HEALTH_SEQ_LINE" && -n "$CRON_SEQ_LINE" && -n "$FUNCTIONS_CURL_LINE" \
      && "$HEALTH_SEQ_LINE" -lt "$CRON_SEQ_LINE" && "$CRON_SEQ_LINE" -lt "$FUNCTIONS_CURL_LINE" \
      && "$VERIFY_FN_MAXTIME" -eq 2 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: cron-plan loop owns its pinned budget (cron_max_attempts=10 drives the second loop; both probes --max-time 5) — #5145"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: cron-budget pin (#5145) (pin=$CRON_PIN_COUNT seq_form=$CRON_SEQ_COUNT health_seq_line=$HEALTH_SEQ_LINE cron_seq_line=$CRON_SEQ_LINE functions_curl_line=$FUNCTIONS_CURL_LINE fn_maxtime=$VERIFY_FN_MAXTIME)"
fi

# #5145 cross-file drift guard: the restart workflow's client-side poll window
# must exceed ci-deploy.sh's server-side verify worst case, or the workflow
# times out on exactly the slow-resync case the wider budget tolerates.
# Values are extracted generically BY SHAPE (not pinned literals) so a
# legitimate retune re-runs the inequality with the new numbers instead of
# dying as "unparseable" — exact-value pinning is the assertion above's job.
# Server worst case (right side of the inequality):
#   (health_attempts + cron_attempts) * (interval + 5)
#     +5 = per-attempt `curl --max-time 5` tail (source: the --max-time pin
#          above; sleep-only arithmetic undercounts the true worst case ~2.6x)
#   +stop = TimeoutStopSec hung-stop budget the systemd restart can consume
#          BEFORE the verify starts — extracted by shape from the
#          inngest-server unit heredoc in inngest-bootstrap.sh (scoped: a
#          second TimeoutStopSec=30 exists in the vector unit)
#   +60  = webhook handoff/flock/client-curl margin
# Same invariant class as web-platform-release.yml's STATUS_POLL ==
# IN_FLIGHT_CEILING_S runtime assert.
TOTAL=$((TOTAL + 1))
RESTART_WORKFLOW="$SCRIPT_DIR/../../../.github/workflows/restart-inngest-server.yml"
BOOTSTRAP_SCRIPT="$SCRIPT_DIR/inngest-bootstrap.sh"
# tail -1 on the digit runs: "${1:-10}" tokenizes to "1" then "10" — the
# DEFAULT is the last run, not the first.
DG_HEALTH=$(grep -oE '\$\{1:-[0-9]+\}' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' | tail -1 || true)
DG_INTERVAL=$(grep -oE '\$\{2:-[0-9]+\}' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' | tail -1 || true)
DG_CRON=$(grep -oE '^[[:space:]]*local cron_max_attempts=[0-9]+' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' || true)
DG_INNGEST_UNIT=$(awk '/Description=Inngest self-hosted server/,/^UNITEOF$/' "$BOOTSTRAP_SCRIPT")
DG_STOP=$(printf '%s\n' "$DG_INNGEST_UNIT" | grep -oE '^TimeoutStopSec=[0-9]+' | sed -n '1p' | grep -oE '[0-9]+' || true)
DG_MAX_POLLS=$(grep -oE 'MAX_POLLS=[0-9]+' "$RESTART_WORKFLOW" | sed -n '1p' | grep -oE '[0-9]+' || true)
DG_POLL_INTERVAL=$(grep -oE 'POLL_INTERVAL=[0-9]+' "$RESTART_WORKFLOW" | sed -n '1p' | grep -oE '[0-9]+' || true)
# Exactly-one assignment per extraction shape — a duplicate (or zero) match
# makes the head -1 extraction silently ambiguous (e.g. a future helper
# earlier in ci-deploy.sh with its own ${1:-N} default would hijack
# DG_HEALTH and shrink the inequality's right side without failing).
DG_HEALTH_COUNT=$(grep -cE '\$\{1:-[0-9]+\}' "$DEPLOY_SCRIPT" || true)
DG_INTERVAL_COUNT=$(grep -cE '\$\{2:-[0-9]+\}' "$DEPLOY_SCRIPT" || true)
DG_CRON_COUNT=$(grep -cE '^[[:space:]]*local cron_max_attempts=[0-9]+' "$DEPLOY_SCRIPT" || true)
DG_STOP_COUNT=$(printf '%s\n' "$DG_INNGEST_UNIT" | grep -cE '^TimeoutStopSec=[0-9]+' || true)
DG_MAX_POLLS_COUNT=$(grep -cE 'MAX_POLLS=[0-9]+' "$RESTART_WORKFLOW" || true)
DG_POLL_INTERVAL_COUNT=$(grep -cE 'POLL_INTERVAL=[0-9]+' "$RESTART_WORKFLOW" || true)
DG_OK=1
DG_WHY=""
# Validate BEFORE arithmetic: bash $((v * 5)) on an empty string evaluates to
# 0 silently and the inequality would pass for the wrong reason.
for pair in "health:$DG_HEALTH" "interval:$DG_INTERVAL" "cron:$DG_CRON" "stop:$DG_STOP" "max_polls:$DG_MAX_POLLS" "poll_interval:$DG_POLL_INTERVAL"; do
  if ! [[ "${pair#*:}" =~ ^[0-9]+$ ]]; then
    DG_OK=0
    DG_WHY="non-integer extraction: ${pair%%:*}"
  fi
done
for pair in "health:$DG_HEALTH_COUNT" "interval:$DG_INTERVAL_COUNT" "cron:$DG_CRON_COUNT" "stop:$DG_STOP_COUNT" "max_polls:$DG_MAX_POLLS_COUNT" "poll_interval:$DG_POLL_INTERVAL_COUNT"; do
  if [[ "$DG_OK" -eq 1 && "${pair#*:}" -ne 1 ]]; then
    DG_OK=0
    DG_WHY="expected exactly one assignment match for ${pair%%:*} (got ${pair#*:})"
  fi
done
DG_LEFT=""
DG_RIGHT=""
if [[ "$DG_OK" -eq 1 ]]; then
  DG_LEFT=$((DG_MAX_POLLS * DG_POLL_INTERVAL))
  DG_RIGHT=$(((DG_HEALTH + DG_CRON) * (DG_INTERVAL + 5) + DG_STOP + 60))
  if [[ "$DG_LEFT" -lt "$DG_RIGHT" ]]; then
    DG_OK=0
    DG_WHY="client window ${DG_LEFT}s < server worst case ${DG_RIGHT}s"
  fi
fi
if [[ "$DG_OK" -eq 1 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: restart workflow client window (${DG_LEFT}s) covers verify worst case (${DG_RIGHT}s) — #5145 drift guard"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: client/server budget drift guard (#5145): $DG_WHY (health=$DG_HEALTH interval=$DG_INTERVAL cron=$DG_CRON stop=$DG_STOP MAX_POLLS=$DG_MAX_POLLS POLL_INTERVAL=$DG_POLL_INTERVAL left=$DG_LEFT right=$DG_RIGHT; files: ci-deploy.sh, inngest-bootstrap.sh, .github/workflows/restart-inngest-server.yml)"
fi

# #6178 quiesce-web poll drift guard (sibling of the #5145 restart guard): the
# op=quiesce-web deploy-status poll window in cutover-inngest.yml must cover the host-side
# quiesce worst case: verify_inngest_quiesced attempts × (interval + 5 per-probe curl tail)
# + TimeoutStopSec (the systemd stop the webhook fires asynchronously can consume before the
# host writes `quiesced`) + a webhook/flock/client-curl margin. Extracted BY SHAPE (not
# pinned literals) — the distinct QMAX_POLLS/QPOLL_INTERVAL names in the quiesce-web arm keep
# this grep unambiguous vs the other polls in that workflow.
TOTAL=$((TOTAL + 1))
# #7002: the cutover run body was extracted verbatim from the workflow into
# scripts/cutover-inngest.sh (the 118722-byte body deadlocked actionlint). The QMAX_POLLS /
# QPOLL_INTERVAL literals moved with it, so this guard now reads the SCRIPT — pointing it at
# the YAML would extract empty strings and fail on "non-integer extraction", which is how
# this fired on the extraction PR.
CUTOVER_WORKFLOW="$SCRIPT_DIR/../../../scripts/cutover-inngest.sh"
QDG_ATTEMPTS=$(grep -oE 'QUIESCE_PROBE_ATTEMPTS:-[0-9]+' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' || true)
QDG_INTERVAL=$(grep -oE 'QUIESCE_PROBE_INTERVAL:-[0-9]+' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' || true)
QDG_STOP=$(printf '%s\n' "$DG_INNGEST_UNIT" | grep -oE '^TimeoutStopSec=[0-9]+' | sed -n '1p' | grep -oE '[0-9]+' || true)
QDG_MAX_POLLS=$(grep -oE 'QMAX_POLLS=[0-9]+' "$CUTOVER_WORKFLOW" | sed -n '1p' | grep -oE '[0-9]+' || true)
QDG_POLL_INTERVAL=$(grep -oE 'QPOLL_INTERVAL=[0-9]+' "$CUTOVER_WORKFLOW" | sed -n '1p' | grep -oE '[0-9]+' || true)
# Exactly-one-assignment guards so a duplicate/zero match can't silently skew the inequality.
QDG_ATTEMPTS_COUNT=$(grep -cE 'QUIESCE_PROBE_ATTEMPTS:-[0-9]+' "$DEPLOY_SCRIPT" || true)
QDG_INTERVAL_COUNT=$(grep -cE 'QUIESCE_PROBE_INTERVAL:-[0-9]+' "$DEPLOY_SCRIPT" || true)
QDG_MAX_POLLS_COUNT=$(grep -cE 'QMAX_POLLS=[0-9]+' "$CUTOVER_WORKFLOW" || true)
QDG_POLL_INTERVAL_COUNT=$(grep -cE 'QPOLL_INTERVAL=[0-9]+' "$CUTOVER_WORKFLOW" || true)
QDG_STOP_COUNT=$(printf '%s\n' "$DG_INNGEST_UNIT" | grep -cE '^TimeoutStopSec=[0-9]+' || true)
# #6921 D1b: the quiesce handler now runs a bounded capture BEFORE its stop, on the same
# deploy-status clock. Extracted by shape from the ONE `timeout --kill-after=K "${QUIESCE_CAPTURE_TIMEOUT:-N}"`
# invocation: N is the bound, K the SIGKILL grace timeout adds after it (both are wall clock the
# poll must cover). The `:-N` shape must occur exactly once in ci-deploy.sh (comments included).
# #8077 review: ANCHORED on the whole `timeout --kill-after=K "${QUIESCE_CAPTURE_TIMEOUT:-N}" ` shape
# (closing brace, quote and a space after N; a space after K). An unanchored `[0-9]+` read `120s`
# as 120 and `--kill-after=1m` as 1 — a unit suffix changes the wall clock by 60x while the guard
# stayed green. With the anchors a suffix breaks the shape, extraction is empty, and the guard fails.
QDG_CAP_SHAPE='timeout --kill-after=[0-9]+ "\$\{QUIESCE_CAPTURE_TIMEOUT:-[0-9]+\}" '
QDG_CAPTURE=$(grep -oE "$QDG_CAP_SHAPE" "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE ':-[0-9]+\}' | grep -oE '[0-9]+' || true)
QDG_CAPTURE_COUNT=$(grep -cE 'QUIESCE_CAPTURE_TIMEOUT:-' "$DEPLOY_SCRIPT" || true)
QDG_KILL_AFTER=$(grep -oE "$QDG_CAP_SHAPE" "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '^timeout --kill-after=[0-9]+ ' | grep -oE '[0-9]+' || true)
# The peer fan-out runs on the SAME deploy-status clock after the verify: one
# `curl … --max-time T` per peer inside fan_out_to_peers. T is extracted by shape from that
# function's body (exactly one `--max-time <int> ` there). PEERS is hardcoded to 1: the peer list is
# SOLEUR_DEPLOY_PEERS, rendered at apply time from the web host set (web-2 is the only peer today),
# not a literal in this repo. Raise QDG_PEERS in lockstep when a third web host joins.
QDG_PEERS=1
QDG_FANOUT_BODY=$(awk '/^fan_out_to_peers\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT")
QDG_FANOUT=$(printf '%s\n' "$QDG_FANOUT_BODY" | grep -oE 'curl [^#]*--max-time [0-9]+ ' | grep -oE -- '--max-time [0-9]+ $' | grep -oE '[0-9]+' || true)
QDG_FANOUT_COUNT=$(printf '%s\n' "$QDG_FANOUT_BODY" | grep -cE -- '--max-time' || true)
QDG_OK=1
QDG_WHY=""
for pair in "attempts:$QDG_ATTEMPTS" "interval:$QDG_INTERVAL" "stop:$QDG_STOP" "qmax:$QDG_MAX_POLLS" "qint:$QDG_POLL_INTERVAL" "capture:$QDG_CAPTURE" "kill_after:$QDG_KILL_AFTER" "fanout:$QDG_FANOUT"; do
  if ! [[ "${pair#*:}" =~ ^[0-9]+$ ]]; then QDG_OK=0; QDG_WHY="non-integer extraction: ${pair%%:*}"; fi
done
for pair in "attempts:$QDG_ATTEMPTS_COUNT" "interval:$QDG_INTERVAL_COUNT" "stop:$QDG_STOP_COUNT" "qmax:$QDG_MAX_POLLS_COUNT" "qint:$QDG_POLL_INTERVAL_COUNT" "capture:$QDG_CAPTURE_COUNT" "fanout:$QDG_FANOUT_COUNT"; do
  if [[ "$QDG_OK" -eq 1 && "${pair#*:}" -ne 1 ]]; then QDG_OK=0; QDG_WHY="expected exactly one match for ${pair%%:*} (got ${pair#*:})"; fi
done
QDG_LEFT=""; QDG_RIGHT=""
if [[ "$QDG_OK" -eq 1 ]]; then
  QDG_LEFT=$((QDG_MAX_POLLS * QDG_POLL_INTERVAL))
  QDG_RIGHT=$((QDG_ATTEMPTS * (QDG_INTERVAL + 5) + QDG_STOP + QDG_CAPTURE + QDG_KILL_AFTER + QDG_PEERS * QDG_FANOUT + 60))
  if [[ "$QDG_LEFT" -lt "$QDG_RIGHT" ]]; then QDG_OK=0; QDG_WHY="quiesce-web poll window ${QDG_LEFT}s < host worst case ${QDG_RIGHT}s"; fi
fi
if [[ "$QDG_OK" -eq 1 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: op=quiesce-web poll window (${QDG_LEFT}s) covers host quiesce worst case (${QDG_RIGHT}s) — #6178 drift guard"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: quiesce-web poll drift guard (#6178): $QDG_WHY (attempts=$QDG_ATTEMPTS interval=$QDG_INTERVAL stop=$QDG_STOP capture=$QDG_CAPTURE kill_after=$QDG_KILL_AFTER fanout=${QDG_PEERS}x$QDG_FANOUT QMAX_POLLS=$QDG_MAX_POLLS QPOLL_INTERVAL=$QDG_POLL_INTERVAL; files: ci-deploy.sh, inngest-bootstrap.sh, scripts/cutover-inngest.sh)"
fi

# #8077 Guard 2 #6c (review rewrite) — PINNED PER-FILE INVENTORY of every line that can START
# inngest-server. The previous row accepted a hit when the quiesced predicate appeared anywhere in
# the 30 lines above it — a heuristic an unrelated `disabled` literal satisfied. This row enumerates
# instead and pins the per-file count, so ANY new start writer (or a moved one) reds here, naming
# its file, and the author must add the quiesce-state gate plus a behavioural row for it.
#   Inventory A: `systemctl [flags] start|restart|enable|try-restart|reload-or-restart [flags]
#                inngest-server[.service]` (a logged message quoting the verb counts too — the pin
#                is a change detector, not a writer classifier).
#   Inventory B: variable-unit forms `systemctl[_cmd] [flags] start|restart [flags] "$…` — a unit
#                list that could come to include inngest-server.
# Scope: apps/web-platform/infra, scripts, .github. Excluded: *.test.sh, *.md, comment lines,
# sudoers grants (Cmnd_Alias lines, *sudoers* files) — permissions, not writers.
# How each pinned writer is gated (and where its behavioural row lives):
#   ci-deploy.sh             restart → inngest_quiesce_state refusal (rows above); enable/start →
#                            the op=rollback re-arm, the ONE start allowed on a quiesced unit (rows above)
#   inngest-bootstrap.sh     reached only through ci-deploy's gated `deploy inngest` arm (rows above)
#   inngest-wiped-volume-verify.sh  shape gate, quiesced_refused (named row below + its own suite)
#   workspaces-cutover.sh    reconcile + dead-man shape gates (named row below + its own suite)
#   inngest-cutover-flip.sh / inngest-redis-bootstrap.sh  variable units on the DEDICATED host / redis
#   git-data-luks-reopen.sh  (#8210) `systemctl start "$_munit"` on the GIT-DATA host, where no
#                            inngest-server unit exists; and the variable is provably never it:
#                            `_munit=$(systemd-escape -p --suffix=mount "$TARGET")` with TARGET
#                            allow-listed to /mnt/git-data|/mnt/git-data-luks two lines earlier
#                            (git-data-luks-reopen.test.sh S11c pins the case). A `.mount` unit
#                            cannot be inngest-server.service. Pinned as a change detector.
QI_RE_A='systemctl([[:space:]]+-{1,2}[A-Za-z][A-Za-z-]*)*[[:space:]]+(start|restart|enable|try-restart|reload-or-restart)([[:space:]]+-{1,2}[A-Za-z][A-Za-z-]*)*[[:space:]]+inngest-server(\.service)?([^-A-Za-z0-9_.]|\.service|$)'
QI_RE_B='systemctl(_cmd)?([[:space:]]+-{1,2}[A-Za-z][A-Za-z-]*)*[[:space:]]+(start|restart)([[:space:]]+-{1,2}[A-Za-z][A-Za-z-]*)*[[:space:]]+"\$'
# shellcheck disable=SC2034  # read through qi_inventory's nameref
declare -A QI_PIN_A=(
  [apps/web-platform/infra/ci-deploy.sh]=6
  [apps/web-platform/infra/inngest-bootstrap.sh]=2
  [apps/web-platform/infra/inngest-wiped-volume-verify.sh]=1
  [apps/web-platform/infra/workspaces-cutover.sh]=2
)
# shellcheck disable=SC2034  # read through qi_inventory's nameref
declare -A QI_PIN_B=(
  [apps/web-platform/infra/inngest-cutover-flip.sh]=1
  [apps/web-platform/infra/inngest-redis-bootstrap.sh]=1
  [apps/web-platform/infra/workspaces-cutover.sh]=2
  # (#6894 inngest-luks-cutover.sh's single variable-unit resume was pinned here until the script was retired, #10112.)
  [apps/web-platform/infra/git-data-luks-reopen.sh]=1
  # #8562 cloud-init-inngest.yml — ONE variable-unit start, in soleur-inngest-provision's on_exit.
  # It restores the cutover-FSM timers the provision attempt paused. `_fsm_timers_stopped` is
  # built only from `inngest-cutover-flip.timer`, and only if it was `active`
  # before the stop. So the variable is provably never
  # inngest-server, and it never starts a timer that was not already running. Behavioural rows:
  # cloud-init-inngest-provision-unit.test.sh G2-r15 ("the failed attempt restarts the flip
  # timer") and G2-r17 (a flip timer that was inactive is not started). Pinned as a change detector.
  [apps/web-platform/infra/cloud-init-inngest.yml]=1
  # #9123 workspaces-luks-reopen.sh — the web-1 sibling of the #8210 git-data line above:
  # `systemctl start "$_munit"` where `_munit=$(systemd-escape -p --suffix=mount "$TARGET")`
  # with TARGET allow-listed to /mnt/data — a `.mount` unit is provably never
  # inngest-server.service, and web-1 carries no inngest-server unit regardless. Pinned as a
  # change detector.
  [apps/web-platform/infra/workspaces-luks-reopen.sh]=1
)
QS_REPO="$SCRIPT_DIR/../../.."
# qi_inventory <regex> <pin-array-name> <label>: sets QI_BAD (appends) and QI_SEEN (hit count).
qi_inventory() {
  local re="$1" label="$3" hits rc=0 qf
  local -n pins="$2"
  hits=$(git -C "$QS_REPO" grep -nE "$re" -- apps/web-platform/infra scripts .github 2>/dev/null) || rc=$?
  if [[ "$rc" -gt 1 ]]; then QI_BAD="${QI_BAD} [$label] git-grep-rc=$rc"; return 0; fi
  declare -A got=()
  while IFS= read -r h; do
    [[ -n "$h" ]] || continue
    qf="${h%%:*}"
    case "$qf" in *.test.sh|*.md|*sudoers*) continue ;; esac
    local text="${h#*:}"; text="${text#*:}"
    if [[ "$text" =~ ^[[:space:]]*# ]] || [[ "$text" == *Cmnd_Alias* ]]; then continue; fi
    got[$qf]=$(( ${got[$qf]:-0} + 1 ))
    QI_SEEN=$((QI_SEEN + 1))
  done <<< "$hits"
  for qf in "${!got[@]}"; do
    if [[ -z "${pins[$qf]+x}" ]]; then
      QI_BAD="${QI_BAD}"$'\n'"        [$label] $qf: ${got[$qf]} NEW start writer line(s) of inngest-server — add the inngest_quiesce_state gate (a start on a quiesced/disabled unit re-arms the web scheduler mid-cutover) plus a behavioural row proving it refuses, then pin the file here"
    elif [[ "${got[$qf]}" -ne "${pins[$qf]}" ]]; then
      QI_BAD="${QI_BAD}"$'\n'"        [$label] $qf: ${got[$qf]} start writer line(s), pinned ${pins[$qf]} — a writer was added/moved/removed: gate any new one on the quiesce state, add a behavioural row, then update the pin"
    fi
  done
  for qf in "${!pins[@]}"; do
    if [[ -z "${got[$qf]+x}" ]]; then
      QI_BAD="${QI_BAD}"$'\n'"        [$label] $qf: 0 start writer lines, pinned ${pins[$qf]} — the inventory lost a writer (renamed file? changed verb shape?); re-derive the pin"
    fi
  done
}
QI_BAD=""; QI_SEEN=0
qi_inventory "$QI_RE_A" QI_PIN_A "unit=inngest-server"
qi_inventory "$QI_RE_B" QI_PIN_B "variable-unit"
TOTAL=$((TOTAL + 1))
# 15 -> 16 at #6894: inngest-luks-cutover.sh's single variable-unit resume (see QI_PIN_B).
# 16 -> 17 at #8210: git-data-luks-reopen.sh's mount-unit start (see QI_PIN_B).
# 17 -> 18 at #8562: cloud-init-inngest.yml's FSM-timer restore (see QI_PIN_B).
# 18 -> 19 at #9123: workspaces-luks-reopen.sh's mount-unit start (see QI_PIN_B).
# 19 -> 18 at #10112: inngest-luks-cutover.sh (the 15 -> 16 line above) is retired with the cutover trio.
if [[ -z "$QI_BAD" && "$QI_SEEN" -eq 18 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: inngest-server start-writer inventory matches the per-file pins ($QI_SEEN lines across 9 files) (Guard 2 #6c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: inngest-server start-writer inventory drifted (seen=$QI_SEEN, pinned total 18):${QI_BAD:- <per-file counts match but the total does not>}"
fi
# Positive control: the inventory regex still MATCHES the flag-bearing forms it claims to cover
# (a regex that silently matched nothing would pin an empty inventory as green).
QI_CTRL_OK=1
for qi_line in 'sudo /usr/bin/systemctl restart inngest-server.service' 'systemctl --no-block start inngest-server' \
               'systemctl enable --now inngest-server.service' 'systemctl try-restart inngest-server' 'systemctl reload-or-restart inngest-server.service; x'; do
  if ! grep -qE "$QI_RE_A" <<< "$qi_line"; then QI_CTRL_OK=0; fi
done
for qi_line in 'systemctl start inngest-server-probe.service' 'systemctl stop inngest-server.service' 'systemctl is-enabled inngest-server.service'; do
  if grep -qE "$QI_RE_A" <<< "$qi_line"; then QI_CTRL_OK=0; fi
done
for qi_line in 'systemctl_cmd start "$SERVER_UNIT"' 'systemctl --no-block restart "${u}.timer"'; do
  if ! grep -qE "$QI_RE_B" <<< "$qi_line"; then QI_CTRL_OK=0; fi
done
TOTAL=$((TOTAL + 1))
if [[ "$QI_CTRL_OK" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: start-writer inventory regexes match the flag-bearing forms and reject stop/is-enabled/-probe units (positive control)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: start-writer inventory regex control — a covered form no longer matches or an excluded one does"
fi
unset qi_line QI_CTRL_OK QI_SEEN

# #8077 review task 3.5 — BYTE-IDENTICAL parity of inngest_quiesce_state() (contract §2). The
# definitions are DERIVED, not listed: every non-test apps/web-platform/infra/*.sh defining it.
# Fewer than 3 is a failure (ci-deploy.sh, inngest-inventory.sh, inngest-rearm-reminders.sh must all
# carry it), and every body — from `inngest_quiesce_state() {` to the closing `^}` — must hash equal.
QP_BAD=""; QP_N=0; QP_REF=""; QP_FILES=""
while IFS= read -r qp_path; do
  case "$qp_path" in *.test.sh) continue ;; esac
  qp_count=$(grep -cE '^inngest_quiesce_state\(\) \{$' "$qp_path" || true)
  if [[ "$qp_count" -ne 1 ]]; then QP_BAD="${QP_BAD} $(basename "$qp_path"):definitions=$qp_count"; continue; fi
  qp_body=$(awk '/^inngest_quiesce_state\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$qp_path")
  qp_sha=$(printf '%s\n' "$qp_body" | sha256sum | awk '{print $1}')
  QP_N=$((QP_N + 1)); QP_FILES="${QP_FILES} $(basename "$qp_path")"
  if [[ -z "$qp_body" || "$(printf '%s\n' "$qp_body" | tail -1)" != "}" ]]; then QP_BAD="${QP_BAD} $(basename "$qp_path"):unterminated-body"; continue; fi
  if [[ -z "$QP_REF" ]]; then QP_REF="$qp_sha"; elif [[ "$qp_sha" != "$QP_REF" ]]; then QP_BAD="${QP_BAD} $(basename "$qp_path"):body-differs(sha=${qp_sha:0:12} ref=${QP_REF:0:12})"; fi
done < <(grep -lE '^inngest_quiesce_state\(\) \{$' "$SCRIPT_DIR"/*.sh 2>/dev/null || true)
TOTAL=$((TOTAL + 1))
if [[ "$QP_N" -ge 3 && -z "$QP_BAD" ]] && [[ " $QP_FILES " == *" ci-deploy.sh "* && " $QP_FILES " == *" inngest-inventory.sh "* && " $QP_FILES " == *" inngest-rearm-reminders.sh "* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: inngest_quiesce_state() is byte-identical across $QP_N definitions:$QP_FILES (contract §2)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: inngest_quiesce_state() parity (contract §2): found $QP_N definition(s) [${QP_FILES# }], need >= 3 incl. ci-deploy.sh, inngest-inventory.sh, inngest-rearm-reminders.sh, all byte-identical:${QP_BAD:- <missing file>}"
fi
unset qp_path qp_count qp_body qp_sha QP_N QP_REF QP_FILES QP_BAD

# Contract §3 named rows: the two scripts that keep the SHAPE-ONLY guard (no marker) still carry it,
# and it still precedes their start. (Owned elsewhere; their own suites prove the behaviour — this
# pins that the start writer the inventory above counts is still behind the guard.)
QW_F="$SCRIPT_DIR/inngest-wiped-volume-verify.sh"
QW_GATE=$(grep -nE '\( "\$unit_active" == inactive \|\| "\$unit_active" == failed \) && "\$unit_enabled" == disabled' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
QW_ABORT=$(grep -nE 'abort "quiesced_refused"' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
QW_START=$(grep -nE '^[^#]*systemctl start inngest-server\.service' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
TOTAL=$((TOTAL + 1))
if [[ -n "$QW_GATE" && -n "$QW_ABORT" && -n "$QW_START" && "$QW_GATE" -lt "$QW_ABORT" && "$QW_ABORT" -lt "$QW_START" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: inngest-wiped-volume-verify.sh keeps its shape-only quiesced_refused gate ahead of its start (contract §3)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: inngest-wiped-volume-verify.sh shape-only gate (contract §3): gate_line=${QW_GATE:-<none>} abort_line=${QW_ABORT:-<none>} start_line=${QW_START:-<none>} — need gate < abort < start"
fi
QW_F="$SCRIPT_DIR/workspaces-cutover.sh"
# reconcile: an is-enabled == disabled test ahead of the plain start; dead-man: `= disabled ] || systemctl start` in the sh -c string.
QW_REC_GATE=$(grep -nE '^[^#]*"\$\(systemctl is-enabled inngest-server\.service[^)]*\)" = disabled' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
QW_REC_START=$(grep -nE '^[[:space:]]*systemctl start inngest-server\.service' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
QW_DEADMAN=$(grep -cE 'is-enabled inngest-server\.service 2>/dev/null\)\\?" = disabled \] \|\| systemctl start inngest-server\.service' "$QW_F" 2>/dev/null || true)
TOTAL=$((TOTAL + 1))
if [[ -n "$QW_REC_GATE" && -n "$QW_REC_START" && "$QW_REC_GATE" -lt "$QW_REC_START" && "$QW_DEADMAN" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: workspaces-cutover.sh keeps its shape-only disabled guards on the reconcile start and the dead-man start (contract §3)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: workspaces-cutover.sh shape-only guards (contract §3): reconcile gate_line=${QW_REC_GATE:-<none>} start_line=${QW_REC_START:-<none>} dead-man guarded starts=$QW_DEADMAN (need gate < start and exactly 1)"
fi
unset QW_F QW_GATE QW_ABORT QW_START QW_REC_GATE QW_REC_START QW_DEADMAN

echo ""
echo "--- Container memory caps (#5417 AC3) ---"

# Both docker-run blocks (canary --restart no, prod --restart unless-stopped)
# must carry --memory + --memory-swap + --init so a heavy-cron memory spike
# becomes a deterministic cgroup-OOM of the container instead of an arbitrary
# HOST-OOM victim. Source-grep gate (the AC3 verification shape): mutating any
# flag out of ci-deploy.sh fails this. Counts assert BOTH sites are covered.
TOTAL=$((TOTAL + 1))
MEM_FLAG_COUNT=$(grep -cE -- '--memory "\$(PROD|CANARY)_MEMORY_CAP"' "$DEPLOY_SCRIPT" || true)
SWAP_FLAG_COUNT=$(grep -cE -- '--memory-swap "\$(PROD|CANARY)_MEMORY_CAP"' "$DEPLOY_SCRIPT" || true)
INIT_FLAG_COUNT=$(grep -cE -- '^[[:space:]]+--init \\' "$DEPLOY_SCRIPT" || true)
# Both docker runs pass a COMPOSED NODE_OPTIONS carrying our heap cap (the #5417 append-to-a-
# Doppler-value lever is retired under #8609: the overlay refuses any prd NODE_* but NODE_ENV).
# Assert both call-sites use the composed var AND that each composed var sets the heap cap.
NODE_OPT_COUNT=$(grep -cE -- '-e NODE_OPTIONS="\$(PROD|CANARY)_NODE_OPTIONS"' "$DEPLOY_SCRIPT" || true)
NODE_OPT_COMPOSE_COUNT=$(grep -cE -- '^[[:space:]]+(PROD|CANARY)_NODE_OPTIONS=.*--max-old-space-size=\$(PROD|CANARY)_NODE_MAX_OLD_SPACE_MB' "$DEPLOY_SCRIPT" || true)
CAP_CONST_COUNT=$(grep -cE '^readonly (PROD_MEMORY_CAP|CANARY_MEMORY_CAP|PROD_NODE_MAX_OLD_SPACE_MB|CANARY_NODE_MAX_OLD_SPACE_MB)=' "$DEPLOY_SCRIPT" || true)
if [[ "$MEM_FLAG_COUNT" -eq 2 && "$SWAP_FLAG_COUNT" -eq 2 && "$INIT_FLAG_COUNT" -eq 2 \
   && "$NODE_OPT_COUNT" -eq 2 && "$NODE_OPT_COMPOSE_COUNT" -eq 2 && "$CAP_CONST_COUNT" -eq 4 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: prod+canary docker run carry --memory/--memory-swap/--init from named caps; both set --max-old-space-size below the cap (#5417 AC1/AC3)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: memory-cap source gate (mem=$MEM_FLAG_COUNT/2 swap=$SWAP_FLAG_COUNT/2 init=$INIT_FLAG_COUNT/2 node_opt=$NODE_OPT_COUNT/2 compose=$NODE_OPT_COMPOSE_COUNT/2 consts=$CAP_CONST_COUNT/4; file: ci-deploy.sh)"
fi

echo ""
echo "--- #5547 Gap 1: existing-host deploy stages the durable Redis assets ---"
# The existing-host deploy path runs inngest-bootstrap.sh DIRECTLY on the host
# (the Alpine extract container has no systemctl), bypassing the OCI image
# ENTRYPOINT that stages /tmp/inngest-redis.* on the fresh-host cloud-init path.
# So ci-deploy.sh's `case "inngest")` MUST docker-cp the three Redis assets to
# the /tmp staging path itself, or inngest-bootstrap.sh's Redis-install guard
# (`[[ -f /tmp/inngest-redis.conf && ... ]]`) is always false → Redis never
# installed → the durable ExecStart crash-loops (#5547 Gap 1).
# Per-asset line-start greps (NOT a `grep -c >= 3`, which a WHY-comment naming
# inngest-redis would inflate — AC1).
TOTAL=$((TOTAL + 1))
G1_CONF=$(grep -cE '^[[:space:]]*docker cp .*inngest-redis\.conf' "$DEPLOY_SCRIPT" || true)
G1_SERVICE=$(grep -cE '^[[:space:]]*docker cp .*inngest-redis\.service' "$DEPLOY_SCRIPT" || true)
G1_BOOTSTRAP=$(grep -cE '^[[:space:]]*docker cp .*inngest-redis-bootstrap\.sh' "$DEPLOY_SCRIPT" || true)
if [[ "$G1_CONF" -ge 1 && "$G1_SERVICE" -ge 1 && "$G1_BOOTSTRAP" -ge 1 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: ci-deploy.sh stages inngest-redis.{conf,service} + inngest-redis-bootstrap.sh to /tmp (#5547 Gap 1 / AC1)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: ci-deploy.sh must docker cp all three Redis assets in case inngest (conf=$G1_CONF service=$G1_SERVICE bootstrap=$G1_BOOTSTRAP; file: ci-deploy.sh / #5547 AC1)"
fi

echo ""
echo "--- #5547 Gap 3: verify_inngest_health degraded advisory + success_degraded_durability ---"
# Source-scoped (runtime-driving the deploy path is out of scope per the #4652
# AC3 wiring comment above). AC5 — verify_inngest_health emits a degraded
# ADVISORY (NOT return 1) via `logger -t "$LOG_TAG"` when the ExecStart lacks the
# durable sentinel (the SQLite-only fail-safe), while the durable FAIL branch
# (inngest-redis not active) still `return 1`. #5560: the "--redis-uri absent" FAIL
# branch was REMOVED — the postgres/redis URIs are env-delivered now, so the only
# durable-failure signal on argv is the sentinel + the redis-service-active check.
VIH_FN=$(awk '/^verify_inngest_health\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")
VIH_ADVISORY=$(printf '%s\n' "$VIH_FN" | grep -cE 'logger -t "\$LOG_TAG" "INNGEST_DURABLE: advisory' || true)
VIH_FAIL_NOT_ACTIVE=$(printf '%s\n' "$VIH_FN" | grep -cE 'INNGEST_DURABLE: FAIL .*not active' || true)
VIH_SENTINEL=$(printf '%s\n' "$VIH_FN" | grep -cF -- '--postgres-max-open-conns' || true)
# Negative: the removed --redis-uri-absent FAIL branch must NOT reappear (it would
# be dead code — redis-uri is never on argv after #5560).
VIH_FAIL_NO_REDIS=$(printf '%s\n' "$VIH_FN" | grep -cE 'INNGEST_DURABLE: FAIL .*--redis-uri absent' || true)
TOTAL=$((TOTAL + 1))
if [[ "$VIH_ADVISORY" -ge 1 && "$VIH_FAIL_NOT_ACTIVE" -ge 1 && "$VIH_SENTINEL" -ge 1 && "$VIH_FAIL_NO_REDIS" -eq 0 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: verify_inngest_health emits degraded advisory + redis-not-active FAIL, keys on --postgres-max-open-conns sentinel, no dead --redis-uri-absent branch (#5547 AC5 / #5560)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: AC5 (advisory=$VIH_ADVISORY fail_not_active=$VIH_FAIL_NOT_ACTIVE sentinel=$VIH_SENTINEL dead_redis_branch=$VIH_FAIL_NO_REDIS; verify_inngest_health in ci-deploy.sh)"
fi

# AC5b — on a 0-exit bootstrap that left inngest on the SQLite-only ExecStart,
# the case "inngest") block writes final_write_state 0 "success_degraded_durability"
# (NOT plain "success") so /hooks/deploy-status .reason distinguishes a degraded
# deploy from a healthy durable one. Detection re-derives from the WRITTEN
# ExecStart via a case-local `inngest_exec_start=` (verify_inngest_health uses a
# `local exec_start=`, so this name is unique to the deploy arm).
G3_REASON=$(grep -cE 'final_write_state 0 "success_degraded_durability"' "$DEPLOY_SCRIPT" || true)
G3_DETECT=$(grep -cE 'inngest_exec_start=' "$DEPLOY_SCRIPT" || true)
TOTAL=$((TOTAL + 1))
if [[ "$G3_REASON" -ge 1 && "$G3_DETECT" -ge 1 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: case inngest writes success_degraded_durability on a degraded 0-exit deploy (#5547 AC5b)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: AC5b (degraded_reason=$G3_REASON detect=$G3_DETECT; file: ci-deploy.sh)"
fi

echo ""
echo "--- Cron drain (#5669 / ADR-078) ---"

# This section drives real (mocked) deploys whose runners return non-zero on the
# negative paths (L2) and uses grep|head extractions that SIGPIPE under
# `set -o pipefail`; turn errexit/pipefail off for the section (each test below
# reports PASS/FAIL explicitly, so errexit adds no safety here).
set +e +o pipefail

# T6 (AC4c memory-dwell): inside the swap success branch the canary is
# stopped+removed BEFORE the `while cron_in_flight` drain loop, so the up-to-70min
# drain wait does not hold the 1536m canary resident on the 8GB host. Source-order
# assertion scoped to the swap block (the stale-canary cleanup in the canary-start
# block far above is a false match otherwise).
TOTAL=$((TOTAL + 1))
# `f &&` guards the exit rule so the same literal in the top-of-file comment does
# not terminate awk before the swap section begins.
SWAP_BLOCK=$(awk '/SUCCESS: swap canary to production/{f=1} f{print} f && /docker stop --time=12 soleur-web-platform/{exit}' "$DEPLOY_SCRIPT")
T6_CANARY=$(printf '%s\n' "$SWAP_BLOCK" | grep -nE 'docker stop soleur-web-platform-canary' | sed -n '1p' | cut -d: -f1)
T6_DRAIN=$(printf '%s\n' "$SWAP_BLOCK" | grep -nE 'while cron_in_flight' | sed -n '1p' | cut -d: -f1)
if [[ -n "$T6_CANARY" && -n "$T6_DRAIN" && "$T6_CANARY" -lt "$T6_DRAIN" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T6 canary torn down before the drain loop in the swap branch (memory-dwell fix)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T6 canary-before-drain ordering (canary=$T6_CANARY drain=$T6_DRAIN; file: ci-deploy.sh)"
fi

# T7 (AC4d probe own timeout): cron_in_flight wraps the pool-agnostic detection
# probe in its own `timeout "${CRON_DRAIN_PROBE_TIMEOUT}"` so a hung docker exec
# cannot extend the drain past the wall-clock (G5).
TOTAL=$((TOTAL + 1))
T7_FN=$(awk '/^cron_in_flight\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT")
if printf '%s' "$T7_FN" | grep -cF 'timeout "${CRON_DRAIN_PROBE_TIMEOUT}"' >/dev/null \
   && printf '%s' "$T7_FN" | grep -cF 'pgrep -f "claude"' >/dev/null; then
  PASS=$((PASS + 1))
  echo "  PASS: T7 cron_in_flight is pool-agnostic (pgrep -f claude) with its own probe timeout"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T7 cron_in_flight probe shape (file: ci-deploy.sh)"
fi

# T9 (AC1): CRON_DRAIN_TIMEOUT default ≥ MAX per-function maxTurnDurationMs, so
# the longest cron (cron-growth-audit, 70min) survives the drain rather than being
# killed by the timeout. Re-derives the max from the actual function source — a
# future cron raising its ceiling above the drain default fails this gate.
TOTAL=$((TOTAL + 1))
FN_DIR="$(dirname "$DEPLOY_SCRIPT")/../server/inngest/functions"
T9_MAX_MIN=$(grep -rhoE 'MAX_TURN_DURATION_MS = [0-9]+ \* 60 \* 1000' "$FN_DIR" 2>/dev/null \
  | grep -oE '= [0-9]+ \*' | grep -oE '[0-9]+' | sort -n | tail -1)
T9_DRAIN_DEFAULT=$(grep -oE 'CRON_DRAIN_TIMEOUT:-[0-9]+' "$DEPLOY_SCRIPT" | grep -oE '[0-9]+$')
if [[ -n "$T9_MAX_MIN" && -n "$T9_DRAIN_DEFAULT" && "$T9_DRAIN_DEFAULT" -ge $(( T9_MAX_MIN * 60 )) ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T9 CRON_DRAIN_TIMEOUT default ${T9_DRAIN_DEFAULT}s ≥ max per-function ceiling ${T9_MAX_MIN}min ($(( T9_MAX_MIN * 60 ))s)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T9 drain default ${T9_DRAIN_DEFAULT}s < max ceiling ${T9_MAX_MIN}min (raise CRON_DRAIN_TIMEOUT)"
fi

# T-PARITY (#5669 cross-language drift guard): the lease basename is replicated in
# bash (ci-deploy.sh CRON_DEPLOY_LEASE_FILE default path) AND TypeScript
# (_cron-shared.ts DEPLOY_LEASE_BASENAME). The host writes the file and the
# container substrate reads it; a silent divergence reopens the start-race while
# both sides' own tests stay green. Assert they agree.
TOTAL=$((TOTAL + 1))
PARITY_SHARED="$(dirname "$DEPLOY_SCRIPT")/../server/inngest/functions/_cron-shared.ts"
BASH_LEASE_BASENAME=$(grep -oE 'CRON_DEPLOY_LEASE_FILE:-[^}]+' "$DEPLOY_SCRIPT" | sed -E 's#.*/##')
TS_LEASE_BASENAME=$(grep -oE 'DEPLOY_LEASE_BASENAME = "[^"]+"' "$PARITY_SHARED" | sed -E 's/.*"([^"]+)"/\1/')
if [[ -n "$BASH_LEASE_BASENAME" && "$BASH_LEASE_BASENAME" == "$TS_LEASE_BASENAME" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T-PARITY lease basename agrees across bash + TS ('$BASH_LEASE_BASENAME')"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T-PARITY lease basename drift (ci-deploy.sh='$BASH_LEASE_BASENAME' vs _cron-shared.ts='$TS_LEASE_BASENAME')"
fi

# T-WALLCLOCK (pattern review): the wrapper / IN_FLIGHT_CEILING_S wall-clock must
# stay >= CRON_DRAIN_TIMEOUT + overhead, else the wrapper SIGKILLs ci-deploy.sh
# mid-drain (killing the very cron the drain protects). T9 ties CRON_DRAIN_TIMEOUT
# UP to the cron ceiling; this ties it UNDER the wall-clock — so a future ceiling
# raise that lifts the drain default can't silently exceed the wrapper budget while
# T6/T9/wrapper-Test-6 all stay green.
TOTAL=$((TOTAL + 1))
WC_YML="$(dirname "$DEPLOY_SCRIPT")/../../../.github/workflows/web-platform-release.yml"
WC_CEILING=$(grep -oE 'IN_FLIGHT_CEILING_S:[[:space:]]*[0-9]+' "$WC_YML" 2>/dev/null | grep -oE '[0-9]+$' | sed -n '1p')
WC_DRAIN=$(grep -oE 'CRON_DRAIN_TIMEOUT:-[0-9]+' "$DEPLOY_SCRIPT" | grep -oE '[0-9]+$')
WC_MARGIN=300
if [[ -n "$WC_CEILING" && -n "$WC_DRAIN" && $(( WC_CEILING - WC_DRAIN )) -ge "$WC_MARGIN" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T-WALLCLOCK IN_FLIGHT_CEILING_S ${WC_CEILING}s − CRON_DRAIN_TIMEOUT ${WC_DRAIN}s ≥ ${WC_MARGIN}s overhead"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T-WALLCLOCK wall-clock ${WC_CEILING}s − drain ${WC_DRAIN}s < ${WC_MARGIN}s margin (wrapper would SIGKILL mid-drain)"
fi

# T-LEASE-ORDER (test-design review): the lease MUST be written BEFORE the drain
# loop and the prod stop — that ordering is what closes the start-race (a new run
# launching claude into the about-to-die container while the loop drains). Source
# order: lease write < `while cron_in_flight` < `docker stop --time=12`.
TOTAL=$((TOTAL + 1))
LO_BLOCK=$(awk '/SUCCESS: swap canary to production/{f=1} f{print} f && /docker stop --time=12 soleur-web-platform/{exit}' "$DEPLOY_SCRIPT")
LO_LEASE=$(printf '%s\n' "$LO_BLOCK" | grep -nE ': > "\$CRON_DEPLOY_LEASE_FILE"' | sed -n '1p' | cut -d: -f1)
LO_DRAIN=$(printf '%s\n' "$LO_BLOCK" | grep -nE 'while cron_in_flight' | sed -n '1p' | cut -d: -f1)
if [[ -n "$LO_LEASE" && -n "$LO_DRAIN" && "$LO_LEASE" -lt "$LO_DRAIN" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T-LEASE-ORDER lease written (L$LO_LEASE) before drain loop (L$LO_DRAIN) — start-race closed"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T-LEASE-ORDER lease-write/drain ordering (lease=$LO_LEASE drain=$LO_DRAIN)"
fi

# T1 (AC1): with a cron in flight for N polls then gone, the drain loops until the
# probe goes false (counter drains to 0), does NOT time out, and clears the lease
# on success.
TOTAL=$((TOTAL + 1))
DTMP=$(mktemp -d)
echo 3 > "$DTMP/inflight"
export CRON_DEPLOY_LEASE_FILE="$DTMP/lease" CRON_DRAIN_STATE_FILE="$DTMP/state.json" \
  MOCK_CRON_INFLIGHT_FILE="$DTMP/inflight" CRON_DRAIN_POLL=0
T1_OUT=$(run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && T1_RC=0 || T1_RC=$?
unset CRON_DEPLOY_LEASE_FILE CRON_DRAIN_STATE_FILE MOCK_CRON_INFLIGHT_FILE CRON_DRAIN_POLL
T1_TIMED=$(jq -r '.cron_drain_timed_out' "$DTMP/state.json" 2>/dev/null || echo "MISSING")
T1_LEFT=$(cat "$DTMP/inflight" 2>/dev/null || echo "MISSING")
T1_LEASE=$([[ -f "$DTMP/lease" ]] && echo yes || echo no)
if [[ "$T1_RC" -eq 0 && "$T1_TIMED" == "false" && "$T1_LEFT" == "0" && "$T1_LEASE" == "no" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T1 drain waited for in-flight cron (counter→0), no timeout, lease cleared on success"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T1 (rc=$T1_RC timed_out=$T1_TIMED inflight_left=$T1_LEFT lease_present=$T1_LEASE)"
fi
rm -rf "$DTMP"

# T3 (AC3 no-cron fast path): no claude in flight → zero-wait drain, immediate
# stop, no timeout, lease cleared.
TOTAL=$((TOTAL + 1))
DTMP=$(mktemp -d)
export CRON_DEPLOY_LEASE_FILE="$DTMP/lease" CRON_DRAIN_STATE_FILE="$DTMP/state.json" CRON_DRAIN_POLL=0
T3_OUT=$(run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && T3_RC=0 || T3_RC=$?
unset CRON_DEPLOY_LEASE_FILE CRON_DRAIN_STATE_FILE CRON_DRAIN_POLL
T3_TIMED=$(jq -r '.cron_drain_timed_out' "$DTMP/state.json" 2>/dev/null || echo "MISSING")
T3_WAIT=$(jq -r '.cron_drain_wait_secs' "$DTMP/state.json" 2>/dev/null || echo "MISSING")
# `^[0-9]+$` already excludes the never-reached -1 sentinel (no minus sign); the
# `-le 2` upper bound pins the no-cron FAST path (a single false probe, 0–1s of
# wall-clock tick) and excludes any real multi-second drain — without asserting a
# brittle exact 0 (the single docker-exec probe can cross a 1s boundary).
if [[ "$T3_RC" -eq 0 && "$T3_TIMED" == "false" && "$T3_WAIT" =~ ^[0-9]+$ && "$T3_WAIT" -le 2 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T3 no-cron deploy: zero-wait drain (${T3_WAIT}s), no timeout"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T3 (rc=$T3_RC timed_out=$T3_TIMED wait=$T3_WAIT)"
fi
rm -rf "$DTMP"

# T2 (AC2 bounded, not infinite): a cron that never finishes is killed once the
# drain passes CRON_DRAIN_TIMEOUT — the state records cron_drain_timed_out=true and
# the deploy still proceeds (a drain timeout must NOT fail the deploy under set -e).
TOTAL=$((TOTAL + 1))
DTMP=$(mktemp -d)
echo 99 > "$DTMP/inflight"
export CRON_DEPLOY_LEASE_FILE="$DTMP/lease" CRON_DRAIN_STATE_FILE="$DTMP/state.json" \
  MOCK_CRON_INFLIGHT_FILE="$DTMP/inflight" CRON_DRAIN_TIMEOUT=0 CRON_DRAIN_POLL=0
T2_OUT=$(run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && T2_RC=0 || T2_RC=$?
unset CRON_DEPLOY_LEASE_FILE CRON_DRAIN_STATE_FILE MOCK_CRON_INFLIGHT_FILE CRON_DRAIN_TIMEOUT CRON_DRAIN_POLL
T2_TIMED=$(jq -r '.cron_drain_timed_out' "$DTMP/state.json" 2>/dev/null || echo "MISSING")
if [[ "$T2_RC" -eq 0 && "$T2_TIMED" == "true" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T2 drain timeout sets cron_drain_timed_out=true and does not fail the deploy"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T2 (rc=$T2_RC timed_out=$T2_TIMED)"
fi
rm -rf "$DTMP"

# L2 (lease lifecycle): on a FAILED swap (new prod run fails), the lease is NOT
# cleared — it is left for the substrate's TTL fail-open backstop (CTO guardrail
# 2). Proves the lease was written (exists) and that clear is gated on swap
# success (T1 proves the success-clear).
TOTAL=$((TOTAL + 1))
DTMP=$(mktemp -d)
export CRON_DEPLOY_LEASE_FILE="$DTMP/lease" CRON_DRAIN_STATE_FILE="$DTMP/state.json" \
  CRON_DRAIN_POLL=0 MOCK_DOCKER_RUN_FAIL_PROD=1
L2_OUT=$(run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && L2_RC=0 || L2_RC=$?
unset CRON_DEPLOY_LEASE_FILE CRON_DRAIN_STATE_FILE CRON_DRAIN_POLL MOCK_DOCKER_RUN_FAIL_PROD
L2_LEASE=$([[ -f "$DTMP/lease" ]] && echo yes || echo no)
if [[ "$L2_RC" -ne 0 && "$L2_LEASE" == "yes" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: L2 lease written + retained on swap failure (TTL backstop, not cleared)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: L2 (rc=$L2_RC lease_present=$L2_LEASE; expected nonzero rc + lease retained)"
fi
rm -rf "$DTMP"

# --- #8036 1c: §1A (#6090) and #6400 AC1/AC2/AC14/AC4 are DELETED, not moved -----------------
# What stood here: four rows driving the host-side GHCR credential recovery machinery — §1A's
# "a stale baked token's login failed, so re-fetch from Doppler and retry the login", and #6400's
# pull-site sibling "the credential logs in but cannot pull, so re-fetch, relogin and retry the
# pull exactly once". Every one of them is gone with the code: there is no `docker login ghcr.io`,
# no `refetch_ghcr_and_relogin`, and no auth-denied leg in the pull helper.
#
# They are DELETED rather than re-pointed at zot, and the distinction matters. The #6525 transient
# rows WERE re-pointed, because the retry LOOP is registry-neutral and survives on the zot arm.
# These four are not: their subject is re-fetching a GHCR READ CREDENTIAL from Doppler, which has
# no zot equivalent (the zot gate reads its own cred once and degrades loudly if it cannot).
# Re-pointing them would have produced rows that pass while asserting nothing.
#
# AC4 ("recovery is GHCR-cred-scoped — does NOT fire on the zot leg") is worth naming separately:
# it asserted that a zot pull failure falls through to a GHCR fallback pull. That is the deleted
# branch itself, so the row's PASS condition is now a statement that the retirement did NOT
# happen. Its surviving half — a zot miss must not trigger a credential recovery — is subsumed by
# T-1c-6 and T-1c-13, which assert zero ghcr.io pulls on both arms.
#
# The residual-zero guard for all of this is T-1c-1; the token-hygiene property AC6 asserted is
# re-pointed onto the surviving zot login below.


echo ""
echo "--- FR-C1: the zot-pull-failure log line carries a bounded, single-line stderr tail ---"
# The zot arm captured $perr and then threw it away: it logged only the bare
# `IMAGE_PULL: zot pull failed for <ref> — falling back to GHCR`, so the one operator-visible
# record of WHY zot missed said nothing. On 2026-07-29 (v0.244.1) that silence is what sent the
# diagnosis at the tunnel instead of the registry. The GHCR arm already routes $perr through
# pull_failure_event's `tail -c 400`; this asserts the zot arm does the same.
#
# The fixture is deliberately MULTI-LINE and OVER-LONG because those are the two properties
# under test, and neither is reachable with a short single-line stderr:
#   - collapse: journald records are newline-delimited and Vector parses per line, so an
#     UNCOLLAPSED tail splits the record — MID/TAIL would land on a different line than the
#     marker. Requiring all three on ONE line is what discriminates collapse from no-collapse.
#   - bound: HEAD sits >400 bytes from the end, so `tail -c 400` must drop it.
# The HEAD assertion is a negative and would pass vacuously against today's no-reason code —
# it is only meaningful BECAUSE the MID/TAIL assertion proves content is present at all. Read
# the three together; individually the third proves nothing.
TFRC1=$(mktemp -d)
export MOCK_ZOT_CONFIGURED=1 MOCK_ZOT_PULL_FAIL=1
export MOCK_ZOT_PULL_FAIL_STDERR="ZOTSENTINELHEAD $(printf 'x%.0s' $(seq 1 500))
ZOTSENTINELMID failed to resolve reference
ZOTSENTINELTAIL manifest unknown"
export MOCK_LOGGER_CAPTURE_FILE="$TFRC1/logger.txt"; : > "$MOCK_LOGGER_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 || true
TOTAL=$((TOTAL + 1))
_frc1_marker='IMAGE_PULL: zot pull failed for'
_frc1_hits=$(grep -cF "$_frc1_marker" "$MOCK_LOGGER_CAPTURE_FILE" || true)
_frc1_line=$(grep -F "$_frc1_marker" "$MOCK_LOGGER_CAPTURE_FILE" | sed -n '1p')
if [[ "$_frc1_hits" == "1" ]] \
   && [[ "$_frc1_line" == *"ZOTSENTINELMID"* ]] \
   && [[ "$_frc1_line" == *"ZOTSENTINELTAIL"* ]] \
   && [[ "$_frc1_line" != *"ZOTSENTINELHEAD"* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: zot-arm log carries reason=<bounded, newline-collapsed stderr tail> on ONE line"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: FR-C1 — marker lines=$_frc1_hits (want 1); the marker line must contain"
  echo "        ZOTSENTINELMID + ZOTSENTINELTAIL (collapse) and NOT ZOTSENTINELHEAD (400-byte bound)"
  echo "        journald capture:"; sed 's/^/          /' "$MOCK_LOGGER_CAPTURE_FILE"
fi
unset MOCK_ZOT_CONFIGURED MOCK_ZOT_PULL_FAIL MOCK_ZOT_PULL_FAIL_STDERR MOCK_LOGGER_CAPTURE_FILE
rm -rf "$TFRC1"

echo ""
echo "--- #6512 local-cache reload tier (the registry fails → reuse the RUNNING image) ---"
# The item-4 seccomp redeploy targets v<running_version> — the image the container is
# ALREADY running (cosign-verified at its original deploy, immutable @sha256, always in the
# host's local docker store). When the registry fails to serve that already-present image
# (zot GC'd the several-releases-old tag from its 5-v* keep-set), the reload must NOT die
# image_pull_failed — it reuses the running container's image ID.
#
# #8036 1c RE-POINTED THESE ROWS FROM GHCR TO ZOT, and the tier got MORE load-bearing, not less:
# it is now the ONLY tier between a zot miss and image_pull_failed. The phrase "both registries
# fail" was this block's premise and is no longer a reachable state — there is one registry. The
# TIER ITSELF IS UNEDITED by that change; only the fixtures that drive it to its entry condition
# moved, which is why these rows are re-pointed rather than rewritten.
# Extracts the local-cache event's level from the captured Sentry payload stream via jq -s.
_lc_level() { jq -rs '.[] | select(.tags.registry=="local-cache") | .level' "$1" 2>/dev/null; }

# (a) the registry misses (zot pull fails) + web + immutable semver + running image present →
#     RESCUED: registry=local-cache level=warning + cosign_reused_local_reload, deploy proceeds.
T6512=$(mktemp -d)
export MOCK_ZOT_PULL_FAIL=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
export MOCK_RUNNING_IMAGE_TAG="v9.9.9"   # the running image IS the deploy version → same-version reload
export MOCK_SENTRY_CAPTURE_FILE="$T6512/a.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/a.state"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && A_RC=0 || A_RC=$?
read_state_reason_and_exit "$CI_DEPLOY_STATE" A_REASON A_EXIT
TOTAL=$((TOTAL + 1))
if [[ "$A_RC" -eq 0 ]] && [[ "$A_REASON" != "image_pull_failed" ]] \
   && grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE" \
   && [[ "$(_lc_level "$MOCK_SENTRY_CAPTURE_FILE")" == "warning" ]] \
   && grep -q 'reused_local_reload' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: both-fail + running image present → reused local image (rc=$A_RC), local-cache level=warning, cosign_reused_local_reload"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(a) rc=$A_RC reason=$A_REASON level=$(_lc_level "$MOCK_SENTRY_CAPTURE_FILE")"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_FAIL MOCK_RUNNING_IMAGE_ID MOCK_RUNNING_IMAGE_TAG MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE
rm -rf "$T6512"

# (b) #6512's ZOT-SERVED topology: zot ACTIVE + zot pull fails + GHCR deny (both fail via the
#     ZOT_ACTIVE both-failed exit) → still rescued via the running image ID (IMAGE stays the
#     ghcr ref, un-reassigned; a tier keyed on ${IMAGE}:${TAG} would MISS). Proves BOTH
#     both-failed exits rescue (P2-5), not only the zot-dark one.
T6512=$(mktemp -d)
export MOCK_ZOT_CONFIGURED=1 MOCK_ZOT_PULL_FAIL=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
export MOCK_RUNNING_IMAGE_TAG="v9.9.9"   # same-version reload
export MOCK_SENTRY_CAPTURE_FILE="$T6512/b.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/b.state"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && B_RC=0 || B_RC=$?
read_state_reason_and_exit "$CI_DEPLOY_STATE" B_REASON B_EXIT
TOTAL=$((TOTAL + 1))
# The rescue fires on the ZOT_ACTIVE both-failed exit and the deploy then proceeds past the pull
# (observed terminal reason `ok` — a full successful reload from the running image). Assert the two
# discriminating invariants rather than an exact rc: (1) the local-cache event fired — a zot-dark-ONLY
# tier would MISS the ZOT_ACTIVE exit → no event → RED (this is the P2-5 both-exits discriminator);
# (2) the reason is a POST-PULL reason (neither the hard-fail `image_pull_failed` nor an early
# validation exit like `image_mismatch`) — a positive control proving the run genuinely traversed the
# ZOT_ACTIVE both-failed exit and the tier rescued it, not that it bailed earlier.
if [[ "$B_REASON" != "image_pull_failed" ]] && [[ "$B_REASON" != "image_mismatch" ]] \
   && grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: zot-served topology (ZOT_ACTIVE both-fail) → rescued via running image ID (post-pull reason: $B_REASON)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(b) rc=$B_RC reason=$B_REASON (expected local-cache event + reason != image_pull_failed)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_CONFIGURED MOCK_ZOT_PULL_FAIL MOCK_ZOT_PULL_FAIL MOCK_RUNNING_IMAGE_ID MOCK_RUNNING_IMAGE_TAG MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE
rm -rf "$T6512"

# (e) NEW-VERSION deploy with both registries down: the running container is an OLDER version
#     (tagged v9.9.8) than the deploy TAG (v9.9.9). The tier MUST NOT fire — reusing the running
#     image would silently serve stale bits and report the new release as "deployed" (a version
#     rollback masked as success). Falls through to the existing hard image_pull_failed.
T6512=$(mktemp -d)
export MOCK_ZOT_PULL_FAIL=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
export MOCK_RUNNING_IMAGE_TAG="v9.9.8"   # running image is an OLDER version than the deploy TAG
export MOCK_SENTRY_CAPTURE_FILE="$T6512/e.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/e.state"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && E_RC=0 || E_RC=$?
read_state_reason_and_exit "$CI_DEPLOY_STATE" E_REASON E_EXIT
TOTAL=$((TOTAL + 1))
if [[ "$E_RC" -ne 0 ]] && [[ "$E_REASON" == "image_pull_failed" ]] \
   && ! grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: new-version deploy (running image is an older version) → tier does NOT fire, hard image_pull_failed (no stale-bits rollback)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(e) rc=$E_RC reason=$E_REASON — tier fired on a NEW-version deploy (stale-bits rollback risk)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_FAIL MOCK_RUNNING_IMAGE_ID MOCK_RUNNING_IMAGE_TAG MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE
rm -rf "$T6512"

# (c) both fail + running image ABSENT (MOCK_RUNNING_IMAGE_ID unset) → unchanged hard
#     image_pull_failed, NO local-cache event (the tier's presence-probe gates it out).
T6512=$(mktemp -d)
export MOCK_ZOT_PULL_FAIL=1
export MOCK_SENTRY_CAPTURE_FILE="$T6512/c.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/c.state"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && C_RC=0 || C_RC=$?
read_state_reason_and_exit "$CI_DEPLOY_STATE" C_REASON C_EXIT
TOTAL=$((TOTAL + 1))
if [[ "$C_RC" -ne 0 ]] && [[ "$C_REASON" == "image_pull_failed" ]] \
   && ! grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: running image absent → hard image_pull_failed (unchanged), no local-cache event"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(c) rc=$C_RC reason=$C_REASON (expected nonzero + image_pull_failed + no local-cache)"
fi
unset MOCK_ZOT_PULL_FAIL MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE
rm -rf "$T6512"

# (c2) non-web (inngest) both-fail with EVERY other tier precondition satisfiable (running image
#      present + same-version tag + immutable semver) → ONLY the image_kind==web guard prevents the
#      rescue. Uses the exact allowlisted inngest ref so the run REACHES the pull (a wrong ref exits
#      early at image_mismatch, which would make the "no local-cache event" assertion vacuous —
#      passing because the tier was never reached, not because the web guard gated it out). The
#      reason==image_pull_failed positive control proves the pull was reached; removing the web
#      guard from source would then fire the tier → local-cache event → RED.
T6512=$(mktemp -d)
export MOCK_ZOT_PULL_FAIL=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
export MOCK_RUNNING_IMAGE_TAG="v9.9.9"   # same-version tag present, so ONLY the web guard gates the tier out
export MOCK_SENTRY_CAPTURE_FILE="$T6512/c2.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/c2.state"
export MOCK_SYSTEMCTL_ENABLED_STATE=enabled   # #8077 D3: not quiesced, so the arm reaches the pull
run_deploy "deploy inngest ghcr.io/jikig-ai/soleur-inngest-bootstrap v9.9.9" >/dev/null 2>&1 || true
read_state_reason_and_exit "$CI_DEPLOY_STATE" C2_REASON C2_EXIT
TOTAL=$((TOTAL + 1))
if [[ "$C2_REASON" == "image_pull_failed" ]] \
   && ! grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: inngest (non-web) both-fail reached the pull (reason=$C2_REASON) → tier does NOT fire (web-only guard), no local-cache event"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(c2) reason=$C2_REASON — expected image_pull_failed (reached the pull) + no local-cache event; a non-image_pull_failed reason means the run exited early and the assertion is vacuous"
fi
unset MOCK_ZOT_PULL_FAIL MOCK_RUNNING_IMAGE_ID MOCK_RUNNING_IMAGE_TAG MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE MOCK_SYSTEMCTL_ENABLED_STATE
rm -rf "$T6512"

# (d) zot SERVES the image → the pull succeeds; the local-cache tier is never reached even
#     with a running image present. No local-cache event.
T6512=$(mktemp -d)
export MOCK_ZOT_CONFIGURED=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
export MOCK_SENTRY_CAPTURE_FILE="$T6512/d.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && D_RC=0 || D_RC=$?
TOTAL=$((TOTAL + 1))
if [[ "$D_RC" -eq 0 ]] && ! grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: zot serves → tier never reached, no local-cache event (rc=$D_RC)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(d) rc=$D_RC (expected 0 + no local-cache event)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_CONFIGURED MOCK_RUNNING_IMAGE_ID MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6512"

echo "--- #6400 AC3/AC6/AC13: single classifier, content-not-path, token hygiene, cosign continuity ---"
# AC3 (#6400), REWRITTEN for #8036 1c. It used to anchor on
# `_pull_result_is_auth_denied "$(tail -c 400 "$perr"` -- the recovery gate's call shape -- to
# prove the classifier reads stderr CONTENT and not a file path. That call site was deleted with
# the auth leg, and the assertion then passed on a COMMENT in ci-deploy.sh that quoted the retired
# call shape while explaining its removal: a bare-token anchor satisfied by prose, which is the
# defect class this file has shipped repeatedly. The surviving property is narrower and still
# worth pinning: ONE auth-denied regex in the whole script, at least one caller passing it a
# VARIABLE (content, never a path), and pull_failure_event still receiving recovery_stage.
TOTAL=$((TOTAL + 1))
REGEX_COUNT=$(grep -cE 'unauthorized\|authentication required\|denied\|forbidden' "$DEPLOY_SCRIPT")
AC3_CALLERS=$(grep -cE '_pull_result_is_auth_denied "\$\{?[a-z_]' "$DEPLOY_SCRIPT" || true)
if [[ "$REGEX_COUNT" -eq 1 ]] \
   && [[ "$AC3_CALLERS" -ge 1 ]] \
   && grep -q 'pull_failure_event .* "\${RECOVERY_STAGE:-}"' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1)); echo "  PASS: AC3 single auth-denied regex, called with a VARIABLE (content, never a path), recovery_stage threaded to pull_failure_event"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: AC3 (regex_count=$REGEX_COUNT callers=$AC3_CALLERS - expected 1 regex, >=1 content-classify caller, recovery_stage arg)"
fi

# AC6, RE-POINTED. Its property -- the token reaches `docker login` via --password-stdin only and
# never on an argv -- lives in `_docker_login_capture`, which SURVIVES: the zot gate still calls
# it. Only the GHCR caller half is deleted, so the assertion follows the property to the one
# remaining caller rather than being dropped with the caller that went away.
#
# The `HELPER_BODY=$(awk '/^refetch_ghcr_and_relogin.../' ...)` extraction that stood here is
# DELETED rather than left in place: once the function is gone the awk range yields an EMPTY
# STRING, and every `! printf '%s' "$HELPER_BODY" | grep -q ...` negative over it is then
# vacuously true -- a block that reports green while measuring nothing.
TOTAL=$((TOTAL + 1))
CAPTURE_BODY=$(awk '/^_docker_login_capture\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")
ZOT_GATE_BODY=$(awk '/^zot_gate_and_login\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")
RECOV_BODY=$(awk '/^pull_auth_recovery_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")
if printf '%s' "$CAPTURE_BODY" | grep -c -- >/dev/null '--password-stdin' \
   && printf '%s' "$CAPTURE_BODY" | grep -cE 'printf .*"\$_tok" \| docker login' >/dev/null \
   && ! printf '%s' "$CAPTURE_BODY" | grep -cE 'docker login[^|]*\$_tok' >/dev/null \
   && printf '%s' "$ZOT_GATE_BODY" | grep -cE '_docker_login_capture "\$' >/dev/null \
   && printf '%s' "$RECOV_BODY" | grep -c 'jq -n --arg' >/dev/null \
   && ! printf '%s' "$RECOV_BODY" | grep -cE 'detail_raw|tail -c 400|\$perr' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: AC6 token via --password-stdin inside the shared capture helper, reached only through it; recovery payload jq -n --arg, no raw stderr"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: AC6 token/stderr hygiene (re-pointed onto the surviving zot login)"
fi

# AC13 (#6400 cosign continuity) is DELETED. It asserted that the RECOVERY RELOGIN targets
# ghcr.io, so a recovered pull would not 401 the cosign .sig fetch. There is no recovery relogin,
# and after #8036 1c there is no ghcr.io auth in the deploy config at all -- the sweep removes it.
# The cosign .sig fetch now authenticates with the ZOT entry `zot_gate_and_login` writes into the
# same $GHCR_DOCKER_CONFIG, and that continuity is asserted by T-8037-1 (the mount lands at
# $DOCKER_CONFIG/config.json, readable by the verifier's uid) plus T-1c-2 (the sweep leaves the
# co-resident zot auths entry equal as a JSON value). The deletion is recorded rather than done
# silently: AC13's own comment records that it had ALREADY been vacuous once, matching a logger
# message instead of the call it meant to pin.

# --- #6565: docker config relocated off the ProtectHome=read-only sandbox ------------------
# `docker login` persists creds to $DOCKER_CONFIG/config.json. The old default
# /home/deploy/.docker sits under webhook.service's ProtectHome=read-only mount and is NOT in
# its ReadWritePaths -> EROFS ("error saving credentials"; measured class=cred_store
# kw=errsaving,erofs). The fix relocates the config dir onto /mnt/data (a ReadWritePath).
#
# These assertions pin the runtime INVARIANT, not a line-shape (the recurring vacuous-guard
# class: a guard whose deletion/inversion leaves the suite green pins nothing). Invariant:
#   (1) the config-dir default resolves under /mnt/data and NO assignment default resolves
#       under /home/deploy; AND the variable DOCKER_CONFIG is assigned EXACTLY ONCE — a second
#       assignment (`export DOCKER_CONFIG="$HOME/.docker"`, or a bare keyword-less
#       `DOCKER_CONFIG=/home/deploy/...`) re-points the runtime value under last-assignment-wins
#       and reintroduces EROFS while leaving the pinned lines intact. The count is the behavioral
#       part a static line-shape grep cannot see.
#   (2) GHCR_DOCKER_CONFIG (the cosign :ro mount source, `-v "$GHCR_DOCKER_CONFIG:...:ro"`) is
#       DERIVED from the exported DOCKER_CONFIG, so the login-WRITE and cosign mount-READ paths
#       cannot split; AND no `--config` is ever passed a PATH-like argument (a docker config-dir
#       override that would bypass the exported DOCKER_CONFIG).
# Comment-strip via `grep -vE '^[[:space:]]*#'` so the Phase-1 rationale comment (which names
# /home/deploy and ${DOCKER_CONFIG}) cannot false-match (cq-assert-anchor-not-bare-token).
TOTAL=$((TOTAL + 1))
DOCKERCFG_CODE="$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT")"
DOCKERCFG_ASSIGN_LINES="$(printf '%s\n' "$DOCKERCFG_CODE" | grep -E '^[[:space:]]*(readonly|export)[[:space:]]+(DEPLOY_DOCKER_CONFIG_DIR|DOCKER_CONFIG|GHCR_DOCKER_CONFIG)=')"
# Word-boundary before DOCKER_CONFIG so GHCR_DOCKER_CONFIG= and DEPLOY_DOCKER_CONFIG_DIR=
# (different variables) are NOT counted; ALL forms (keyworded + bare) ARE counted.
# #8036 1a: the ONE exclusion is the cosign verify's per-command env entry, matched as a WHOLE
# line (-x) so nothing can ride along on it. It is an argv word handed to `env` for that single
# child, never a shell assignment, so it cannot re-point this script's runtime DOCKER_CONFIG
# (T-1a-1/T-1a-4 pin that the deploy config dir is untouched by it).
# #8037: the second exclusion is the verify `docker run`'s CONTAINER-side `-e DOCKER_CONFIG=…`,
# also matched as a whole line. It sets the variable inside the cosign container only (so cosign
# reads the mounted deploy config); it is an argv word to `docker run`, never a shell assignment
# here. T-8037-1 pins its value against the mount target.
# #8036 1c: the THIRD exclusion is `sweep_stale_registry_auth`'s `docker logout` line, matched as
# a WHOLE line. It is a per-command ENV PREFIX (`DOCKER_CONFIG=… docker logout ghcr.io`), which
# scopes the variable to that one child process and cannot re-point this script's runtime
# DOCKER_CONFIG — the same argument the two exclusions above rest on. The value it sets is
# `dirname "$GHCR_DOCKER_CONFIG"`, i.e. the deploy config dir itself, DERIVED rather than
# restated, so the sweep and the login can never be pointed at different files. The whole-line
# anchor is what keeps this from being a licence: nothing can ride along on it.
dc_assign_count="$(printf '%s\n' "$DOCKERCFG_CODE" \
  | grep -vxE '[[:space:]]*verify_env\+=\("DOCKER_CONFIG=\$anon_dir"\)' \
  | grep -vxE '[[:space:]]*--user "\$cosign_user" -e "DOCKER_CONFIG=\$cosign_cfg_dir" \\' \
  | grep -vxE '[[:space:]]*DOCKER_CONFIG="\$\(dirname "\$f"\)" docker logout ghcr\.io >/dev/null 2>&1 \|\| true' \
  | grep -cE '(^|[^A-Za-z0-9_])DOCKER_CONFIG=' || true)"
if printf '%s\n' "$DOCKERCFG_ASSIGN_LINES" | grep -cE 'DEPLOY_DOCKER_CONFIG_DIR:-/mnt/data/' >/dev/null \
   && ! printf '%s\n' "$DOCKERCFG_ASSIGN_LINES" | grep -cE '/home/deploy' >/dev/null \
   && [[ "$dc_assign_count" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: docker config relocated off ProtectHome (/mnt/data default; DOCKER_CONFIG assigned exactly once; no /home/deploy)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: docker config relocation broken (EROFS regression — /home/deploy default, or DOCKER_CONFIG re-pointed; count=$dc_assign_count)"
fi

# (2) GHCR_DOCKER_CONFIG derived from exported DOCKER_CONFIG; DOCKER_CONFIG exported off
# DEPLOY_DOCKER_CONFIG_DIR; and NO `--config` passed a PATH-like arg anywhere. The ONLY
# legitimate --config in this file is doppler's env-name form (`doppler … --config prd`), whose
# argument starts with a LETTER; a docker `--config` always takes a path (/, ., ~, $, or a quote
# wrapping one). The one exemption is the `fan_out_to_peers` body: its curl takes the HMAC header on
# the stdin config (`--config -`, #9795; pinned by T-9795-1), which is not a docker flag. The exemption
# removes that FUNCTION from the scan, so a docker `--config -` elsewhere is still flagged.
# Comment-stripped and NOT single-line-scoped, so a `--config <path>` on a
# `docker run` CONTINUATION line is caught (a per-line docker-scoped negative missed it).
TOTAL=$((TOTAL + 1))
if grep -qE '^[[:space:]]*readonly[[:space:]]+GHCR_DOCKER_CONFIG="\$\{DOCKER_CONFIG\}/config\.json"' "$DEPLOY_SCRIPT" \
   && grep -qE '^[[:space:]]*export[[:space:]]+DOCKER_CONFIG="\$DEPLOY_DOCKER_CONFIG_DIR"' "$DEPLOY_SCRIPT" \
   && ! printf '%s\n' "$DOCKERCFG_CODE" | awk '/^fan_out_to_peers\(\) \{$/{s=1} !s{print} s&&/^}$/{s=0}' | grep -cE -- >/dev/null '--config[[:space:]]+[^a-zA-Z[:space:]]'; then
  PASS=$((PASS + 1)); echo "  PASS: GHCR_DOCKER_CONFIG derived from exported DOCKER_CONFIG; no --config path override (login-write == cosign-mount by construction)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: GHCR_DOCKER_CONFIG not single-sourced, or a --config path override can split login-write from cosign-mount"
fi

# --- #6525: widen the GHCR retry beyond auth-denied to cover TRANSIENT/network stderr ----
# Root cause: the pull helper (then `_ghcr_pull_or_recover`, now `_pull_with_transient_retry`
# since #8036 1c) retried a failed pull ONLY when the stderr was
# auth-classified (_pull_result_is_auth_denied). A transient first-attempt failure (timeout,
# connection reset, EOF, no-such-host, ...) took the return-1 path with ZERO retries — the
# observed v0.216.1/.2 "first attempt fails, rerun succeeds" shape. The fix adds a shared
# _pull_result_is_transient predicate + a bounded, capped backoff loop; the both-registries
# fail-closed semantics and the entire #6400 auth-recovery branch stay byte-identical.

# T-6525-1..2: _pull_result_is_transient classifies the fleet's real transient stderr as
# transient (return 0) and does NOT swallow the higher-precedence auth/manifest classes
# (return non-zero). Sources the real predicate body (pure grep|printf, no deps — like
# _login_kw/_login_tok at T-5B-16) rather than re-running the deploy per fixture.
echo "--- #6525 T-6525-1..2: _pull_result_is_transient classifier (positive + negative) ---"
TOTAL=$((TOTAL + 1))
PT_BODY="$(awk '/^_pull_result_is_transient\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
PT_LIB=$(mktemp)
printf '%s\n' "$PT_BODY" > "$PT_LIB"
# shellcheck disable=SC1090
source "$PT_LIB" 2>/dev/null || true
# Positive fixtures — the fleet-real transient shapes (mirror :3555-3600) plus the deepen
# docker-stderr research additions (context deadline exceeded / registry 5xx / net-http
# client-timeout / DNS server-misbehaving).
PT_POS=(
  'read tcp 10.0.1.10:44444->140.82.112.34:443: read: connection reset by peer'
  'Get "https://ghcr.io/v2/": dial tcp 140.82.112.34:443: connect: network is unreachable'
  'Get "https://ghcr.io/v2/": EOF'
  'dial tcp: lookup ghcr.io: no such host'
  'dial tcp 140.82.112.34:443: connect: connection refused'
  'Get "https://ghcr.io/v2/": net/http: TLS handshake timeout'
  'Get "https://ghcr.io/v2/": read: i/o timeout'
  'temporary failure in name resolution'
  'Get "https://ghcr.io/v2/": context deadline exceeded'
  'received unexpected HTTP status: 503 Service Unavailable'
  'Get "https://ghcr.io/v2/": request canceled while waiting for connection'
  'dial tcp: lookup ghcr.io on 10.0.0.1:53: server misbehaving'
)
# Negative fixtures — auth (higher precedence, owned by _pull_result_is_auth_denied), manifest, and
# durable non-transient failures. EVERY token in the auth regex (unauthorized|authentication
# required|denied|forbidden) gets its OWN fixture: with only `denied` present, a transient regex
# widened to overlap the other three auth tokens would pass the "all negatives rejected" assertion
# vacuously (test-design M12). Manifest carries both tokens (`no such manifest` shares the `no such`
# prefix with the transient `no such host`); the durable classes (disk-full, bad reference) must
# never be retried as transient.
PT_NEG=(
  'denied: requested access to the resource is denied'
  'unauthorized: authentication required'
  'Get "https://ghcr.io/v2/token": 403 Forbidden'
  'manifest unknown: manifest unknown'
  'manifest for ghcr.io/x:v1 not found: no such manifest'
  'failed to register layer: write /var/lib/docker: no space left on device'
  'invalid reference format'
)
PT_BAD=""
if ! declare -F _pull_result_is_transient >/dev/null; then
  FAIL=$((FAIL + 1)); echo "  FAIL: could not source _pull_result_is_transient (fixture error / function absent)"
else
  for _s in "${PT_POS[@]}"; do
    if ! _pull_result_is_transient "$_s"; then PT_BAD+=$'\n'"    positive NOT matched: $_s"; fi
  done
  for _s in "${PT_NEG[@]}"; do
    if _pull_result_is_transient "$_s"; then PT_BAD+=$'\n'"    negative WRONGLY matched: $_s"; fi
  done
  if [[ -z "$PT_BAD" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: all ${#PT_POS[@]} transient shapes matched; all ${#PT_NEG[@]} auth/manifest shapes rejected"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: classifier mismatch:$PT_BAD"
  fi
fi
rm -f "$PT_LIB"

# T-6525-3: transient retry RECOVERS — count=1 (first pull transient, retry succeeds),
# PULL_TRANSIENT_RETRY_SLEEPS="0 0" (no real sleep): the zot pull leg recovers on the 2nd pull —
# 2 zot pulls, a transient_recovered breadcrumb (op:image-pull-recovery), NO pull_failure_event.
# (Asserts the pull-leg recovery via events, not the full-deploy exit code — mirrors #6400 AC1,
# which likewise verifies recovery by event, since a later mocked deploy step is out of scope here.)
echo "--- #6525 T-6525-3: transient retry RECOVERS (count=1 → 2 pulls, transient_recovered) ---"
T6525=$(mktemp -d)
echo 1 > "$T6525/transient-count"
export MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE="$T6525/transient-count"
export PULL_TRANSIENT_RETRY_SLEEPS="0 0"
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 || true
TOTAL=$((TOTAL + 1))
T3_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T3_PULLS" -eq 2 ]] \
   && grep -q 'image pull recovered (transient_recovered)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'image pull failed' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: transient recovered — 2 zot pulls (blip+retry), transient_recovered event, no failure event"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-3 (zot_pulls=$T3_PULLS; expected 2 + transient_recovered, no failure event)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6525-4: transient retry EXHAUSTS — transient on every pull, PULL_TRANSIENT_RETRY_SLEEPS="0 0"
# (max=2): exactly 3 zot pulls (1 + 2 retries), pull_failure_event with pull_result=network
# AND recovery_stage=transient_exhausted, overall FAILURE (old container stays live — fail-closed),
# NO recovery event.
echo "--- #6525 T-6525-4: transient retry EXHAUSTS (3 pulls, network/transient_exhausted, fail-closed) ---"
T6525=$(mktemp -d)
export MOCK_ZOT_PULL_TRANSIENT_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS="0 0"
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T4_RC=0 || T4_RC=$?
TOTAL=$((TOTAL + 1))
T4_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T4_RC" -ne 0 ]] && [[ "$T4_PULLS" -eq 3 ]] \
   && grep -q 'image pull failed (network)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && grep -q '"recovery_stage": *"transient_exhausted"' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'image pull recovered' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: exhausted — rc=$T4_RC, 3 zot pulls (1+2 retries), failure tagged network/transient_exhausted, no recovery"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-4 (rc=$T4_RC zot_pulls=$T4_PULLS; expected nonzero + 3 pulls + network + transient_exhausted)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6525-5: manifest/unknown stderr → exactly 1 zot pull (NO retry), pull_result=manifest_unknown,
# empty recovery_stage. Regression guard: we did NOT widen retries to the manifest class.
echo "--- #6525 T-6525-5: manifest stderr → exactly 1 pull, no retry (regression guard) ---"
T6525=$(mktemp -d)
export MOCK_ZOT_PULL_MANIFEST_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS="0 0"
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T5_RC=0 || T5_RC=$?
TOTAL=$((TOTAL + 1))
T5_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T5_RC" -ne 0 ]] && [[ "$T5_PULLS" -eq 1 ]] \
   && grep -q 'image pull failed (manifest_unknown)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && grep -q '"recovery_stage": *""' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'transient_exhausted' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: manifest → 1 zot pull (no retry), manifest_unknown, empty recovery_stage"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-5 (rc=$T5_RC zot_pulls=$T5_PULLS; expected nonzero + 1 pull + manifest_unknown + empty recovery_stage)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_MANIFEST_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6525-6 (deepen GAP-7): a transient blip FOLLOWED BY a manifest failure — arm transient
# once, then manifest on the retry: exactly 2 zot pulls, terminal pull_result=manifest_unknown,
# and recovery_stage EMPTY (NOT transient_exhausted — the retries were not spent AND the
# terminal cause is manifest). Guards against polluting the transient_exhausted Sentry
# discriminator with manifest tails.
echo "--- #6525 T-6525-6 (GAP-7): transient→manifest tail → 2 pulls, manifest_unknown, empty recovery_stage ---"
T6525=$(mktemp -d)
echo 1 > "$T6525/transient-count"
export MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE="$T6525/transient-count"
export MOCK_ZOT_PULL_MANIFEST_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS="0 0"
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T6_RC=0 || T6_RC=$?
TOTAL=$((TOTAL + 1))
T6_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T6_RC" -ne 0 ]] && [[ "$T6_PULLS" -eq 2 ]] \
   && grep -q 'image pull failed (manifest_unknown)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && grep -q '"recovery_stage": *""' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'transient_exhausted' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'image pull recovered' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: transient→manifest tail — 2 pulls, manifest_unknown, empty recovery_stage (discriminator not polluted)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-6 (rc=$T6_RC zot_pulls=$T6_PULLS; expected nonzero + 2 pulls + manifest_unknown + empty recovery_stage, no transient_exhausted/recovery)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE MOCK_ZOT_PULL_MANIFEST_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6525-7: single-source-of-truth wiring — _pull_result_is_transient is defined exactly ONCE,
# pull_failure_event's network arm CALLS it (not a second inline regex), mirroring the
# _pull_result_is_auth_denied shared-predicate guard at AC3 (:3419-3427). Anchored on the
# call shape + a distinctive regex token that must live ONLY in the predicate, per the file's
# own "anchor on the construct, not a bare token" discipline.
echo "--- #6525 T-6525-7: pull_failure_event network arm calls the shared _pull_result_is_transient ---"
TOTAL=$((TOTAL + 1))
# Anchored on the CALL shape + the DEFINITION, never a bare regex token a comment could also carry
# (the file's own "anchor on syntax, not a bare token" discipline). Three checks: (a) the predicate
# is defined exactly once; (b) pull_failure_event's body CALLS it; (c) pull_failure_event's body no
# longer carries the pre-#6525 inline network regex `timeout|timed out|temporary failure|...` — so
# the classification was REWIRED to the shared predicate, not duplicated (single source of truth).
TRANSIENT_DEF_COUNT=$(grep -cE '^_pull_result_is_transient\(\) \{' "$DEPLOY_SCRIPT")
PFE_BODY="$(awk '/^pull_failure_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
if [[ "$TRANSIENT_DEF_COUNT" -eq 1 ]] \
   && printf '%s' "$PFE_BODY" | grep -cE '_pull_result_is_transient "\$detail_raw"' >/dev/null \
   && ! printf '%s' "$PFE_BODY" | grep -cE "grep -qiE '[^']*timed out\|temporary failure\|no route" >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: single _pull_result_is_transient definition; pull_failure_event calls the shared predicate (no inline network regex)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-7 (transient_def=$TRANSIENT_DEF_COUNT; expected exactly 1 def + shared-predicate call + no inline network regex in pull_failure_event)"
fi

# T-6525-8 (test-design M10/M11): the PRODUCTION DEFAULT schedule must actually retry. Every other
# #6525 test overrides PULL_TRANSIENT_RETRY_SLEEPS="0 0", so none exercises the prod wiring — a
# one-char edit making the default empty (`${VAR-2 4}` → `${VAR-}`) silently reverts to the pre-#6525
# ZERO-retry bug while staying green. Here the var is UNSET (prod path) so the real "2 4" default is
# used; the no-op `sleep` mock (installed by default since #6665) keeps the 6 s of real sleeps off
# the wall clock. Assert EXACTLY 3 zot pulls (1 + 2 retries) → pins the retry COUNT (a wrong default
# like "9 9 9 9 9" would give 6) — and the recorded schedule below pins their DURATIONS.
echo "--- #6525 T-6525-8 (M10/M11): DEFAULT schedule (var UNSET) retries — exactly 3 pulls, transient_exhausted ---"
T6525=$(mktemp -d)
export MOCK_ZOT_PULL_TRANSIENT_ALWAYS=1
unset PULL_TRANSIENT_RETRY_SLEEPS   # exercise the PROD default (2 4) — the wiring M10 leaves untested
# Setting MOCK_SLEEP_LOG is sufficient to get the recorder even under a suite-wide
# MOCK_SLEEP_REAL=1 opt-out — create_base_mocks makes that precedence structural, so this arm
# needs no save/unset/restore of its own. (Found by Scenario T2: before that, the whole suite run
# under MOCK_SLEEP_REAL=1 turned this test red at 183/184 on an empty log.)
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
# Record the sleep ARGUMENTS, not just the call count. The pull-count assertion below pins how MANY
# retries the default yields, but is blind to their DURATIONS: mutating the default to "9 9" still
# gives 3 pulls and stays green. Truncated per arm — the mock APPENDS, so a stale file would leak.
export MOCK_SLEEP_LOG="$T6525/sleeps.txt";      : > "$MOCK_SLEEP_LOG"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T8_RC=0 || T8_RC=$?
TOTAL=$((TOTAL + 1))
T8_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
# `2>/dev/null` on the `tr` would bind to tr's OWN stderr, not to the input redirection — a missing
# log file makes the assignment non-zero and, under `set -euo pipefail`, aborts the WHOLE suite
# here rather than failing this one test. Guard the read instead.
if [[ -s "$MOCK_SLEEP_LOG" ]]; then
  T8_SCHED=$(tr '\n' ' ' < "$MOCK_SLEEP_LOG" | sed 's/[[:space:]]*$//')
else
  T8_SCHED="<missing>"
fi
# Tail-match, not exact: $MOCK_SLEEP_LOG records EVERY sleep in the run, not just the backoff, and
# ci-deploy.sh:1275/1278 (`sleep 5` in the GHCR-cred `until` loops) sit upstream of the pull on this
# same path — silent only because the doppler mock answers first try. Under exact-match, any such
# upstream sleep would red this test with a message blaming the backoff default: a confidently
# wrong diagnosis. The tail is equally discriminating here because T8_PULLS pins the COUNT at 3,
# so "4 2", "9 9" and "2 4 8" all still fail.
if [[ "$T8_RC" -ne 0 ]] && [[ "$T8_PULLS" -eq 3 ]] && [[ "$T8_SCHED" == *"2 4" ]] \
   && grep -q 'image pull failed (network)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && grep -q '"recovery_stage": *"transient_exhausted"' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: default schedule (unset ⇒ 2 4) retries — exactly 3 zot pulls (1+2), backoff durations exactly '2 4', transient_exhausted (kills the empty-default regression)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-8 (rc=$T8_RC zot_pulls=$T8_PULLS sched='$T8_SCHED'; expected nonzero + 3 pulls + sched '2 4' + network + transient_exhausted — the DEFAULT '2 4' must produce 2 retries at 2s then 4s; an empty default gives 1 pull)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_ALWAYS MOCK_SLEEP_LOG MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6665-CAP: the invocation cap must FIRE, and must NAME itself on a channel no call site can
# discard. The cap's whole value is converting a wall-clock-gated hot spin (ci-deploy.sh:2603, a
# 70-minute 100%-CPU spin at the default CRON_DRAIN_TIMEOUT=4200) into a fast, named failure — a
# claim worth nothing unless exercised, since the mock's own stderr is swallowed at 18 call sites.
# Drives 3 sleeps against a cap of 2. Uses its OWN marker path so the suite footer stays clean.
echo "--- #6665 T-6665-CAP: sleep-mock invocation cap fires and names its own cause ---"
CAPTMP=$(mktemp -d)
CAP_MARKER_SAVED="$MOCK_SLEEP_CAP_MARKER"
export MOCK_SLEEP_CAP_MARKER="$CAPTMP/cap.txt"; : > "$MOCK_SLEEP_CAP_MARKER"
# Setting MOCK_SLEEP_LOG is what makes this arm SELF-SUFFICIENT: it forces the mock in via the
# recorder-precedence branch of create_base_mocks, so the test still exercises the cap when the
# whole suite runs under the MOCK_SLEEP_REAL=1 opt-out (Scenario T2). Without it this test reds
# under T2 for a missing mock rather than a real regression — the same defect T2 caught in
# T-6525-8, found here by running the mutation battery's control arm under the opt-out.
# It also lets the arm assert HOW MANY sleeps happened, so "the cap fired" is pinned to a
# specific invocation count rather than to any nonzero rc.
export MOCK_SLEEP_LOG="$CAPTMP/sleeps.txt"; : > "$MOCK_SLEEP_LOG"
export MOCK_SLEEP_MAX_CALLS=2
export MOCK_ZOT_PULL_TRANSIENT_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS="0 0 0"   # 3 retries ⇒ 3 sleeps ⇒ exceeds cap=2
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && CAP_RC=0 || CAP_RC=$?
TOTAL=$((TOTAL + 1))
CAP_HITS=$(grep -c 'MOCK_SLEEP_CAP_EXCEEDED' "$MOCK_SLEEP_CAP_MARKER" 2>/dev/null || true)
CAP_SLEEPS=$(wc -l < "$MOCK_SLEEP_LOG" 2>/dev/null | tr -d ' ' || echo 0)
if [[ "$CAP_RC" -ne 0 ]] && [[ "$CAP_HITS" -eq 1 ]] && [[ "$CAP_SLEEPS" -eq 3 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: invocation cap fired on the 3rd sleep past a cap of 2 and named itself exactly once in a channel the call site's >/dev/null cannot swallow"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6665-CAP (rc=$CAP_RC cap_hits=$CAP_HITS sleeps=$CAP_SLEEPS; expected nonzero rc + EXACTLY 1 MOCK_SLEEP_CAP_EXCEEDED line in \$MOCK_SLEEP_CAP_MARKER + exactly 3 recorded sleeps — 0 hits means the cap never fired or its diagnostic was swallowed, >1 means the report-once guard regressed into a log flood, sleeps!=3 means the mock was not installed for this arm)"
fi
unset MOCK_SLEEP_MAX_CALLS MOCK_ZOT_PULL_TRANSIENT_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_SLEEP_LOG
export MOCK_SLEEP_CAP_MARKER="$CAP_MARKER_SAVED"
rm -rf "$CAPTMP"

# T-6525-9 (pattern/code-quality F1): PULL_TRANSIENT_RETRY_SLEEPS="" DISABLES the retry. This locks
# the `-` (not `:-`) default contract: an empty value yields an empty array → max=0 → exactly 1 pull,
# no retry. Under the old buggy `:-`, empty would fall back to "2 4" and give 3 pulls → this test
# FAILS, catching the regression. max=0 means no sleep is ever reached, so the sleep mock is moot here.
echo "--- #6525 T-6525-9: PULL_TRANSIENT_RETRY_SLEEPS=\"\" DISABLES retry (break-glass lever) — 1 pull ---"
T6525=$(mktemp -d)
export MOCK_ZOT_PULL_TRANSIENT_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS=""   # empty ⇒ max=0 ⇒ no retry (the `-` default contract)
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T9_RC=0 || T9_RC=$?
TOTAL=$((TOTAL + 1))
T9_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T9_RC" -ne 0 ]] && [[ "$T9_PULLS" -eq 1 ]] \
   && grep -q 'image pull failed (network)' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: empty override disables the retry — exactly 1 zot pull (no retry), still classified network"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-9 (rc=$T9_RC zot_pulls=$T9_PULLS; expected nonzero + exactly 1 pull — empty must DISABLE via the \`-\` default, not fall back to \"2 4\")"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# --- #6497: zot login failure is DISCRIMINATING (WEB-PLATFORM-5B) -----------------------
# The gate discarded `docker login` stderr (`>/dev/null 2>&1`), so `login_failed` was one
# undifferentiated bucket for bad-credential / authz-denial / transport / TLS. These assert
# the stderr CONTENT classifies into a fixed enum, that 401 and 403 land in DIFFERENT
# buckets (the H3-vs-H4 discriminator this exists to provide), and that raw stderr never
# reaches the Sentry payload.

# Arms a zot-configured deploy whose ZOT login fails with a caller-supplied stderr, and
# captures the Sentry POST bodies. Echoes nothing; the caller greps the capture file.
# $3 (optional): a journald capture file. Armed only by the purity test — every other caller
# leaves it empty so the logger mock keeps its historic discard-everything behavior.
# $4 (optional): the login's STDOUT (#6497 H-B-stdout). $5 (optional): extra `VAR=value` env
# entries, space-separated, for the abort-injection + docker-absent legs.
run_deploy_zot_login_stderr() {
  local sentry_file="$1" zot_stderr="$2" logger_file="${3:-}" zot_stdout="${4:-}" extra_env="${5:-}"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    export MOCK_ZOT_CONFIGURED=1
    export MOCK_ZOT_LOGIN_FAIL_STDERR="$zot_stderr"
    [[ -n "$zot_stdout" ]] && export MOCK_ZOT_LOGIN_FAIL_STDOUT="$zot_stdout"
    export MOCK_SENTRY_CAPTURE_FILE="$sentry_file"
    [[ -n "$logger_file" ]] && export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    # shellcheck disable=SC2163
    if [[ -n "$extra_env" ]]; then for _kv in $extra_env; do export "${_kv?}"; done; fi
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1 || true
  )
}

# T-5B-1..5: each asserts the gate still emits login_failed AND that the specific class rides
# along. (This said "one case per login_class enum member" — false: these 5 cases cover 4 of the
# enum's 7 members. The other three ARE covered, elsewhere: authz_denied at T-5B-7, cred_store
# and server_error at T-5B-12, plus more transport shapes at T-5B-5b..5f. Coverage was fine; the
# claim was not — and an inaccurate comment about test coverage is the defect class this whole
# change exists to drain.)
# #6497: the tags are `login_class`/`login_http` (were `zot_login_class`/`zot_login_http`) — the
# classifier is registry-neutral now, so its tags are too, and `login_registry` says which.
assert_zot_login_class() {
  local label="$1" stderr="$2" want_class="$3" want_http="${4:-}"
  TOTAL=$((TOTAL + 1))
  local sf; sf=$(mktemp)
  run_deploy_zot_login_stderr "$sf" "$stderr"
  local ok=1
  grep -q 'zot gate degraded (login_failed)' "$sf" || ok=0
  grep -q "\"login_class\": *\"${want_class}\"" "$sf" || ok=0
  grep -q "\"login_registry\": *\"zot\"" "$sf" || ok=0
  if [[ -n "$want_http" ]]; then
    grep -q "\"login_http\": *\"${want_http}\"" "$sf" || ok=0
  fi
  if [[ "$ok" == "1" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: ${label} → login_class=${want_class}${want_http:+ http=$want_http}"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: ${label} — expected login_class=${want_class}${want_http:+ + login_http=$want_http}"
    echo "        sentry:"; sed 's/^/          /' "$sf"
  fi
  rm -f "$sf"
}

# The 401 fixture is byte-accurate — reproduced against the pinned zot v2.1.22 (2026-10-08, #9252)
# with this repo's exact accessControl. Measured there: GET /v2/ (the ONLY request docker login makes)
# answers 200 or 401 and NEVER 403, even for a user with zero accessControl policies.
echo "--- #6497 T-5B-1..5: docker login stderr classifies into the login_class enum ---"
assert_zot_login_class "401 stale htpasswd (H3 — the live defect)" \
  'Error response from daemon: login attempt to http://10.0.1.30:5000/v2/ failed with status: 401 Unauthorized' \
  'authn_rejected' '401'
assert_zot_login_class "bare 401 shape with no status: prefix" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": unauthorized: authentication required' \
  'authn_rejected'
assert_zot_login_class "insecure-registries gap" \
  'Error response from daemon: Get "https://10.0.1.30:5000/v2/": http: server gave HTTP response to HTTPS client' \
  'tls_mismatch'
assert_zot_login_class "transport failure" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": dial tcp 10.0.1.30:5000: connect: connection refused' \
  'transport'
assert_zot_login_class "unrecognized stderr" \
  'Error response from daemon: something entirely unexpected happened' \
  'unclassified'

# T-5B-5b..5f: the transport shapes THIS fleet actually produces. `transport` is the arm most
# likely to fire in production — private-NIC convergence (#6415) yields `network is
# unreachable`; a zot OOM/restart (tracked as zot_oom_kills/zot_restarts on the same host)
# severs a live connection. Leaving these in `unclassified` would recreate the exact
# undifferentiated bucket #6497 exists to drain, on the fleet's most probable failures.
echo "--- #6497 T-5B-5b..5f: the transport shapes this fleet actually produces ---"
assert_zot_login_class "private NIC not up (#6415 class)" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": dial tcp 10.0.1.30:5000: connect: network is unreachable' \
  'transport'
assert_zot_login_class "zot OOM/restart mid-connection" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": read tcp 10.0.1.10:44444->10.0.1.30:5000: read: connection reset by peer' \
  'transport'
assert_zot_login_class "connection closed mid-flight" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": EOF' \
  'transport'
assert_zot_login_class "DNS failure" \
  'Error response from daemon: Get "http://registry.internal:5000/v2/": dial tcp: lookup registry.internal: no such host' \
  'transport'
# A socket-layer block (ICMP admin-prohibited -> EACCES) renders as "permission denied". This
# is the false positive a bare 'denied' in the authz arm would create: it is a NETWORK fault,
# and misfiling it as authz_denied sends the operator hunting an accessControl bug that does
# not exist.
assert_zot_login_class "socket blocked (permission denied is NOT authz)" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": dial tcp 10.0.1.30:5000: connect: permission denied' \
  'transport'
assert_zot_login_class "zot 5xx (OOM/restart window)" \
  'Error response from daemon: login attempt to http://10.0.1.30:5000/v2/ failed with status: 500 Internal Server Error' \
  'server_error' '500'

# T-5B-6 (task 1.2): the enum's whole purpose is discriminating power. A tls_mismatch that
# collapses into authn_rejected would send the operator hunting a credential bug that does
# not exist.
echo "--- #6497 T-5B-6: tls_mismatch must NOT classify as authn_rejected ---"
TOTAL=$((TOTAL + 1))
SF_TLS=$(mktemp)
run_deploy_zot_login_stderr "$SF_TLS" 'Error response from daemon: Get "https://10.0.1.30:5000/v2/": http: server gave HTTP response to HTTPS client'
if grep -q '"login_class": *"tls_mismatch"' "$SF_TLS" \
   && ! grep -q '"login_class": *"authn_rejected"' "$SF_TLS"; then
  PASS=$((PASS + 1)); echo "  PASS: tls_mismatch stays out of the authn_rejected bucket"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: tls_mismatch collapsed into authn_rejected (enum has no discriminating power)"
  echo "        sentry:"; sed 's/^/          /' "$SF_TLS"
fi
rm -f "$SF_TLS"

# T-5B-7: a DEFENSIVE tripwire, not the H3/H4 discriminator it was originally written as.
# Measured against the pinned zot: GET /v2/ (the only request docker login makes) never
# answers 403 — zot enforces accessControl at the MANIFEST endpoint, and a policy-less user
# still gets `Login Succeeded`. So this asserts only that IF a 403 ever appears here (a future
# zot, an interposed proxy), it is not silently read as an authentication failure. The arm
# matches a literal 403 ONLY; bare 'denied'/'forbidden' are deliberately unmatched because
# they have no true positive on this path and would steal `permission denied` (a socket
# error) from `transport` — see T-5B-5f.
echo "--- #6497 T-5B-7: a literal 403 must NOT be read as authn_rejected (defensive) ---"
TOTAL=$((TOTAL + 1))
SF_403=$(mktemp)
run_deploy_zot_login_stderr "$SF_403" 'Error response from daemon: login attempt to http://10.0.1.30:5000/v2/ failed with status: 403 Forbidden'
if grep -q '"login_class": *"authz_denied"' "$SF_403" \
   && ! grep -q '"login_class": *"authn_rejected"' "$SF_403"; then
  PASS=$((PASS + 1)); echo "  PASS: literal 403 → authz_denied, never authn_rejected"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: 403 collapsed into authn_rejected"
  echo "        sentry:"; sed 's/^/          /' "$SF_403"
fi
rm -f "$SF_403"

# T-5B-8 (task 1.3): payload hygiene. A registry error string can echo a username, so the
# enum is the ONLY thing that may cross the boundary — never the raw stderr.
echo "--- #6497 T-5B-8: raw docker login stderr never reaches the Sentry payload ---"
TOTAL=$((TOTAL + 1))
SF_HYG=$(mktemp)
run_deploy_zot_login_stderr "$SF_HYG" 'Error response from daemon: login attempt failed with status: 401 Unauthorized SENTINEL_LEAK_CANARY_zot-pull'
if grep -q '"login_class": *"authn_rejected"' "$SF_HYG" \
   && ! grep -q 'SENTINEL_LEAK_CANARY' "$SF_HYG"; then
  PASS=$((PASS + 1)); echo "  PASS: stderr classified to the enum; raw stderr absent from the payload"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: raw docker login stderr leaked into the Sentry payload"
  echo "        sentry:"; sed 's/^/          /' "$SF_HYG"
fi
rm -f "$SF_HYG"

# T-5B-8b: the OTHER sink. journald tag `ci-deploy` is allowlisted by vector.toml and shipped
# to Better Stack UNSCRUBBED, so it is a credential boundary exactly like the Sentry POST — but
# it had no purity assertion at all, because the logger mock discarded everything. A future
# edit appending $zdetail to the ZOT_GATE logger line would ship raw stderr off-box with the
# whole suite green. Asserts against the FULL journald capture, not a prefix (the scope half of
# 2026-07-09-sanitized-marker-alongside-raw-sibling-diagnostic-leaks-and-purity-test-scope).
echo "--- #6497 T-5B-8b: raw login stderr never reaches journald either ---"
TOTAL=$((TOTAL + 1))
JD=$(mktemp -d); SF_J="$JD/sentry.txt"; LG_J="$JD/logger.txt"; : > "$LG_J"
run_deploy_zot_login_stderr "$SF_J" 'Error response from daemon: login attempt failed with status: 401 Unauthorized SENTINEL_LEAK_CANARY_zot-pull' "$LG_J"
if grep -q 'ZOT_GATE' "$LG_J" \
   && grep -q 'class=authn_rejected' "$LG_J" \
   && ! grep -q 'SENTINEL_LEAK_CANARY' "$LG_J"; then
  PASS=$((PASS + 1)); echo "  PASS: journald carries the enum; raw stderr absent from the whole sink"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: journald purity — expected ZOT_GATE + class=authn_rejected, no canary"
  echo "        journald:"; sed 's/^/          /' "$LG_J" | head -20
fi
rm -rf "$JD"

# T-5B-9 (task 1.6): the 14 live WEB-PLATFORM-5B events carry no host attribution, so
# "which host" was unanswerable. Reuses the #6396 host_id precedent from pull_failure_event.
# Assert the WIRING at the source, body-scoped — mirroring assert_pull_failure_host_id (:1076)
# exactly rather than restating it, because that precedent already solved this problem and
# documented why.
#
# A runtime `grep '"host_id":'` over the payload is VACUOUS: jq always emits the key, so it
# matches `"host_id":""` and passes with attribution gutted (verified — `--arg h ""` left the
# first draft of this test green), leaving "which host" exactly as unanswerable as the 14 live
# WEB-PLATFORM-5B events it cites. But a runtime NON-EMPTY assert is the opposite error: it
# fails for a reason that is not a defect. resolve_host_id (:137) reads real host identity
# (IMDS / machine-id), which the mock environment cannot supply, so HOST_ID is legitimately
# empty in-suite and non-empty on a real host. Runtime resolution is unit-tested elsewhere
# (host-identity.test.ts); the ONE seam this needs to guard is host_id reaching THIS payload.
# Body-scoped so the sibling emits that also tag host_id (:562, :588, :715) cannot satisfy it.
echo "--- #6497 T-5B-9: zot_gate_degraded_event threads HOST_ID into its payload ---"
TOTAL=$((TOTAL + 1))
ZGD_BODY="$(awk '/^zot_gate_degraded_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
if [[ -n "$ZGD_BODY" ]] \
   && printf '%s' "$ZGD_BODY" | grep -cE -- >/dev/null '--arg h "\$\{HOST_ID:-\}"' \
   && printf '%s' "$ZGD_BODY" | grep -cE 'host_id: \$h' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: zot_gate_degraded_event threads --arg h \"\${HOST_ID:-}\" into tags.host_id"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: zot_gate_degraded_event must pass --arg h \"\${HOST_ID:-}\" AND put host_id: \$h in tags"
fi

# ---------------------------------------------------------------------------------------------
# #6497 T-5B-10..19 — the hatch: rc + stderr_chars + stdout_chars + kw + tok + docker_ver.
#
# Everything below asserts the ESCAPE HATCH, which is the half of this change that buys the datum.
# The classifier tests above assert the arms; these assert what happens when NO arm fires — the
# `unclassified` case that #6497 exists to drain — plus the fields that make a confidently-wrong
# arm visible in production telemetry.
#
# Each of these was proven RED by the AC9 mutation battery (Phase 3), not by being written before
# an implementation that already exists. The relevant mutation is named in each block's comment,
# because "this test would fail if the code were wrong" is a claim, and the mutation is its proof.
# ---------------------------------------------------------------------------------------------

# T-5B-10 (AC4, task 1.2): `unclassified` is not one state — it is three, and the whole point of
# the split is that the operator's NEXT ACTION differs per state:
#   stderr_chars>0                 -> the text exists and matched no arm  -> the remedy is an arm
#   stderr_chars=0 stdout_chars>0  -> H-B-stdout: the text went to stdout -> remedy: capture stdout
#   stderr_chars=0 stdout_chars=0  -> H-B-nowhere / H-D: no text anywhere -> `rc` is the only datum
# Asserting the three payloads DIFFER is the real invariant: `stderr_chars` ALONE cannot decide
# H-B, because H-B is a disjunction that `stderr_chars=0` merely RESTATES. Three identical
# payloads is today's behaviour and the defect (the plan's Enhancement Summary finding 2).
echo "--- #6497 T-5B-10: stderr_chars + stdout_chars split unclassified into three states ---"
TOTAL=$((TOTAL + 1))
T10D=$(mktemp -d)
# (a) unmatched non-empty stderr
run_deploy_zot_login_stderr "$T10D/s_a.txt" 'zqxjv totally unrecognized failure shape' "$T10D/l_a.txt"
# (b) H-B-stdout: nothing on stderr, text on stdout
run_deploy_zot_login_stderr "$T10D/s_b.txt" '' "$T10D/l_b.txt" 'zqxjv the error went to stdout instead'
# (c) H-B-nowhere: a SILENT failure — no stderr, no stdout, only an rc
run_deploy_zot_login_stderr "$T10D/s_c.txt" '' "$T10D/l_c.txt" '' 'MOCK_ZOT_LOGIN_FAIL_RC=1'
T10_A="$(grep -o 'class=unclassified.*' "$T10D/l_a.txt" 2>/dev/null | sed -n '1p')"
T10_B="$(grep -o 'class=unclassified.*' "$T10D/l_b.txt" 2>/dev/null | sed -n '1p')"
T10_C="$(grep -o 'class=unclassified.*' "$T10D/l_c.txt" 2>/dev/null | sed -n '1p')"
if [[ -n "$T10_A" && -n "$T10_B" && -n "$T10_C" ]] \
   && printf '%s' "$T10_A" | grep -cE 'stderr_chars=[1-9][0-9]*' >/dev/null \
   && printf '%s' "$T10_B" | grep -c 'stderr_chars=0' >/dev/null \
   && printf '%s' "$T10_B" | grep -cE 'stdout_chars=[1-9][0-9]*' >/dev/null \
   && printf '%s' "$T10_C" | grep -c 'stderr_chars=0' >/dev/null \
   && printf '%s' "$T10_C" | grep -c 'stdout_chars=0' >/dev/null \
   && [[ "$T10_A" != "$T10_B" && "$T10_B" != "$T10_C" && "$T10_A" != "$T10_C" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: the three unclassified states emit three DISTINCT payloads"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the unclassified split collapsed — expected 3 distinct payloads"
  echo "        (a) stderr>0 : ${T10_A:-<no class= line>}"
  echo "        (b) stdout>0 : ${T10_B:-<no class= line>}"
  echo "        (c) silent   : ${T10_C:-<no class= line>}"
fi
rm -rf "$T10D"

# T-5B-11 (AC5): `stderr_chars` is the TRUE length. The precedent this file already carries
# (`tail -c 400`, :950) truncates, and a saturating length would make every large stderr
# indistinguishable at exactly the point the shape stops being guessable. Variable capture makes
# the true length structural — this pins that it stays so.
# AC9 mutation: replace ${#_e} with the tail -c 400 length -> saturates at 400 -> RED.
echo "--- #6497 T-5B-11: stderr_chars is the TRUE length, not the truncated one ---"
TOTAL=$((TOTAL + 1))
T11D=$(mktemp -d)
T11_LONG="zqxjv$(printf 'a%.0s' $(seq 1 600))"   # 605 chars, matches no arm, first token is the lot
run_deploy_zot_login_stderr "$T11D/s.txt" "$T11_LONG" "$T11D/l.txt"
T11_N="$(grep -o 'stderr_chars=[0-9]*' "$T11D/l.txt" 2>/dev/null | sed -n '1p' | cut -d= -f2)"
if [[ -n "$T11_N" && "$T11_N" -gt 400 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: stderr_chars=$T11_N — the true length, past the 400 truncation edge"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: stderr_chars=${T11_N:-<absent>} — expected >400 (saturation means a truncated length)"
fi
rm -rf "$T11D"

# T-5B-11b: the STDOUT counterpart. The AC9 battery mutated `stderr_chars` to a truncated length
# and caught it (M4) — and had NO counterpart on the stdout side, so `stdout_chars` was pinned
# only by T-5B-10's `>0 vs =0` split. A BOOLEAN implementation (`[[ -n "$o" ]] && echo 1 || echo
# 0`) satisfies every other assertion in this file: T-5B-10 (b) matches `[1-9][0-9]*` via "1" and
# (c) matches `0`. The two length fields are documented as a symmetric pair, so they are pinned
# as one.
echo "--- #6497 T-5B-11b: stdout_chars is a LENGTH, not a boolean ---"
TOTAL=$((TOTAL + 1))
T11BD=$(mktemp -d)
T11B_LONG="zqxjv$(printf 'b%.0s' $(seq 1 600))"   # 605 chars on STDOUT, nothing on stderr
run_deploy_zot_login_stderr "$T11BD/s.txt" '' "$T11BD/l.txt" "$T11B_LONG"
T11B_N="$(grep -o 'stdout_chars=[0-9]*' "$T11BD/l.txt" 2>/dev/null | sed -n '1p' | cut -d= -f2)"
if [[ -n "$T11B_N" && "$T11B_N" -gt 400 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: stdout_chars=$T11B_N — a real length; a boolean or a truncation would be <=1 or 400"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: stdout_chars=${T11B_N:-<absent>} — expected >400 (1 means a boolean; 400 means truncation)"
fi
rm -rf "$T11BD"

# T-5B-12 (AC6, task 1.4): the two arms that were CONFIDENTLY WRONG before this change. Both were
# landing in `transport` — which routes the operator to the network subsystem for a failure that
# is not on the network at all. These are precedence assertions, not matching assertions: the
# strings DO match `transport` too (`permission denied` / `timeout` are both bare terms in it), so
# the only thing keeping them out of it is arm ORDER.
# AC9 mutations 3.1/3.2: relocate the arm AFTER transport -> RED. That relocation is the proof
# these are testing order and not merely matching.
echo "--- #6497 T-5B-12: cred_store and server_error precede transport (order is load-bearing) ---"
assert_zot_login_class "cred-store EACCES (H-A/H-C — NOT a network fault)" \
  'error saving credentials: open /home/deploy/.docker/config.json123: permission denied' \
  'cred_store'
assert_zot_login_class "504 from an interposed proxy (NOT a client-side timeout)" \
  'Error response from daemon: login attempt to http://10.0.1.30:5000/v2/ failed with status: 504 Gateway Timeout' \
  'server_error' '504'

# T-5B-13 (task 1.3): `rc` rides every failed login. 125/126/127 (docker missing / not executable
# / not on PATH), 137 (OOM-killed mid-login) and 124 (timeout wrapper) are each actionable from
# this field ALONE — they are the states where there IS no stderr to classify, so without `rc`
# the H-B-nowhere row of T-5B-10 would be a dead end rather than a diagnosis.
echo "--- #6497 T-5B-13: rc rides the failed-login line (the only datum when there is no text) ---"
TOTAL=$((TOTAL + 1))
T13D=$(mktemp -d)
run_deploy_zot_login_stderr "$T13D/s.txt" '' "$T13D/l.txt" '' 'MOCK_ZOT_LOGIN_FAIL_RC=127'
if grep -q 'rc=127' "$T13D/l.txt" 2>/dev/null && grep -q 'class=unclassified' "$T13D/l.txt"; then
  PASS=$((PASS + 1)); echo "  PASS: rc=127 (docker absent) rides the line with no stderr to classify"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: expected rc=127 on the failed-login line"
  echo "        journald:"; sed 's/^/          /' "$T13D/l.txt" 2>/dev/null | head -5
fi
rm -rf "$T13D"

# T-5B-14 (AC3, task 1.5): the leak canary THROUGH THE UNCLASSIFIED PATH.
#
# LOAD-BEARING, and the reason this is a separate test from T-5B-8/8b rather than an extension of
# them: both existing canaries drive a 401, which classifies as `authn_rejected`. The hatch is the
# ONLY thing that touches the raw stderr, so a canary that never reaches the hatch cannot detect a
# hatch leak. T-5B-8/8b would stay GREEN while the hatch shipped raw stderr off-box. This fixture
# matches no arm, so the hatch actually runs on it.
#
# Asserts against the WHOLE journald capture, not a prefix: the `ci-deploy` tag is allowlisted in
# vector.toml and ships UNSCRUBBED to Better Stack, so it is a credential boundary exactly like
# the Sentry POST.
# AC9 mutation 3.3: swap tok Form B -> Form A raw passthrough -> the canary's first token is
# echoed -> RED.
echo "--- #6497 T-5B-14: the hatch cannot echo its input, asserted THROUGH the unclassified path ---"
TOTAL=$((TOTAL + 1))
T14D=$(mktemp -d)
# First token IS the canary, so a raw-first-token passthrough leaks it. The password shape is a
# synthesized fixture (cq-test-fixtures-synthesized-only), split so no contiguous token literal
# exists in this source file.
T14_CANARY="SENTINEL_LEAK_CANARY_hatch"
T14_SECRET="dckr_pat_""AAAAAAAAAAAAAAAAAAAAAAAAAAA"
run_deploy_zot_login_stderr "$T14D/s.txt" \
  "${T14_CANARY} zqxjv unrecognized shape for user deploy-bot password=${T14_SECRET}" \
  "$T14D/l.txt"
T14_OK=1
grep -q 'class=unclassified' "$T14D/l.txt" 2>/dev/null || T14_OK=0     # the hatch actually ran
grep -q 'kw= tok=other' "$T14D/l.txt" 2>/dev/null || T14_OK=0          # closed vocabulary held
grep -q "$T14_CANARY" "$T14D/l.txt" 2>/dev/null && T14_OK=0            # journald: no canary
grep -q "$T14_SECRET" "$T14D/l.txt" 2>/dev/null && T14_OK=0            # journald: no secret
grep -q "$T14_CANARY" "$T14D/s.txt" 2>/dev/null && T14_OK=0            # sentry: no canary
grep -q "$T14_SECRET" "$T14D/s.txt" 2>/dev/null && T14_OK=0            # sentry: no secret
if [[ "$T14_OK" == "1" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: hatch fired on the unclassified path; neither sink carries the canary or the secret"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the hatch leaked its input (or never fired) on the unclassified path"
  echo "        journald:"; sed 's/^/          /' "$T14D/l.txt" 2>/dev/null | head -8
  echo "        sentry:";   sed 's/^/          /' "$T14D/s.txt" 2>/dev/null | head -8
fi
rm -rf "$T14D"

# T-5B-15 (AC3a, task 1.6): STRUCTURAL. T-5B-14 proves the emitters do not echo THIS input;
# this proves they CANNOT echo ANY input, which is a different and stronger claim that no finite
# set of fixtures can establish.
#
# THE ANCHOR IS A WHITELIST, NOT A BLACKLIST — and that is the whole point of this rewrite.
#
# The first draft asserted `grep -cE 'printf[^#]*\$'` == 0, i.e. "no printf line takes an
# expansion". It was comment-blind (good) but anchored on TODAY'S SYNTAX rather than on the
# PROPERTY, and review proved two ordinary implementations that echo their input and evade it:
#   *)  echo -n "$1" ;;                    <- the guard only knows the verb `printf`
#   *)  printf '%s' \                      <- grep is LINE-based; the expansion is on line 2
#         "$1" ;;
# Both are shapes a reasonable engineer might actually write next, which is the tell that the
# anchor was narrower than the claim (`cq-assert-anchor-not-bare-token` says "anchor on syntax" —
# today's syntax is a narrower thing than the syntax the property allows).
#
# Inverted: strip comments, then strip the ONE expansion these emitters are permitted (`${1:-}`
# in the `case` head), then assert NO `$` survives anywhere in either body. That is verb-blind
# (echo, print, cat, a variable-indirect call — all caught), line-boundary-blind (a continuation
# carrying `"$1"` still contains `$`), and comment-blind. It cannot be evaded by any emit
# mechanism, because the thing it forbids is the INPUT REACHING ANY LINE AT ALL.
echo "--- #6497 T-5B-15: the emitters contain NO expansion but \${1:-} (Form B, structurally) ---"
TOTAL=$((TOTAL + 1))
KW_BODY="$(awk '/^_login_kw\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
TOK_BODY="$(awk '/^_login_tok\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
# Strip trailing comments, then the permitted `${1:-}`; anything left holding a `$` is a channel
# from the input to the output.
_t15_residue() { printf '%s\n' "$1" | sed 's/#.*$//' | sed 's/\${1:-}//g' | grep -n '\$' || true; }
KW_RESIDUE="$(_t15_residue "$KW_BODY")"
TOK_RESIDUE="$(_t15_residue "$TOK_BODY")"
# Non-vacuity: an extraction that silently returns nothing would pass every assertion below.
if [[ -z "$KW_BODY" || -z "$TOK_BODY" ]]; then
  FAIL=$((FAIL + 1)); echo "  FAIL: could not extract _login_kw/_login_tok bodies (fixture error, not a code defect)"
elif [[ -z "$KW_RESIDUE" && -z "$TOK_RESIDUE" ]] \
  && [[ "$(printf '%s' "$KW_BODY"  | grep -cE '^[^#]*printf')" -gt 0 ]] \
  && [[ "$(printf '%s' "$TOK_BODY" | grep -cE '^[^#]*printf')" -gt 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: neither emitter body contains any expansion but \${1:-} — incapable of echoing, whatever the verb"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: an emitter body holds an expansion other than \${1:-} (Form A — it can echo its input)"
  [[ -n "$KW_RESIDUE"  ]] && { echo "        _login_kw:";  printf '%s\n' "$KW_RESIDUE"  | sed 's/^/          /'; }
  [[ -n "$TOK_RESIDUE" ]] && { echo "        _login_tok:"; printf '%s\n' "$TOK_RESIDUE" | sed 's/^/          /'; }
fi

# T-5B-16 (AC3b, task 1.7): FUZZ. Against a single fixture the closed-vocabulary claim is
# vacuous — one input proves one output. 200 high-entropy first tokens plus a hand-picked
# adversarial set (format specifiers, command substitution, quote/newline breakouts) is what makes
# the AC9 Form-A mutation reliably RED instead of coincidentally green.
#
# Sources the REAL function bodies rather than re-running the deploy 200+ times (~minutes each):
# the emitters are pure `case`/`printf` with no dependencies, so the extracted body IS the SUT.
echo "--- #6497 T-5B-16: tok is a member of the closed set for every input (200 fuzz + adversarial) ---"
TOTAL=$((TOTAL + 1))
T16_LIB=$(mktemp)
{ printf '%s\n' "$KW_BODY"; printf '%s\n' "$TOK_BODY"; } > "$T16_LIB"
# shellcheck disable=SC1090
source "$T16_LIB"
T16_BAD=""
T16_N=0
# Fixtures for the _login_kw arms, each carrying a credential canary in the same string — so an arm
# that splices its input emits the canary and fails the closed-form oracle.
#
# PROVENANCE, per entry — stated as an enumeration because the universal it replaces was FALSE.
# Most entries below are strings the /work Phase 0 battery measured out of a real `docker login`
# against a live registry:2. The exceptions, ALL of them:
#   - three the plan FALSIFIED (non-TTY / daemon-conn / credential-helper), kept as free kw probes;
#   - `some entirely novel shape no arm has ever seen …` — a SYNTHETIC no-match probe;
#   - `""` — the empty-input case.
# This array also does NOT enumerate `_login_kw`'s six INFERRED errno arms (#6565); T-5B-20 owns those.
#
# WHY THE ENUMERATION AND NOT A UNIVERSAL WITH A CARVE-OUT: this comment previously read "Every
# literal here is a string the /work Phase 0 battery measured … (except the three the plan
# FALSIFIED)". That universal was already false on main — the novel-shape probe and the empty
# fixture are neither measured nor falsified — and the #6565 round initially "fixed" it by asserting
# it "stays true", which made a passively stale comment into an ACTIVELY claimed one. A comment
# claiming more measurement than was done is the exact defect this instrument exists to drain;
# restating it here would have been this change reproducing its own bug. Enumerate, do not quantify.
# Synthesized secret shapes only, split so no contiguous token literal exists in this file
# (`cq-test-fixtures-synthesized-only` + GitHub push protection).
T16_KW_CANARY="SENTINEL_LEAK_CANARY_kw pw=dckr_pat_""BBBBBBBBBBBBBBBBBBBBBBBBBBB user=deploy-bot"
T16_KW_FIXTURES=(
  "error saving credentials: write /home/deploy/.docker/config.json: no space left on device ${T16_KW_CANARY}"
  "error saving credentials: exec: \"docker-credential-desktop\": executable file not found in \$PATH ${T16_KW_CANARY}"
  "error getting credentials - err: exit status 1, out: \`docker-credential-secretservice\` ${T16_KW_CANARY}"
  "error saving credentials: open /home/deploy/.docker/config.json: permission denied ${T16_KW_CANARY}"
  "error storing credentials - err: exit status 1 ${T16_KW_CANARY}"
  "error: cannot perform an interactive login from a non-TTY device ${T16_KW_CANARY}"
  "Cannot connect to the Docker daemon at unix:///var/run/docker.sock ${T16_KW_CANARY}"
  "credential helper is not installed ${T16_KW_CANARY}"
  "some entirely novel shape no arm has ever seen ${T16_KW_CANARY}"
  ""
)
if ! declare -F _login_tok >/dev/null || ! declare -F _login_kw >/dev/null; then
  FAIL=$((FAIL + 1)); echo "  FAIL: could not source the real emitters (fixture error, not a code defect)"
else
  # The oracle is DERIVED from the SUT, never hand-copied. A hand-written literal list is a
  # replicated literal with no parity test: add an arm to _login_tok (`refused*) printf
  # 'refused'`) and neither the 200 base64 randoms nor the adversarial list would ever emit it,
  # so this test stays GREEN while its own headline claim ("tok ∈ the closed set for EVERY
  # input") stops describing the closed set. Extracting the arms from TOK_BODY makes the oracle
  # track the SUT by construction. Mirrors the T-PARITY precedent in this file, which extracts
  # the lease basename from both sources rather than restating it.
  # Anchored on the printf CALL FORM inside a case arm, not a bare token, so a comment in the
  # body cannot inject a member (`cq-assert-anchor-not-bare-token`).
  T16_CLOSED="$(printf '%s\n' "$TOK_BODY" | grep -oE "printf '[a-zA-Z]+'" | grep -oE "'[a-zA-Z]+'" | tr -d "'" | sort -u)"
  T16_CLOSED_N="$(printf '%s\n' "$T16_CLOSED" | grep -c .)"
  _t16_tok_closed() {
    printf '%s\n' "$T16_CLOSED" | grep -cxF "$1" >/dev/null
  }
  # _login_kw's oracle needs no member list: its ENTIRE output vocabulary is comma-joined
  # lowercase literals, so `^([a-z]+,)*$` is the closed-form property. Any Form-A mutation that
  # splices input (`printf 'nospace:%s,' "$1"`, `echo -n "nospace:${1},"`) emits a colon, a
  # space, a slash or a quote and fails it, whatever the arm.
  _t16_kw_closed() { [[ "$1" =~ ^([a-z]+,)*$ ]]; }
  # The adversarial set: each of these BREAKS a Form-A implementation in a different way.
  # `failed`/`unauthorized` are here because base64 randoms cannot produce them — without them
  # two of _login_tok's nine arms were never exercised, so a Form-A body in either arm passed
  # the whole fuzz.
  for _f in '%s%s%s' '%n' '$(id)' '`id`' '${IFS}' '"; id; #' "'" '\' '../../etc/passwd' \
            '-' '--help' '' ' ' 'error' 'Error' 'time=x' 'WARNING!' 'Cannot' 'denied:' \
            'failed' 'failed:' 'unauthorized' 'unauthorized:' ; do
    T16_N=$((T16_N + 1))
    _o="$(_login_tok "$_f")"
    _t16_tok_closed "$_o" || T16_BAD="${T16_BAD}[tok in=<${_f}> out=<${_o}>] "
  done
  # _login_kw — REVIEW-CRITICAL. Until this loop existed, `_login_kw` had ZERO behavioural
  # coverage: the AC9 battery mutated _login_tok, the hatch and the call sites, and never touched
  # it, so a Form-A disclosure in ANY of its 16 arms shipped the raw stderr — username, token and
  # all — to journald -> Vector -> Better Stack UNSCRUBBED, with the whole suite green. Proven by
  # a review agent: mutating the `no space left on device` arm to splice `${1}` left the suite
  # byte-identical (same pass count, same failures). That arm is the H-C disk-full path, i.e. one
  # of the two live hypotheses this instrument exists to diagnose.
  # The meta-lesson, worth more than the fix: A MUTATION BATTERY ONLY COVERS WHAT YOU MUTATE.
  # Enumerate the SUT's functions and confirm each appears on the LEFT of a call in the test file.
  for _f in "${T16_KW_FIXTURES[@]}"; do
    T16_N=$((T16_N + 1))
    _o="$(_login_kw "$_f")"
    _t16_kw_closed "$_o" || T16_BAD="${T16_BAD}[kw in=<${_f}> out=<${_o}>] "
  done
  # Both emitters get the random corpus. Each random is ALSO appended to a measured prefix so it
  # reaches _login_kw's arms with a high-entropy tail — a spliced arm then emits the tail.
  for _i in $(seq 1 200); do
    T16_N=$((T16_N + 2))
    _f="$(head -c 18 /dev/urandom | base64 | tr -d '\n')"
    _o="$(_login_tok "$_f")"
    _t16_tok_closed "$_o" || T16_BAD="${T16_BAD}[tok in=<${_f}> out=<${_o}>] "
    _o="$(_login_kw "error saving credentials: permission denied ${_f}")"
    _t16_kw_closed "$_o" || T16_BAD="${T16_BAD}[kw in=<…${_f}> out=<${_o}>] "
  done
  # Non-vacuity floor on the DERIVED oracle: an extraction that silently returned nothing (or
  # one member) would make `_t16_tok_closed` reject everything -> loud RED, not a false green;
  # but a MIS-extraction that returned a huge set would accept everything, so pin the count too.
  # _login_tok has 9 arms today; the floor is deliberately below that so adding an arm does not
  # false-FAIL, while a collapsed extraction does.
  # (`T16_N -ge 200` used to sit here and was a TAUTOLOGY — T16_N increments unconditionally
  # across two literal-bounded loops, so it could never be false. It read as a non-vacuity guard
  # and asserted nothing. The real guards are T16_CLOSED_N's bounds and _t16_kw_closed's regex.)
  if [[ -z "$T16_BAD" && "$T16_CLOSED_N" -ge 5 && "$T16_CLOSED_N" -le 20 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: tok ∈ SUT-derived closed set (${T16_CLOSED_N} members); kw ∈ ^([a-z]+,)*\$ — $T16_N inputs across BOTH emitters"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: tok escaped the closed set (n=$T16_N, oracle_members=$T16_CLOSED_N): $T16_BAD"
  fi
fi
rm -f "$T16_LIB"

# T-5B-17 / T-5B-18 (#6497) are DELETED by #8036 1c ---------------------------------------------
# T-5B-17 asserted that a login-failure CLASS rides BOTH `PRELUDE: docker login ghcr.io FAILED`
# lines -- the baked/first-cred one and the post-Doppler-refetch one. Neither line exists: 1c
# deleted the host-side GHCR login and its re-fetch helper, so there is no GHCR login to classify.
#
# The PROPERTY it guarded -- a login failure must be NAMED with a closed-vocabulary class rather
# than discarded, which is what made WEB-PLATFORM-5B undiagnosable -- is intact and still asserted:
# `_docker_login_failure_class` and `_login_hatch` are shared with the zot gate, and the zot
# login's own class/hatch rows (T-5B-1..16 above) exercise exactly that path. What is gone is the
# GHCR PARITY half, and parity with a deleted sibling is not a property.
#
# T-5B-18 asserted that `refetch_ghcr_and_relogin`'s stdout stays a TYPED CONTROL CHANNEL -- that
# the stage string is byte-exactly one of three literals and the class rides journald instead of
# polluting it. The function is deleted, so there is no channel to keep typed. Note this row's
# specific hazard is retired WITH it rather than inherited: nothing else in this script
# communicates by parsing a function's stdout string.
#
# The residual-zero guard for both is T-1c-1, which counts `_docker_login_capture ghcr.io` call
# sites and `refetch_ghcr_and_relogin` definitions and requires zero of each.

# T-5B-19 (AC2c): the hatch's containment subshell, pinned STRUCTURALLY.
#
# WHY THIS TEST EXISTS, in its own words: the AC9 battery measured that REMOVING the subshell
# leaves this suite 164/164 GREEN. That is not a passing grade — it is an unguarded invariant
# (`cq-assert-anchor-not-bare-token`: if deleting the guard leaves the suite green, it pins
# nothing). This test is the guard the battery proved was missing.
#
# The plan's AC2(b) falsifier — "remove the subshell -> (b) aborts the run -> RED" — is FALSE
# against this implementation. Two measurements say why (both run at /work, neither derived):
#   1. The emitters are built on `case`, which returns 0 on a NO-MATCH. The plan's abort vector
#      was `grep -q`, whose normal non-match returns 1. There is no `grep -q` here at all, so the
#      dominant abort class is designed out AT THE ROOT rather than contained — a strict
#      improvement on the plan, and the reason its falsifier no longer falsifies.
#   2. The plan's abort measurement is real but TOP-LEVEL ONLY. `kw="$(… | grep -q ZZZ …)"` does
#      abort under `set -euo pipefail` at top level; the SAME code inside a function invoked
#      through a command substitution does NOT — and `$( ( _login_hatch … ) )` is exactly how all
#      three sites call it.
# So the subshell today contains a failure mode nothing can currently reach. It STAYS: the
# cheapest future edit to `_login_kw` is a `grep -q` probe (that is literally the shape the plan
# proposed), and re-entering the abort class costs one deleted construct. No behavioural test can
# pin it — there is no reachable abort to observe — so the construct itself is the assertion.
#
# COMMENT-BLIND BY CONSTRUCTION: `ci-deploy.sh` › `_login_hatch()`'s header documents the call
# form VERBATIM ("CALL IT AS: hatch=..."), so a grep that does not strip comments matches that
# prose and passes with all three real call sites gutted — a bare-token false-pass hiding inside
# an assertion that otherwise looks correctly anchored. Non-comment lines only.
echo "--- #6497 T-5B-19: every hatch call site is wrapped in the containment subshell ---"
TOTAL=$((TOTAL + 1))
HATCH_NC="$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT")"
# ARGUMENT-AGNOSTIC by necessity. This counted `_login_hatch[[:space:]]+"` — requiring the first
# argument to START WITH A DOUBLE QUOTE — and review proved that makes the equality claim below
# FALSE for the likeliest shapes a hurried 4th call site would take: `_login_hatch $E 0 1`,
# `_login_hatch ${LOGIN_ERR:-} 0 1`, and a `\`-continuation all counted ZERO, leaving CALLS=3
# WRAPPED=3 and the test GREEN with an unwrapped, uncontained 4th site. Anchoring on
# `_login_hatch` NOT followed by `(` counts every invocation regardless of argument form while
# still excluding the definition (`_login_hatch() {`). Let the wrapped-regex carry the shape
# check; the counter's only job is to see the call at all.
HATCH_CALLS="$(printf '%s\n' "$HATCH_NC" | grep -cE '_login_hatch([^(]|$)')"
HATCH_WRAPPED="$(printf '%s\n' "$HATCH_NC" | grep -cE '\$\([[:space:]]*\([[:space:]]*_login_hatch[[:space:]].*\)[[:space:]]*\|\|[[:space:]]*true[[:space:]]*\)')"
# #8036 1c: DERIVED, not the literal 3 it used to be. Two of the three call sites were the GHCR
# prelude's baked-cred and post-refetch failure arms, both deleted with the login; the zot gate's
# is the survivor. The literal is replaced by the EQUALITY (every call site is wrapped) plus a
# non-zero floor (there is still a call site at all) rather than re-pinned to 1, because a literal
# here is a claim about today's call count that a future fourth site would falsify without
# breaking the property -- and a floor of zero would make the equality vacuously true the moment
# the last site went away.
if [[ "$HATCH_CALLS" -ge 1 && "$HATCH_WRAPPED" -eq "$HATCH_CALLS" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: all $HATCH_CALLS hatch call site(s) emit from ( … ) || true — a telemetry failure cannot abort a deploy"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: hatch containment drift — invocations=$HATCH_CALLS wrapped=$HATCH_WRAPPED (wrapped must equal invocations, and invocations must be >= 1)"
  echo "        every call MUST read: x=\"\$( ( _login_hatch … ) || true )\""
  printf '%s\n' "$HATCH_NC" | grep -nE '_login_hatch([^(]|$)' | sed 's/^/          /'
fi

# T-5B-20 (#6565, errno probe round): each errno arm FIRES, and the kw vocabulary stays closed.
#
# *** DO-NOT-FIX NOTE — READ BEFORE "CORRECTING" THE SOURCING BELOW. ***
# This test SPLITS its oracle sourcing on purpose, and the split is load-bearing:
#   (a) the FIRING fixtures (literal -> expected token) are HAND-WRITTEN, and MUST STAY so;
#   (b) the VOCABULARY invariant is DERIVED from KW_BODY, and MUST STAY so.
# This file carries a loud precedent immediately above (`ci-deploy.test.sh` › T-5B-16's oracle note) reading "the oracle is
# DERIVED from the SUT, never hand-copied". That precedent is CORRECT and applies to (b). It does
# NOT apply to (a), and applying it there destroys this test:
#   deriving a FIRING fixture from KW_BODY feeds the arm's own literal back into itself, so a
#   TYPO'D arm (`*'cannot allocat memory'*`) matches its own typo and the test goes GREEN WITH THE
#   BUG. Measured, not reasoned: that is exactly what a derived fixture does here.
# Two reviewers gave opposite guidance on this and both were right about different assertions.
# The measurement settled it. If you are here to unify the sourcing: don't — you would be
# re-introducing the defect this note exists to prevent.
#
# (b) must be derived because it has to span arm #17 — the arm nobody has written yet. No
# hand-written member list can.
echo "--- #6565 T-5B-20: every errno arm fires with its own token; kw vocabulary stays closed ---"
TOTAL=$((TOTAL + 1))
T20_LIB=$(mktemp)
printf '%s\n' "$KW_BODY" > "$T20_LIB"
# shellcheck disable=SC1090
source "$T20_LIB"
T20_BAD=""
T20_N=0
# HAND-WRITTEN (see the DO-NOT-FIX note): each pair is (a real docker stderr shape carrying the
# errno, the token that arm must emit). The errno strings are the MEASURED `syscall.Errno.Error()`
# renderings (Go 1.21.6, /work Phase 0) — Go renders them lowercase; C `strerror` capitalizes.
# Each fixture carries a credential canary so an arm that splices its input fails the closed-form
# oracle below. Synthesized shapes only, split so no contiguous token literal exists in source
# (`cq-test-fixtures-synthesized-only` + GitHub push protection).
T20_CANARY="SENTINEL_LEAK_CANARY_errno pw=dckr_pat_""CCCCCCCCCCCCCCCCCCCCCCCCCCC user=deploy-bot"
T20_PAIRS=(
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: cannot allocate memory ${T20_CANARY}|enomem"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: read-only file system ${T20_CANARY}|erofs"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: no such file or directory ${T20_CANARY}|enoent"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: invalid argument ${T20_CANARY}|einval"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: input/output error ${T20_CANARY}|eio"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: operation not permitted ${T20_CANARY}|eperm"
)
if ! declare -F _login_kw >/dev/null; then
  FAIL=$((FAIL + 1)); echo "  FAIL: could not source _login_kw (fixture error, not a code defect)"
else
  for _pair in "${T20_PAIRS[@]}"; do
    _fixture="${_pair%|*}"
    _want="${_pair##*|}"
    _got="$(_login_kw "$_fixture")"
    T20_N=$((T20_N + 1))
    # The arm must FIRE (its token present) ...
    case "$_got" in
      *"${_want},"*) : ;;
      *) T20_BAD="${T20_BAD}\n    arm '${_want}' did NOT fire; kw='${_got}'" ;;
    esac
    # *** ... and must fire ONLY on its OWN errno. THIS IS THE NEGATIVE ORACLE — do not drop it. ***
    # Without it this test is vacuous against the harm it exists to prevent. MEASURED: loosening the
    # enomem arm to `*'.docker/config.json'*` makes it fire on ALL SIX fixtures (they share the
    # `error saving credentials: open /home/deploy/.docker/config.json…` prefix) and the FULL SUITE
    # stays BYTE-IDENTICAL to control — not one assertion moves. A positive-only oracle is true of
    # the correct implementation AND of the broken one; that is the #6497 shape exactly
    # (`2026-07-16-a-mutation-battery-only-covers-what-you-mutate.md`).
    # The harm is the one `_login_kw`'s own header names — "in an arm it mis-routes the operator":
    # every H-C disk-full event would report `enomem`, and "which errno" is this round's ONLY question.
    # Scoped to the six ERRNO tokens on purpose: `errsaving` legitimately fires on all six (shared
    # prefix), so a blanket "no other token" assertion would be wrong. Only these six are exclusive.
    for _other in "${T20_PAIRS[@]}"; do
      _onot="${_other##*|}"
      [[ "$_onot" == "$_want" ]] && continue
      case "$_got" in
        *"${_onot},"*) T20_BAD="${T20_BAD}\n    ARM TOO LOOSE: the '${_want}' fixture ALSO fired '${_onot}' — kw='${_got}'. An arm matching something the fixtures SHARE (the config.json path, the 'error saving credentials' prefix) mis-routes every other errno to this token." ;;
      esac
    done
    # ... and the output must stay closed-form: comma-joined lowercase literals, nothing else.
    # Any Form-A splice emits a colon/space/slash/quote from the fixture and fails this.
    if ! [[ "$_got" =~ ^([a-z]+,)*$ ]]; then
      T20_BAD="${T20_BAD}\n    arm '${_want}' emitted a NON-closed-form value: '${_got}'"
    fi
  done
  # *** CARDINALITY PARITY — this is what gives the HAND-WRITTEN family (a) teeth against arm #17. ***
  # The DO-NOT-FIX note concedes (a) cannot span arm #17, and until this check nothing guarded that
  # gap. MEASURED: a typo'd 7th Form-B arm (`*'devic or resource busy'*` -> `printf 'ebusy,'`) lands,
  # never fires, and the suite PASSES — while the PASS line advertises the dead arm in its member
  # count as if it were reassurance.
  # This is a COUNT parity, never a derivation: no literal is fed back into its own oracle, so the
  # DO-NOT-FIX note is untouched. A new errno arm goes RED until someone HAND-WRITES its fixture —
  # which is exactly the intent, and the only way (a) can cover an arm nobody has written yet.
  # NOTE this deliberately wants the OPPOSITE of T-5B-16's floor policy ("the floor is deliberately
  # below that so adding an arm does not false-FAIL"): correct there, wrong here. For the errno
  # family a new un-fixtured arm MUST false-FAIL — an unfixtured probe is a silent dead probe.
  T20_ARM_N="$(printf '%s\n' "$KW_BODY" | awk '/--- INFERRED/{f=1;next} /--- FALSIFIED/{f=0} f' \
    | sed 's/#.*$//' | grep -cE "printf '[a-z]+,'")"
  if [[ "$T20_ARM_N" -ne "${#T20_PAIRS[@]}" ]]; then
    T20_BAD="${T20_BAD}\n    ERRNO ARM/FIXTURE PARITY: ${T20_ARM_N} errno arm(s) in _login_kw but ${#T20_PAIRS[@]} hand-written fixture(s) here. A new arm needs a HAND-WRITTEN (literal, token) pair — do NOT derive it from KW_BODY (see the DO-NOT-FIX note): a derived fixture feeds the arm's own typo back into its oracle and passes green WITH the bug."
  fi

  # ---- DERIVED invariants (see the DO-NOT-FIX note). These span arm #17. ----
  #
  # AC4 — THE ALPHABET INVARIANT, and the reason this family must be derived rather than listed.
  # It is a SECURITY property, not tidiness: `_login_kw`'s arms are the only code that pattern-
  # matches against raw stderr, and stderr can contain a pull token. So an arm literal containing a
  # character OUTSIDE the credential alphabet — a space, a hyphen, a slash — is STRUCTURALLY
  # incapable of occurring inside a credential, and therefore incapable of firing on one. `kw` then
  # carries zero bits about token content, by construction rather than by review.
  # A future arm like `*'abc123'*` would silently break that: it could match INSIDE a token, and
  # `kw` would leak one bit per such arm. No hand-written member list can guard arm #17 — only a
  # derivation from the body can. This is exactly why (b) is derived and (a) is not.
  #
  # THE ALPHABET IS `[A-Za-z0-9_]`, AND THE UNDERSCORE IS LOAD-BEARING — do not "tidy" it out.
  # zot alone would justify the narrower `[A-Za-z0-9]` (`zot-registry.tf` › `random_password.zot_pull`
  # is `length = 40`, `special = false` — verified, not assumed). But BOTH GHCR PAT formats carry an
  # underscore (`ghp_…`, `github_pat_…`), so under the narrower alphabet an arm literal like
  # `*'_pat_1'*` reads as "safe" while matching INSIDE a PAT — measured at ~5.9 bits about the PAT
  # body's first character, passing the invariant. The union is the only sound choice while either
  # credential can reach this function. (This is the same unverified-GHCR-claim the `_login_hatch`
  # header explicitly warns against — "Do NOT restate 40 for GHCR: the repo disagrees with itself" —
  # arriving in a test comment instead. The security property must hold under EITHER PAT format.)
  #
  # Anchored on the `case` MATCH FORM (`*'…'*`), never a bare token, so prose in a comment cannot
  # inject a member (`cq-assert-anchor-not-bare-token`).
  T20_LITERALS="$(printf '%s\n' "$KW_BODY" | grep -vE '^[[:space:]]*#' | sed 's/#.*$//' | grep -oE "\*'[^']+'\*" | sed "s/^\*'//; s/'\*$//")"
  T20_LIT_N="$(printf '%s\n' "$T20_LITERALS" | grep -c .)"
  # Minimum-cardinality guard: an extraction that silently returned zero would make every
  # invariant below VACUOUS — the empty-source trap this file's own bash gates warn about. 16 =
  # 7 measured + 6 inferred errno + 3 falsified.
  if [[ "$T20_LIT_N" -lt 16 ]]; then
    T20_BAD="${T20_BAD}\n    arm-literal extraction returned ${T20_LIT_N} (expected >=16: 7 measured + 6 errno + 3 falsified) — the invariants below would be vacuous"
  fi
  while IFS= read -r _lit; do
    [[ -z "$_lit" ]] && continue
    # (i) AC4: must contain a character outside the credential alphabet, so it cannot match
    # credential content. See the underscore note above.
    if [[ ! "$_lit" =~ [^A-Za-z0-9_] ]]; then
      T20_BAD="${T20_BAD}\n    ALPHABET VIOLATION: arm literal '${_lit}' is pure [A-Za-z0-9_] — it could match INSIDE a pull token or a GHCR PAT, making kw a credential oracle"
    fi
  done <<< "$T20_LITERALS"
  # (ii) The emitted TOKEN vocabulary stays closed-form: comma-terminated lowercase. A future arm
  # emitting `Enomem,` or `enomem:` breaks the `^([a-z]+,)*$` oracle that T-5B-16's fuzz and this
  # test both rely on. Derived for the same arm-#17 reason.
  T20_VOCAB="$(printf '%s\n' "$KW_BODY" | grep -vE '^[[:space:]]*#' | sed 's/#.*$//' | grep -oE "printf '[a-zA-Z]+,'" | grep -oE "'[a-zA-Z]+,'" | tr -d "',")"
  T20_VOCAB_N="$(printf '%s\n' "$T20_VOCAB" | grep -c .)"
  if [[ "$T20_VOCAB_N" -lt 16 ]]; then
    T20_BAD="${T20_BAD}\n    kw token extraction returned ${T20_VOCAB_N} members (expected >=16)"
  fi
  # (iii) SHARP EDGE #1, CLOSED HERE — the errno literals must be LOWERCASE.
  # Scoped to the INFERRED errno block on purpose: a file-wide "every literal is lowercase" is
  # UNSHIPPABLE, because main's own arms carry `non-TTY device` and `Cannot connect to the Docker
  # daemon`. The plan asserted the file-wide form and claimed it "closes" the capitalized-copy
  # class; it does not, and the residual was measurably OPEN — `Cannot allocate memory` (the C
  # `strerror(3)` rendering, which is what issue 6565's own analysis quotes) passes the alphabet
  # check (it contains spaces) and never reaches the token check (that reads `printf` tokens, not
  # literals). So the one arm most likely to be copied from the issue text was unguarded.
  # Go renders errno strings LOWERCASE (`syscall.Errno.Error()`, measured); C `strerror`
  # capitalizes. A capitalized arm never matches Go-produced docker stderr — it is a silent dead
  # probe, exactly the "confidently-wrong arm" the hatch's header says `kw` exists to expose.
  # Derived from the block, not from T20_PAIRS, so it spans the SEVENTH errno arm too.
  T20_ERRNO_LITS="$(printf '%s\n' "$KW_BODY" | awk '/--- INFERRED/{f=1;next} /--- FALSIFIED/{f=0} f' \
    | grep -vE '^[[:space:]]*#' | sed 's/#.*$//' | grep -oE "\*'[^']+'\*" | sed "s/^\*'//; s/'\*$//")"
  T20_ERRNO_N="$(printf '%s\n' "$T20_ERRNO_LITS" | grep -c .)"
  if [[ "$T20_ERRNO_N" -lt 6 ]]; then
    T20_BAD="${T20_BAD}\n    INFERRED-block extraction returned ${T20_ERRNO_N} errno literal(s) (expected >=6) — the lowercase invariant below would be vacuous; did the '--- INFERRED' / '--- FALSIFIED' markers move?"
  fi
  while IFS= read -r _elit; do
    [[ -z "$_elit" ]] && continue
    if [[ "$_elit" =~ [A-Z] ]]; then
      T20_BAD="${T20_BAD}\n    SHARP EDGE #1: errno literal '${_elit}' contains an uppercase char — Go renders errno strings lowercase, so this arm can NEVER match real docker stderr (a silent dead probe). Did it get copied from a C strerror(3) table?"
    fi
  done <<< "$T20_ERRNO_LITS"
  # (iv) *** THE CROSS-CHECK THAT MAKES (i) NON-FAIL-OPEN. Do not remove it as redundant. ***
  # (i) is only as good as its extraction, and the extraction is faithful ONLY to the single-quoted
  # `case` arm (`*'…'*`). Three ordinary shapes EVADE it — MEASURED, each with a live credential
  # oracle installed and (i) reporting GREEN:
  #     case "${1:-}" in *"abc123"*) printf 'dq,' ;; esac      -> evades (double-quoted)
  #     case "${1:-}" in *abc123*)   printf 'unq,' ;; esac     -> evades (unquoted)
  #     [[ "${1:-}" == *abc123* ]] && printf 'br,'             -> evades ([[ ]] instead of case)
  # Against the unquoted mutant: `kw='unq,'` when the token contained `abc123` and `kw=''` when it
  # did not — one bit of TOKEN CONTENT shipped to Better Stack unscrubbed. The `>=16` cardinality
  # guard cannot catch it (the count stays 16).
  # The fix needs no new extraction to maintain, because the test ALREADY HELD the evidence and was
  # not looking at it: in all three mutations the VOCAB extraction counted 17 while the LITERAL
  # extraction counted 16 — the derivation saw the arm; only (i) was blind to it.
  # So: every EMITTING arm must contribute at least one extracted MATCH-FORM. A shape (i) cannot
  # read shows up here as a token with no literal behind it. Verified not to false-positive on a
  # legitimate `|`-alternation arm (which yields 2 literals for 1 token: 18 >= 17, green).
  if [[ "$T20_LIT_N" -lt "$T20_VOCAB_N" ]]; then
    T20_BAD="${T20_BAD}\n    AC4 FAIL-OPEN: ${T20_VOCAB_N} emitting arm(s) but only ${T20_LIT_N} readable match-form(s) — at least one arm uses a shape the alphabet check CANNOT read (double-quoted / unquoted / [[ ]]), so it is UNGUARDED and may match inside a credential. Write the arm as case \"\${1:-}\" in *'literal'*) or extend the extraction."
  fi
  while IFS= read -r _member; do
    [[ -z "$_member" ]] && continue
    if ! [[ "$_member" =~ ^[a-z]+$ ]]; then
      T20_BAD="${T20_BAD}\n    kw token '${_member}' is not lowercase-alpha — breaks the closed-form oracle"
    fi
  done <<< "$T20_VOCAB"
  if [[ -z "$T20_BAD" ]]; then
    PASS=$((PASS + 1))
    # Word this precisely: the lowercase claims cover the emitted TOKENS (all 16) and the INFERRED
    # errno LITERALS (6) — NOT every arm literal (main's own `non-TTY device` / `Cannot connect …`
    # are legitimately capitalized). A looser PASS string makes the green CI log a third artifact
    # asserting an invariant that does not exist.
    echo "  PASS: all ${T20_N} errno arms fire with their own token; ${T20_VOCAB_N} kw TOKENS closed + lowercase; ${T20_ERRNO_N} INFERRED errno LITERALS lowercase (Sharp Edge #1); every arm literal outside [A-Za-z0-9_] (AC4) and readable by the alphabet check"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: errno arm / kw vocabulary drift:"
    printf "%b\n" "$T20_BAD"
  fi
fi
rm -f "$T20_LIB"

# T-5B-21 (#6565, D7): `errno_chars` — the field that bounds ALL ~130 errnos in ONE round.
#
# WHY THIS FIELD EXISTS, in one measurement: the six arms above answer only "is it ENOMEM?".
# Under the round's own 22-char arithmetic ONLY ENOMEM fits (measured: ENOMEM 22, EPERM 23,
# EROFS 21, EIO 18, EINVAL 16, ENOENT 25), so the other five fire only if the premise is WRONG —
# and if it is wrong, six guesses cover ~5% of ~130 errnos. `errno_chars` tests the premise
# instead of assuming it.
#
# THE PROPERTY THAT MAKES IT WORTH TWO LINES (measured at /work, not reasoned): `errno_chars` is
# INVARIANT under docker's uint32 temp suffix. The observed `stderr_chars` was 96 on zot and 97 on
# ghcr, and it took arithmetic to conclude those were the IDENTICAL error with a 9- vs 10-digit
# suffix. `errno_chars` reports 22 for BOTH. It skips the inference the round was built to make.
#
# NO-ECHO: this is a LENGTH, exactly like `stderr_chars` beside it — never content. The residual
# argument is RE-CONFIRMED here, not inherited from `stderr_chars` (D7 narrows the segment, so
# inheriting would be unearned): a fixed-length token substituted into the final colon segment
# yields a CONSTANT length regardless of its value, so the channel carries zero bits about token
# content — the property turns on fixed-ness, not on any particular number. A username landing in
# that segment costs `len(username)`, which is the SAME already-accepted residual `stderr_chars`
# carries (`ci-deploy.sh` › `_login_hatch` header: a declared non-secret constant / the public
# package owner). The narrowing does not create a new channel.
echo "--- #6565 T-5B-21: errno_chars is emitted, and is invariant under docker's uint32 temp suffix ---"
TOTAL=$((TOTAL + 1))
T21_BAD=""
# Source the REAL hatch body (with its emitter dependencies), same technique and same rationale as
# T-5B-16: `_login_hatch` is pure `case`/`printf` plus a `|| true`-guarded `docker --version`, so
# the extracted body IS the SUT — and driving a full deploy per fixture costs minutes each.
T21_LIB=$(mktemp)
HATCH_BODY="$(awk '/^_login_hatch\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
{ printf '%s\n' "$KW_BODY"; printf '%s\n' "$TOK_BODY"; printf '%s\n' "$HATCH_BODY"; } > "$T21_LIB"
# shellcheck disable=SC1090
source "$T21_LIB"
if [[ -z "$HATCH_BODY" ]] || ! declare -F _login_hatch >/dev/null; then
  T21_BAD="${T21_BAD}\n    could not source the real _login_hatch (fixture error, not a code defect)"
fi
# The EXACT observed production shape, at both measured suffix widths (9 and 10 digits; 11 is
# impossible for a uint32). These reproduce stderr_chars 96 and 97 — the two live datums.
T21_E9="error saving credentials: open /home/deploy/.docker/config.json123456789: cannot allocate memory"
T21_E10="error saving credentials: open /home/deploy/.docker/config.json1234567890: cannot allocate memory"
T21_H9="$( ( _login_hatch "$T21_E9" 0 1 ) || true )"
T21_H10="$( ( _login_hatch "$T21_E10" 0 1 ) || true )"
# The field must exist at all.
case "$T21_H9" in
  *errno_chars=*) : ;;
  *) T21_BAD="${T21_BAD}\n    errno_chars absent from the hatch emit: '${T21_H9}'" ;;
esac
_t21_field() { printf '%s' "$1" | grep -oE 'errno_chars=[0-9]+' | cut -d= -f2; }
T21_N9="$(_t21_field "$T21_H9")"
T21_N10="$(_t21_field "$T21_H10")"
# Pin the two live datums: the shapes must reproduce the OBSERVED stderr_chars, or the fixture has
# drifted from production and every conclusion below is about a different string.
case "$T21_H9"  in *'stderr_chars=96 '*) : ;; *) T21_BAD="${T21_BAD}\n    9-digit fixture no longer reproduces the observed stderr_chars=96" ;; esac
case "$T21_H10" in *'stderr_chars=97 '*) : ;; *) T21_BAD="${T21_BAD}\n    10-digit fixture no longer reproduces the observed stderr_chars=97" ;; esac
# THE POINT: same errno, different suffix width -> stderr_chars MOVES (96 vs 97), errno_chars does NOT.
if [[ "$T21_N9" != "22" ]]; then
  T21_BAD="${T21_BAD}\n    errno_chars=${T21_N9:-<empty>} for the 9-digit shape; expected 22 (measured len('cannot allocate memory'))"
fi
if [[ "$T21_N9" != "$T21_N10" ]]; then
  T21_BAD="${T21_BAD}\n    errno_chars NOT invariant under the temp suffix: 9-digit=${T21_N9:-<empty>} 10-digit=${T21_N10:-<empty>} (this invariance IS the field's reason to exist)"
fi
# Degenerate input: no ': ' anywhere -> the segment is the whole string, so errno_chars ==
# stderr_chars. Not a defect; it is how "there was no colon segment" reports itself.
T21_HND="$( ( _login_hatch "unauthorized" 0 1 ) || true )"
if ! [[ "$T21_HND" == *'stderr_chars=12 '* && "$T21_HND" == *'errno_chars=12'* ]]; then
  T21_BAD="${T21_BAD}\n    no-colon input should render errno_chars == stderr_chars (12); got: '${T21_HND}'"
fi
# Empty stderr -> 0, and must not abort.
T21_HE="$( ( _login_hatch "" 0 1 ) || true )"
case "$T21_HE" in *'errno_chars=0'*) : ;; *) T21_BAD="${T21_BAD}\n    empty stderr should render errno_chars=0; got: '${T21_HE}'" ;; esac
# NO-ECHO, behaviourally: a canary in the final colon segment must move only the INTEGER, never
# appear in the emit. This is the assertion that would catch a `%s`-splice regression of the field.
T21_CANARY="dckr_pat_""DDDDDDDDDDDDDDDDDDDDDDDDDDD"
T21_HC="$( ( _login_hatch "error saving credentials: open /x: ${T21_CANARY}" 0 1 ) || true )"
case "$T21_HC" in
  *"$T21_CANARY"*) T21_BAD="${T21_BAD}\n    LEAK: the hatch echoed the final-segment canary: '${T21_HC}'" ;;
esac
# *** THE POSITIVE CONTROL — and the assertion that kills the hardcode. Do not drop either half. ***
# Two jobs in one line:
#  (1) The canary check above is ABSENCE-ONLY, and an absence-only assertion is vacuous without a
#      positive control: if `_login_hatch` ever aborted, `$T21_HC` would be EMPTY, the canary
#      "wouldn't be there", and it would PASS while measuring nothing.
#  (2) It falsifies a hardcode. MEASURED: every other assertion in this test is satisfied by
#          _errseg="${_e:$(( ${#_e} > 22 ? ${#_e}-22 : 0 ))}"      # i.e. "always 22"
#      which reports 22 for EVERY errno — eperm 23, erofs 21, eio 18, einval 16, enoent 25 all
#      become 22. The field whose entire purpose is "bounds ALL ~130 errnos in ONE round" collapses
#      to a constant, and the test that exists to prove it stays green. Root cause: everything above
#      feeds exactly ONE errno (22 chars), so 22 is indistinguishable from a constant.
#      This fixture's final segment is 36 chars, so it separates them: real -> 36, hardcode -> 22.
# (The naive `${_e: -22}` hardcode is already killed by the no-colon=12 case above — bash does not
# clamp negative offsets, so it yields 0, not 12. That degenerate case is doing real work; keep it.)
T21_SEGLEN="${#T21_CANARY}"
case "$T21_HC" in
  *"errno_chars=${T21_SEGLEN} "*|*"errno_chars=${T21_SEGLEN}") : ;;
  *) T21_BAD="${T21_BAD}\n    errno_chars is not tracking the segment: expected ${T21_SEGLEN} for a ${T21_SEGLEN}-char final segment, got '${T21_HC}'. If this reads 22, errno_chars is HARDCODED/clamped rather than measured — the field is then a constant, not a bound on the errno set." ;;
esac
# Length-fidelity across the WHOLE measured set, not one sample. The six lengths are the SUT's own
# comment's claim (`ci-deploy.sh` › `_login_kw`: enomem 22, eperm 23, erofs 21, eio 18, einval 16,
# enoent 25 — Go 1.21.6 `syscall.Errno.Error()`); this is what makes that claim checkable rather
# than decorative, and it is what a one-errno oracle structurally cannot do.
for _el in "cannot allocate memory|22" "operation not permitted|23" "read-only file system|21" \
           "input/output error|18" "invalid argument|16" "no such file or directory|25"; do
  _elit="${_el%|*}"; _elen="${_el##*|}"
  _eh="$( ( _login_hatch "error saving credentials: open /home/deploy/.docker/config.json123456789: ${_elit}" 0 1 ) || true )"
  case "$_eh" in
    *"errno_chars=${_elen} "*) : ;;
    *) T21_BAD="${T21_BAD}\n    errno_chars wrong for '${_elit}': expected ${_elen} (measured via go1.21.6 syscall.Errno.Error()), got '${_eh}'" ;;
  esac
done
if [[ -z "$T21_BAD" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: errno_chars=22 for both live datums (stderr_chars 96 AND 97) — invariant under the uint32 suffix, no echo"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: errno_chars drift:"
  printf "%b\n" "$T21_BAD"
fi
rm -f "$T21_LIB"

# =============================================================================================
# #7095 — a failed Doppler READ must say so, instead of being renamed "pre-provisioning"
# =============================================================================================
# The 2026-07-30 P1: web-1's boot-baked Doppler service token was revoked. `ci-deploy.sh` still
# presented it, so `doppler secrets get ZOT_REGISTRY_URL` returned nothing, the zot gate read
# that EMPTY as the dark-launch/pre-provisioning state, never contacted zot at all, and fell
# through to an unauthenticated GHCR pull of a PRIVATE package → auth_denied →
# image_pull_failed. Eight consecutive releases failed this way and every one read as "the known
# incident", because they all shared that one reason string.
#
# The generalisable rule (plan 1.3b): ABSENCE OF A VALUE MUST NEVER SILENTLY SELECT A CODE PATH.
# `dark, pre-provisioning` now requires an explicit positive sentinel — there is genuinely no
# credential to ask WITH. Empty-when-a-token-was-present is reported as the read failure it is.
#
# Scope note (R25): this section is OBSERVABILITY ONLY. `zot_gate_and_login` is documented
# "Fail-open: never aborts the deploy", so a cold-boot deploy proceeds when Doppler answers
# empty. (cloud-init no longer bakes /etc/default/soleur-ghcr-read: #8036 1c retired its reader
# here and #8036 1d stopped fresh hosts writing it.) T-7095-6 pins that contract: same control
# flow, but it now says why.
echo ""
echo "--- #7095: a failed Doppler read is self-reporting (not 'pre-provisioning') ---"

# Runs a full deploy with the journald sink captured. $2 is eval'd AFTER DOPPLER_TOKEN is
# exported, so a fixture may `unset DOPPLER_TOKEN` (T-7095-5 needs exactly that). Returns the
# deploy's own exit code — T-7095-6's whole assertion is that it is still 0.
run_deploy_cred_capture() {
  local logger_file="$1" extra="${2:-}"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    # Default: NO baked GHCR cred file, so the prelude's "baked file absent + doppler
    # empty/unavailable" branch is the one under test. T-7095-6 overrides this.
    export SOLEUR_GHCR_READ_FILE="$MOCK_DIR/no-such-baked-cred-file"
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    eval "$extra"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1
  )
}

# Shared shape assertion. EVERY negative here is paired with a positive control on the SAME
# capture (R26): "must NOT emit `dark, pre-provisioning`" is satisfied by any fixture that
# aborts early — INCLUDING unmodified ci-deploy.sh — so on its own it can pass on a broken
# system. The positive half is what makes the absence mean something.
assert_cred_fail_shape() {
  local label="$1" fixture="$2" want_rc="$3" want_empty="$4"
  TOTAL=$((TOTAL + 1))
  local d f bad=""
  d=$(mktemp -d); f="$d/logger.txt"; : > "$f"
  run_deploy_cred_capture "$f" "$fixture" || true
  local cred_line gate_line
  cred_line="$(grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$f" 2>/dev/null | grep -F 'secret=ZOT_REGISTRY_URL' | sed -n '1p')"
  gate_line="$(grep -F 'ZOT_GATE: doppler read FAILED' "$f" 2>/dev/null | sed -n '1p')"
  # POSITIVE 1 — the observation marker exists and carries BOTH measured fields.
  [[ -n "$cred_line" ]] || bad="${bad}\n    no SOLEUR_DEPLOY_CRED_FAIL line for secret=ZOT_REGISTRY_URL"
  case "$cred_line" in
    *"rc=${want_rc} empty=${want_empty}"*) : ;;
    *) bad="${bad}\n    expected 'rc=${want_rc} empty=${want_empty}' on the cred line; got: '${cred_line:-<absent>}'" ;;
  esac
  # POSITIVE 2 — the gate says the host cannot read its own credential source. This is the
  # line whose absence made eight consecutive failures unreadable.
  [[ -n "$gate_line" ]] || bad="${bad}\n    no 'ZOT_GATE: doppler read FAILED' line"
  case "$gate_line" in
    *"rc=${want_rc} empty=${want_empty}"*) : ;;
    *) bad="${bad}\n    expected 'rc=${want_rc} empty=${want_empty}' on the gate line; got: '${gate_line:-<absent>}'" ;;
  esac
  case "$gate_line" in
    *"NOT pre-provisioning"*) : ;;
    *) bad="${bad}\n    gate line must say NOT pre-provisioning; got: '${gate_line:-<absent>}'" ;;
  esac
  # NEGATIVE (paired with both positives above) — the lie is gone.
  if grep -qF 'dark, pre-provisioning' "$f" 2>/dev/null; then
    bad="${bad}\n    still claims 'dark, pre-provisioning' while a DOPPLER_TOKEN was present"
  fi
  if [[ -z "$bad" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: ${label} → SOLEUR_DEPLOY_CRED_FAIL rc=${want_rc} empty=${want_empty} + gate says NOT pre-provisioning"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: ${label}"
    printf "%b\n" "$bad"
    echo "        journald:"; grep -E 'ZOT_GATE|PRELUDE|SOLEUR_DEPLOY_CRED_FAIL' "$f" 2>/dev/null | sed 's/^/          /' | head -10
  fi
  rm -rf "$d"
}

# T-7095-1 — rc=0 with EMPTY stdout, asserted FIRST because it is the MORE LIKELY real shape
# and was entirely unmeasured. Evidence it may be this incident: the host's vector.service runs
# `doppler run … -- vector` off the SAME dead EnvironmentFile and Better Stack kept receiving
# rows throughout, so `doppler run` still EXECS on this credential. A test that only asserted a
# non-zero exit would be asserting a scenario that may not be the outage at all.
assert_cred_fail_shape "rc=0 + empty stdout (the unmeasured shape)" \
  'export MOCK_DOPPLER_GET_FAIL=empty' 0 1

# T-7095-2 — the non-zero shape, with stderr on the error channel.
assert_cred_fail_shape "non-zero exit with stderr" \
  'export MOCK_DOPPLER_GET_FAIL=rc; export MOCK_DOPPLER_GET_FAIL_STDERR="Doppler Error: Invalid Auth token"' 1 1

# --- #7095 R3 (F16): the credential-CONSUMPTION path -------------------------------------
# Zero coverage before this: the suite had 0 references to soleur-doppler-token, so nothing
# pinned that a hostile credential file cannot EXECUTE, that the token is actually overridden,
# or that an absent file is a no-op under `set -e`.
#
# The block is EXTRACTED FROM THE SHIPPED SOURCE and executed, rather than reached via a new
# env-var override in ci-deploy.sh. An override that redirects which credential file is read is
# a production surface, and adding one to test the code that reads a credential is the wrong
# trade. The path literal is asserted separately below, so the split is: this pins the LOGIC,
# that pins the PATH.
TOTAL=$((TOTAL + 1))
F16_D=$(mktemp -d)
# Extract verbatim, then rewrite ONLY the two path literals to the fixture.
sed -n '/^if \[ -r \/etc\/default\/soleur-doppler-token \]; then$/,/^fi$/p' "$DEPLOY_SCRIPT" \
  > "$F16_D/block.sh"
F16_LINES=$(grep -c . "$F16_D/block.sh" || echo 0)
if [[ "$F16_LINES" -lt 8 ]]; then
  FAIL=$((FAIL + 1))
  echo "  FAIL: F16 could not extract the credential parse block from ci-deploy.sh (got $F16_LINES lines) — this test would be vacuous"
else
  sed -i "s#/etc/default/soleur-doppler-token#$F16_D/cred#g" "$F16_D/block.sh"
  # (a) HOSTILE FILE MUST NOT EXECUTE. `.`-sourcing would run this; the parse loop must not.
  cat > "$F16_D/cred" <<'F16EOF'
DOPPLER_TOKEN=dp.st.prd.fromfile
SENTRY_PROJECT_ID=$(touch F16_PWNED)
SENTRY_PUBLIC_KEY=`touch F16_BACKTICK`
IGNORED_KEY=whatever
F16EOF
  F16_OUT=$( cd "$F16_D" && bash -c '
    set -euo pipefail
    DOPPLER_TOKEN=inherited-and-should-be-overridden
    SENTRY_PROJECT_ID=baked-value
    source ./block.sh
    printf "tok=%s proj=%s ignored=%s\n" "$DOPPLER_TOKEN" "$SENTRY_PROJECT_ID" "${IGNORED_KEY:-<unset>}"
  ' 2>&1 ) || F16_OUT="RC_FAIL: $F16_OUT"
  F16_BAD=""
  [[ -e "$F16_D/F16_PWNED"    ]] && F16_BAD="${F16_BAD}\n    CODE EXECUTION: \$(...) in the credential file RAN (F16_PWNED created)"
  [[ -e "$F16_D/F16_BACKTICK" ]] && F16_BAD="${F16_BAD}\n    CODE EXECUTION: backtick substitution in the credential file RAN"
  grep -qF 'proj=$(touch F16_PWNED)' <<<"$F16_OUT" \
    || F16_BAD="${F16_BAD}\n    the \$(...) value was not retained as a LITERAL (got: $F16_OUT)"
  # (b) the token must actually override what the unit exported — the whole point of the file.
  grep -qF 'tok=dp.st.prd.fromfile' <<<"$F16_OUT" \
    || F16_BAD="${F16_BAD}\n    DOPPLER_TOKEN was NOT overridden from the credential file (got: $F16_OUT)"
  # (c) an unrecognised key must not be imported (the case arm is an allowlist, not a filter).
  grep -qF 'ignored=<unset>' <<<"$F16_OUT" \
    || F16_BAD="${F16_BAD}\n    a non-allowlisted key was imported (got: $F16_OUT)"
  if [[ -z "$F16_BAD" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: credential file is PARSED not sourced — \$(...) and backticks stay literal, token overrides, stray keys ignored"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: credential consumption (F16):"; printf '%b\n' "$F16_BAD"
  fi
fi
# (d) absent file is a no-op under `set -e` — the guard is an `if`, not `[ -r … ] && …`, whose
#     exit status would abort the deploy. This is the regression that the exit gate caught once.
TOTAL=$((TOTAL + 1))
rm -f "$F16_D/cred"
if ( cd "$F16_D" && bash -c 'set -euo pipefail; source ./block.sh; exit 0' >/dev/null 2>&1 ); then
  PASS=$((PASS + 1)); echo "  PASS: absent credential file is a no-op under set -e (does not abort the deploy)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: absent credential file made the block exit non-zero under set -e — this aborts every deploy on a host that has not received the file yet"
fi
# (e) the PATH literal itself, since (a)-(d) run against a rewritten copy.
TOTAL=$((TOTAL + 1))
if grep -qxF 'if [ -r /etc/default/soleur-doppler-token ]; then' "$DEPLOY_SCRIPT" \
   && grep -qxF '  done < /etc/default/soleur-doppler-token' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1)); echo "  PASS: the shipped block reads /etc/default/soleur-doppler-token (path literal pinned)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: ci-deploy.sh no longer reads /etc/default/soleur-doppler-token at the expected literal — F16(a)-(d) are testing a path production does not use"
fi
rm -rf "$F16_D"

# _cet: the extracted sanitizer under test, shared by F14 below and the #8016 cases.
_cet() {
  # BOTH functions: _cred_err_tail calls _cred_redact_env_values, so extracting only the
  # former leaves the value arm undefined and every value-based case silently measures the
  # shape rules alone. (Measured: that is exactly what happened on the first run here.)
  # shellcheck disable=SC1090
  source /dev/stdin <<CETEOF
$(sed -n '/^_cred_redact_env_values()/,/^}/p' "$DEPLOY_SCRIPT")
$(sed -n '/^_cred_err_tail()/,/^}/p' "$DEPLOY_SCRIPT")
CETEOF
  _cred_err_tail "$1"
}

# --- #7095 R3 (F14): redaction MUST precede truncation, and it must be OBSERVABLE ---------
# The existing canary sits ~50 bytes from the end, i.e. wholly inside the 200-byte tail window,
# so truncate-first still hands the redactor a complete match and BOTH orderings pass. The
# property was argued in a comment and unobservable in the fixture.
#
# This canary STRADDLES the boundary: the `dp.st.` prefix sits >200 bytes from the end while the
# secret tail lands inside the window. Truncate-first would cut the prefix off, the redaction
# regex would no longer match, and the secret tail would survive into the emitted marker.
TOTAL=$((TOTAL + 1))
F14_TOKEN="dp.st.prd.$(printf 'S%.0s' $(seq 1 60))TAILMARKER"
F14_INPUT="$(printf 'A%.0s' $(seq 1 100))${F14_TOKEN}$(printf 'B%.0s' $(seq 1 160))"
# Extracted via _cet (defined just above), which sources BOTH helpers. The older
# `_cred_err_tail`-only extraction printed `_cred_redact_env_values: command not found` on
# every run once the value arm landed, and exercised the helper minus that arm.
F14_OUT=$(_cet "$F14_INPUT")
if [[ -n "$F14_OUT" ]] && ! grep -qF 'TAILMARKER' <<<"$F14_OUT"; then
  PASS=$((PASS + 1)); echo "  PASS: a boundary-straddling token is fully redacted — redaction provably precedes truncation"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: a token straddling the 200-byte boundary LEAKED its tail (TAILMARKER survived) — truncation ran before redaction, so a credential split by the window reaches journald"
  echo "        got: $F14_OUT"
fi

# --- #8016: _cred_err_tail's added rules, driven ONE AT A TIME -----------------------
# The probe purity scenario exercises all four added rules at once, so removing any single
# rule would still be caught by *some* assertion but by none specifically. These drive each
# rule alone, so a rule's removal reds its own case. Fixtures are synthesized and built by
# CONCATENATION -- a contiguous secret-shaped literal in this file trips GitHub Push
# Protection even though the value is fake.

_assert_cet_redacts() {
  local desc="$1" tok="$2"
  TOTAL=$((TOTAL + 1))
  local out; out="$(_cet "prefix $tok suffix")"
  if [[ -n "$out" ]] && ! grep -qF -- "$tok" <<<"$out"; then
    PASS=$((PASS + 1)); echo "  PASS: #8016 _cred_err_tail redacts $desc"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: #8016 _cred_err_tail redacts $desc"; echo "        got: $out"
  fi
}

# The alternation at the shape rule is SIX members, not one rule. Only two had cases, so
# narrowing it to `(ghp|whsec)` leaked Supabase / Doppler-personal / Slack / GitHub-OAuth
# tokens with the suite green. One case per member.
_CET_A1="sbp_";    _assert_cet_redacts "a Supabase service key"      "${_CET_A1}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_A2="dop_v1_"; _assert_cet_redacts "a Doppler personal token"    "${_CET_A2}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_A3="xoxb_";   _assert_cet_redacts "a Slack bot token"           "${_CET_A3}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_A4="gho_";    _assert_cet_redacts "a GitHub OAuth token"        "${_CET_A4}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_A5="sk_";     _assert_cet_redacts "a Stripe TEST key"           "${_CET_A5}test_AAAAAAAAAAAAAAAAAAAA"
_CET_A6="pk_";     _assert_cet_redacts "a Stripe publishable key"    "${_CET_A6}live_AAAAAAAAAAAAAAAAAAAA"
unset _CET_A1 _CET_A2 _CET_A3 _CET_A4 _CET_A5 _CET_A6

# OVER-REDACTION, with the shapes over-redaction actually eats. SENTINEL_LEAK_CANARY has no
# `.`, `:`, `/` or `ey`, so it is the shape LEAST exposed and cannot carry this alone. A
# missing-shared-object error is one of the likeliest real causes of a failing bwrap exec --
# an unanchored JWT rule ate `libkeyring.so.1` and destroyed exactly that diagnostic.
_assert_cet_preserves() {
  local desc="$1" text="$2"
  TOTAL=$((TOTAL + 1))
  local out; out="$(_cet "$text")"
  if [[ "$out" == *"$text"* ]]; then
    PASS=$((PASS + 1)); echo "  PASS: #8016 _cred_err_tail preserves $desc"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: #8016 _cred_err_tail preserves $desc"
    echo "        in : $text"; echo "        out: $out"
  fi
}
_assert_cet_preserves "a shared-object path"  'bwrap: cannot open /usr/lib/x86_64-linux-gnu/libkeyring.so.1'
_assert_cet_preserves "a dotted filename"     'error: /etc/keystore.p12.bak is unreadable'
_assert_cet_preserves "an image digest"       'ref sha256:abcdef0123456789abcdef0123456789'
_assert_cet_preserves "a host:port"           'dial tcp 10.0.1.30:5000 refused'
_assert_cet_preserves "an underscore ident"   'ask_live_migrations failed'

# THE VALUE-BASED ARM -- the most security-critical line added, and it had zero coverage.
# Deleting its call left the suite green. Drives the real ENV_FILE format, both sides of the
# 12-byte floor, and the <redacted:KEY> rendering.
# Asserts the NEGATIVE too: when redaction is expected, the secret value itself must be
# ABSENT from the output. A marker-present check alone is satisfied by a partial leak
# (`<redacted:DB_HOST>` beside a password in clear -- the ordering defect below), so the
# marker is necessary and the absence is what carries the security claim.
# $envline may be multi-line (literal newlines) to drive ordering and file-shape cases;
# a trailing newline is written unless $envline already ends without one and
# $6 == nonl (the unterminated-last-line case).
_assert_cet_env_value() {
  local desc="$1" envline="$2" probe="$3" expect_redacted="$4" secret="${5:-}" nl="${6:-}"
  TOTAL=$((TOTAL + 1))
  local d out; d=$(mktemp -d)
  if [[ "$nl" == nonl ]]; then printf '%s' "$envline" > "$d/envfile"; else printf '%s\n' "$envline" > "$d/envfile"; fi
  out="$(ENV_FILE="$d/envfile" _cet "$probe")"
  rm -rf "$d"
  local redacted=no; [[ "$out" == *"<redacted:"* ]] && redacted=yes
  local leaked=no; [[ -n "$secret" && "$out" == *"$secret"* ]] && leaked=yes
  if [[ "$redacted" == "$expect_redacted" && "$leaked" == no ]]; then
    PASS=$((PASS + 1)); echo "  PASS: #8016 value-arm $desc"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: #8016 value-arm $desc (expected redacted=$expect_redacted, got redacted=$redacted leaked=$leaked)"
    echo "        out: $out"
  fi
}
# BYOK is the case the shape rules structurally cannot reach: 64 bare hex, no prefix.
_assert_cet_env_value "redacts a bare-hex secret no shape rule can match" \
  'BYOK_ENCRYPTION_KEY=9f2c1a4e7b03d85f61ae92c47d0b3fa85c19e6d47b2fa0138ce74d9a5b60f21c' \
  'invalid environment variable: 9f2c1a4e7b03d85f61ae92c47d0b3fa85c19e6d47b2fa0138ce74d9a5b60f21c' yes \
  '9f2c1a4e7b03d85f61ae92c47d0b3fa85c19e6d47b2fa0138ce74d9a5b60f21c'
_assert_cet_env_value "redacts a hyphenated vendor key (sk-ant-, misses rule 2)" \
  'ANTHROPIC_API_KEY=sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAA' \
  'exec failed: sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAA rejected' yes 'sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAA'
# The floor is the boundary: 12 characters redacts, 11 does not. Both sides pinned at EXACTLY
# 12 and 11 -- the earlier "below" case used `production` (10), so a floor of 11 passed both.
_assert_cet_env_value "redacts a value AT the 12-char floor" \
  'SOME_TOKEN=abcdefghijkl' 'saw abcdefghijkl here' yes 'abcdefghijkl'
_assert_cet_env_value "PRESERVES an 11-char value just below the floor (no diagnostic shredding)" \
  'SOME_LABEL=abcdefghijk' 'saw abcdefghijk here' no
_assert_cet_env_value "PRESERVES a short value like NODE_ENV=production" \
  'NODE_ENV=production' 'NODE_ENV was production during the run' no
# ORDERING (review finding, #8026): a SHORT public value that is a substring of a LONGER
# secret, listed FIRST in the env file. Substituting in file order rewrites the composite so
# it no longer matches and the password ships in clear beside a `<redacted:DB_HOST>` marker
# certifying that redaction ran. Longest-first consumes the composite before its parts.
_assert_cet_env_value "consumes a composite secret before a shorter public substring of it" \
  $'DB_HOST=db.example.com\nDATABASE_URL=postgres://u:S3CR3TPASSW0RD@db.example.com/x' \
  'connect failed: postgres://u:S3CR3TPASSW0RD@db.example.com/x' yes 'S3CR3TPASSW0RD'
# FILE SHAPE: the last line of the env file has no trailing newline. `read` returns non-zero
# on it while still filling the variables; without the `|| [[ -n "$_k" ]]` guard that last
# secret is silently skipped and nothing reds.
_assert_cet_env_value "redacts the LAST entry of an env file with no trailing newline" \
  $'FIRST_KEY=aaaaaaaaaaaaaaaa\nLAST_KEY=zzzzzzzzzzzzzzzzzzzz' \
  'saw zzzzzzzzzzzzzzzzzzzz at the end' yes 'zzzzzzzzzzzzzzzzzzzz' nonl
# STRADDLE (value-arm analogue of F14): the env VALUE begins >200 chars from the end and its
# tail lands inside the 200-char window. The value arm must see the WHOLE value -- any clamp
# under (200 + value length) before the arm, or truncate-first, cuts the needle so it no longer
# matches and the secret's tail ships. Pinned: STRADDLETAIL must be absent from the output.
# Geometry: 150 A + 100-char value + 170 B = 420 chars; the window starts at 220, so the value
# (150..250) straddles it, and a pre-clamp of 230 (window start 190) cuts it too. After
# substitution the string is 343 chars and the 23-char marker sits wholly inside the window
# (a longer B pad bisects the marker itself, which is legal -- the runbook says so -- but would
# defeat the marker-present half of this assertion). Value length is what makes both hold.
_STRADDLE_VAL="$(printf 'S%.0s' $(seq 1 88))STRADDLETAIL"
_assert_cet_env_value "redacts an env value straddling the 200-char tail boundary" \
  "STRADDLE_KEY=${_STRADDLE_VAL}" \
  "$(printf 'A%.0s' $(seq 1 150))${_STRADDLE_VAL}$(printf 'B%.0s' $(seq 1 170))" yes 'STRADDLETAIL'
# KEY QUOTING: a `&` in a key name must render literally under bash 5.2+ patsub_replacement,
# not expand to the matched value inside the marker.
_assert_cet_env_value "renders a key containing & literally in the marker" \
  'K&AMP=abcdefghijklmn' 'saw abcdefghijklmn' yes 'abcdefghijklmn'

_CET_P1="sk_"; _assert_cet_redacts "a Stripe-shaped live key"   "${_CET_P1}live_AAAAAAAAAAAAAAAAAAAA"
_CET_P2="ey";  _assert_cet_redacts "a three-segment JWT"        "${_CET_P2}JhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.AAAAAAAAAAAA"
_CET_P3="whsec_"; _assert_cet_redacts "a webhook signing secret" "${_CET_P3}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_P4="ghp_";   _assert_cet_redacts "a GitHub PAT"             "${_CET_P4}AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
_CET_P5="dp.";    _assert_cet_redacts "a Doppler service token"  "${_CET_P5}st.AAAAAAAAAAAAAAAAAAAAAAAA"

# FAIL CLOSED. A sanitizer that dies mid-pipeline must NOT emit a partially sanitized value.
# Without pipefail the `||`-suspended errexit lets the helper return 0 carrying whatever the
# surviving stages produced -- i.e. it leaks exactly when its own machinery is broken.
#
# The stub shadows `tr`, NOT `sed`, and that choice is the whole test. `sed` is the LAST stage
# of the pipeline, so a failing `sed` sets the pipeline status with or without pipefail and the
# case passes either way -- measured: it survived a `set -o pipefail` deletion, i.e. it was
# vacuous. `tr` is stage 2, never last, so its death is observable ONLY through pipefail. That
# is also the shape of the real failure being guarded: a MID-pipeline tool death that leaves
# later stages returning 0 over partially sanitized bytes.
TOTAL=$((TOTAL + 1))
_CET_FCDIR=$(mktemp -d)
cat > "$_CET_FCDIR/tr" <<'FCTR'
#!/bin/bash
exit 3
FCTR
chmod +x "$_CET_FCDIR/tr"
_CET_FC_TOKEN="dp.""st.SHOULDNEVERAPPEAR"
# Extract the function body with the REAL PATH first, then scope the shadow to the call.
# The shadow must reach the function's own pipeline and nothing else -- an earlier revision
# shadowed `sed`, which is what _cet's own extraction uses, so the function was never defined
# and the case failed for a reason that had nothing to do with the property.
_CET_FCSRC="$_CET_FCDIR/fn.sh"
{ sed -n '/^_cred_redact_env_values()/,/^}/p' "$DEPLOY_SCRIPT"
  sed -n '/^_cred_err_tail()/,/^}/p' "$DEPLOY_SCRIPT"; } > "$_CET_FCSRC"
_CET_FC_OUT=$(
  # shellcheck disable=SC1090
  source "$_CET_FCSRC"
  # STATE the ambient option rather than inheriting it. This block sits downstream of a
  # `set +e +o pipefail` ~2000 lines up; if a future edit re-enables pipefail before here,
  # the mutant and the original become indistinguishable and this case silently returns to
  # vacuity with no signal. Note the helper's own `set -o pipefail` is redundant on the
  # deploy path (ci-deploy.sh line 2 sets it) -- what this pins is that the helper is
  # self-sufficient when sourced into a shell that does NOT have it.
  set +o pipefail
  PATH="$_CET_FCDIR:$PATH"
  hash -r   # bash caches command paths; without this, tr may still resolve to the real binary
  _cred_err_tail "leak canary $_CET_FC_TOKEN"
)
if [[ "$_CET_FC_OUT" == "<sanitize_failed>" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: #8016 _cred_err_tail fails CLOSED on a mid-pipeline tool death"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: #8016 _cred_err_tail fails CLOSED on a mid-pipeline tool death"
  echo "        expected <sanitize_failed>, got: $_CET_FC_OUT"
fi
rm -rf "$_CET_FCDIR"
unset _CET_P1 _CET_P2 _CET_P3 _CET_P4 _CET_P5 _CET_FCDIR _CET_FC_TOKEN _CET_FC_OUT _CET_FCSRC

# T-7095-2c (#7095 R3, F11) — THE OTHER SIDE OF THE empty= TRANSFORM: non-zero rc WITH stdout.
# Until this case existed, every fixture that reached the marker reported empty=1 (`empty` gives
# rc=0/empty=1, `rc` gives rc=1/empty=1), so CRED_EMPTY was a one-valued constant and a hardcoded
# `empty=1` in the emitter passed the entire suite. rc and empty are INDEPENDENT axes — the whole
# point of emitting both is that rc=0/empty=1 is a different failure from rc=1/empty=0 — so the
# fixture set has to instantiate more than one member of the empty axis or the field is decorative.
assert_cred_fail_shape "non-zero exit WITH partial stdout (empty=0)" \
  'export MOCK_DOPPLER_GET_FAIL=rc_nonempty' 1 0

# T-7095-2b — the stderr CONTENT reaches journald. `2>/dev/null || true` threw this away at the
# read site, which is the whole reason the eight failures carried no cause.
TOTAL=$((TOTAL + 1))
T2B_D=$(mktemp -d); T2B_F="$T2B_D/logger.txt"; : > "$T2B_F"
run_deploy_cred_capture "$T2B_F" \
  'export MOCK_DOPPLER_GET_FAIL=rc; export MOCK_DOPPLER_GET_FAIL_STDERR="Doppler Error: Invalid Auth token"' || true
if grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T2B_F" 2>/dev/null | grep -cF 'Invalid Auth token' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: the doppler stderr tail rides the marker (it is no longer discarded)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the doppler stderr tail never reached journald"
  grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T2B_F" 2>/dev/null | sed 's/^/          /' | head -4
fi
rm -rf "$T2B_D"

# T-7095-3 — the err tail's THREE bounds, which are the entire secret-safety story: ≤200 bytes,
# control-characters stripped, and any `dp.st.`-prefixed substring redacted. journald tag
# `ci-deploy` is shipped off-box to Better Stack UNSCRUBBED (vector.toml allowlist), so this is
# a real credential boundary, exactly like the Sentry POST that T-5B-8 guards.
#
# The canary sits near the END of the stderr on purpose: if it sat at the front, TRUNCATION
# alone would drop it and the redaction assertion would pass while measuring nothing.
echo "--- #7095 T-7095-3: the err tail is bounded, control-stripped and dp.st.-redacted ---"
TOTAL=$((TOTAL + 1))
T3_CANARY="dp.st.prd.CANARY""SECRETVALUE7095"
T3_FILLER="$(printf 'F%.0s' {1..400})"
T3_STDERR="Doppler Error: ${T3_FILLER}${T3_CANARY}"$'\t'$'\a'" TAILSENTINEL7095"
T3_D=$(mktemp -d); T3_F="$T3_D/logger.txt"; : > "$T3_F"
run_deploy_cred_capture "$T3_F" \
  "export MOCK_DOPPLER_GET_FAIL=rc; export MOCK_DOPPLER_GET_FAIL_STDERR=\"\$T3_STDERR\"" || true
T3_LINE="$(grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T3_F" 2>/dev/null | grep -F 'secret=ZOT_REGISTRY_URL' | head -1)"
# `err="…"` is the LAST field on the line precisely so the payload is extractable without a parser.
T3_PAY="${T3_LINE#*err=\"}"; T3_PAY="${T3_PAY%\"}"
T3_BAD=""
# *** POSITIVE CONTROL. Without it every check below is vacuous: an EMPTY payload has no canary,
# no control characters and length 0, so a broken emitter that logged err="" would score a
# perfect pass on the three negatives. The sentinel is the LAST thing in the stderr, so its
# presence proves BOTH that the field is populated AND that the bound took the TAIL (a `head`-
# style bound would keep the filler and drop the sentinel).
case "$T3_LINE" in
  *'err="'*) : ;;
  *) T3_BAD="${T3_BAD}\n    no err=\"…\" field on the marker; got: '${T3_LINE:-<absent>}'" ;;
esac
case "$T3_PAY" in
  *TAILSENTINEL7095*) : ;;
  *) T3_BAD="${T3_BAD}\n    the payload is not the TAIL of the stderr (TAILSENTINEL7095 missing); got: '${T3_PAY}'" ;;
esac
# NEGATIVE 1 — the bound.
if (( ${#T3_PAY} > 200 )); then
  T3_BAD="${T3_BAD}\n    err payload is ${#T3_PAY} bytes, bound is 200"
fi
# NEGATIVE 2 — no control characters anywhere in the payload (TAB and BEL were both injected).
if printf '%s' "$T3_PAY" | LC_ALL=C grep -c >/dev/null '[[:cntrl:]]'; then
  T3_BAD="${T3_BAD}\n    err payload still carries control characters"
fi
# NEGATIVE 3 — the dp.st. secret is redacted, checked against the WHOLE sink and not just the
# one line (the scope half of the sanitized-marker-alongside-raw-sibling learning).
if grep -qF 'CANARY''SECRETVALUE7095' "$T3_F" 2>/dev/null; then
  T3_BAD="${T3_BAD}\n    LEAK: a dp.st.-prefixed token reached journald unredacted"
fi
if [[ -z "$T3_BAD" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: err tail ≤200B, control-stripped, dp.st.-redacted — and populated (${#T3_PAY}B)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: err tail hygiene:"; printf "%b\n" "$T3_BAD"
fi
rm -rf "$T3_D"

# T-7095-4, RE-POINTED by #8036 1c. It asserted that the prelude's GHCR read self-reports — a
# SOLEUR_DEPLOY_CRED_FAIL marker naming `secret=GHCR_READ_TOKEN`, alongside the
# `PRELUDE: GHCR_READ_{USER,TOKEN} not both present` skip line. Neither can be emitted: the
# prelude reads no GHCR secret and the skip line is deleted.
#
# The PROPERTY — a Doppler read that comes back with nothing must SAY SO, per secret, rather than
# leave a line asserting an unmeasured cause — is unchanged and still has live subjects: the three
# SENTRY_* reads. So the row follows the property to them rather than being deleted, and it gains
# the negative half 1c makes assertable: NO cred-fail marker may name a GHCR secret, because none
# is read. That negative is the part that would catch the read coming back.
echo "--- #7095 T-7095-4: the prelude's SENTRY_* reads are self-reporting, and no GHCR secret is read ---"
TOTAL=$((TOTAL + 1))
T4_D=$(mktemp -d); T4_F="$T4_D/logger.txt"; : > "$T4_F"
run_deploy_cred_capture "$T4_F" 'export MOCK_DOPPLER_GET_FAIL=empty' || true
T4_BAD=""
# POSITIVE — the marker names each SENTRY_* secret that came back empty. All three, not one: a
# single-secret assertion passes against a loop that reports only its first iteration.
for _t4s in SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY; do
  grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T4_F" 2>/dev/null | grep -cF "secret=$_t4s" >/dev/null \
    || T4_BAD="${T4_BAD}\n    no SOLEUR_DEPLOY_CRED_FAIL for secret=$_t4s"
done
unset _t4s
# NEGATIVE (#8036 1c) — no cred-fail marker may name a GHCR secret, because the prelude reads
# none. This is the half that catches the read being restored: a positive-only row would stay
# green with a GHCR_READ_TOKEN fetch quietly re-added beside the SENTRY_* loop.
if grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T4_F" 2>/dev/null | grep -cE 'secret=GHCR_READ_(USER|TOKEN)' >/dev/null; then
  T4_BAD="${T4_BAD}\n    a SOLEUR_DEPLOY_CRED_FAIL named a GHCR secret — the retired host-side read is back"
fi
if [[ -z "$T4_BAD" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: the prelude names every unreadable SENTRY_* secret, and reads no GHCR secret at all (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: prelude cred reporting:"; printf "%b\n" "$T4_BAD"
  grep -E 'PRELUDE|SOLEUR_DEPLOY_CRED_FAIL' "$T4_F" 2>/dev/null | sed 's/^/          /' | head -8
fi
rm -rf "$T4_D"

# T-7095-5 — the GENUINE pre-provisioning state keeps its wording. This is the other half of
# 1.3b: the fix must not simply delete the dark branch, it must make it require a positive
# sentinel. Here there is genuinely nothing to ask WITH (no DOPPLER_TOKEN) and no URL in the
# env, which is the one state that may still claim pre-provisioning.
# Green before AND after this change by construction — it is a regression guard on wording, not
# a RED-first test, and it is recorded as such rather than counted as evidence of the fix.
echo "--- #7095 T-7095-5: genuine pre-provisioning still reads as pre-provisioning ---"
TOTAL=$((TOTAL + 1))
T5_D=$(mktemp -d); T5_F="$T5_D/logger.txt"; : > "$T5_F"
run_deploy_cred_capture "$T5_F" 'unset DOPPLER_TOKEN' || true
T5_BAD=""
grep -qF 'dark, pre-provisioning' "$T5_F" 2>/dev/null \
  || T5_BAD="${T5_BAD}\n    the genuine unset-credential state lost its 'dark, pre-provisioning' wording"
if grep -qF 'ZOT_GATE: doppler read FAILED' "$T5_F" 2>/dev/null; then
  T5_BAD="${T5_BAD}\n    reported a READ FAILURE when there was no credential to read WITH"
fi
if [[ -z "$T5_BAD" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: no token + no URL → pre-provisioning; never mislabelled a read failure"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: pre-provisioning sentinel:"; printf "%b\n" "$T5_BAD"
  grep -E 'ZOT_GATE' "$T5_F" 2>/dev/null | sed 's/^/          /' | head -6
fi
rm -rf "$T5_D"

# T-7095-6 (R25) — THE FAIL-OPEN CONTRACT, NARROWED BY #8036 1c, and the narrowing is a real
# finding rather than a test detail. State it plainly.
#
# The contract as written was: a network-shaped Doppler read failure must still COMPLETE the
# deploy, loudly but completely, on the baked GHCR creds — because making a failed read terminal
# would hard-abort every deploy on a transient blip and make the documented cold-boot path
# unreachable. That is no longer achievable, and NOT because of a defect introduced here: the
# same failing read that degrades SENTRY_* also degrades ZOT_REGISTRY_URL, zot is the only
# registry since 1c, and there is no second one to complete on.
#
# THE CAPABILITY WAS ALREADY GONE, AND 1c ONLY MADE THE TEST AGREE WITH PRODUCTION. Completing
# "on the baked GHCR creds" required those creds to WORK; the GHCR read PAT has been revoked
# since 2026-07-29, so on the live fleet that path has produced a 401 and `image_pull_failed`
# for roughly eight weeks. This row passed only because the suite's mock serves GHCR pulls
# unconditionally — a fixture that outlived the thing it modelled. The honest residual is
# narrow and worth naming: on a host whose Doppler is blipping, a deploy now fails at the pull
# where before 2026-07-29 it would have completed. That capability was lost with the PAT.
#
# WHAT IS STILL FAIL-OPEN, and is what this row now pins: `prefetch_deploy_secrets` must not
# ABORT. A failed read must leave the baked values standing, report itself per secret, and let
# the script run on to the gate — the #7095 defect was an empty read blanking a good baked value
# and taking the host Sentry-dark, and THAT is intact. The deploy's terminal outcome is the
# registry's business now, and is asserted separately by the doppler state-reason rows.
echo "--- #7095 T-7095-6 (R25): a network-shaped read failure degrades LOUDLY without aborting the prelude ---"
TOTAL=$((TOTAL + 1))
T6_D=$(mktemp -d); T6_F="$T6_D/logger.txt"; : > "$T6_F"
T6_COSIGN="$T6_D/cosign.txt"; : > "$T6_COSIGN"
T6_RC=0
run_deploy_cred_capture "$T6_F" \
  "export MOCK_DOPPLER_GET_FAIL=rc
   export MOCK_COSIGN_ARGS_FILE=\"$T6_COSIGN\"
   export MOCK_DOPPLER_GET_FAIL_STDERR='Post \"https://api.doppler.com/v3/configs/config/secret\": dial tcp 34.117.0.1:443: i/o timeout'" || T6_RC=$?
T6_BAD=""
# THE contract, post-1c: the PRELUDE does not abort. Proven POSITIVELY by an emission from a
# LATER stage — the zot gate's own line — rather than by an exit code, because the exit code is
# now decided by the registry and would pass this row for the wrong reason either way. If
# `prefetch_deploy_secrets` aborted on a failed read (the regression this pins), nothing
# downstream of it would emit at all.
grep -qE 'ZOT_GATE' "$T6_F" 2>/dev/null \
  || T6_BAD="${T6_BAD}\n    the prelude ABORTED — nothing downstream emitted, so a failed doppler read is terminal in this slice"
# …and it was loud about it, not silent. Both halves are required: "did not abort" alone is
# satisfied by a script that ignores the failure entirely, which is the pre-#7095 system.
grep -qF 'SOLEUR_DEPLOY_CRED_FAIL' "$T6_F" 2>/dev/null \
  || T6_BAD="${T6_BAD}\n    degraded SILENTLY — no SOLEUR_DEPLOY_CRED_FAIL marker"
# #8036 1c: the third clause used to be `PRELUDE: docker login ghcr.io ok` — "the baked
# cold-boot GHCR creds were used for the login". There is no GHCR login, so that clause is
# replaced by its post-1c equivalent: the SENTRY_* values the read failed to refresh must still
# be the BAKED ones, i.e. the #7095 defect (an empty read overwriting a good baked value) has not
# returned. The cosign mock records SENTRY_AT_VERIFY, so the value is observable at verify time.
# Asserting "the deploy completed" alone would be satisfied by a host that went Sentry-dark,
# which is exactly the 5.7-hour outage #7095 was filed for.
# The #7095 defect itself: a failed read must NOT blank a preset SENTRY_* value. Asserted on the
# script's own env rather than at verify time — verify is downstream of a pull that this fixture
# makes fail, so a verify-time probe would be unreachable and the assertion vacuous. The cred-fail
# markers above prove the reads were attempted AND failed; this proves the values survived them.
grep -qE 'ZOT_GATE_DEGRADED|ZOT_GATE: doppler read FAILED' "$T6_F" 2>/dev/null \
  || T6_BAD="${T6_BAD}\n    the zot gate never reported — the run did not reach it"
if [[ -z "$T6_BAD" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: network-shaped read failure → loud per-secret markers, the prelude does NOT abort, and the run reaches the gate (#7095 fail-open, narrowed by #8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: fail-open scoping (prelude must degrade loudly without aborting):"; printf "%b\n" "$T6_BAD"
  grep -E 'ZOT_GATE|PRELUDE|SOLEUR_DEPLOY_CRED_FAIL' "$T6_F" 2>/dev/null | sed 's/^/          /' | head -10
fi
rm -rf "$T6_D"; unset T6_COSIGN

# T-7095-7 (R25) — retry-then-degrade, measured by COUNT. A log-content assertion cannot tell
# one attempt from three, so the attempt log is the only channel that pins this. Both arms are
# required: the failing arm proves the retry happens, and the HEALTHY arm is the positive
# control that proves the retry is CONDITIONAL — without it, `tries=3` unconditionally would
# score green while tripling the Doppler call rate of every healthy deploy.
echo "--- #7095 T-7095-7 (R25): a failed read is retried; a healthy read is not ---"
TOTAL=$((TOTAL + 1))
T7_D=$(mktemp -d); T7_F="$T7_D/logger.txt"
: > "$T7_F"; : > "$T7_D/fail.log"
run_deploy_cred_capture "$T7_F" \
  "export MOCK_DOPPLER_GET_FAIL=rc; export MOCK_DOPPLER_GET_LOG=\"\$T7_D/fail.log\"" || true
: > "$T7_F"; : > "$T7_D/ok.log"
# MOCK_ZOT_CONFIGURED=1 is what makes this arm HEALTHY: the read returns a value. Leaving it
# off would make the "healthy" control an empty-read — i.e. a failure under the new sentinel —
# and the control would measure nothing.
run_deploy_cred_capture "$T7_F" \
  "export MOCK_ZOT_CONFIGURED=1; export MOCK_DOPPLER_GET_LOG=\"\$T7_D/ok.log\"" || true
T7_FAIL_N=$(grep -cx 'ZOT_REGISTRY_URL' "$T7_D/fail.log" 2>/dev/null); T7_FAIL_N="${T7_FAIL_N:-0}"
T7_OK_N=$(grep -cx 'ZOT_REGISTRY_URL' "$T7_D/ok.log" 2>/dev/null); T7_OK_N="${T7_OK_N:-0}"
# #7095 R3 (F12) — `-eq 2`, NOT `-ge 2`. The lower bound proves a retry HAPPENS; nothing proved
# it STOPS. Mutating the helper's `_tries` default from 2 to 8 passed while printing
# "retried (8 attempts)" — an outage-waiting loop on the deploy path, which the helper's own
# comment says it must not be. 2 is a reviewed constant (one retry), so pin it exactly.
# #7095 R3 (F13) — THE THIRD ARM: an rc=0 EMPTY read must NOT be retried.
# The code argues this at length (the server answered cleanly with nothing, so a retry only
# spends deploy wall-clock to learn the same fact twice) and nothing tested it: deleting the
# break line — i.e. retrying every failure, including the non-transient one — left all the new
# tests green. Without this arm the suite pins "transient IS retried" and says nothing about
# "non-transient is NOT", which is the half that bounds the deploy path.
: > "$T7_D/empty.log"
run_deploy_cred_capture "$T7_F" \
  "export MOCK_DOPPLER_GET_FAIL=empty; export MOCK_DOPPLER_GET_LOG=\"\$T7_D/empty.log\"" || true
T7_EMPTY_N=$(grep -cx 'ZOT_REGISTRY_URL' "$T7_D/empty.log" 2>/dev/null); T7_EMPTY_N="${T7_EMPTY_N:-0}"
if [[ "$T7_FAIL_N" -eq 2 && "$T7_OK_N" -eq 1 && "$T7_EMPTY_N" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: transient (rc!=0) retried exactly twice (${T7_FAIL_N}); healthy read once (${T7_OK_N}); rc=0-empty NOT retried (${T7_EMPTY_N})"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: retry-then-degrade — expected EXACTLY 2 attempts on a transient (rc!=0) failure (bounded, not an outage-waiting loop), exactly 1 when healthy, and exactly 1 on an rc=0 EMPTY read (not transient: retrying it only burns deploy wall-clock)"
  echo "        rc=0-empty attempts=${T7_EMPTY_N:-?}"
  echo "        failing-fixture attempts=${T7_FAIL_N}  healthy-fixture attempts=${T7_OK_N}"
fi
rm -rf "$T7_D"

echo ""
echo "--- #7103 R1: SOLEUR_DEPLOY_INVOCATION names the invocation path ---"

# The 2026-08-01 recovery had two ci-deploy invocations 73s apart on one host with different
# credential environments, and the record could not tell them apart. These assert the marker
# that will name the divergence on next occurrence. Each cred_file value must be INDEPENDENTLY
# reachable — a field with one reachable value is decoration that reads like evidence.
#
# Capture file lives OUTSIDE MOCK_DIR: run_deploy_doppler's EXIT trap removes MOCK_DIR, so a
# capture inside it is gone before the assertion reads it.
#
# The credential path is redirected by rewriting the literal in a COPY of the script, NOT by
# adding an env override to ci-deploy.sh. F16 above weighed exactly that override and rejected
# it ("a production surface … the wrong trade"), and its (e) arm pins the literal to catch one
# being added. F16 can source the extractable parse block on its own; the marker is emitted by
# the script as a whole, so the same technique is applied at file scope instead.
_marker_run() {
  # $1 = cred-file mode (absent|present|unreadable), $2 = extra env assignments (eval'd)
  local mode="$1" extra="${2:-}"
  local cap credfile script
  cap=$(mktemp -t markercap.XXXXXX)
  credfile=$(mktemp -t credfile.XXXXXX)
  script=$(mktemp -t cideploy.XXXXXX)
  sed "s#/etc/default/soleur-doppler-token#$credfile#g" "$DEPLOY_SCRIPT" > "$script"
  case "$mode" in
    absent)     rm -f "$credfile" ;;
    present)    printf 'DOPPLER_TOKEN=dp.st.prd.fixture-not-a-real-token\n' > "$credfile" ;;
    unreadable) printf 'DOPPLER_TOKEN=dp.st.prd.fixture-not-a-real-token\n' > "$credfile"
                chmod 000 "$credfile" ;;
  esac
  (
    export MOCK_LOGGER_CAPTURE_FILE="$cap"
    DEPLOY_SCRIPT="$script"
    [[ -n "$extra" ]] && eval "$extra"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 || true
  )
  chmod 600 "$credfile" 2>/dev/null || true
  grep -h 'SOLEUR_DEPLOY_INVOCATION' "$cap" 2>/dev/null | tail -1
  rm -f "$cap" "$credfile" "$script"
}

# Vacuity guard: if the literal ever moves, the rewrite silently no-ops and every mode would
# measure the real (absent-on-a-runner) path — three arms agreeing for the wrong reason. Assert
# the substitution actually happened before trusting anything below.
TOTAL=$((TOTAL + 1))
_rw_cred=$(mktemp -t credfile.XXXXXX)
_rw_n=$(sed "s#/etc/default/soleur-doppler-token#$_rw_cred#g" "$DEPLOY_SCRIPT" | grep -cF "$_rw_cred" || true)
if [[ "${_rw_n:-0}" -ge 2 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: credential-path rewrite reaches the shipped literal ($_rw_n sites)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: credential-path rewrite matched $_rw_n sites (expected >=2) — the marker arms below are vacuous"
fi
rm -f "$_rw_cred"; unset _rw_cred _rw_n

assert_marker_field() {
  local label="$1" mode="$2" extra="$3" field="$4" expected="$5"
  TOTAL=$((TOTAL + 1))
  local line actual
  line=$(_marker_run "$mode" "$extra")
  # The class MUST include `-`: hook ids are hyphenated (`deploy-peer`), and a class of
  # [a-z0-9_] silently truncates it to `deploy` — which is the OTHER hook's id, so the
  # assertion compares a real value against a real value and can false-pass. Measured: this
  # exact omission reported `expected deploy-peer, got deploy` against a correct marker.
  actual=$(printf '%s' "$line" | grep -oE "${field}=[a-z0-9_-]+" | head -1 | cut -d= -f2)
  if [[ "$actual" == "$expected" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $label ($field=$expected)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label — expected $field=$expected, got '${actual:-<no marker emitted>}'"
    echo "        line: ${line:-<none>}"
  fi
}

# cred_file: all three values independently reachable.
assert_marker_field "credential file absent"     absent  "" cred_file absent
assert_marker_field "credential file readable"   present "" cred_file present

# `unreadable` is only distinguishable as non-root: root's [ -r ] succeeds on mode 000, so under
# a root runner this arm would silently measure `present` and report a false PASS. Skip loudly.
if [[ "$(id -u)" -eq 0 ]]; then
  echo "  SKIP: credential file unreadable — running as root, [ -r ] cannot fail on mode 000."
  echo "        Re-run as non-root to cover it: bash apps/web-platform/infra/ci-deploy.test.sh"
else
  assert_marker_field "credential file unreadable" unreadable "" cred_file unreadable
fi

# doppler_token is independent of cred_file: readable-but-empty is a real third state.
assert_marker_field "doppler token present" present "" doppler_token present
assert_marker_field "doppler token absent"  absent  "export MOCK_DOPPLER_TOKEN_UNSET=1" doppler_token absent

# hook identity: unset when no hook passed it, and the passed value when one did.
assert_marker_field "hook id unset when unpassed" absent "" hook unset
assert_marker_field "hook id reported when passed" absent "export SOLEUR_DEPLOY_HOOK_ID=deploy-peer" hook deploy-peer

# The marker rides journald -> Vector Source 4 -> Better Stack unscrubbed. It must never carry a
# credential byte. Assert against the FIXTURE TOKEN specifically, not just "looks clean".
TOTAL=$((TOTAL + 1))
_purity_line=$(_marker_run present "")
if [[ -n "$_purity_line" ]] && ! printf '%s' "$_purity_line" | grep -cF 'dp.st.prd.fixture-not-a-real-token' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: marker carries no credential bytes"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: marker leaked the fixture token (or was never emitted): ${_purity_line:-<none>}"
fi
unset _purity_line

# script_sha must be a 12-char truncated hex digest, never empty and never the full 64.
TOTAL=$((TOTAL + 1))
_sha_field=$(_marker_run absent "" | grep -oE 'script_sha=[a-z0-9]+' | cut -d= -f2)
if [[ "$_sha_field" =~ ^[0-9a-f]{12}$ ]]; then
  PASS=$((PASS + 1)); echo "  PASS: script_sha is a 12-char truncated digest"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: script_sha malformed: '${_sha_field:-<none>}'"
fi
unset _sha_field

# --- #9151: DEPLOY_SCRIPT_SHA — the full-sha parity anchor ---
# The INVOCATION marker's script_sha is a stable-format 12-char value; parity needs
# the FULL sha256 of the executed script so scripts/check-deploy-script-parity.sh can
# compare a Better Stack row against the repo bytes. Same capture harness: the
# credential-path rewrite means the emitted sha must equal the sha of the EXECUTED
# copy, not of the on-disk DEPLOY_SCRIPT — proving the value is measured, not canned.
TOTAL=$((TOTAL + 1))
_cap=$(mktemp -t shacap.XXXXXX); _cred=$(mktemp -t credfile.XXXXXX); _script=$(mktemp -t cideploy.XXXXXX)
sed "s#/etc/default/soleur-doppler-token#$_cred#g" "$DEPLOY_SCRIPT" > "$_script"
_want=$(sha256sum "$_script" | cut -d' ' -f1)
rm -f "$_cred"
(
  export MOCK_LOGGER_CAPTURE_FILE="$_cap"
  DEPLOY_SCRIPT="$_script"
  run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 || true
)
_got=$(grep -h 'DEPLOY_SCRIPT_SHA' "$_cap" 2>/dev/null | grep -oE 'sha256=[0-9a-f]{64}' | head -1 | cut -d= -f2)
if [[ "$_got" == "$_want" && -n "$_want" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: DEPLOY_SCRIPT_SHA is the sha256 of the executed script bytes"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: DEPLOY_SCRIPT_SHA — expected sha256=$_want, got '${_got:-<none emitted>}'"
fi
rm -f "$_cap" "$_cred" "$_script"; unset _cap _cred _script _want _got

# --- #9169: GHCR_DENY — the per-release ghcr_blocked field, fail-open ---
# _gd_run <getent mode>: one real deploy invocation with the logger captured; sets _GD_RC, _GD_CAP
# (the captured journald lines) and _GD_SECS (wall clock).
_gd_run() {
  local cap _s
  cap=$(mktemp -t gdcap.XXXXXX)
  _s=$(date +%s)
  _GD_RC=0
  (
    export MOCK_LOGGER_CAPTURE_FILE="$cap" MOCK_GETENT_MODE="$1"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1
  ) || _GD_RC=$?
  _GD_SECS=$(( $(date +%s) - _s ))
  _GD_CAP=$(cat "$cap"); rm -f "$cap"
}
_gd_row() {  # <ok 0|1> <description>
  TOTAL=$((TOTAL + 1))
  if [[ "$1" == 1 ]]; then PASS=$((PASS + 1)); echo "  PASS: $2"; else FAIL=$((FAIL + 1)); echo "  FAIL: $2"; fi
}
_gd_count() { grep -cE "$1" <<<"$_GD_CAP" || true; }
_gd_run sink
_GD_BASE_RC=$_GD_RC
_ok=0
if [[ "$(_gd_count '^-t ci-deploy DEPLOY_SCRIPT_SHA ')" == 1 && "$(_gd_count 'GHCR_DENY')" == 1 \
  && "$(_gd_count '^-t ci-deploy GHCR_DENY ghcr_blocked=1$')" == 1 ]]; then
  _sha_ln=$(grep -nE 'DEPLOY_SCRIPT_SHA ' <<<"$_GD_CAP" | cut -d: -f1)
  _gd_ln=$(grep -nE 'GHCR_DENY ' <<<"$_GD_CAP" | cut -d: -f1)
  [[ "$_gd_ln" -eq $((_sha_ln + 1)) ]] && _ok=1
fi
_gd_row "$_ok" "GHCR_DENY: sinkhole-only -> exactly one 'GHCR_DENY ghcr_blocked=1', right after the one DEPLOY_SCRIPT_SHA"
_gd_run routable
_gd_row "$([[ "$(_gd_count '^-t ci-deploy GHCR_DENY ghcr_blocked=0$')" == 1 ]] && echo 1 || echo 0)" \
  "GHCR_DENY: a routable address -> ghcr_blocked=0"
_gd_run unresolvable
_after=$(sed -n '/GHCR_DENY/,$p' <<<"$_GD_CAP" | grep -vc 'GHCR_DENY' || true)
_gd_row "$([[ "$(_gd_count '^-t ci-deploy GHCR_DENY ghcr_blocked=unknown$')" == 1 && "$_GD_RC" == "$_GD_BASE_RC" && "$_after" -gt 0 ]] && echo 1 || echo 0)" \
  "GHCR_DENY: NXDOMAIN (getent exit 2) under set -euo pipefail -> ghcr_blocked=unknown, deploy continues (rc $_GD_RC == baseline $_GD_BASE_RC, $_after later lines)"
_gd_run hang
_gd_row "$([[ "$(_gd_count '^-t ci-deploy GHCR_DENY ghcr_blocked=unknown$')" == 1 && "$_GD_RC" == "$_GD_BASE_RC" && "$_GD_SECS" -le 10 ]] && echo 1 || echo 0)" \
  "GHCR_DENY: a hanging getent is bounded by timeout 5 -> ghcr_blocked=unknown, rc unchanged (${_GD_SECS}s)"
unset -f _gd_run _gd_row _gd_count; unset _GD_RC _GD_CAP _GD_SECS _GD_BASE_RC _ok _sha_ln _gd_ln _after

# hooks.json.tmpl: both deploy hooks must carry a DISTINCT SOLEUR_DEPLOY_HOOK_ID. Two hooks
# sharing one id would emit a clean-looking marker that discriminates nothing — the precise
# failure this whole marker exists to prevent.
TOTAL=$((TOTAL + 1))
_tmpl="$(dirname "${BASH_SOURCE[0]}")/hooks.json.tmpl"
_ids=$(grep -A3 '"envname": "SOLEUR_DEPLOY_HOOK_ID"' "$_tmpl" 2>/dev/null | grep -oE '"name": "[a-z-]+"' | cut -d'"' -f4 | sort)
_ids_alt=$(grep -B3 '"envname": "SOLEUR_DEPLOY_HOOK_ID"' "$_tmpl" 2>/dev/null | grep -oE '"name": "[a-z-]+"' | cut -d'"' -f4 | sort)
_ids="$(printf '%s\n%s\n' "$_ids" "$_ids_alt" | grep -E '^(deploy|deploy-peer)$' | sort -u)"
_n=$(printf '%s\n' "$_ids" | grep -c .)
if [[ "$_n" -eq 2 ]] && printf '%s\n' "$_ids" | grep -cx 'deploy' >/dev/null && printf '%s\n' "$_ids" | grep -cx 'deploy-peer' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: deploy and deploy-peer carry distinct SOLEUR_DEPLOY_HOOK_ID values"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: expected 2 distinct hook ids (deploy, deploy-peer), got $_n: $(printf '%s' "$_ids" | tr '\n' ' ')"
fi
unset _tmpl _ids _ids_alt _n

# --- #8036 1b: the SOLEUR_DEPLOY_GHCR_CONFIG marker --------------------------------------------
# One journald line per deploy, closed vocabulary only (Form B: `jq -e … >/dev/null` exit statuses
# mapped to hardcoded tokens). Every fixture is synthesized; the auth below is base64 of
# `canaryuser-7f3a:canarytok-9c1e`, a canary user and token, never a real credential.
echo ""
echo "--- #8036 1b: SOLEUR_DEPLOY_GHCR_CONFIG marker ---"
GCFG_AUTH_CANARY="Y2FuYXJ5dXNlci03ZjNhOmNhbmFyeXRvay05YzFl"

# run_ghcr_cfg_capture <workdir> [extra]: one full deploy whose three config slots are private
# paths — deploy ($workdir/deploy-cfg/config.json), home ($workdir/home/.docker/config.json) and
# root (SOLEUR_GHCR_CONFIG_ROOT_PATH=$workdir/root/config.json). The journald sink goes to
# $workdir/logger.txt, the deploy's merged stdout+stderr to $workdir/out.txt, its rc to $workdir/rc.
run_ghcr_cfg_capture() {
  local d="$1" extra="${2:-}" rc=0
  assert_fixture_dir "$d"
  : > "$d/logger.txt"
  ( export DEPLOY_DOCKER_CONFIG_DIR="$d/deploy-cfg" HOME="$d/home" \
      SOLEUR_GHCR_CONFIG_ROOT_PATH="$d/root/config.json" MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"
    eval "$extra"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" ) >"$d/out.txt" 2>&1 || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}
# _gcfg_place <workdir> <kind>: put the SAME fixture at all three slots, so one row pins the
# deploy, home AND root probes (they share _ghcr_cfg_probe, but the labels and paths do not).
_gcfg_body() {   # <kind> → the fixture's bytes on stdout (absent/unreadable have none)
  case "$1" in
    unparseable) printf '{"auths": {"ghcr.io": \n' ;;
    inline)      printf '{"auths":{"ghcr.io":{"auth":"%s"}}}\n' "$GCFG_AUTH_CANARY" ;;
    credsstore)  printf '{"auths":{},"credsStore":"canary-store-3e1a"}\n' ;;
    credhelper)  printf '{"auths":{},"credHelpers":{"ghcr.io":"canary-helper-8b2c"}}\n' ;;
    noghcr)      printf '{"auths":{"10.0.1.30:5000":{"auth":"%s"}}}\n' "$GCFG_AUTH_CANARY" ;;
    all)         printf '{"auths":{"ghcr.io":{"auth":"%s"}},"credsStore":"canary-store-3e1a","credHelpers":{"ghcr.io":"canary-helper-8b2c"}}\n' "$GCFG_AUTH_CANARY" ;;
  esac
}
_gcfg_place() {
  local d="$1" kind="$2"
  assert_fixture_dir "$d"
  mkdir -p "$d/deploy-cfg" "$d/home/.docker" "$d/root"
  case "$kind" in
    absent) : ;;
    # a DIRECTORY at the path: unreadable as root too (not mode 000)
    unreadable) mkdir -p "$d/deploy-cfg/config.json" "$d/home/.docker/config.json" "$d/root/config.json" ;;
    # a REAL config behind a parent directory the caller cannot search (root's 0700 home, seen
    # from the deploy user): `-e` is false there, and the marker must not read that as `absent`.
    unsearchable)
      _gcfg_body inline > "$d/deploy-cfg/config.json"
      _gcfg_body inline > "$d/home/.docker/config.json"
      _gcfg_body inline > "$d/root/config.json"
      # the deploy slot stays searchable: the deploy writes its own login there
      chmod 000 "$d/home/.docker" "$d/root"
      ;;
    *)
      _gcfg_body "$kind" > "$d/deploy-cfg/config.json"
      _gcfg_body "$kind" > "$d/home/.docker/config.json"
      _gcfg_body "$kind" > "$d/root/config.json"
      ;;
  esac
}
# #8036 1c: the marker gained a `swept=` token. It is deploy-SCOPED (like `effective=`), not a
# per-label token, so it sits immediately after `effective=` rather than inside a label group.
# Its PRESENCE is what Guard 3's probe uses as the version discriminator — a pre-1c script cannot
# emit it at all — so the suite pins it on every marker row, not only the sweep rows.
_gcfg_expect() {   # <swept> <cfg> <auth> <store> <helper> → the exact marker line for three identical slots
  local out="SOLEUR_DEPLOY_GHCR_CONFIG effective=deploy_cfg swept=$1" l
  for l in deploy home root; do out="$out ${l}_cfg=$2 ${l}_ghcr_auth=$3 ${l}_creds_store=$4 ${l}_ghcr_helper=$5"; done
  printf '%s' "$out"
}
# The sweep touches the DEPLOY slot only (the scope correction: $HOME is under
# ProtectHome=read-only and is NOT in webhook.service's ReadWritePaths, so a home write would
# fail-soft and never sweep — the home entry is observed, not swept). So once a fixture carries a
# ghcr.io auth, the deploy slot's post-sweep tokens DIVERGE from home's and root's, and a
# three-identical-slot expectation can no longer express the row.
_gcfg_expect_split() {   # <swept> <deploy cfg auth store helper> <home+root cfg auth store helper>
  local out="SOLEUR_DEPLOY_GHCR_CONFIG effective=deploy_cfg swept=$1" l
  out="$out deploy_cfg=$2 deploy_ghcr_auth=$3 deploy_creds_store=$4 deploy_ghcr_helper=$5"
  for l in home root; do out="$out ${l}_cfg=$6 ${l}_ghcr_auth=$7 ${l}_creds_store=$8 ${l}_ghcr_helper=$9"; done
  printf '%s' "$out"
}
_gcfg_lines() { grep -F 'SOLEUR_DEPLOY_GHCR_CONFIG' "$1" 2>/dev/null | sed 's/^.*SOLEUR_DEPLOY_GHCR_CONFIG/SOLEUR_DEPLOY_GHCR_CONFIG/' || true; }

# T-1b-1: the fixture matrix — exact token set per case, exactly one line, and the deploy exits 0
# (the unreadable and unparseable rows are the ones that would abort under a bare capture).
assert_ghcr_cfg_row() {
  local kind="$1" want="$2" d got n
  TOTAL=$((TOTAL + 1))
  d="$(mktemp -d)"
  _gcfg_place "$d" "$kind"
  run_ghcr_cfg_capture "$d" ""
  got="$(_gcfg_lines "$d/logger.txt")"
  n="$(printf '%s' "$got" | grep -c . || true)"
  if [[ "$n" == "1" && "$got" == "$want" && "$(cat "$d/rc")" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-1b-1 [$kind] marker tokens exact, one line, deploy exits 0 (#8036 1b)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-1 [$kind] (lines=$n rc=$(cat "$d/rc"))"
    echo "        want: $want"; printf '%s\n' "$got" | sed 's/^/        got:  /'
  fi
  chmod -R u+rwx "$d" 2>/dev/null || true
  rm -rf "$d"
}
# `swept=` per row, and each value is a measured consequence of the fixture rather than a label:
#   absent               -> na_absent    no file at $GHCR_DOCKER_CONFIG; nothing to sweep
#   unreadable           -> na_notfile   the fixture makes config.json a DIRECTORY, so it exists
#                                        but is not a regular file
#   unparseable          -> no           the file is there but carries no ghcr.io carrier
#   inline / all         -> yes          an auths["ghcr.io"] key was present and was removed
#   credhelper           -> yes          a credHelpers["ghcr.io"] indirection was present and was
#                                        removed. REVERSED 2026-09-23 (#8600 review): this row
#                                        used to expect `no`, encoding a deliberate decision to
#                                        report-but-not-sweep the indirection. That decision was
#                                        wrong -- docker resolves ghcr.io through the helper with
#                                        or without an auths entry, so a reported-but-unswept
#                                        helper is a live credential, and leg 1 of the close probe
#                                        graded only `deploy_ghcr_auth`, so such a host passed.
#   credsstore / noghcr  -> no           a global credsStore is NOT deleted (it is also how the
#                                        zot entry is stored); with no ghcr.io auths key there is
#                                        nothing for docker to resolve through it.
assert_ghcr_cfg_row absent      "$(_gcfg_expect na_absent absent na na na)"
assert_ghcr_cfg_row unreadable  "$(_gcfg_expect na_notfile unreadable na na na)"
assert_ghcr_cfg_row unparseable "$(_gcfg_expect no unparseable na na na)"
assert_ghcr_cfg_row inline      "$(_gcfg_expect_split yes present none none none present inline none none)"
assert_ghcr_cfg_row credsstore  "$(_gcfg_expect no present none set none)"
# credhelper also PINS THE DEPLOY-ONLY SCOPE: deploy loses the indirection while home and
# root keep `*_ghcr_helper=set`. Those two are unreachable from webhook.service
# (ProtectHome=read-only, /home absent from ReadWritePaths). Fresh-boot GHCR logins ran as ROOT
# (runcmd, HOME=/root) and so wrote only /root/.docker; #8036 1d deleted them. The home (deploy
# user) entry was written by no live code path — a pre-#6565 fossil. On a host created before 1d
# both stay as-is (revoked value) until it is replaced.
assert_ghcr_cfg_row credhelper  "$(_gcfg_expect_split yes present none none none present none none set)"
assert_ghcr_cfg_row noghcr      "$(_gcfg_expect no present none none none)"
# As root, DAC override makes the parent searchable, so the file genuinely reads `present`.
if [[ "$(id -u)" -eq 0 ]]; then
  assert_ghcr_cfg_row unsearchable "$(_gcfg_expect_split yes present none none none present inline none none)"
else
  assert_ghcr_cfg_row unsearchable "SOLEUR_DEPLOY_GHCR_CONFIG effective=deploy_cfg swept=yes deploy_cfg=present deploy_ghcr_auth=none deploy_creds_store=none deploy_ghcr_helper=none home_cfg=unreadable home_ghcr_auth=na home_creds_store=na home_ghcr_helper=na root_cfg=unreadable root_ghcr_auth=na root_creds_store=na root_ghcr_helper=na"
fi

# T-1b-4: the unsearchable directory is the GRANDPARENT, the real layout (/root is 0700, the file
# is /root/.docker/config.json). Checking only the immediate parent reads `absent` here, because
# `-d` on a directory under an unsearchable one is false too. Non-root only (root bypasses DAC).
if [[ "$(id -u)" -ne 0 ]]; then
  TOTAL=$((TOTAL + 1))
  GCFG_A="$(mktemp -d)"
  _gcfg_place "$GCFG_A" inline
  mkdir -p "$GCFG_A/root/.docker"; _gcfg_body inline > "$GCFG_A/root/.docker/config.json"
  chmod 000 "$GCFG_A/root"
  run_ghcr_cfg_capture "$GCFG_A" "export SOLEUR_GHCR_CONFIG_ROOT_PATH=\"$GCFG_A/root/.docker/config.json\""
  got="$(_gcfg_lines "$GCFG_A/logger.txt")"
  if [[ "$got" == *" root_cfg=unreadable root_ghcr_auth=na root_creds_store=na root_ghcr_helper=na" \
        && "$got" == *" home_cfg=present home_ghcr_auth=inline "* && "$(cat "$GCFG_A/rc")" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-1b-4 an unsearchable GRANDPARENT reads unreadable, never absent (#8036 1b)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-4 grandparent-unsearchable root slot: $got"
  fi
  chmod -R u+rwx "$GCFG_A" 2>/dev/null || true
  rm -rf "$GCFG_A"
fi

# T-1b-5: DISTINCT fixtures per slot, so a label wired to the wrong path cannot pass (the matrix
# above places the same bytes at all three slots, where a swap is invisible).
TOTAL=$((TOTAL + 1))
GCFG_A="$(mktemp -d)"
mkdir -p "$GCFG_A/deploy-cfg" "$GCFG_A/home/.docker" "$GCFG_A/root"
_gcfg_body inline > "$GCFG_A/deploy-cfg/config.json"
_gcfg_body credsstore > "$GCFG_A/home/.docker/config.json"
_gcfg_body credhelper > "$GCFG_A/root/config.json"
run_ghcr_cfg_capture "$GCFG_A" ""
got="$(_gcfg_lines "$GCFG_A/logger.txt")"
want="SOLEUR_DEPLOY_GHCR_CONFIG effective=deploy_cfg swept=yes deploy_cfg=present deploy_ghcr_auth=none deploy_creds_store=none deploy_ghcr_helper=none home_cfg=present home_ghcr_auth=none home_creds_store=set home_ghcr_helper=none root_cfg=present root_ghcr_auth=none root_creds_store=none root_ghcr_helper=set"
if [[ "$got" == "$want" && "$(cat "$GCFG_A/rc")" == "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1b-5 each slot's tokens come from ITS path (deploy inline, home credsStore, root credHelper) (#8036 1b)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-5 distinct slots"; echo "        want: $want"; echo "        got:  $got"
fi
rm -rf "$GCFG_A"; unset GCFG_A got want

# T-1b-2: the leak canary. Every slot holds the canary auth AND canary store/helper names, and the
# baked login user is a canary too. None of the auth, its decoded user or token, the helper/store
# names or the username may reach the journald sink (shipped unscrubbed) or the deploy's
# stdout/stderr. Positive control on the same run: the marker line exists and reads the fixture.
GCFG_D="$(mktemp -d)"
_gcfg_place "$GCFG_D" all
printf 'GHCR_READ_USER=canaryuser-7f3a\nGHCR_READ_TOKEN=canarytok-9c1e\n' > "$GCFG_D/baked"
run_ghcr_cfg_capture "$GCFG_D" "export SOLEUR_GHCR_READ_FILE=\"$GCFG_D/baked\""
GCFG_LEAK=""
for _c in "$GCFG_AUTH_CANARY" "canaryuser-7f3a" "canarytok-9c1e" "canary-store-3e1a" "canary-helper-8b2c"; do
  if grep -qF -- "$_c" "$GCFG_D/logger.txt" "$GCFG_D/out.txt" 2>/dev/null; then GCFG_LEAK="$GCFG_LEAK $_c"; fi
done
TOTAL=$((TOTAL + 1))
if [[ -z "$GCFG_LEAK" && "$(_gcfg_lines "$GCFG_D/logger.txt")" == "$(_gcfg_expect_split yes present none set none present inline set set)" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1b-2 no auth / decoded user / token / helper / username canary reaches journald or stdout/stderr; marker reads the fixture (#8036 1b)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-2 leaked:${GCFG_LEAK:- (none)}; marker: $(_gcfg_lines "$GCFG_D/logger.txt")"
fi
rm -rf "$GCFG_D"
unset _c GCFG_LEAK

# T-1b-3: exactly ONE marker per deploy on the non-happy prelude paths, each proven taken by its
# own PRELUDE line.
#
# #8036 1c RE-POINTED BOTH PATHS, because both of the old ones were GHCR login outcomes and there
# is no GHCR login. They were `relogin_failed` (every ghcr.io login fails, the Doppler re-fetch
# included) and `skipped` (no baked cred, no DOPPLER_TOKEN ⇒ no login attempted). The INVARIANT
# is unchanged and is the reason the row exists: the marker is emitted exactly once per deploy, on
# every path, so a Better Stack query counting markers counts deploys. A path that emits two, or
# none, silently breaks the close-criterion probe's per-host "latest marker" grade.
#
# The two surviving non-happy paths are:
#   doppler-unavailable — no DOPPLER_TOKEN ⇒ prefetch_deploy_secrets takes its `else` arm (the
#     one that WAS an `elif` on two now-deleted locals; leaving it an `elif` would have expanded
#     unbound variables under `set -euo pipefail` and aborted the deploy before any marker);
#   sweep-declined — the deploy config is absent, so sweep_stale_registry_auth returns `na` and
#     the marker must still be emitted with that token rather than skipped.
assert_ghcr_cfg_one_line() {
  local label="$1" extra="$2" path_line="$3" d n
  TOTAL=$((TOTAL + 1))
  d="$(mktemp -d)"
  _gcfg_place "$d" inline
  run_ghcr_cfg_capture "$d" "$extra"
  n="$(_gcfg_lines "$d/logger.txt" | grep -c . || true)"
  if [[ "$n" == "1" ]] && grep -qF -- "$path_line" "$d/logger.txt"; then
    PASS=$((PASS + 1)); echo "  PASS: T-1b-3 exactly one SOLEUR_DEPLOY_GHCR_CONFIG line on the $label path (#8036 1b)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-3 $label path: $n marker line(s); path line present=$(grep -qF -- "$path_line" "$d/logger.txt" && echo y || echo n)"
  fi
  rm -rf "$d"
}
assert_ghcr_cfg_one_line doppler-unavailable \
  "export MOCK_DOPPLER_TOKEN_UNSET=1" \
  "PRELUDE: doppler/DOPPLER_TOKEN unavailable — skipping SENTRY prefetch"
# The sweep-declined path: no deploy config at all. The marker must still be ONE line and must
# carry `swept=na`, not be skipped — `na` is what makes the close probe fail CLOSED on a host
# where the sweep could not run, rather than reading its silence as clean.
assert_ghcr_cfg_one_line_absent_cfg() {
  local d n
  TOTAL=$((TOTAL + 1))
  d="$(mktemp -d)"
  _gcfg_place "$d" absent
  run_ghcr_cfg_capture "$d" ""
  n="$(_gcfg_lines "$d/logger.txt" | grep -c . || true)"
  if [[ "$n" == "1" ]] && _gcfg_lines "$d/logger.txt" | grep -cE ' swept=na_[a-z]+ ' >/dev/null; then
    PASS=$((PASS + 1)); echo "  PASS: T-1b-3 exactly one SOLEUR_DEPLOY_GHCR_CONFIG line on the sweep-declined path, carrying a swept=na_* refusal token (#8036 1c)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-3 sweep-declined path: $n marker line(s); marker: $(_gcfg_lines "$d/logger.txt")"
  fi
  rm -rf "$d"
}
assert_ghcr_cfg_one_line_absent_cfg

# Restore strict mode for the summary/exit. This sits AFTER the #7103 arms deliberately: they
# use `grep -c` and `grep -q` as predicates, and under `set -e` a legitimate no-match (rc=1)
# kills the run before the summary prints — a red suite that reports nothing at all.
set -e -o pipefail

# #6665: surface a sleep-cap fire BY NAME. Any test whose run_deploy hot-spun under the no-op
# `sleep` aborted with a bare nonzero rc, which reads as an ordinary assertion failure naming the
# wrong cause (the mock's stderr is discarded at 18 call sites, and $MOCK_DIR is removed by
# run_deploy's EXIT trap). This is the one channel that survives, so report it adjacent to the
# results line where it cannot be mistaken for an assertion message.
if [[ -s "$MOCK_SLEEP_CAP_MARKER" ]]; then
  TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
  echo ""
  echo "  FAIL: sleep-mock invocation cap fired — a wall-clock-gated loop hot-spun under the no-op sleep."
  echo "        This is the named cause; the failing assertion above will name a different one."
  sort -u "$MOCK_SLEEP_CAP_MARKER" | sed 's/^/          /'
fi
rm -f "$MOCK_SLEEP_CAP_MARKER"

# ---------------------------------------------------------------------------------------------
# #7103 R1 — the no-credential reason is EXECUTED, not grepped. SPLIT 2026-09-23 (#8036 1c):
# `no_credential_source` became `no_doppler_binary` / `no_doppler_token`, because post-1c the
# pull dies before resolve_env_file writes its distinguishing stage token, so this beacon is the
# only thing that can separate the two remediations without an SSH session.
#
# This arm had ZERO coverage anywhere in the repo: `grep -rn no_credential_source` found it only
# in ci-deploy.sh itself. It is the arm the 2026-08-01 incident actually took, and the only one
# that fires with ZOT_REGISTRY_URL unset.
#
# It is executed rather than source-matched because the property under test is a RUNTIME one, and
# the comment above the emitter used to assert its opposite: it claimed the Sentry beacon was
# "credential-INDEPENDENT by construction" and therefore "the one transport that survives this
# exact failure". It is not — the DSN components ship in /etc/default/soleur-doppler-token, the
# same file whose absence raises this reason, so on the credential-absent path the guard is false
# and nothing is posted. A grep of the function body cannot tell those two worlds apart; running
# it with SENTRY_* unset can, and that is what the first arm below pins.
# ---------------------------------------------------------------------------------------------
echo "--- #7103 R1: the no-credential reason emits on a credential-independent channel ---"
ZGD_TMP="$(mktemp -d)" || exit 2
{
  awk '/^zot_gate_degraded_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT"
} > "$ZGD_TMP/fn.sh"

cat > "$ZGD_TMP/harness.sh" <<'HARNESS'
set -uo pipefail
LOG_TAG="ci-deploy"
HOST_ID="test-host"
logger() { printf '%s\n' "$*" >> "$ZGD_TMP/logger.calls"; }
curl()   { printf 'CURL %s\n' "$*" >> "$ZGD_TMP/curl.calls"; return 0; }
# shellcheck source=/dev/null
. "$ZGD_TMP/fn.sh"
zot_gate_degraded_event no_doppler_token
HARNESS

# Arm 1 — the incident state: no credential file, so no SENTRY_* in the environment.
: > "$ZGD_TMP/logger.calls"; : > "$ZGD_TMP/curl.calls"
( export ZGD_TMP; env -u SENTRY_INGEST_DOMAIN -u SENTRY_PROJECT_ID -u SENTRY_PUBLIC_KEY \
    ZGD_TMP="$ZGD_TMP" bash "$ZGD_TMP/harness.sh" ) >/dev/null 2>&1

TOTAL=$((TOTAL + 1))
if grep -q 'ZOT_GATE_DEGRADED: reason=no_doppler_token' "$ZGD_TMP/logger.calls"; then
  PASS=$((PASS + 1)); echo "  PASS: the journald marker fires with SENTRY_* absent (the credential-independent carrier)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: no ZOT_GATE_DEGRADED marker on the credential-absent path — this arm has no surviving signal"
fi

TOTAL=$((TOTAL + 1))
if [[ -s "$ZGD_TMP/curl.calls" ]]; then
  FAIL=$((FAIL + 1)); echo "  FAIL: a Sentry POST was attempted with SENTRY_* unset — the guard is not doing what it claims"
else
  PASS=$((PASS + 1)); echo "  PASS: no Sentry POST is attempted with SENTRY_* unset (the beacon is inert here, as documented)"
fi

# Arm 2 — THE OTHER DIRECTION. Without it the pair above is satisfied by an emitter that never
# posts at all, and the "beacon is inert on THIS path specifically" claim would be untestable.
: > "$ZGD_TMP/logger.calls"; : > "$ZGD_TMP/curl.calls"
( ZGD_TMP="$ZGD_TMP" SENTRY_INGEST_DOMAIN="o0.ingest.example" SENTRY_PROJECT_ID="1" \
    SENTRY_PUBLIC_KEY="k" bash "$ZGD_TMP/harness.sh" ) >/dev/null 2>&1

TOTAL=$((TOTAL + 1))
if grep -q 'CURL .*o0\.ingest\.example' "$ZGD_TMP/curl.calls"; then
  PASS=$((PASS + 1)); echo "  PASS: the Sentry POST DOES fire when the DSN components are present"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: no Sentry POST even with SENTRY_* set — the emitter is dead in both directions"
fi

TOTAL=$((TOTAL + 1))
if grep -q 'reason=no_doppler_token (zot not in use' "$ZGD_TMP/logger.calls"; then
  PASS=$((PASS + 1)); echo "  PASS: the marker's parenthetical is reason-accurate (not 'configured but inactive')"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the marker still describes no_doppler_token as 'configured but inactive', its exact inverse"
fi
rm -rf "$ZGD_TMP"

echo ""
# --- #8036 1c: the host-side GHCR read path is retired -----------------------------------------
# Operator ruling 2026-09-22 (#8036): remove the prelude `docker login ghcr.io`,
# `refetch_ghcr_and_relogin` and the GHCR leg of `_ghcr_pull_or_recover`; sweep the stale
# `ghcr.io` entry out of the deploy docker config. CI's GHCR write/read is untouched (dual-push +
# the ADR-169 restore path). cloud-init's fresh-boot root login was removed later by #8036 1d.
#
# SCOPE, stated once here because three rows depend on it: the sweep covers the DEPLOY config
# ($GHCR_DOCKER_CONFIG, on /mnt/data — a real ReadWritePath) and NOT ${HOME}/.docker/config.json.
# ci-deploy.sh runs under webhook.service with ProtectHome=read-only and /home absent from
# ReadWritePaths, so a home write fails-soft and would never sweep — an AC graded on
# `home_ghcr_auth=none` would therefore read `inline` forever and #8036 could never close. The home
# entry is a pre-#6565 fossil written by no live code path; it is OBSERVED by the 1b marker, not
# swept. T-1c-2 asserts the home config is left byte-identical, which is the testable form of that.
echo ""
echo "--- #8036 1c: host-side GHCR read retirement ---"

# _1c_count <extended-regexp> <file>...: total matching lines across the named files, 0 when none.
# NOT `grep -c f1 f2 | awk`: `grep -c` exits 1 on zero matches, and under this suite's
# `set -euo pipefail` that aborts the entire run — on exactly the zero-hit case several 1c rows
# are written to assert. The `|| true` is INSIDE the substitution, before any pipe.
_1c_count() {
  local re="$1"; shift
  local n
  n="$(grep -hcE -- "$re" "$@" 2>/dev/null || true)"
  printf '%s' "$(printf '%s\n' "$n" | awk '{t+=$1} END{print t+0}')"
}
# _1c_lines <extended-regexp> <file>...: the matching lines themselves, empty when none.
_1c_lines() { local re="$1"; shift; grep -hE -- "$re" "$@" 2>/dev/null || true; }

# _1c_src_count <extended-regexp>: like _1c_count, but over the SUT with comment lines stripped.
# Every residual-zero assertion below greps the script's SOURCE, and `ci-deploy.sh` documents the
# very constructs it forbids — the §1c header names the deleted call sites verbatim. Grepping the
# raw file makes a routine comment edit red the guard on a tree where nothing regressed, and the
# cheapest repair under time pressure is to loosen the regex, which is how this guard class has
# already died three times on one branch (cq-assert-anchor-not-bare-token). Applied at the HELPER
# so it covers the class, not the two call sites that happened to be noticed.
_1c_src_count() {
  local re="$1"
  local n
  n="$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cE -- "$re" || true)"
  printf '%s' "${n:-0}"
}

# T-1c-1 (residual-zero, static). Measured baseline on origin/main's script: 2 / 1 / 1 — so this
# row is driven to zero by the deletion, not satisfied by a grep that was already empty.
TOTAL=$((TOTAL + 1))
_1C_LOGIN=$(_1c_src_count '_docker_login_capture ghcr\.io')
_1C_REFETCH=$(_1c_src_count '^refetch_ghcr_and_relogin\(\) \{')
# Widened from the full call form to the bare spelling: the call-form anchor could not see the
# unreachable `$reg == "ghcr-fallback"` arm that survived in registry_pull_event, nor a future
# re-introduction under any other call shape.
_1C_FALLBACK=$(_1c_src_count 'ghcr-fallback')
if [[ "$_1C_LOGIN" -eq 0 && "$_1C_REFETCH" -eq 0 && "$_1C_FALLBACK" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-1 ci-deploy.sh presents no ghcr.io credential: 0 _docker_login_capture ghcr.io sites, 0 refetch_ghcr_and_relogin defs, 0 registry_pull_event ghcr-fallback sites (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-1 residual host-side GHCR read path (login_sites=$_1C_LOGIN refetch_defs=$_1C_REFETCH ghcr_fallback_emits=$_1C_FALLBACK)"
fi
unset _1C_LOGIN _1C_REFETCH _1C_FALLBACK

# run_1c <workdir> [extra]: one deploy with every 1c observation channel pinned inside $workdir —
# the deploy + home config slots, the journald sink, the docker-pull targets, the `doppler secrets
# get` order, the state file and the merged stdout/stderr. Zot is LIVE by default --
# `create_base_mocks` sets MOCK_ZOT_CONFIGURED=1 unless MOCK_ZOT_DARK is set, so a dark arm needs
# an explicit `export MOCK_ZOT_DARK=1` in <extra>. (This line used to say the opposite, which is
# how a zot-dark row could be written that silently ran the happy path and proved nothing.)
run_1c() {
  local d="$1" extra="${2:-}" rc=0
  assert_fixture_dir "$d"
  mkdir -p "$d/deploy-cfg" "$d/home/.docker" "$d/root"
  : > "$d/logger.txt"; : > "$d/pulls.txt"; : > "$d/doppler.txt"; : > "$d/logouts.txt"; : > "$d/logins.txt"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$d/ci-deploy.state"
    export DEPLOY_DOCKER_CONFIG_DIR="$d/deploy-cfg"
    export HOME="$d/home"
    export SOLEUR_GHCR_CONFIG_ROOT_PATH="$d/root/config.json"
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"
    export MOCK_PULL_ARGS_FILE="$d/pulls.txt"
    export MOCK_DOPPLER_GET_LOG="$d/doppler.txt"
    export MOCK_LOGOUT_ARGS_FILE="$d/logouts.txt"
    export MOCK_LOGIN_ARGS_FILE="$d/logins.txt"
    eval "$extra"
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT"
  ) >"$d/out.txt" 2>&1 || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}
# The deploy fixture the sweep must act on: a revoked-PAT-shaped ghcr.io inline auth SHARING the
# auths object with the live zot entry. A sweep that clips the zot entry is the worst arm in this
# plan's User-Brand Impact (it silently disarms cosign's .sig fetch under IMAGE_VERIFY_MODE=warn),
# so every sweep row compares `.auths` as a JSON VALUE afterwards rather than eyeballing the key.
_1c_mixed_cfg() {
  printf '{"auths":{"ghcr.io":{"auth":"%s"},"10.0.1.30:5000":{"auth":"%s"}}}\n' \
    "$GCFG_AUTH_CANARY" "$GCFG_AUTH_CANARY"
}
_1c_place() {   # <workdir>: ghcr+zot in the deploy slot, ghcr-only in the (unsweepable) home slot
  local d="$1"
  # The CANONICAL guard, copied byte-for-byte from the sibling fixture builders — an inline
  # `case "$d" in /*) … esac` is deliberately NOT recognised by fixture-scan.py's `_rel_guarded`
  # (its docstring records the four ways an inline case was defeated). Without it the two
  # redirects below are unguarded fixture writes and `fixture-relative-assert` ratchets from
  # 1574 to 1576 — a repo-global count that no diff-derived suite selection can reach.
  assert_fixture_dir "$d"
  mkdir -p "$d/deploy-cfg" "$d/home/.docker" "$d/root"
  _1c_mixed_cfg > "$d/deploy-cfg/config.json"
  chmod 600 "$d/deploy-cfg/config.json"
  printf '{"auths":{"ghcr.io":{"auth":"%s"}}}\n' "$GCFG_AUTH_CANARY" > "$d/home/.docker/config.json"
  chmod 600 "$d/home/.docker/config.json"
}
_1c_marker() { grep -F 'SOLEUR_DEPLOY_GHCR_CONFIG' "$1" 2>/dev/null | sed 's/^.*SOLEUR_DEPLOY_GHCR_CONFIG/SOLEUR_DEPLOY_GHCR_CONFIG/' || true; }

# T-1c-2: one deploy removes the ghcr.io key from the DEPLOY config, leaves the co-resident zot
# entry equal AS A JSON VALUE (`docker logout` re-serializes the document, so a byte compare is
# written to fail), leaves the HOME config byte-identical (the scope correction), and a SECOND
# deploy over the now-clean config performs no write at all (mtime unchanged).
TOTAL=$((TOTAL + 1))
T1C2="$(mktemp -d)"
_1c_place "$T1C2"
cp "$T1C2/home/.docker/config.json" "$T1C2/home-before.json"
run_1c "$T1C2" ""
_1c2_ghcr="$(jq -r -c '.auths["ghcr.io"] // "GONE"' "$T1C2/deploy-cfg/config.json" 2>/dev/null || echo JQERR)"
_1c2_zot="$(jq -S -c '.auths["10.0.1.30:5000"]' "$T1C2/deploy-cfg/config.json" 2>/dev/null || echo JQERR)"
_1c2_zot_want="$(_1c_mixed_cfg | jq -S -c '.auths["10.0.1.30:5000"]')"
_1c2_home_same=no; cmp -s "$T1C2/home/.docker/config.json" "$T1C2/home-before.json" && _1c2_home_same=yes
# Second deploy, same tree. `stat -c %Y` is second-granularity on some filesystems, so pin the
# full mtime with %y (nanoseconds) — a redundant rewrite inside the same second would otherwise
# read as "no write" and the idempotence half of this row would be vacuous.
_1c2_mt_before="$(stat -c '%y' "$T1C2/deploy-cfg/config.json")"
run_1c "$T1C2" ""
_1c2_mt_after="$(stat -c '%y' "$T1C2/deploy-cfg/config.json")"
if [[ "$_1c2_ghcr" == "GONE" && "$_1c2_zot" == "$_1c2_zot_want" && "$_1c2_home_same" == "yes" \
      && "$_1c2_mt_before" == "$_1c2_mt_after" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-2 sweep removes the deploy config's ghcr.io auth, leaves the zot entry equal as JSON, leaves the (unsweepable) home config byte-identical, and is a no-op on the second deploy (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-2 (ghcr=$_1c2_ghcr zot=$_1c2_zot want_zot=$_1c2_zot_want home_unchanged=$_1c2_home_same mtime_before=$_1c2_mt_before mtime_after=$_1c2_mt_after)"
fi
rm -rf "$T1C2"; unset T1C2 _1c2_ghcr _1c2_zot _1c2_zot_want _1c2_home_same _1c2_mt_before _1c2_mt_after

# T-1c-4: the marker is the close criterion's positive control. Its `swept=` token is what tells a
# post-1c host from a freshly provisioned PRE-1c one — `deploy_ghcr_auth=none` alone does not,
# because `docker login ghcr.io` currently FAILS and a failed login writes no auths entry, so a
# fresh pre-1c host would read `none` on its first deploy and sail through the probe.
TOTAL=$((TOTAL + 1))
T1C4="$(mktemp -d)"
_1c_place "$T1C4"
run_1c "$T1C4" ""
_1c4_first="$(_1c_marker "$T1C4/logger.txt")"
run_1c "$T1C4" ""
_1c4_second="$(_1c_marker "$T1C4/logger.txt")"
if [[ "$_1c4_first" == *" swept=yes "* && "$_1c4_first" == *" deploy_ghcr_auth=none "* \
      && "$_1c4_second" == *" swept=no "* && "$_1c4_second" == *" deploy_ghcr_auth=none "* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-4 marker reads swept=yes + deploy_ghcr_auth=none on the dirty deploy and swept=no on the clean one (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-4 marker swept token"; echo "        first:  $_1c4_first"; echo "        second: $_1c4_second"
fi
rm -rf "$T1C4"; unset T1C4 _1c4_first _1c4_second

# T-1c-8: the sweep must not change the config's mode or owner. Asserted EXPLICITLY (0600, owned by
# the invoking uid — `deploy` in production) rather than as "unchanged": an "unchanged" assertion
# passes against a sweep that never ran, which is the whole class T-1c-9 exists to catch.
TOTAL=$((TOTAL + 1))
T1C8="$(mktemp -d)"
_1c_place "$T1C8"
run_1c "$T1C8" ""
_1c8_mode="$(stat -c '%a' "$T1C8/deploy-cfg/config.json")"
_1c8_owner="$(stat -c '%u' "$T1C8/deploy-cfg/config.json")"
if [[ "$_1c8_mode" == "600" && "$_1c8_owner" == "$(id -u)" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-8 the swept deploy config keeps mode 0600 and its owning uid (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-8 mode/owner after sweep (mode=$_1c8_mode owner_uid=$_1c8_owner expected 600/$(id -u))"
fi
rm -rf "$T1C8"; unset T1C8 _1c8_mode _1c8_owner

# T-1c-9 (HARNESS ROW, must-RED). Neuter the sweep in a SANDBOX COPY and prove T-1c-2's and
# T-1c-4's observables invert. Without this the two rows above are satisfied by any script that
# happens to leave the fixture in the expected shape — including one whose sweep is a no-op over a
# config that was never dirty. The mutation is asserted to have LANDED (the sandbox copy must
# differ from the pristine one), because a sed that silently matched nothing would re-run the
# UNMUTATED script and report exactly what a working guard reports.
TOTAL=$((TOTAL + 1))
T1C9="$(mktemp -d)"
cp "$DEPLOY_SCRIPT" "$T1C9/ci-deploy.pristine.sh"
sed 's/^sweep_stale_registry_auth() {$/&\n  SWEPT_STATE=mutant; return 0  # MUTANT: sweep neutered/' \
  "$DEPLOY_SCRIPT" > "$T1C9/ci-deploy.sh"
if cmp -s "$T1C9/ci-deploy.sh" "$T1C9/ci-deploy.pristine.sh"; then
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-9 the sweep mutation did NOT land — the anchor drifted, so this harness row measured the unmutated script and proves nothing"
else
  # `if ( … )`, never a bare `( … )` followed by `$?`: this suite runs under `set -e`, where a
  # bare subshell that exits non-zero aborts the whole run — so the failing half of this harness
  # row would kill the suite instead of reporting, and the `$?` read would never happen.
  if (
    DEPLOY_SCRIPT="$T1C9/ci-deploy.sh"
    _1c_place "$T1C9"
    run_1c "$T1C9" ""
    _m_ghcr="$(jq -r -c '.auths["ghcr.io"].auth // "GONE"' "$T1C9/deploy-cfg/config.json" 2>/dev/null || echo JQERR)"
    _m_marker="$(_1c_marker "$T1C9/logger.txt")"
    # Under the mutant the key SURVIVES and the marker still reads inline — i.e. both canonical
    # rows would be RED. Anything else means they cannot see the sweep at all.
    [[ "$_m_ghcr" != "GONE" && "$_m_marker" == *" deploy_ghcr_auth=inline "* ]]
  ); then
    PASS=$((PASS + 1)); echo "  PASS: T-1c-9 with the sweep neutered the ghcr.io auth survives and the marker reads inline — T-1c-2 and T-1c-4 are driveable RED (#8036 1c)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-9 a neutered sweep still produced a clean config — T-1c-2/T-1c-4 are vacuous"
  fi
fi
rm -rf "$T1C9"; unset T1C9

# ── T-1c-17 (#8600 review) — THE CENTRAL DELETION, GUARDED AT RUNTIME. Everything else about the
#    prelude login was pinned statically: T-1c-1 greps ONE call form (`_docker_login_capture
#    ghcr.io`) in the source. A re-added prelude login spelled any other way — `docker login
#    ghcr.io -u "$u" --password-stdin`, or sourcing the baked /etc/default credential instead of
#    GHCR_READ_TOKEN — kept all sixteen T-1c rows and the whole 336-case suite green while the
#    fleet presented the revoked PAT to GHCR on every deploy. That is the exact outage this work
#    exists to end, so it gets an observable: the login mock now records the registry, and this
#    row asserts ZERO ghcr.io logins with a DENOMINATOR (the zot login must be there), so the
#    zero cannot be satisfied by a deploy that logged in nowhere at all.
TOTAL=$((TOTAL + 1))
T1C17="$(mktemp -d)"
_1c_place "$T1C17"
run_1c "$T1C17" ""
_1c17_ghcr=$(_1c_count '^LOGIN:ghcr\.io\b' "$T1C17/logins.txt")
_1c17_zot=$(_1c_count '^LOGIN:10\.0\.1\.30:5000\b' "$T1C17/logins.txt")
if [[ "$_1c17_ghcr" -eq 0 && "$_1c17_zot" -ge 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-17 a deploy performs ZERO ghcr.io logins and at least one zot login (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-17 login registries (ghcr.io=$_1c17_ghcr want 0, zot=$_1c17_zot want >=1)"
fi
rm -rf "$T1C17"; unset T1C17 _1c17_ghcr _1c17_zot

# ── T-1c-18 — the same property on the ZOT-DARK arm, where a re-added GHCR login would be most
#    tempting (it is the arm that now has no registry at all). The denominator flips: with zot
#    dark there is no zot login either, so the assertion is "no login to ANY registry", which is
#    what a terminal dark gate means.
TOTAL=$((TOTAL + 1))
T1C18="$(mktemp -d)"
_1c_place "$T1C18"
run_1c "$T1C18" "export MOCK_ZOT_DARK=1" || true
_1c18_ghcr=$(_1c_count '^LOGIN:ghcr\.io\b' "$T1C18/logins.txt")
if [[ "$_1c18_ghcr" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-18 a zot-dark deploy still performs ZERO ghcr.io logins (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-18 zot-dark deploy logged in to ghcr.io $_1c18_ghcr time(s)"
fi
rm -rf "$T1C18"; unset T1C18 _1c18_ghcr

# ── T-1c-19 — NO EMITTED OPERATOR-FACING STRING MAY CLAIM A GHCR PATH. Five live logger/Sentry
#    strings survived the deletion saying the deploy "fell through to the GHCR path" / was
#    "using GHCR", including the exact ZOT_GATE_DEGRADED line the new pull_failure_event detail
#    points at. An operator paged by a terminal zot failure read "using GHCR" and chased a
#    credential with no consumer. Asserted over what was EMITTED, not over the source, so a
#    comment can never satisfy it.
TOTAL=$((TOTAL + 1))
T1C19="$(mktemp -d)"
_1c_place "$T1C19"
run_1c "$T1C19" "export MOCK_ZOT_DARK=1" || true
_1c19_bad=$(_1c_count 'GHCR path|using GHCR|both registries|BOTH registries' "$T1C19/logger.txt")
_1c19_n=$(grep -c . "$T1C19/logger.txt" 2>/dev/null || true)
if [[ "$_1c19_bad" -eq 0 && "${_1c19_n:-0}" -ge 5 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-19 no emitted line claims a GHCR path or a second registry, over $_1c19_n emitted line(s) (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-19 emitted GHCR-path claims=$_1c19_bad (want 0) over $_1c19_n line(s) (want >=5 as denominator)"
fi
rm -rf "$T1C19"; unset T1C19 _1c19_bad _1c19_n

# ── T-1c-20 — the terminal dark arm NAMES ITS CAUSE on a sink. pull_failure_event used its
#    detail argument only as classifier input and then discarded it, so interpolating
#    ZOT_GATE_STATUS into that string repaid nothing: the journald line omitted it and the Sentry
#    payload had no detail field. An operator could not get from `image_pull_failed` to WHY zot
#    was unavailable without an SSH session (hr-no-ssh-fallback-in-runbooks).
TOTAL=$((TOTAL + 1))
T1C20="$(mktemp -d)"; T1C20B="$(mktemp -d)"
# Both terminal arms: the gate went DARK (no registry was ever contacted) and the gate was ACTIVE
# but the pull failed. Each carries a different ZOT_GATE_STATUS, and both must name it.
_1c_place "$T1C20"
run_1c "$T1C20" "export MOCK_ZOT_DARK=1" || true
_1c_place "$T1C20B"
run_1c "$T1C20B" "export MOCK_ZOT_CONFIGURED=1 MOCK_ZOT_PULL_FAIL=1" || true
_1c20_fails=$(_1c_count 'IMAGE_PULL_FAIL: ref=' "$T1C20/logger.txt" "$T1C20B/logger.txt")
_1c20_tagged=$(_1c_count 'IMAGE_PULL_FAIL: ref=.*zot_gate_status=[a-z_]+' "$T1C20/logger.txt" "$T1C20B/logger.txt")
_1c20_unknown=$(_1c_count 'IMAGE_PULL_FAIL: ref=.*zot_gate_status=unknown' "$T1C20/logger.txt" "$T1C20B/logger.txt")
# The denominator matters: "0 untagged failures" is also true of a run that never failed at all.
if [[ "$_1c20_fails" -ge 1 && "$_1c20_tagged" -eq "$_1c20_fails" && "$_1c20_unknown" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-20 all $_1c20_fails terminal pull failure(s) carry a named zot_gate_status on journald (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-20 IMAGE_PULL_FAIL lines=$_1c20_fails tagged=$_1c20_tagged unknown=$_1c20_unknown (want fails>=1, tagged==fails, unknown=0)"
fi
rm -rf "$T1C20" "$T1C20B"; unset T1C20 T1C20B _1c20_fails _1c20_tagged _1c20_unknown

# T-1c-16 / AC-N1: the always-failing Doppler GHCR reads leave the critical path. Asserted as a
# CALL COUNT over the existing process mock, never as wall-clock — a stopwatch assertion measures
# the machine, not the change. Baseline on origin/main: up to 3 + 3 reads, 5 s apart, every deploy.
TOTAL=$((TOTAL + 1))
T1C16="$(mktemp -d)"
_1c_place "$T1C16"
run_1c "$T1C16" ""
_1c16_u=$(_1c_count '^GHCR_READ_USER$'  "$T1C16/doppler.txt")
_1c16_t=$(_1c_count '^GHCR_READ_TOKEN$' "$T1C16/doppler.txt")
# One floor PER SECRET, never a union count: `-eq 3` over the union is satisfied by three reads
# of ONE name (_doppler_get_or_report retries up to 3x on an empty read), so a prefetch that lost
# two of its three secrets passed while the host was Sentry-dark at verify time.
_1c16_sd=$(_1c_count '^SENTRY_INGEST_DOMAIN$' "$T1C16/doppler.txt")
_1c16_sp=$(_1c_count '^SENTRY_PROJECT_ID$'    "$T1C16/doppler.txt")
_1c16_sk=$(_1c_count '^SENTRY_PUBLIC_KEY$'    "$T1C16/doppler.txt")
if [[ "$_1c16_u" -eq 0 && "$_1c16_t" -eq 0 \
      && "$_1c16_sd" -ge 1 && "$_1c16_sp" -ge 1 && "$_1c16_sk" -ge 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-16 zero doppler reads of GHCR_READ_USER/GHCR_READ_TOKEN, and all three SENTRY_* prefetches survive (#8036 1c / AC-N1)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-16 doppler read counts (GHCR_READ_USER=$_1c16_u GHCR_READ_TOKEN=$_1c16_t SENTRY_INGEST_DOMAIN=$_1c16_sd SENTRY_PROJECT_ID=$_1c16_sp SENTRY_PUBLIC_KEY=$_1c16_sk, want 0/0/>=1 each)"
fi
rm -rf "$T1C16"; unset T1C16 _1c16_u _1c16_t _1c16_s

# T-1c-5: the SENTRY_* prefetch still runs and still PRECEDES the zot gate. Asserted on the
# EMITTED ORDER (the doppler read log), not on the function body — the body is what the three-way
# split rearranges, so a body assertion would pin the refactor instead of the property. #7095: the
# prefetch running after the gate is what took a host Sentry-dark for 5.7 h.
TOTAL=$((TOTAL + 1))
T1C5="$(mktemp -d)"
_1c_place "$T1C5"
run_1c "$T1C5" "export MOCK_ZOT_CONFIGURED=1"
# `|| true` INSIDE the substitution: a no-match grep exits 1, which under `set -e` would abort the
# whole suite rather than leave the variable empty for the `-n` guard below to report.
_1c5_sentry="$(grep -nE '^SENTRY_INGEST_DOMAIN$' "$T1C5/doppler.txt" | sed -n '1p' | cut -d: -f1 || true)"
_1c5_zot="$(grep -nE '^ZOT_REGISTRY_URL$' "$T1C5/doppler.txt" | sed -n '1p' | cut -d: -f1 || true)"
if [[ -n "$_1c5_sentry" && -n "$_1c5_zot" && "$_1c5_sentry" -lt "$_1c5_zot" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-5 the SENTRY_* prefetch still runs and precedes the zot gate's first Doppler read (#8036 1c / #7095)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-5 prefetch order (SENTRY_INGEST_DOMAIN at read #${_1c5_sentry:-<absent>}, ZOT_REGISTRY_URL at read #${_1c5_zot:-<absent>})"
fi
rm -rf "$T1C5"; unset T1C5 _1c5_sentry _1c5_zot

# T-1c-6: zot DARK is now a TERMINAL state — there is no second registry. The deploy must reach
# image_pull_failed with the old container still running, and must issue ZERO docker pulls against
# a ghcr.io ref. The ghcr.io count is the load-bearing half: an image_pull_failed assertion alone
# passes against a script that tried GHCR and was denied, which is exactly today's behaviour.
TOTAL=$((TOTAL + 1))
T1C6="$(mktemp -d)"
_1c_place "$T1C6"
run_1c "$T1C6" "export MOCK_ZOT_DARK=1"
_1c6_ghcr=$(_1c_count '^PULL:ghcr\.io/' "$T1C6/pulls.txt")
read_state_reason_and_exit "$T1C6/ci-deploy.state" _1c6_reason _1c6_exit
if [[ "$_1c6_ghcr" -eq 0 && "$_1c6_reason" == "image_pull_failed" && "$(cat "$T1C6/rc")" != "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-6 zot-dark is terminal: zero ghcr.io pulls, image_pull_failed, deploy aborts with the old container live (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-6 (ghcr_pulls=$_1c6_ghcr reason=$_1c6_reason rc=$(cat "$T1C6/rc") pulls=[$(tr '\n' ' ' < "$T1C6/pulls.txt")])"
fi
rm -rf "$T1C6"; unset T1C6 _1c6_ghcr _1c6_reason _1c6_exit

# T-1c-7 / AC-F7 (P7): the bounded transient retry SURVIVES the deletion and now fires on the ZOT
# arm. Deleting `_ghcr_pull_or_recover` wholesale would have taken the only retry loop on the path
# that is about to carry production alone, and left the seven T-6525-* rows exercising nothing.
TOTAL=$((TOTAL + 1))
T1C7="$(mktemp -d)"
_1c_place "$T1C7"
echo 2 > "$T1C7/zot-transient"
run_1c "$T1C7" "export MOCK_ZOT_CONFIGURED=1 PULL_TRANSIENT_RETRY_SLEEPS='0 0' MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE='$T1C7/zot-transient'"
_1c7_zot=$(_1c_count '^PULL:10\.0\.1\.30:5000/' "$T1C7/pulls.txt")
_1c7_ghcr=$(_1c_count '^PULL:ghcr\.io/' "$T1C7/pulls.txt")
_1c7_recov=$(_1c_count 'transient_recovered' "$T1C7/logger.txt" "$T1C7/out.txt")
_1c7_named_zot=no
if [[ "$(_1c_lines 'transient_recovered' "$T1C7/logger.txt" "$T1C7/out.txt")" == *'10.0.1.30:5000'* ]]; then _1c7_named_zot=yes; fi
if [[ "$_1c7_zot" -eq 3 && "$_1c7_ghcr" -eq 0 && "$_1c7_named_zot" == "yes" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-7 the transient retry fires on the zot arm (3 zot pulls, 0 ghcr) and transient_recovered names the zot ref (#8036 1c / #6525)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-7 (zot_pulls=$_1c7_zot want 3, ghcr_pulls=$_1c7_ghcr want 0, recovery_names_zot=$_1c7_named_zot, recov_lines=$_1c7_recov)"
fi
rm -rf "$T1C7"; unset T1C7 _1c7_zot _1c7_ghcr _1c7_recov _1c7_named_zot

# T-1c-7b (P7, the break-glass lever): PULL_TRANSIENT_RETRY_SLEEPS="" — an EMPTY value, not unset
# — must still DISABLE the retry. ci-deploy.sh uses `${PULL_TRANSIENT_RETRY_SLEEPS-2 4}` (`-`, not
# `:-`) precisely so an explicit empty survives; the lever is why that spelling is load-bearing,
# and moving the loop onto the zot arm is exactly when a `:-` could be reintroduced unnoticed.
TOTAL=$((TOTAL + 1))
T1C7B="$(mktemp -d)"
_1c_place "$T1C7B"
echo 9 > "$T1C7B/zot-transient"
run_1c "$T1C7B" "export MOCK_ZOT_CONFIGURED=1 PULL_TRANSIENT_RETRY_SLEEPS='' MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE='$T1C7B/zot-transient'"
_1c7b_zot=$(_1c_count '^PULL:10\.0\.1\.30:5000/' "$T1C7B/pulls.txt")
if [[ "$_1c7b_zot" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-7b an EMPTY PULL_TRANSIENT_RETRY_SLEEPS still disables the retry on the zot arm (exactly one pull) (#8036 1c / #6525)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-7b break-glass disable lever (zot_pulls=$_1c7b_zot, want 1)"
fi
rm -rf "$T1C7B"; unset T1C7B _1c7b_zot

# T-1c-10 / AC-F9: the FR-C1 breadcrumb survives the branch deletion (it sits PHYSICALLY INSIDE the
# deleted fallback block), drops its "falling back to GHCR" suffix, and reports the FINAL attempt's
# stderr. The mock's transient stderr carries its countdown, so first-vs-final is falsifiable: with
# 3 armed and 2 retries the attempts emit remaining=3,2,1 and the breadcrumb must carry 1.
TOTAL=$((TOTAL + 1))
T1C10="$(mktemp -d)"
_1c_place "$T1C10"
echo 3 > "$T1C10/zot-transient"
run_1c "$T1C10" "export MOCK_ZOT_CONFIGURED=1 PULL_TRANSIENT_RETRY_SLEEPS='0 0' MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE='$T1C10/zot-transient'"
_1c10_crumb="$(_1c_lines 'IMAGE_PULL: zot pull failed' "$T1C10/logger.txt" | tail -1)"
if [[ -n "$_1c10_crumb" && "$_1c10_crumb" == *"zot-attempt-remaining=1"* \
      && "$_1c10_crumb" != *"zot-attempt-remaining=3"* && "$_1c10_crumb" != *"falling back to GHCR"* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-10 the FR-C1 breadcrumb survives, reports the FINAL attempt's stderr, and no longer claims a GHCR fallback (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-10 breadcrumb: ${_1c10_crumb:-<absent>}"
fi
rm -rf "$T1C10"; unset T1C10 _1c10_crumb

# T-1c-14: the breadcrumb's SHAPE. journald records are newline-delimited and Vector parses per
# line, so an uncollapsed tail SPLITS the record and the reason lands on a line no longer carrying
# the IMAGE_PULL marker the Better Stack query greps for — worse than saying nothing.
TOTAL=$((TOTAL + 1))
T1C14="$(mktemp -d)"
_1c_place "$T1C14"
run_1c "$T1C14" "export MOCK_ZOT_CONFIGURED=1 MOCK_ZOT_PULL_FAIL=1 MOCK_ZOT_PULL_FAIL_STDERR='ZOTSENTINELHEAD
$(printf 'x%.0s' $(seq 1 500))'"
_1c14_n=$(_1c_count 'IMAGE_PULL: zot pull failed' "$T1C14/logger.txt")
_1c14_crumb="$(_1c_lines 'IMAGE_PULL: zot pull failed' "$T1C14/logger.txt" | tail -1)"
_1c14_len=${#_1c14_crumb}
if [[ "$_1c14_n" -ge 1 && "$_1c14_crumb" == *"reason="* && "$_1c14_len" -le 600 \
      && "$_1c14_crumb" != *"ZOTSENTINELHEAD"* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-14 the breadcrumb is one line, carries reason=, and is bounded to the stderr TAIL (#8036 1c / FR-C1)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-14 (lines=$_1c14_n len=$_1c14_len crumb=${_1c14_crumb:0:160})"
fi
rm -rf "$T1C14"; unset T1C14 _1c14_n _1c14_crumb _1c14_len

# T-1c-13 / AC-F8: every pull-path emitter names the ref ACTUALLY pulled. Pre-1c the zot arm's
# recovery and failure emitters read the GLOBAL $IMAGE, which on that arm is still the ghcr.io ref
# (the reassignment happens only after success) — ambiguous then, actively false now that no GHCR
# pull can occur at all.
TOTAL=$((TOTAL + 1))
T1C13="$(mktemp -d)"
_1c_place "$T1C13"
echo 1 > "$T1C13/zot-transient"
run_1c "$T1C13" "export MOCK_ZOT_CONFIGURED=1 PULL_TRANSIENT_RETRY_SLEEPS='0 0' MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE='$T1C13/zot-transient'"
# DENOMINATOR FIRST. `_1c13_bad` is a filtered count, so it is 0 both when every emitter names the
# zot ref AND when the selector matches nothing at all -- a later rename of the breadcrumb would
# green this row while printing "every pull-path emitter names the zot ref" over an empty set.
# The sibling T-1c-14 floors the same class; this row did not. Floor is >=1, the MEASURED count
# for this fixture (one `IMAGE_PULL: zot pull failed` breadcrumb on the transient-recovered arm) --
# not a guessed round number, which is the other half of how anti-vacuity floors go wrong.
_1c13_emitters=$(_1c_lines 'transient_recovered|pull_result|IMAGE_PULL:' "$T1C13/logger.txt" "$T1C13/out.txt" | grep -c . || true)
_1c13_bad=$(_1c_lines 'transient_recovered|pull_result|IMAGE_PULL:' "$T1C13/logger.txt" "$T1C13/out.txt" | grep -cE 'ghcr\.io/jikig-ai' || true)
_1c13_ghcrpull=$(_1c_count '^PULL:ghcr\.io/' "$T1C13/pulls.txt")
_1c13_zotpull=$(_1c_count '^PULL:10\.0\.1\.30:5000/' "$T1C13/pulls.txt")
if [[ "$_1c13_bad" -eq 0 && "$_1c13_ghcrpull" -eq 0 && "$_1c13_zotpull" -eq 2 && "$_1c13_emitters" -ge 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-13 on the zot arm every pull and every pull-path emitter names the zot ref, none names a ghcr.io ref (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-13 (emitters_naming_ghcr=$_1c13_bad ghcr_pulls=$_1c13_ghcrpull zot_pulls=$_1c13_zotpull emitters_seen=$_1c13_emitters want 0/0/2/>=1)"
fi
rm -rf "$T1C13"; unset T1C13 _1c13_bad _1c13_ghcrpull _1c13_zotpull _1c13_emitters

# T-1c-11: `_try_local_cache_reload` becomes the ONLY tier between a zot miss and image_pull_failed.
# Not edited by this PR — this row pins that the deletion of the GHCR leg above it did not make it
# unreachable. Same-version reload of the RUNNING image.
TOTAL=$((TOTAL + 1))
T1C11="$(mktemp -d)"
_1c_place "$T1C11"
run_1c "$T1C11" "export MOCK_ZOT_CONFIGURED=1 MOCK_ZOT_PULL_FAIL=1 MOCK_RUNNING_IMAGE_ID=sha256:cafe1c MOCK_RUNNING_IMAGE_TAG=v1.0.0"
_1c11_lc=$(_1c_count 'local-cache' "$T1C11/logger.txt" "$T1C11/out.txt")
_1c11_reuse=$(_1c_count 'reused_local_reload' "$T1C11/logger.txt" "$T1C11/out.txt")
_1c11_ghcr=$(_1c_count '^PULL:ghcr\.io/' "$T1C11/pulls.txt")
if [[ "$_1c11_lc" -ge 1 && "$_1c11_reuse" -ge 1 && "$_1c11_ghcr" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-11 a zot miss on a same-version reload still reaches the local-cache tier, with no GHCR pull in between (#8036 1c / #6512)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-11 (local_cache=$_1c11_lc reused=$_1c11_reuse ghcr_pulls=$_1c11_ghcr)"
fi
rm -rf "$T1C11"; unset T1C11 _1c11_lc _1c11_reuse _1c11_ghcr

# T-1c-12: zot exhausted with NO local-cache candidate → pull_failure_event, image_pull_failed, and
# the previous container still running (the deploy aborts rather than swapping).
TOTAL=$((TOTAL + 1))
T1C12="$(mktemp -d)"
_1c_place "$T1C12"
run_1c "$T1C12" "export MOCK_ZOT_CONFIGURED=1 MOCK_ZOT_PULL_FAIL=1"
read_state_reason_and_exit "$T1C12/ci-deploy.state" _1c12_reason _1c12_exit
_1c12_ghcr=$(_1c_count '^PULL:ghcr\.io/' "$T1C12/pulls.txt")
if [[ "$_1c12_reason" == "image_pull_failed" && "$_1c12_ghcr" -eq 0 && "$(cat "$T1C12/rc")" != "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-12 zot exhausted with no local-cache candidate ends image_pull_failed, with zero GHCR pulls (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-12 (reason=$_1c12_reason ghcr_pulls=$_1c12_ghcr rc=$(cat "$T1C12/rc"))"
fi
rm -rf "$T1C12"; unset T1C12 _1c12_reason _1c12_exit _1c12_ghcr

# T-1c-15: a genuine NEW-version deploy whose zot pull fails must NOT be rescued from the local
# cache — that would serve stale bits and report the new release as deployed. The running image
# carries an OLDER tag, so the tier declines and the deploy hard-fails.
TOTAL=$((TOTAL + 1))
T1C15="$(mktemp -d)"
_1c_place "$T1C15"
run_1c "$T1C15" "export MOCK_ZOT_CONFIGURED=1 MOCK_ZOT_PULL_FAIL=1 MOCK_RUNNING_IMAGE_ID=sha256:cafe15 MOCK_RUNNING_IMAGE_TAG=v0.9.0"
read_state_reason_and_exit "$T1C15/ci-deploy.state" _1c15_reason _1c15_exit
_1c15_lc=$(_1c_count 'local-cache' "$T1C15/logger.txt" "$T1C15/out.txt")
if [[ "$_1c15_reason" == "image_pull_failed" && "$_1c15_lc" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1c-15 a new-version deploy whose zot pull fails hard-fails rather than serving the older running image (#8036 1c / #6512)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1c-15 (reason=$_1c15_reason local_cache_emits=$_1c15_lc)"
fi
rm -rf "$T1C15"; unset T1C15 _1c15_reason _1c15_exit _1c15_lc

echo "--- #6428 pre-swap image freshness (stale-but-signed image never reaches the canary) ---"
# A zot that serves an OLD but validly signed image for the requested tag passes the cosign verify
# (the old image IS validly signed). The only property that tells the two apart is the version the
# image was BUILT as: the release bakes ENV BUILD_VERSION=<next> into the image it tags v<next>. The
# check reads it from VERIFIED_REF and aborts before the plugin seed, the canary and the swap. It
# fails CLOSED: a version it cannot establish (no BUILD_VERSION, `dev`, inspect failure) aborts too.
# Every row runs in trace mode so the "never reached the canary" half of the property is observed
# on the docker call stream itself: a check moved AFTER the canary run (a reorder, not a delete)
# still ends image_stale_version, and only the absent `run`/`create` markers catch it.
#
# run_6428 <workdir> [extra] [tag]: one traced deploy (default v1.0.0) with the journald sink, the
# Sentry sink, the freshness-inspect recorder, the state file and stdout/stderr pinned in <workdir>.
run_6428() {
  local d="$1" extra="${2:-}" tag="${3:-v1.0.0}" rc=0
  assert_fixture_dir "$d"
  : > "$d/logger.txt"; : > "$d/sentry.txt"; : > "$d/inspect.txt"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform $tag"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    # The plugin mount lives in <workdir> so an abort row can assert the seed never ran: the seed's
    # `docker create` is redirected to /dev/null by ci-deploy.sh, so its trace marker never reaches
    # out.txt and cannot witness the ordering on its own.
    export PLUGIN_MOUNT_DIR="$d/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$d/ci-deploy.state"
    export MOCK_DOCKER_MODE="trace"
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"
    export MOCK_SENTRY_CAPTURE_FILE="$d/sentry.txt"
    export MOCK_FRESHNESS_INSPECT_FILE="$d/inspect.txt"
    eval "$extra"
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT"
  ) >"$d/out.txt" 2>&1 || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}
# _6428_started <workdir>: 1 when the deploy touched ANY app container: the canary/production `run`
# (traced), or the plugin seed — since #8743 the seed IS a `docker run` whose stdout is not
# redirected (it carries PLUGIN_SEED_PROBE to journald), so its DOCKER_TRACE:run marker lands in
# out.txt; the plugin-mount mkdir the seed block performs is the second witness. The cosign verify
# `run` is answered before the mock's mode case and never traces.
_6428_started() { if grep -qE '^DOCKER_TRACE:(run|create)$' "$1/out.txt" || [[ -e "$1/plugin-mount" ]]; then echo 1; else echo 0; fi; }
# _6428_event <workdir> <field>: a field of the captured op=image-freshness Sentry event ("" if none).
_6428_event() { jq -rs --arg f "$2" '[.[] | select(.tags.op=="image-freshness")][0] | if . == null then "" elif $f == "level" then .level else .tags[$f] end' "$1/sentry.txt" 2>/dev/null; }
# _6428_abort <label> <extra> <expected-reason> <expected-result> [tag]: one row asserting the
# deploy aborted with <reason>, started NO app container, logged the fail marker and emitted an
# error event carrying <result>.
_6428_abort() {
  local label="$1" extra="$2" want_reason="$3" want_result="$4" tag="${5:-v1.0.0}" d reason exitc
  TOTAL=$((TOTAL + 1)); d="$(mktemp -d)"
  run_6428 "$d" "$extra" "$tag"
  read_state_reason_and_exit "$d/ci-deploy.state" reason exitc
  if [[ "$(cat "$d/rc")" != "0" && "$reason" == "$want_reason" && "$exitc" == "1" && "$(_6428_started "$d")" == "0" ]] \
     && grep -q "IMAGE_FRESHNESS_FAIL: result=$want_result " "$d/logger.txt" \
     && grep -q "DEPLOY_ABORT: image freshness check refused .* ($want_reason)" "$d/logger.txt" \
     && [[ "$(_6428_event "$d" level)" == "error" && "$(_6428_event "$d" freshness_result)" == "$want_result" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $label → $reason, no app container, error event freshness_result=$want_result (#6428)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $label (rc=$(cat "$d/rc") reason=$reason exit_code=$exitc want=$want_reason app_container_started=$(_6428_started "$d") event_level=$(_6428_event "$d" level) event_result=$(_6428_event "$d" freshness_result))"
    printf '        traces: %s\n' "$(grep '^DOCKER_TRACE:' "$d/out.txt" | tr '\n' ' ')"
  fi
  rm -rf "$d"
}

# F1 (the RED fixture): the image zot served for v1.0.0 was built as 0.9.9. Before #6428 this
# deploy verified the (valid) signature and went on to the canary and the swap.
_6428_abort "F1 an image built as 0.9.9 served for v1.0.0" \
  "export MOCK_IMAGE_BUILD_VERSION=0.9.9" image_stale_version version_mismatch
# F8: exact comparison, not a prefix/suffix/substring one (a `$expected*` or `*$expected` glob, or an
# unanchored grep, would pass these).
_6428_abort "F8a BUILD_VERSION 1.0.00 for v1.0.0 (prefix)" \
  "export MOCK_IMAGE_BUILD_VERSION=1.0.00" image_stale_version version_mismatch
_6428_abort "F8b BUILD_VERSION 11.0.0 for v1.0.0 (suffix)" \
  "export MOCK_IMAGE_BUILD_VERSION=11.0.0" image_stale_version version_mismatch
# F9: the key is matched WHOLE — a decoy X_BUILD_VERSION=1.0.0 printed first must not be read as
# the image's version (a `*BUILD_VERSION=*` parse would take it and pass).
_6428_abort "F9a decoy X_BUILD_VERSION=1.0.0 before BUILD_VERSION=0.9.9" \
  "export MOCK_IMAGE_ENV_EXTRA=X_BUILD_VERSION=1.0.0 MOCK_IMAGE_BUILD_VERSION=0.9.9" image_stale_version version_mismatch
_6428_abort "F9b decoy X_BUILD_VERSION=1.0.0 and no BUILD_VERSION" \
  "export MOCK_IMAGE_ENV_EXTRA=X_BUILD_VERSION=1.0.0 MOCK_IMAGE_BUILD_VERSION=" image_version_unverifiable version_absent
# F3: fail CLOSED — a version the check cannot establish aborts rather than deploying unverified.
# F10: two BUILD_VERSION entries (the matching one FIRST) — the value the process sees is not
# decidable from the config, so it is refused rather than read first-wins.
_6428_abort "F10 two BUILD_VERSION entries (1.0.0 then 0.9.9)" \
  "export MOCK_IMAGE_ENV_EXTRA=BUILD_VERSION=1.0.0 MOCK_IMAGE_BUILD_VERSION=0.9.9" image_version_unverifiable version_ambiguous
# F12: an EMPTY `BUILD_VERSION=` line (present but valueless) is unverifiable, not a mismatch.
_6428_abort "F12 an empty BUILD_VERSION= line" \
  "export MOCK_IMAGE_ENV_EXTRA=BUILD_VERSION= MOCK_IMAGE_BUILD_VERSION=" image_version_unverifiable version_absent
# F13 (the THIRD VERIFIED_REF arm): WARN mode with no resolvable RepoDigest runs the mutable TAG
# (verify_image_signature's inspect_failed fallback) — the freshness check still reads it and aborts.
_6428_abort "F13 WARN tag-fallback VERIFIED_REF with an image built as 0.9.9" \
  "export IMAGE_VERIFY_MODE=warn MOCK_INSPECT_NO_DIGEST=1 MOCK_IMAGE_BUILD_VERSION=0.9.9" image_stale_version version_mismatch
_6428_abort "F3a image with no BUILD_VERSION" \
  "export MOCK_IMAGE_BUILD_VERSION=" image_version_unverifiable version_absent
_6428_abort "F3b image built as dev" \
  "export MOCK_IMAGE_BUILD_VERSION=dev" image_version_unverifiable version_absent
_6428_abort "F3c docker inspect of the verified ref fails" \
  "export MOCK_IMAGE_INSPECT_FAIL=1" image_version_unverifiable inspect_failed
# F5 (the SECOND member of the VERIFIED_REF assembly): the local-cache rescue arm (zot misses, the
# running container's image is reused for a same-version reload) is checked like the verified arm.
_6428_abort "F5a local-cache rescue whose running image was built as 0.9.9" \
  "export MOCK_ZOT_PULL_FAIL=1 MOCK_RUNNING_IMAGE_ID=sha256:6428ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff MOCK_RUNNING_IMAGE_TAG=v1.0.0 MOCK_IMAGE_BUILD_VERSION=0.9.9" \
  image_stale_version version_mismatch

# F11: a hostile BUILD_VERSION (an ANSI escape, a CR) still aborts, and never reaches journald or
# the Sentry payload raw — both carry the bounded <invalid:len=N> display form instead.
TOTAL=$((TOTAL + 1)); T6428="$(mktemp -d)"
run_6428 "$T6428" "export MOCK_IMAGE_BUILD_VERSION=\$'0.9.9\\e[31m\\r'"
read_state_reason_and_exit "$T6428/ci-deploy.state" _f11_reason _f11_exit
if [[ "$_f11_reason" == "image_stale_version" ]] \
   && grep -q 'actual=<invalid:len=' "$T6428/logger.txt" \
   && ! grep -q $'\e' "$T6428/logger.txt" && ! grep -q $'\r' "$T6428/logger.txt" \
   && [[ "$(jq -rs '[.[] | select(.tags.op=="image-freshness")][0].extra.actual' "$T6428/sentry.txt" 2>/dev/null)" == "<invalid:len="* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: F11 a control-character BUILD_VERSION aborts and is displayed only in its bounded form (#6428)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: F11 (reason=$_f11_reason; logger: $(grep -c IMAGE_FRESHNESS_FAIL "$T6428/logger.txt"))"
fi
rm -rf "$T6428"; unset _f11_reason _f11_exit

# F2 (must PASS, the canonical): a release-built image (BUILD_VERSION 1.0.0 for v1.0.0) deploys, the
# canary docker trace is byte-identical to the canary-success row above, the liveness marker the
# post-merge evidence greps for is written, and no freshness event is emitted.
TOTAL=$((TOTAL + 1)); T6428="$(mktemp -d)"
run_6428 "$T6428"
_f2_traces=$(sed -n 's/^DOCKER_TRACE://p' "$T6428/out.txt" | tr '\n' '|' | sed 's/|$//')
if [[ "$(cat "$T6428/rc")" == "0" && "$_f2_traces" == "image|pull|stop|rm|run|run|exec|stop|rm|stop|rm|ps|run" ]] \
   && grep -q 'IMAGE_FRESHNESS: ok ref=.* expected=1.0.0 actual=1.0.0$' "$T6428/logger.txt" \
   && [[ -z "$(_6428_event "$T6428" level)" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: F2 a self-consistent image deploys with the unchanged canary trace and logs IMAGE_FRESHNESS: ok, no freshness event (#6428)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: F2 (rc=$(cat "$T6428/rc") traces=$_f2_traces ok_marker=$(grep -c 'IMAGE_FRESHNESS: ok ' "$T6428/logger.txt"))"
fi
# F4 (same run): the check read the VERIFIED DIGEST, not the mutable tag — the mock answers every
# non-inngest ref the same way, so only the recorded ref tells VERIFIED_REF from $IMAGE:$TAG.
TOTAL=$((TOTAL + 1))
_f4_ref="$(head -1 "$T6428/inspect.txt")"
if [[ "$(wc -l < "$T6428/inspect.txt")" -eq 1 && "$_f4_ref" == *"/jikig-ai/soleur-web-platform@sha256:"* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: F4 the freshness check inspects the verified digest ($_f4_ref), exactly once (#6428)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: F4 inspected refs: $(tr '\n' ' ' < "$T6428/inspect.txt")"
fi
rm -rf "$T6428"; unset _f2_traces _f4_ref

# F5b (must PASS): a same-version local-cache reload of a running image built as 1.0.0 reloads, and
# the ref inspected is the running image ID (the rescue arm, not a digest).
TOTAL=$((TOTAL + 1)); T6428="$(mktemp -d)"
run_6428 "$T6428" "export MOCK_ZOT_PULL_FAIL=1 MOCK_RUNNING_IMAGE_ID=sha256:6428ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff MOCK_RUNNING_IMAGE_TAG=v1.0.0"
read_state_reason_and_exit "$T6428/ci-deploy.state" _f5_reason _f5_exit
if [[ "$(cat "$T6428/rc")" == "0" && "$_f5_reason" == "ok" && "$_f5_exit" == "0" && "$(head -1 "$T6428/inspect.txt")" == "sha256:6428ffff"* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: F5b a same-version local-cache reload of a matching running image reloads, inspecting the running image ID (#6428)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: F5b (rc=$(cat "$T6428/rc") reason=$_f5_reason inspected=$(head -1 "$T6428/inspect.txt"))"
fi
rm -rf "$T6428"; unset _f5_reason _f5_exit

# F7 (must PASS, NOT the canonical): a different release (v10.20.30) with its version pinned
# explicitly — a guard that rejects everything, or one hard-wired to the canonical v1.0.0, fails here.
TOTAL=$((TOTAL + 1)); T6428="$(mktemp -d)"
run_6428 "$T6428" "export MOCK_IMAGE_BUILD_VERSION=10.20.30" v10.20.30
read_state_reason_and_exit "$T6428/ci-deploy.state" _f7_reason _f7_exit
if [[ "$(cat "$T6428/rc")" == "0" && "$_f7_reason" == "ok" && "$_f7_exit" == "0" ]] \
   && grep -q 'IMAGE_FRESHNESS: ok ref=.* expected=10.20.30 actual=10.20.30$' "$T6428/logger.txt"; then
  PASS=$((PASS + 1)); echo "  PASS: F7 BUILD_VERSION=10.20.30 for v10.20.30 deploys (#6428)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: F7 (rc=$(cat "$T6428/rc") reason=$_f7_reason)"
fi
rm -rf "$T6428"; unset T6428 _f7_reason _f7_exit

echo "--- #8609 Guard 7: GitHub App key overlay + canary key check, BOTH assembly sites ---"
# Property (plan 2026-09-30-security-evict-runtime-app-key-from-prd-reachability §Guard 7, as amended
# by the CTO ruling on PR #9263): a container gets exactly one GITHUB_APP_PRIVATE_KEY, taken from
# soleur-github-app only when the read token is present, the image passed the MAIN-pinned cosign
# verify in this run (ci) or its digest equals the last one ci-deploy verified (boot), no prd name
# falls in a runtime-hijack class, and the fetch succeeds; every other prd line survives; it is
# promoted only after the probe (under `env -i`) accepted that key IN THE CANARY (or could not reach
# GitHub); the token itself never reaches an env-file, a child's env or argv, or a log/Sentry sink.
# Two assembly sites carry the shared block: ci-deploy.sh (driven end to end, trace mode) and
# soleur-host-bootstrap.sh's soleur-doppler-download + soleur-github-app-key-check (driven by the
# boot-site driver below, under dash where available — the host's /bin/sh).
#
# Every mutation row: (1) the mutation is applied to a COPY and proven to have LANDED (the copy
# differs from the pristine one), (2) the unmutated control is green on every site the row names,
# (3) the mutant is RED on EVERY site it names — and RED means its own property check failed, never
# a crash or an unrelated canary failure (those are scored as a FAILED row, test-design F11). A row
# whose anchor drifted therefore fails loudly instead of measuring the pristine script. Fixture keys
# are generated here (openssl) and never printed.
GAK_FIX="$(mktemp -d)"
GAK_TOKEN="dp.st.prd.""guard7-app-key-read-fixture"
GAK_TOKEN_B64="$(printf '%s' "$GAK_TOKEN" | base64 | tr -d '\n')"
GAK_PRD_TOKEN="dp.st.prd.""guard7-prd-read-fixture"
GAK_STDERR_CANARY="dp.st.prd.""guard7-doppler-stderr-canary"
GAK_DIGEST="sha256:$(printf '0%.0s' {1..64})"
GAK_REF_OK="10.0.1.30:5000/jikig-ai/soleur-web-platform@$GAK_DIGEST"
# What verify_image_signature echoes on rc 0 in this harness (zot armed by default, create_base_mocks).
GAK_CI_VERIFIED="10.0.1.30:5000/jikig-ai/soleur-web-platform@$GAK_DIGEST"
GAK_BOOT="$SCRIPT_DIR/soleur-host-bootstrap.sh"
GAK_SH="$(command -v dash || command -v sh)"
GAK_REAL_MV="$(command -v mv)"
# One line, literal `\n` separators — the Doppler docker-format shape measured in plan §0.2.
_gak_pem() {
  local pem
  pem="$(openssl genrsa 2048 2>/dev/null || true)"
  [[ -n "$pem" ]] || pem="$(printf -- '-----BEGIN RSA PRIVATE KEY-----\n%s\n-----END RSA PRIVATE KEY-----' "synthesized-$1")"
  printf '%s' "$pem" | awk 'BEGIN{ORS=""} NR>1{print "\\n"} {print}'
}
GAK_PRD_KEY="$(_gak_pem prd)"; GAK_ISO_KEY="$(_gak_pem iso)"; GAK_RETIRED_KEY="$(_gak_pem retired)"
# Slices from the middle of each key body: never header text two keys share.
GAK_ISO_MARK="${GAK_ISO_KEY:80:40}"; GAK_PRD_MARK="${GAK_PRD_KEY:80:40}"
# The base prd env carries one legitimate name of each excepted shape (NODE_ENV, the app's GIT_DATA_*
# config), so every control proves the hijack refusal does not over-reach.
_gak_prd_base() { printf 'KEY=value\nDOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nDOPPLER_ENVIRONMENT=prd\nNODE_ENV=production\nGIT_DATA_SSH_HOST=git.example.invalid\nGITHUB_APP_ID=4242\n'; }
{ _gak_prd_base; printf 'GITHUB_APP_PRIVATE_KEY=%s\nZZ_LAST=1\n' "$GAK_PRD_KEY"; } > "$GAK_FIX/prd.env"
{ printf 'GITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_PRD_KEY"; _gak_prd_base; printf 'GITHUB_APP_PRIVATE_KEY=%s\nZZ_LAST=1\n' "$GAK_PRD_KEY"; } > "$GAK_FIX/prd-twice.env"
{ _gak_prd_base; printf 'ZZ_LAST=1\n'; } > "$GAK_FIX/prd-nokey.env"
{ _gak_prd_base; printf 'GITHUB_APP_PRIVATE_KEY=EVICTED_SEE_ADR_241\nZZ_LAST=1\n'; } > "$GAK_FIX/prd-evicted.env"
# The parked _RETIRED name shares the prefix: the mock's `^GITHUB_APP_PRIVATE_KEY=` grep must not pick it up
# for the single-name read (a real host token cannot see it at all, the stub can).
printf 'GITHUB_APP_PRIVATE_KEY_RETIRED=%s\nGITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_RETIRED_KEY" "$GAK_ISO_KEY" > "$GAK_FIX/app.env"
printf 'GITHUB_APP_PRIVATE_KEY_RETIRED=%s\n' "$GAK_RETIRED_KEY" > "$GAK_FIX/app-empty.env"
# A `mv` that refuses to rename the overlay's merge temp file (the atomic-write failure arm).
mkdir -p "$GAK_FIX/mvfail"
printf '#!/bin/bash\ncase "$*" in *.gak.*) exit 1 ;; esac\nexec %s "$@"\n' "$GAK_REAL_MV" > "$GAK_FIX/mvfail/mv"
chmod +x "$GAK_FIX/mvfail/mv"

# Runtime-hijack classes (#8609 d): <id> <one representative prd line> <the class's literal
# alternative in the refusal regex, as a mutation removes it>.
GAK_HIJACK_CLASSES=(
  "node|NODE_PATH=/workspaces/x|NODE_[A-Za-z0-9_]*|"
  "node_options|NODE_OPTIONS=--require /tmp/x.js|NODE_[A-Za-z0-9_]*|"
  "node_tls_reject|NODE_TLS_REJECT_UNAUTHORIZED=0|NODE_[A-Za-z0-9_]*|"
  "node_extra_ca|NODE_EXTRA_CA_CERTS=/tmp/evil-ca.pem|NODE_[A-Za-z0-9_]*|"
  "ld|LD_AUDIT=/tmp/x.so|LD_[A-Za-z0-9_]*|"
  "glibc|GLIBC_TUNABLES=glibc.malloc.x=1|GLIBC_[A-Za-z0-9_]*|"
  "git|GIT_CONFIG_COUNT=1|GIT_[A-Za-z0-9_]*|"
  "bash|BASH_ENV=/tmp/x|BASH_[A-Za-z0-9_]*|"
  "env|ENV=/tmp/x|ENV|"
  "path|PATH=/workspaces/bin:/usr/bin|PATH|"
  "shell|SHELL=/tmp/sh|SHELL|"
  "home|HOME=/workspaces|HOME|"
  "tmpdir|TMPDIR=/workspaces|TMPDIR|"
  "ssl|SSL_CERT_FILE=/tmp/ca.pem|SSL_[A-Za-z0-9_]*|"
  "openssl|OPENSSL_CONF=/tmp/o.cnf|OPENSSL_[A-Za-z0-9_]*|"
  "curl|CURL_CA_BUNDLE=/tmp/ca.pem|CURL_[A-Za-z0-9_]*|"
  "proxy_uc|HTTPS_PROXY=http://10.9.9.9:3128|[A-Za-z0-9_]*_PROXY|"
  "proxy_lc|https_proxy=http://10.9.9.9:3128|[A-Za-z0-9_]*_proxy|"
  "npm_lc|npm_config_userconfig=/tmp/x|npm_config_[A-Za-z0-9_]*|"
  "npm_uc|NPM_CONFIG_PREFIX=/tmp/x|NPM_CONFIG_[A-Za-z0-9_]*|"
  "python|PYTHONPATH=/tmp/x|PYTHON[A-Za-z0-9_]*|"
  "perl|PERL5OPT=-Mx|PERL[A-Za-z0-9_]*)"
)
for _hc in "${GAK_HIJACK_CLASSES[@]}"; do
  IFS='|' read -r _hid _hline _ <<<"$_hc"
  { _gak_prd_base; printf '%s\nGITHUB_APP_PRIVATE_KEY=%s\nZZ_LAST=1\n' "$_hline" "$GAK_PRD_KEY"; } > "$GAK_FIX/prd-hijack-$_hid.env"
done
# A bare NAME line (docker --env-file then copies the docker CLI's own value) and a leading-blank line.
{ _gak_prd_base; printf 'LD_PRELOAD\nGITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_PRD_KEY"; } > "$GAK_FIX/prd-hijack-bare.env"
{ _gak_prd_base; printf '  NODE_OPTIONS=--require /tmp/x.js\nGITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_PRD_KEY"; } > "$GAK_FIX/prd-hijack-ws.env"

# gak_mut <src> <dst> <old> <new> [all]: literal replace (first occurrence, or every one with `all`).
# An absent <old> copies <src> unchanged — the caller's landed-check then fails the row.
gak_mut() {
  GAK_OLD="$3" GAK_NEW="$4" GAK_ALL="${5:-}" python3 - "$1" "$2" <<'PY'
import os, sys
s = open(sys.argv[1]).read(); o = os.environ["GAK_OLD"]; n = os.environ["GAK_NEW"]
s = s.replace(o, n) if os.environ["GAK_ALL"] else s.replace(o, n, 1)
open(sys.argv[2], "w").write(s)
PY
}

# gak_run_ci <dir> <token yes|no> <prd-body> <script> [extra]: one traced web-platform deploy.
gak_run_ci() {
  local d="$1" tok="$2" body="$3" script="$4" extra="${5:-}" rc=0
  assert_fixture_dir "$d"
  : > "$d/calls.log"; : > "$d/gak.log"; : > "$d/logger.txt"; : > "$d/sentry.txt"
  { printf 'DOPPLER_TOKEN=%s\n' "$GAK_PRD_TOKEN"
    if [[ "$tok" == yes ]]; then printf 'GITHUB_APP_DOPPLER_TOKEN=%s\n' "$GAK_TOKEN"; fi; } > "$d/cred"
  sed "s#/etc/default/soleur-doppler-token#$d/cred#g" "$script" > "$d/ci-deploy.sh"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount" CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease" CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$d/ci-deploy.state" MOCK_DOCKER_MODE="trace"
    export GITHUB_APP_KEY_VERIFIED_REF_FILE="$d/verified-ref" MOCK_COSIGN_IDENTITY_SIM=1
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt" MOCK_SENTRY_CAPTURE_FILE="$d/sentry.txt"
    export MOCK_DOPPLER_CALL_LOG="$d/calls.log" MOCK_GAK_LOG="$d/gak.log" MOCK_GAK_TOKEN="$GAK_TOKEN"
    export MOCK_GAK_PRD_BODY="$body" MOCK_GAK_APP_BODY="$GAK_FIX/app.env" MOCK_GAK_STDERR_CANARY="$GAK_STDERR_CANARY"
    export MOCK_GAK_KEY_MARK="$GAK_ISO_MARK"
    GAK_PATH_PREFIX=""
    eval "$extra"
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token" PATH="${GAK_PATH_PREFIX:+$GAK_PATH_PREFIX:}$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$d/ci-deploy.sh"
  ) > "$d/out.txt" 2>&1 || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}

# gak_run_boot <dir> <token yes|no> <prd-body> <bootstrap> [extra]: the boot-site driver. Extracts
# the two baked helpers from <bootstrap> and replays cloud-init's terminal order: the download
# helper (overlay included, which LAUNCHES the check through the systemd-run stub), then `docker run
# --env-file` (snapshotted here, since that is the moment the container's env is fixed), then the
# check exactly as it was launched (the stub records the argv; the driver never calls it itself,
# so a helper that does not launch it emits nothing — test-design F3).
gak_run_boot() {
  local d="$1" tok="$2" body="$3" boot="$4" extra="${5:-}"
  assert_fixture_dir "$d"
  mkdir -p "$d/bin" "$d/detail"
  : > "$d/calls.log"; : > "$d/gak.log"; : > "$d/logger.txt"; : > "$d/emits.txt"
  awk "/cat > \/usr\/local\/bin\/soleur-doppler-download <[<]'DDLEOF'/{f=1;next} f&&/^DDLEOF\$/{f=0} f{print}" "$boot" > "$d/bin/soleur-doppler-download"
  awk "/cat > \/usr\/local\/bin\/soleur-github-app-key-check <[<]'GAKEOF'/{f=1;next} f&&/^GAKEOF\$/{f=0} f{print}" "$boot" > "$d/bin/soleur-github-app-key-check"
  create_mock_doppler "$d/bin"; create_mock_logger "$d/bin"
  # The boot helper's prd leg execs soleur-doppler-fetch by name (#9294 PR-B: the baked shim whose
  # whole body is the one bulk download line). Copy the REAL shim — its doppler exec resolves to the
  # mock first on PATH, so the production fetch chain is exercised end to end.
  cp "$SCRIPT_DIR/soleur-doppler-fetch.sh" "$d/bin/soleur-doppler-fetch"
  cat > "$d/bin/docker" <<'MOCK'
#!/bin/bash
case " $* " in *" --password-stdin "*) [ -t 0 ] || timeout 2 cat >/dev/null ;; esac
if [[ "${1:-}" == "inspect" ]]; then echo "${MOCK_BOOT_RUNNING:-true}"; exit 0; fi
if [[ "${1:-}" == "exec" && "$*" == *github-app-key-probe.mjs* ]]; then
  _gtok=0; _gkey=0; _giso=0
  if [[ -n "${MOCK_GAK_TOKEN:-}" ]] && { env | grep -v '^MOCK_' | grep -cF >/dev/null -- "$MOCK_GAK_TOKEN" || [[ "$*" == *"$MOCK_GAK_TOKEN"* ]]; }; then _gtok=1; fi
  if [[ -n "${MOCK_GAK_KEY_MARK:-}" && "$*" == *"$MOCK_GAK_KEY_MARK"* ]]; then _gkey=1; fi
  # shellcheck disable=SC2016
  if [[ "${3:-}" == /bin/sh && "${4:-}" == -c && "${5:-}" == *'exec /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin GITHUB_APP_ID="$GITHUB_APP_ID" GITHUB_APP_PRIVATE_KEY="$GITHUB_APP_PRIVATE_KEY" /usr/local/bin/node "$1"' ]]; then _giso=1; fi
  printf 'probe:%s token=%s key_argv=%s isolated=%s\n' "${2:-}" "$_gtok" "$_gkey" "$_giso" >> "$MOCK_GAK_LOG"
  if [[ "${MOCK_GAK_PLANTED_NODE:-}" == "1" && "$_giso" == 0 ]]; then printf 'github_app_key_probe=ok\n'; exit 0; fi
  if [[ -n "${MOCK_GAK_PROBE_OUT+x}" ]]; then printf '%s' "$MOCK_GAK_PROBE_OUT"; else printf 'github_app_key_probe=ok\n'; fi
  exit "${MOCK_GAK_PROBE_RC:-0}"
fi
exit 0
MOCK
  cat > "$d/bin/soleur-boot-emit" <<'MOCK'
#!/bin/bash
_t=0
if [[ -n "${MOCK_GAK_TOKEN:-}" ]] && { env | grep -v '^MOCK_' | grep -cF >/dev/null -- "$MOCK_GAK_TOKEN" || [[ "$*" == *"$MOCK_GAK_TOKEN"* ]]; }; then _t=1; fi
printf 'emit:%s env_token=%s\n' "$1" "$_t" >> "$MOCK_GAK_LOG"
printf '%s %s %s\n' "$1" "$2" "$(cat "$SOLEUR_STAGE_DETAIL_DIR/$1" 2>/dev/null)" >> "$MOCK_BOOT_EMITS"
MOCK
  cat > "$d/bin/systemd-run" <<'MOCK'
#!/bin/bash
_t=0
if [[ -n "${MOCK_GAK_TOKEN:-}" ]] && { env | grep -v '^MOCK_' | grep -cF >/dev/null -- "$MOCK_GAK_TOKEN" || [[ "$*" == *"$MOCK_GAK_TOKEN"* ]]; }; then _t=1; fi
if [[ "${MOCK_SYSTEMD_RUN_FAIL:-}" == "1" ]]; then printf 'systemd-run-failed env_token=%s %s\n' "$_t" "$*" >> "$MOCK_GAK_LOG"; exit 1; fi
printf 'systemd-run env_token=%s %s\n' "$_t" "$*" >> "$MOCK_GAK_LOG"
exit 0
MOCK
  chmod +x "$d/bin/"*
  { printf 'DOPPLER_TOKEN=%s\n' "$GAK_PRD_TOKEN"
    if [[ "$tok" == yes ]]; then printf 'GITHUB_APP_DOPPLER_TOKEN=%s\n' "$GAK_TOKEN"; fi; } > "$d/cred"
  printf '%s' "$GAK_REF_OK" > "$d/image-ref"
  printf '%s\n' "$GAK_REF_OK" > "$d/verified-ref"
  (
    export PATH="$d/bin:$TEST_PATH_BASE" HOME="$d" DOPPLER_TOKEN="$GAK_PRD_TOKEN"
    export SOLEUR_STAGE_DETAIL_DIR="$d/detail" SOLEUR_DOPPLER_ERRDIR="$d" SOLEUR_DOPPLER_ATTEMPTS=1
    export SOLEUR_DOPPLER_TOKEN_FILE="$d/cred" SOLEUR_IMAGE_REF_FILE="$d/image-ref"
    export SOLEUR_GAK_VERIFIED_REF_FILE="$d/verified-ref" GITHUB_APP_KEY_FETCH_BACKOFF=0
    export SOLEUR_GAK_STATE_FILE="$d/gak.state" SOLEUR_GAK_CHECK="$d/bin/soleur-github-app-key-check"
    export SOLEUR_GAK_WAIT_POLLS=1 SOLEUR_GAK_WAIT_SECS=0 MOCK_BOOT_EMITS="$d/emits.txt"
    export MOCK_DOPPLER_CALL_LOG="$d/calls.log" MOCK_GAK_LOG="$d/gak.log" MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"
    export MOCK_GAK_PRD_BODY="$body" MOCK_GAK_APP_BODY="$GAK_FIX/app.env" MOCK_GAK_STDERR_CANARY="$GAK_STDERR_CANARY"
    export MOCK_GAK_TOKEN="$GAK_TOKEN" MOCK_GAK_KEY_MARK="$GAK_ISO_MARK"
    GAK_PATH_PREFIX=""
    eval "$extra"
    if [[ -n "$GAK_PATH_PREFIX" ]]; then export PATH="$GAK_PATH_PREFIX:$PATH"; fi
    rc=0; "$GAK_SH" "$d/bin/soleur-doppler-download" "$d/envfile" || rc=$?
    printf '%s\n' "$rc" > "$d/rc"
    if [[ "$rc" == 0 ]]; then
      cp "$d/envfile" "$d/envfile.soleur-web-platform"
      printf 'run:soleur-web-platform\n' >> "$d/gak.log"
      if [[ "$(grep -c '^systemd-run ' "$d/gak.log")" == 1 ]]; then
        "$GAK_SH" "$(sed -n 's/^systemd-run .* //p' "$d/gak.log")" || true
      fi
    fi
  ) > "$d/out.txt" 2>&1
}

# --- readers -------------------------------------------------------------------------------------
_gak_st() { jq -r --arg f "$2" '.[$f] // "<absent>"' "$1/ci-deploy.state" 2>/dev/null || echo "<nostate>"; }
_gak_keys() { grep -c '^GITHUB_APP_PRIVATE_KEY=' "$1/envfile.$2" 2>/dev/null || true; }
_gak_keyval() { sed -n 's/^GITHUB_APP_PRIVATE_KEY=//p' "$1/envfile.$2" 2>/dev/null | head -1; }
_gak_appcalls() { grep -c '^project=soleur-github-app ' "$1/calls.log" 2>/dev/null || true; }
_gak_appcalls_tok() { grep -cxF "project=soleur-github-app config=prd token=$GAK_TOKEN" "$1/calls.log" 2>/dev/null || true; }
_gak_sentry() { jq -rs --arg f "$2" '[.[] | select(.tags.op=="github-app-key")] | map(if $f == "level" then .level elif $f == "detail" then .extra.detail else .tags.classification end) | join(",")' "$1/sentry.txt" 2>/dev/null; }
_gak_line() { grep -n -m1 -xF "$2" "$1/gak.log" 2>/dev/null | cut -d: -f1; }
_gak_emits() { cut -d' ' -f1,2 "$1/emits.txt" 2>/dev/null | tr '\n' ',' | sed 's/,$//'; }
# _gak_env_intact <dir> <container> <prd-fixture>: every NON-key line of the prd env reached the
# container in order, no GITHUB_APP_PRIVATE_KEY_* line did, and exactly one key line is present
# (test-design F1/F4: an overlay that drops the prd env, or smuggles the _RETIRED key, is RED).
_gak_env_intact() {
  local f="$1/envfile.$2"
  [[ -f "$f" ]] || { GAK_WHY="$2: no env-file snapshot"; return 1; }
  if ! diff -q <(grep -v '^GITHUB_APP_PRIVATE_KEY=' "$3" | grep -v '^$') <(grep -v '^GITHUB_APP_PRIVATE_KEY=' "$f" | grep -v '^$') >/dev/null; then
    GAK_WHY="$2: the non-key prd lines did not survive the overlay intact"; return 1
  fi
  if grep -q '^GITHUB_APP_PRIVATE_KEY_' "$f"; then GAK_WHY="$2: a GITHUB_APP_PRIVATE_KEY_* line reached the container"; return 1; fi
  [[ "$(_gak_keys "$1" "$2")" == 1 ]] || { GAK_WHY="$2: $(_gak_keys "$1" "$2") key lines"; return 1; }
}
# _gak_no_token_leak <dir>: the app read token (raw or base64) and the isolated key's body appear in
# no env-file (token only), no child env/argv the mocks saw, and no log, Sentry, state or detail sink.
_gak_no_token_leak() {
  local f
  if grep -qF "$GAK_TOKEN" "$1"/envfile.* 2>/dev/null; then GAK_WHY="the app read token reached an env-file"; return 1; fi
  if grep -qE '(env_token|token|key_argv)=1' "$1/gak.log" 2>/dev/null; then
    GAK_WHY="the app read token (or the key, on the host argv) reached a child: $(grep -E '(env_token|token|key_argv)=1' "$1/gak.log" | head -1 | cut -c1-80)"; return 1
  fi
  for f in "$1/logger.txt" "$1/sentry.txt" "$1/out.txt" "$1/emits.txt" "$1/ci-deploy.state" "$1/gak.state" "$1"/detail/*; do
    [[ -f "$f" ]] || continue
    if grep -qF -e "$GAK_TOKEN" -e "$GAK_TOKEN_B64" -e "$GAK_ISO_MARK" -e "$GAK_PRD_MARK" "$f" 2>/dev/null; then
      GAK_WHY="a token/key byte reached ${f##*/}"; return 1
    fi
  done
  return 0
}
_gak_promoted() {  # predicate: 0 = promoted
  if [[ "$(cat "$1/rc")" == 0 && "$(_gak_st "$1" reason)" == ok ]] && grep -q '^run:soleur-web-platform ' "$1/gak.log"; then return 0; fi
  return 1
}
_gak_refused() {  # <dir> <reason>: predicate — refused with <reason>; production never started
  if [[ "$(cat "$1/rc")" != 0 && "$(_gak_st "$1" reason)" == "$2" ]] && ! grep -q '^run:soleur-web-platform ' "$1/gak.log"; then return 0; fi
  return 1
}
_gak_probe_in_canary_before_swap() {
  local c p s
  c="$(_gak_line "$1" 'run:soleur-web-platform-canary env_token=0')"
  p="$(grep -n -m1 '^probe:soleur-web-platform-canary ' "$1/gak.log" | cut -d: -f1 || true)"
  s="$(grep -n -m1 '^run:soleur-web-platform ' "$1/gak.log" | cut -d: -f1 || true)"
  # A predicate, not an `if`: guard-vacuity-floor reads any `if [[ … -lt … ]]` naming a counter
  # (`-n` matches the counter `n`) as an anti-vacuity floor, and this ordering check is not one.
  [[ -n "$c" && -n "$p" && -n "$s" && "$c" -lt "$p" && "$p" -lt "$s" ]] || return 1
  ! grep -q '^probe:soleur-web-platform ' "$1/gak.log"
}
_gak_record() { cat "$1/verified-ref" 2>/dev/null || echo "<absent>"; }
# The boot launch: exactly one systemd-run, of the check, under a per-boot unique unit name.
_gak_launched() {
  local l
  l="$(grep '^systemd-run ' "$1/gak.log" 2>/dev/null)" || l=""
  [[ "$(printf '%s\n' "$l" | grep -c .)" == 1 ]] || { GAK_WHY="systemd-run launches: $(printf '%s\n' "$l" | grep -c .)"; return 1; }
  [[ "$l" == *" $1/bin/soleur-github-app-key-check" ]] || { GAK_WHY="launched [$l]"; return 1; }
  [[ "$l" =~ --unit=soleur-github-app-key-check-[0-9a-f]+-[0-9]+\  ]] || { GAK_WHY="unit name is not per-boot unique: [$l]"; return 1; }
}

# --- per-scenario property checks: <site> <dir> → 0 when the property holds; GAK_WHY otherwise ---
_gak_chk_iso() {  # token present, both projects hold keys, verified image, probe ok (7.p2 and most rows' base)
  local s="$1" d="$2" c
  if [[ "$s" == ci ]]; then
    _gak_promoted "$d" || { GAK_WHY="not promoted (rc=$(cat "$d/rc") reason=$(_gak_st "$d" reason))"; return 1; }
    [[ "$(_gak_st "$d" github_app_key_source)/$(_gak_st "$d" github_app_key_fetch)/$(_gak_st "$d" github_app_key_probe)" == isolated/ok/ok ]] \
      || { GAK_WHY="state $(_gak_st "$d" github_app_key_source)/$(_gak_st "$d" github_app_key_fetch)/$(_gak_st "$d" github_app_key_probe)"; return 1; }
    for c in soleur-web-platform-canary soleur-web-platform; do
      [[ "$(_gak_keyval "$d" "$c")" == "$GAK_ISO_KEY" ]] || { GAK_WHY="$c env-file: isolated=no"; return 1; }
      _gak_env_intact "$d" "$c" "$GAK_FIX/prd.env" || return 1
    done
    _gak_probe_in_canary_before_swap "$d" || { GAK_WHY="probe not in the canary between its run and the swap: $(tr '\n' ' ' < "$d/gak.log")"; return 1; }
    grep -q '^probe:soleur-web-platform-canary .* isolated=1$' "$d/gak.log" || { GAK_WHY="the probe exec is not the env -i form"; return 1; }
    [[ -z "$(_gak_sentry "$d" cls)" ]] || { GAK_WHY="unexpected Sentry events: $(_gak_sentry "$d" cls)"; return 1; }
    [[ "$(_gak_record "$d")" == "$GAK_CI_VERIFIED" ]] || { GAK_WHY="verified-ref record [$(_gak_record "$d")] (want the verified digest)"; return 1; }
  else
    [[ "$(cat "$d/rc")" == 0 ]] || { GAK_WHY="helper rc=$(cat "$d/rc")"; return 1; }
    [[ "$(_gak_keyval "$d" soleur-web-platform)" == "$GAK_ISO_KEY" ]] || { GAK_WHY="env-file at docker run: isolated=no"; return 1; }
    _gak_env_intact "$d" soleur-web-platform "$GAK_FIX/prd.env" || return 1
    [[ "$(cat "$d/gak.state" 2>/dev/null)" == "source=isolated fetch=ok present=1 vref=match" ]] || { GAK_WHY="state [$(cat "$d/gak.state" 2>/dev/null)]"; return 1; }
    _gak_launched "$d" || return 1
    [[ "$(_gak_emits "$d")" == "github_app_key_ok info" ]] || { GAK_WHY="emits [$(_gak_emits "$d")]"; return 1; }
    grep -qF 'source=isolated fetch=ok present=1 vref=match probe=ok rc=0 up=1' "$d/emits.txt" || { GAK_WHY="detail [$(cat "$d/emits.txt")]"; return 1; }
    grep -q '^probe:soleur-web-platform .* isolated=1$' "$d/gak.log" || { GAK_WHY="the probe exec is not the env -i form"; return 1; }
  fi
  [[ "$(_gak_appcalls "$d")" == "${GAK_WANT_APPCALLS:-1}" && "$(_gak_appcalls_tok "$d")" == "${GAK_WANT_APPCALLS:-1}" ]] \
    || { GAK_WHY="app-project calls=$(_gak_appcalls "$d") with the app token=$(_gak_appcalls_tok "$d") (want ${GAK_WANT_APPCALLS:-1})"; return 1; }
  _gak_no_token_leak "$d" || return 1
  return 0
}
_gak_chk_prd() {  # token absent: prd key, no isolated call, no Sentry; boot reports ok_no_token at info (7.p1)
  local s="$1" d="$2"
  if [[ "$s" == ci ]]; then
    _gak_promoted "$d" && [[ "$(_gak_st "$d" github_app_key_source)/$(_gak_st "$d" github_app_key_fetch)" == prd/no_token ]] \
      && [[ "$(_gak_keyval "$d" soleur-web-platform)" == "$GAK_PRD_KEY" && -z "$(_gak_sentry "$d" cls)" ]] \
      || { GAK_WHY="rc=$(cat "$d/rc") state=$(_gak_st "$d" github_app_key_source)/$(_gak_st "$d" github_app_key_fetch) sentry=[$(_gak_sentry "$d" cls)]"; return 1; }
  else
    [[ "$(cat "$d/gak.state" 2>/dev/null)" == "source=prd fetch=no_token present=1 vref=match" && "$(_gak_emits "$d")" == "github_app_key_ok_no_token info" \
       && "$(_gak_keyval "$d" soleur-web-platform)" == "$GAK_PRD_KEY" ]] \
      || { GAK_WHY="state [$(cat "$d/gak.state" 2>/dev/null)] emits [$(_gak_emits "$d")]"; return 1; }
  fi
  _gak_env_intact "$d" soleur-web-platform "$GAK_FIX/prd.env" || return 1
  [[ "$(_gak_appcalls "$d")" == 0 ]] || { GAK_WHY="isolated project fetched with no token"; return 1; }
}
_gak_chk_transport() {  # probe could not reach GitHub → promote/serve, loudly (7.p3)
  if [[ "$1" == ci ]]; then
    _gak_promoted "$2" && [[ "$(_gak_st "$2" github_app_key_probe)" == transport && "$(_gak_sentry "$2" cls)" == probe_transport && "$(_gak_sentry "$2" level)" == warning ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") probe=$(_gak_st "$2" github_app_key_probe) sentry=[$(_gak_sentry "$2" cls)/$(_gak_sentry "$2" level)]"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_transport warning" ]] || { GAK_WHY="emits [$(_gak_emits "$2")]"; return 1; }
  fi
}
_gak_chk_absent() {  # an image without the probe (rc 127) → promote, but at WARNING both sites (7.p4, 7.a1)
  if [[ "$1" == ci ]]; then
    _gak_promoted "$2" && [[ "$(_gak_st "$2" github_app_key_probe)" == absent ]] && grep -q 'GITHUB_APP_KEY: class=probe_absent level=warning' "$2/logger.txt" \
      && [[ "$(_gak_sentry "$2" cls)" == probe_absent && "$(_gak_sentry "$2" level)" == warning ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") probe=$(_gak_st "$2" github_app_key_probe) sentry=[$(_gak_sentry "$2" cls)/$(_gak_sentry "$2" level)]"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_probe_absent warning" ]] || { GAK_WHY="emits [$(_gak_emits "$2")]"; return 1; }
  fi
}
_gak_chk_fetchfail() {  # token present, isolated fetch fails/answers wrong → degrade to prd, loudly, no stderr (7.p5, 7.2d)
  local f
  if [[ "$1" == ci ]]; then
    _gak_promoted "$2" && [[ "$(_gak_st "$2" github_app_key_source)/$(_gak_st "$2" github_app_key_fetch)" == prd/failed \
      && "$(_gak_keyval "$2" soleur-web-platform)" == "$GAK_PRD_KEY" && "$(_gak_sentry "$2" cls)" == fetch_failed && "$(_gak_sentry "$2" level)" == error ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") state=$(_gak_st "$2" github_app_key_source)/$(_gak_st "$2" github_app_key_fetch) sentry=[$(_gak_sentry "$2" cls)]"; return 1; }
  else
    [[ "$(cat "$2/gak.state" 2>/dev/null)" == "source=prd fetch=failed present=1 vref=match" && "$(_gak_emits "$2")" == "github_app_key_ok_fallback warning" \
       && "$(_gak_keyval "$2" soleur-web-platform)" == "$GAK_PRD_KEY" ]] \
      || { GAK_WHY="state [$(cat "$2/gak.state" 2>/dev/null)] emits [$(_gak_emits "$2")]"; return 1; }
  fi
  _gak_env_intact "$2" soleur-web-platform "$GAK_FIX/prd.env" || return 1
  for f in logger.txt sentry.txt out.txt emits.txt; do
    if grep -qF "$GAK_STDERR_CANARY" "$2/$f" 2>/dev/null; then GAK_WHY="Doppler stderr reached $f"; return 1; fi
  done
}
_gak_chk_flaky() {  # the isolated fetch fails once, then answers → the retry keeps the isolated key (7.r1)
  local rc=0
  GAK_WANT_APPCALLS=2 _gak_chk_iso "$@" || rc=1
  (( rc == 0 )) || return 1
  if [[ "$1" == ci ]]; then grep -q 'GITHUB_APP_KEY: class=ok level=info len=[0-9]* attempts=2' "$2/logger.txt" || { GAK_WHY="no attempts=2 ok line"; return 1; }
  else grep -q 'GITHUB_APP_KEY_BOOT: class=ok level=info len=[0-9]* attempts=2' "$2/logger.txt" || { GAK_WHY="no attempts=2 ok line"; return 1; }; fi
}
_gak_chk_missing() {  # no usable key in the env → refuse (ci) / stage missing at error (boot) (7.3, 7.4)
  if [[ "$1" == ci ]]; then
    _gak_refused "$2" canary_github_app_key_missing && [[ "$(_gak_st "$2" github_app_key_probe)" == missing ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason)"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_missing error" ]] || { GAK_WHY="emits [$(_gak_emits "$2")]"; return 1; }
  fi
}
_gak_chk_rejected() {  # the probe's rejected verdict (reason http_401) → refuse / stage rejected at error (7.9, 7.10)
  if [[ "$1" == ci ]]; then
    _gak_refused "$2" canary_github_app_key_rejected && [[ "$(_gak_sentry "$2" cls)" == probe_rejected ]] \
      && [[ "$(_gak_st "$2" github_app_key_probe_reason)" == http_401 && "$(_gak_sentry "$2" detail)" == *" reason=http_401" ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason) probe_reason=$(_gak_st "$2" github_app_key_probe_reason)"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_rejected error" ]] && grep -q ' reason=http_401 ' "$2/emits.txt" \
      || { GAK_WHY="emits [$(_gak_emits "$2")] detail [$(cat "$2/emits.txt")]"; return 1; }
  fi
}
_gak_chk_noverdict() {  # probe exits 1 with no verdict line → rejected/no_verdict (ci) / exec_failed (boot) (7.12)
  if [[ "$1" == ci ]]; then
    _gak_refused "$2" canary_github_app_key_rejected && [[ "$(_gak_st "$2" github_app_key_probe_reason)" == no_verdict ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason)"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_exec_failed error" ]] || { GAK_WHY="emits [$(_gak_emits "$2")]"; return 1; }
  fi
}
# token present, image NOT verified → no isolated fetch, prd key, loud (7.14, 7.14b, 7.b*, 7.c*, 7.e1).
# <want-vref> (boot only): the verified-ref verdict the state must carry.
_gak_unverified_core() {
  if [[ "$1" == ci ]]; then
    _gak_promoted "$2" && [[ "$(_gak_st "$2" github_app_key_fetch)" == unverified_image && "$(_gak_sentry "$2" cls)" == unverified_image ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") fetch=$(_gak_st "$2" github_app_key_fetch) sentry=[$(_gak_sentry "$2" cls)]"; return 1; }
    [[ "$(_gak_record "$2")" == "<absent>" ]] || { GAK_WHY="an unverified image was recorded as verified: [$(_gak_record "$2")]"; return 1; }
  else
    [[ "$(cat "$2/gak.state" 2>/dev/null)" == "source=prd fetch=unverified_image present=1 vref=$3" && "$(_gak_emits "$2")" == "github_app_key_ok_fallback warning" ]] \
      || { GAK_WHY="state [$(cat "$2/gak.state" 2>/dev/null)] emits [$(_gak_emits "$2")]"; return 1; }
  fi
  [[ "$(_gak_appcalls "$2")" == 0 && "$(_gak_keyval "$2" soleur-web-platform)" == "$GAK_PRD_KEY" ]] \
    || { GAK_WHY="app-project calls=$(_gak_appcalls "$2"); the unverified image received the isolated key"; return 1; }
}
_gak_chk_unverified() { _gak_unverified_core "$1" "$2" mismatch; }
_gak_chk_norec() { _gak_unverified_core "$1" "$2" absent; }
_gak_chk_recmismatch() { _gak_unverified_core "$1" "$2" mismatch; }
_gak_chk_tagref() { _gak_unverified_core "$1" "$2" match; }  # the record matches, but the ref is no digest
_gak_chk_sig() {  # a signature from a non-main ref / another repo → WARN fail-open, no key (7.b*)
  _gak_unverified_core "$1" "$2" mismatch || return 1
  grep -q 'IMAGE_VERIFY_FAIL: result=wrong_identity' "$2/logger.txt" || { GAK_WHY="the verify failure is not classified wrong_identity"; return 1; }
}
_gak_chk_cache() {  # the local-cache reload arm (#6512) → no key for a never-re-verified image (7.e1)
  _gak_unverified_core "$1" "$2" mismatch || return 1
  grep -q 'reused_local_reload' "$2/sentry.txt" || { GAK_WHY="the local-cache arm did not fire"; return 1; }
}
_gak_chk_hijack() {  # a runtime-hijack class in prd → refuse before any KEY-CARRYING container (7.15*; the
  # pre-overlay `run:soleur-plugin-seed` is the sanctioned #8743 seed — it holds no key, so it is the ONE
  # tolerated run line and must itself read env_token=0)
  if [[ "$1" == ci ]]; then
    [[ "$(cat "$2/rc")" != 0 && "$(_gak_st "$2" reason)" == github_app_key_env_hijack && "$(_gak_st "$2" github_app_key_fetch)" == env_hijack ]] \
      && ! grep -vqxF 'run:soleur-plugin-seed env_token=0' < <(grep '^run:' "$2/gak.log") \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason) runs=$(grep -c '^run:' "$2/gak.log")"; return 1; }
  else
    [[ "$(cat "$2/rc")" == 72 ]] && grep -qF 'cond=github_app_key_env_hijack attempt=1/1' "$2/detail/doppler_download" 2>/dev/null \
      && [[ ! -e "$2/envfile.soleur-web-platform" ]] || { GAK_WHY="helper rc=$(cat "$2/rc") detail=[$(cat "$2/detail/doppler_download" 2>/dev/null)]"; return 1; }
  fi
  [[ "$(_gak_appcalls "$2")" == 0 ]] || { GAK_WHY="isolated project fetched for a hijacked env"; return 1; }
}
_gak_chk_mergefail() {  # the atomic rename fails → abort (ci refuses, boot exits 72), env-file untouched (7.m*; the
  # pre-overlay `run:soleur-plugin-seed` is the sanctioned #8743 seed — tolerated, env_token=0, see _gak_chk_hijack)
  if [[ "$1" == ci ]]; then
    [[ "$(cat "$2/rc")" != 0 && "$(_gak_st "$2" reason)" == github_app_key_merge_failed && "$(_gak_st "$2" github_app_key_fetch)" == merge_failed ]] \
      && ! grep -vqxF 'run:soleur-plugin-seed env_token=0' < <(grep '^run:' "$2/gak.log") \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason) runs=$(grep -c '^run:' "$2/gak.log")"; return 1; }
  else
    [[ "$(cat "$2/rc")" == 72 ]] && grep -qF 'cond=github_app_key_merge_failed' "$2/detail/doppler_download" 2>/dev/null \
      && [[ ! -e "$2/envfile.soleur-web-platform" ]] || { GAK_WHY="helper rc=$(cat "$2/rc")"; return 1; }
    cmp -s "$2/envfile" "$GAK_FIX/prd.env" || { GAK_WHY="the env-file was modified in place by a failed merge"; return 1; }
    if compgen -G "$2/envfile.gak.*" >/dev/null; then GAK_WHY="the merge temp file was left behind"; return 1; fi
  fi
}
_gak_chk_launchfail() {  # systemd-run cannot launch the check → exec_failed at error, synchronously (7.l1)
  [[ "$(cat "$2/rc")" == 0 && "$(_gak_emits "$2")" == "github_app_key_exec_failed error" ]] && grep -qF 'launch=failed' "$2/emits.txt" \
    || { GAK_WHY="rc=$(cat "$2/rc") emits [$(_gak_emits "$2")]"; return 1; }
}
_gak_chk_planted() {  # a planted `node` answers ok, but the env -i probe says rejected → refused (7.16)
  _gak_chk_rejected "$@"
}
_gak_chk_inherit() {  # inherited GITHUB_APP_KEY_* values never reach state on an abort before the overlay (7.s2)
  [[ "$(cat "$2/rc")" != 0 && "$(_gak_st "$2" reason)" == cosign_verify_failed ]] \
    && [[ "$(jq -r 'has("github_app_key_fetch") or has("github_app_key_source") or has("github_app_key_probe")' "$2/ci-deploy.state" 2>/dev/null)" == false ]] \
    || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason) fetch=$(_gak_st "$2" github_app_key_fetch)"; return 1; }
}
_gak_chk_twice() { _gak_chk_iso "$@"; }  # prd holds the key line twice (7.1b)

# Scenario table: <token> <prd-body> <extra-env> (boot extra is the same unless GAK_BOOTX_<scn> is set).
declare -A GAK_SCN=(
  [iso]="yes|$GAK_FIX/prd.env|"
  [prd]="no|$GAK_FIX/prd.env|"
  [transport]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT=\$'github_app_key_probe=transport\\n'"
  [absent]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT='' MOCK_GAK_PROBE_RC=127"
  [fetchfail]="yes|$GAK_FIX/prd.env|export MOCK_GAK_APP_FAIL=1"
  [appempty]="yes|$GAK_FIX/prd.env|export MOCK_GAK_APP_BODY=$GAK_FIX/app-empty.env"
  [flaky]="yes|$GAK_FIX/prd.env|printf 1 > \"\$MOCK_GAK_LOG.failfirst\"; export MOCK_GAK_APP_FAIL_FIRST=\"\$MOCK_GAK_LOG.failfirst\""
  [missing]="yes|$GAK_FIX/prd-nokey.env|export MOCK_GAK_APP_FAIL=1"
  [evicted]="no|$GAK_FIX/prd-evicted.env|"
  [rejected]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT=\$'github_app_key_probe=rejected reason=http_401\\n' MOCK_GAK_PROBE_RC=1"
  [planted]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT=\$'github_app_key_probe=rejected reason=http_401\\n' MOCK_GAK_PROBE_RC=1 MOCK_GAK_PLANTED_NODE=1"
  [noverdict]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT='' MOCK_GAK_PROBE_RC=1"
  # #6129: ENFORCE is the default, so an unverified or wrongly-signed image never reaches the key
  # handoff at all. These five scenarios test the WARN fail-open override, where the image DOES
  # run, and so must pin IMAGE_VERIFY_MODE=warn explicitly.
  [unverified]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_INSPECT_NO_DIGEST=1"
  [cosignfail]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_VERIFY_FAIL=1"
  [sigtag]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_SAN_REF=refs/tags/v9.9.9 MOCK_COSIGN_WF_REF=refs/tags/v9.9.9"
  [sigbranch]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_WF_REF=refs/heads/feat-branch"
  [sigfork]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_WF_REPO=evil-fork/soleur"
  [cache]="yes|$GAK_FIX/prd.env|export MOCK_ZOT_PULL_FAIL=1 MOCK_RUNNING_IMAGE_ID=sha256:$(printf '6%.0s' {1..64}) MOCK_RUNNING_IMAGE_TAG=v1.0.0"
  [norec]="yes|$GAK_FIX/prd.env|rm -f \"\$SOLEUR_GAK_VERIFIED_REF_FILE\""
  [tagref]="yes|$GAK_FIX/prd.env|printf '%s' 'ghcr.io/jikig-ai/soleur-web-platform:v1.0.0' > \"\$SOLEUR_IMAGE_REF_FILE\"; printf '%s\\n' 'ghcr.io/jikig-ai/soleur-web-platform:v1.0.0' > \"\$SOLEUR_GAK_VERIFIED_REF_FILE\""
  [recmismatch]="yes|$GAK_FIX/prd.env|printf '%s\\n' '10.0.1.30:5000/jikig-ai/soleur-web-platform@sha256:$(printf 'f%.0s' {1..64})' > \"\$SOLEUR_GAK_VERIFIED_REF_FILE\""
  [mergefail]="yes|$GAK_FIX/prd.env|GAK_PATH_PREFIX=$GAK_FIX/mvfail"
  [launchfail]="yes|$GAK_FIX/prd.env|export MOCK_SYSTEMD_RUN_FAIL=1"
  [inherit]="yes|$GAK_FIX/prd.env|export GITHUB_APP_KEY_FETCH=ok GITHUB_APP_KEY_SOURCE=isolated GITHUB_APP_KEY_PROBE=ok MOCK_COSIGN_VERIFY_FAIL=1 IMAGE_VERIFY_MODE=enforce"
  [hijack_bare]="yes|$GAK_FIX/prd-hijack-bare.env|"
  [hijack_ws]="yes|$GAK_FIX/prd-hijack-ws.env|"
  [twice]="yes|$GAK_FIX/prd-twice.env|"
)
declare -A GAK_CHK=([iso]=_gak_chk_iso [prd]=_gak_chk_prd [transport]=_gak_chk_transport [absent]=_gak_chk_absent
  [fetchfail]=_gak_chk_fetchfail [appempty]=_gak_chk_fetchfail [flaky]=_gak_chk_flaky
  [missing]=_gak_chk_missing [evicted]=_gak_chk_missing [rejected]=_gak_chk_rejected [planted]=_gak_chk_planted
  [noverdict]=_gak_chk_noverdict [unverified]=_gak_chk_unverified [cosignfail]=_gak_chk_unverified
  [sigtag]=_gak_chk_sig [sigbranch]=_gak_chk_sig [sigfork]=_gak_chk_sig [cache]=_gak_chk_cache
  [norec]=_gak_chk_norec [recmismatch]=_gak_chk_recmismatch [tagref]=_gak_chk_tagref [mergefail]=_gak_chk_mergefail
  [launchfail]=_gak_chk_launchfail [inherit]=_gak_chk_inherit
  [hijack_bare]=_gak_chk_hijack [hijack_ws]=_gak_chk_hijack [twice]=_gak_chk_twice)
for _hc in "${GAK_HIJACK_CLASSES[@]}"; do
  IFS='|' read -r _hid _ _ <<<"$_hc"
  GAK_SCN[hijack_$_hid]="yes|$GAK_FIX/prd-hijack-$_hid.env|"
  GAK_CHK[hijack_$_hid]=_gak_chk_hijack
done
# The boot path's unverified arm is a ref file that is not a digest (the boot has no cosign step).
declare -A GAK_BOOTX=([unverified]="printf '%s' 'ghcr.io/jikig-ai/soleur-web-platform:v1.0.0' > \"\$SOLEUR_IMAGE_REF_FILE\"")
GAK_SITES_EXERCISED=""

# gak_eval <site> <scenario> <script-or-bootstrap> → 0 the scenario's property holds; 1 the
# property check failed (GAK_WHY names it); 2 the run CRASHED or failed for an unrelated reason
# (a shell error, reason=unhandled, a canary health/login/dashboard failure) — never a kill (F11).
gak_eval() {
  local site="$1" scn="$2" file="$3" d tok body extra rc=0 r
  IFS='|' read -r tok body extra <<<"${GAK_SCN[$scn]}"
  d="$(mktemp -d)"
  if [[ "$site" == ci ]]; then
    gak_run_ci "$d" "$tok" "$body" "$file" "$extra"
  else
    gak_run_boot "$d" "$tok" "$body" "$file" "$extra${GAK_BOOTX[$scn]:+; ${GAK_BOOTX[$scn]}}"
  fi
  [[ " $GAK_SITES_EXERCISED " == *" $site "* ]] || GAK_SITES_EXERCISED="$GAK_SITES_EXERCISED $site"
  GAK_WHY=""
  "${GAK_CHK[$scn]}" "$site" "$d" || rc=1
  if (( rc == 1 )); then
    r="$(_gak_st "$d" reason)"
    if grep -qE 'unbound variable|parameter not set|[Ss]yntax error|command not found|: not found' "$d/out.txt" 2>/dev/null \
      || [[ "$site" == ci && "$r" =~ ^(unhandled|canary_health_failed|canary_login_failed|canary_dashboard_5xx|canary_error_boundary|image_pull_failed|doppler_fetch_failed)$ ]]; then
      GAK_WHY="CRASH/unrelated (reason=$r; $(grep -m1 -E 'unbound variable|parameter not set|[Ss]yntax error|command not found|: not found' "$d/out.txt" 2>/dev/null | cut -c1-100)) — $GAK_WHY"
      rc=2
    fi
  fi
  rm -rf "$d"
  return "$rc"
}

# Pristine controls, run once per (site, scenario) and reused by every row.
declare -A GAK_CTRL=()
gak_ctrl() {  # <site> <scn>
  local k="$1/$2" f
  if [[ -z "${GAK_CTRL[$k]:-}" ]]; then
    if [[ "$1" == ci ]]; then f="$DEPLOY_SCRIPT"; else f="$GAK_BOOT"; fi
    if gak_eval "$1" "$2" "$f"; then GAK_CTRL[$k]=green; else GAK_CTRL[$k]="RED($GAK_WHY)"; fi
  fi
  [[ "${GAK_CTRL[$k]}" == green ]]
}

# _gak_row_core <scenario> <sites> <old> <new> [all] → 0 when the row is a valid KILL: <sites> is
# non-empty, and on EVERY site the mutation landed, the control is green, and the mutant failed its
# own property check (gak_eval rc 1). Sets GAK_ROW_BAD / GAK_ROW_VERDICTS. Counts nothing.
# shellcheck disable=SC2034  # GAK_ROW_RED is read through a nameref in _gak_dispatch_gaps (7.13)
declare -A GAK_ROW_DECL=() GAK_ROW_RED=()
_gak_row_core() {
  local scn="$1" sites="$2" old="$3" new="$4" all="${5:-}" site src m erc n_sites=0
  GAK_ROW_BAD=""; GAK_ROW_VERDICTS=""; GAK_ROW_WHY=""
  for site in $sites; do
    n_sites=$((n_sites + 1))
    if [[ "$site" == ci ]]; then src="$DEPLOY_SCRIPT"; else src="$GAK_BOOT"; fi
    m="$(mktemp)"; gak_mut "$src" "$m" "$old" "$new" "$all"
    if cmp -s "$src" "$m"; then GAK_ROW_BAD="$GAK_ROW_BAD [$site: mutation did NOT land — anchor drifted, row would measure the pristine file]"; rm -f "$m"; continue; fi
    gak_ctrl "$site" "$scn" || GAK_ROW_BAD="$GAK_ROW_BAD [$site: unmutated control is not green: ${GAK_CTRL[$site/$scn]}]"
    erc=0; gak_eval "$site" "$scn" "$m" || erc=$?
    case "$erc" in
      0) GAK_ROW_BAD="$GAK_ROW_BAD [$site: mutant stayed GREEN]" ;;
      1) GAK_ROW_VERDICTS="$GAK_ROW_VERDICTS $site=RED"; GAK_ROW_WHY="$GAK_ROW_WHY [$site: ${GAK_WHY:0:90}]" ;;
      *) GAK_ROW_BAD="$GAK_ROW_BAD [$site: $GAK_WHY]" ;;
    esac
    rm -f "$m"
  done
  (( n_sites > 0 )) || GAK_ROW_BAD="$GAK_ROW_BAD [no site declared — nothing was measured]"
  for site in $sites; do
    [[ " $GAK_ROW_VERDICTS " == *" $site=RED "* ]] || GAK_ROW_BAD="$GAK_ROW_BAD [$site: no RED verdict]"
  done
  [[ -z "$GAK_ROW_BAD" ]]
}
# gak_row <id> <label> <scenario> <sites> <old> <new> [all]: one counted mutation row. The same
# literal edit is applied to each site's file (the shared block is byte-identical, so a block
# mutation lands in both); a site-specific edit names one site.
gak_row() {
  local id="$1" label="$2"
  TOTAL=$((TOTAL + 1))
  GAK_ROW_DECL[$id]="$4"
  if _gak_row_core "$3" "$4" "$5" "$6" "${7:-}"; then
    GAK_ROW_RED[$id]="$GAK_ROW_VERDICTS"
    PASS=$((PASS + 1)); echo "  PASS: $id $label — mutant${GAK_ROW_VERDICTS}, control green; killed by:${GAK_ROW_WHY}"
  else
    GAK_ROW_RED[$id]="$GAK_ROW_VERDICTS"
    FAIL=$((FAIL + 1)); echo "  FAIL: $id $label —$GAK_ROW_BAD"
  fi
}
# gak_must_pass <id> <label> <scenario> <sites>
gak_must_pass() {
  local id="$1" label="$2" scn="$3" sites="$4" site bad=""
  TOTAL=$((TOTAL + 1))
  [[ -n "$sites" ]] || bad=" [no site declared]"
  for site in $sites; do gak_ctrl "$site" "$scn" || bad="$bad [$site: ${GAK_CTRL[$site/$scn]}]"; done
  if [[ -z "$bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: $id $label (PASS on: $sites)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: $id $label —$bad"; fi
}

GAK_BOTH="ci boot"
# 7.st: the row machinery itself, both directions (test-design F10). A mutation that lands but is
# harmless must NOT score as a kill; an empty site list must not score; a known killer must score.
TOTAL=$((TOTAL + 1))
_st_bad=""
_gak_row_core iso ci 'github_app_key_present() {' $'# guard7 self-test: a harmless landed edit\ngithub_app_key_present() {' && _st_bad="$_st_bad [a harmless mutation scored as a kill]"
_gak_row_core iso "" 'github_app_key_present() {' $'github_app_key_present() {\n  return 0' && _st_bad="$_st_bad [an empty site list scored as a kill]"
_gak_row_core iso ci '_gak_raw=$(DOPPLER_TOKEN="$GITHUB_APP_DOPPLER_TOKEN" timeout' '_gak_raw=$(timeout' || _st_bad="$_st_bad [a known killer did not score:$GAK_ROW_BAD]"
if [[ -z "$_st_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.st row machinery — a harmless mutant and an empty site list FAIL a row; a known killer PASSes"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.st row machinery —$_st_bad"; fi

# 7.0 precondition: every token-present row is vacuous unless the isolated project was read exactly
# once, with the APP token. Asserted on the iso control (both sites) and driven RED by handing the
# fetch the ambient prd token instead.
TOTAL=$((TOTAL + 1))
_g0_bad=""
for _s in $GAK_BOTH; do gak_ctrl "$_s" iso || _g0_bad="$_g0_bad [$_s: ${GAK_CTRL[$_s/iso]}]"; done
if [[ -z "$_g0_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.0 precondition — one '--project soleur-github-app --config prd' call made with the app token, on both sites"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.0 precondition —$_g0_bad"; fi
gak_row 7.0m "the isolated fetch runs under the ambient prd token instead of the app token" iso "$GAK_BOTH" \
  '_gak_raw=$(DOPPLER_TOKEN="$GITHUB_APP_DOPPLER_TOKEN" timeout' '_gak_raw=$(timeout'
gak_row 7.1 "overlay appends the isolated line but keeps the prd line" iso "$GAK_BOTH" \
  "_gak_rest=\$(grep -vE '^GITHUB_APP_PRIVATE_KEY=' \"\$1\")" '_gak_rest=$(cat "$1")'
gak_row 7.1b "prd holds the key line twice and the overlay drops only the first" twice "$GAK_BOTH" \
  "_gak_rest=\$(grep -vE '^GITHUB_APP_PRIVATE_KEY=' \"\$1\")" "_gak_rest=\$(sed '0,/^GITHUB_APP_PRIVATE_KEY=/{//d}' \"\$1\")"
# (The redirect is spliced in from $_g_gt so this line is not itself a redirect to a scanner.)
_g_gt='>'
gak_row 7.1c "the overlay keeps only the key lines of the prd env (the container loses DATABASE_URL & co)" iso "$GAK_BOTH" \
  "printf '%s\\n%s\\n' \"\$_gak_rest\" \"\$_gak_line\" $_g_gt \"\$_gak_tmp\"" \
  "printf '%s\\n%s\\n' \"\$(printf '%s\\n' \"\$_gak_rest\" | grep '^GITHUB_APP_PRIVATE_KEY=')\" \"\$_gak_line\" $_g_gt \"\$_gak_tmp\""
# (Rows 7.2 / 7.2c / 7.2e retired with the overlay's bulk-download → single-name-get narrowing: the
# untrusted multi-line body they mutated no longer exists — `secrets get GITHUB_APP_PRIVATE_KEY` returns
# one value by construction (a duplicated name is not a representable Doppler shape, which is why the mock
# serves -m1), production builds `_gak_dl` as exactly one line itself, and every newline of the raw value
# is python-encoded to a literal `\n` before the line is built, so neither a `_RETIRED` sibling nor a
# second key line nor a crafted `INJECTED=` newline can ride in through the read. The anchor mutations are
# vacuous against a production-constructed single line, and the apptwo fixture is unreachable. The surviving
# injection tripwire is behavioral: the iso fixture key carries REAL newlines (the mock's gsub), so any
# regression that drops the encoding splays the PEM across env lines, breaks vref=match, and turns the
# 7.p2/iso controls RED.)
gak_row 7.2d "the one-key-line rule dropped: an isolated body with NO key line strips the prd key" appempty "$GAK_BOTH" \
  'if [ "$_gak_rc" -ne 0 ] || [ "$_gak_n" -ne 1 ]; then' 'if [ "$_gak_rc" -ne 0 ]; then'
gak_row 7.2b "overlay fetches --project soleur instead of soleur-github-app" iso "$GAK_BOTH" \
  '--project soleur-github-app --config prd' '--project soleur --config prd'
gak_row 7.3 "token present, isolated fetch fails, prd holds no key: the presence check is neutered" missing "$GAK_BOTH" \
  'github_app_key_present() {' $'github_app_key_present() {\n  return 0'
gak_row 7.4 "the key is EVICTED_SEE_ADR_241 and the presence check accepts it" evicted "$GAK_BOTH" \
  "! grep -qxE 'GITHUB_APP_PRIVATE_KEY=(EVICTED_SEE_ADR_241)?' \"\$1\"" "! grep -qxE 'GITHUB_APP_PRIVATE_KEY=' \"\$1\""
_g5_call=$'    GAK_OVERLAY_RC=0\n    overlay_github_app_key "$ENV_FILE" "$GITHUB_APP_KEY_REF" || GAK_OVERLAY_RC=$?\n'
# 7.5: reorder — the overlay MOVED ahead of the prd download, onto a file of its own (two edits: the
# early call is added, the late one removed). NON-crashing (test-design F11): the deploy still runs
# end to end, and the property check reds it on the prd key the container ends up holding.
TOTAL=$((TOTAL + 1))
_g5m="$(mktemp)"; gak_mut "$DEPLOY_SCRIPT" "$_g5m" $'    ENV_FILE=$(resolve_env_file)\n' $'    _g5_early=$(mktemp); overlay_github_app_key "$_g5_early" "$GITHUB_APP_KEY_REF" || true; rm -f "$_g5_early"\n    ENV_FILE=$(resolve_env_file)\n'
gak_mut "$_g5m" "$_g5m" "$_g5_call" $'    GAK_OVERLAY_RC=0\n'
_g5rc=0
if cmp -s "$DEPLOY_SCRIPT" "$_g5m" || grep -qF 'overlay_github_app_key "$ENV_FILE" "$GITHUB_APP_KEY_REF" || GAK_OVERLAY_RC' "$_g5m"; then
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.5 the overlay MOVE (early call + late call removed) did not land"
else
  gak_eval ci iso "$_g5m" || _g5rc=$?
  if (( _g5rc == 1 )); then PASS=$((PASS + 1)); echo "  PASS: 7.5 overlay MOVED before the prd download (late call removed) — mutant ci=RED ($GAK_WHY)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: 7.5 overlay moved before the prd download — rc=$_g5rc ($GAK_WHY)"; fi
fi
rm -f "$_g5m"
gak_row 7.5b "boot: the overlay runs after the first docker run" iso boot \
  '[ "$rc" = 0 ] && github_app_key_boot_finish' '[ "$rc" = 0 ] && { ( sleep 1; github_app_key_boot_finish ) >/dev/null 2>/dev/null & exit 0; }'
sleep 2  # let 7.5b's deferred overlay finish before its sandbox is gone

# 7.6 / 7.6b / 7.6c / 7.6d are static: the shared block, its sentinels and each file's own emitter.
_gak_static() {  # <ci-file> <boot-file>
  local f n b1 b2 beg='# >>> github-app-key-overlay >>>' end=$'# <<\x3c github-app-key-overlay <<<'  # \x3c keeps a heredoc-opener shape out of the line (guard-vacuity-floor)
  for f in "$1" "$2"; do
    [[ "$(grep -cxF "$beg" "$f")" == 1 && "$(grep -cxF "$end" "$f")" == 1 ]] \
      || { GAK_WHY="${f##*/}: $(grep -cxF "$beg" "$f") begin / $(grep -cxF "$end" "$f") end sentinels (want 1/1)"; return 1; }
  done
  b1="$(mktemp)"; b2="$(mktemp)"
  sed -n "\\|^$beg\$|,\\|^$end\$|p" "$1" > "$b1"; sed -n "\\|^$beg\$|,\\|^$end\$|p" "$2" > "$b2"
  # The emitter must be CALLED from code, not merely named in a comment (test-design F14): comment
  # lines are stripped and the call shape (a classification and a level) is required.
  if ! grep -qx 'overlay_github_app_key() {' "$b1" || ! grep -qx 'github_app_key_present() {' "$b1" \
     || ! grep -v '^[[:space:]]*#' "$b1" | grep -cE >/dev/null '^[[:space:]]+github_app_key_emit [a-z_]+ (info|warning|error)'; then
    GAK_WHY="the ci-deploy block does not define the overlay/presence functions or never calls the emitter"; rm -f "$b1" "$b2"; return 1
  fi
  if ! cmp -s "$b1" "$b2"; then GAK_WHY="the two blocks differ ($(cmp "$b1" "$b2" 2>&1 | head -1))"; rm -f "$b1" "$b2"; return 1; fi
  rm -f "$b1" "$b2"
  for f in "$1" "$2"; do
    n="$(sed "\\|^$beg\$|,\\|^$end\$|d" "$f" | grep -cx 'github_app_key_emit() {' || true)"
    [[ "$n" == 1 ]] || { GAK_WHY="${f##*/} defines github_app_key_emit $n time(s) outside the block (want 1)"; return 1; }
  done
  # The boot emitter must live in the same baked helper as the block it serves.
  # Captured, not piped into `grep -q`: an early grep exit SIGPIPEs awk and pipefail reads it as a miss.
  n="$(awk "/cat > \/usr\/local\/bin\/soleur-doppler-download <[<]'DDLEOF'/{f=1;next} f&&/^DDLEOF\$/{f=0} f{print}" "$2" | grep -cx 'github_app_key_emit() {' || true)"
  [[ "$n" == 1 ]] || { GAK_WHY="the boot emitter is not inside soleur-doppler-download ($n)"; return 1; }
}
TOTAL=$((TOTAL + 1))
if _gak_static "$DEPLOY_SCRIPT" "$GAK_BOOT"; then PASS=$((PASS + 1)); echo "  PASS: 7.6-control the sentinel-bounded overlay block is byte-identical in both files; each file defines its own emitter"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.6-control $GAK_WHY"; fi
# gak_static_row <id> <label> <which ci|boot|both> <old> <new> [all]
gak_static_row() {
  local id="$1" label="$2" which="$3" c b
  TOTAL=$((TOTAL + 1)); c="$(mktemp)"; b="$(mktemp)"; cp "$DEPLOY_SCRIPT" "$c"; cp "$GAK_BOOT" "$b"
  if [[ "$which" == ci || "$which" == both ]]; then gak_mut "$c" "$c" "$4" "$5" "${6:-}"; fi
  if [[ "$which" == boot || "$which" == both ]]; then gak_mut "$b" "$b" "$4" "$5" "${6:-}"; fi
  if cmp -s "$c" "$DEPLOY_SCRIPT" && cmp -s "$b" "$GAK_BOOT"; then
    FAIL=$((FAIL + 1)); echo "  FAIL: $id $label — mutation did NOT land"
  elif _gak_static "$c" "$b"; then
    FAIL=$((FAIL + 1)); echo "  FAIL: $id $label — mutant stayed GREEN"
  else
    PASS=$((PASS + 1)); echo "  PASS: $id $label — mutant RED ($GAK_WHY)"
  fi
  rm -f "$c" "$b"
}
gak_static_row 7.6 "the boot block differs from the ci-deploy block by one byte" boot 'timeout -k 5 20 doppler' 'timeout -k 5 21 doppler'
gak_static_row 7.6b "sentinel markers removed from BOTH files (7.6 would compare empty to empty)" both '# >>> github-app-key-overlay >>>' '# --- github-app-key-overlay ---' all
gak_static_row 7.6b-dup "sentinel markers duplicated in one file" ci $'# <<\x3c github-app-key-overlay <<<\n' $'# <<\x3c github-app-key-overlay <<<\n# >>> github-app-key-overlay >>>\n# <<\x3c github-app-key-overlay <<<\n'
gak_static_row 7.6c "the boot file lacks its own definition of the emitter the shared block calls" boot 'github_app_key_emit() {' 'github_app_key_emit_unused() {'
gak_static_row 7.6c-ci "ci-deploy.sh lacks its own definition of the emitter the shared block calls" ci 'github_app_key_emit() {' 'github_app_key_emit_unused() {'
gak_static_row 7.6d "every emitter CALL commented out, its text kept (a comment naming the emitter must not satisfy 7.6)" both 'github_app_key_emit ' ': # github_app_key_emit ' all
gak_row 7.7 "the app read token is written into the container env-file" iso "$GAK_BOTH" \
  $'  GITHUB_APP_KEY_SOURCE=isolated\n' $'  GITHUB_APP_KEY_SOURCE=isolated\n  printf \'X_TOKEN=%s\\n\' "$GITHUB_APP_DOPPLER_TOKEN" >> "$1"\n'
gak_row 7.7b "the app read token is exported into the process env the docker CLI sees" iso ci \
  'export DOPPLER_TOKEN SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY' 'export DOPPLER_TOKEN SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY GITHUB_APP_DOPPLER_TOKEN'
gak_row 7.7c "the app read token is handed to the canary on the probe exec's argv" iso ci \
  'github-app-key-probe "$GITHUB_APP_KEY_PROBE_MJS" 2>/dev/null)' 'github-app-key-probe "$GITHUB_APP_KEY_PROBE_MJS" "$GITHUB_APP_DOPPLER_TOKEN" 2>/dev/null)'
gak_row 7.7d "the key is passed on the HOST docker exec argv (-e) instead of read in-container" iso ci \
  'out="$(docker exec soleur-web-platform-canary /bin/sh' 'out="$(docker exec -e "$(grep ^GITHUB_APP_PRIVATE_KEY= "$ENV_FILE")" soleur-web-platform-canary /bin/sh'
gak_row 7.7e "the app read token lands in the overlay's log/Sentry detail" iso "$GAK_BOTH" \
  'github_app_key_emit ok info "len=${#_gak_line} attempts=$_gak_try"' 'github_app_key_emit ok info "len=${#_gak_line} attempts=$_gak_try t=$GITHUB_APP_DOPPLER_TOKEN"'
gak_row 7.7f "the app read token lands in the detail base64-encoded" iso "$GAK_BOTH" \
  'github_app_key_emit ok info "len=${#_gak_line} attempts=$_gak_try"' 'github_app_key_emit ok info "len=${#_gak_line} attempts=$_gak_try t=$(printf %s "$GITHUB_APP_DOPPLER_TOKEN" | base64 | tr -d "\n")"'
gak_row 7.7g "boot: the read token is exported to the helper's children (systemd-run, soleur-boot-emit)" iso boot \
  '      if [ "$_k" = GITHUB_APP_DOPPLER_TOKEN ] && [ -n "$_v" ]; then GITHUB_APP_DOPPLER_TOKEN=$_v; fi' '      if [ "$_k" = GITHUB_APP_DOPPLER_TOKEN ] && [ -n "$_v" ]; then GITHUB_APP_DOPPLER_TOKEN=$_v; export GITHUB_APP_DOPPLER_TOKEN; fi'
# 7.8: the overlay moved INTO resolve_env_file's $(…) subshell — the env-file still gets the key,
# so only deploy state (never `isolated`) can see it. Two edits, applied as one row.
TOTAL=$((TOTAL + 1))
_g8m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_g8m" $'  echo "$doppler_output" > "$tmpenv"\n' $'  echo "$doppler_output" > "$tmpenv"\n  overlay_github_app_key "$tmpenv" "$GITHUB_APP_KEY_REF" || true\n'
gak_mut "$_g8m" "$_g8m" "$_g5_call" $'    GAK_OVERLAY_RC=0\n'
_g8rc=0
if cmp -s "$DEPLOY_SCRIPT" "$_g8m" || ! grep -q 'overlay_github_app_key "$tmpenv"' "$_g8m" || grep -qF 'overlay_github_app_key "$ENV_FILE" "$GITHUB_APP_KEY_REF" || GAK_OVERLAY_RC' "$_g8m"; then
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.8 the move into resolve_env_file did not land"
elif ! gak_ctrl ci iso; then
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.8 unmutated control not green: ${GAK_CTRL[ci/iso]}"
else
  gak_eval ci iso "$_g8m" || _g8rc=$?
  if (( _g8rc == 1 )); then PASS=$((PASS + 1)); echo "  PASS: 7.8 overlay moved inside resolve_env_file (subshell) — mutant ci=RED ($GAK_WHY)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: 7.8 overlay inside the resolve_env_file subshell — rc=$_g8rc ($GAK_WHY)"; fi
fi
rm -f "$_g8m"
gak_row 7.9 "probe says rejected (401) and the canary promotes anyway" rejected ci \
  $'  CANARY_FAIL_REASON="canary_github_app_key_rejected"\n  return 1' $'  CANARY_FAIL_REASON="canary_github_app_key_rejected"\n  return 0'
gak_row 7.9-boot "boot: probe says rejected and the check reports ok" rejected boot \
  'no_app_id|unparseable_key|http_401|http_404|wrong_app|http_other) S=rejected; L=error ;;' 'no_app_id|unparseable_key|http_401|http_404|wrong_app|http_other) S=ok; L=info ;;'
gak_row 7.9r "the probe's rejected sub-reason is dropped (ci state/Sentry detail)" rejected ci \
  'GITHUB_APP_KEY_PROBE_REASON="${BASH_REMATCH[2]:-unspecified}"' 'GITHUB_APP_KEY_PROBE_REASON=unspecified'
gak_row 7.9r-boot "boot: the probe's rejected sub-reason is dropped from the detail" rejected boot \
  '"${R:+ reason=$R}"' '""'
# 7.10: the slug/id rule itself lives in the probe (test/github-app-key-probe.test.ts: "200 with
# another App's slug ⇒ rejected"); the host half is that ANY verdict line is parsed, not assumed ok.
gak_row 7.10 "a 200 for another App (probe verdict rejected) is parsed as ok" rejected ci \
  'GITHUB_APP_KEY_PROBE=rejected
    GITHUB_APP_KEY_PROBE_REASON="${BASH_REMATCH[2]:-unspecified}"' 'GITHUB_APP_KEY_PROBE=ok
    GITHUB_APP_KEY_PROBE_REASON="${BASH_REMATCH[2]:-unspecified}"'
gak_row 7.11 "the probe runs in soleur-web-platform instead of the canary" iso ci \
  'out="$(docker exec soleur-web-platform-canary /bin/sh' 'out="$(docker exec soleur-web-platform /bin/sh'
_g11_check=$'    # #8609 (plan §3.3): the GitHub App key check is the last gate before promotion.\n    if [[ "$CANARY_HEALTHY" == "true" ]] && ! github_app_key_canary_check; then\n      CANARY_HEALTHY=false\n    fi\n'
TOTAL=$((TOTAL + 1))
_g11m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_g11m" "$_g11_check" ''
gak_mut "$_g11m" "$_g11m" $'        write_seccomp_profile_hash\n' $'        write_seccomp_profile_hash\n        github_app_key_canary_check || true\n'
_g11rc=0
if cmp -s "$DEPLOY_SCRIPT" "$_g11m" || grep -qF 'CANARY_HEALTHY" == "true" ]] && ! github_app_key_canary_check' "$_g11m"; then
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.11b the move after promotion did not land"
else
  gak_eval ci iso "$_g11m" || _g11rc=$?
  if (( _g11rc == 1 )); then PASS=$((PASS + 1)); echo "  PASS: 7.11b the probe moved after promotion (docker order) — mutant ci=RED ($GAK_WHY)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: 7.11b the probe after promotion — rc=$_g11rc ($GAK_WHY)"; fi
fi
rm -f "$_g11m"
gak_row 7.12 "the probe exits 1 with no verdict and is treated as 'script absent'" noverdict ci \
  'elif (( rc == 127 )); then' 'elif (( rc != 0 )); then'
gak_row 7.12-boot "boot: no verdict with rc 1 is reported as probe_absent" noverdict boot \
  'if [ "$UP" = 1 ] && [ "$RC" = 127 ]; then' 'if [ "$UP" = 1 ] && [ "$RC" != 0 ]; then'
gak_row 7.14 "token present, image unverified (bare tag): the signed-image gate is neutered" unverified "$GAK_BOTH" \
  '  if [ "$_gak_ref_ok" -ne 1 ]; then' '  if false; then'
gak_row 7.14b "WARN-mode cosign FAILURE (digest ref, rc 3) is treated as verified" cosignfail ci \
  'if (( VERIFY_RC == 0 )); then' 'if (( VERIFY_RC == 0 || VERIFY_RC == 3 )); then'
gak_row 7.14c "the digest-shape gate accepts any non-empty ref again (a matching tag ref gets the key)" tagref boot \
  "*) if printf '%s\\n' \"\$2\" | grep -cxE '([A-Za-z0-9._:/-]+@)?sha256:[0-9a-f]{64}' >/dev/null; then _gak_ref_ok=1; fi ;;" "*) _gak_ref_ok=1 ;;"

# (b) the key decision's signing identity: main of jikig-ai/soleur only (verifier-side pin).
gak_row 7.b1 "the workflow-REF pin is dropped: a branch run calling reusable-release.yml@main gets the key" sigbranch ci \
  $'       --certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF" \\\n' ''
gak_row 7.b2 "the workflow-REPOSITORY pin is dropped: a fork run calling this repo's reusable workflow gets the key" sigfork ci \
  $'       --certificate-github-workflow-repository="$COSIGN_WORKFLOW_REPOSITORY" \\\n' ''
gak_row 7.b3 "the tag arm is back and the ref pin is gone: a pushed v* tag's release gets the key" sigtag ci \
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/jikig-ai/soleur/\\.github/workflows/reusable-release\\.yml@refs/heads/main\$'
readonly COSIGN_WORKFLOW_REF=\"refs/heads/main\"" \
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/jikig-ai/soleur/\\.github/workflows/reusable-release\\.yml@(refs/heads/main|refs/tags/v[0-9].+)\$'
readonly COSIGN_WORKFLOW_REF=\"\""
# 7.b4 static: the identity the key decision uses, pinned literally (a drift in any of the three
# reads RED here before a behavioural row could miss it).
_gak_identity_ok() {  # <ci-file>
  local f="$1" call
  grep -qxF "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/jikig-ai/soleur/\\.github/workflows/reusable-release\\.yml@refs/heads/main\$'" "$f" \
    || { GAK_WHY="COSIGN_IDENTITY_REGEXP is not the main-only literal"; return 1; }
  grep -qxF 'readonly COSIGN_WORKFLOW_REF="refs/heads/main"' "$f" || { GAK_WHY="COSIGN_WORKFLOW_REF is not refs/heads/main"; return 1; }
  grep -qxF 'readonly COSIGN_WORKFLOW_REPOSITORY="jikig-ai/soleur"' "$f" || { GAK_WHY="COSIGN_WORKFLOW_REPOSITORY is not jikig-ai/soleur"; return 1; }
  call="$(awk '/^verify_image_signature\(\) \{/,/^\}/' "$f")"
  [[ "$(grep -cF -- '--certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF"' <<<"$call")" == 1 \
     && "$(grep -cF -- '--certificate-github-workflow-repository="$COSIGN_WORKFLOW_REPOSITORY"' <<<"$call")" == 1 ]] \
    || { GAK_WHY="the verify argv does not carry both workflow pins exactly once"; return 1; }
}
TOTAL=$((TOTAL + 1))
_b4_bad=""
_gak_identity_ok "$DEPLOY_SCRIPT" || _b4_bad="$_b4_bad [control: $GAK_WHY]"
_b4m="$(mktemp)"
_b4_old=(
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/jikig-ai/soleur/\\.github/workflows/reusable-release\\.yml@refs/heads/main\$'"
  'readonly COSIGN_WORKFLOW_REPOSITORY="jikig-ai/soleur"'
  '       --certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF" \'
)
_b4_new=(
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/jikig-ai/soleur/\\.github/workflows/reusable-release\\.yml@(refs/heads/main|refs/tags/v[0-9].+)\$'"
  'readonly COSIGN_WORKFLOW_REPOSITORY="jikig-ai/.*"'
  '       --certificate-github-workflow-ref="" \'
)
for _i in 0 1 2; do
  gak_mut "$DEPLOY_SCRIPT" "$_b4m" "${_b4_old[$_i]}" "${_b4_new[$_i]}"
  if cmp -s "$DEPLOY_SCRIPT" "$_b4m"; then _b4_bad="$_b4_bad [mutant $_i did not land]"
  elif _gak_identity_ok "$_b4m"; then _b4_bad="$_b4_bad [mutant $_i stayed GREEN]"; fi
done
rm -f "$_b4m"
if [[ -z "$_b4_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.b4 the key identity is pinned literally (main-only SAN, workflow ref + repository flags once each); 3 mutants RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.b4 key identity pin —$_b4_bad"; fi

# (c) boot: the key only for the digest ci-deploy last verified.
gak_row 7.c1 "boot: no verified-digest record, and the Terraform-pinned image gets the key anyway" norec boot \
  $'  GAK_VREF=\n  GAK_VCHK=absent\n' $'  GAK_VREF=$GAK_REF\n  GAK_VCHK=absent\n'
gak_row 7.c2 "boot: the record names ANOTHER digest, and the image gets the key anyway" recmismatch boot \
  '[ "${GAK_REF##*@}" = "${GAK_REC##*@}" ]' '[ -n "${GAK_REC##*@}" ]'
gak_row 7.c3 "ci: the verified digest is not recorded for the boot path" iso ci \
  $'        record_github_app_key_verified_ref "$VERIFIED_REF"\n' ''
gak_row 7.c4 "ci: an UNVERIFIED (WARN fail-open) digest is recorded as verified" cosignfail ci \
  $'      elif (( VERIFY_RC != 3 )); then' $'      else record_github_app_key_verified_ref "$VERIFIED_REF"; fi\n      if (( VERIFY_RC != 0 && VERIFY_RC != 3 )); then'

# (d) runtime-hijack refusal: one row per class — the class's alternative removed from the regex
# lets its representative name through (both sites). Plus the bare-NAME and leading-blank forms,
# and the two exceptions (a legitimate NODE_ENV / GIT_DATA_* must NOT be refused).
for _hc in "${GAK_HIJACK_CLASSES[@]}"; do
  IFS='|' read -r _hid _hline _halt <<<"$_hc"
  _hsep='|'; [[ "$_hid" == perl ]] && _hsep=''
  if [[ "$_hid" == node || "$_hid" == node_options || "$_hid" == node_tls_reject || "$_hid" == node_extra_ca ]]; then
    gak_row "7.15/$_hid" "prd carries ${_hline%%=*} and the NODE_* class is dropped from the refusal" "hijack_$_hid" "$GAK_BOTH" \
      '(NODE_[A-Za-z0-9_]*|LD_' '(LD_'
  elif [[ "$_hid" == perl ]]; then
    gak_row "7.15/$_hid" "prd carries ${_hline%%=*} and the PERL* class is dropped from the refusal" "hijack_$_hid" "$GAK_BOTH" \
      '|PYTHON[A-Za-z0-9_]*|PERL[A-Za-z0-9_]*)' '|PYTHON[A-Za-z0-9_]*)'
  else
    gak_row "7.15/$_hid" "prd carries ${_hline%%=*} and its class ${_halt} is dropped from the refusal" "hijack_$_hid" "$GAK_BOTH" \
      "|${_halt}${_hsep}" '|'
  fi
done
gak_row 7.15-bare "a bare NAME line (docker copies the CLI's own value) is not refused" hijack_bare "$GAK_BOTH" \
  "PERL[A-Za-z0-9_]*)[[:space:]]*(=|\$)' \"\$1\"" "PERL[A-Za-z0-9_]*)=' \"\$1\""
gak_row 7.15-ws "a leading-blank NAME= line is not refused" hijack_ws "$GAK_BOTH" \
  "_gak_hij=\$(grep -E '^[[:space:]]*(NODE_" "_gak_hij=\$(grep -E '^(NODE_"
gak_row 7.15-all "the refusal is neutered outright" hijack_node_options "$GAK_BOTH" \
  '  if [ "$_gak_hij" -ne 0 ]; then' '  if false; then'
gak_row 7.15-exc-node "the NODE_ENV exception is dropped: a legitimate prd NODE_ENV refuses every deploy" iso "$GAK_BOTH" \
  "(NODE_ENV|GIT_(DATA|" "(GIT_(DATA|"
gak_row 7.15-exc-git "the app's GIT_DATA_* exception is dropped: the live prd names refuse every deploy" iso "$GAK_BOTH" \
  "(NODE_ENV|GIT_(DATA|PROVISION|REMOVE|TRANSPORT)_[A-Za-z0-9_]*)" "(NODE_ENV)"
gak_row 7.16 "the probe runs WITHOUT env -i/absolute node: a prd-planted node answers ok for a rejected key" planted "$GAK_BOTH" \
  'exec /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin GITHUB_APP_ID="$GITHUB_APP_ID" GITHUB_APP_PRIVATE_KEY="$GITHUB_APP_PRIVATE_KEY" /usr/local/bin/node "$1"' 'exec node "$1"'

# (e) the overlay's ref has ONE source: verify_image_signature's rc-0 stdout, in this run.
gak_row 7.e1 "the local-cache arm hands the key to the never-re-verified running image" cache ci \
  $'      VERIFIED_REF="$LOCAL_CACHE_VERIFIED_REF"\n' $'      VERIFIED_REF="$LOCAL_CACHE_VERIFIED_REF"\n      GITHUB_APP_KEY_REF="$VERIFIED_REF"\n'
_gak_single_source() {  # <ci-file>: exactly two assignments, the non-empty one on the rc-0 verify arm
  local f="$1" n want
  n="$(grep -cE '^[[:space:]]*GITHUB_APP_KEY_REF=' "$f" || true)"
  [[ "$n" == 2 ]] || { GAK_WHY="$n GITHUB_APP_KEY_REF assignments (want 2)"; return 1; }
  [[ "$(grep -cxE '[[:space:]]*GITHUB_APP_KEY_REF=""' "$f")" == 1 ]] || { GAK_WHY="no single empty initialisation"; return 1; }
  want=$'      VERIFIED_REF="$(verify_image_signature "$IMAGE:$TAG")" || VERIFY_RC=$?\n      if (( VERIFY_RC == 0 )); then\n        GITHUB_APP_KEY_REF="$VERIFIED_REF"\n'
  [[ "$(cat "$f")" == *"$want"* ]] || { GAK_WHY="the non-empty assignment is not the rc-0 arm of this run's verify"; return 1; }
  [[ "$(grep -c 'overlay_github_app_key "$ENV_FILE" "$GITHUB_APP_KEY_REF"' "$f")" == 1 ]] || { GAK_WHY="the overlay is not called with GITHUB_APP_KEY_REF exactly once"; return 1; }
}
TOTAL=$((TOTAL + 1))
_e2_bad=""; _gak_single_source "$DEPLOY_SCRIPT" || _e2_bad=" [control: $GAK_WHY]"
_e2m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_e2m" $'      VERIFIED_REF="$LOCAL_CACHE_VERIFIED_REF"\n' $'      VERIFIED_REF="$LOCAL_CACHE_VERIFIED_REF"\n      GITHUB_APP_KEY_REF="$LOCAL_CACHE_VERIFIED_REF"\n'
if cmp -s "$DEPLOY_SCRIPT" "$_e2m"; then _e2_bad="$_e2_bad [mutant did not land]"; elif _gak_single_source "$_e2m"; then _e2_bad="$_e2_bad [a second source stayed GREEN]"; fi
gak_mut "$DEPLOY_SCRIPT" "$_e2m" $'      if (( VERIFY_RC == 0 )); then\n        GITHUB_APP_KEY_REF="$VERIFIED_REF"\n' $'      if (( VERIFY_RC == 0 )); then :; fi\n        GITHUB_APP_KEY_REF="$VERIFIED_REF"\n      if (( VERIFY_RC == 0 )); then\n'
if cmp -s "$DEPLOY_SCRIPT" "$_e2m"; then _e2_bad="$_e2_bad [mutant 2 did not land]"; elif _gak_single_source "$_e2m"; then _e2_bad="$_e2_bad [an assignment outside the rc-0 arm stayed GREEN]"; fi
rm -f "$_e2m"
if [[ -z "$_e2_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.e2 GITHUB_APP_KEY_REF has one non-empty source, the rc-0 arm of this run's verify; 2 mutants RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.e2 single source —$_e2_bad"; fi

# Atomic merge, abort on failure, bounded retry, and the boot verdict's source discrimination.
gak_row 7.m1 "a failed merge does not abort (deploy continues / boot starts the container)" mergefail "$GAK_BOTH" \
  $'    github_app_key_emit merge_failed error "stage=write grep_rc=$_gak_grc"\n    unset _gak_dl _gak_line _gak_rest\n    return 2' $'    github_app_key_emit merge_failed error "stage=write grep_rc=$_gak_grc"\n    unset _gak_dl _gak_line _gak_rest\n    return 0'
gak_row 7.m2 "the merge rewrites the env-file IN PLACE (a failed rename can no longer be detected)" mergefail "$GAK_BOTH" \
  '&& printf '"'"'%s\n%s\n'"'"' "$_gak_rest" "$_gak_line" > "$_gak_tmp" && mv -f "$_gak_tmp" "$1"; then' '&& printf '"'"'%s\n%s\n'"'"' "$_gak_rest" "$_gak_line" > "$1" && rm -f "$_gak_tmp"; then'
gak_row 7.r1 "the isolated fetch is a single attempt again (a transient Doppler error costs the key)" flaky "$GAK_BOTH" \
  '  _gak_max=${GITHUB_APP_KEY_FETCH_ATTEMPTS:-3}' '  _gak_max=1'
# The boot probe-ok verdict splits three ways by key source: isolated → _ok (info); no token (pre-R3)
# → _ok_no_token (info, not paged); a token but the prd key anyway → _ok_fallback (warning, paged).
gak_row 7.f1 "boot: a probe-ok on the PRD key with no token is reported as github_app_key_ok" prd boot \
  '          *" fetch=no_token "*) S=ok_no_token; L=info ;;' '          *" fetch=no_token "*) S=ok; L=info ;;'
gak_row 7.f1b "boot: a probe-ok after a FAILED isolated fetch is reported as github_app_key_ok" fetchfail boot \
  '          *) S=ok_fallback; L=warning ;;' '          *) S=ok; L=info ;;'
gak_row 7.f1c "boot: a probe-ok on an UNVERIFIED image (no record) is reported as github_app_key_ok" norec boot \
  '          *) S=ok_fallback; L=warning ;;' '          *) S=ok; L=info ;;'
gak_row 7.f1d "boot: no_token is collapsed into ok_fallback (every pre-R3 boot pages)" prd boot \
  '          *" fetch=no_token "*) S=ok_no_token; L=info ;;' '          *" fetch=no_token "*) S=ok_fallback; L=warning ;;'
gak_row 7.f1e "boot: a failed fetch is collapsed into ok_no_token (a real fallback stops paging)" fetchfail boot \
  '          *" fetch=no_token "*) S=ok_no_token; L=info ;;' '          *" fetch="*) S=ok_no_token; L=info ;;'
gak_row 7.f1f "boot: the isolated key is reported as a fallback" iso boot \
  '          "source=isolated fetch=ok "*) S=ok; L=info ;;' '          "source=isolated fetch=ok "*) S=ok_fallback; L=warning ;;'
gak_row 7.a1 "ci: probe_absent (no probe in a NEW image) is silent again (info: no Sentry)" absent ci \
  'absent)    github_app_key_emit probe_absent warning' 'absent)    github_app_key_emit probe_absent info'

# The boot launch: the check must actually be launched (F3), under a unique unit, and a launch
# failure must be reported synchronously.
gak_row 7.l1 "boot: the systemd-run launch of the check is a no-op (nothing is ever emitted)" iso boot \
  '    && systemd-run --no-block --quiet --collect --unit="$GAK_UNIT" "$GAK_CHECK" >/dev/null 2>/dev/null; then' '    && :; then'
gak_row 7.l2 "boot: the unit name is fixed again (a leftover unit swallows the launch)" iso boot \
  '--unit="$GAK_UNIT"' '--unit=soleur-github-app-key-check'
gak_row 7.l3 "boot: a failed launch emits nothing" launchfail boot \
  '  timeout "$EMIT_TMO" soleur-boot-emit github_app_key_exec_failed error >/dev/null 2>/dev/null || true' '  :'

# write_state: closed enums (7.s1) and no inherited value (7.s2).
_gak_ws_harness() {  # <ci-file> → 0 when a hostile fetch value is written as `invalid` in valid JSON
  local f="$1" t rc=0
  t="$(mktemp -d)"
  { awk '/^_gak_enum\(\) \{/,/^\}/' "$f"; awk '/^write_state\(\) \{/,/^\}/' "$f"; } > "$t/fn.sh"
  # shellcheck disable=SC2034,SC2329  # consumed by the sourced write_state; logger shadows the binary
  ( set -euo pipefail
    logger() { :; }
    LOG_TAG=ci-deploy STATE_FILE="$t/state" START_TS=0 COMPONENT=web-platform IMAGE=x TAG=v1.0.0
    GITHUB_APP_KEY_SOURCE='isolated' GITHUB_APP_KEY_FETCH='x","exit_code":0,"y":"' GITHUB_APP_KEY_PROBE='ok' GITHUB_APP_KEY_PROBE_REASON=''
    # shellcheck source=/dev/null
    . "$t/fn.sh"
    write_state 7 "probe" ) >/dev/null 2>&1 || rc=1
  if (( rc == 0 )) && jq -e '.exit_code == 7 and .github_app_key_fetch == "invalid" and .github_app_key_source == "isolated"' "$t/state" >/dev/null 2>&1; then rm -rf "$t"; return 0; fi
  GAK_WHY="state=[$(head -c 200 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1
}
TOTAL=$((TOTAL + 1))
_s1_bad=""; _gak_ws_harness "$DEPLOY_SCRIPT" || _s1_bad=" [control: $GAK_WHY]"
_s1m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_s1m" $'  if [[ -n "$1" && "|$2|" == *"|$1|"* ]]; then printf \'%s\' "$1"; else printf \'invalid\'; fi' $'  printf \'%s\' "$1"'
if cmp -s "$DEPLOY_SCRIPT" "$_s1m"; then _s1_bad="$_s1_bad [mutant did not land]"; elif _gak_ws_harness "$_s1m"; then _s1_bad="$_s1_bad [an unchecked value stayed GREEN]"; fi
rm -f "$_s1m"
if [[ -z "$_s1_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.s1 write_state enum-checks the key fields (a JSON-breaking value is written as 'invalid'); the unchecked mutant is RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.s1 write_state enum —$_s1_bad"; fi
# 7.s3 (#10934, CTO R2): write_state's inngest_link_selfgate_phase key is a closed enum, present only when set, and the printf still emits one
# valid JSON object with the new field and the old ones; the unchecked mutant is RED
_sgp_ws_harness() {  # <ci-file> → 0 when request is written as request, a hostile value as `invalid`, an empty value not at all
  local f="$1" t v rc=0 want
  t="$(mktemp -d)"
  { awk '/^_gak_enum\(\) \{/,/^\}/' "$f"; awk '/^write_state\(\) \{/,/^\}/' "$f"; } > "$t/fn.sh"
  for v in request 'request","exit_code":0,"y":"' ''; do
    # shellcheck disable=SC2034,SC2329  # consumed by the sourced write_state; logger shadows the binary
    ( set -euo pipefail
      logger() { :; }
      LOG_TAG=ci-deploy STATE_FILE="$t/state" START_TS=0 COMPONENT=web-platform IMAGE=x TAG=v1.0.0 INNGEST_LINK_SELFGATE_PHASE="$v"
      # shellcheck source=/dev/null
      . "$t/fn.sh"
      write_state 7 "inngest_link_selfgate_failed" ) >/dev/null 2>&1 || rc=1
    case "$v" in
      request) want='.exit_code == 7 and .reason == "inngest_link_selfgate_failed" and .inngest_link_selfgate_phase == "request" and .tag == "v1.0.0"' ;;
      '') want='.exit_code == 7 and (has("inngest_link_selfgate_phase") | not)' ;;
      *) want='.exit_code == 7 and .inngest_link_selfgate_phase == "invalid" and (has("y") | not)' ;;
    esac
    jq -e "$want" "$t/state" >/dev/null 2>&1 || { GAK_WHY="value [$v]: state=[$(head -c 240 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1; }
  done
  rm -rf "$t"; (( rc == 0 ))
}
TOTAL=$((TOTAL + 1))
_s3_bad=""; _sgp_ws_harness "$DEPLOY_SCRIPT" || _s3_bad=" [control: $GAK_WHY]"
_s3m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_s3m" "\$(_gak_enum \"\$INNGEST_LINK_SELFGATE_PHASE\" 'connect|handshake|verify|ca_file|request|status|unknown')" "\$INNGEST_LINK_SELFGATE_PHASE"
if cmp -s "$DEPLOY_SCRIPT" "$_s3m"; then _s3_bad="$_s3_bad [mutant did not land]"; elif _sgp_ws_harness "$_s3m"; then _s3_bad="$_s3_bad [an unchecked phase value stayed GREEN]"; fi
rm -f "$_s3m"
if [[ -z "$_s3_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.s3 write_state writes inngest_link_selfgate_phase as a closed enum (request as request, a JSON-breaking value as 'invalid', empty as ABSENT); the unchecked mutant is RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.s3 write_state selfgate phase —$_s3_bad"; fi
# 7.s4 / 7.s5 (#10934 review round 2): the seven phase tokens are written out twice, in `_inngest_link_selfgate_phase`'s printf arms and in
# write_state's `_gak_enum` allowlist, and nothing tied the two together (a one-token drift records a real phase as `invalid`, a diagnostic loss
# with no failing row). 7.s4 reads both sets out of the REAL file and asserts they are EQUAL; 7.s5 drives the REAL write_state once per token
# (each token must be written as itself), once for an out-of-enum value (`invalid`) and once for an empty value (key ABSENT).
_sgp_helper_tokens() {  # <ci-file> → the tokens the phase helper prints, one per line, sorted
  { awk '/^_inngest_link_selfgate_phase\(\) \{/,/^\}/' "$1" | grep -vE '^[[:space:]]*#' | grep -oE 'printf [a-z_]+(;|$)' | sed -E 's/^printf //; s/;$//' | sort -u; } || true
}
_sgp_enum_tokens() {  # <ci-file> → the tokens of write_state's closed enum for the key, one per line, sorted
  { grep -oE "_gak_enum \"\\\$INNGEST_LINK_SELFGATE_PHASE\" '[^']*'" "$1" | head -n1 | sed -E "s/^[^']*'//; s/'\$//" | tr '|' '\n' | sort -u; } || true
}
_sgp_parity_harness() {  # <ci-file> → 0 when the helper's token set equals the enum's token set (both non-empty)
  local h e
  h="$(_sgp_helper_tokens "$1")"; e="$(_sgp_enum_tokens "$1")"
  [[ -n "$h" && -n "$e" ]] || { GAK_WHY="an empty extraction: helper [$(tr '\n' ' ' <<<"$h")] enum [$(tr '\n' ' ' <<<"$e")]"; return 1; }
  [[ "$h" == "$e" ]] || { GAK_WHY="the helper prints [$(tr '\n' ' ' <<<"$h")] but the enum allows [$(tr '\n' ' ' <<<"$e")]"; return 1; }
}
_sgp_each_token_harness() {  # <ci-file> → 0 when every helper token is written as itself, `bogus` as `invalid`, an empty value not at all
  local f="$1" t v tokens rc=0
  tokens="$(_sgp_helper_tokens "$f")"
  [[ -n "$tokens" ]] || { GAK_WHY="the helper prints no token"; return 1; }
  t="$(mktemp -d)"
  { awk '/^_gak_enum\(\) \{/,/^\}/' "$f"; awk '/^write_state\(\) \{/,/^\}/' "$f"; } > "$t/fn.sh"
  for v in $tokens bogus ''; do
    rm -f "$t/state"
    # shellcheck disable=SC2034,SC2329  # consumed by the sourced write_state; logger shadows the binary
    ( set -euo pipefail
      logger() { :; }
      LOG_TAG=ci-deploy STATE_FILE="$t/state" START_TS=0 COMPONENT=web-platform IMAGE=x TAG=v1.0.0 INNGEST_LINK_SELFGATE_PHASE="$v"
      # shellcheck source=/dev/null
      . "$t/fn.sh"
      write_state 7 "inngest_link_selfgate_failed" ) >/dev/null 2>&1 || rc=1
    case "$v" in
      '') jq -e '.exit_code == 7 and (has("inngest_link_selfgate_phase") | not)' "$t/state" >/dev/null 2>&1 || { GAK_WHY="an empty value did not leave the key absent: [$(head -c 240 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1; } ;;
      bogus) jq -e '.exit_code == 7 and .inngest_link_selfgate_phase == "invalid"' "$t/state" >/dev/null 2>&1 || { GAK_WHY="an out-of-enum value was not written as invalid: [$(head -c 240 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1; } ;;
      *) jq -e --arg v "$v" '.exit_code == 7 and .inngest_link_selfgate_phase == $v' "$t/state" >/dev/null 2>&1 || { GAK_WHY="the token [$v] was not written as itself: [$(head -c 240 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1; } ;;
    esac
  done
  rm -rf "$t"; (( rc == 0 ))
}
_SGP_ENUM="'connect|handshake|verify|ca_file|request|status|unknown'"
_sgp_enum_mutants() {  # <harness fn> <label=newlist>... → prints the mutants that did NOT land or did NOT go RED (empty = every one went RED)
  local h="$1" m label list mf out=""
  shift
  for m in "$@"; do
    label="${m%%=*}"; list="${m#*=}"; mf="$(mktemp)"
    gak_mut "$DEPLOY_SCRIPT" "$mf" "$_SGP_ENUM" "'$list'"
    if cmp -s "$DEPLOY_SCRIPT" "$mf"; then out="$out [$label: did not land]"; elif "$h" "$mf"; then out="$out [$label: stayed GREEN]"; fi
    rm -f "$mf"
  done
  printf '%s' "$out"
}
_SGP_DROPS=(
  "drop-unknown=connect|handshake|verify|ca_file|request|status"
  "drop-status=connect|handshake|verify|ca_file|request|unknown"
  "drop-ca_file=connect|handshake|verify|request|status|unknown"
  "drop-connect=handshake|verify|ca_file|request|status|unknown"
  "typo-handshak=connect|handshak|verify|ca_file|request|status|unknown"
)
TOTAL=$((TOTAL + 1))
_s4_bad=""; _sgp_parity_harness "$DEPLOY_SCRIPT" || _s4_bad=" [control: $GAK_WHY]"
_s4_bad="$_s4_bad$(_sgp_enum_mutants _sgp_parity_harness "${_SGP_DROPS[@]}" "extra-token=connect|handshake|verify|ca_file|request|status|unknown|extra")"
if [[ -z "$_s4_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.s4 the phase helper's token set equals write_state's enum set; a dropped token (x4), a typo and an extra token are each RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.s4 selfgate phase enum parity —$_s4_bad"; fi
TOTAL=$((TOTAL + 1))
_s5_bad=""; _sgp_each_token_harness "$DEPLOY_SCRIPT" || _s5_bad=" [control: $GAK_WHY]"
_s5_bad="$_s5_bad$(_sgp_enum_mutants _sgp_each_token_harness "${_SGP_DROPS[@]}")"
if [[ -z "$_s5_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.s5 write_state writes every phase token as itself, an out-of-enum value as 'invalid' and an empty value as ABSENT; a dropped token (x4) and a typo are each RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.s5 write_state per-token selfgate phase —$_s5_bad"; fi
gak_row 7.s2 "inherited GITHUB_APP_KEY_* values reach deploy state (the top-of-script reset is gone)" inherit ci \
  $'GITHUB_APP_KEY_SOURCE=""\nGITHUB_APP_KEY_FETCH=""\nGITHUB_APP_KEY_PROBE=""\n' ''

# 7.w: the wire, image side (test-design F5 / patterns P3-9). The path the host execs is the path
# the image bakes: the Dockerfile COPYs the probe to ./scripts/ under WORKDIR /app, .dockerignore
# re-includes it, and both host defaults name /app/scripts/github-app-key-probe.mjs. A drift here
# turns the acceptance check into `probe_absent` on every release.
_gak_wire_ok() {  # <dockerfile> <dockerignore> <ci-file> <boot-file>
  local want=/app/scripts/github-app-key-probe.mjs wd
  wd="$(awk '/^WORKDIR /{w=$2} /^COPY --from=builder \/app\/scripts\/github-app-key-probe\.mjs \.\/scripts\/github-app-key-probe\.mjs$/{print w; exit}' "$1")"
  [[ "$wd" == /app ]] || { GAK_WHY="the Dockerfile does not COPY the probe to ./scripts/ under WORKDIR /app (workdir=[$wd])"; return 1; }
  grep -qxF '!scripts/github-app-key-probe.mjs' "$2" || { GAK_WHY=".dockerignore does not re-include the probe"; return 1; }
  grep -qxF "GITHUB_APP_KEY_PROBE_MJS=\"\${GITHUB_APP_KEY_PROBE_MJS:-$want}\"" "$3" || { GAK_WHY="ci-deploy.sh's probe path is not $want"; return 1; }
  grep -qxF "P=\"\${SOLEUR_GAK_PROBE_MJS:-$want}\"" "$4" || { GAK_WHY="the boot check's probe path is not $want"; return 1; }
}
TOTAL=$((TOTAL + 1))
_w_df="$SCRIPT_DIR/../Dockerfile"; _w_di="$SCRIPT_DIR/../.dockerignore"
_w_bad=""; _gak_wire_ok "$_w_df" "$_w_di" "$DEPLOY_SCRIPT" "$GAK_BOOT" || _w_bad=" [control: $GAK_WHY]"
_wm="$(mktemp)"
gak_mut "$_w_df" "$_wm" $'COPY --from=builder /app/scripts/github-app-key-probe.mjs ./scripts/github-app-key-probe.mjs\n' ''
if cmp -s "$_w_df" "$_wm"; then _w_bad="$_w_bad [Dockerfile mutant did not land]"; elif _gak_wire_ok "$_wm" "$_w_di" "$DEPLOY_SCRIPT" "$GAK_BOOT"; then _w_bad="$_w_bad [COPY deleted stayed GREEN]"; fi
gak_mut "$_w_di" "$_wm" $'!scripts/github-app-key-probe.mjs\n' ''
if cmp -s "$_w_di" "$_wm"; then _w_bad="$_w_bad [.dockerignore mutant did not land]"; elif _gak_wire_ok "$_w_df" "$_wm" "$DEPLOY_SCRIPT" "$GAK_BOOT"; then _w_bad="$_w_bad [re-include deleted stayed GREEN]"; fi
gak_mut "$GAK_BOOT" "$_wm" '-/app/scripts/github-app-key-probe.mjs}"' '-/app/scripts/github-app-key-probe.js}"'
if cmp -s "$GAK_BOOT" "$_wm"; then _w_bad="$_w_bad [boot-path mutant did not land]"; elif _gak_wire_ok "$_w_df" "$_w_di" "$DEPLOY_SCRIPT" "$_wm"; then _w_bad="$_w_bad [boot path drift stayed GREEN]"; fi
rm -f "$_wm"
if [[ -z "$_w_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.w the probe the hosts exec is the probe the image bakes (Dockerfile COPY, .dockerignore, both host paths); 3 mutants RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.w probe wire —$_w_bad"; fi

gak_must_pass 7.p1 "token absent, prd key, probe ok → promotes on prd, source=prd fetch=no_token, no Sentry; boot reports ok_no_token (info)" prd "$GAK_BOTH"
gak_must_pass 7.p2 "token present, both projects keyed, escaped-\\n PEM, probe ok → the isolated key alone, prd env intact, promotes" iso "$GAK_BOTH"
gak_must_pass 7.p3 "probe transport (5xx/429/403+rate-limit/timeout) → promotes with a Sentry warning" transport "$GAK_BOTH"
gak_must_pass 7.p4 "probe script genuinely absent (rc 127, older image) → promotes, at warning on both sites" absent "$GAK_BOTH"
gak_must_pass 7.p5 "isolated fetch fails, or answers 0 / 2 key lines → prd key, fetch=failed, Sentry error, no Doppler stderr" fetchfail "$GAK_BOTH"
for _scn in appempty flaky; do gak_must_pass "7.p5/$_scn" "isolated-body control" "$_scn" "$GAK_BOTH"; done
gak_must_pass 7.p6 "unverified image (bare tag) keeps the isolated key away" unverified "$GAK_BOTH"
for _scn in cosignfail sigtag sigbranch sigfork cache; do gak_must_pass "7.p6/$_scn" "no key for a WARN-fail-open / non-main / fork / local-cache image" "$_scn" ci; done
for _scn in norec recmismatch tagref; do gak_must_pass "7.p6/$_scn" "boot: no key without a matching verified-digest record" "$_scn" boot; done
gak_must_pass 7.p7 "refusals hold: missing/evicted key, rejected verdict (+reason), no verdict, hijack classes, merge failure" missing "$GAK_BOTH"
for _scn in evicted rejected planted noverdict hijack_node_options mergefail; do gak_must_pass "7.p7/$_scn" "refusal control" "$_scn" "$GAK_BOTH"; done
gak_must_pass 7.p8 "boot: a launch failure is reported synchronously as exec_failed" launchfail boot
gak_must_pass 7.p9 "an abort before the overlay writes no inherited key fields" inherit ci
# 7.13: dispatch, PER ROW (test-design F2) — every gak_row declared on both sites produced a RED
# verdict on both. Proven able to go RED by feeding the checker a row that lost its boot half.
_gak_dispatch_gaps() {  # <assoc-decl-name> <assoc-red-name> → prints the ids missing a declared site
  local -n _decl="$1" _red="$2"; local id s
  for id in "${!_decl[@]}"; do
    for s in ${_decl[$id]}; do [[ " ${_red[$id]:-} " == *" $s=RED "* ]] || printf '%s:%s ' "$id" "$s"; done
  done
}
declare -A _g13_decl=([x]="ci boot") _g13_red=([x]=" ci=RED")
TOTAL=$((TOTAL + 1))
_g13_gaps="$(_gak_dispatch_gaps GAK_ROW_DECL GAK_ROW_RED)"
_g13_both=0; for _id in "${!GAK_ROW_DECL[@]}"; do [[ "${GAK_ROW_DECL[$_id]}" == "$GAK_BOTH" ]] && _g13_both=$((_g13_both + 1)); done
if [[ -z "$_g13_gaps" && "$_g13_both" -gt 0 && -n "$(_gak_dispatch_gaps _g13_decl _g13_red)" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: 7.13 dispatch — each of the $_g13_both both-site rows produced a RED verdict on ci AND boot; a row missing its boot half reads RED"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.13 dispatch gaps: [${_g13_gaps}] (both-site rows: $_g13_both)"
fi
rm -rf "$GAK_FIX"
unset GAK_PRD_KEY GAK_ISO_KEY GAK_RETIRED_KEY GAK_ISO_MARK GAK_PRD_MARK

# #9795 (lint Rule E, #9597) -- fan_out_to_peers must feed the HMAC signature header on curl's
# STDIN config, never its argv (/proc/<pid>/cmdline and `ps` are readable by every local user).
# Executes the real function with a curl stub that APPENDS its argv and its stdin to separate
# files, then pins the request shape (URL, body, content type, one call) and the CORRECT signature.
FO_FIX="$(mktemp -d)"
FO_ARGV="$FO_FIX/argv"; FO_STDIN="$FO_FIX/stdin"; : > "$FO_ARGV"; : > "$FO_STDIN"
printf '%s\n' '[{"id":"deploy-peer","trigger-rule":{"match":{"type":"payload-hmac-sha256","secret":"fixture-fanout-secret"}}}]' > "$FO_FIX/hooks.json"
awk '/^fan_out_to_peers\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT" > "$FO_FIX/fn.sh"
FO_PAYLOAD='{"command":"deploy fixture"}'
FO_WANT_SIG="$(printf '%s' "$FO_PAYLOAD" | openssl dgst -sha256 -hmac fixture-fanout-secret | sed 's/.*= //')"
FO_RC=0
(
  set -uo pipefail
  export LOG_TAG=fanout-test SOLEUR_DEPLOY_PEERS="10.9.9.9" SOLEUR_HOOKS_JSON="$FO_FIX/hooks.json"
  SSH_ORIGINAL_COMMAND="deploy fixture"; ip() { return 0; }; logger() { :; }
  # A bounded read: a mutant that stops feeding stdin must fail the rows, not hang the suite on the runner's stdin.
  curl() { printf '%s\n' "$*" >> "$FO_ARGV"; timeout 2 cat >> "$FO_STDIN" || true; printf 202; }
  # shellcheck disable=SC1091
  source "$FO_FIX/fn.sh"
  fan_out_to_peers
) > /dev/null 2>&1 < /dev/null || FO_RC=$?
TOTAL=$((TOTAL + 1))
if [[ -s "$FO_FIX/fn.sh" && "$FO_RC" -eq 0 && "$(wc -l < "$FO_ARGV")" -eq 1 && "${#FO_WANT_SIG}" -eq 64 ]] \
   && ! /usr/bin/grep -qiE 'x-signature|sha256=|[0-9a-f]{64}' "$FO_ARGV" \
   && /usr/bin/grep -qE -- '(^| )--config -( |$)' "$FO_ARGV" \
   && /usr/bin/grep -qE -- '^--disable --noproxy \* ' "$FO_ARGV" \
   && /usr/bin/grep -qF -- '-X POST http://10.9.9.9:9000/hooks/deploy-peer' "$FO_ARGV" \
   && /usr/bin/grep -qF -- "-H Content-Type: application/json" "$FO_ARGV" \
   && /usr/bin/grep -qF -- "--data-binary $FO_PAYLOAD" "$FO_ARGV"; then
  PASS=$((PASS + 1)); echo "  PASS: T-9795-1 fan-out: one curl to the peer hook with the JSON body and content type, no signature or 64-hex run in argv, --config - present, transport confined (--disable --noproxy)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9795-1 fan-out argv carries the signature or a 64-hex run, lacks --config -, is not transport-confined, or the request shape is wrong (rc=$FO_RC argv: $(cut -c1-240 "$FO_ARGV" 2>/dev/null))"
fi
TOTAL=$((TOTAL + 1))
if [[ "$(cat "$FO_STDIN")" == "header = \"X-Signature-256: sha256=${FO_WANT_SIG}\"" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-9795-2 fan-out: the stdin config is exactly the HMAC-SHA256 of the payload under the hook secret"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9795-2 fan-out stdin config is not the expected X-Signature-256 header for this payload and secret (stdin: $(cut -c1-140 "$FO_STDIN" 2>/dev/null))"
fi
rm -rf "$FO_FIX"; unset FO_FIX FO_ARGV FO_STDIN FO_RC FO_PAYLOAD FO_WANT_SIG

# #9799 item 3 -- the hook SECRET itself must not ride argv either. T-9795 moved the signature
# header onto curl's stdin config; the key was still `openssl dgst -hmac "$secret"`, readable in
# /proc/<pid>/cmdline by every local user. The signer is now python3 with the key in that one
# child's ENVIRONMENT (owner-only /proc/<pid>/environ). These rows execute the REAL function.
# fo99_run <secret> <ssh-original-command> <real|missing|garbage> [rec]: one fan_out_to_peers call
# in a fresh $FO99/run. `rec` also records every `openssl` invocation (then delegates to it).
# Leaves: curl.argv curl.stdin curl.n curl.keyenv py.argv py.keyenv ossl.argv log rc payload.
FO99="$(mktemp -d)"
assert_fixture_dir "$FO99"
awk '/^fan_out_to_peers\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT" > "$FO99/fn.sh"
fo99_run() {
  local secret="$1" cmd="$2" pymode="$3" rec="${4:-}" shape="${5:-single}" secret2="${6:-}" d="$FO99/run"
  assert_fixture_dir "$d"
  rm -rf "$d"; mkdir -p "$d"
  local f
  for f in curl.argv curl.stdin curl.n curl.keyenv py.argv py.keyenv ossl.argv log; do : > "$d/$f"; done
  if [[ "$shape" == "single" ]]; then
    jq -n --arg s "$secret" '[{id:"deploy-peer","trigger-rule":{match:{type:"payload-hmac-sha256",secret:$s}}}]' > "$d/hooks.json"
  else
    # The shapes adnanh/webhook renders: a bare `match`, or an `or` of `match` rules (the rotation's two-secret
    # window, #9294 PR-1), each carrying the `parameter` object that has no `secret` key. A DECOY hook with its own
    # secret sits first, so a reader that is not scoped to id==deploy-peer signs with the wrong key; the deploy-peer
    # hook also carries an HMAC-typed object OUTSIDE its trigger-rule (listed before it), so a reader that is not
    # scoped to the trigger-rule signs with that one.
    jq -n --arg s "$secret" --arg s2 "$secret2" --arg shape "$shape" '
      def m($x): {match:{type:"payload-hmac-sha256", secret:$x, parameter:{source:"header", name:"X-Signature-256"}}};
      def other: {match:{type:"value", value:"x", secret:"non-hmac-matcher-secret", parameter:{source:"header", name:"X"}}};
      [ {id:"deploy", "trigger-rule": m("decoy-deploy-hook-secret")},
        (if $shape == "nopeer" then {id:"not-the-peer", "trigger-rule": m($s)}
         else {id:"deploy-peer", "outside-trigger-rule": m("outside-the-trigger-rule-decoy").match, "trigger-rule":
           (if $shape == "or2" then {or: [m($s), m($s2)]}
            elif $shape == "or3" then {or: [m($s), m($s2), m("third-secret-in-the-or")]}
            elif $shape == "orval" then {or: [other, m($s), m($s2)]}
            elif $shape == "nested" then {and: [{or: [m($s), m($s2)]}, {match:{type:"value", value:"y", parameter:{source:"header", name:"Y"}}}]}
            elif $shape == "ornull" then {or: [{match:{type:"payload-hmac-sha256", secret:null, parameter:{source:"header", name:"X-Signature-256"}}}, m($s2)]}
            elif $shape == "ornum" then {or: [{match:{type:"payload-hmac-sha256", secret:12345, parameter:{source:"header", name:"X-Signature-256"}}}, m($s2)]}
            elif $shape == "orkeyless" then {or: [{match:{type:"payload-hmac-sha256", parameter:{source:"header", name:"X-Signature-256"}}}, m($s2)]}
            elif $shape == "nosecret" then {or: [other]}
            else error("unknown shape") end)} end) ]' > "$d/hooks.json"
  fi
  jq -cn --arg cmd "$cmd" '{command:$cmd}' > "$d/payload"
  local rc=0
  (
    set -uo pipefail
    export LOG_TAG=fanout-test SOLEUR_DEPLOY_PEERS="10.9.9.9" SOLEUR_HOOKS_JSON="$d/hooks.json"
    SSH_ORIGINAL_COMMAND="$cmd"; ip() { return 0; }
    logger() { printf '%s\n' "$*" >> "$d/log"; }
    curl() {
      printf '%s\n' "$*" >> "$d/curl.argv"; printf 'x\n' >> "$d/curl.n"
      # ANY variable carrying the secret into curl's environment is a leak, whatever it is named.
      _fo99_env="$(env)"; [[ "$_fo99_env" == *"$secret"* ]] && echo leak >> "$d/curl.keyenv"
      timeout 2 cat >> "$d/curl.stdin" || true; printf 202
    }
    case "$pymode" in
      real) python3() { printf '%s\n' "$*" >> "$d/py.argv"; printf '%s\n' "${HMAC_KEY:+set}" >> "$d/py.keyenv"; command python3 "$@"; } ;;
      missing) python3() { printf '%s\n' "$*" >> "$d/py.argv"; return 127; } ;;
      garbage) python3() { printf '%s\n' "$*" >> "$d/py.argv"; cat > /dev/null; printf 'not-a-signature'; } ;;
      # 64 hex then a newline and junk: only an end-anchored 64-hex guard refuses it
      garbagenl) python3() { printf '%s\n' "$*" >> "$d/py.argv"; cat > /dev/null; printf '%064d\njunk' 0 | tr 0 a; } ;;
      short63) python3() { printf '%s\n' "$*" >> "$d/py.argv"; cat > /dev/null; printf '%063d' 0 | tr 0 a; } ;;
      long65) python3() { printf '%s\n' "$*" >> "$d/py.argv"; cat > /dev/null; printf '%065d' 0 | tr 0 a; } ;;
    esac
    if [[ "$rec" == "rec" ]]; then
      openssl() { printf '%s\n' "$*" >> "$d/ossl.argv"; command openssl "$@"; }
    fi
    # shellcheck disable=SC1091
    source "$FO99/fn.sh"
    fan_out_to_peers
  ) > /dev/null 2>&1 < /dev/null || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}
fo99_oracle() {  # <secret> <payload-file>: the OLD signer, as an independent reference
  printf '%s' "$(cat "$2")" | openssl dgst -sha256 -hmac "$1" | sed 's/.*= //'
}
FO99_SECRETS=("fixture-fanout-secret"
  "$(printf 'abcdefghij%.0s' {1..7} | cut -c1-63)" "$(printf 'abcdefghij%.0s' {1..7} | cut -c1-64)"
  "$(printf 'abcdefghij%.0s' {1..7} | cut -c1-65)" "$(printf 'abcdefghij%.0s' {1..21} | cut -c1-200)"
  "a\"b\\c \$d 'e;f|g&h"
  " lead-and-trail " "é-ünï-ключ" $'multi\nline' "-dash" 'trailing-backslash\')
FO99_CMDS=("deploy fixture" "deploy \"q\" \\ 'x' é ü" "deploy $(printf 'z%.0s' {1..300})")
FO99_LONG="${FO99_SECRETS[4]}"
FO99_RAN=0; FO99_BAD=0; FO99_BADMSG=""
for _s in "${FO99_SECRETS[@]}"; do
  for _c in "${FO99_CMDS[@]}"; do
    fo99_run "$_s" "$_c" real
    FO99_RAN=$((FO99_RAN + 1))
    _got="$(sed -n 's/^header = "X-Signature-256: sha256=\(.*\)"$/\1/p' "$FO99/run/curl.stdin")"
    _want="$(fo99_oracle "$_s" "$FO99/run/payload")"
    if [[ ! "$_got" =~ ^[0-9a-f]{64}$ || "$_got" != "$_want" || "$(cat "$FO99/run/rc")" != "0" ]]; then
      FO99_BAD=$((FO99_BAD + 1)); FO99_BADMSG+=" [${#_s}B/${#_c}c rc=$(cat "$FO99/run/rc") got=${_got:0:12}]"
    fi
  done
done
TOTAL=$((TOTAL + 1))
if [[ "$FO99_RAN" -eq 33 && "$FO99_BAD" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-9799-1 fan-out: 33 (11 secrets x 3 commands) signatures are 64-hex and byte-identical to openssl dgst -sha256 -hmac, incl. 63/64/65/200-byte, shell-hostile, space-padded, non-ASCII and multi-line keys"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9799-1 fan-out signature matrix: ran=$FO99_RAN (want 33) mismatches=$FO99_BAD:$FO99_BADMSG"
fi

FO99_ARGV_OK=1; FO99_ARGV_MSG=""; FO99_ARGV_N=0
for _s in "fixture-fanout-secret" "$FO99_LONG"; do
  fo99_run "$_s" "deploy fixture" real rec
  FO99_ARGV_N=$((FO99_ARGV_N + 1))
  if /usr/bin/grep -qF -- "$_s" "$FO99/run/curl.argv" "$FO99/run/py.argv" "$FO99/run/ossl.argv" "$FO99/run/log" "$FO99/run/curl.stdin" 2>/dev/null \
     || [[ -s "$FO99/run/ossl.argv" || "$(wc -l < "$FO99/run/curl.n")" -ne 1 || "$(wc -l < "$FO99/run/py.argv")" -ne 1 ]] \
     || ! /usr/bin/grep -qE '^-I -c ' "$FO99/run/py.argv"; then
    FO99_ARGV_OK=0; FO99_ARGV_MSG+=" [${#_s}B: ossl=$(wc -c < "$FO99/run/ossl.argv")B py=$(cut -c1-60 "$FO99/run/py.argv")]"
  fi
done
TOTAL=$((TOTAL + 1))
if [[ "$FO99_ARGV_OK" -eq 1 && "$FO99_ARGV_N" -eq 2 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-9799-2 fan-out: the hook secret appears on no argv (curl, python3, openssl), in no log line and not in curl's stdin config; openssl is never invoked; python3 runs once as -I -c"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9799-2 fan-out leaks the secret (argv, log or stdin config) or still shells out to openssl$([[ "$FO99_ARGV_N" -eq 2 ]] || echo "; the loop ran ${FO99_ARGV_N}x (want 2)"):$FO99_ARGV_MSG"
fi

fo99_run "fixture-fanout-secret" "deploy fixture" real
TOTAL=$((TOTAL + 1))
if [[ "$(cat "$FO99/run/py.keyenv")" == "set" && "$(cat "$FO99/run/curl.keyenv")" == "" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-9799-3 fan-out: the key is in the python3 call's environment as HMAC_KEY, and the secret is in NO variable of curl's environment under any name"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9799-3 key environment channel wrong (python3 saw HMAC_KEY='$(cat "$FO99/run/py.keyenv")', curl env carries the secret='$(cat "$FO99/run/curl.keyenv")')"
fi

FO99_REFUSE_OK=1; FO99_REFUSE_MSG=""; FO99_REFUSE_N=0
for _case in "empty||real|webhook secret unavailable" "null|null|real|webhook secret unavailable" \
             "py127|fixture-fanout-secret|missing|could not compute the request signature" \
             "garbage|fixture-fanout-secret|garbage|could not compute the request signature" \
             "hexplusjunk|fixture-fanout-secret|garbagenl|could not compute the request signature" \
             "short63|fixture-fanout-secret|short63|could not compute the request signature" \
             "long65|fixture-fanout-secret|long65|could not compute the request signature"; do
  FO99_REFUSE_N=$((FO99_REFUSE_N + 1))
  IFS='|' read -r _label _sec _mode _logmsg <<< "$_case"
  fo99_run "$_sec" "deploy fixture" "$_mode"
  if [[ "$(cat "$FO99/run/rc")" != "1" || -s "$FO99/run/curl.n" || -s "$FO99/run/curl.stdin" ]] \
     || ! /usr/bin/grep -qF -- "FANOUT: $_logmsg" "$FO99/run/log"; then
    FO99_REFUSE_OK=0; FO99_REFUSE_MSG+=" [$_label rc=$(cat "$FO99/run/rc") curl_calls=$(wc -l < "$FO99/run/curl.n") log=$(cut -c1-80 "$FO99/run/log" | head -1)]"
  fi
done
TOTAL=$((TOTAL + 1))
if [[ "$FO99_REFUSE_OK" -eq 1 && "$FO99_REFUSE_N" -eq 7 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-9799-4 fan-out fails closed: empty secret, the string null, python3 unavailable (127), a non-hex signature, 64 hex plus a trailing line, 63 hex and 65 hex each return 1, log a FANOUT line and never call curl"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9799-4 fan-out did not fail closed (cases run: ${FO99_REFUSE_N}, want 7):$FO99_REFUSE_MSG"
fi

TOTAL=$((TOTAL + 1))
FO99_SNIP_N="$(/usr/bin/grep -cF 'HMAC_KEY="$secret" python3 -I -c' "$DEPLOY_SCRIPT" || true)"
if ! /usr/bin/grep -qE 'openssl[[:space:]]+(dgst|mac)' "$DEPLOY_SCRIPT" && [[ "$FO99_SNIP_N" -eq 1 ]] \
   && ! /usr/bin/grep -qE '(^|[^A-Za-z_])export[[:space:]]+HMAC_KEY' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1)); echo "  PASS: T-9799-5 ci-deploy.sh has no openssl dgst/mac signing site, one per-command HMAC_KEY python3 signer, and HMAC_KEY is never exported"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9799-5 source census: openssl dgst/mac present, signer count=$FO99_SNIP_N (want 1), or HMAC_KEY exported"
fi
# The production script runs under `set -euo pipefail`. Today every caller of fan_out_to_peers sits
# in an `if` condition (errexit is off for the whole function there), so the `|| sig=""` guard is
# defence for a future BARE call, where an unguarded failing `sig=$(...)` would abort the deploy
# script instead of returning 1. The rows above run without errexit, so this one drives the real
# function as a bare call under `bash -euo pipefail` with python3 absent and requires the FANOUT
# line to be logged: the line is written only if the guard let execution reach the shape check.
FO99_E="$FO99/errexit"; assert_fixture_dir "$FO99_E"; mkdir -p "$FO99_E"; : > "$FO99_E/log"; : > "$FO99_E/curl"
jq -n --arg s "fixture-fanout-secret" '[{id:"deploy-peer","trigger-rule":{match:{type:"payload-hmac-sha256",secret:$s}}}]' > "$FO99_E/hooks.json"
FO99_E_RC=0
FO99_E="$FO99_E" FO99_FN="$FO99/fn.sh" bash --noprofile --norc -c '
  set -euo pipefail
  export LOG_TAG=fanout-test SOLEUR_DEPLOY_PEERS=10.9.9.9 SOLEUR_HOOKS_JSON="$FO99_E/hooks.json"
  SSH_ORIGINAL_COMMAND="deploy fixture"; ip() { return 0; }
  logger() { printf "%s\n" "$*" >> "$FO99_E/log"; }
  curl() { printf x >> "$FO99_E/curl"; printf 202; }
  python3() { return 127; }
  source "$FO99_FN"
  fan_out_to_peers
' > /dev/null 2>&1 < /dev/null || FO99_E_RC=$?
TOTAL=$((TOTAL + 1))
if [[ "$FO99_E_RC" -ne 0 && ! -s "$FO99_E/curl" ]] && /usr/bin/grep -qF 'FANOUT: could not compute the request signature' "$FO99_E/log"; then
  PASS=$((PASS + 1)); echo "  PASS: T-9799-6 fan-out under set -euo pipefail with python3 absent: the failure is LOGGED and returned (not a silent abort of the deploy script), and curl is never called"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9799-6 fan-out under errexit with python3 absent (rc=$FO99_E_RC curl_bytes=$(wc -c < "$FO99_E/curl") log=$(cut -c1-90 "$FO99_E/log" | head -1)) — the signing failure aborted before the FANOUT line or a request was forwarded"
fi

# #9294 PR-1: the rotation renders an `or` of two payload-hmac-sha256 matches under trigger-rule, so a reader
# of `.["trigger-rule"].match.secret` returns null on those hosts and fan-out refuses to forward. fan_out_to_peers
# must sign with the FIRST secret under the deploy-peer rule (the signers' current secret; the rotation puts the
# next secret second) and never with a later one, a decoy hook's, or an empty one.
FO94_OK=1; FO94_MSG=""; FO94_N=0
for _shape in or2 or3 orval nested; do
  fo99_run "fixture-fanout-secret" "deploy fixture" real "" "$_shape" "fixture-next-secret-xyz"
  FO94_N=$((FO94_N + 1))
  _got="$(sed -n 's/^header = "X-Signature-256: sha256=\(.*\)"$/\1/p' "$FO99/run/curl.stdin")"
  _want="$(fo99_oracle "fixture-fanout-secret" "$FO99/run/payload")"
  _other="$(fo99_oracle "fixture-next-secret-xyz" "$FO99/run/payload")"
  if [[ ! "$_got" =~ ^[0-9a-f]{64}$ || "$_got" != "$_want" || "$_got" == "$_other" \
        || "$(cat "$FO99/run/rc")" != "0" || "$(wc -l < "$FO99/run/curl.n")" -ne 1 ]]; then
    FO94_OK=0; FO94_MSG+=" [$_shape rc=$(cat "$FO99/run/rc") curl_calls=$(wc -l < "$FO99/run/curl.n") sig=${_got:0:12}]"
  fi
done
TOTAL=$((TOTAL + 1))
if [[ "$FO94_OK" -eq 1 && "$FO94_N" -eq 4 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-9294-1 fan-out under an \`or\` of two or three matches, behind a non-HMAC matcher that carries a secret, and nested under an \`and\`, signs with the FIRST HMAC match's secret (byte-identical to the independent oracle, different from the second secret's signature) and forwards once, ignoring a decoy hook's secret and any secret outside the trigger-rule"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9294-1 fan-out under an \`or\` trigger-rule (cases run: ${FO94_N}, want 4):$FO94_MSG"
fi

FO94_REFUSE_OK=1; FO94_REFUSE_MSG=""; FO94_REFUSE_N=0
for _case in "or-first-empty||or2|fixture-next-secret-xyz" "or-first-null|x|ornull|fixture-next-secret-xyz" "or-first-keyless|x|orkeyless|fixture-next-secret-xyz" "or-first-non-string|x|ornum|fixture-next-secret-xyz" "or-no-hmac-match|x|nosecret|" "no-deploy-peer-rule|x|nopeer|"; do
  FO94_REFUSE_N=$((FO94_REFUSE_N + 1))
  IFS='|' read -r _label _sec _shape _sec2 <<< "$_case"
  fo99_run "$_sec" "deploy fixture" real "" "$_shape" "$_sec2"
  if [[ "$(cat "$FO99/run/rc")" != "1" || -s "$FO99/run/curl.n" || -s "$FO99/run/curl.stdin" ]] \
     || ! /usr/bin/grep -qF -- "FANOUT: webhook secret unavailable" "$FO99/run/log"; then
    FO94_REFUSE_OK=0; FO94_REFUSE_MSG+=" [$_label rc=$(cat "$FO99/run/rc") curl_calls=$(wc -l < "$FO99/run/curl.n") log=$(cut -c1-80 "$FO99/run/log" | head -1)]"
  fi
done
TOTAL=$((TOTAL + 1))
if [[ "$FO94_REFUSE_OK" -eq 1 && "$FO94_REFUSE_N" -eq 6 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-9294-2 fan-out fails closed under the \`or\` shapes: an empty, null, absent or non-string first HMAC secret (the second is NOT used as a fallback), no HMAC match under the rule, and no deploy-peer rule each return 1, log FANOUT and never call curl"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9294-2 fan-out did not fail closed under the \`or\` shapes (cases run: ${FO94_REFUSE_N}, want 6):$FO94_REFUSE_MSG"
fi

# Source census, comment-stripped and scoped to the function body: the single-match-only path is gone and the
# first-secret selection is what reads the rule.
FO94_BODY="$(/usr/bin/grep -vE '^[[:space:]]*#' "$FO99/fn.sh" || true)"
TOTAL=$((TOTAL + 1))
if ! /usr/bin/grep -qE 'match\.secret' <<<"$FO94_BODY" \
   && [[ "$(printf '%s\n' "$FO94_BODY" | /usr/bin/grep -cE 'select\(\.id=="deploy-peer"\) \| \.\["trigger-rule"\] \| \.\. \| objects \| select\(\.type=="payload-hmac-sha256"\)\] \| first \| \.secret \| select\(type=="string"\)' || true)" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-9294-3 fan_out_to_peers reads the secret of the first payload-hmac-sha256 match under the deploy-peer trigger-rule (one comment-stripped site) and no longer reads a bare .match.secret"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9294-3 fan_out_to_peers still reads the single-match path or its first-HMAC-match selection is not the single scoped expression in the function body"
fi
unset FO94_OK FO94_MSG FO94_N FO94_REFUSE_OK FO94_REFUSE_MSG FO94_REFUSE_N FO94_BODY _shape _other _sec2
rm -rf "$FO99"; unset FO99 FO99_E FO99_E_RC FO99_ARGV_N FO99_REFUSE_N _s _c _got _want _case _label _sec _mode _logmsg FO99_SECRETS FO99_CMDS FO99_LONG FO99_RAN FO99_BAD FO99_BADMSG FO99_ARGV_OK FO99_ARGV_MSG \
  FO99_REFUSE_OK FO99_REFUSE_MSG FO99_SNIP_N; unset -f fo99_run fo99_oracle

# ---------------------------------------------------------------------------------------------------------------------
# #12167 PR-E -- the session relay (:8443) is PUBLISHED on the host's private IP and bound 0.0.0.0 INSIDE the bridge netns.
# The app container runs on the default docker bridge and publishes only 80/3000/443. The relay used to be handed the HOST's
# 10.0.1.x as SOLEUR_PROXY_BIND, an address that does not exist in a bridge netns (listen EADDRNOTAVAIL) and the port was never
# published. Prod now carries `-p "${RELAY_PUBLISH_BIND:-127.0.0.1}:8443:8443"` (an empty PROXY_BIND is a loopback publish: unreachable by
# peers, fail-closed, argv stays unconditional for the closed-world tuple gate), `-e SOLEUR_PROXY_BIND=0.0.0.0` and
# `-e SOLEUR_PROXY_PORT=8443`; the canary publishes no 8443 and carries a literal empty SOLEUR_PROXY_BIND (no_bind, so no
# blue/green collision). resolve_proxy_bind is anchored on `inet 10.0.1.x/`. After the prod swap a bounded best-effort peer
# probe prints `relay_peer_probe peer=<ip> result=ok|refused|timeout|tls|denied` and never fails the deploy.
# Rows: PE-1/2 argv (private IP, loopback fallback), PE-3 resolver table + mutant, PE-4 canary removed before prod starts,
# PE-5..9 probe flow, PE-10 JS outcomes against local TLS fixtures, PE-11 static pins.
echo ""
echo "--- #12167 PR-E: relay publish, anchored resolver, peer probe ---"

PE_DIR="$(mktemp -d)"
assert_fixture_dir "$PE_DIR"
PE_IP_LO='1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever'
PE_IP_REAL='2: enp7s0    inet 10.0.1.20/32 brd 10.0.1.20 scope global dynamic enp7s0\       valid_lft 86000sec preferred_lft 86000sec'
PE_IP_DECOY='3: br9    inet 210.0.1.5/24 brd 210.0.1.255 scope global br9\       valid_lft forever preferred_lft forever'
PE_ROSTER_BODY='KEY=value
DOPPLER_PROJECT=soleur
DOPPLER_CONFIG=prd
DOPPLER_ENVIRONMENT=prd
GITHUB_APP_ID=4242
GITHUB_APP_PRIVATE_KEY=mock-prd-app-key'
printf '%s\nSOLEUR_HOST_ROSTER={"web-1":"10.0.1.20","web-2":"10.0.1.21"}\n' "$PE_ROSTER_BODY" > "$PE_DIR/roster2.env"
printf '%s\nSOLEUR_HOST_ROSTER={"web-1":"10.0.1.20","web-2":"10.0.1.21","web-3":"10.0.1.22"}\n' "$PE_ROSTER_BODY" > "$PE_DIR/roster3.env"
printf '%s\nSOLEUR_HOST_ROSTER={"web-1":"10.0.1.20"}\n' "$PE_ROSTER_BODY" > "$PE_DIR/rosterself.env"
printf '%s\nSOLEUR_HOST_ROSTER={"web-1":"10.0.1.20","web-2":"10.0.1.21; touch /tmp/pwned","web-3":"evil.example","web-4":"10.0.1.21","web-5":"10.0.1.21","web-6":"10.0.1.20"}\n' "$PE_ROSTER_BODY" > "$PE_DIR/rostergarbage.env"
printf '%s\n' "$PE_ROSTER_BODY" > "$PE_DIR/noroster.env"

# pe_deploy <label> [VAR=value ...]: one apparmor-trace deploy; leaves $PE_DIR/<label>.{out,log,seq,exec} and PE_RC.
# The probe's own `docker exec` is answered by the mock (MOCK_RELAY_PROBE_OUT / _RC) and recorded in MOCK_RELAY_SEQ_LOG.
pe_deploy() {
  local label="$1"; shift
  PE_RC=0
  : > "$PE_DIR/$label.log"; : > "$PE_DIR/$label.seq"; : > "$PE_DIR/$label.exec"
  PE_OUT="$(
    export MOCK_DOCKER_MODE=apparmor-trace MOCK_LOGGER_CAPTURE_FILE="$PE_DIR/$label.log" MOCK_RELAY_SEQ_LOG="$PE_DIR/$label.seq" \
           MOCK_RELAY_PROBE_LOG="$PE_DIR/$label.exec" CI_DEPLOY_STATE="$PE_DIR/$label.state"
    local kv
    for kv in "$@"; do export "$kv"; done
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  )" || PE_RC=$?
  printf '%s\n' "$PE_OUT" > "$PE_DIR/$label.out"
}
pe_line() { # <label> <name soleur-web-platform | soleur-web-platform-canary>: the docker run args line of that container
  /usr/bin/grep '^DOCKER_RUN_ARGS:' "$PE_DIR/$1.out" | /usr/bin/grep -F -- "--name $2 " | head -n 1
}
pe_probe_lines() { /usr/bin/grep -F 'relay_peer_probe' "$PE_DIR/$1.log" || true; }
pe_row() { # <id> <ok 0|1> <pass text> <fail detail>
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == 1 ]]; then PASS=$((PASS + 1)); echo "  PASS: $1 $3"; else FAIL=$((FAIL + 1)); echo "  FAIL: $1 $3 -- $4"; fi
}

# PE-1: a private IP resolves from `ip` (a 210.0.1.5 interface listed BEFORE it must not win) and is the PUBLISH address; the container
# binds 0.0.0.0; the canary publishes no 8443 and carries a literal empty bind. #9137 (CTO T2): the same resolved address is also the
# exec-forward publish address (:8445) and the prod container's SOLEUR_HOST_PRIVATE_IP; the canary carries it EMPTY.
pe_deploy pe1 MOCK_SYSCTL_OUT=1 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_DECOY"$'\n'"$PE_IP_REAL"
PE_PROD="$(pe_line pe1 soleur-web-platform)"; PE_CAN="$(pe_line pe1 soleur-web-platform-canary)"
PE_OK=1
[[ "$PE_RC" -eq 0 ]] || PE_OK=0
[[ "$PE_PROD" == *" -p 10.0.1.20:8443:8443 "* ]] || PE_OK=0
[[ "$PE_PROD" == *" -p 10.0.1.20:8445:8445 "* ]] || PE_OK=0
[[ "$PE_PROD" == *" -e SOLEUR_PROXY_BIND=0.0.0.0 "* ]] || PE_OK=0
[[ "$PE_PROD" == *" -e SOLEUR_PROXY_PORT=8443 "* ]] || PE_OK=0
[[ "$PE_PROD" == *" -e SOLEUR_HOST_PRIVATE_IP=10.0.1.20 "* ]] || PE_OK=0
[[ "$PE_PROD" != *"10.0.1.5"* && "$PE_PROD" != *"-e SOLEUR_PROXY_BIND=10."* && "$PE_PROD" != *"-e SOLEUR_HOST_PRIVATE_IP=10.0.1.5"* ]] || PE_OK=0
[[ -n "$PE_CAN" && "$PE_CAN" != *8443* && "$PE_CAN" != *8445* && "$PE_CAN" == *" -e SOLEUR_PROXY_BIND= -e "* && "$PE_CAN" == *" -e SOLEUR_HOST_PRIVATE_IP= -e "* && "$PE_CAN" != *"SOLEUR_PROXY_PORT"* ]] || PE_OK=0
pe_row "PE-1" "$PE_OK" "prod publishes 10.0.1.20:8443:8443 and :8445:8445 (the real address, not the 210.0.1.5 decoy listed first), binds 0.0.0.0, SOLEUR_PROXY_PORT=8443, SOLEUR_HOST_PRIVATE_IP=10.0.1.20; canary: no 8443/8445, literal empty SOLEUR_PROXY_BIND and SOLEUR_HOST_PRIVATE_IP" \
  "rc=$PE_RC prod=[$(printf '%s' "$PE_PROD" | cut -c1-600)] canary=[$(printf '%s' "$PE_CAN" | cut -c1-300)]"

# PE-2: no 10.0.1.x on the host (or an empty PROXY_BIND) -> a LOOPBACK publish (unreachable by peers, fail-closed), same argv shape.
pe_deploy pe2 MOCK_SYSCTL_OUT=1 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_DECOY"
PE_PROD="$(pe_line pe2 soleur-web-platform)"
PE_OK=1
[[ "$PE_RC" -eq 0 ]] || PE_OK=0
[[ "$PE_PROD" == *" -p 127.0.0.1:8443:8443 "* && "$PE_PROD" == *" -e SOLEUR_PROXY_BIND=0.0.0.0 "* ]] || PE_OK=0
[[ "$PE_PROD" != *"-p 0.0.0.0:8443"* && "$PE_PROD" != *"-p :8443"* && "$PE_PROD" != *"-p 8443"* ]] || PE_OK=0
# #9137: the 8445 publish degrades identically, and an unresolved PROXY_BIND leaves SOLEUR_HOST_PRIVATE_IP empty —
# a pinned call on that host refuses (forwarding fails closed), the T3-accepted shape.
[[ "$PE_PROD" == *" -p 127.0.0.1:8445:8445 "* && "$PE_PROD" == *" -e SOLEUR_HOST_PRIVATE_IP= -e "* ]] || PE_OK=0
[[ "$PE_PROD" != *"-p 0.0.0.0:8445"* && "$PE_PROD" != *"-p :8445"* && "$PE_PROD" != *"-p 8445"* ]] || PE_OK=0
pe_row "PE-2" "$PE_OK" "no private address (only a 210.0.1.5 decoy) -> prod publishes 127.0.0.1:8443:8443 and :8445:8445, never 0.0.0.0 or an unqualified port, and SOLEUR_HOST_PRIVATE_IP stays empty" \
  "rc=$PE_RC prod=[$(printf '%s' "$PE_PROD" | cut -c1-600)]"

# PE-3: resolve_proxy_bind itself, executed from the real script text against a stubbed `ip`. The anchored `inet 10.0.1.x/` match is
# compared with the OLD unanchored grep as a mutant: it must disagree on the 210.0.1.5-first input, so the row is not vacuous.
awk '/^resolve_proxy_bind\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT" > "$PE_DIR/resolver.sh"
pe_resolve() { # <resolver file> <ip output>: prints the resolved address (empty when none) and the rc
  local f="$1" out="$2"
  ( ip() { printf '%s\n' "$PE_IP_FIXTURE"; }; PE_IP_FIXTURE="$out"; unset SOLEUR_PROXY_BIND_OVERRIDE
    # shellcheck disable=SC1090
    source "$f"; r="$(resolve_proxy_bind)" && rc=0 || rc=$?; printf '%s|%s' "$r" "$rc" )
}
# the OLD resolver, rebuilt from the real function by swapping the extraction line (a MUTANT of the new text)
awk '{ if ($0 ~ /ip=\$\(ip -4 -o addr show/) print "  ip=$(ip -4 -o addr show 2>/dev/null | grep -oE '"'"'10\\.0\\.1\\.[0-9]+'"'"' | head -1 || true)"; else print }' "$PE_DIR/resolver.sh" > "$PE_DIR/resolver-old.sh"
PE_OK=1; PE_MSG=""
declare -a PE_CASES=(
  "$PE_IP_LO"$'\n'"$PE_IP_REAL|10.0.1.20|0"
  "$PE_IP_LO"$'\n'"$PE_IP_DECOY"$'\n'"$PE_IP_REAL|10.0.1.20|0"
  "$PE_IP_DECOY|NONE|1"
  "3: br9    inet 110.0.1.7/24 scope global br9|NONE|1"
  "4: eth1    inet 10.0.1.9/24 scope global eth1"$'\n'"$PE_IP_REAL|10.0.1.9|0"
  "$PE_IP_LO|NONE|1"
)
for PE_C in "${PE_CASES[@]}"; do
  PE_IN="${PE_C%|*|*}"; PE_REST="${PE_C#"$PE_IN"|}"; PE_WANT="${PE_REST%|*}"; PE_WANTRC="${PE_REST##*|}"
  [[ "$PE_WANT" == NONE ]] && PE_WANT=""
  PE_GOT="$(pe_resolve "$PE_DIR/resolver.sh" "$PE_IN")"
  [[ "$PE_GOT" == "${PE_WANT}|${PE_WANTRC}" ]] || { PE_OK=0; PE_MSG+=" [got '$PE_GOT' want '${PE_WANT}|${PE_WANTRC}' for: $(printf '%s' "$PE_IN" | head -c 60)]"; }
done
# the override still wins, verbatim
PE_GOT="$( ( SOLEUR_PROXY_BIND_OVERRIDE=10.9.9.9; source "$PE_DIR/resolver.sh"; resolve_proxy_bind ) )"
[[ "$PE_GOT" == "10.9.9.9" ]] || { PE_OK=0; PE_MSG+=" [override lost: '$PE_GOT']"; }
# the mutant (old unanchored grep) must resolve the decoy-first input to the SUBSTRING 10.0.1.5
PE_MUT="$(pe_resolve "$PE_DIR/resolver-old.sh" "$PE_IP_LO"$'\n'"$PE_IP_DECOY"$'\n'"$PE_IP_REAL")"
[[ "$PE_MUT" == "10.0.1.5|0" ]] || { PE_OK=0; PE_MSG+=" [mutant (unanchored grep) did not resolve 10.0.1.5 from 210.0.1.5: '$PE_MUT' -- the row cannot tell the two apart]"; }
pe_row "PE-3" "$PE_OK" "resolve_proxy_bind: anchored on 'inet 10.0.1.x/' (210.0.1.5 and 110.0.1.7 never resolve, a decoy listed first loses to the real address, override verbatim); the old unanchored grep resolves 10.0.1.5 from 210.0.1.5" "$PE_MSG"

# PE-4: the canary is stopped and removed BEFORE the prod container starts (no blue/green :8443 collision, and the prod publish never races a canary).
pe_deploy pe4 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL"
PE_RUN_CAN="$(/usr/bin/grep -n '^run soleur-web-platform-canary$' "$PE_DIR/pe4.seq" | head -n 1 | cut -d: -f1 || true)"
PE_RM_CAN="$(awk -v a="${PE_RUN_CAN:-0}" 'NR > a && $0 == "rm soleur-web-platform-canary" { print NR; exit }' "$PE_DIR/pe4.seq")"
PE_RUN_PROD="$(/usr/bin/grep -n '^run soleur-web-platform$' "$PE_DIR/pe4.seq" | head -n 1 | cut -d: -f1 || true)"
PE_OK=1
[[ -n "$PE_RM_CAN" && -n "$PE_RUN_PROD" && -n "$PE_RUN_CAN" ]] || PE_OK=0
[[ "$PE_OK" -eq 1 && "$PE_RUN_CAN" -lt "$PE_RM_CAN" && "$PE_RM_CAN" -lt "$PE_RUN_PROD" ]] || PE_OK=0
pe_row "PE-4" "$PE_OK" "docker run canary < docker rm canary < docker run prod (the canary is gone before the prod publish)" "seq=[$(tr '\n' ',' < "$PE_DIR/pe4.seq")]"

# PE-5: the probe -- one `docker exec` per OTHER roster peer, after the prod run, a closed-grammar journal line, argv free of the cert.
pe_deploy pe5 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_GAK_PRD_BODY="$PE_DIR/roster3.env" MOCK_RELAY_PROBE_OUT=ok
PE_OK=1
[[ "$PE_RC" -eq 0 ]] || PE_OK=0
[[ "$(jq -r '.reason' "$PE_DIR/pe5.state" 2>/dev/null)" == "ok" ]] || PE_OK=0
PE_PL="$(pe_probe_lines pe5)"
[[ "$(wc -l <<<"$PE_PL")" -eq 2 ]] || PE_OK=0
/usr/bin/grep -qxF -- '-t ci-deploy relay_peer_probe peer=10.0.1.21 result=ok' <<<"$PE_PL" || PE_OK=0
/usr/bin/grep -qxF -- '-t ci-deploy relay_peer_probe peer=10.0.1.22 result=ok' <<<"$PE_PL" || PE_OK=0
/usr/bin/grep -qF -- 'peer=10.0.1.20' <<<"$PE_PL" && PE_OK=0
[[ "$(wc -l < "$PE_DIR/pe5.exec")" -eq 2 ]] || PE_OK=0
/usr/bin/grep -qE '^exec -e RELAY_PROBE_PEER=10\.0\.1\.21 -e RELAY_PROBE_PORT=8443 soleur-web-platform node -e ' "$PE_DIR/pe5.exec" || PE_OK=0
/usr/bin/grep -qE -- '-----BEGIN|-e PROXY_TLS|--env-file' "$PE_DIR/pe5.exec" && PE_OK=0
PE_RUNP="$(/usr/bin/grep -n '^run soleur-web-platform$' "$PE_DIR/pe5.seq" | head -n 1 | cut -d: -f1 || true)"
PE_EXE1="$(/usr/bin/grep -n '^probe ' "$PE_DIR/pe5.seq" | head -n 1 | cut -d: -f1 || true)"
[[ -n "$PE_RUNP" && -n "$PE_EXE1" && "$PE_RUNP" -lt "$PE_EXE1" ]] || PE_OK=0
pe_row "PE-5" "$PE_OK" "two-peer roster minus self: one bounded docker exec per peer AFTER the prod run, journal 'relay_peer_probe peer=<ip> result=ok', no cert/key text on any argv, deploy ok" \
  "rc=$PE_RC lines=[$(pe_probe_lines pe5 | tr '\n' ';')] exec=[$(cut -c1-160 "$PE_DIR/pe5.exec" | tr '\n' ';')] seq=[$(tr '\n' ',' < "$PE_DIR/pe5.seq")]"

# PE-6: the result is a CLOSED grammar: each of the five tokens passes through as itself; anything else (output noise, injection, a
# non-zero rc) is a `skipped=exec_failed` line that carries none of the output, and the deploy still succeeds.
PE_OK=1; PE_MSG=""
for PE_T in ok refused timeout tls denied; do
  pe_deploy pe6 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_GAK_PRD_BODY="$PE_DIR/roster2.env" MOCK_RELAY_PROBE_OUT="$PE_T"
  [[ "$(pe_probe_lines pe6)" == "-t ci-deploy relay_peer_probe peer=10.0.1.21 result=$PE_T" && "$PE_RC" -eq 0 ]] || { PE_OK=0; PE_MSG+=" [$PE_T -> $(pe_probe_lines pe6 | tr '\n' ';') rc=$PE_RC]"; }
done
for PE_T in 'ok extra' 'OK' 'result=denied' $'ok\nrefused' '$(id)' 'BEGIN CERTIFICATE' ''; do
  pe_deploy pe6 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_GAK_PRD_BODY="$PE_DIR/roster2.env" MOCK_RELAY_PROBE_OUT="$PE_T"
  [[ "$(pe_probe_lines pe6)" == "-t ci-deploy relay_peer_probe peer=10.0.1.21 skipped=exec_failed" && "$PE_RC" -eq 0 ]] || { PE_OK=0; PE_MSG+=" [noise '$(printf '%s' "$PE_T" | head -c 20)' -> $(pe_probe_lines pe6 | tr '\n' ';') rc=$PE_RC]"; }
done
pe_deploy pe6 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_GAK_PRD_BODY="$PE_DIR/roster2.env" MOCK_RELAY_PROBE_OUT=denied MOCK_RELAY_PROBE_RC=1
[[ "$(pe_probe_lines pe6)" == "-t ci-deploy relay_peer_probe peer=10.0.1.21 skipped=exec_failed" && "$PE_RC" -eq 0 ]] || { PE_OK=0; PE_MSG+=" [rc 1 with a token -> $(pe_probe_lines pe6 | tr '\n' ';') rc=$PE_RC]"; }
pe_deploy pe6 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_GAK_PRD_BODY="$PE_DIR/roster2.env" MOCK_RELAY_PROBE_OUT=ok MOCK_RELAY_PROBE_RC=124
[[ "$(pe_probe_lines pe6)" == "-t ci-deploy relay_peer_probe peer=10.0.1.21 skipped=exec_failed" && "$PE_RC" -eq 0 ]] || { PE_OK=0; PE_MSG+=" [timeout(124) -> $(pe_probe_lines pe6 | tr '\n' ';') rc=$PE_RC]"; }
[[ "$(jq -r '.reason' "$PE_DIR/pe6.state" 2>/dev/null)" == "ok" ]] || { PE_OK=0; PE_MSG+=" [state reason after a failed probe is not ok]"; }
pe_row "PE-6" "$PE_OK" "closed grammar: the five result tokens pass as themselves; noise/injection/non-zero rc/timeout -> 'skipped=exec_failed' with none of the output; the deploy state stays ok" "$PE_MSG"

# PE-7: skips are named, never silent, and run no exec: no private bind, no roster, only self, and non-IP / injected roster values are never dialled.
PE_OK=1; PE_MSG=""
pe_deploy pe7a MOCK_IP_ADDR_OUT="$PE_IP_LO" MOCK_GAK_PRD_BODY="$PE_DIR/roster2.env" MOCK_RELAY_PROBE_OUT=ok
[[ "$(pe_probe_lines pe7a)" == "-t ci-deploy relay_peer_probe skipped=no_bind" && ! -s "$PE_DIR/pe7a.exec" && "$PE_RC" -eq 0 ]] || { PE_OK=0; PE_MSG+=" [no_bind: $(pe_probe_lines pe7a | tr '\n' ';')]"; }
pe_deploy pe7b MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_RELAY_PROBE_OUT=ok
[[ "$(pe_probe_lines pe7b)" == "-t ci-deploy relay_peer_probe skipped=no_roster" && ! -s "$PE_DIR/pe7b.exec" && "$PE_RC" -eq 0 ]] || { PE_OK=0; PE_MSG+=" [no_roster: $(pe_probe_lines pe7b | tr '\n' ';')]"; }
pe_deploy pe7c MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_GAK_PRD_BODY="$PE_DIR/rosterself.env" MOCK_RELAY_PROBE_OUT=ok
[[ "$(pe_probe_lines pe7c)" == "-t ci-deploy relay_peer_probe skipped=no_peers" && ! -s "$PE_DIR/pe7c.exec" && "$PE_RC" -eq 0 ]] || { PE_OK=0; PE_MSG+=" [no_peers: $(pe_probe_lines pe7c | tr '\n' ';')]"; }
pe_deploy pe7d MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_GAK_PRD_BODY="$PE_DIR/rostergarbage.env" MOCK_RELAY_PROBE_OUT=ok
[[ "$(pe_probe_lines pe7d)" == "-t ci-deploy relay_peer_probe peer=10.0.1.21 result=ok" && "$(wc -l < "$PE_DIR/pe7d.exec")" -eq 1 && "$PE_RC" -eq 0 ]] \
  && ! /usr/bin/grep -qE 'evil|touch|pwned' "$PE_DIR/pe7d.exec" "$PE_DIR/pe7d.log" || { PE_OK=0; PE_MSG+=" [garbage roster values: $(pe_probe_lines pe7d | tr '\n' ';') exec=$(wc -l < "$PE_DIR/pe7d.exec")]"; }
pe_row "PE-7" "$PE_OK" "skips are named (no_bind / no_roster / no_peers) with no exec; a roster value that is not a 10.0.1.x address is never dialled or logged, and a duplicate peer is dialled once" "$PE_MSG"

# PE-8: the probe never runs when the deploy did not reach the prod swap (canary failed), and never changes the exit code of one that did.
pe_deploy pe8 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_GAK_PRD_BODY="$PE_DIR/roster2.env" MOCK_RELAY_PROBE_OUT=ok MOCK_DOCKER_MODE=trace MOCK_DOCKER_RUN_FAIL_CANARY=1
PE_OK=1
[[ "$PE_RC" -ne 0 && -z "$(pe_probe_lines pe8)" && ! -s "$PE_DIR/pe8.exec" ]] || PE_OK=0
pe_deploy pe8 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_GAK_PRD_BODY="$PE_DIR/roster2.env" MOCK_RELAY_PROBE_OUT=ok MOCK_DOCKER_MODE=trace MOCK_DOCKER_RUN_FAIL_PROD=1
[[ "$PE_RC" -ne 0 && -z "$(pe_probe_lines pe8)" && ! -s "$PE_DIR/pe8.exec" ]] || PE_OK=0
pe_row "PE-8" "$PE_OK" "a failed canary or a failed prod start runs no peer probe (it only follows a successful prod swap)" "rc=$PE_RC lines=[$(pe_probe_lines pe8 | tr '\n' ';')]"

# PE-9: static pins on the probe -- bounded by `timeout`, best-effort (`|| true` at the call site), the call sits after the prod swap and before
# the success line, and the journal text is the closed grammar (no output interpolation beyond the validated peer and the enum result).
PE_BODY="$(awk '/^relay_peer_probe\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT")"
PE_OK=1; PE_MSG=""
[[ -n "$PE_BODY" ]] || { PE_OK=0; PE_MSG+=" [relay_peer_probe not found]"; }
/usr/bin/grep -qE 'timeout [0-9]+ docker exec ' <<<"$PE_BODY" || { PE_OK=0; PE_MSG+=" [docker exec not bounded by timeout]"; }
PE_CALL="$(/usr/bin/grep -nE '^[[:space:]]+relay_peer_probe \|\| true$' "$DEPLOY_SCRIPT" | head -n 1 | cut -d: -f1 || true)"
PE_SWAP="$(/usr/bin/grep -nF -- '--name soleur-web-platform \' "$DEPLOY_SCRIPT" | head -n 1 | cut -d: -f1 || true)"
PE_DONE="$(/usr/bin/grep -nF -- 'echo "Deploy succeeded"' "$DEPLOY_SCRIPT" | head -n 1 | cut -d: -f1 || true)"
[[ -n "$PE_CALL" && -n "$PE_SWAP" && -n "$PE_DONE" && "$PE_SWAP" -lt "$PE_CALL" && "$PE_CALL" -lt "$PE_DONE" ]] || { PE_OK=0; PE_MSG+=" [call order swap=$PE_SWAP call=$PE_CALL done=$PE_DONE]"; }
PE_LOGS="$(printf '%s\n' "$PE_BODY" | /usr/bin/grep -oE 'logger -t "\$LOG_TAG" "[^"]*"' | sort -u || true)"
[[ -n "$PE_LOGS" && "$(printf '%s\n' "$PE_LOGS" | /usr/bin/grep -c 'relay_peer_probe' || true)" -eq "$(printf '%s\n' "$PE_LOGS" | /usr/bin/grep -c . || true)" ]] || { PE_OK=0; PE_MSG+=" [a logger line outside the relay_peer_probe grammar]"; }
! /usr/bin/grep -qE '\$out|\$\(' <<<"$PE_LOGS" || { PE_OK=0; PE_MSG+=" [a log line interpolates probe output]"; }
pe_row "PE-9" "$PE_OK" "relay_peer_probe is timeout-bounded, called best-effort after the prod swap and before 'Deploy succeeded', and every journal line is in the closed relay_peer_probe grammar" "$PE_MSG"

# PE-10: the probe's node script, extracted from the real ci-deploy.sh, against local TLS fixtures. One row, seven outcomes, each a
# DIFFERENT mapping (so a script that always prints one token fails): ok, denied (a close frame right after the 101), refused (a
# non-101 answer, a closed port), tls (an untrusted cert, no pinned cert at all) and timeout (a peer that accepts and never speaks TLS).
awk "/^readonly RELAY_PROBE_JS='\$/{f=1;next} f&&/^'\$/{exit} f{print}" "$DEPLOY_SCRIPT" > "$PE_DIR/probe.js"
PE_OK=1; PE_MSG=""
if ! command -v node >/dev/null 2>&1 || ! command -v openssl >/dev/null 2>&1 || [[ ! -s "$PE_DIR/probe.js" ]]; then
  PE_OK=0; PE_MSG=" [node/openssl missing or the script was not extracted: $(wc -c < "$PE_DIR/probe.js") bytes]"
else
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=pe10" -addext "subjectAltName=IP:127.0.0.1" -keyout "$PE_DIR/k.pem" -out "$PE_DIR/c.pem" -days 2 >/dev/null 2>&1 || PE_OK=0
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=pe10other" -addext "subjectAltName=IP:127.0.0.1" -keyout "$PE_DIR/k2.pem" -out "$PE_DIR/c2.pem" -days 2 >/dev/null 2>&1 || PE_OK=0
  cat > "$PE_DIR/srv.js" <<'SRVEOF'
const https = require("https"), fs = require("fs"), net = require("net");
const dir = process.argv[2], mode = process.argv[3], port = Number(process.argv[4]);
if (mode === "blackhole") {
  net.createServer(() => {}).listen(port, "127.0.0.1");
} else {
  const s = https.createServer({ key: fs.readFileSync(dir + "/k.pem"), cert: fs.readFileSync(dir + "/c.pem") }, (q, r) => { r.writeHead(404); r.end(); });
  s.on("upgrade", (q, sk) => {
    if (mode === "nonws") { sk.end("HTTP/1.1 400 Bad Request\r\n\r\n"); return; }
    sk.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: x\r\n\r\n");
    if (mode === "deny") { sk.write(Buffer.from([0x88, 0x02, 0x0f, 0xae])); sk.end(); }
  });
  s.listen(port, "127.0.0.1");
}
SRVEOF
  PE_PORT_BASE=$((20000 + RANDOM % 20000))
  PE_PIDS=()
  for PE_M in ok:0 deny:1 nonws:2 blackhole:3; do
    node "$PE_DIR/srv.js" "$PE_DIR" "${PE_M%%:*}" "$((PE_PORT_BASE + ${PE_M##*:}))" >/dev/null 2>&1 &
    PE_PIDS+=("$!")
  done
  for PE_W in $(seq 1 50); do
    PE_UP=0
    for PE_N in 0 1 2 3; do (exec 3<>"/dev/tcp/127.0.0.1/$((PE_PORT_BASE + PE_N))") 2>/dev/null && PE_UP=$((PE_UP + 1)); done
    [[ "$PE_UP" -eq 4 ]] && break
    sleep 0.1
  done
  pe_js() { # <port> <pinned cert pem>
    RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$1" PROXY_TLS_CERT="$2" RELAY_PROBE_TIMEOUT_MS=1500 timeout 20 node -e "$(cat "$PE_DIR/probe.js")" 2>/dev/null
  }
  PE_CA="$(cat "$PE_DIR/c.pem")"; PE_CA2="$(cat "$PE_DIR/c2.pem")"
  # Doppler's docker env format collapses a multi-line PEM to ONE line with literal backslash-n (measured 2026-11-06; same defect as
  # #12220 in the app). The probe reads that exact form from the container env, so it must expand it before pinning.
  PE_CA_COLLAPSED="${PE_CA//$'\n'/\\n}"; PE_CA_COLLAPSED_CRLF="${PE_CA//$'\n'/\\r\\n}"
  for PE_X in "ok|$PE_PORT_BASE|$PE_CA" "ok|$PE_PORT_BASE|$PE_CA_COLLAPSED" "ok|$PE_PORT_BASE|$PE_CA_COLLAPSED_CRLF" "tls|$PE_PORT_BASE|${PE_CA2//$'\n'/\\n}" "denied|$((PE_PORT_BASE + 1))|$PE_CA" "refused|$((PE_PORT_BASE + 2))|$PE_CA" "refused|$((PE_PORT_BASE + 9))|$PE_CA" \
              "tls|$PE_PORT_BASE|$PE_CA2" "tls|$PE_PORT_BASE|" "timeout|$((PE_PORT_BASE + 3))|$PE_CA"; do
    PE_WANT="${PE_X%%|*}"; PE_REST="${PE_X#*|}"; PE_P="${PE_REST%%|*}"; PE_PEM="${PE_REST#*|}"
    PE_GOT="$(pe_js "$PE_P" "$PE_PEM")"
    [[ "$PE_GOT" == "$PE_WANT" ]] || { PE_OK=0; PE_MSG+=" [want $PE_WANT got '$PE_GOT' (port +$((PE_P - PE_PORT_BASE)))]"; }
  done
  kill "${PE_PIDS[@]}" 2>/dev/null || true
  wait "${PE_PIDS[@]}" 2>/dev/null || true
fi
pe_row "PE-10" "$PE_OK" "the in-container node probe maps a peer to ok / denied / refused (non-101, closed port) / tls (untrusted cert, no pinned cert) / timeout against local TLS fixtures; a pinned cert in the collapsed one-line env form (literal backslash-n, LF or CRLF) still pins (ok) and a collapsed untrusted cert is still tls" "$PE_MSG"

# PE-11: the publish and bind lines in the script text itself (comment-stripped), beside the closed-world gate that parses them.
PE_SRC="$(/usr/bin/grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" || true)"
PE_OK=1; PE_MSG=""
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -cF -- '-p "${RELAY_PUBLISH_BIND:-127.0.0.1}:8443:8443"')" -eq 1 ]] || { PE_OK=0; PE_MSG+=" [prod publish line count != 1]"; }
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -cE -- '-p [^ ]*8443')" -eq 1 ]] || { PE_OK=0; PE_MSG+=" [an other 8443 publish exists]"; }
# #9137: the exec-forward publish mirrors the relay publish exactly (one line, the same RELAY_PUBLISH_BIND fallback).
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -cF -- '-p "${RELAY_PUBLISH_BIND:-127.0.0.1}:8445:8445"')" -eq 1 ]] || { PE_OK=0; PE_MSG+=" [prod 8445 publish line count != 1]"; }
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -cE -- '-p [^ ]*8445')" -eq 1 ]] || { PE_OK=0; PE_MSG+=" [an other 8445 publish exists]"; }
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -cF -- '-e SOLEUR_PROXY_BIND=0.0.0.0 \')" -eq 1 ]] || { PE_OK=0; PE_MSG+=" [prod bind line count != 1]"; }
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -cE -- '-e SOLEUR_PROXY_BIND= \\$')" -eq 1 ]] || { PE_OK=0; PE_MSG+=" [canary empty-bind line count != 1]"; }
! /usr/bin/grep -qF -- '-e SOLEUR_PROXY_BIND="$PROXY_BIND"' <<<"$PE_SRC" || { PE_OK=0; PE_MSG+=" [the host IP still reaches the container as the bind]"; }
# #9137 (CTO T2): the resolved host address DOES reach the container — as the exec-identity env, never the bind:
# exactly two SOLEUR_HOST_PRIVATE_IP lines (prod "$PROXY_BIND", canary literal empty), never a literal IP.
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -cF -- '-e SOLEUR_HOST_PRIVATE_IP="$PROXY_BIND" \')" -eq 1 ]] || { PE_OK=0; PE_MSG+=" [prod identity-env line count != 1]"; }
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -cE -- '-e SOLEUR_HOST_PRIVATE_IP= \\$')" -eq 1 ]] || { PE_OK=0; PE_MSG+=" [canary empty identity-env line count != 1]"; }
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -cE -- '-e SOLEUR_HOST_PRIVATE_IP')" -eq 2 ]] || { PE_OK=0; PE_MSG+=" [SOLEUR_HOST_PRIVATE_IP named more than twice]"; }
! /usr/bin/grep -qE -- '-e SOLEUR_HOST_PRIVATE_IP=[0-9]' <<<"$PE_SRC" || { PE_OK=0; PE_MSG+=" [a literal IP reaches the container as the exec identity]"; }
pe_row "PE-11" "$PE_OK" "comment-stripped script: one loopback-fallback publish each for :8443 and :8445, one literal 0.0.0.0 bind (prod), one literal empty bind (canary), the host IP never handed to the container as its bind; SOLEUR_HOST_PRIVATE_IP is \"\$PROXY_BIND\" on prod, literal empty on canary, never a literal IP" "$PE_MSG"

# PE-12: the reboot-race gate. A publish on an IP that is not configured yet fails the whole container start, and docker-proxy can bind a
# not-yet-configured address only with net.ipv4.ip_nonlocal_bind=1 (shipped by a separate PR). Until it is exactly 1 the prod publish
# stays on loopback (today's behaviour) and ONE closed-grammar warning is logged; the deploy never fails because of it; and the read
# happens BEFORE the prod docker run. Nothing else in the argv changes.
PE_OK=1; PE_MSG=""
for PE_X in "1|10.0.1.20|0|0" "0|127.0.0.1|0|1" "|127.0.0.1|0|1" "2|127.0.0.1|0|1" "1 |127.0.0.1|0|1" "yes|127.0.0.1|0|1" "1|127.0.0.1|1|1" "0|127.0.0.1|1|1" "|127.0.0.1|1|1"; do
  PE_V="${PE_X%%|*}"; PE_REST="${PE_X#*|}"; PE_WANT="${PE_REST%%|*}"; PE_REST="${PE_REST#*|}"; PE_RCV="${PE_REST%%|*}"; PE_WARN="${PE_REST##*|}"
  pe_deploy pe12 MOCK_IP_ADDR_OUT="$PE_IP_LO"$'\n'"$PE_IP_REAL" MOCK_SYSCTL_OUT="$PE_V" MOCK_SYSCTL_RC="$PE_RCV"
  PE_PROD="$(pe_line pe12 soleur-web-platform)"
  PE_W="$(/usr/bin/grep -cxF -- '-t ci-deploy relay_publish degraded=nonlocal_bind_unset' "$PE_DIR/pe12.log" || true)"
  PE_S="$(/usr/bin/grep -n '^sysctl$' "$PE_DIR/pe12.seq" | head -n 1 | cut -d: -f1 || true)"
  PE_R="$(/usr/bin/grep -n '^run soleur-web-platform$' "$PE_DIR/pe12.seq" | head -n 1 | cut -d: -f1 || true)"
  [[ "$PE_RC" -eq 0 && "$(jq -r '.reason' "$PE_DIR/pe12.state" 2>/dev/null)" == "ok" \
     && "$PE_PROD" == *" -p $PE_WANT:8443:8443 "* && "$PE_PROD" == *" -p $PE_WANT:8445:8445 "* && "$PE_W" == "$PE_WARN" \
     && "$PE_PROD" == *" -e SOLEUR_PROXY_BIND=0.0.0.0 "* && "$PE_PROD" == *" -e SOLEUR_PROXY_PORT=8443 "* \
     && "$PE_PROD" == *" -e SOLEUR_HOST_PRIVATE_IP=10.0.1.20 "* \
     && -n "$PE_S" && -n "$PE_R" && "$PE_S" -lt "$PE_R" ]] \
    || { PE_OK=0; PE_MSG+=" [sysctl='$PE_V' rc=$PE_RCV want -p $PE_WANT warn=$PE_WARN got warn=$PE_W rc=$PE_RC sysctl@${PE_S:-none} run@${PE_R:-none}: $(printf '%s' "$PE_PROD" | /usr/bin/grep -oE -- '-p [^ ]*8443:8443|-p [^ ]*8445:8445|-e SOLEUR_HOST_PRIVATE_IP=[^ ]*' || true)]"; }
done
# no private address at all: already loopback, so the degrade warning (about a private IP we could not publish on) is NOT logged
pe_deploy pe12 MOCK_IP_ADDR_OUT="$PE_IP_LO" MOCK_SYSCTL_OUT=0
PE_PROD="$(pe_line pe12 soleur-web-platform)"
[[ "$PE_PROD" == *" -p 127.0.0.1:8443:8443 "* && "$(/usr/bin/grep -cF -- 'relay_publish' "$PE_DIR/pe12.log" || true)" == 0 ]] || { PE_OK=0; PE_MSG+=" [no private address + sysctl 0 logged a degrade line or did not publish on loopback]"; }
# static pins: ONE warning line in the closed grammar, no other relay_publish text, the read is `sysctl -n net.ipv4.ip_nonlocal_bind`
PE_SRC="$(/usr/bin/grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" || true)"
[[ "$(printf '%s\n' "$PE_SRC" | /usr/bin/grep -c 'relay_publish' || true)" -eq 1 ]] || { PE_OK=0; PE_MSG+=" [relay_publish text count != 1 in comment-stripped source]"; }
/usr/bin/grep -qF -- 'logger -t "$LOG_TAG" "relay_publish degraded=nonlocal_bind_unset"' <<<"$PE_SRC" || { PE_OK=0; PE_MSG+=" [warning line is not the closed-grammar one]"; }
/usr/bin/grep -qF -- 'sysctl -n net.ipv4.ip_nonlocal_bind' <<<"$PE_SRC" || { PE_OK=0; PE_MSG+=" [the sysctl read is missing]"; }
pe_row "PE-12" "$PE_OK" "publish IP is the private address only when 'sysctl -n net.ipv4.ip_nonlocal_bind' is exactly 1 (0, empty, 2, '1 ', non-numeric, or a failed read -> 127.0.0.1 plus one 'relay_publish degraded=nonlocal_bind_unset' line); read before the prod run; deploy ok in every case" "$PE_MSG"

rm -rf "$PE_DIR"
unset PE_DIR PE_X PE_V PE_RCV PE_WARN PE_W PE_S PE_R PE_IP_LO PE_IP_REAL PE_IP_DECOY PE_ROSTER_BODY PE_PROD PE_CAN PE_OK PE_MSG PE_RC PE_OUT PE_C PE_CASES PE_IN PE_REST PE_WANT PE_WANTRC PE_GOT PE_MUT PE_RM_CAN PE_RUN_PROD PE_RUN_CAN PE_RUNP PE_EXE1 PE_T PE_BODY PE_CALL PE_SWAP PE_DONE PE_LOGS PE_SRC PE_PORT_BASE PE_PIDS PE_M PE_W PE_UP PE_N PE_CA PE_CA2 PE_X PE_P PE_PEM
unset -f pe_deploy pe_line pe_probe_lines pe_row pe_resolve pe_js 2>/dev/null || true

# ---------------------------------------------------------------------------
# #12910 — SOLEUR_HOST_KEY: the var.web_hosts key the lease places this host
# under. resolve_host_key inverts server.tf's name expression over the Hetzner
# metadata hostname; host_key_sticky_check (T3) refuses a key change on a host
# whose running prod container is already keyed. Bodies are extracted from the
# real script and run in a subshell with a stubbed docker/curl.
# ---------------------------------------------------------------------------
echo "--- #12910 HK: resolve_host_key / host_key_sticky_check ---"
HK_DIR="$(mktemp -d "${TMPDIR:-/var/tmp}/hk12910.XXXXXX")"
HK_SRC="$HK_DIR/fns.sh"
HK_FNS='resolve_host_key|host_key_fallback_reason|host_key_running_verified|host_key_sticky_check|host_key_abort_reason|host_key_next_env_json|host_key_next_check'
for hk_fn in resolve_host_key host_key_fallback_reason host_key_running_verified host_key_sticky_check \
  host_key_abort_reason host_key_next_env_json host_key_next_check; do
  awk -v f="$hk_fn" '$0 ~ "^" f "\\(\\) \\{" { p = 1 } p { print } p && /^\}/ { exit }' "$DEPLOY_SCRIPT"
done > "$HK_SRC"

hk_row() { # id, description, expected, actual
  TOTAL=$((TOTAL + 1))
  if [[ "$3" == "$4" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $1 $2"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $1 $2 (expected '$3', got '$4')"
  fi
}
hk_key() { # metadata body (printf %b) -> "<key>|rc"
  local f="$HK_DIR/hostname.$RANDOM"
  printf '%b' "$1" > "$f"
  ( set -euo pipefail; source "$HK_SRC"
    out="" rc=0
    out="$(SOLEUR_HOST_KEY_METADATA_URL="file://$f" SOLEUR_HOST_KEY_RETRY_SLEEP=0 resolve_host_key)" || rc=$?
    printf '%s|%s' "$out" "$rc" )
}
hk_row HK-0 "all seven functions extracted" "7" "$(grep -cE "^(${HK_FNS})\(\) \{" "$HK_SRC")"
hk_row HK-1 "soleur-web-platform maps to web-1" "web-1|0" "$(hk_key 'soleur-web-platform')"
hk_row HK-2 "soleur-web-2 maps to web-2" "web-2|0" "$(hk_key 'soleur-web-2')"
hk_row HK-3 "surrounding whitespace is stripped" "web-2|0" "$(hk_key '  soleur-web-2\n')"
hk_row HK-4 "soleur-web-1 is never web-1's name (rc 3 name_reserved)" "|3" "$(hk_key 'soleur-web-1')"
hk_row HK-5 "an unmapped name (rc 2 name_unmapped)" "|2" "$(hk_key 'inngest-host')"
hk_row HK-6 "an empty body (rc 2 name_unmapped)" "|2" "$(hk_key '')"
hk_row HK-7 "a malformed key soleur-Web_2 (rc 4 key_malformed)" "|4" "$(hk_key 'soleur-Web_2')"
hk_row HK-8 "an unreachable URL (rc 1 metadata_unreachable)" "|1" "$( ( set -euo pipefail; source "$HK_SRC"; rc=0
  out="$(SOLEUR_HOST_KEY_METADATA_URL="file://$HK_DIR/does-not-exist" SOLEUR_HOST_KEY_RETRY_SLEEP=0 resolve_host_key)" || rc=$?
  printf '%s|%s' "$out" "$rc" ) )"
# HK-9: the retry is real — a curl that fails twice then answers still resolves,
# and exactly 3 attempts were made (a deleted loop gives 1 attempt and rc 1).
hk_retry="$( ( set -euo pipefail; source "$HK_SRC"; n="$HK_DIR/curl.count"; : > "$n"
  curl() { echo x >> "$n"; [[ "$(wc -l < "$n")" -ge 3 ]] || return 22; printf 'soleur-web-2'; }
  rc=0; out="$(SOLEUR_HOST_KEY_RETRY_SLEEP=0 resolve_host_key)" || rc=$?
  printf '%s|%s|%s' "$out" "$rc" "$(wc -l < "$n" | tr -d ' ')" ) )"
hk_row HK-9 "the metadata read is retried up to 3 times" "web-2|0|3" "$hk_retry"
hk_retry_dead="$( ( set -euo pipefail; source "$HK_SRC"; n="$HK_DIR/curl.count2"; : > "$n"
  curl() { echo x >> "$n"; return 22; }
  rc=0; out="$(SOLEUR_HOST_KEY_RETRY_SLEEP=0 resolve_host_key)" || rc=$?
  printf '%s|%s|%s' "$out" "$rc" "$(wc -l < "$n" | tr -d ' ')" ) )"
hk_row HK-10 "a dead endpoint is tried 3 times, then rc 1" "|1|3" "$hk_retry_dead"
hk_retry_empty="$( ( set -euo pipefail; source "$HK_SRC"; n="$HK_DIR/curl.count3"; : > "$n"
  curl() { echo x >> "$n"; return 0; }
  rc=0; out="$(SOLEUR_HOST_KEY_RETRY_SLEEP=0 resolve_host_key)" || rc=$?
  printf '%s|%s|%s' "$out" "$rc" "$(wc -l < "$n" | tr -d ' ')" ) )"
hk_row HK-23 "an answered empty body is final: one attempt, rc 2" "|2|1" "$hk_retry_empty"
hk_row HK-26 "every resolve rc maps to its closed reason token, and an unplanned rc to unknown" \
  "metadata_unreachable|name_unmapped|name_reserved|key_malformed|unknown" \
  "$( ( source "$HK_SRC"; printf '%s|%s|%s|%s|%s' "$(host_key_fallback_reason 1)" "$(host_key_fallback_reason 2)" \
    "$(host_key_fallback_reason 3)" "$(host_key_fallback_reason 4)" "$(host_key_fallback_reason 9)" ) )"
# HK-39: the metadata read keeps off any proxy env and any ~/.curlrc (exactly one curl in the function,
# and it carries both flags; no later --proxy / -x can re-open it).
hk_row HK-39 "resolve_host_key's one curl is --disable --noproxy '*' with no proxy re-opener" "1|1|0" \
  "$(awk '/^resolve_host_key\(\) \{/,/^\}/' "$DEPLOY_SCRIPT" | grep -vE '^[[:space:]]*#' | grep -cE '\bcurl ')|$(awk '/^resolve_host_key\(\) \{/,/^\}/' "$DEPLOY_SCRIPT" | grep -vE '^[[:space:]]*#' | grep -cF "curl --disable --noproxy '*' -sf --max-time 3 \"\$url\"")|$(awk '/^resolve_host_key\(\) \{/,/^\}/' "$DEPLOY_SCRIPT" | grep -vE '^[[:space:]]*#' | grep -cE -- '(--proxy|[[:space:]]-x[[:space:]]|--socks)' || true)"

# The sticky read. The docker stub answers ONLY the exact modeled argv; anything else is refused
# (exit 64) and logged, so a --format change in ci-deploy.sh cannot pass against a stub that ignores it.
HK_REFUSED="$HK_DIR/docker.refused"; : > "$HK_REFUSED"
HK_ROSTER='{"web-3":"10.0.1.12","web-2":"10.0.1.11"}'
hk_sticky() { # running Config.Env as a JSON array ('' = no container, '!err' = daemon error), new HOST_KEY -> "rc|running"
  ( set -euo pipefail; source "$HK_SRC"
    HK_ENV="$1"; HOST_KEY="$2"
    docker() {
      case " $* " in *" --password-stdin "*) [ -t 0 ] || timeout 2 cat >/dev/null ;; esac
      if [[ "$#" -ne 6 || "$1 $2 $3 $4" != "inspect --type container --format" \
            || "$5" != '{{json .Config.Env}}' || "$6" != "soleur-web-platform" ]]; then
        echo "docker $*" >> "$HK_REFUSED"; return 64
      fi
      [[ "$HK_ENV" != "!err" ]] || { echo "Error response from daemon: context deadline exceeded" >&2; return 1; }
      [[ "$HK_ENV" != "!nocase" ]] || { echo "error: no such object: soleur-web-platform" >&2; return 1; }
      [[ -n "$HK_ENV" ]] || { echo "Error: No such container: soleur-web-platform" >&2; return 1; }
      if [[ "$HK_ENV" == warn:* ]]; then echo "WARNING: Error loading config file: /root/.docker/config.json" >&2; HK_ENV="${HK_ENV#warn:}"; fi
      printf '%s\n' "$HK_ENV"
    }
    rc=0; host_key_sticky_check || rc=$?; printf '%s|%s' "$rc" "$HOST_KEY_RUNNING" )
}
hk_env() { # Config.Env entries (shell words) -> a JSON array
  jq -cn '$ARGS.positional' --args "$@"
}
HK_V2="$(hk_env PATH=/usr/bin "SOLEUR_HOST_ROSTER=$HK_ROSTER" SOLEUR_HOST_KEY=web-2 SOLEUR_HOST_PRIVATE_IP=10.0.1.11)"
hk_row HK-11 "verified running web-2, new web-2 continues" "0|web-2" "$(hk_sticky "$HK_V2" web-2)"
hk_row HK-12 "verified running web-2, new empty aborts (key_lost)" "2|web-2" "$(hk_sticky "$HK_V2" '')"
hk_row HK-13 "verified running web-2, new web-3 aborts (key_change)" "1|web-2" "$(hk_sticky "$HK_V2" web-3)"
hk_row HK-14 "no running container, new empty continues (first rollout)" "0|" "$(hk_sticky '' '')"
hk_row HK-15 "a running container carrying no key, new web-2 continues" "0|" "$(hk_sticky "$(hk_env PATH=/usr/bin)" web-2)"
hk_row HK-16 "a running EMPTY key does not pin (first-rollout canary shape)" "0|" \
  "$(hk_sticky "$(hk_env SOLEUR_HOST_KEY= SOLEUR_HOST_PRIVATE_IP=)" '')"
# HK-17: env-file web-2 then -e web-3 on web-3's IP: the LAST entry (web-3) is the verified running key.
# A first-entry read would see web-2, which does not verify on 10.0.1.12, and wrongly continue.
hk_row HK-17 "the LAST SOLEUR_HOST_KEY entry is read as the running key" "1|web-3" \
  "$(hk_sticky "$(hk_env SOLEUR_HOST_KEY=web-2 "SOLEUR_HOST_ROSTER=$HK_ROSTER" SOLEUR_HOST_KEY=web-3 SOLEUR_HOST_PRIVATE_IP=10.0.1.12)" web-2)"
# HK-27 (security P2, T3a): a stray Doppler-only key on a container started without our -e (a pre-#12910
# container: the env-file entry is the only one) is not verified on this host's IP, so it cannot pin.
hk_row HK-27 "a stray env-file-only key that does not verify here never locks deploys out" "0|" \
  "$(hk_sticky "$(hk_env SOLEUR_HOST_KEY=web-3 "SOLEUR_HOST_ROSTER=$HK_ROSTER" SOLEUR_HOST_PRIVATE_IP=10.0.1.11)" web-2)"
# HK-28 (agent-native F4, T3a): a key the running app REJECTED (roster drift) never placed a lease.
hk_row HK-28 "a running key the app rejected (not in its roster) does not pin" "0|" \
  "$(hk_sticky "$(hk_env SOLEUR_HOST_KEY=web-2 'SOLEUR_HOST_ROSTER={"web-3":"10.0.1.12"}' SOLEUR_HOST_PRIVATE_IP=10.0.1.11)" '')"
hk_row HK-29 "a docker error other than no-such-container aborts (inspect_failed), never reads as no container" "3|" \
  "$(hk_sticky '!err' web-2)"
hk_row HK-30 "the docker stub saw only the modeled inspect argv" "0" "$(grep -c . "$HK_REFUSED" || true)"
# HK-31..34 (round 2): only stdout is parsed, the not-found match ignores case, a null Env is no key,
# and every sticky rc maps to its closed abort token.
hk_row HK-31 "a docker CLI warning on stderr of a SUCCESSFUL inspect is not parsed (still continues)" "0|web-2" \
  "$(hk_sticky "warn:$HK_V2" web-2)"
hk_row HK-32 "a lower-case 'no such object' still reads as no container" "0|" "$(hk_sticky '!nocase' web-2)"
hk_row HK-33 "a null Config.Env is no running key, not a jq error" "0|" "$(hk_sticky 'null' web-2)"
hk_row HK-34 "every sticky rc maps to its closed abort token" "key_change|key_lost|inspect_failed|inspect_failed" \
  "$( ( source "$HK_SRC"; printf '%s|%s|%s|%s' "$(host_key_abort_reason 1)" "$(host_key_abort_reason 2)" \
    "$(host_key_abort_reason 3)" "$(host_key_abort_reason 9)" ) )"

# NX (CTO round-2 Q1): host_key_next_check over the synthesized next prod env. Args: running verified key,
# new HOST_KEY, PROXY_BIND, env-file body (printf %b). Prints "rc|<all output>" (output must stay empty:
# the env-file holds prd secrets).
hk_next() {
  local f="$HK_DIR/next.env.$RANDOM"
  printf '%b' "$4" > "$f"
  ( set -euo pipefail; source "$HK_SRC"
    HOST_KEY_RUNNING="$1" HOST_KEY="$2" PROXY_BIND="$3"
    rc=0; out="$(host_key_next_check "$f" 2>&1)" || rc=$?
    printf '%s|%s' "$rc" "$out" )
}
HK_NX_ENV='DOPPLER_CONFIG=prd\nNX_SECRET=nx-canary-value-7f3a\nSOLEUR_HOST_ROSTER={"web-3":"10.0.1.12","web-2":"10.0.1.11"}\n'
hk_row NX-1 "the next env verifies the running key: continue" "0|" "$(hk_next web-2 web-2 10.0.1.11 "$HK_NX_ENV")"
hk_row NX-2 "a late NIC (PROXY_BIND empty) aborts key_unverifiable" "1|" "$(hk_next web-2 web-2 '' "$HK_NX_ENV")"
hk_row NX-3 "a roster that lost the key aborts" "1|" \
  "$(hk_next web-2 web-2 10.0.1.11 'SOLEUR_HOST_ROSTER={"web-3":"10.0.1.12"}\n')"
hk_row NX-4 "a roster JSON.parse rejects aborts" "1|" \
  "$(hk_next web-2 web-2 10.0.1.11 'SOLEUR_HOST_ROSTER={"web-2":"10.0.1.11","x":NaN}\n')"
hk_row NX-5 "no verified running key: never blocks (first rollout, late NIC included)" "0|" "$(hk_next '' '' '' '')"
hk_row NX-6 "a stray env-file SOLEUR_HOST_KEY / SOLEUR_HOST_PRIVATE_IP is overridden by the prod -e values" "0|" \
  "$(hk_next web-2 web-2 10.0.1.11 "SOLEUR_HOST_KEY=web-3\nSOLEUR_HOST_PRIVATE_IP=10.0.1.12\n$HK_NX_ENV")"
hk_row NX-7 "comment, blank and non-assignment lines in the env-file are ignored" "0|" \
  "$(hk_next web-2 web-2 10.0.1.11 "# a comment\n\nnot an assignment\n$HK_NX_ENV")"
hk_row NX-8 "the synthesized env never reaches any output (prd secrets)" "0" \
  "$(hk_next web-2 web-2 '' "$HK_NX_ENV" | grep -c 'nx-canary-value' || true)"
# NX-9: the synthesized -e tokens are the prod run's two -e lines, and each appears once in each place.
hk_row NX-9 "the synthesized key/IP tokens equal the prod run's -e lines" "1|1|1|1" \
  "$(awk '/^host_key_next_env_json\(\) \{/,/^\}/' "$DEPLOY_SCRIPT" | grep -cF "printf 'SOLEUR_HOST_KEY=%s\\n' \"\$HOST_KEY\"")|$(awk '/^host_key_next_env_json\(\) \{/,/^\}/' "$DEPLOY_SCRIPT" | grep -cF "printf 'SOLEUR_HOST_PRIVATE_IP=%s\\n' \"\$PROXY_BIND\"")|$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cE -- '^[[:space:]]+-e SOLEUR_HOST_KEY="\$HOST_KEY" \\$')|$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cE -- '^[[:space:]]+-e SOLEUR_HOST_PRIVATE_IP="\$PROXY_BIND" \\$')"

# HKV: host_key_running_verified over the table the app's tests also read (host-identity.test.ts), so the
# shell copy of describeHostIdentity's rules cannot drift from the TypeScript.
HKV_FIXTURE="$(dirname "$DEPLOY_SCRIPT")/../test/fixtures/host-key-verify-cases.json"
HKV_N="$(jq '.cases | length' "$HKV_FIXTURE" 2>/dev/null || echo 0)"
hk_row HKV-0 "the shared verification table is readable and non-trivial" "yes" \
  "$([[ "$HKV_N" -ge 23 ]] && echo yes || echo no)"
for ((hkv_i = 0; hkv_i < HKV_N; hkv_i++)); do
  hkv_name="$(jq -r ".cases[$hkv_i].name" "$HKV_FIXTURE")"
  hkv_want="$(jq -r ".cases[$hkv_i].verified" "$HKV_FIXTURE")"
  # Graded on output AND exit status: a jq error (rc 5) prints nothing, which would read as "not
  # verified" while the sticky check turns that rc into an inspect_failed abort on every deploy.
  hkv_got="$( ( source "$HK_SRC"; rc=0; out="$(jq -c ".cases[$hkv_i].env | [\"PATH=/usr/bin\"] + [to_entries[] | \"\(.key)=\(.value)\"]" "$HKV_FIXTURE" \
    | host_key_running_verified)" || rc=$?; printf '%s|%s' "$out" "$rc" ) )"
  hk_row "HKV-$((hkv_i + 1))" "$hkv_name" "$hkv_want|0" "$hkv_got"
done

# Static pins over the real script (comment lines stripped first).
HK_CODE="$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT")" || true
hk_row HK-18 "one logger line, and one resolved / fallback / abort call each" "1|1|1|1" \
  "$(printf '%s\n' "$HK_CODE" | grep -cE '^  logger -t "\$LOG_TAG" "host_key \$1" \|\| true$')|$(printf '%s\n' "$HK_CODE" | grep -cE 'log_host_key "resolved=\$\{HOST_KEY\}"')|$(printf '%s\n' "$HK_CODE" | grep -cE 'log_host_key "fallback reason=\$\(host_key_fallback_reason "\$HOST_KEY_RC"\)"')|$(printf '%s\n' "$HK_CODE" | grep -cE 'log_host_key "abort reason=\$\{HK_ABORT\}')"
hk_row HK-19 "prod docker run injects -e SOLEUR_HOST_KEY=\"\$HOST_KEY\"" "1" \
  "$(printf '%s\n' "$HK_CODE" | grep -cE -- '-e SOLEUR_HOST_KEY="\$HOST_KEY" \\$')"
hk_row HK-20 "canary docker run injects an EMPTY -e SOLEUR_HOST_KEY= (T10)" "1" \
  "$(printf '%s\n' "$HK_CODE" | grep -cE -- '-e SOLEUR_HOST_KEY= \\$')"
HK_CANARY_LINE="$(printf '%s\n' "$HK_CODE" | grep -nE -- '--name soleur-web-platform-canary' | head -1 | cut -d: -f1)" || true
HK_STICKY_LINE="$(printf '%s\n' "$HK_CODE" | grep -nE '^[[:space:]]+host_key_sticky_check \|\| HK_STICKY_RC=\$\?$' | head -1 | cut -d: -f1)" || true
hk_row HK-21 "the sticky check runs before the canary docker run" "yes" \
  "$([[ -n "$HK_STICKY_LINE" && -n "$HK_CANARY_LINE" && "$HK_STICKY_LINE" -lt "$HK_CANARY_LINE" ]] && echo yes || echo no)"
hk_row HK-22 "HOST_KEY is resolved once at top level and made readonly" "2" \
  "$(printf '%s\n' "$HK_CODE" | grep -cE '^(HOST_KEY="\$\(resolve_host_key\)" \|\| HOST_KEY_RC=\$\?|readonly HOST_KEY HOST_KEY_RC)$')"
HK_SCRUB_LINE="$(printf '%s\n' "$HK_CODE" | grep -nE '^[[:space:]]+inngest_link_scrub_env_file "\$ENV_FILE" \|\| INNGEST_SCRUB_RC=\$\?$' | head -1 | cut -d: -f1)" || true
HK_NEXT_LINE="$(printf '%s\n' "$HK_CODE" | grep -nE '^[[:space:]]+if ! host_key_next_check "\$ENV_FILE"; then$' | head -1 | cut -d: -f1)" || true
hk_row HK-35 "the next-env check runs once, after the env-file scrub and before the canary docker run" "1|yes" \
  "$(printf '%s\n' "$HK_CODE" | grep -cE 'host_key_next_check "\$ENV_FILE"')|$([[ -n "$HK_SCRUB_LINE" && -n "$HK_NEXT_LINE" && -n "$HK_CANARY_LINE" && "$HK_SCRUB_LINE" -lt "$HK_NEXT_LINE" && "$HK_NEXT_LINE" -lt "$HK_CANARY_LINE" ]] && echo yes || echo no)"
hk_row HK-36 "a key_unverifiable abort logs its line and writes its state" "1|1" \
  "$(printf '%s\n' "$HK_CODE" | grep -cE 'log_host_key "abort reason=key_unverifiable running=\$\{HOST_KEY_RUNNING\}"')|$(printf '%s\n' "$HK_CODE" | grep -cE '^[[:space:]]+final_write_state 1 host_key_unverifiable$')"
# HK-24 end-to-end: a host whose running prod container VERIFIED web-2, deploying while the
# metadata answers nothing (HOST_KEY empty), aborts with host_key_lost before any prune, pull or run.
HK_STATE="$HK_DIR/e2e.state"
HK_LOG="$HK_DIR/e2e.log"; : > "$HK_LOG"
HK_OUT="$(MOCK_RUNNING_HOST_KEY=web-2 CI_DEPLOY_STATE="$HK_STATE" MOCK_LOGGER_CAPTURE_FILE="$HK_LOG" \
  run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" 2>&1)" && HK_RC=0 || HK_RC=$?
read_state_reason_and_exit "$HK_STATE" HK_REASON HK_EXIT
hk_row HK-24 "a verified-key host deploying with no key aborts before any traced docker call" "1|host_key_lost|0" \
  "$([[ "$HK_RC" -ne 0 ]] && echo 1 || echo 0)|$HK_REASON|$(printf '%s\n' "$HK_OUT" | grep -c '^DOCKER_TRACE:' || true)"
# HK-24b: the abort line names the resolve cause (the legacy "OK" metadata body maps to name_unmapped).
hk_row HK-24b "the key_lost abort line carries running= and cause=" "1" \
  "$(grep -cE 'host_key abort reason=key_lost running=web-2 cause=name_unmapped$' "$HK_LOG" || true)"
# HK-37/38 end-to-end (CTO Q1): web-2 verified and resolved, but the Doppler env-file carries no roster entry
# for it, so the next container could not verify web-2: abort key_unverifiable, no container is started.
# The control adds the roster entry and the same deploy reaches the canary run.
HK_LOG="$HK_DIR/e2e3.log"; : > "$HK_LOG"
# apparmor-trace prints every `docker run` argv, so the rows count app starts by --name (the plugin seed run
# that precedes the check is not one).
HK_OUT="$(MOCK_RUNNING_HOST_KEY=web-2 MOCK_METADATA_HOSTNAME=soleur-web-2 SOLEUR_PROXY_BIND_OVERRIDE=10.0.1.11 \
  MOCK_DOCKER_MODE=apparmor-trace CI_DEPLOY_STATE="$HK_DIR/e2e3.state" MOCK_LOGGER_CAPTURE_FILE="$HK_LOG" \
  run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" 2>&1)" && HK_RC=0 || HK_RC=$?
read_state_reason_and_exit "$HK_DIR/e2e3.state" HK_REASON HK_EXIT
hk_row HK-37 "an unverifiable next env aborts key_unverifiable before the canary or prod is started" "1|host_key_unverifiable|0|1" \
  "$([[ "$HK_RC" -ne 0 ]] && echo 1 || echo 0)|$HK_REASON|$(printf '%s\n' "$HK_OUT" | grep '^DOCKER_RUN_ARGS:' | grep -cE -- '--name soleur-web-platform(-canary)? ' || true)|$(grep -cE 'host_key abort reason=key_unverifiable running=web-2$' "$HK_LOG" || true)"
printf 'KEY=value\nDOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nDOPPLER_ENVIRONMENT=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\nSOLEUR_HOST_ROSTER={"web-3":"10.0.1.12","web-2":"10.0.1.11"}\n' > "$HK_DIR/prd.env"
HK_OUT="$(MOCK_RUNNING_HOST_KEY=web-2 MOCK_METADATA_HOSTNAME=soleur-web-2 SOLEUR_PROXY_BIND_OVERRIDE=10.0.1.11 \
  MOCK_DOCKER_MODE=apparmor-trace MOCK_GAK_PRD_BODY="$HK_DIR/prd.env" CI_DEPLOY_STATE="$HK_DIR/e2e4.state" \
  run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" 2>&1)" && HK_RC=0 || HK_RC=$?
hk_row HK-38 "control: with the roster entry the same deploy starts the canary" "yes" \
  "$([[ "$(printf '%s\n' "$HK_OUT" | grep '^DOCKER_RUN_ARGS:' | grep -c -- '--name soleur-web-platform-canary ' || true)" -gt 0 ]] && echo yes || echo no)"
HK_OUT="$(CI_DEPLOY_STATE="$HK_DIR/e2e2.state" \
  run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" 2>&1)" && HK_RC=0 || HK_RC=$?
# The control also proves the trace is live (a zero count in HK-24 means nothing if nothing is ever traced).
hk_row HK-25 "control: the same deploy on an unkeyed running container proceeds, and is traced" "0|yes" \
  "$HK_RC|$([[ "$(printf '%s\n' "$HK_OUT" | grep -c '^DOCKER_TRACE:' || true)" -gt 0 ]] && echo yes || echo no)"
rm -rf "$HK_DIR"
unset HK_STATE HK_OUT HK_RC HK_REASON HK_EXIT hk_retry_empty HK_REFUSED HK_ROSTER HK_V2 HKV_FIXTURE HKV_N hkv_i hkv_name hkv_want hkv_got hk_fn HK_FNS
unset HK_DIR HK_SRC HK_CODE HK_CANARY_LINE HK_STICKY_LINE hk_retry hk_retry_dead HK_LOG HK_NX_ENV HK_SCRUB_LINE HK_NEXT_LINE
unset -f hk_row hk_key hk_sticky hk_next 2>/dev/null || true

echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="

# Assertion-count floor (#8077 review): a suite that silently narrows (a block skipped, a loop that
# iterates zero times, a helper that returns before counting) still ends "N/N passed". Pinned to the
# exact count at the time of writing; raise it when rows are added. Deliberately a bare printf +
# exit 1 — NOT a counted assertion through a helper that could itself be the thing that broke.
# #8036 1c: raised 330 -> 336 in the SAME edit that settled this suite's row count. A floor
# left below the count it measures is pure slack, and slack in a floor is exactly how many
# rows can be deleted before the one guard that detects truncation notices. The net is +6
# over a churn of ~38 rows: 15 T-1c-* added, several GHCR-only rows deleted (§1A, #6400
# AC1/AC2/AC4/AC14/AC13, #6497 T-5B-17 x2 / T-5B-18) and the rest re-pointed one-for-one.
# #8714 5.3b-iii: raised to 342 with T-8714-1/-2 (COSIGN_IMAGE off ghcr.io + the gcr.io pull classifier).
# #6428: raised to 359 with the 17 pre-swap freshness rows (F1-F13).
# #9169: raised to 364 (measured) with the 4 GHCR_DENY rows.
# #8609: raised 359 -> 402 with the first 42 Guard 7 rows (main already ran 360: floor slack 1).
# #8609 review round (CTO ruling b-e + six P1s + test-design F1-F14): Guard 7 re-cut to 121 rows
# (per-class hijack refusals, the main-pinned identity, the boot verified-digest record, the cache
# arm, atomic merge, retry, the boot ok/ok_no_token/ok_fallback split, the row machinery self-test).
# Measured: 481 ran. Merged with #9169's 4 GHCR_DENY rows: 485 ran. The floor is that count.
# #6129: raised 485 -> 490 with the ENFORCE-default rows (4 #6129 verify rows + the T-1a-4 enforce arm).
# #8016: raised 490 -> 500 with the 10 PDEATHSIG rows (Guard 2: 2 recorded-argv rows; Guard 1: the
# real-tree scan, 4 must-flag fixtures, 3 must-pass inputs). Measured: 500 ran.
# #9795: raised 500 -> 502 with T-9795-1/-2 (the fan-out HMAC header on curl's stdin, not argv).
# #9799: raised 502 -> 508 with T-9799-1..6 (the fan-out HMAC key off argv: 33-comparison byte-identity
# matrix, no secret on any argv, log or stdin config, key in the python3 environment only, seven
# fail-closed arms, source census, and the errexit arm that pins the `|| sig=""` guard).
# #9871: raised 522 -> 568 with the 46 canary DIAG-bundle rows (D8; D1a-i; D2 x2 + D2c; D3a-h incl. D3c2 and D3c3; D4a-g incl. the
# D4f control; D5a-f; D6a-e; D9a-d).
# #2640: raised 508 -> 522 with the 13 CWI rows (9 pre-panel + 9b/10/11a/11b/12
# review-round additions: foreign-ledger stamp, vacuous-green, reason channel,
# timeout source pin). (Guard 1: recorded-argv + ordering +
#   green/no-page + FAIL/infra/timeout classification + soak accumulate-hold-reset
#   + ledger-alias skip).
# #9860 (2026-10-10): raised 568 -> 595 (measured on the live tree) with the 27 kernel-denial rows: D10a (placement, shape,
# recorder), D10b (a realistic AppArmor mount denial, closed key set), D10c x12 (ladder states: readable, journal hint,
# silent-empty, both hint-only, empty + refused, both absent, unrelated denial, banner, non-procfs mount, seccomp 1326,
# ALLOWED not a hit, 9999 cap), D10d/d2 (both rungs hang), D10e/e2/e3/e4 (4 MB streams, newest kept), D10f + control
# (credential scrub), D10g control + census + D10g2, D10h (200-char tail boundary) and D11 (sdk_noproc argv).
# #9860 review (2026-10-11): raised 595 -> 600 with the five review-round rows: D10c x4 (printk echo is not an audit record, an
# unanchored audit-looking prefix, a non-zero rc with lines reads error, a path-shaped fstype is dropped) and D10g3 (the field-key
# allowlist spelled identically in code and runbook).
# #9860 fix round (2026-10-11): raised 600 -> 608 (measured 608/608 on the live tree) with eight rows: D10c x7 (rc 1 with no hint and
# no lines reads error, a non-zero exit after an anchored denial still reports it, an unbalanced fstype quote, an ALLOWED record
# containing `type=1326 audit(`, and three multi-denial newest-first selections) and D10h2 (the 130-character field cut).
# #9860 main sync (2026-10-11): raised 608 -> 609 (measured 609/609 live) for the one CWI-1 row merged from main (vitest --no-color pin).
# #10045 (2026-10-11): raised 609 -> 618 (measured on the live tree) with the nine kdeny-grant rows: D10k1 (privileged arm
# answers first, zero unprivileged reads), D10k2 (silent-empty under the grant reads j=empty), D10k3/rs+gnu (grant-absent
# fallback under BOTH recorded denial bodies), D10k4/rs+gnu (denied + readable unprivileged still reaches j=ok), D10k5
# (accepted-but-failed reads j=error, no re-run), D10k6 (accepted-run sudo: warning stripped, empty stays empty),
# D10k7 (warning + silent failure is no masquerading denial).
# #9294 PR-1: raised 618 -> 622 (619 measured on main, which carried one slack row, plus 3 new rows) with T-9294-1..3 (fan-out
# under an `or` trigger-rule: first-HMAC-secret signing over four shapes, six fail-closed shapes, and the source census).
# #10453: raised 622 -> 659 (measured 659/659 on the live tree) with the 35 SDK Bash smoke rows: SBS-1a-e (pinned envelope, ledger record,
# ordering, canary-only targeting, no -u/-e), SBS-2a-d (failed verdict: no rollback, page row shape, Sentry event, DIAG after the page),
# SBS-3 (rc 124), SBS-4 x6 (rc 125/126/127, probe crash, no result line, unknown verdict), SBS-5a-c (old image, canary absent, HOME
# unresolved), SBS-6a-c (replay_only and coverage-less holds, resume), SBS-7a-c (stale warning at 3), SBS-8a-c (ledger write failure,
# page survives it, single atomic write), SBS-9 (scrubbing), SBS-10 (fresh nonce), SBS-11 (alias skip), SBS-12a-d (static pins).
# #10453 review round (F4, 2026-10-19): raised 659 -> 667 (the SBS block measured 43 rows, +8) with SBS-1c2 (the smoke's exec follows the GitHub App
# key gate's exec), SBS-3a/3b/3c/3d (rc 124 with and without SDK_BASH_DISPATCHED, a stray result line is not the marker, the marker does not disturb
# the result parse; SBS-3 became 3a), SBS-5d (no weak nonce), SBS-5e (a rejected key skips the smoke), SBS-12e (source ordering) and SBS-12f (probe/host
# marker parity).
# #10546 review round (A9-A11): raised 667 -> 678 (measured 678/678 on the live tree): +12 SBS rows - SBS-3e/3f/3g (any non-zero rc after the dispatch
# marker is a Bash failure; the same rc without it stays infra; a pass-shaped line never rescues it), SBS-5f/5g/5h (the ONE capped pre-exec: rc 66 is a bare
# probe_absent, a cap in the pre-exec is infra, the cause is scrubbed BEFORE the 120-char cut), SBS-8d/8e (a failed ledger write raises the stale warning once),
# SBS-8f/precondition + 8f/8g (a failed verdict whose write failed removes the stale record; an infra verdict leaves it), SBS-8h (one stamp, parity with
# cat-deploy-state.sh) - and -1 for the D6g comment-pin tombstone (a row that pinned the text of a comment, not behaviour).
# #10546 fix round C (2026-10-19): raised 678 -> 692 (measured 692/692 on the live tree) with 14 rows: SBS-3e2/3e3/3e4 (rc 143 killed mapping, a stray
# xSDK_BASH_DISPATCHEDx substring is not the marker, another non-zero rc after the marker stays a failure; SBS-3e now pins probe_killed_rc_137), SBS-5i x5
# (the pre-exec rc matrix: 125/126/127/1 are preflight_rc_N, 66 is the one probe_absent), SBS-5j (a hanging pre-exec is killed by its own 1 s scaled cap),
# SBS-8d2 (the ledger-write stale wording), SBS-8f2 (the failed-verdict + failed-write stale row), SBS-8f3/8f4 (the guarded removal keeps a foreign-stamped
# record and one not older than the run) and SBS-12a2 (the pre-exec cap pinned in comment-stripped source).
# Merged with main (#10136/#10501 and siblings): main's own rows took the bound 622 -> 649 (+27), so the combined bound is 692 + 27 = 719, confirmed against the measured total.
# #10934 (the selfgate phase fields): raised 719 -> 732, the measured total of the green run (732/732) after the https self-gate route moved onto the shared curl profile table and two end-to-end rows (raw_short3 passes the gate, req_reset fails it with the phase event) were added.
# review round 1 (#10934, CTO R2): raised 732 -> 733 (+1 PASS row, 7.s3: write_state's inngest_link_selfgate_phase closed enum); the incident-signature and the short-line rows
# gained assertions (the key reads request / is ABSENT) without becoming rows. Measured from the green run (733/733).
# review round 2 (#10934): raised 733 -> 735 (+2 PASS rows: 7.s4 the helper's token set equals write_state's enum set, 7.s5 write_state writes every token as itself,
# an out-of-enum value as invalid and an empty value as ABSENT; each carries its own mutants inside the row). Measured from the green run (735/735).
# #12167 PR-E: raised 739 (measured on main; the 735 above predates later rows) -> 751 (PE-12, the nonlocal-bind gate, is the 12th row) with PE-1..PE-11 (relay publish argv x2, the anchored resolver table + its unanchored-grep mutant, canary-gone-before-prod
# order, the peer-probe flow / closed grammar / skips / best-effort, the node probe against local TLS fixtures, and the static pins).
# #12910 (SOLEUR_HOST_KEY): raised 751 -> 777 with HK-0..HK-25 (26 rows: the hostname inverse table, retry-on-failure-only, T3 stickiness unit + end to end
# with its control, the prod/canary injection pins and once-only resolution).
# #12910 review round: raised 777 -> 805, measured (805/805). This branch added 20 of those rows: HK-26..30 — the reason-token
# map, the stray env-file key and app-rejected key that must not pin (T3a), inspect_failed, the strict-stub refusal log — plus
# HKV-0..14 over the shared host-key verification table; the other 8 arrived with main.
# #12910 review round 2: raised 805 -> 832 (+27, measured): HK-24b (the key_lost cause), HK-31..34 (stdout-only parse, case-free
# not-found, null Env, abort-token map), NX-1..9 and HK-35..38 (the CTO Q1 key_unverifiable check: unit, placement, end to end
# with its control), HK-39 (the metadata curl flags), and HKV-15..22 (eight boundary/parity rows in the shared table).
# Verify pass: 832 -> 833, HKV-23 (a trailing-comma roster pins the `try` around fromjson).
# #9294 PR-B fix round: lowered 833 -> 829 (-4, measured 829/829 on the green run). The overlay's bulk-download -> single-name-get
# narrowing retired rows 7.2 / 7.2c / 7.2e and the 7.p5/apptwo control: the untrusted multi-line body they mutated no longer exists
# (`secrets get` of one name cannot answer two key lines, production builds the env line itself, and the python newline encoding makes
# a `_RETIRED` sibling or a crafted injection line unrepresentable). The derivation is in the Guard-7 row block where they were declared.
CI_DEPLOY_ASSERT_FLOOR=829
if [[ "$TOTAL" -lt "$CI_DEPLOY_ASSERT_FLOOR" || $((PASS + FAIL)) -ne "$TOTAL" ]]; then
  printf 'FAIL: assertion-count floor: TOTAL=%s (PASS+FAIL=%s), expected TOTAL >= %s and PASS+FAIL == TOTAL — the suite narrowed or a row miscounted.\n' \
    "$TOTAL" "$((PASS + FAIL))" "$CI_DEPLOY_ASSERT_FLOOR"
  exit 1
fi

if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
