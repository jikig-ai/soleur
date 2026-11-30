#!/usr/bin/env bash
# Inngest server bootstrap installer (PR-F follow-up, #3960).
#
# Idempotent contract:
#   - Downloads pinned inngest-cli, SHA256-verifies, installs to /usr/local/bin.
#   - Writes systemd units for inngest-server.service, inngest-heartbeat.{service,timer},
#     inngest-heartbeat-failure-log.service, inngest-server-probe.{service,timer}, and
#     vector.service; stages the flip units from the image's /tmp payload (the LUKS cutover trio was retired, #10112).
#   - On second invocation with the SAME version, short-circuits via
#     `systemctl is-active` + version match.
#   - On version bump: a DRAIN_SLEEP_SEC settle delay, then binary replace, then
#     restart; in-flight step dispatches are interrupted at the restart (#7463/#9219).
#
# Self-hosted Inngest binds 0.0.0.0:8288 (events) + 8289 (connect-gateway).
# ADR-030's "loopback only" intent — keep Inngest unreachable from the public
# internet — is preserved via the host firewall (`apps/web-platform/infra/
# firewall.tf`), which only allows 22 (admin IPs), 80, and 443 (Cloudflare
# IPs) inbound. Port 8288 is implicitly closed externally. The 0.0.0.0 bind
# is REQUIRED so the bridge-networked `soleur-web-platform` Docker container
# can reach Inngest via `host.docker.internal` (= docker bridge gateway). The
# original 127.0.0.1 bind worked for systemd unit-local consumers but blocked
# the container's SDK from registering — surfaced 2026-05-19 via #4017.
#
# Embedded into OCI artifact `ghcr.io/jikig-ai/soleur-inngest-bootstrap:vX.Y.Z`
# AND base64-embedded into cloud-init for fresh-host provisioning. Single
# source of truth on disk; both delivery paths reference this file.

set -euo pipefail

# #7797: this script runs as root under cloud-init and handles live Doppler credentials, so `-x`
# would print them into the cloud-init log. Unconditional refusal, not the credential-conditional
# form used by read-only probes: by the time this runs the credentials are always present, and
# this file's own post-mortem is about secret material reaching a world-readable file
# (knowledge-base/engineering/operations/post-mortems/inngest-heartbeat-unit-heredoc-root-substitution-postmortem.md).
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

# These two variables are templated by the OCI image build OR cloud-init
# substitution. Default-to-empty triggers loud failure at runtime check.
INNGEST_CLI_VERSION="${INNGEST_CLI_VERSION:-}"
INNGEST_CLI_SHA256="${INNGEST_CLI_SHA256:-}"
# #6178: the co-located web host is amd64; the dedicated inngest host is DUAL-ARCH.
# Default amd64 PRESERVES the web-host behavior (cross-consumer edit —
# hr-type-widening-cross-consumer-grep); the dedicated host's cloud-init passes
# INNGEST_CLI_ARCH (arm64 on a cax* type, amd64 otherwise) AND an arch-matching
# INNGEST_CLI_SHA256 (the wrong-arch image-baked SHA would fail the verify below).
INNGEST_CLI_ARCH="${INNGEST_CLI_ARCH:-amd64}"
# #6178 cross-consumer templating (defaults PRESERVE the co-located web-host behavior;
# the dedicated inngest host overrides both). SDK_URL: the app serve URL inngest syncs +
# invokes (Phase-0.2 spike: route-once → a single stable URL; the dedicated host points
# at the active web backend's private interface). DOPPLER_PROJECT selects the ISOLATED
# `soleur-inngest` project (AC3) on the dedicated host vs `soleur` on the co-located web host.
# Since #6555 the units no longer pass `--project`; DOPPLER_PROJECT is delivered to them via
# EnvironmentFile=/etc/default/inngest-server (written by cloud-init-inngest.yml's env-file
# pre-create / the bootstrap heredoc + the in-place augment below). This shell var still GATES
# which arms render (heartbeat dark arm, flip units, DEDICATED_FLIP) below.
SDK_URL="${SDK_URL:-http://127.0.0.1:3000/api/inngest}"
# EXPORTED so child bootstrap subprocesses inherit it. Default `soleur` preserves the web host.
# SOLEUR-DEBT: the `${DOPPLER_PROJECT:-soleur}` render-time default renders the WRONG (web) arm on the dedicated host if cloud-init's inline `env DOPPLER_PROJECT=soleur-inngest` ever fails to reach here, and the #6555 fail-closed backstop below is a PRESENCE check not a VALUE check so a wrong-but-present `soleur` passes it; when a dedicated-host in-place re-bootstrap path is ever added (the dedicated host is force-replace-only today) fail-close the default AND assert the value == soleur-inngest when the host carries the soleur-inngest Doppler token.
# Detector for a wrong render (indirect — the field reports arm-render, not project identity):
# cat-deploy-state.sh's `inngest_heartbeat_dark_arm` field (#6536), read no-SSH over
# /hooks/deploy-status. #6555 removed the RUNTIME `--project` surface (units resolve the project
# from the env-file) but NOT this render-time default. Ref #6555.
export DOPPLER_PROJECT="${DOPPLER_PROJECT:-soleur}"
# #9175: same env-defaulted contract for the CONFIG name — `prd` on prod (the correct name in
# BOTH projects: soleur/prd and soleur-inngest/prd), the scratch `rehearsal_<runid>` config on
# the provision rehearsal host (delivered through the provision unit's explicit env list).
# Emitted units substitute @@DOPPLER_CONFIG@@ from this normalized value at provision time.
export DOPPLER_CONFIG="${DOPPLER_CONFIG:-prd}"

if [[ -z "$INNGEST_CLI_VERSION" || -z "$INNGEST_CLI_SHA256" ]]; then
  echo "ERROR: INNGEST_CLI_VERSION and INNGEST_CLI_SHA256 must be set (templated at build/cloud-init time)" >&2
  exit 1
fi
case "$INNGEST_CLI_ARCH" in
  amd64 | arm64) ;;
  *) echo "ERROR: INNGEST_CLI_ARCH must be amd64 or arm64 (got '$INNGEST_CLI_ARCH')" >&2; exit 1 ;;
esac

readonly INSTALL_PATH="/usr/local/bin/inngest"
readonly VERSION_FILE="/var/lib/inngest/version"
readonly UNIT_FILE="/etc/systemd/system/inngest-server.service"
# #11103: the resolve-after-refusal launcher the unit's ExecStart names. Named -launch (NOT
# -start): `inngest-server-start-REFUSED` is a live phone-home marker string below and a
# substring-colliding name would poison every grep anchor that reads it.
readonly LAUNCH_SCRIPT="/usr/local/bin/inngest-server-launch.sh"
readonly HEARTBEAT_UNIT="/etc/systemd/system/inngest-heartbeat.service"
readonly HEARTBEAT_TIMER="/etc/systemd/system/inngest-heartbeat.timer"
readonly HEARTBEAT_SCRIPT="/usr/local/bin/inngest-heartbeat.sh"
# #6556 Part 2: OnFailure target for inngest-heartbeat.service — a push-less, queryable-only
# oneshot that emits an ERR-priority `inngest-heartbeat` line when the heartbeat unit fails.
readonly HEARTBEAT_FAILURE_LOG_UNIT="/etc/systemd/system/inngest-heartbeat-failure-log.service"
readonly DOWNLOAD_URL="https://github.com/inngest/inngest/releases/download/${INNGEST_CLI_VERSION}/inngest_${INNGEST_CLI_VERSION#v}_linux_${INNGEST_CLI_ARCH}.tar.gz"
# In-place upgrade settle delay (DRAIN_SLEEP_SEC: the name is historical — nothing is drained).
# Not overridable on the ci-deploy sudo path (--preserve-env omits it); edit the default.
DRAIN_SLEEP_SEC="${DRAIN_SLEEP_SEC:-2}"

# Defense-in-depth: refuse to operate if the writable host paths are symlinks
# (CWE-367 TOCTOU; an attacker with pre-existing host write could substitute
# a symlink to redirect file writes). All three paths are bind-mounted from
# the host so this guards both fresh-host AND container-extracted execution.
for sensitive_path in /var/lib/inngest "$INSTALL_PATH" "$VERSION_FILE" /etc/default/inngest-server; do
  if [[ -L "$sensitive_path" ]]; then
    echo "ERROR: $sensitive_path is a symlink — refusing to operate (CWE-367)" >&2
    exit 1
  fi
done

log() { printf '[inngest-bootstrap] %s\n' "$*" >&2; }

# Idempotency short-circuit: when the server is already active AND the recorded
# version matches, skip the binary download/install + server unit write — but
# ALWAYS fall through to reconcile heartbeat units, env file, and daemon-reload.
# Without this, a bootstrap-script fix (e.g. PR #4123's doppler-run heartbeat
# wrap) stays masked indefinitely: the version match short-circuits before the
# unit writes, so the host runs the OLD unit shape even though the deployed
# image embeds the new script. Surfaced 2026-05-20 during the #4144 cascade —
# v1.0.1 image carried the heartbeat fix but every no-op redeploy skipped the
# unit reconcile, leaving inngest-heartbeat.service in `failed` with
# `curl: (3) URL rejected: Malformed input to a URL function`.
SKIP_BINARY_INSTALL=
if [[ -f "$VERSION_FILE" ]] && [[ "$(cat "$VERSION_FILE" 2>/dev/null || true)" == "$INNGEST_CLI_VERSION" ]]; then
  if systemctl is-active --quiet inngest-server.service 2>/dev/null; then
    log "inngest-server.service already active at $INNGEST_CLI_VERSION — skipping binary install, reconciling units"
    SKIP_BINARY_INSTALL=1
  fi
fi

if [[ -z "$SKIP_BINARY_INSTALL" ]]; then

# Detect in-place version upgrade (existing service running an older version).
# No `inngest pause`/`resume` verb exists (measured absent on v1.19.4, v1.45.1 and v1.53.0,
# #7463/#9219/#12787; v1.53.0's `inngest api pause-function` is not evaluated as a drain);
# the sleep is a settle delay, not a drain — nothing is quiesced before the restart,
# and a host replace never enters this block.
UPGRADE_FROM=""
if systemctl is-active --quiet inngest-server.service 2>/dev/null; then
  UPGRADE_FROM=$(cat "$VERSION_FILE" 2>/dev/null || echo "unknown")
  if [[ "$UPGRADE_FROM" != "$INNGEST_CLI_VERSION" ]]; then
    log "upgrade detected: $UPGRADE_FROM → $INNGEST_CLI_VERSION; ${DRAIN_SLEEP_SEC}s settle delay before binary replace"
    sleep "$DRAIN_SLEEP_SEC"
  fi
fi

# Download + SHA256 verify the pinned binary.
# /var/lib/inngest is SQLite's writable dir; the unit runs as `deploy` so the
# directory MUST be owned by deploy:deploy or SQLite returns CANTOPEN(14).
# Surfaced 2026-05-19 via #4017 substrate audit (PR-1 cron-daily-triage missed
# all scheduled fires — root cause one of five).
mkdir -p /var/lib/inngest
chown deploy:deploy /var/lib/inngest
chmod 0750 /var/lib/inngest
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT
TARBALL="$TMPDIR/inngest.tar.gz"

log "downloading $DOWNLOAD_URL"
curl -fsSL -o "$TARBALL" "$DOWNLOAD_URL"

ACTUAL_SHA=$(sha256sum "$TARBALL" | awk '{print $1}')
if [[ "$ACTUAL_SHA" != "$INNGEST_CLI_SHA256" ]]; then
  log "ERROR: SHA256 mismatch — expected $INNGEST_CLI_SHA256, got $ACTUAL_SHA"
  exit 1
fi
log "SHA256 verified: $ACTUAL_SHA"

tar -xzf "$TARBALL" -C "$TMPDIR" inngest
install -m 0755 "$TMPDIR/inngest" "$INSTALL_PATH"

fi  # end SKIP_BINARY_INSTALL guard — unit + heartbeat reconcile below always run

# Heartbeat ping script + service + 60s timer.
# The URL lives in $INNGEST_HEARTBEAT_URL — resolved at ExecStart time via
# `doppler run --config prd` (the project comes from DOPPLER_PROJECT in the
# EnvironmentFile below, #6555; same pattern as inngest-server.service above).
# The earlier shape relied on systemd's
# EnvironmentFile=/etc/default/inngest-server to provide the URL, but the
# substrate-fix in PR #4085 only writes DOPPLER_TOKEN / DOPPLER_CONFIG_DIR /
# DOPPLER_ENABLE_VERSION_CHECK into that file — INNGEST_HEARTBEAT_URL was
# silently empty and curl errored every 60s (#4116). Wrapping in `doppler run`
# collapses the env-injection class: Doppler prd is the single source of
# truth, no host-side materialization required.
#
# Indirecting through a script file rather than inlining the curl in
# ExecStart= keeps the URL out of systemd's journal (which logs resolved
# ExecStart= lines on some configurations). Defense-in-depth — the URL is
# also `sensitive = true` in the TF output.
cat > "$HEARTBEAT_SCRIPT" <<'HEARTBEATSCRIPTEOF'
#!/bin/sh
# Refuse to run under tracing (#7797, #10363): this body expands the heartbeat URL whose path is
# the credential, and `sh -x`/`set -x` would print it to stderr, which journald ships off-box. The
# guard tests the STATE ($-), works in dash (this script's interpreter), and stays above every
# expansion below. The message must stay value-free AND name-free: inngest.test.sh bans any
# logger/echo/printf line naming INNGEST_HEARTBEAT_URL.
case $- in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
# Posted to Better Stack every 60s by inngest-heartbeat.timer.
#
# LOG_TAG is a REAL assignment, never an inline tag literal in the logger call: the drift
# fixture at test/infra/vector-pii-scrub.test.sh:392-404 derives the expected
# SYSLOG_IDENTIFIER set from `^\s*(readonly\s+)?LOG_TAG="..."` across infra/*.sh. Its
# `logger -t` probe is heredoc-blind, so a literal would pull THIS file into the fixture's
# loop and yield NO tag -- hard-failing that fixture's exact-set equality.
LOG_TAG="inngest-heartbeat"
#
# --- #6617b: dark-arm rate limiter ---------------------------------------------------------
# Called from the dark arm rendered below, from the listener gate, and from the credential-refusal
# branch at the end of this body, each on its OWN stamp (the dark arm's render is deleted entirely on
# the live co-located host, but the gate and the refusal branch still call it there). It exists as a
# function rather than inline in the sed replacement because the replacement is a single
# `s|...|...|` expression with \n escapes -- readable logic does not survive in there.
#
# WHY rate-limit rather than emit once: the dark arm fires every 60s and each fire ships a row
# through Source 4 (no PRIORITY filter) -- ~1,440 rows/day of an unchanging message, against a
# ~25k/day quota. But "emit once per boot" or "emit only on transition" would make a DEAD
# pusher and a healthy deliberately-dark one produce the identical observation: nothing. That
# is the #6617 failure exactly, and ADR-117 names it -- a monitor that "goes silent exactly
# when someone ships a probe". Hourly keeps the positive control at ~1.7% of the row cost.
#
# FAILS OPEN, deliberately: if the stamp cannot be read or written (RuntimeDirectory missing,
# disk full) this returns 0 and the marker still ships. The degraded mode is then today's row
# volume -- loud and visible -- rather than a silently disarmed liveness signal. Quota is
# recoverable; a blind host is what this whole change exists to end.
#
# That guarantee needed one more case to actually hold. A FUTURE-DATED stamp is not a read or
# write failure, so none of the guards below caught it, and it failed CLOSED: boot before NTP
# writes `now+skew`; timesyncd then steps the clock BACK; `_now - _last` goes NEGATIVE, never
# reaches `>= _interval`, and the marker is suppressed for the whole skew duration. On a host
# whose liveness signal IS this marker, a clock correction would read as a dead pusher --
# ADR-117's "goes silent exactly when someone ships a probe", reintroduced through the stamp.
# `_last` is now clamped to `_now`, so a future stamp reads as "never emitted" and emits.
dark_arm_emit_due() {
  # Override exists for the test harness, which must supply a writable stamp path; production
  # takes the default, which inngest-heartbeat.service provisions via RuntimeDirectory=.
  _stamp="${INNGEST_HEARTBEAT_DARK_STAMP:-/run/inngest-heartbeat/dark.stamp}"
  _interval=${INNGEST_HEARTBEAT_DARK_INTERVAL:-3600}
  _now="$(date +%s 2>/dev/null || true)"
  # No usable clock -> emit. Never let a broken read suppress the marker.
  case "$_now" in '' | *[!0-9]*) return 0 ;; esac
  _last="$(cat "$_stamp" 2>/dev/null || true)"
  # A truncated/garbage stamp reads as "never emitted", not as "emitted just now".
  case "$_last" in '' | *[!0-9]*) _last=0 ;; esac
  # A stamp longer than 10 digits is not an epoch, and a zero-padded one is OCTAL in arithmetic (dash aborts the shell
  # with "Illegal number" on 08/09): strip the padding so a corrupted stamp reads as a number, never as a crash. This
  # function now also serves the credential-refusal branch, whose contract is exit 0 (a crash here would exit 2).
  [ "${#_last}" -le 10 ] || _last=0
  _z=${_last%%[!0]*}; _last=${_last#"$_z"}; : "${_last:=0}"
  # A stamp in the FUTURE (boot-before-NTP wrote now+skew, then timesyncd stepped back) reads
  # as "never emitted" too. Without this the subtraction goes negative and suppresses the
  # marker for the entire skew -- the one path where this function failed CLOSED.
  [ "$_last" -le "$_now" ] || _last=0
  [ "$(( _now - _last ))" -ge "$_interval" ] || return 1
  printf '%s' "$_now" > "$_stamp" 2>/dev/null || true
  return 0
}
#
# @@DARK_ARM@@ -- substituted at RENDER time by inngest-bootstrap.sh (see the render block
# just below): the skip branch on the dedicated host, EMPTY on the co-located web host.
#
# An absent INNGEST_HEARTBEAT_URL is NOT a curl no-op. `curl -fsS --max-time 10 ""` exits 2
# ("option : blank argument where content is expected" -- measured, #6536); unset behaved
# identically (since #9757 the shape guard at the end of this body refuses it first, reason=empty,
# still exit 2, so the web render stays loud). That is why this oneshot failed every 60s for 3 days (3,724 fires) on the dark
# host, and why inngest-host.tf's old "curl no-ops" claim was false. Same class as #4116.
#
# The dark host legitimately has NO url: inngest-host.tf:137-151 keeps one unambiguous pusher
# per monitor and provisions the URL out-of-band only AT cutover (op=arm). So skipping is
# correct THERE and only there. The co-located web host is TODAY'S live pusher and gets no
# arm at all -- an absent URL there is always a real fault and must stay loud.
@@DARK_ARM@@
#
# --- #7228: LISTENER GATE -------------------------------------------------------------------
# Everything above decides WHETHER THIS HOST SHOULD BEAT AT ALL. This decides whether it has
# anything to beat ABOUT, and it is the whole of #7228.
#
# The beat below (originally `curl "$INNGEST_HEARTBEAT_URL"`, now the stdin-config form) is fired by a 60s systemd timer: it proves a
# TIMER FIRED, and asserts nothing whatsoever about :8288. That is why one correctly-armed,
# correctly-scoped, unpaused monitor stayed GREEN for twelve days while the dedicated host
# served nothing and every app dispatch failed with ECONNREFUSED. The tempting fix -- give the
# dedicated host its own monitor -- mints a SECOND meaningless green; the monitor has to be
# gated on a listener or it is decoration.
#
# NOT DEDICATED-ONLY, DELIBERATELY. This heredoc is the shared renderer for both hosts, and both
# run inngest-server.service on loopback 127.0.0.1:8288 (:782). inngest-server-probe.sh already
# probes that exact URL from this same file. So the gate is meaningful on both, and on the
# co-located web host -- TODAY's live pusher, the one actually feeding the monitor -- it is what
# converts that monitor from "a timer fired" into "the scheduler serves".
#
# NO `curl -f`, and `-w '%{http_code}'` is the point: -f makes curl exit non-zero and print
# NOTHING on 4xx/5xx, collapsing every distinguishable failure into one empty string. Same
# classification web-zot-consumer-probe.sh documents. `|| true` keeps a curl failure from being
# the thing that decides -- the CODE decides, and a code we could not obtain is 000.
#
# QUOTA. The first draft of this comment argued the row "fires only while the listener is DOWN,
# which is an active outage someone is resolving" and left it unlimited. That premise is FALSE for
# the co-located web host in the intended POST-CUTOVER steady state, which is the state this whole
# programme is driving toward: the dark arm is rendered EMPTY there so there is no early exit; the
# web host's INNGEST_HEARTBEAT_URL lives in the `soleur` project and is never deleted by op=arm or
# op=rollback (both touch soleur-inngest only); and `quiesce inngest` stops inngest-server.service
# while leaving inngest-heartbeat.timer firing every 60s. URL present + no dark arm + no listener
# = one row every 60s, indefinitely. That is ~1,440 rows/day as a PERMANENT steady state -- the
# exact cost #6617b removed, and exactly the "indefinite HEALTHY steady state" the old comment
# claimed this was not. Measured headroom is ~5.1k/day against a ~19.9k baseline, so this alone
# would consume ~28% of what is left, and a cutover that lands on terminal `aborted` doubles it.
# So it is rate-limited on the SAME hourly stamp helper the dark arm uses, which already handles
# the boot-before-NTP skew case. ~24 rows/day per host in a sustained outage, and the row still
# says WHY the monitor went silent without an SSH (hr-no-ssh-fallback-in-runbooks).
INNGEST_HEALTH_URL="${INNGEST_HEARTBEAT_HEALTH_URL:-http://127.0.0.1:8288/health}"
health_code="$(/usr/bin/curl -gsS -m 5 -o /dev/null -w '%{http_code}' "$INNGEST_HEALTH_URL" 2>/dev/null || true)"
# curl prints nothing at all when it cannot even start. Normalize to the literal 000 so
# "no HTTP response" is a VALUE; an empty field reads as missing data on the Better Stack side.
[ -n "$health_code" ] || health_code=000
if [ "$health_code" != "200" ]; then
  # Rate-limited on its own stamp, independent of the dark arm's, so neither can suppress the
  # other: they answer different questions ("deliberately dark" vs "armed but not serving").
  if INNGEST_HEARTBEAT_DARK_STAMP="${INNGEST_HEARTBEAT_GATE_STAMP:-/run/inngest-heartbeat/gate.stamp}" dark_arm_emit_due; then
  logger -t "$LOG_TAG" "SOLEUR_INNGEST_HEARTBEAT_SUPPRESSED listener=no health_code=$health_code — refusing to beat: inngest does not serve /health on this host, so a beat would certify only that a timer fired (#7228). Absence-of-beat is the alarm."
  fi
  # The exit is OUTSIDE the rate limit: the limit governs the LINE only, never the DECISION, so a
  # suppressed log row can never convert a non-serving host into a beating one.
  exit 0
fi
# -g (--globoff): the URL is a BEARER capability. Without -g, a URL containing [ ] or
# { } makes curl print the FULL URL in its glob-parse error (`curl: (3) bad range in URL
# position N:` followed by the URL) — measured, curl 8.18 — which FR4's SyslogIdentifier
# now ships straight to Better Stack. -g disables globbing (we never glob) and the echo
# with it. Belt to cat-deploy-state.sh's braces: neither alone is sufficient. (Since #9757 the shape
# guard below refuses any value carrying [ ] { } before curl runs, so -g is defence in depth here.)
#
# #9757 / ADR-280: the URL's PATH is the credential, so it must not be a curl ARGUMENT either (argv is
# readable by every local user in /proc/<pid>/cmdline for the life of the child). It reaches curl on the
# stdin config (`--config -`) through a PIPE: this body is POSIX sh (dash on Ubuntu), so no process
# substitution and no [[ ]], and the repo's Rule E lint refuses a heredoc feeding the config. `printf` is a
# builtin, so the URL is never an argument of any process. There is no `exec` before curl (inside a
# pipeline it would only replace the pipeline's forked subshell, not this shell) and no pipefail: this line
# is the script's LAST command, so the script's status is the pipeline's, which is curl's, exactly as
# `exec curl` gave.
# `--disable` (first, so no ~/.curlrc is read) and `--noproxy '*'` confine the transport (lint Rule D); the
# host has no checkout, so this is the inline form of the shared library.
#
# The value is judged BEFORE any request, with no trimming: `https://` and then a non-empty rest of
# [A-Za-z0-9._~:/?&=%+-] only. The scheme is its own test (the class alone admits `http://x`) and the
# class is NEGATED (a positive pattern constrains only the first character, because `*` matches quotes
# and newlines). A quote, backslash or newline would otherwise add directives to the config grammar.
# LC_ALL=C pins bytewise matching: dash matches bytewise anyway, a busybox or bash `sh` would use locale
# ranges.
#
# A refusal makes zero requests and logs ONE value-free marker through the hourly limiter on its OWN
# stamp. EXIT STATUS (CTO-ruled, 2026-10-15): a present-but-malformed value (reason token_shape or
# control_char) exits 0 ON PURPOSE. The missed Better Stack beat IS the alarm (the monitors are armed and
# page within minutes, exactly as for the three web-1 probe scripts), and a non-zero exit would fire this
# unit's unlimited OnFailure ERR logger on every 60 s tick (the #6536 storm shape: at least ~2.9k rows/day,
# the ERR row on Source 4 plus the systemd failure row on Source 1, against Source 4 headroom as measured in
# #7228). Only `reason=empty` keeps exit 2 and so keeps that storm exposure BY CHOICE (pre-existing since
# #6536, a provisioning fault): the web render has no dark arm and an absent URL on the live pusher must stay
# loud, as curl's own blank-URL rejection (rc 2) was.
# The marker is assigned to a variable first so no logger line names the URL variable
# (inngest.test.sh bans exactly that shape).
LC_ALL=C
_hb_ok=
case $INNGEST_HEARTBEAT_URL in
  https://*)
    case ${INNGEST_HEARTBEAT_URL#https://} in
      ''|*[!A-Za-z0-9._~:/?\&=%+-]*) ;;
      *) _hb_ok=1 ;;
    esac ;;
esac
if [ -z "$_hb_ok" ]; then
  case $INNGEST_HEARTBEAT_URL in '') _hb_reason=empty ;; *[[:cntrl:]]*) _hb_reason=control_char ;; *) _hb_reason=token_shape ;; esac
  _hb_marker="SOLEUR_CREDENTIAL_REFUSED script=inngest-heartbeat reason=$_hb_reason var=INNGEST_HEARTBEAT_URL"
  if INNGEST_HEARTBEAT_DARK_STAMP="${INNGEST_HEARTBEAT_REFUSAL_STAMP:-/run/inngest-heartbeat/refusal.stamp}" dark_arm_emit_due; then
    logger -t "$LOG_TAG" "$_hb_marker"
  fi
  # The exit is OUTSIDE the rate limit (the limit governs the LINE, never the DECISION).
  case $_hb_reason in empty) exit 2 ;; esac
  exit 0
fi
printf 'url = "%s"\n' "$INNGEST_HEARTBEAT_URL" | /usr/bin/curl --disable --noproxy '*' -gfsS --max-time 10 --config - >/dev/null
HEARTBEATSCRIPTEOF
chmod 0755 "$HEARTBEAT_SCRIPT"

# @@DARK_ARM@@ render begin (#6536)
# Host identity is resolved into DIFFERENT ARTIFACTS at render time, never shipped into the
# script for a runtime `if`. This is the house pattern already used twice in this file:
# `sed -i 's|@@HOST_NAME@@|...|'` on the Vector config below, and @@FLIP_GUARD_EXECSTARTPRE@@
# on inngest-server.service above ("ON THE DEDICATED HOST ONLY (empty on the co-located web
# host)"). The consequence is the point: the LIVE co-located pusher's script has NO exit-0
# branch to reach, so masking a real fault there is structurally unreachable, not merely gated.
#
# Deliberately NO INNGEST_CUTOVER_FLIP case: url-presence is sufficient (op=arm writes the URL
# at G4 BEFORE flip=armed at G5), and an 8-state FSM that ADR-100 owns -- and
# inngest-cutover-flip.sh implements once -- must not be copied a third time into a 20-line
# liveness probe. A fail-closed `*)` arm would reintroduce this very bug: a future #6178 state
# would land in it, exit 1 on a dark host, and restore the 60s storm.
#
# The heredoc above MUST stay QUOTED. The tempting way to render this sentinel is to unquote
# it so the shell expands at bootstrap -- that would ALSO expand $INNGEST_HEARTBEAT_URL into
# /usr/local/bin/inngest-heartbeat.sh, a 0755 WORLD-READABLE file, writing the bearer
# capability to disk in plaintext and defeating the script-indirection control at :156-159.
# AC3's canary asserts the script's runtime OUTPUT, not the file's CONTENTS, so AC3 would
# pass while the secret sat on disk. `sed -i` on the quoted heredoc is the only safe render.
# Both seds anchor on the STANDALONE sentinel line (^...$). An unanchored `s|@@DARK_ARM@@|`
# also rewrites the sentinel's own mention inside the comment above, corrupting the script --
# caught by the sh -n leg of the render test.
if [[ "$DOPPLER_PROJECT" == "soleur-inngest" ]]; then
  # #6617b: the logger call is now gated on dark_arm_emit_due (hourly), NOT on any state
  # transition -- see that function. `exit 0` stays OUTSIDE the gate: the storm fix from #6536
  # is that an absent URL must never reach curl, and that is independent of whether this
  # particular fire is the one that logs.
  sed -i 's|^@@DARK_ARM@@$|if [ -z "$INNGEST_HEARTBEAT_URL" ]; then\n  if dark_arm_emit_due; then\n    logger -t "$LOG_TAG" "url_present=no — no heartbeat URL provisioned; skipping ping (hourly rate-limited, #6617b)"\n  fi\n  exit 0\nfi|' "$HEARTBEAT_SCRIPT"
  log "inngest-heartbeat: dark arm RENDERED (DOPPLER_PROJECT=$DOPPLER_PROJECT) — an absent URL skips the ping and logs why, hourly"
else
  sed -i '/^@@DARK_ARM@@$/d' "$HEARTBEAT_SCRIPT"
  log "inngest-heartbeat: dark arm OMITTED (DOPPLER_PROJECT=$DOPPLER_PROJECT) — live pusher; an absent URL stays loud (guard refusal reason=empty, exit 2)"
fi
# @@DARK_ARM@@ render end

# Resolve the doppler binary path at bootstrap time. cloud-init installs to
# /usr/local/bin/doppler (the `chmod +x /usr/local/bin/doppler` step in
# cloud-init.yml); inngest-server.service:137 hardcodes /usr/bin/doppler.
# Interpolating `command -v` here avoids inheriting that latent path
# discrepancy in the heartbeat unit.
DOPPLER_BIN="$(command -v doppler 2>/dev/null || true)"
if [[ -z "$DOPPLER_BIN" ]]; then
  log "ERROR: doppler CLI not found on PATH — cloud-init must install /usr/local/bin/doppler before inngest-bootstrap"
  exit 1
fi

cat > "$HEARTBEAT_UNIT" <<'HEARTBEATEOF'
[Unit]
Description=Inngest server heartbeat ping to Better Stack
After=network-online.target
# #6556 Part 2: on failure, fire a push-less oneshot that emits an ERR-priority
# `inngest-heartbeat` line so a unit failure is READABLE off-box (no SSH). Before this, a
# heartbeat failure surfaced only as the SYSLOG_IDENTIFIER=systemd "Failed to
# start" journal row (the #6551 signature — since explained and positively controlled by
# #9963: Source 1's PRIORITY<=4 OR-arm carries it); now it also ships on the
# inngest-heartbeat channel.
OnFailure=inngest-heartbeat-failure-log.service
# SKIP-VS-FAIL (#9962, the #9939 pattern): /etc/default/inngest-server is a late-runcmd write and
# the 60s timer fires from boot — an absent file must SKIP the start (one "skipped, unmet
# condition check" notice), never FAIL it into the every-60s storm + OnFailure ERR rows. The
# EnvironmentFile= line stays unprefixed: once a start IS attempted, an absent file still fails
# the unit — the fail-closed contract is retained. A skipped heartbeat is a MISSING heartbeat:
# on this host the designed-dark signal is the web-1-fed inngest_consumer beat (the
# missing-ping monitor pings nothing only while a beat never landed — the dark arm means that
# alarm's arm state is an operator-runbook step, so the consumer beat is the channel that
# pages either way).
ConditionPathExists=/etc/default/inngest-server

[Service]
Type=oneshot
User=deploy
Group=deploy
# Doppler CLI calls os.UserHomeDir() during init even when DOPPLER_CONFIG_DIR
# is set in the env file. Running as root with no HOME triggers
# "Doppler Error: $HOME is not defined". User=deploy gets HOME=/home/deploy
# automatically, matching inngest-server.service's hardening pattern.
# Surfaced 2026-05-20 once #4204's reconcile gate exposed the new unit shape.
EnvironmentFile=/etc/default/inngest-server
# #6536 ROUND 2 — this line is why the unit failed, and its absence is what 3,724 fires were.
# MEASURED on the fresh host (the FIRST thing the SyslogIdentifier= channel below ever
# shipped): `Doppler Error: open /tmp/.doppler/.doppler.yaml.XXXX: permission denied`.
#
# The env file above sets DOPPLER_CONFIG_DIR=/tmp/.doppler for EVERY doppler-wrapped unit.
# That path is only safe under PrivateTmp: cloud-init-inngest.yml's boot isolation
# self-check runs `doppler secrets` as ROOT (with HOME=/root and the same
# DOPPLER_CONFIG_DIR, cloud-init-inngest.yml:212/226/289), so /tmp/.doppler exists
# ROOT-OWNED from first boot. A unit with a PRIVATE /tmp never sees it and the CLI
# recreates it as `deploy`; this unit shared the host /tmp and could not write there, so
# `doppler run` died BEFORE exec -- the ping script never ran at all. Both siblings
# (inngest-server, vector) already set this; the heartbeat was the lone omission, which is
# exactly why they work and it did not.
#
# The #6536 plan REFUTED this hypothesis (H3) on reasoning: "they use different /tmps and
# cannot collide" + "nothing mkdirs /tmp/.doppler; the CLI creates it lazily as deploy".
# Both halves are false. The collision is not heartbeat-vs-sibling, it is
# heartbeat-vs-ROOT's-boot-self-check; and the CLI creates it lazily as ROOT, before this
# unit's first fire. It also explains the onset the plan could not attribute (13:00:38Z =
# the host's boot, not a deploy): this unit has failed since its very first fire.
# Do NOT remove without moving DOPPLER_CONFIG_DIR off the shared /tmp.
PrivateTmp=true
# #6617b: the dark arm's hourly rate limiter keeps its last-emit stamp at
# /run/inngest-heartbeat/dark.stamp (and the listener gate and the credential refusal keep gate.stamp
# and refusal.stamp in the same directory). This unit runs User=deploy and /run is root-owned 0755,
# so deploy cannot create anything there directly -- without RuntimeDirectory= the stamp write
# fails on every fire, the limiter never engages, and the quota fix is a silent no-op.
# PrivateTmp=true above does NOT cover /run, so this is the right mechanism (and /tmp is
# already spoken for by the DOPPLER_CONFIG_DIR collision documented above).
# RuntimeDirectoryPreserve=yes is equally load-bearing: this is a Type=oneshot, so systemd
# tears the directory down the moment ExecStart returns -- taking the stamp with it and
# restoring the 60s storm this rate limit removes.
RuntimeDirectory=inngest-heartbeat
RuntimeDirectoryPreserve=yes
# #6536: WITHOUT this, systemd derives SYSLOG_IDENTIFIER from the ExecStart basename ->
# "doppler", which matches ZERO vector.toml sources. The unit's own stderr (doppler's AND
# curl's) then never leaves the host: the issue's _SYSTEMD_UNIT='inngest-heartbeat.service'
# query returned zero rows for exactly this reason -- not a Better Stack retention gap.
# Retagging onto the "inngest-heartbeat" channel (vector.toml Source 4, which carries NO
# PRIORITY filter and so admits this unit's PRIORITY-6 output) is what makes the
# "no row at all + unit failed" signature readable off-box, with no SSH.
# This line is what made the PrivateTmp defect above diagnosable in 2 minutes, off-box,
# after 3 days of a blind 60s storm. It earned its keep before the fix it shipped with did.
SyslogIdentifier=inngest-heartbeat
ExecStart=@@DOPPLER_BIN@@ run --config @@DOPPLER_CONFIG@@ -- @@HEARTBEAT_SCRIPT@@
HEARTBEATEOF

# #7695: the delimiter above is QUOTED, so nothing in the unit body is expanded or
# executed at render time. The two values the unit genuinely needs are substituted here by
# sentinel -- the house pattern already used for @@DARK_ARM@@ and @@HOST_NAME@@. Both seds match
# the sentinel as a SUBSTRING (it sits mid-line inside ExecStart=, so unlike the standalone
# @@DARK_ARM@@ line above it cannot be ^...$-anchored) and use | as the delimiter because both
# values are absolute paths. The @@ residual check below is not ceremony: an & in a substituted
# path expands to the whole match and corrupts it at exit 0, which set -e does not catch.
sed -i "s|@@DOPPLER_BIN@@|${DOPPLER_BIN}|; s|@@HEARTBEAT_SCRIPT@@|${HEARTBEAT_SCRIPT}|; s|@@DOPPLER_CONFIG@@|${DOPPLER_CONFIG}|" "$HEARTBEAT_UNIT"
# Refuse to install a unit still carrying an unsubstituted sentinel: a half-rendered
# ExecStart= would fail at systemd start with a message about a literal @@ path, which is
# exactly the class this file already learned to make diagnosable off-box.
if grep -qF '@@' "$HEARTBEAT_UNIT"; then
  log "ERROR: inngest-heartbeat.service still carries an unsubstituted sentinel after render"
  exit 1
fi

# #6556 Part 2 — the OnFailure target for inngest-heartbeat.service. Non-templated (ONE
# consumer, so no `@`/%i template — cf. cron-egress-alarm@ which earns its template from two
# consumers) and rendered as a bootstrap heredoc like every other inngest unit (no standalone
# tracked file, no server.tf delivery entry, no separate pinning test). Quoted delimiter — the
# body is fully literal (no shell expansion). Loaded by the daemon-reload below; NOT enabled
# (systemd triggers it via the heartbeat unit's OnFailure=, not a [Install] wants).
cat > "$HEARTBEAT_FAILURE_LOG_UNIT" <<'FAILLOGEOF'
[Unit]
Description=Log an ERR-priority marker when inngest-heartbeat.service fails (#6556)
# QUERYABLE, NOT ALARMING. This oneshot emits a single ERR line on the inngest-heartbeat
# Vector -> Better Stack channel (vector.toml Source 4) so a heartbeat-unit failure is readable
# off-box with NO SSH — it turns the failure systemd emits as a SYSLOG_IDENTIFIER=systemd
# "Failed to start" row (the #6551 signature) into a row that also ships under the unit's
# own tag. That systemd row is no longer un-shippable: it rides Source 1's
# include_matches.PRIORITY arm under OR-over-fields matching — the #9939 storm proved it,
# #9963 pins it — but this tagged re-emit stays belt-and-braces so the failure is
# queryable under inngest-heartbeat where the rest of the channel's evidence lives.
#
# It deliberately does NOT push to any monitor. One-unambiguous-pusher-per-monitor
# (inngest-host.tf:137-171): the LIVE co-located pusher's alarm IS the Better Stack heartbeat
# MONITOR (missing pings redden it in ~90s); the dark host has no monitor push by design.
# POST-CUTOVER this stays correct — once the dedicated host BECOMES the live pusher, the
# monitor's missing-pings alarm covers it and this log line remains the diagnostic. Do NOT
# "complete" this unit by adding a monitor push.

[Service]
Type=oneshot
# Reuse the existing Source 4 tag (vector.toml) — no new allowlist entry, no fresh quota decision.
SyslogIdentifier=inngest-heartbeat
# Unwrapped `logger` (absolute /usr/bin form), NO `doppler run` wrapper: this unit emits only a fixed marker and needs no
# secrets. A `doppler run --project …` wrapper would hardcode a project (WRONG on the
# soleur-inngest host) and re-introduce the exact project-resolution surface #6555 removes.
ExecStart=/usr/bin/logger -t inngest-heartbeat -p err "inngest-heartbeat.service entered failed state (OnFailure) — the 60s ping failed; see the preceding inngest-heartbeat lines for the underlying ping error (#6556)"
FAILLOGEOF

# AccuracySec=1s added by #6537. systemd's default is 1 MINUTE, so this timer fires anywhere in
# [elapse, elapse+60s] — an interval of 60s+delta, structurally bounded at 120s, against
# inngest_prd's 60s period + 30s grace (a 90s deadline). Measured A/B on this exact unit shape:
# unset drifted 60.0s / 62.0s / 72.6s / 66.5s; AccuracySec=1s held 61.0s +/- 16ms. This monitor is
# live and up today on margin, not by design — systemd's coalescing offset derives from the BOOT
# ID, so today's greenness is evidence about this boot only and is re-rolled by every host
# replace. Takes effect on the next inngest-host-replace; harmless until then.
# (Persistent=true below is a no-op for a monotonic timer — it only applies to OnCalendar — but is
# left as-is: removing it is unrelated to this fix.)
cat > "$HEARTBEAT_TIMER" <<'TIMEREOF'
[Unit]
Description=Run Inngest heartbeat every 60s
# SKIP-VS-FAIL (#9962): a condition on the TIMER is evaluated at activation — an abort-host
# never arms the 60s tick against a missing /etc/default/inngest-server at all. A timer skipped
# this way stays unarmed for the boot's life (systemd does not re-evaluate); re-entry is the
# bootstrap `enable --now` on the next provision run or a reboot with the file present.
ConditionPathExists=/etc/default/inngest-server

[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
AccuracySec=1s
Persistent=true

[Install]
WantedBy=timers.target
TIMEREOF

# --- #6617a (A4): POSITIVE liveness marker for inngest-server -------------------------
# The dedicated host is deny-all-public with no SSH: the ONLY evidence that inngest-server
# is actually serving is what it ships off-box. Every existing signal is an ABSENCE signal
# (no heartbeat push, no journal line), and #6617 is the lesson that absence is not
# evidence — a dead probe and a healthy quiet host are the same row count: zero.
#
# TWO properties are load-bearing, and each one is a defect this repo has already paid for:
#
# 1. EMITTED UNCONDITIONALLY, BEFORE ANY CLASSIFICATION (ADR-117 / #6537). There is no `if`
#    in front of the `logger` call below and there must never be one. The tempting shape —
#    "only log when something is wrong" — is precisely what ADR-117 describes as a monitor
#    that "goes silent exactly when someone ships a probe": it deletes the positive control,
#    after which silence means either health or death and nothing can tell them apart.
#
# 2. DISCRIMINATING FIELDS, IN ONE EVENT. A boolean/OK-vs-not marker reproduces #6617 one
#    layer up: you would learn the probe ran and still not know WHY the server was down.
#    The fields are gathered first and shipped in a SINGLE logger call so one row is
#    self-sufficient — no correlating across rows that Better Stack may interleave or drop:
#      http_code    — including the literal 000 (curl could not connect at all), which is
#                     the single most diagnostic value here and the one a naive
#                     `curl -f && logger` shape silently discards
#      vector_active/redis_active — is the SHIPPER dead, or the SERVER? #6536 burned 3 days
#                     on exactly this ambiguity
#      uptime_s     — discriminates "never came up after boot" from "died later"
#      boot_id      — ties rows to one boot; a host replace re-rolls it, so it is how you
#                     tell a fresh host's first probe from the previous host's last one
#      image_ref    — WHICH bootstrap image produced this host (CF-3: vector.toml and this
#                     very script are OCI-baked, so "the fix is on main" never implied "the
#                     fix is on the host"; #6539 measured two releases that carried none of
#                     the fix they were dispatched for)
#
# Runs as root but wraps NO doppler: it needs no secrets (a bare `logger` + `curl` to
# loopback), so it inherits neither the $HOME-is-not-defined trap nor the
# DOPPLER_CONFIG_DIR/PrivateTmp collision that cost #6536 three days. If a future edit adds
# `doppler run` here, it MUST also set Environment=HOME=/root.
readonly PROBE_SCRIPT="/usr/local/bin/inngest-server-probe.sh"
readonly PROBE_UNIT="/etc/systemd/system/inngest-server-probe.service"
readonly PROBE_TIMER="/etc/systemd/system/inngest-server-probe.timer"

# Quoted delimiter: the body is fully literal. Unquoting it would expand $http_code et al at
# BOOTSTRAP time (yielding an empty-field marker that always reads healthy) and would break
# curl's `%{http_code}` writeout — the same quoted-heredoc discipline as the heartbeat script.
cat > "$PROBE_SCRIPT" <<'PROBESCRIPTEOF'
#!/bin/sh
# Positive liveness marker for inngest-server (#6617a). Fired by inngest-server-probe.timer.
#
# LOG_TAG is a REAL assignment, never an inline literal in the logger call — same drift-fixture
# contract as inngest-heartbeat.sh. The matching Source 4 allowlist entry is in vector.toml;
# journald-config.test.sh asserts BOTH sides, because Source 4 is exact-value equality and a
# one-sided change is a silent no-op.
LOG_TAG="inngest-server-probe"

# DRIFT-PINNED (#8015). Byte-identical to the registry probe's FUNCTIONS_GQL_QUERY and to the
# copy inlined in inngest-cutover-flip.sh; inngest-cutover-flip.test.sh pins all three. At COLUMN
# ZERO deliberately -- that pin greps `^readonly FUNCTIONS_GQL_QUERY=`, so an indented copy inside
# this heredoc would be invisible to it and the pin would be vacuous for this file.
#
# THE PROBE SCRIPT IS NAMED NOWHERE IN THIS FILE, AND THAT IS AN INVARIANT, not an oversight.
# cutover-inngest-workflow.test.sh enforces disjointness: that script is delivered to the WEB host
# and must be ABSENT from every OCI bake surface, which is exactly why the query text is inlined
# here rather than sourced. The guard is a `grep -qF` over this file, so writing the filename even
# in a COMMENT trips it -- which it did, on the first draft of this block.
readonly FUNCTIONS_GQL_QUERY='query RegistryProbe { functions { id slug triggers { type value } } }'
# #12742 probe_schema=10: the SDK-sync probe's own query — column zero for the same reason as
# FUNCTIONS_GQL_QUERY above (the drift pin greps `^readonly`, an indented copy is invisible).
# `apps { url error }` reads the server's OWN pollSDKs state: `error` is refreshed by the
# server's poll loop, which re-pings only errored rows (#12787), so the row reports the verdict
# of the last attempt made, not of a fresh one, and
# `url` names what the server actually registered (rationale: the gather block below).
readonly SDK_SYNC_GQL_QUERY='query SdkSyncProbe { apps { url error } }'

# --- gather (never branch on the results before the emit below) ---
# `|| true` on every capture: this probe must ALWAYS reach its logger call. A non-zero curl
# under a future `set -e`, or a missing systemctl, must degrade a FIELD, never the event.
http_code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1:8288/health 2>/dev/null || true)"
# curl writes 000 for "no HTTP response at all" but prints nothing when it cannot even start;
# normalize both to the literal 000 so "could not connect" is a VALUE, not an empty field that
# reads as missing data.
[ -n "$http_code" ] || http_code=000
vector_active="$(systemctl is-active vector.service 2>/dev/null || true)"
redis_active="$(systemctl is-active inngest-redis.service 2>/dev/null || true)"
server_active="$(systemctl is-active inngest-server.service 2>/dev/null || true)"
[ -n "$vector_active" ] || vector_active=unknown
[ -n "$redis_active" ] || redis_active=unknown
[ -n "$server_active" ] || server_active=unknown
uptime_s="$(cut -d. -f1 /proc/uptime 2>/dev/null || true)"
[ -n "$uptime_s" ] || uptime_s=unknown
boot_id="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)"
[ -n "$boot_id" ] || boot_id=unknown
# Written by cloud-init-inngest.yml immediately after the OCI pull, from the SAME digest-pinned
# $IREF the bootstrap was extracted from. Absent on the co-located web host (whose IREF is
# reassigned at runtime by the zot arm) -> `unknown`, which is honest rather than wrong.
#
# Named image_REF, not image_sha: cloud-init-inngest.yml writes INNGEST_BOOTSTRAP_IMAGE=$IREF,
# and $IREF is the FULL reference -- `ghcr.io/jikig-ai/soleur-inngest-bootstrap:v1.1.24@sha256:
# 6cdaa63...` -- not a bare digest. A Better Stack consumer keying on `image_sha=sha256:` would
# match nothing forever, which is the silent-gap class this probe exists to close. The full ref
# is also the MORE useful value (registry + tag + digest in one field); only the name was wrong.
image_ref="$(sed -n 's/^INNGEST_BOOTSTRAP_IMAGE=//p' /etc/default/soleur-inngest-image 2>/dev/null | head -1 || true)"
[ -n "$image_ref" ] || image_ref=unknown
# #12742: free-text values are row-tokenization hostile — a value carrying ` registry_fns=5 `
# re-parses the space-separated emit as an EXTRA registry_fns field and can mask a real
# registry_fns=0 from the alert. Confine every free-text field to the row charset, same
# contract data_mount_devid's whitespace guard states: fix the data at bind time so EVERY
# key=value consumer (host-state, heartbeat classifier, the alert) is protected at once.
image_ref="$(printf '%s' "$image_ref" | tr -c 'A-Za-z0-9_:.@/+-' '_')"

# --- #7228: three fields whose absence cost this incident the most time -----------------
# WHICH HOST IS THIS. 1,459 of the 1,839 rows naming inngest-server.service in a 72h window
# came from the CO-LOCATED web host, so a substring query over the shared source table returns
# healthy-looking rows FROM THE WRONG HOST and manufactures a false all-clear — the #7228 title
# ("health probe certified a different server") reproduced one layer down, in the telemetry.
# This field makes a row self-identifying instead of depending on the reader field-isolating
# correctly. Hetzner IMDS only, deliberately: cat-deploy-state.sh's resolve_host_id() falls back
# to /etc/machine-id and must HASH it, because machine-id(5) says the value is confidential and
# this row's destination is a third-party vendor. Rather than carry that obligation into a
# POSIX-sh heredoc, an unreachable IMDS degrades to `unknown` — honest, and never a leak.
# (Fourth site to resolve a host id; cat-deploy-state.sh:32 names a 4th copy as the #6465
# extraction trigger. Not a copy of that bash helper — no machine-id arm, no hashing — but the
# same question, so it belongs on that ticket rather than being extracted mid-incident.)
instance_id="$(curl -sf --max-time 3 http://169.254.169.254/hetzner/v1/metadata/instance-id 2>/dev/null || true)"
case "$instance_id" in '' | *[!0-9]*) instance_id=unknown ;; *) instance_id="hetzner-$instance_id" ;; esac

# WHAT IS ACTUALLY RUNNING. inngest.tf pins a version; whether the host runs it is a DIFFERENT
# claim, and only the host can answer it. A replace that silently landed an older image is
# indistinguishable from a healthy one without this.
# Bounded: `inngest version` can perform an update check, and this runs BEFORE the probe's
# unconditional emit — an unbounded stall here silently stops the hourly positive control, which
# is indistinguishable from a dead host (the #6617a failure this marker exists to close).
cli_version="$(timeout 10 /usr/local/bin/inngest version 2>/dev/null | head -1 || true)"
[ -n "$cli_version" ] || cli_version=unknown
# #12742: same free-text sanitize as image_ref above — `inngest version` output is not
# guaranteed single-token, and a space-bearing value corrupts every key=value consumer.
cli_version="$(printf '%s' "$cli_version" | tr -c 'A-Za-z0-9_:.@/+-' '_')"

# WHY THE SERVER IS NOT RUNNING, when it is not. inngest-server-flip-guard.sh refuses EVERY
# prod-URI start on a flag outside {armed, flipping, flushed, done}, so this field is the
# difference between "the host is broken" and "the host is refusing on purpose". During this
# incident the flag sat at `rollback` — outside the allowlist — and nothing off-box could say
# so. Read from Doppler rather than the local state slot because Doppler is what the guard
# itself reads; the slot records the FSM's last write, which is a different question.
# doppler's stderr is discarded, never shipped: this row's tag is allowlisted, so raw stderr
# from a credentialed CLI would be a route from the token's own error text to Better Stack.
cutover_flag="$(timeout 10 doppler secrets get INNGEST_CUTOVER_FLIP --project soleur-inngest --config "$DOPPLER_CONFIG" --plain 2>/dev/null || true)"
cutover_flag="$(printf '%s' "$cutover_flag" | tr -d '[:space:]')"
[ -n "$cutover_flag" ] || cutover_flag=unknown

# --- #7695: the /mnt/data store facts the recut gate decides on ---
# Guard 2 clears a DESTRUCTIVE volume recut only on a MEASURED-EMPTY store, so `0` IS the
# clearance condition and a field degrading to `0` would authorize the destroy it was meant
# to withhold. Hence `n/a` (does not apply on this host) and `__UNREADABLE__` (applied, could
# not be answered) — neither is ever `0`.
#
# THE ROLE TEST IS THE DOPPLER PROJECT, NOT THE MOUNT. An earlier revision gated on "is
# /mnt/data a mountpoint" and asserted in this comment that the web host has no /mnt/data.
# That is FALSE: cloud-init.yml mounts the WORKSPACES volume there, so the mountpoint test is
# true on BOTH hosts and does not discriminate. On web-1 it would have walked every user's
# repository tree hourly and shipped the aggregate byte count off-box. DOPPLER_PROJECT is this
# codebase's canonical dedicated-vs-web discriminator (`soleur-inngest` vs `soleur`; the
# dedicated-only arms above gate on the same value), and the units receive it via
# EnvironmentFile=/etc/default/inngest-server.
#
# NO `if` HERE: ADR-117 forbids branching before the unconditional emit below.
#
# EVERY CALL IS BOUNDED. This probe is the hourly positive liveness control, and a stall
# before the emit loses the whole row — including vector_active and the Vector-down fallback.
# `du` on a sick block device blocks in D-state and `redis-cli` has no default deadline, so an
# unbounded call here goes dark exactly when the disk is the thing being measured.
probe_schema=10
data_mount="${PROBE_DATA_MOUNT:-/mnt/data}"
latch_dir="${PROBE_LATCH_DIR:-${data_mount}/inngest-cutover}"

host_role=web
[ "${DOPPLER_PROJECT:-}" = soleur-inngest ] && host_role=dedicated

data_mount_src=n/a
data_bytes=n/a
flush_latched=n/a
redis_keys=n/a
# Mirrors redis_keys: the emit below is UNCONDITIONAL, so every field it names must be bound
# on every path. An unbound one renders as the empty string and silently drops the field.
redis_key_patterns=n/a
# Same reason: the emit is unconditional, so this must be bound on EVERY path.
redis_expires=n/a
# #8017/#8015 probe_schema=8. Same unconditional-emit contract as every field above: bound here
# so no code path can leave one of them unset and silently drop a field from the row.
data_mount_devid=n/a
data_mount_base=n/a
registry_fns=n/a
# #8525 probe_schema=9. Same unconditional-emit contract as every field above: bound here so no
# code path can leave it unset and silently drop a field from the row. `n/a` = the question does
# not apply on this host (web role); `__UNREADABLE__` = it applied and could not be answered.
data_luks=n/a
# #12742 probe_schema=10. Same unconditional-emit contract: `n/a` = the question does not
# apply on this host (web role); `__UNREADABLE__` = it applied and could not be answered.
# sdk_sync is ok | error | no_apps (measured). sdk_app_url is `<url>!<ok|error>` entries joined
# by `,` (capped, `,+<n>` = n more), or `none` = measured, the server lists zero apps.
sdk_sync=n/a
sdk_app_url=n/a

case "$host_role" in
dedicated)
  # A non-mountpoint is NOT "an empty store" — it is an unanswered question, and the gate must
  # never read it as clearance.
  data_mount_src="$(timeout 5 findmnt -no SOURCE "$data_mount" 2>/dev/null | head -1 || true)"
  [ -n "$data_mount_src" ] || data_mount_src=__UNREADABLE__

  # ── #8017 probe_schema=8: an identity the gate can actually compare ────────────────────────
  # G14 compared this field -- findmnt's KERNEL device name, e.g. /dev/sdb -- against a
  # /dev/disk/by-id/... path. /proc/self/mountinfo records the resolved target, never the
  # symlink, so that arm was UNREACHABLE: only the /dev/mapper/inngest-redis arm could ever
  # match, and that device does not exist until the recut G14 gates. Every dispatch returned
  # mount_mismatch. The gate runs off-host and cannot readlink this host's /dev, so the host
  # resolves and emits the identity instead.
  #
  # PLACED ABOVE the inner `case "$data_mount_src"` deliberately. That case's __UNREADABLE__ arm
  # binds three fields and falls through everything else -- which is how redis_key_patterns and
  # redis_expires legitimately keep their `n/a` default on that path. A resolution block inside
  # its `*)` sub-arm would leave data_mount_devid=n/a on a host_role=dedicated row: the WEB-arm
  # sentinel on a dedicated row, which G14 would then refuse while pointing at the volume
  # attachment. Bound once, here, on every dedicated path.
  byid_dir="${PROBE_BYID_DIR:-/dev/disk/by-id}"
  case "$data_mount_src" in
  __UNREADABLE__)
    # Nothing mounted. `__UNREADABLE__` on devid has exactly TWO producers, and data_mount_src --
    # emitted since schema 7 -- is what tells them apart:
    #   src=__UNREADABLE__                  -> no mount at all (this branch)
    #   src=/dev/sdb, base=__UNREADABLE__   -> the lsblk/readlink resolution itself broke
    # The wrong-device case is NOT in that collision: it emits __NOMATCH__, which is already a
    # distinct value. (An earlier revision of this comment called it a three-way collision and
    # justified data_mount_base by it -- the line directly below it, naming __NOMATCH__, refuted
    # that. base is kept for a narrower reason: on the __NOMATCH__ path it is the only field
    # naming the backing kernel device, which separates "failed open onto the root disk" from
    # "attached to some other volume".)
    data_mount_devid=__UNREADABLE__
    data_luks=__UNREADABLE__
    ;;
  *)
    # `lsblk -s` walks the INVERSE tree: through a device-mapper node to its backing device AND
    # through a partition to its parent disk, in one documented flag. util-linux -- the same
    # package as the findmnt above, which the live host demonstrably runs.
    #
    # THE INVARIANT, stated for the command that actually ships: `-nso` (NO `-d`) prints the full
    # child->parent chain, so the base device is the LAST non-empty row. Do NOT "simplify" this to
    # `-nsdo NAME` plus a first-non-empty read: that inverts the rule and yields the dm node or the
    # partition instead of the base disk, which resolves to __NOMATCH__ and refuses forever. The
    # `-d` measurement recorded in this branch's phase-0 notes is about that OTHER form.
    # COUNT THE LEAVES, do not assume one. `lsblk -s` on md/RAID or multipath emits a FORKED
    # inverse tree -- two ancestors at the SAME depth -- and a last-non-empty read picks one
    # ARBITRARILY. Measured against the real probe body with `md0` over `sdb`+`sdc`, each carrying
    # its own Hetzner alias: the emitter reported base=sdc and devid=scsi-0HC_Volume_777777777,
    # a confident pin naming a volume the mount is NOT on. G14 then compares that against the
    # dispatch's expected id, so an arbitrarily-picked leaf that happens to match would clear a
    # destructive recut against the wrong physical device.
    #
    # This is the by-id half's own discipline applied to the other side of the same function: that
    # half already COUNTS (`_devid_hits` -> __AMBIGUOUS__) rather than asserting single-valuedness.
    # No current topology forks (cloud-init builds one volume, no partition table, no md) -- but
    # "does not arise today" describes one layout, and this block already handles the partition
    # case for exactly that reason.
    #
    # Depth = leading bytes before the first alphanumeric (lsblk's tree prefix). Only RELATIVE
    # depth is compared, so a byte-oriented awk and a multibyte-aware one agree.
    # -i (--ascii) is load-bearing, not cosmetic. lsblk indents with box-drawing glyphs by
    # default, and the continuation under a NON-last sibling is U+2502 + space (4 bytes) while
    # the last sibling gets two plain spaces (2 bytes). A byte-oriented depth therefore differs
    # between two nodes at the same LOGICAL depth, which is how the previous revision of this
    # awk returned a confident `sdb` for an md0 spanning sdb+sdc -- while the SAME tree in ASCII
    # returned __AMBIGUOUS__. The probe unit sets no LANG/LC_ALL, so which one shipped was a
    # property of the host locale. -i collapses every prefix segment to a fixed 2 bytes.
    #
    # COUNT THE LEAVES, and mean it. The previous revision counted nodes at the maximum depth,
    # which is a different set: in a fork where one leg is partitioned and the other is not
    # (md0 -> {sdb1 -> sdb, sdc}), the only node at max depth is sdb, so it pinned sdb
    # confidently while the mount spans both. A row is a leaf when the next row is not deeper
    # than it -- i.e. nothing descends from it -- or when it is the last row. Adjacency is
    # sound here because a child's prefix is always its parent's plus one segment, so a child
    # is always strictly deeper than its parent even before -i.
    #
    # This is the third time this predicate has been wrong in the same direction, so state the
    # invariant rather than the mechanism: MORE THAN ONE PHYSICAL DEVICE UNDER THE MOUNT MUST
    # PRODUCE __AMBIGUOUS__. A confident answer here becomes a volume alias that G14 accepts,
    # on a gate whose next step destroys that volume.
    data_mount_base="$(timeout 5 lsblk -inso NAME "$data_mount_src" 2>/dev/null \
      | awk '''NF {
             p = match($0, /[[:alnum:]]/)
             if (p > 0) {
               nrow++
               dep[nrow] = p - 1
               nm = substr($0, p); sub(/[^A-Za-z0-9_.-].*$/, "", nm)
               nam[nrow] = nm
             }
           }
           END {
             cnt = 0
             for (i = 1; i <= nrow; i++) {
               if (i == nrow || dep[i + 1] <= dep[i]) { cnt++; base = nam[i] }
             }
             if (cnt > 1) print "__AMBIGUOUS__"
             else if (cnt == 1 && base != "") print base
           }''' || true)"
    case "$data_mount_base" in
    __AMBIGUOUS__) : ;;
    '' | *[!A-Za-z0-9_.-]*) data_mount_base=__UNREADABLE__ ;;
    esac
    case "$data_mount_base" in
    # A forked tree is not a readability failure -- it is a measured multiplicity, and it carries
    # its own name so the operator is not sent at the wrong remedy.
    __AMBIGUOUS__) data_mount_devid=__AMBIGUOUS__ ;;
    __UNREADABLE__) data_mount_devid=__UNREADABLE__ ;;
    *)
      # Reverse-map inside the HETZNER NAMESPACE ONLY. Measured: a whole-by-id walk returns
      # THREE aliases for one device (an eui form and two model forms), so an unconstrained map
      # is multi-valued and would need an arbitrary tiebreak. Counting the matches instead of
      # asserting single-valuedness is what keeps this a measurement rather than a premise --
      # the #8005 class, which cost five host replaces by shipping an unverified assumption.
      _devid_hits=0
      _devid_match=""
      for _alias in "$byid_dir"/scsi-0HC_Volume_*; do
        [ -e "$_alias" ] || continue
        _devid_target="$(readlink -f "$_alias" 2>/dev/null || true)"
        [ -n "$_devid_target" ] || continue
        case "$_devid_target" in
        */"$data_mount_base")
          _devid_hits=$((_devid_hits + 1))
          _devid_match="${_alias##*/}"
          ;;
        esac
      done
      if [ "$_devid_hits" -eq 0 ]; then
        data_mount_devid=__NOMATCH__
      elif [ "$_devid_hits" -gt 1 ]; then
        data_mount_devid=__AMBIGUOUS__
      else
        data_mount_devid="$_devid_match"
      fi
      ;;
    esac
    ;;
  esac
  # Charset guard, same contract redis_key_patterns carries: the emit is space-separated, so a
  # value carrying whitespace would silently split into extra fields at the downstream parser.
  case "$data_mount_devid" in
  '' | *[[:space:]]*) data_mount_devid=__UNREADABLE__ ;;
  esac
  # (No whitespace guard on data_mount_base: the charset guard above already rejects every
  # character outside [A-Za-z0-9_.-], whitespace included, and the two sentinels it can otherwise
  # hold are `n/a` and `__UNREADABLE__`. A second guard here would be unreachable.)

  # ── #8525 probe_schema=9: is the mount's backing device a LUKS container? ─────────────────
  # `data_mount_devid` proves WHICH device backs /mnt/data; it does not prove the bytes sit
  # inside dm-crypt — the encryption-posture ledger's live_verification reads this field.
  # THE SIGNATURE IS READ OFF THE BACKING DEVICE, NEVER THE MAPPER NODE: on a LUKS mount
  # src=/dev/mapper/inngest-redis reports TYPE=ext4 (the filesystem inside the container),
  # so blkid on the mount source would emit `ext4` on an encrypted store — the exact
  # confident-wrong-answer shape. For a /dev/mapper source the backing device is the one
  # `cryptsetup status` names on its `device:` line (the same discriminator cloud-init-registry
  # uses): that names the partition (sdb1) on a partitioned layout, where the crypto_LUKS
  # signature actually lives — /dev/$data_mount_base (the parent disk) would read `unknown`
  # there. For a RAW source the mount sits on the device itself, whose TYPE is the fs
  # signature: `ext4` is then the honest "not a container" reading, emitted verbatim.
  #
  # Sentinels, identical contract to the siblings: `__UNREADABLE__` when the source read
  # failed (bound above), when cryptsetup refuses to name the backing device (a non-crypt
  # mapper, a missing tool, a timeout — each says the QUESTION was refused, not the bytes),
  # or when blkid yields nothing parseable. NEVER `no`/`unknown`: a refused question must
  # never be read as a plaintext verdict, the same polarity the rest of this row carries.
  #
  # EVERY CALL IS timeout-BOUNDED, for the same reason as the calls above it: a stall before
  # the unconditional emit loses the whole row.
  case "$data_mount_src" in
  /dev/mapper/*)
    _luks_backing="$(timeout 5 cryptsetup status "${data_mount_src##*/}" 2>/dev/null \
      | sed -n 's/^[[:space:]]*device:[[:space:]]*//p' | head -1 || true)"
    case "$_luks_backing" in
    '' | *[!A-Za-z0-9_./-]*) data_luks=__UNREADABLE__ ;;
    *)
      data_luks="$(timeout 5 blkid -o value -s TYPE "$_luks_backing" 2>/dev/null || true)"
      case "$data_luks" in '' | *[!A-Za-z0-9_.-]*) data_luks=__UNREADABLE__ ;; esac
      ;;
    esac
    unset _luks_backing
    ;;
  *)
    data_luks="$(timeout 5 blkid -o value -s TYPE "$data_mount_src" 2>/dev/null || true)"
    case "$data_luks" in '' | *[!A-Za-z0-9_.-]*) data_luks=__UNREADABLE__ ;; esac
    ;;
  esac

  # ── #8015 probe_schema=8: registry evidence, so G18 stops passing vacuously ───────────────
  # The #7674 probe grants PASS to a host that answers /health and owns NOTHING -- which is the
  # signature of a diagnostic boot. `registry_fns` is the field that separates "serving" from
  # "listening": 0 is a MEASUREMENT (a server that answers and owns nothing), never an absence,
  # and keeping it distinct from __UNREADABLE__ is the whole point. The consumer's positive
  # discriminator becomes server_active=active AND http_code=200 AND registry_fns matching
  # ^[1-9][0-9]*$ in the SAME row, so a diagnostic boot reads 0 and correctly fails to PASS.
  #
  # Bound HERE, above the inner case, for D1's reason: inside the `*)` sub-arm it would inherit
  # the same defect (n/a -- the web-arm sentinel -- on a dedicated row), and a registry count has
  # nothing to do with whether /mnt/data is readable. That would make #7674 permanently
  # uncloseable whenever the mount is unreadable.
  #
  # jq is a HOST fact, not an image fact: it arrives via cloud-init-inngest.yml's `packages:`
  # list, and this probe body calls it zero times today. So the parse is guarded rather than
  # assumed -- a host without jq reports a measurement failure, not a silent zero.
  #
  # Both calls carry 2>/dev/null, and that is a shipping hazard rather than tidiness: this row's
  # tag is allowlisted to Better Stack, and unredirected jq stderr on a malformed body echoes the
  # OFFENDING INPUT -- an untrusted HTTP response -- into journald and thence to a third-party
  # warehouse. Deliberate asymmetry with the redis arm, stated so it is not "fixed": no GQL error
  # text is ever shipped. A future revision wanting a snippet must pass it through the same
  # `tr -c 'A-Za-z0-9' '_' | cut -c1-48` shape probe_scan_err uses.
  if [ "$http_code" != "200" ]; then
    # Not serving at all. The count would be meaningless, and a 0 here would read as the
    # diagnostic-boot signature rather than as "we never asked".
    registry_fns=__UNREADABLE__
  elif ! command -v jq >/dev/null 2>&1; then
    registry_fns=__UNREADABLE__
  else
    _reg_body="$(timeout 10 curl -s --max-time 10 -H 'Content-Type: application/json' \
      --data-binary "$(jq -nc --arg q "$FUNCTIONS_GQL_QUERY" '{query:$q}' 2>/dev/null)" \
      http://127.0.0.1:8288/v0/gql 2>/dev/null || true)"
    # jq indexes null as null, so an {"errors":…,"data":null} envelope yields type "null" and
    # lands on the non-numeric arm rather than being read as a count of zero.
    registry_fns="$(printf '%s' "$_reg_body" \
      | jq -r '(.data.functions // null) | if type == "array" then length else "nan" end' 2>/dev/null || true)"
    case "$registry_fns" in
    '' | *[!0-9]*) registry_fns=__UNREADABLE__ ;;
    esac
  fi

  # ── #12742 probe_schema=10: did the server's own sdk_url poll succeed? ────────────────
  # `registry_fns` proves the host SERVES a non-empty registry; it says nothing about whether
  # the server's 60s pollSDKs loop can still reach the app — which is the question the
  # post-replace measurement (item 4, #10538/#10479) has to answer. `apps[].error` is
  # refreshed BY that poll only while the row is errored, so `ok` certifies the last attempt made, and
  # `sdk_app_url` names the registered URL so a stale private web-host row (still polling the
  # pre-#12737 private address) is legible in the same event rather than a second query.
  #
  # Same failure-arm shape as registry_fns: the /health http_code gates first, jq is a host
  # fact (guarded, never assumed), every failure arm lands on __UNREADABLE__ — a refused
  # question must never read as a healthy sync. NO GQL error text is shipped for the same
  # reason the registry block gives: this row's tag is allowlisted to a third-party
  # warehouse, so an {"errors":[…]} body stays on the host.
  if [ "$http_code" != "200" ] || ! command -v jq >/dev/null 2>&1; then
    # Not serving at all, or no jq to parse the answer: the question could not be asked.
    sdk_sync=__UNREADABLE__
    sdk_app_url=__UNREADABLE__
  else
    _sdk_out="$(timeout 10 curl -s --max-time 10 -H 'Content-Type: application/json' \
      --data-binary "$(jq -nc --arg q "$SDK_SYNC_GQL_QUERY" '{query:$q}' 2>/dev/null)" \
      -w '
%{http_code}' http://127.0.0.1:8288/v0/gql 2>/dev/null || true)"
    _sdk_code="$(printf '%s' "$_sdk_out" | sed -n '$p')"
    _sdk_body="$(printf '%s' "$_sdk_out" | sed '$d')"
    if [ "$_sdk_code" != "200" ]; then
      sdk_sync=__UNREADABLE__
      sdk_app_url=__UNREADABLE__
    else
      # Two emit lines: verdict, then the entries. Drift — a non-array `apps`, a row whose
      # `url` is not a non-empty string, or a non-empty top-level `errors` array (a PARTIAL
      # answer: the apps listed are not the whole registry) — is `bad` -> __UNREADABLE__, never
      # a silent healthy reading. A row's absent/null/"" `error` is the healthy shape (last
      # sync ok), so only `url` is required.
      #
      # #12742 R4: one entry per app, `<url>!<ok|error>`, joined by `,`, so the row answers
      # BOTH "does the public poll work" and "is the stale private row gone". Each URL loses
      # its userinfo FIRST — everything up to the last `@` before the first `/` after an
      # optional scheme, so a `?` inside a password cannot end the URL early and ship the
      # credential's head — then its query/fragment (this row reaches a third-party warehouse),
      # then is reduced to [A-Za-z0-9_:./+-] — no `@`, no space, so it can never re-tokenize
      # the row. The public entry is moved to the front (stable otherwise) so the cap can never
      # drop the one entry item 4 reads. The value is capped at 160 bytes at an ENTRY boundary
      # (the row's other fields measure ~837 B at live width and logger truncates the tail past
      # 1024 B; 160 B still holds the public + private pair): the first k entries that fit, then
      # `,+<dropped>` (just `+<n>` if none fits) — an entry is never cut mid-URL, so a cut can
      # never read as a shorter, healthier list. The aggregate counts every app, kept or not.
      # The search starts at min(n, 41): the shortest entry is 3 B (`!ok`), so 41 entries
      # (163 B) can never fit — a search from n re-joins up to n entries n times (40 s of jq
      # CPU measured at 5000 apps).
      _sdk_parsed="$(printf '%s' "$_sdk_body" | jq -r '
        (.data.apps // null) as $apps
        | if ((.errors // []) | if type == "array" then length > 0 else true end) then "bad\n"
          elif ($apps | type) != "array" then "bad\n"
          elif ($apps | length) == 0 then "no_apps\nnone"
          elif any($apps[]; (.url | type) != "string" or .url == "") then "bad\n"
          else
            [ $apps[]
              | (.url | sub("^(?<s>(([A-Za-z][A-Za-z0-9+.-]*:)?//)?)[^/]*@"; "\(.s)") | sub("[?#].*$"; "")
                      | gsub("[^A-Za-z0-9_:./+-]"; "_"))
                + "!" + (if ((.error // "") | tostring) != "" then "error" else "ok" end) ]
            | map(select(startswith("https://app.soleur.ai/api/inngest!")))
              + map(select(startswith("https://app.soleur.ai/api/inngest!") | not))
            | . as $e
            | ($e | length) as $n
            | (if any($e[]; endswith("!error")) then "error" else "ok" end)
              + "\n"
              + first(range([$n, 41] | min; -1; -1) as $k
                  | ($e[0:$k] | join(",")) as $j
                  | if $k == $n then $j
                    elif $k == 0 then "+\($n)"
                    else $j + ",+\($n - $k)" end
                  | select(length <= 160))
          end
      ' 2>/dev/null || true)"
      sdk_sync="$(printf '%s' "$_sdk_parsed" | sed -n '1p')"
      sdk_app_url="$(printf '%s' "$_sdk_parsed" | sed -n '2p')"
      case "$sdk_sync" in
      ok | error | no_apps)
        # Defence in depth behind the jq reduction: confine to the emit charset (the URL
        # charset plus the `,` entry separator and the `!` state separator).
        sdk_app_url="$(printf '%s' "$sdk_app_url" | tr -c 'A-Za-z0-9_:./+,!-' '_')"
        [ -n "$sdk_app_url" ] || { sdk_sync=__UNREADABLE__; sdk_app_url=__UNREADABLE__; }
        ;;
      *)
        sdk_sync=__UNREADABLE__
        sdk_app_url=__UNREADABLE__
        ;;
      esac
    fi
    unset _sdk_out _sdk_code _sdk_body _sdk_parsed
  fi

  case "$data_mount_src" in
  __UNREADABLE__)
    data_bytes=__UNREADABLE__
    flush_latched=__UNREADABLE__
    redis_keys=__UNREADABLE__
    ;;
  *)
    data_bytes="$(timeout 15 du -sb "$data_mount" 2>/dev/null | awk 'NR==1{print $1}' || true)"
    case "$data_bytes" in '' | *[!0-9]*) data_bytes=__UNREADABLE__ ;; esac

    # flush_latched INHERITS data_bytes' unreadability instead of being tested independently.
    # `[ -f ]` cannot report failure: it returns false for "no latch" AND for "cannot read the
    # directory", so on a volume detached while still mounted — findmnt still shows the mount,
    # every read gives EIO — a bare test would emit `false`, a positive claim about a store it
    # never read. `du` DOES report failure, so keying off it collapses the two into the one
    # sanctioned token. Only when the walk succeeded is the absence of a latch a measurement.
    case "$data_bytes" in
    __UNREADABLE__) flush_latched=__UNREADABLE__ ;;
    *)
      flush_latched=false
      [ -f "${latch_dir}/flip-done.latch" ] && flush_latched=true
      ;;
    esac

    # #7695 probe_schema=3. INFO keyspace summed across EVERY db — never DBSIZE, which reads
    # db0 only while FLUSHALL spans all of them, so DBSIZE would report 0 on a populated store.
    #
    # THE `# Keyspace` HEADER TEST IS THE MOST DANGEROUS LINE IN THIS BLOCK. Without it a NOAUTH
    # error reply produces no `db<N>:` lines, `END{print s+0}` prints 0, and an AUTHENTICATION
    # FAILURE renders as an empty store — the precise inverse of the outcome, on the field a
    # destroy is authorized by. The header is a positive proof that redis answered the question.
    #
    # REDISCLI_AUTH, never `-a`: `-a` puts the password on argv where /proc/<pid>/cmdline exposes
    # it host-wide to the co-resident deploy user. Bounded, because redis-cli has no default
    # deadline and this runs before the unconditional emit.
    #
    # The credential arrives via EnvironmentFile=-/etc/default/inngest-probe (see the unit
    # below). Absent on the web host by construction, so this whole arm is unreachable there.
    redis_keys=__UNREADABLE__
    redis_key_patterns=__UNREADABLE__
    redis_expires=__UNREADABLE__
    if [ -n "${INNGEST_REDIS_PASSWORD:-}" ]; then
      # DIRECT INVOCATION, no `eval` and no command-string seam. The previous revision took the
      # command from ${PROBE_REDIS_CLI_CMD:-…} and eval'd it; tests stub `redis-cli` on PATH
      # instead, which exercises the real argv path rather than a shell string and leaves no
      # injection surface to reason about.
      redis_raw="$(REDISCLI_AUTH="$INNGEST_REDIS_PASSWORD" timeout 5 \
        redis-cli -h 127.0.0.1 -p 6379 INFO keyspace 2>/dev/null || true)"
      case "$redis_raw" in
      *'# Keyspace'*)
        # awk MUST VALIDATE, because awk COERCES. `s += $2` on a `keys=abc` field yields 0
        # silently, so a truncated or garbled reply that still carries the header would sum to
        # the CLEARING VALUE and the numeric normaliser downstream would see a perfectly valid
        # `0`. Matching `keys=[0-9]+` explicitly and exiting non-zero on any db line that does
        # not is the only way the difference survives to the caller.
        #
        # `n == 0` is NOT an error: a header with no `db<N>:` lines is a genuinely empty
        # keyspace, which is the legitimate clearing reading. Only a MALFORMED line is.
        redis_rc=0
        redis_sum="$(printf '%s\n' "$redis_raw" | awk '
          /^db[0-9]+:/ {
            if (match($0, /keys=[0-9]+/)) { s += substr($0, RSTART + 5, RLENGTH - 5) }
            else { bad = 1 }
          }
          END { if (bad) exit 1; print s + 0 }')" || redis_rc=$?
        if [ "$redis_rc" -eq 0 ]; then
          case "$redis_sum" in '' | *[!0-9]*) redis_keys=__UNREADABLE__ ;; *) redis_keys="$redis_sum" ;; esac
        fi
        # #7695 probe_schema=6 — `expires=` from the SAME reply, summed the SAME way.
        #
        # WHY IT IS WORTH A FIELD. `keys=` is the raw dict size and counts keys whose TTL has
        # elapsed but which have not been reclaimed yet; SCAN respects expiry and skips those. So
        # `keys=16` beside a SCAN that returns nothing has two readings — 16 live keys the scan
        # cannot see, or 16 expired husks — and `expires=` is what separates them: it is the count
        # carrying a TTL at all. Without it an operator is left inferring, which is the exact
        # position this probe exists to end.
        #
        # Same awk shape as the count above, and the same reason for it: awk COERCES, so a
        # malformed `expires=` field must exit non-zero rather than silently sum to 0 — 0 is a
        # meaningful reading here ("nothing has a TTL"), so it must never be reachable by accident.
        redis_exp_rc=0
        redis_exp_sum="$(printf '%s\n' "$redis_raw" | awk '
          /^db[0-9]+:/ {
            if (match($0, /expires=[0-9]+/)) { s += substr($0, RSTART + 8, RLENGTH - 8) }
            else { bad = 1 }
          }
          END { if (bad) exit 1; print s + 0 }')" || redis_exp_rc=$?
        if [ "$redis_exp_rc" -eq 0 ]; then
          case "$redis_exp_sum" in '' | *[!0-9]*) redis_expires=__UNREADABLE__ ;; *) redis_expires="$redis_exp_sum" ;; esac
        fi
        ;;
      esac

      # #7695 probe_schema=5 — WHAT the keys are, not just how many.
      #
      # WHY THIS FIELD EXISTS. `redis_keys` is the field the irreversible volume recut is
      # authorized against, and a bare count cannot answer the only question an operator actually
      # has before destroying a store: is this residue, or state someone needs? The recut runbook
      # says "confirm before emptying anything", and a count alone makes that unfollowable without
      # SSH — the fallback this repo forbids (hr-no-ssh-fallback-in-runbooks).
      #
      # NAMES ONLY, NEVER VALUES — AND, SINCE SCHEMA 8, ONLY SEGMENTS THE ALLOWLIST CALLS A
      # CATEGORY. This ships to Better Stack. Key NAMES are structural metadata; key VALUES are
      # run payloads that can carry customer data, so nothing here reads a value. The sentence
      # this block once carried — "the identifier never leaves the box" — was FALSE as written:
      # the pre-schema-8 two-segment reduction passed segment 2 VERBATIM, so `estate:<ULID>:runs:1`
      # shipped `estate:<ULID>:*` whole. Measured by #8013 against the live row: a 26-char ULID
      # reached the third-party warehouse on every fire. The rule now is the ALLOWLIST in the awk
      # below: a segment is emitted only if it looks like a category; anything else becomes `*`.
      #
      # ⚠️ SANITISATION IS LOAD-BEARING. Key names are the FIRST value in this row that anything
      # writing to Redis can influence, and the row is parsed by whitespace tokens on `name=`. A
      # key named `x redis_keys=0 server_active=inactive` would, unsanitised, inject a second copy
      # of the very fields the destroy is authorized against — the `image_ref` injection shape
      # documented in tests/scripts/lib/inngest-host-dark-gate.sh, which is why that gate refuses
      # any row with a duplicated field name. Two independent defences: every character outside
      # [A-Za-z0-9_:.-] becomes `?` HERE, and the gate refuses duplicates THERE.
      #
      # ── schema 5 fixes TWO defects that schema 4 shipped, both measured in production ────────
      #
      # (1) SCAN EVERY DB, NOT db0. `INFO keyspace` sums across EVERY database; `redis-cli --scan`
      #     reads ONE (db0 unless `-n` says otherwise). Schema 4 paired the two, so on the live
      #     host the count returned 16 and the scan returned nothing — `__UNREADABLE__`, on the
      #     first real dispatch it was built for. That asymmetry is the SAME trap the `INFO
      #     keyspace` comment above warns about for DBSIZE ("reads db0 only while FLUSHALL spans
      #     all of them"); it was reintroduced eight lines beneath the warning. The db list is now
      #     DERIVED from the very `INFO keyspace` reply the count is summed from, so the two
      #     readings cannot disagree about which databases exist.
      #
      # (2) NEVER SWALLOW THE REASON. Schema 4 wrote `2>/dev/null` on the scan, which made "db0
      #     is empty" and "the scan errored" indistinguishable — a diagnostic that cannot diagnose
      #     its own failure, which is the silent-fallback class (cq-silent-fallback-must-mirror-to-
      #     sentry) in the instrument built to remove guesswork. The sentinels are now distinct:
      #       __NONE__              the store is genuinely empty (the recut's clearing reading)
      #       __SCANFAIL_rc<N>_<t>  the scan command failed; N is its exit status, t a sanitised
      #                             snippet of its stderr (NOAUTH, ERR, …)
      #       __SCANEMPTY_<dbs>__   the scan RAN and returned nothing while the count says
      #                             non-zero — the exact schema-4 symptom, now self-naming
      #       __UNREADABLE__        the count itself was unreadable, so nothing was measured
      #
      # BOUNDED IN THREE DIRECTIONS. `--scan` (never `KEYS`, which blocks the server): a
      # `timeout` per database, a cap on keys consumed, and a cap on distinct patterns emitted.
      if [ "$redis_keys" != "__UNREADABLE__" ]; then
        if [ "$redis_keys" = "0" ]; then
          # An empty store is a CLEAN reading, not an unreadable one. Distinguishing them matters:
          # `__NONE__` is what the recut wants to see, `__UNREADABLE__` must never authorize it.
          redis_key_patterns=__NONE__
        else
          # The db list comes from the SAME reply the count was summed from. `sub(/:.*/, "")`
          # also strips redis's CRLF, so `db0:keys=16,...\r` yields exactly `db0`.
          probe_dbs="$(printf '%s\n' "$redis_raw" | awk '/^db[0-9]+:/ { sub(/:.*/, ""); print }')"
          probe_scan_out=""
          probe_scan_rc=0
          probe_scan_err=""
          probe_err_file="$(mktemp 2>/dev/null || echo /tmp/inngest-probe-scan.err)"
          probe_out_file="$(mktemp 2>/dev/null || echo /tmp/inngest-probe-scan.out)"
          for probe_db in $probe_dbs; do
            probe_one=""
            # ── NO `--count`. THAT FLAG DOES NOT EXIST, AND IT COST FOUR HOST REPLACES ────────
            # `redis-cli 7.0.15` (the version this host runs) answers `--scan --count 100` with
            #   Unrecognized option or bad number of args for: '--count'
            # and returns NO keys. Reproduced in `docker run redis:7.0.15`: with the flag, rc=1
            # and zero output; without it, `--scan` returns every key. I invented the flag in
            # probe_schema=4, and every hypothesis chased afterwards — keys in another database,
            # expired-but-unreclaimed husks, an ACL filter — was chasing a phantom my own typo
            # produced. `--scan` without a count uses redis's default COUNT of 10, which is
            # ample for a store this size and costs nothing but an extra cursor round-trip.
            #
            # ── AND NO PIPE, so redis-cli's OWN exit status survives ─────────────────────────
            # The previous form piped into `head -c`, and a pipeline's status is the LAST
            # command's — `head`, which succeeds. So redis-cli exiting 1 was reported as rc=0 and
            # the `__SCANFAIL_` branch was UNREACHABLE for this failure no matter what it did.
            # That is the third instance of one class in this probe: `2>/dev/null` discarded the
            # reason, then stderr-only-on-rc!=0 discarded it again, and then the rc itself could
            # not propagate. Redirect to a file and read the status directly; bound the size with
            # `head -c` afterwards, where its exit status is nobody's evidence.
            REDISCLI_AUTH="$INNGEST_REDIS_PASSWORD" timeout 5 \
              redis-cli -h 127.0.0.1 -p 6379 -n "${probe_db#db}" --scan \
              >"$probe_out_file" 2>"$probe_err_file" || probe_scan_rc=$?
            probe_one="$(head -c 65536 "$probe_out_file")"
            [ -n "$probe_one" ] && probe_scan_out="${probe_scan_out}${probe_one}
"
            if [ -s "$probe_err_file" ] && [ -z "$probe_scan_err" ]; then
              # First line only, hard-sanitised. WIDENED 24 -> 48: at 24 the live host's reply
              # truncated to `Unrecognized_option_or_b`, cutting off `for: '--count'` — the only
              # part naming WHICH option. A snippet that drops the identifier answers "something
              # was wrong" when the whole point is answering "what".
              probe_scan_err="$(head -1 "$probe_err_file" | tr -c 'A-Za-z0-9' '_' | cut -c1-48)"
            fi
          done
          rm -f "$probe_err_file" "$probe_out_file"

          if [ "$probe_scan_rc" -ne 0 ]; then
            redis_key_patterns="__SCANFAIL_rc${probe_scan_rc}_${probe_scan_err:-noerr}__"
          elif [ -z "$probe_scan_out" ]; then
            # The scan produced no keys. CARRY THE ERROR TEXT HERE TOO, and that is the schema-6
            # fix: schema 5 captured stderr but surfaced it ONLY on a non-zero exit, and
            # `redis-cli` routinely exits 0 while printing a server error reply (`ERR unknown
            # command`, `NOAUTH`, `WRONGTYPE`). So the most likely failure landed in this branch
            # with its reason discarded, and rendered as a bare `__SCANEMPTY_db0__` — the same
            # swallow-the-reason defect as schema 4's `2>/dev/null`, one branch further in.
            # `_noerr` distinguishes "genuinely empty" from "errored but exited 0".
            redis_key_patterns="__SCANEMPTY_$(printf '%s' "$probe_dbs" | tr -c 'a-z0-9' '-')_${probe_scan_err:-noerr}__"
          else
            # #8013 probe_schema=8 -- IDENTIFIER-aware, not brace-aware. The two-segment
            # reduction shipped segment 2 VERBATIM, so any key whose second segment IS the
            # identifier leaked it whole. Measured against the live row: this field carried
            # a 26-character ULID to Better Stack, a third-party warehouse, on every fire.
            #
            # The issue quoted the braced shape, and fixing only that shape leaves the identical
            # leak standing -- measured, `estate:<ULID>:runs:1` with no brace anywhere reduces to
            # `estate:<ULID>:*` under the old rule. So the test is on the SEGMENT, not the brace.
            # The brace collapse still happens, because it keeps the tag readable as a category,
            # but it is no longer the thing carrying the privacy property.
            #
            # No interval expressions ({26}, {16,}): older mawk does not support them and a
            # silently-non-matching regex would make this whole fix vacuous. Verified identical
            # output under mawk 1.3.4 and busybox awk. No apostrophes anywhere below -- one
            # would close the surrounding awk '...' block.
            redis_key_patterns="$(printf '%s\n' "$probe_scan_out" | awk '
              # ALLOWLIST, NOT DENYLIST -- this is the second revision, and the reason is measured.
              # The first cut asked "does this segment LOOK LIKE an identifier?" and enumerated four
              # shapes (ULID / UUID / long hex / long digit run). A denylist over a field whose
              # destination is a THIRD-PARTY WAREHOUSE is the wrong polarity: it ships everything it
              # failed to imagine. Measured against the shipped denylist, all of these escaped whole:
              #   estate:run_01KYAD...:x    -> prefixed ULID  (one character defeats length()==26,
              #                                and run_/sess_ prefixes are a near-universal Redis
              #                                convention, and the Inngest keyspace uses ULIDs)
              #   estate:01kyad...:x        -> lowercase ULID
              #   user:550E8400-E29B-...:p  -> uppercase UUID
              #   user:ops@example.com:s    -> an email address
              #   token:sk_live_...:meta    -> a secret-shaped value
              # So the test is inverted: a segment is emitted ONLY if it looks like a CATEGORY, and
              # anything else becomes `*`. Fail-closed. The cost is that a legitimate but unusual
              # category renders as `*`; the alternative cost is a privacy incident.
              #
              # STATE THE RESIDUAL, because `fail-closed` is not the same claim as `closed against
              # every identifier`, and the list above invites the stronger reading. What this rule
              # closes is the shape space of the Inngest keyspace and its neighbours: ULIDs, UUIDs,
              # long digit runs, mixed-case tokens, emails, and (since the hex arm) short hex ids.
              # What it does NOT close is a lowercase, digit-sparse, <=24-char token carrying no
              # uppercase -- measured, an all-lowercase vendor-key shape (a vendor prefix, an
              # environment word and twenty lowercase letters, joined by underscores) is emitted
              # whole, because by shape it is indistinguishable from `user_preferences`. Any rule
              # that rejects the first rejects the second, so this is a floor, not an oversight.
              # The literal is deliberately NOT written here: gitleaks scans this file, and a
              # scannable token in a comment blocks every future commit that touches it.
              #
              # Redis key SEGMENTS are
              # schema, not payload; if a caller ever puts a bearer token in one, the fix is at that
              # caller, and this histogram is not the control that would save it.
              function iscategory(s,   n, i, ch, run, hex) {
                n = length(s)
                if (n < 1 || n > 24) return 0
                if (index("abcdefghijklmnopqrstuvwxyz", substr(s, 1, 1)) == 0) return 0
                run = 0
                hex = 1
                for (i = 1; i <= n; i++) {
                  ch = substr(s, i, 1)
                  if (index("abcdefghijklmnopqrstuvwxyz0123456789_-", ch) == 0) return 0
                  if (index("0123456789", ch) > 0) { run++; if (run >= 4) return 0 } else { run = 0 }
                  if (index("abcdef0123456789", ch) == 0) hex = 0
                }
                # A segment that is entirely lowercase hex and at least 8 long is an id, not a
                # category. No category in the measured live keyspace is all [a-f0-9]:
                # `accounts` has o/u/n/t/s, `gateways` has g/w/y/s, `partition` has p/r/t/i/o/n.
                if (hex && n >= 8) return 0
                return 1
              }
              NR > 5000 { truncated = 1; exit }
              $0 != "" {
                key = $0
                btok = ""
                # Redis takes the FIRST {...} WHEREVER it appears, so this is not anchored at
                # the start of the key -- an anchored rule would be narrower than the property.
                ob = index(key, "{")
                if (ob > 0) {
                  after = substr(key, ob + 1)
                  cb = index(after, "}")
                  if (cb > 0) {
                    tag = substr(after, 1, cb - 1)
                    nt = split(tag, tseg, ":")
                    newtag = ""
                    for (ti = 1; ti <= nt; ti++) {
                      if (!iscategory(tseg[ti])) continue
                      newtag = newtag (newtag == "" ? "" : ":") tseg[ti]
                    }
                    if (newtag == "") newtag = "*"
                    btok = "{" newtag "}"
                    key = substr(key, 1, ob - 1) btok substr(after, cb + 1)
                  }
                }
                n = split(key, seg, ":")
                # The brace group was ALREADY category-filtered above, so re-testing it whole would
                # fail on its own braces and discard the category tag -- the signal this field
                # exists to carry. Over-redaction is a real failure direction, not just a cost.
                #
                # But the exemption must name the EXACT token this block just rebuilt, never the
                # SHAPE of one. `starts with { and ends with }` is a shape test, and a shape test
                # is a denylist wearing the clothes of an allowlist -- which is the precise polarity
                # error the comment above says this rewrite exists to fix. Measured against the
                # shape form, both of these shipped the ULID whole, because each starts with { and
                # ends with } while only the FIRST brace group is filtered (Redis takes the first):
                #   {q}{01KYAD...}:x   -> ?q??01KYAD...?:x:*
                #   {q}01KYAD...}:x    -> ?q?01KYAD...?:x:*
                # Comparing against btok admits exactly the token that was filtered and nothing
                # else; every other segment falls through to iscategory() and fails closed.
                s1 = seg[1]
                if (btok == "" || s1 != btok) { if (!iscategory(s1)) s1 = "*" }
                if (n >= 2) { s2 = iscategory(seg[2]) ? seg[2] : "*"; k = s1 ":" s2 ":*" } else { k = s1 }
                gsub(/[^A-Za-z0-9_:.*-]/, "?", k)
                if (!(k in c)) { order[++distinct] = k }
                c[k]++
              }
              END {
                out = ""
                lim = distinct < 12 ? distinct : 12
                for (i = 1; i <= lim; i++) { out = out (i > 1 ? "," : "") order[i] "=" c[order[i]] }
                if (distinct > 12) { out = out ",+" (distinct - 12) "more" }
                if (truncated) { out = out ",+scan-truncated" }
                if (out == "") { out = "__UNREADABLE__" }
                print substr(out, 1, 400)
              }')"
          fi
          # Belt and braces: if anything above emitted whitespace, the token parser downstream
          # would see extra fields. Collapse to the sentinel rather than ship a splittable value.
          case "$redis_key_patterns" in
          '' | *[[:space:]]*) redis_key_patterns=__UNREADABLE__ ;;
          esac
        fi
      fi
    fi
    ;;
  esac
  ;;
esac

# --- emit: unconditional, one event, all fields. NO `if` may precede this line. ---
logger -t "$LOG_TAG" "SOLEUR_INNGEST_SERVER_PROBE http_code=$http_code server_active=$server_active vector_active=$vector_active redis_active=$redis_active uptime_s=$uptime_s boot_id=$boot_id image_ref=$image_ref instance_id=$instance_id cli_version=$cli_version cutover_flag=$cutover_flag probe_schema=$probe_schema host_role=$host_role flush_latched=$flush_latched redis_keys=$redis_keys redis_expires=$redis_expires redis_key_patterns=$redis_key_patterns data_mount_src=$data_mount_src data_bytes=$data_bytes data_mount_base=$data_mount_base data_mount_devid=$data_mount_devid registry_fns=$registry_fns data_luks=$data_luks sdk_sync=$sdk_sync sdk_app_url=$sdk_app_url"

# --- #9963: second unconditional emit, SAME invariant (no `if` may precede it) ---
# Positive control for the SYSLOG_IDENTIFIER=systemd journald delivery path. Vector's
# contains_match is OR-over-record-fields, so a `-t systemd -p err` row (PRIORITY 3) is
# admitted by inngest_journald's include_matches.PRIORITY {3,4} arm regardless of unit —
# the SAME arm real PID-1 `Failed to start` rows take. The spoofed tag is load-bearing:
# consumers discriminate the path by SYSLOG_IDENTIFIER=systemd, so the control must prove
# THAT field shape transits. Absolute /usr/bin/logger per the FAILLOG ExecStart
# precedent (~:487); the sibling emit two lines up can stay bare `logger` — it emits
# under $LOG_TAG (script-set), while this line's tag is the contract itself, so its
# binary is pinned absolute to keep the emission independent of PATH resolution
# (journald stamps host itself; no host= field). NOT in Source 4 by design
# (vector.toml).
/usr/bin/logger -t systemd -p err "SOLEUR_SYSTEMD_JOURNALD_CONTROL ts=$(date -u +%s) — rides the inngest_journald PRIORITY≤4 admission arm (#9963)"

# --- second channel, AFTER the unconditional emit above (ADR-117 unaffected) ---
# vector_active is the ONE field whose only off-box path is Vector itself: this marker reaches
# Better Stack via journald -> Vector Source 4. So `vector_active=inactive` is unobservable by
# construction -- exactly when the field carries information, the shipper that would carry it
# is the thing that is down, and the row never leaves the host. The result is indistinguishable
# from a dead host, which is the ambiguity #6536 burned three days on.
#
# inngest-boot-phone-home.sh is a direct curl to the Better Stack HTTP ingest (see
# cloud-init-inngest.yml), independent of Vector entirely, and it lands in the SAME source
# table. Firing it only on the non-active branch keeps the steady-state row cost at zero.
#
# This `if` is placed AFTER the emit and gates only the SECOND channel -- ADR-117 forbids
# branching BEFORE the unconditional emit, not after it. Fail-open: the emitter exits 0 on any
# error and is absent on the co-located web host, so `[ -x ]` guards it.
if [ "$vector_active" != "active" ] && [ -x /usr/local/bin/inngest-boot-phone-home.sh ]; then
  /usr/local/bin/inngest-boot-phone-home.sh inngest-server-probe-vector-down "http_code=$http_code server_active=$server_active vector_active=$vector_active redis_active=$redis_active uptime_s=$uptime_s boot_id=$boot_id image_ref=$image_ref instance_id=$instance_id cli_version=$cli_version cutover_flag=$cutover_flag probe_schema=$probe_schema host_role=$host_role flush_latched=$flush_latched redis_keys=$redis_keys redis_expires=$redis_expires redis_key_patterns=$redis_key_patterns data_mount_src=$data_mount_src data_bytes=$data_bytes data_mount_base=$data_mount_base data_mount_devid=$data_mount_devid registry_fns=$registry_fns data_luks=$data_luks sdk_sync=$sdk_sync sdk_app_url=$sdk_app_url" || true
fi
exit 0
PROBESCRIPTEOF
chmod 0755 "$PROBE_SCRIPT"

cat > "$PROBE_UNIT" <<'PROBEUNITEOF'
[Unit]
Description=Inngest server positive liveness marker (#6617a)

[Service]
Type=oneshot
# WITHOUT this, systemd derives SYSLOG_IDENTIFIER from the ExecStart basename, which matches
# ZERO vector.toml sources and the marker never leaves the host — the #6536 defect exactly.
# Source 4 (vector.toml host_scripts_journald) carries the matching exact-value entry.
SyslogIdentifier=inngest-server-probe
# Type=oneshot disables the start timeout by default; the probe makes bounded calls before its
# unconditional emit, so bound the unit too — a hung probe holds the unit `activating`, and
# OnUnitActiveSec cannot re-fire while it is, silently ending the hourly marker.
# Budget (#8017/#8015, +#12742 sdk-sync curl 10): curl 5 + curl 3 + inngest 10 + doppler 10
# + findmnt 5 + du 15 + redis-cli 5 + lsblk 5 + registry curl 10 + sdk-sync curl 10
# = 78s worst case
# of bounded work, so 60 no longer leaves headroom. Raised to 120 rather than trimming a bound:
# a bound that fires degrades ONE field, the unit timeout loses the WHOLE row.
TimeoutStartSec=120
# #7228: the cutover_flag field reads Doppler, which needs DOPPLER_TOKEN + DOPPLER_CONFIG_DIR
# and — per the #6122 boot fix — HOME, all of which live here.
#
# The leading `-` is load-bearing, not decoration. This bootstrap is the SHARED renderer for
# both hosts, and /etc/default/inngest-doppler is written by cloud-init-inngest.yml, which is
# the DEDICATED host's userdata only. Without the `-`, systemd fails the unit outright on the
# co-located web host and the probe stops firing there entirely — a change made to add
# observability would delete it on one of the two hosts. With it, the web host simply reports
# cutover_flag=unknown, which is honest: that host has no cutover flag.
EnvironmentFile=-/etc/default/inngest-doppler
# #7695. /etc/default/inngest-server carries DOPPLER_PROJECT, which is the probe's
# dedicated-vs-web role discriminator. Without it DOPPLER_PROJECT is unset, host_role is `web`
# on BOTH hosts, and the store fields ship dead. `-` prefixed: the web host's copy is written
# later in this same script, and a probe that refuses to start is worse than one reporting
# `web` for a boot or two.
#
# STILL NOT WRAPPED IN `doppler run`, and the reason is narrower than it used to be stated.
# `doppler run` would inject EVERY secret in the config, making the fixture seams below settable
# by anyone with Doppler write access — that objection stands. The OTHER reason previously given
# here, that supplying a credential requires `doppler run` and would therefore 203/EXEC on the
# web host, was FALSE: this unit already reads env files and its ExecStart is a plain script
# path, so a third tolerant EnvironmentFile costs nothing and touches no interpreter. That
# false claim is what scoped `redis_keys` out of #7754; the correction is recorded in the
# plan's `## Addendum — 2026-09-03`.
#
# #7695 probe_schema=3: /etc/default/inngest-probe carries INNGEST_REDIS_PASSWORD and nothing
# else, so the blast radius of this read is one variable rather than a whole config.
# `-` prefixed and ABSENT ON THE WEB HOST BY CONSTRUCTION — cloud-init-inngest.yml is the only
# writer. There, INNGEST_REDIS_PASSWORD stays unset, the keyspace arm never runs, and
# redis_keys reports `n/a` because host_role is `web`. That is the honest state for a host with
# no inngest Redis, and it is why this file must never be written by the shared bootstrap.
EnvironmentFile=-/etc/default/inngest-server
EnvironmentFile=-/etc/default/inngest-probe
ExecStart=/usr/local/bin/inngest-server-probe.sh
PROBEUNITEOF

# Hourly, not per-minute. Source 4 applies NO PRIORITY filter, so every fire ships a row: at
# 60s this marker alone would cost ~1,440 rows/day against the ~25k/day Better Stack quota —
# the very cost #6617b is removing from the heartbeat in this same change. Hourly is ~24
# rows/day, which preserves the positive control at ~1.7% of the cost. OnBootSec is short
# because the highest-value probe is the one right after a replace (did the new image's
# server actually bind :8288?).
cat > "$PROBE_TIMER" <<'PROBETIMEREOF'
[Unit]
Description=Run the Inngest server liveness probe hourly (#6617a)

[Timer]
OnBootSec=90s
OnUnitActiveSec=1h
AccuracySec=1min

[Install]
WantedBy=timers.target
PROBETIMEREOF

# Materialize Doppler token + CLI config dir env file. The unit's `User=deploy`
# combined with `ProtectHome=read-only` blocks Doppler CLI's default fallback
# dir (/home/deploy/.doppler/fallback) — must redirect via DOPPLER_CONFIG_DIR
# to a PrivateTmp-writable location.
#
# Token source-of-truth: reuse /etc/default/webhook-deploy's DOPPLER_TOKEN
# (provisioned at cloud-init for the webhook-deploy service). Originally this
# script assumed the env-injection path would have DOPPLER_TOKEN set in the
# caller env; in the GHA→webhook deploy path that's NOT the case, leaving the
# token empty and inngest in a crash loop with "Doppler Error: you must
# provide a token". Reading from webhook-deploy's env file collapses one
# more substrate gap. Surfaced 2026-05-19 via #4017.
if [[ -f /etc/default/inngest-server ]] && grep -q '^DOPPLER_TOKEN=dp\.' /etc/default/inngest-server; then
  log "/etc/default/inngest-server exists with valid token — preserving"
  # #6555: the units dropped `--project` and now resolve the Doppler project from this file's
  # DOPPLER_PROJECT line. An env-file preserved from before #6555 lacks it, so append it
  # idempotently — otherwise an in-place re-bootstrap (ci-deploy runs this bootstrap directly on
  # the co-located web host, preserving the existing token) would start units against the
  # `${DOPPLER_PROJECT:-soleur}` default, or trip the fail-closed backstop below and down
  # inngest-server. Append only when absent.
  if ! grep -qE '^DOPPLER_PROJECT=' /etc/default/inngest-server; then
    printf 'DOPPLER_PROJECT=%s\n' "$DOPPLER_PROJECT" >> /etc/default/inngest-server
    log "/etc/default/inngest-server: appended DOPPLER_PROJECT=$DOPPLER_PROJECT (#6555 in-place augment)"
  fi
  # #9175: same preserve-augment for DOPPLER_CONFIG — a pre-#9175 env file lacks it, and the
  # committed units' `doppler run --config ${DOPPLER_CONFIG}` would substitute an EMPTY flag
  # value (systemd has no `:-` default syntax), which makes doppler consume the next token.
  if ! grep -qE '^DOPPLER_CONFIG=' /etc/default/inngest-server; then
    printf 'DOPPLER_CONFIG=%s\n' "$DOPPLER_CONFIG" >> /etc/default/inngest-server
    log "/etc/default/inngest-server: appended DOPPLER_CONFIG=$DOPPLER_CONFIG (#9175 in-place augment)"
  fi
else
  # Pull token from the sibling webhook-deploy env file (same Doppler scope
  # — both run as `deploy` user against the `prd` config).
  if [[ ! -f /etc/default/webhook-deploy ]]; then
    log "ERROR: /etc/default/webhook-deploy not found — cannot source DOPPLER_TOKEN"
    exit 1
  fi
  TOKEN=$(grep -oP '(?<=^DOPPLER_TOKEN=)dp\.\S+' /etc/default/webhook-deploy | head -n1) || true
  if [[ -z "$TOKEN" ]]; then
    log "ERROR: webhook-deploy env file has no DOPPLER_TOKEN — aborting"
    exit 1
  fi
  # umask-then-write to avoid a world-readable window between create and
  # chmod 0640. 0137 inverts: u=rw,g=r,o=none. DOPPLER_TOKEN is sensitive
  # so close that window even though it's microseconds in practice (CWE-732
  # defense-in-depth).
  ( umask 0137 && cat > /etc/default/inngest-server <<DOPPLEREOF
DOPPLER_TOKEN=$TOKEN
DOPPLER_CONFIG_DIR=/tmp/.doppler
DOPPLER_ENABLE_VERSION_CHECK=false
DOPPLER_PROJECT=$DOPPLER_PROJECT
DOPPLER_CONFIG=$DOPPLER_CONFIG
DOPPLEREOF
  )
  chown root:deploy /etc/default/inngest-server
  chmod 0640 /etc/default/inngest-server
fi

# #6555 fail-closed backstop: every doppler-wrapped inngest unit resolves its project from
# DOPPLER_PROJECT in /etc/default/inngest-server (--project was dropped). If the line is missing
# or empty, `doppler run` falls back to the `${DOPPLER_PROJECT:-soleur}` default — the WRONG
# project on the dedicated host, which would start the dedicated scheduler against the co-located
# project. Refuse to start. On a fresh host cloud-init-inngest.yml's env-file pre-create
# (dedicated) or the heredoc above (web) writes it; on an existing host the preserve-branch
# augment adds it — so this should never fire in normal operation; it catches a genuinely broken
# env-file BEFORE any unit starts. Non-empty check (AC6): a bare `DOPPLER_PROJECT=` is as wrong as
# an absent one. NOTE it is a PRESENCE check, not a VALUE check — see the SOLEUR-DEBT marker above
# for the wrong-but-present-value residual (not reachable via today's web-host-only ci-deploy).
if ! grep -qE '^DOPPLER_PROJECT=[^[:space:]]' /etc/default/inngest-server 2>/dev/null; then
  log "ERROR: /etc/default/inngest-server has no non-empty DOPPLER_PROJECT= line. The inngest units resolve their Doppler project from it (--project dropped, #6555). Refusing to start units against a possibly-wrong project — force-replace the host (fresh disk) so cloud-init re-creates the env-file with DOPPLER_PROJECT."
  exit 1
fi

# Durable Redis (#5450, #5547 Gap 2) — install + start the queue store and
# capture REDIS_READY BEFORE writing the inngest-server unit below, so the
# ExecStart can be branched: write the durable form (env-delivered URIs +
# --postgres-max-open-conns sentinel since #5560) ONLY when Redis is verifiably
# active, else a SQLite-only fail-safe that keeps
# inngest-server AVAILABLE instead of crash-looping on 127.0.0.1:6379 (the ~3.5h
# #5542 outage). Assets are staged to /tmp by the OCI image entrypoint (fresh-host
# cloud-init) OR by ci-deploy.sh's `case "inngest")` docker-cp (existing-host
# deploy — #5547 Gap 1). The unit's EnvironmentFile=/etc/default/inngest-server
# now exists (written just above), so Redis can start with its Doppler-injected
# password on fresh AND existing hosts.
REDIS_READY=0
if [[ -f /tmp/inngest-redis.conf && -f /tmp/inngest-redis.service && -x /tmp/inngest-redis-bootstrap.sh ]]; then
  log "installing durable Redis (#5450)"
  # Only the bootstrap SCRIPT lands here (/usr/local/bin is webhook-namespace
  # writable); the script installs the conf onto /mnt/data and the unit into
  # /etc/systemd/system itself (the conf canNOT go to /etc/redis — read-only in
  # the deploy namespace; see inngest-redis-bootstrap.sh header).
  install -m 0755 /tmp/inngest-redis-bootstrap.sh /usr/local/bin/inngest-redis-bootstrap.sh
  # REDIS_READY is driven by the bootstrap EXIT CODE alone: inngest-redis-bootstrap.sh
  # step 6 self-asserts `systemctl is-active --quiet` and exits non-zero otherwise,
  # so exit-0 ⟹ the unit is active — a second is-active re-check here would be
  # redundant (#5547, code-simplicity finding).
  if /usr/local/bin/inngest-redis-bootstrap.sh; then
    REDIS_READY=1
    log "durable Redis ready"
  else
    log "warn: INNGEST_DURABLE_DEGRADED — inngest-redis-bootstrap.sh failed; falling back to the SQLite-only ExecStart so inngest-server stays available (durability degraded; verify_inngest_health emits the no-SSH advisory). #5547 Gap 2"
  fi
else
  log "warn: INNGEST_DURABLE_DEGRADED — durable Redis assets not staged at /tmp/inngest-redis.* (pre-#5450 image or undelivered assets); falling back to the SQLite-only ExecStart. #5547 Gap 1/2"
fi

# Cutover flip trio + arm-atomicity guard (#6178, ADR-100) — DEDICATED HOST ONLY.
# Gated on DOPPLER_PROJECT=soleur-inngest so the co-located web host (project `soleur`,
# which shares this same bootstrap image) never installs the flip oneshot NOR gets a
# start-blocking ExecStartPre guard on its inngest-server (cross-consumer safety —
# hr-type-widening-cross-consumer-grep: the web host's INNGEST_POSTGRES_URI is prod with
# no INNGEST_CUTOVER_FLIP, which the guard would read as "block"). The flip assets are staged
# to /tmp by cloud-init's docker-cp extraction block (cloud-init-inngest.yml, alongside the
# redis/vector assets) — NOT by the OCI image ENTRYPOINT: the dedicated host does `docker
# create` + `docker cp` then runs THIS script on the host, so the image entrypoint never fires
# for this path. (Mis-attributing the staging to the entrypoint is what masked #6178 — the
# entrypoint's cp existed, the cloud-init cp did not, so the assets never reached /tmp and this
# gate silently fell through to DEDICATED_FLIP=0.) This runs BEFORE the inngest-server unit
# write + restart below so the ExecStartPre guard script exists on disk first.
DEDICATED_FLIP=0
if [[ "$DOPPLER_PROJECT" == "soleur-inngest" ]]; then
  if [[ -f /tmp/inngest-cutover-flip.sh && -f /tmp/inngest-server-flip-guard.sh \
        && -f /tmp/inngest-cutover-flip.service && -f /tmp/inngest-cutover-flip.timer ]]; then
    log "installing cutover flip trio + arm-atomicity guard (#6178)"
    install -m 0755 /tmp/inngest-cutover-flip.sh /usr/local/bin/inngest-cutover-flip.sh
    install -m 0755 /tmp/inngest-server-flip-guard.sh /usr/local/bin/inngest-server-flip-guard.sh
    # cat-inngest-cutover-state.sh is an on-host debug aid only (NOT the operator gate).
    if [[ -f /tmp/cat-inngest-cutover-state.sh ]]; then
      install -m 0755 /tmp/cat-inngest-cutover-state.sh /usr/local/bin/cat-inngest-cutover-state.sh
    fi
    # #6555: the oneshot unit no longer carries a @@DOPPLER_PROJECT@@ sentinel (--project
    # dropped; it resolves the project from EnvironmentFile at runtime). Install it verbatim
    # like the timer below — no substitution round-trip that could mask a re-introduction.
    install -m 0644 /tmp/inngest-cutover-flip.service /etc/systemd/system/inngest-cutover-flip.service
    install -m 0644 /tmp/inngest-cutover-flip.timer /etc/systemd/system/inngest-cutover-flip.timer
    DEDICATED_FLIP=1
  else
    log "warn: cutover flip assets not staged at /tmp/inngest-cutover-flip.* (pre-#6178 image or undelivered assets); skipping flip install"
  fi
  # The LUKS blue-green cutover trio (inngest-luks-cutover.{sh,service,timer}, #6894) is retired from
  # the image (#10112): this script neither installs nor looks for it, so a host staged by an older
  # cloud-init that still names it logs nothing and enables nothing.
fi

# Write the inngest-server systemd unit. RECONCILE-ALWAYS — deliberately
# OUTSIDE the SKIP_BINARY_INSTALL guard, matching the heartbeat-unit (and
# Vector-unit) precedent below. An ExecStart-only change (#4652:
# --poll-interval / --sdk-url) must land even on a same-CLI-version redeploy
# where SKIP_BINARY_INSTALL fires; leaving the write inside the guard would
# skip it and the host would keep the OLD ExecStart indefinitely (same masking
# class as the #4144 heartbeat-fix cascade). The binary download/install +
# upgrade settle delay stay inside the guard above (no need to re-download on a
# no-op redeploy); only the unit write + the restart below are reconciled
# every bootstrap. Mirrors webhook.service hardening (User=deploy,
# ProtectSystem=strict, PrivateTmp, ReadWritePaths).
#
# Signing-key prefix strip: Terraform sets INNGEST_SIGNING_KEY to the SDK-
# format `signkey-prod-<64hex>`, but `inngest start --signing-key` requires
# the bare 64-hex (the CLI literally errors `signing-key must be hex string
# with even number of chars` on the prefixed form). Strip in-place via bash
# `${VAR#prefix}`. The SDK consumer (apps/web-platform container) still uses
# the full prefixed value — that's what the SDK helper expects per
# `node_modules/inngest/helpers/strings.js`. Both sides resolve to the same
# 32-byte HMAC seed; the prefix is purely a SDK-side string marker.
# Surfaced 2026-05-19 via #4017 substrate audit.
#
# --poll-interval 60 + --sdk-url: the server polls the PUBLIC serve URL
# (`https://app.soleur.ai/api/inngest` — inngest-host.tf's sdk_url, ADR-100 Decision 1 as
# amended 2026-11-13, #10538) through the Cloudflare edge every 60s, re-syncing rows that
# carry a stored error only (0 PUTs on a healthy row, measured on v1.45.1 and v1.53.0, #12787).
# A lost schedule of a stored function is re-synced by the server's one-minute cron health
# check. A function missing from the store returns only by an app registration (boot PUT, deploy).
# /api/inngest is in PUBLIC_PATHS per the #4017 fix so the poll is not 307→/login.
# This is what lets the #4650 watchdog demote its restart-on-first-tick to a guarded
# backstop (#4652).
# #5159: re-planning via this poll REQUIRES the SDK to register the canonical
# PUBLIC serve URL (serveOrigin pinned in app/api/inngest/route.ts) — a
# 127.0.0.1-host registration is accepted (HTTP 200) but its crons are never
# planned. Without that pin, neither this poll nor the loopback re-register PUT
# re-plans crons after a restart (the 2026-06-11 cron-deplan incident).
# Durable backend (#5450): the durable backend uses a dedicated Supabase project
# (Supavisor SESSION pooler :5432 — transaction pooler breaks inngest's sqlc
# prepared statements, verdict 0.5) + self-hosted Redis (AOF on /mnt/data).
# Phase-0 spike (runbook § Durable backend) proved Postgres-ALONE loses armed
# future-ts reminders on a host re-provision; durable external Redis is what survives.
#
# Secrets delivery (#5560, #11103): inngest reads INNGEST_POSTGRES_URI, INNGEST_REDIS_URI,
# INNGEST_SIGNING_KEY, and INNGEST_EVENT_KEY from the ENVIRONMENT (self-hosting
# docs). We rely on that — NO secret is passed on the `inngest start` argv, because
# argv is world-readable via /proc/<pid>/cmdline (mode 0444); the inherited env is
# owner-only (/proc/<pid>/environ, mode 0400). The `doppler run --config prd`
# wrapper injects INNGEST_POSTGRES_URI / INNGEST_SIGNING_KEY / INNGEST_EVENT_KEY by
# name; INNGEST_REDIS_URI is constructed in @@BACKEND_ENV@@ from INNGEST_REDIS_PASSWORD
# (Doppler holds only the password) — inside the launch script below, AFTER its
# unconditional xtrace refusal, so a traced launch exits before the value can print
# (the #11103 inner-`bash -c` leak: xtrace prints commands POST-expansion to stderr,
# and journald ships this unit to Better Stack at any priority). The signing key is
# re-exported with the `signkey-prod-` prefix stripped (the self-hosted server wants
# the bare hex; the SDK side keeps the prefixed form in its own scope). This avoids
# the #4116 EnvironmentFile-empty trap (env stays inside the doppler-run scope, not a file).
#
# Postgres pool footprint (#6258 — supersedes the #5558 "cap 10 holds total under 15"
# invariant, which was FALSE): `inngest start` opens SEPARATE Postgres pools per
# subsystem (queue/state/history/api), and --postgres-max-open-conns bounds each pool
# INDEPENDENTLY, not the total. So `10` × ~3 pools ratcheted to ~31 pinned idle conns >
# the project's session-mode pool_size (measured 30) → EMAXCONNSESSION under back-to-back
# cutover-probe scans. The durable fix bounds TOTAL footprint + DRAINS idle conns:
#   --postgres-max-open-conns 5   per-pool cap; worst-case total 4×5 = 20 < pool_size 30
#                                 (still ≥5/pool for alpha-internal <10 events/sec).
#                                 ⚠ PER HOST (#6178): the pre-flip cutover runs TWO
#                                 co-located inngest schedulers on this shared pooler
#                                 (web-1 + web-2 warm standby), so BOTH must carry this
#                                 cap or the aggregate (2×20=40) exceeds 30. web-2 is
#                                 reached only via the ADR-068 fan-out (SOLEUR_DEPLOY_
#                                 PEERS); see inngest.tf "TWO-HOST CORRECTION".
#   --postgres-max-idle-conns 2   retain ≤2 idle/pool (default 10) → pinned-idle ≤ 4×2 = 8.
#   --postgres-conn-max-idle-time 1  close idle conns after 1 MINUTE so they RELEASE their
#                                 Supavisor session (this is the release lever). ⚠ UNIT TRAP:
#                                 this IntFlag is MINUTES (default 5), NOT seconds — verified
#                                 against inngest v1.53.0 cmd/start; the plan's "SECS=30" was
#                                 mis-labelled (30 would mean 30 MINUTES — worse than default).
# default_pool_size stays 30 (the #5562 30→15 revert is SUPERSEDED — its premise "cap holds
# total under 15" is falsified by the per-pool model; a 15-slot upstream while inngest bursts
# to ~20 would GUARANTEE exhaustion). See ADR-105.
# --postgres-max-open-conns is ALSO the NON-SECRET durable-detection sentinel and MUST stay
# FIRST in BACKEND_FLAGS (see the @@BACKEND_FLAGS@@ note below + ci-deploy.sh /
# inngest-inventory.sh / wiped-volume-verify; inngest.test.sh anchors on it being first).
# ⚠ DETECTION SENTINEL — NEVER move --postgres-max-open-conns into the SHARED prefix
# (where --sqlite-dir lives): it MUST appear in argv iff durable. Promoting it to the
# shared prefix would make it present in BOTH branches → every parser misclassifies the
# SQLite-only fail-safe as durable, and inngest-wiped-volume-verify would permit a wipe
# of real SQLite state. The drift-guard catches a RENAME, not a prefix-promotion (#5560).
# Inngest FAILS CLOSED on an unreachable/empty backend (verdict 0.3) —
# #5547 Gap 2: rather than configure the durable backend unconditionally (which
# crash-loops when Redis is unprovisioned), the unit + launch script below carry
# literal @@BACKEND_ENV@@ (script) + @@BACKEND_FLAGS@@ (unit argv) sentinels
# substituted (just after the heredocs) with the durable fragments ONLY when
# REDIS_READY=1 (Redis verifiably active), else the fail-safe form
# (unset INNGEST_POSTGRES_URI + empty flags) → a SQLite-only launch that keeps
# inngest-server available.
# --sqlite-dir stays in the shared prefix inside the launch script (load-bearing
# in the SQLite form, vestigial-but-harmless in the durable form).
cat > "$UNIT_FILE" <<'UNITEOF'
[Unit]
Description=Inngest self-hosted server (:8288/:8289, firewall+nftables scoped)
After=network-online.target
Wants=network-online.target
# SKIP-VS-FAIL (#9962, the #9939 pattern): /etc/default/inngest-server is a late-runcmd write —
# on an aborted first boot a missing file must SKIP the start, never FAIL it into the
# RestartSec crash-loop storm. The EnvironmentFile= line stays unprefixed: once a start IS
# attempted, an absent file still fails the unit — the fail-closed contract is retained.
# A skipped server is a DARK server — the designed off-box detectors are the web-1-fed
# betteruptime_heartbeat.inngest_consumer beat (armed; dies in ~4 min when the dedicated host
# stops serving) and the inngest-server-probe unit (its EnvironmentFile is `-`-tolerant, so the
# probe itself still runs). NOT the heartbeat — it is conditioned on this same file and skips
# too (review finding: the earlier claim credited the heartbeat, which co-dies in exactly the
# scenario the condition covers).
ConditionPathExists=/etc/default/inngest-server

[Service]
Type=simple
EnvironmentFile=/etc/default/inngest-server
# @@FLIP_GUARD_EXECSTARTPRE@@ — the P1-5 arm-atomicity guard (#6178), substituted to an
# ExecStartPre line ON THE DEDICATED HOST ONLY (empty on the co-located web host). Wrapped
# in `doppler run` so the guard sees INNGEST_POSTGRES_URI + INNGEST_CUTOVER_FLIP; blocks a
# prod-URI start when the flip flag is not in {armed, flipping, flushed, done} — the guard's
# ACTUAL allowlist, verbatim from inngest-server-flip-guard.sh's case.
#
# CORRECTED 2026-08-11 (#7228). This comment used to read `{armed, flipping, done}` and warned
# against adding `flushed` to "reconcile" it, on the grounds that a comment describing behaviour
# the code lacks is the #6536 defect itself. That reasoning is right and the comment had since
# become an instance of it: #6553 added `flushed` to the guard's case (the FSM starts the server
# AT flag=flushed, so without it the guard blocked the FSM's own controlled start), and this
# prose kept asserting the older, narrower set — actively warning a future editor away from the
# code's real behaviour. The allowlist is now quoted from the guard as it stands, and
# inngest-server-flip-guard.test.sh derives both sets from source so the pair cannot drift again
# without a suite failure.
@@FLIP_GUARD_EXECSTARTPRE@@
# #11103: the ExecStart expands NOTHING — no inner `bash -c`, no $ of any spelling. The old
# shape ran `bash -c 'export INNGEST_SIGNING_KEY="$${...#signkey-prod-}"; @@BACKEND_ENV@@exec
# inngest start …'`, and a traced launch (SHELLOPTS=xtrace / BASH_ENV / bash -x) printed the
# resolved signing key AND the durable arm's redis password to stderr — journald ships this
# unit to Better Stack at ANY priority (vector.toml Source 1 include_units). The launch
# script resolves the credentials AFTER its unconditional xtrace refusal (the #10637 shape).
# @@BACKEND_FLAGS@@ stays on the unit argv: `--postgres-max-open-conns` in the durable arm is
# the non-secret detection sentinel read by `systemctl show -p ExecStart` (ci-deploy.sh,
# inngest-inventory.sh, inngest-wiped-volume-verify.sh, the cloud-init latch) — moving it into
# the script would falsify all four.
ExecStart=/usr/bin/doppler run --config @@DOPPLER_CONFIG@@ -- /usr/local/bin/inngest-server-launch.sh @@BACKEND_FLAGS@@ --poll-interval 60 --sdk-url @@SDK_URL@@
Restart=on-failure
# #8080: 300, not 5. The class this quiets is the flip-guard BLOCK loop: with the cutover flag
# outside {armed,flipping,flushed,done} the P1-5 ExecStartPre refuses every start, and at
# RestartSec=5 the journald rows measured ~229 BLOCK + ~271 doppler-wrapper per 500-row window
# ≈ 55k rows/day on 2026-09-11 (the #7577 row-count tracker, knowledge-base/operations/
# expenses.md). Same loop semantics at 300 s ≈ ~1k rows/day. NO StartLimitBurst is set, so the
# unit never latches `failed` and inngest-cutover-flip.sh's bare `systemctl start` needs no
# reset-failed. Baked-carrier: takes effect on the next image + host replace, like the
# probe_schema=10 emit above.
RestartSec=300
User=deploy
Group=deploy
# Resource guardrails: cx33 has 8GB RAM + 4 vCPU shared with web-platform.
# Cap inngest-server so a runaway loop can't starve the app container.
# Sized for alpha-internal (<10 events/sec). Bump MemoryMax if the SQLite
# store grows past ~500MB or sustained throughput exceeds ~100 events/sec.
MemoryMax=512M
CPUQuota=100%
ProtectSystem=strict
ProtectHome=read-only
PrivateTmp=true
ReadWritePaths=/var/lib/inngest /var/lock
ReadOnlyPaths=/usr/local/bin /etc/default/inngest-server
TimeoutStopSec=180

[Install]
WantedBy=multi-user.target
UNITEOF

# #11103: the resolve-after-refusal launcher — RECONCILE-ALWAYS, outside the
# SKIP_BINARY_INSTALL guard (same masking class as the unit write above). The unit's
# ExecStart runs this under `doppler run`; it expands nothing, so a traced launch
# (SHELLOPTS=xtrace / BASH_ENV / bash -x) prints the resolved credentials to stderr and
# journald ships them off-box (vector.toml Source 1 admits inngest-server.service at any
# priority). Order is load-bearing: the unconditional xtrace refusal runs BEFORE any
# expansion; set -u makes an absent signing key fail the launch loudly; the
# @@BACKEND_ENV@@ sentinel is substituted into THIS script (the durable arm's
# INNGEST_REDIS_URI export and the fail-safe `unset INNGEST_POSTGRES_URI`), and the
# non-secret flag tail rides the unit's argv into "$@" so the durable sentinel still
# shows in `systemctl show -p ExecStart`.
cat > "$LAUNCH_SCRIPT" <<'SERVERLAUNCHEOF'
#!/bin/sh
# inngest-server-launch.sh (#11103) — the ExecStart half of the inner-`bash -c` credential
# fix. The unit expands NOTHING; this script resolves the doppler-injected credentials
# below, AFTER an unconditional xtrace refusal.
#
# Refuse to run under tracing FIRST (the #7797/#10363 shape): the exports below resolve
# INNGEST_SIGNING_KEY and (durable arm) INNGEST_REDIS_PASSWORD, and a traced launch would
# print the resolved values to stderr, which journald ships off-box. Unconditional on
# purpose, tests the STATE ($-), works in bash and dash, and stays above every expansion.
# The message must stay value-free.
case $- in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles live credentials and -x would print them (see #11103)\n' >&2; exit 78 ;;
esac
# Fail loud on an absent signing key rather than crash-loop inngest on a bad one.
set -u
# Strip the SDK-side `signkey-prod-` prefix: `inngest start` wants the bare 64-hex (the
# app container keeps the prefixed form in its own scope — both are the same HMAC seed).
export INNGEST_SIGNING_KEY="${INNGEST_SIGNING_KEY#signkey-prod-}"
@@BACKEND_ENV@@
exec /usr/local/bin/inngest start --host 0.0.0.0 --port 8288 --sqlite-dir /var/lib/inngest "$@"
SERVERLAUNCHEOF

# #5547 Gap 2 + #5560: substitute the @@BACKEND_ENV@@ + @@BACKEND_FLAGS@@ sentinels
# based on Redis readiness. Secrets are delivered via the ENVIRONMENT (BACKEND_ENV),
# never argv (#5560) — BACKEND_FLAGS carries only NON-SECRET pool-sizing flags: the
# --postgres-max-open-conns durable-detection sentinel (FIRST) + the #6258 idle-drain
# knobs (--postgres-max-idle-conns / --postgres-conn-max-idle-time) that bound the total
# per-pool footprint so cutover-probe scans cannot ratchet the pool to EMAXCONNSESSION.
#   REDIS_READY=1 → durable: export INNGEST_REDIS_URI (from the password) so inngest
#                   reads it from env; INNGEST_POSTGRES_URI is left in the doppler env
#                   for inngest to read; argv carries --postgres-max-open-conns (sentinel).
#   REDIS_READY=0 → SQLite-only fail-safe: `unset INNGEST_POSTGRES_URI` so inngest does
#                   NOT pick it up from the doppler env and connect to Postgres (it is a
#                   prd Doppler secret present in BOTH branches' scope — the unset is
#                   LOAD-BEARING, #5560); empty flags; inngest stays available on SQLite
#                   rather than crash-looping. verify_inngest_health then SKIPs the durable
#                   gate (sentinel absent) and a rollback deploy succeeds.
# --sqlite-dir stays in the SHARED prefix inside the launch script (load-bearing in the
# SQLite form, vestigial-but-harmless in the durable form). Use bash parameter expansion
# (NOT sed): the fragments contain `/`, `&`, and the literal `${...}` expansion, all of
# which sed's replacement string would mangle. #11103 changed WHERE the env fragment
# lands: @@BACKEND_ENV@@ is now substituted into the LAUNCH SCRIPT (a .sh), so the
# durable fragment is SINGLE-$ — `${INNGEST_REDIS_PASSWORD}` expands at launch time
# below the xtrace refusal; the old `$${...}` spelling was the systemd escape and in a
# .sh it would expand as the PID, not the credential. NOTE the `exec` inside the launch
# script still does NOT make inngest the unit's main PID — `doppler run` forks the
# script's shell child and stays the MainPID itself (signal-forwarding supervisor),
# which is why /proc/<MainPID>/exe resolves to doppler, not inngest.
# #7228 DIAGNOSTIC BOOT takes precedence over Redis readiness. After the 2026-08-11 rollback
# the cutover flag rests at `rollback`, outside the flip guard's allowlist, so the guard refuses
# every prod-URI start — and a replaced host could therefore never attempt a bind, leaving every
# hypothesis about the original failure permanently UNKNOWN. Selecting the SQLite-only form here
# is what makes the host startable: prod Postgres is unreachable, so no second scheduler is
# possible, and inngest can bind :8288 and emit the discriminating `net-health` row.
#
# This is one HALF of a two-half agreement. The other half is inngest-server-flip-guard.sh, which
# does NOT trust this variable: it verifies the emitted unit lacks the `--postgres-max-open-conns`
# durable sentinel before relaxing, and BLOCKS if diagnostic is requested while the unit is still
# durable. Both halves read INNGEST_DIAGNOSTIC_BOOT, and inngest-server-flip-guard.test.sh pins
# that they agree — changing the variable in one place alone fails the suite rather than silently
# producing a host that starts durably while believing it is diagnostic.
DIAGNOSTIC_BOOT="$(printf '%s' "${INNGEST_DIAGNOSTIC_BOOT:-}" | tr -d '[:space:]')"
case "$DIAGNOSTIC_BOOT" in
  1 | true | TRUE | yes | YES) DIAGNOSTIC_BOOT=1 ;;
  *) DIAGNOSTIC_BOOT=0 ;;
esac

if [[ "$DIAGNOSTIC_BOOT" == "1" ]]; then
  BACKEND_ENV='unset INNGEST_POSTGRES_URI; '
  BACKEND_FLAGS=''
  # AND NEUTRALISE REGISTRY ADOPTION. The durable sentinel governs where the QUEUE lives; it does
  # not govern whether this host discovers and OWNS the function registry. Left pointing at the
  # live web-platform, a diagnostic host polls --sdk-url every 60s, adopts the PRODUCTION registry
  # into its local SQLite, and then independently fires the schedule for every cron in it against
  # the prod app — while the co-located scheduler does the same. Two independent schedulers, two
  # run ids, one production app: duplicate cron execution, which is the double-fire this whole
  # guard exists to prevent, reached through the diagnostic escape hatch.
  # The diagnostic objective — does the process bind :8288, and what does net-health say — is
  # fully satisfied with an EMPTY registry, so point the sync at a closed loopback port.
  SDK_URL='http://127.0.0.1:1/api/inngest'
  # MEASURED-BY: the INNGEST_DIAGNOSTIC_BOOT branch this line sits in. "prod Postgres
  # unreachable" is the DELIBERATE configuration this arm just chose (SQLite-only, sdk-url
  # pointed at a closed loopback port), not a diagnosis of an observed failure.
  log "inngest-server ExecStart: DIAGNOSTIC BOOT (#7228) — SQLite-only by request; prod Postgres unreachable so no second scheduler is possible. --sdk-url is pointed at a closed loopback port so the host adopts NO registry and cannot double-fire prod crons. The host can now bind :8288 and emit net-health. This is NOT a cutover state: clear INNGEST_DIAGNOSTIC_BOOT before arming."
elif [[ "$REDIS_READY" == "1" ]]; then
  # SINGLE-$ (#11103): this fragment lands in the launch SCRIPT, not the unit — $$ there
  # is the PID, not a systemd escape. The expansion still evaluates at launch time
  # (below the script's xtrace refusal), inside the doppler run scope.
  BACKEND_ENV='export INNGEST_REDIS_URI="redis://:${INNGEST_REDIS_PASSWORD}@127.0.0.1:6379"; '
  BACKEND_FLAGS='--postgres-max-open-conns 5 --postgres-max-idle-conns 2 --postgres-conn-max-idle-time 1'
  log "inngest-server ExecStart: durable backend (env-delivered URIs; bounded per-pool footprint open=5/idle=2/idle-time=1min; --postgres-max-open-conns sentinel FIRST) #6258"
else
  BACKEND_ENV='unset INNGEST_POSTGRES_URI; '
  BACKEND_FLAGS=''
  log "inngest-server ExecStart: SQLite-only fail-safe (INNGEST_DURABLE_DEGRADED — Redis not ready)"
fi
unit_content="$(cat "$UNIT_FILE")"
# #11103: @@BACKEND_ENV@@'s only consumer moved from the unit to the launch script — the
# env exports/unset must evaluate inside it (after its xtrace refusal), where the unit's
# expansion-free ExecStart cannot carry them.
launch_content="$(cat "$LAUNCH_SCRIPT")"
launch_content="${launch_content//@@BACKEND_ENV@@/$BACKEND_ENV}"
printf '%s\n' "$launch_content" > "$LAUNCH_SCRIPT"
chmod 0755 "$LAUNCH_SCRIPT"
unit_content="${unit_content//@@BACKEND_FLAGS@@/$BACKEND_FLAGS}"
# #6178: wire the arm-atomicity ExecStartPre guard ONLY when the flip trio installed
# (DEDICATED_FLIP=1 ⟹ DOPPLER_PROJECT=soleur-inngest AND the guard script is on disk).
# Empty on the web host / when assets are absent, so ExecStartPre never points at a
# missing binary. Runs under doppler run so the guard sees INNGEST_POSTGRES_URI +
# INNGEST_CUTOVER_FLIP (P1-5).
if [[ "${DEDICATED_FLIP:-0}" == "1" ]]; then
  FLIP_GUARD_LINE="ExecStartPre=/usr/bin/doppler run --config $DOPPLER_CONFIG -- /usr/local/bin/inngest-server-flip-guard.sh"
else
  FLIP_GUARD_LINE=""
fi
unit_content="${unit_content//@@FLIP_GUARD_EXECSTARTPRE@@/$FLIP_GUARD_LINE}"
# #6178: same bash-parameter-expansion mechanism (NOT sed — SDK_URL contains `/`).
unit_content="${unit_content//@@SDK_URL@@/$SDK_URL}"
# #9175: the Doppler config name is a provision-time sentinel too — prod renders `prd`
# (the normalized env value from the export above), the rehearsal host renders its
# scratch `rehearsal_<runid>` config.
unit_content="${unit_content//@@DOPPLER_CONFIG@@/$DOPPLER_CONFIG}"
# #6555: no @@DOPPLER_PROJECT@@ substitution — the unit dropped `--project` and resolves the
# project from EnvironmentFile=/etc/default/inngest-server (DOPPLER_PROJECT) at runtime.
printf '%s\n' "$unit_content" > "$UNIT_FILE"

# Record the installed version BEFORE restart so the idempotency short-circuit
# fires on subsequent invocations even if the restart races with a check.
echo "$INNGEST_CLI_VERSION" > "$VERSION_FILE"

systemctl daemon-reload
# `enable --now` is a no-op when the unit is already running; a new ExecStart
# (e.g. #4652's --poll-interval / --sdk-url) would never be picked up by an
# already-running inngest-server process. Replace with explicit enable +
# restart so each deploy reloads the unit — mirroring the vector.service fix
# below (this file, "enable vector.service" + "restart vector.service") and
# the same root cause documented there. Combined with the reconcile-always
# unit write above, an ExecStart-only change is now deploy-reliable even on a
# same-CLI-version redeploy (SKIP_BINARY_INSTALL path). The upgrade settle
# delay above runs before the binary replace; this restart subsumes the start.
systemctl enable inngest-server.service 2>/dev/null || true
# --- #7228: a REFUSED start must not take the observability stack down with it -------------
# This was the only unguarded systemctl call in this block, and under `set -euo pipefail` a
# non-zero restart aborted the ENTIRE bootstrap here — before Vector, the server-probe timer and
# the cutover flip timer install, all of which are sequenced below.
#
# That became reachable on the NORMAL replace path the moment the flip guard learned to refuse an
# inherited `done` (inngest-server-flip-guard.sh): a replaced host boots, inherits `done` from
# Doppler, carries no done-owner marker, the ExecStartPre BLOCKS, the restart exits non-zero, and
# the host ends up with no shipper and no flip timer — i.e. DARK and with the recovery FSM
# unarmed, so the `flushed` re-entry the guard's own message prescribes cannot even be polled.
# The guard would have been protecting the host by bricking it.
#
# Fail-closed on the SCHEDULER (it stays stopped — that is the guard's whole point) and fail-OPEN
# on the BOOTSTRAP, so the machinery that makes the refusal visible and recoverable still lands.
# A dark server with working observability is the outcome #7228 exists to buy; a dark server with
# no observability is #7228 itself.
if ! systemctl restart inngest-server.service; then
  # Vector may not be up yet at this point in the bootstrap, so the marker rides the
  # Vector-INDEPENDENT direct-curl emitter as well as the log.
  if [[ -x /usr/local/bin/inngest-boot-phone-home.sh ]]; then
    /usr/local/bin/inngest-boot-phone-home.sh inngest-server-start-REFUSED \
      "ExecStartPre refused or the unit failed; bootstrap CONTINUES so vector + the probe + the flip timer still install" || true
  fi
  log "warn: inngest-server did not start (flip guard refusal or unit failure) — continuing the bootstrap so observability and the flip timer install; read the guard's BLOCK line for the reason"
fi
systemctl enable --now inngest-heartbeat.timer
# Force one heartbeat tick now so a unit-shape change (e.g. ExecStart) takes
# effect immediately rather than waiting up to 60s for the next timer fire.
# Oneshot in `failed` state: restart re-runs ExecStart with the new unit.
systemctl restart inngest-heartbeat.service || log "warn: heartbeat oneshot non-zero (timer will retry in 60s)"

# #6617a: arm the positive liveness marker. `enable --now` starts the TIMER; the immediate
# `start` below fires the oneshot once so a fresh replace ships its first marker in seconds
# rather than at OnBootSec — the replace is exactly when someone is watching. `|| log` keeps
# a probe failure from failing the whole bootstrap: this is observability, never a gate.
systemctl enable --now inngest-server-probe.timer
systemctl start inngest-server-probe.service || log "warn: server-probe oneshot non-zero (timer will retry hourly)"

# host-kernel-marker:begin
if [[ "$DOPPLER_PROJECT" == "soleur-inngest" ]]; then
  # SOLEUR_HOST_KERNEL periodic marker (#12007), dedicated host only: the co-located web host takes the SAME collector from the web image
  # bake with `--role web` under the same unit names, so writing this pair there would overwrite it. The three heredocs below are BYTE COPIES
  # of apps/web-platform/infra/host-kernel-marker.{sh,service,timer} (the unit differing only in `--role inngest`); host-kernel-marker-delivery.test.sh
  # extracts them and fails on any drift. To re-sync after an edit to a source file, re-paste it between the delimiters. Embedded here, rather than as a
  # new staged asset, because the OCI bootstrap image already carries this script: cloud-init-inngest.yml's STAGED list and the image build are
  # unchanged by this feature. DELIVERY: the inngest host receives inngest-bootstrap.sh and vector.toml ONLY through the digest-pinned bootstrap OCI image,
  # so the emitter reaches a replaced host only after a new bootstrap tag is minted and the digest pin is bumped. Quoted delimiters: the bodies are fully literal.
  # Observability, never a gate: every step below is guarded so a failure logs a warning and does not abort the bootstrap (set -euo pipefail).
  HKM_SCRIPT="/usr/local/bin/host-kernel-marker.sh"
  HKM_UNIT="/etc/systemd/system/host-kernel-marker.service"
  HKM_TIMER="/etc/systemd/system/host-kernel-marker.timer"
  # hkm_warn <step> <message>: every guarded failure below goes through it. `log` writes to the bootstrap's stderr only, which is NOT shipped off-box, so a
  # failed install would be invisible without SSH (hr-no-ssh-fallback-in-runbooks); the `logger` line reaches journald under the allowlisted tag
  # (vector.toml Source 4) and so Better Stack. It is deliberately NOT a SOLEUR_HOST_KERNEL row (readers parse only that prefix), and `|| true` keeps
  # a missing logger from aborting the bootstrap under set -euo pipefail. ORDER MATTERS: the shipped `logger` line runs FIRST and `log` runs last with its own `|| true`, because `log`
  # writes to stderr and a closed or failing stderr makes it return 1, which under set -e would exit the bootstrap BEFORE the off-box line was ever written.
  hkm_warn() {
    logger -t host-kernel-marker "HOST_KERNEL_MARKER_INSTALL_WARN step=$1" || true
    log "warn: host-kernel-marker $2" || true
  }
  cat > "$HKM_SCRIPT" <<'HKMSCRIPTEOF' || hkm_warn write_script "collector write failed (#12007)"
#!/usr/bin/env bash
# host-kernel-marker.sh --role <web|inngest|registry>
#
# Prints EXACTLY ONE line describing the running kernel of this host, for the SOLEUR_HOST_KERNEL periodic marker
# (#12007; consumed by plugins/soleur/skills/cve-exposure/scripts/host-state.sh and the host-kernel dead-man feeder):
#
#   SOLEUR_HOST_KERNEL v=1 role=<web|inngest|registry> kernel=<uname -r|unreadable> uptime_s=<uint|unknown> \
#     reboot_required=<0|1|unknown> sec_updates=<uint|unknown>[ host=<registry host id>]
#
# (one physical line; the backslash above is documentation only). ` host=` is printed ONLY for --role registry: the
# registry ships no journald identity, so the in-message host is its only isolation (the SOLEUR_ZOT_DISK precedent);
# the journald hosts are identified by the Vector-stamped host_name and a `host=` token on their rows is rejected.
#
# GRAMMAR PROMISES readers rely on:
#   - `kernel=<value>` is ALWAYS followed by a single space and `uptime_s=`, so a reader delimits the kernel without a
#     `$` anchor (the feeder's SQL builder refuses a bare `$`).
#   - `kernel=` carries a value only when `uname -r` matches the anchored shape the reader also pins
#     (^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-[a-z0-9-]+$); anything else (empty, multi-line, upper-case flavour, shell
#     metacharacters, a failed read) is the literal `unreadable`. No raw host-controlled string ever reaches the line.
#   - A measurement failure is a token value (`unknown` / `unreadable`), NEVER a non-zero exit: this runs from a timer
#     (and, once the registry emitter ships in its follow-up PR, #12386, from a cron wrapper), and a failing unit would turn a missing apt list into a journal storm. The only non-zero
#     exit is 64 (usage: bad or missing role), which prints nothing on stdout.
#
# sec_updates is DISPLAY ONLY. It counts `^Inst .*-security` lines of a SIMULATED `apt-get -s upgrade` over the LOCAL
# package lists (no `apt-get update`, no network, no lock), so a stale list undercounts; it never feeds kernel_state.
# It is bounded by `timeout` (default 20 s) and is `unknown` on any failure or timeout.
#
# ENVIRONMENT. PATH is set explicitly to the system directories only (no /usr/local: this runs as root and a planted
# /usr/local/bin/{uname,apt-get,timeout} must not be picked up) and includes /usr/sbin: cron and systemd both start
# without it (the 2026-07-15 blind-host learning), and a bare `command not found` would read as a dark host. LC_ALL=C
# pins apt's output.
#
# TEST SEAM. Honoured ONLY when HKM_TEST=1 (no unit sets it): HKM_STUB_BIN_DIR (prepended to PATH), HKM_PROC_UPTIME,
# HKM_REBOOT_FILE, HKM_APT_TIMEOUT_S. host-kernel-marker.test.sh proves the seam is inert without HKM_TEST=1.

export LC_ALL=C
readonly REGISTRY_HOST_ID='soleur-registry'
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

UPTIME_FILE=/proc/uptime
REBOOT_FILE=/var/run/reboot-required
APT_TIMEOUT=20
if [[ "${HKM_TEST:-}" == 1 ]]; then
  if [[ -n "${HKM_STUB_BIN_DIR:-}" && -d "${HKM_STUB_BIN_DIR}" ]]; then PATH="${HKM_STUB_BIN_DIR}:${PATH}"; fi
  UPTIME_FILE="${HKM_PROC_UPTIME:-$UPTIME_FILE}"
  REBOOT_FILE="${HKM_REBOOT_FILE:-$REBOOT_FILE}"
  if [[ "${HKM_APT_TIMEOUT_S:-}" =~ ^[1-9][0-9]?$ ]]; then APT_TIMEOUT="$HKM_APT_TIMEOUT_S"; fi
fi

usage() {
  printf 'usage: host-kernel-marker.sh --role <web|inngest|registry>\n' >&2
  exit 64
}

role=""
role_seen=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --role)
      [[ $# -ge 2 && "$role_seen" -eq 0 ]] || usage
      role="$2"; role_seen=1; shift 2 ;;
    *) usage ;;
  esac
done
case "$role" in
  web | inngest | registry) : ;;
  *) usage ;;
esac

# kernel: only the anchored shape is ever printed.
kernel=unreadable
if k="$(uname -r 2>/dev/null)" && [[ "$k" =~ ^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-[a-z0-9-]+$ ]]; then
  kernel="$k"
fi

# uptime_s: integer part of the first /proc/uptime field.
uptime_s=unknown
up=""
{ read -r up _ < "$UPTIME_FILE"; } 2>/dev/null
if [[ "$up" =~ ^[0-9]{1,12}(\.[0-9]+)?$ ]]; then uptime_s="${up%%.*}"; fi

# reboot_required: marker file present -> 1; absent in a readable directory -> 0; unreadable directory -> unknown.
if [[ -e "$REBOOT_FILE" ]]; then
  reboot_required=1
elif [[ -d "${REBOOT_FILE%/*}" ]]; then
  reboot_required=0
else
  reboot_required=unknown
fi

# sec_updates: simulated upgrade over the local lists, bounded, display only.
sec_updates=unknown
if command -v timeout > /dev/null 2>&1 && command -v apt-get > /dev/null 2>&1; then
  if apt_out="$(timeout -k 2 "$APT_TIMEOUT" apt-get -s -o Debug::NoLocking=1 upgrade 2> /dev/null)"; then
    n="$(printf '%s\n' "$apt_out" | grep -c '^Inst .*-security')"
    if [[ "$n" =~ ^[0-9]{1,9}$ ]]; then sec_updates="$n"; fi
  fi
fi

line="SOLEUR_HOST_KERNEL v=1 role=${role} kernel=${kernel} uptime_s=${uptime_s} reboot_required=${reboot_required} sec_updates=${sec_updates}"

if [[ "$role" == registry ]]; then
  # The registry id is a CONSTANT, never whatever `hostname` prints: the helper (host-state.sh REGISTRY_HOST_ID) and the
  # dead-man feeder predicate pin this same literal, and a test asserts equality across all three.
  line="${line} host=${REGISTRY_HOST_ID}"
fi

printf '%s\n' "$line"
exit 0
HKMSCRIPTEOF
  chmod 0755 "$HKM_SCRIPT" || hkm_warn chmod_script "chmod failed (#12007)"
  cat > "$HKM_UNIT" <<'HKMUNITEOF' || hkm_warn write_unit "unit write failed (#12007)"
[Unit]
Description=Report the running kernel to the host log (SOLEUR_HOST_KERNEL, #12007)
Documentation=https://github.com/jikig-ai/soleur/issues/12007

[Service]
Type=oneshot
# SyslogIdentifier retags the unit's stdout away from the ExecStart basename `bash` to the identifier
# vector.toml Source 4 (host_scripts_journald) allowlists, so the one marker line reaches Better Stack off-box
# (hr-no-ssh-fallback-in-runbooks). Mirrored in vector.toml; the AC3 derived-tag test in vector-pii-scrub.test.sh
# derives this literal and reds if the allowlist entry and this line drift apart.
SyslogIdentifier=host-kernel-marker
# The collector reads uname, /proc/uptime, the reboot-required marker and the LOCAL apt lists; it needs no credential
# and no EnvironmentFile. It exits 0 on every measurement failure (the failure is a token value in the line).
TimeoutStartSec=60
Nice=10
# Background work: the simulated apt upgrade must never compete with the workload on the host. A MemoryMax OOM kill of apt must degrade
# sec_updates to `unknown`, not stop the unit before the line prints: systemd's default OOMPolicy (stop) would tear the whole unit down on
# the first kill in the cgroup, and the collector's contract is a printed line with token values, never a non-zero exit.
# OOMPolicy=continue keeps the unit running so the collector prints its row. It does not take the host down either way.
OOMPolicy=continue
IOSchedulingClass=idle
CPUSchedulingPolicy=idle
MemoryMax=256M
ExecStart=/usr/local/bin/host-kernel-marker.sh --role inngest
HKMUNITEOF
  cat > "$HKM_TIMER" <<'HKMTIMEREOF' || hkm_warn write_timer "timer write failed (#12007)"
[Unit]
Description=Report the running kernel every 6 hours and shortly after boot (SOLEUR_HOST_KERNEL, #12007)

[Timer]
# One row shortly after every boot, then 00:00/06:00/12:00/18:00 plus a randomized delay: at least one row per day
# survives a missed slot, and the 36 h dead-man tolerates five missed 6 h slots. Persistent=true replays
# one missed slot after downtime; the oneshot service cannot overlap itself.
OnBootSec=2min
OnCalendar=*-*-* 00/6:00:00
Persistent=true
RandomizedDelaySec=15min

[Install]
WantedBy=timers.target
HKMTIMEREOF
  systemctl daemon-reload || hkm_warn daemon_reload "daemon-reload failed (#12007)"
  # Observability, never a gate: `enable --now` arms the timer (OnBootSec does not refire on an already-booted host), and the immediate `start` ships
  # the first row now. Source 4 (vector.toml host_scripts_journald) allowlists the SyslogIdentifier.
  systemctl enable --now host-kernel-marker.timer || hkm_warn timer_enable "timer enable failed (#12007)"
  systemctl start host-kernel-marker.service || hkm_warn oneshot_start "oneshot non-zero (timer will retry in 6h)"
fi
# host-kernel-marker:end

# #5150: 7-day status-gated trace retention. Dedicated host only. A host that has not
# been replaced onto an image carrying these assets is not yet pruning. Missing assets
# log and skip; they do not fail bootstrap. The timer is enabled only after psql is
# present and --ensure-indexes succeeds. enable --now applies to the TIMER. The oneshot
# is not started here, and Persistent=false so a fresh boot does not catch up.
if [[ "$DOPPLER_PROJECT" == "soleur-inngest" ]]; then
  if [[ -f /tmp/inngest-trace-retention.sh \
        && -f /tmp/inngest-trace-retention.sql \
        && -f /tmp/inngest-trace-retention.sqlite.sql ]]; then
    install -d -o deploy -g deploy -m 0750 /var/lib/inngest
    install -d -m 0755 /usr/local/lib/soleur/inngest-trace-retention
    install -m 0755 /tmp/inngest-trace-retention.sh /usr/local/lib/soleur/inngest-trace-retention/inngest-trace-retention.sh
    install -m 0644 /tmp/inngest-trace-retention.sql /usr/local/lib/soleur/inngest-trace-retention/inngest-trace-retention.sql
    install -m 0644 /tmp/inngest-trace-retention.sqlite.sql /usr/local/lib/soleur/inngest-trace-retention/inngest-trace-retention.sqlite.sql
    cat > /etc/systemd/system/inngest-trace-retention.service <<'RETENTIONUNITEOF'
[Unit]
Description=Expire finished Inngest trace and log history after 7 days (#5150)
ConditionPathExists=/etc/default/inngest-server

[Service]
Type=oneshot
User=deploy
Group=deploy
PrivateTmp=true
EnvironmentFile=/etc/default/inngest-server
ExecStart=/usr/bin/flock -n /run/lock/inngest-trace-retention.lock @@DOPPLER_BIN@@ run --config @@DOPPLER_CONFIG@@ -- /usr/local/lib/soleur/inngest-trace-retention/inngest-trace-retention.sh
RETENTIONUNITEOF
    cat > /etc/systemd/system/inngest-trace-retention.timer <<'RETENTIONTIMEREOF'
[Unit]
Description=Daily Inngest trace retention (#5150)

[Timer]
OnCalendar=daily
Persistent=false
RandomizedDelaySec=30min
AccuracySec=15min

[Install]
WantedBy=timers.target
RETENTIONTIMEREOF
    sed -i "s|@@DOPPLER_BIN@@|${DOPPLER_BIN}|; s|@@DOPPLER_CONFIG@@|${DOPPLER_CONFIG}|" /etc/systemd/system/inngest-trace-retention.service
    if ! command -v psql >/dev/null 2>&1; then
      DEBIAN_FRONTEND=noninteractive apt-get update -y || log "warn: apt-get update failed; trace retention timer stays disabled (#5150)"
      DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql-client || log "warn: postgresql-client install failed; trace retention timer stays disabled (#5150)"
    fi
    if ! command -v psql >/dev/null 2>&1 || [[ -z "${DOPPLER_BIN}" ]]; then
      log "warn: trace retention timer not enabled (psql or doppler missing) (#5150)"
    elif (
      set -a
      # The token stays in this subshell. doppler run injects the database URI into the child.
      . /etc/default/inngest-server
      set +a
      exec "$DOPPLER_BIN" run --config "$DOPPLER_CONFIG" -- /usr/local/lib/soleur/inngest-trace-retention/inngest-trace-retention.sh --ensure-indexes
    ); then
      systemctl daemon-reload
      systemctl enable --now inngest-trace-retention.timer || log "warn: trace retention timer enable failed (#5150)"
      log "trace retention timer enabled (#5150)"
    else
      log "warn: trace retention indexes were not ensured; timer not enabled (#5150)"
    fi
  else
    log "warn: trace retention assets not staged at /tmp; timer not installed (#5150)"
  fi
fi

# #6178: enable the cutover flip poll timer (dedicated host only; daemon-reload above
# already picked up the new units). It SHIPS ENABLED and is NEVER disabled for the host's
# whole life (P0-1) — the FSM flag on soleur-inngest/prd is the sole gate, and keeping the
# 30s poll enabled is what makes a later out-of-band rollback write observable no-SSH.
if [[ "${DEDICATED_FLIP:-0}" == "1" ]]; then
  systemctl enable --now inngest-cutover-flip.timer
  log "cutover flip poll timer enabled (#6178)"
fi

# In-place upgrade completion marker. Logged even when the restart above was refused
# (its warn line and inngest-server-start-REFUSED marker report that case).
if [[ -n "${UPGRADE_FROM:-}" ]]; then
  log "upgrade complete: $UPGRADE_FROM → $INNGEST_CLI_VERSION"
fi

log "bootstrap complete: inngest-server $INNGEST_CLI_VERSION active on 127.0.0.1:8288"

# ----------------------------------------------------------------------
# Vector observability shipper — ships journald + host_metrics to Better
# Stack Logs via Vector's native `better_stack_logs` sink (#4273 pivot
# from the original Sentry envelope target). ci-deploy.sh still captures
# stderr at the sudo boundary into /tmp/inngest-bootstrap-stderr.log so
# any future failure surfaces via the deploy-status endpoint without
# needing SSH (permanent diagnostic kept post-pivot).
# The sink reads BETTERSTACK_LOGS_TOKEN, Doppler-injected at ExecStart via
# `doppler run --config prd` (the project resolves from DOPPLER_PROJECT in the
# EnvironmentFile, #6555). On the dedicated arm64 host that token lives in the
# isolated soleur-inngest project (#6197).
#
# Idempotency: matches the inngest path — version file at
# `/var/lib/vector/version`, sha256-verify on download, skip-install when
# version matches.
# ----------------------------------------------------------------------

VECTOR_CLI_VERSION="${VECTOR_CLI_VERSION:-}"
VECTOR_CLI_SHA256="${VECTOR_CLI_SHA256:-}"
# arm64 support (#6197): mirror the INNGEST_CLI_ARCH pattern (:37/:53-56). Default amd64
# PRESERVES the co-located web host (cross-consumer edit — hr-type-widening-cross-consumer-grep).
# Vector's release triple names arm64 as `aarch64` (NOT `arm64`, ≠ the Inngest CLI's
# `linux_arm64`), so the map below translates arm64→aarch64 for Vector specifically.
VECTOR_CLI_ARCH="${VECTOR_CLI_ARCH:-amd64}"
case "$VECTOR_CLI_ARCH" in
  amd64) vec_triple="x86_64-unknown-linux-musl" ;;
  arm64) vec_triple="aarch64-unknown-linux-musl" ;;
  *) echo "ERROR: VECTOR_CLI_ARCH must be amd64 or arm64 (got '$VECTOR_CLI_ARCH')" >&2; exit 1 ;;
esac

if [[ -z "$VECTOR_CLI_VERSION" || -z "$VECTOR_CLI_SHA256" ]]; then
  log "warn: VECTOR_CLI_VERSION + VECTOR_CLI_SHA256 unset — skipping Vector install (observability shipper deferred until next bootstrap)"
else
  readonly VECTOR_INSTALL_PATH="/usr/local/bin/vector"
  readonly VECTOR_VERSION_FILE="/var/lib/vector/version"
  readonly VECTOR_CONFIG_DIR="/etc/vector"
  readonly VECTOR_CONFIG="$VECTOR_CONFIG_DIR/vector.toml"
  readonly VECTOR_UNIT="/etc/systemd/system/vector.service"
  readonly VECTOR_DOWNLOAD_URL="https://packages.timber.io/vector/${VECTOR_CLI_VERSION}/vector-${VECTOR_CLI_VERSION}-${vec_triple}.tar.gz"

  install_vector_binary() {
    local current=""
    [[ -f "$VECTOR_VERSION_FILE" ]] && current="$(cat "$VECTOR_VERSION_FILE")"
    if [[ "$current" == "$VECTOR_CLI_VERSION" && -x "$VECTOR_INSTALL_PATH" ]]; then
      log "vector $VECTOR_CLI_VERSION already installed; skipping download"
      return 0
    fi
    log "downloading vector $VECTOR_CLI_VERSION"
    local tmp attempt rc actual_sha=""
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' RETURN
    # One stalled transfer used to end the install: a single `curl --max-time 120` timed out at
    # 11.9 of 45 MB on the 2026-09-24 replace, the checksum then refused the partial file, and the
    # host booted with no log shipper. Retry up to 4 times. `-C -` resumes the partial file, so
    # progress accumulates across attempts instead of restarting. The checksum is checked after
    # every attempt, whatever curl returned: the bytes on disk decide, not curl's exit code.
    # This runs after inngest-server has started, so the extra time never delays scheduling.
    # Worst case: 4 x 180s plus 30s of backoff.
    for attempt in 1 2 3 4; do
      rc=0
      curl -fsSL -C - --connect-timeout 15 --max-time 180 -o "$tmp/vector.tar.gz" "$VECTOR_DOWNLOAD_URL" || rc=$?
      if [[ -s "$tmp/vector.tar.gz" ]]; then
        actual_sha="$(sha256sum "$tmp/vector.tar.gz" | awk '{print $1}')"
        [[ "$actual_sha" == "$VECTOR_CLI_SHA256" ]] && break
        # Start clean when resuming cannot help:
        #   rc 0      curl finished and the bytes are wrong, so appending would extend a bad file;
        #   rc 33/36  the server will not resume (it ignores Range), so every later `-C -` would
        #             fail the same way against the same partial file.
        case "$rc" in
          0|33|36)
            log "warn: vector download attempt $attempt: discarding the partial file (curl rc=$rc)"
            rm -f "$tmp/vector.tar.gz"
            actual_sha=""
            ;;
        esac
      fi
      log "warn: vector download attempt $attempt incomplete (curl rc=$rc)"
      if [[ "$attempt" -lt 4 ]]; then sleep $((attempt * 5)); fi
    done
    if [[ "$actual_sha" != "$VECTOR_CLI_SHA256" ]]; then
      # Name the last curl rc: with a dead network there is no file to hash, and a checksum
      # message alone would point at the wrong cause.
      log "error: vector download failed after $attempt attempts (last curl rc=$rc, last sha256=${actual_sha:-none}, expected $VECTOR_CLI_SHA256)"
      return 1
    fi
    tar -xzf "$tmp/vector.tar.gz" -C "$tmp"
    install -m 0755 "$tmp"/vector-${vec_triple}/bin/vector "$VECTOR_INSTALL_PATH"
    mkdir -p "$(dirname "$VECTOR_VERSION_FILE")"
    echo "$VECTOR_CLI_VERSION" > "$VECTOR_VERSION_FILE"
  }

  install_vector_binary || { log "warn: vector install failed; skipping rest of observability bootstrap"; }

  if [[ -x "$VECTOR_INSTALL_PATH" ]]; then
    # The config file content is templated by the OCI build (same delivery
    # as the systemd-unit heredoc above). The bootstrap script's caller
    # is responsible for ensuring vector.toml exists at /tmp/vector.toml
    # before invocation; if missing, we skip the rest gracefully.
    if [[ -f /tmp/vector.toml ]]; then
      mkdir -p "$VECTOR_CONFIG_DIR" /var/lib/vector
      install -m 0644 /tmp/vector.toml "$VECTOR_CONFIG"
      # #6396: render the shared vector.toml's @@HOST_NAME@@ sentinel to THIS host's Better
      # Stack host_name. The inngest path pins the literal `soleur-inngest-prd` (byte-identical
      # to pre-#6396 — all hosts multiplex into Logs source 2457081; host_name is the sole
      # discriminator). The ungated web-host path renders the TF-injected per-host server name.
      # Keep in lockstep with the two @@HOST_NAME@@ sites in vector.toml (tag_journald + tag_metrics).
      sed -i 's|@@HOST_NAME@@|soleur-inngest-prd|g' "$VECTOR_CONFIG"
      chown -R deploy:deploy /var/lib/vector
      # Log the sha256 of the installed config so cat-deploy-state's
      # journal tail proves what content actually reached disk. Bitten
      # 2026-05-21 by the stale `/tmp/vector.toml` reuse path; the hash
      # comparison surfaces drift between the OCI-bundled config and
      # what vector.service is actually reading.
      log "vector config installed: sha256=$(sha256sum "$VECTOR_CONFIG" | awk '{print $1}')"
    fi

    if [[ -f "$VECTOR_CONFIG" ]]; then
      cat > "$VECTOR_UNIT" <<'VECTOREOF'
[Unit]
Description=Vector observability shipper (journald + host_metrics -> Better Stack Logs)
After=network-online.target inngest-server.service
Wants=network-online.target
# SKIP-VS-FAIL (#9962, the #9939 pattern): /etc/default/inngest-server is a late-runcmd write —
# a missing file must SKIP the shipper, never FAIL it into the RestartSec=10 crash-loop storm.
# The EnvironmentFile= line stays unprefixed: once a start IS attempted, an absent file still
# fails the unit — the fail-closed contract is retained.
ConditionPathExists=/etc/default/inngest-server

[Service]
Type=simple
EnvironmentFile=/etc/default/inngest-server
# Vector needs Doppler-injected BETTERSTACK_LOGS_TOKEN (and any other
# secrets the config references). doppler run resolves them at
# ExecStart time.
ExecStart=/usr/bin/doppler run --config @@DOPPLER_CONFIG@@ -- /usr/local/bin/vector --config /etc/vector/vector.toml
Restart=on-failure
RestartSec=10
User=deploy
Group=deploy
SupplementaryGroups=systemd-journal
MemoryMax=256M
CPUQuota=50%
ProtectSystem=strict
ProtectHome=read-only
PrivateTmp=true
ReadWritePaths=/var/lib/vector
ReadOnlyPaths=/etc/vector
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
VECTOREOF
      # #9175: @@DOPPLER_CONFIG@@ resolves at provision time from the normalized env
      # export — prod emits `prd`, the rehearsal host emits its scratch config name.
      # Same sentinel+sed pattern as @@DOPPLER_BIN@@ in the heartbeat unit.
      sed -i "s|@@DOPPLER_CONFIG@@|${DOPPLER_CONFIG}|g" "$VECTOR_UNIT"
      if grep -qF '@@' "$VECTOR_UNIT"; then
        log "ERROR: vector.service still carries an unsubstituted sentinel after render"
        exit 1
      fi
      # #6555: the vector unit dropped `--project` and resolves the project from
      # EnvironmentFile=/etc/default/inngest-server (DOPPLER_PROJECT) at runtime — no
      # @@DOPPLER_PROJECT@@ sentinel remains, so the re-read/substitute/rewrite round-trip that
      # was here is removed (the unit is already complete as written by the heredoc above). This
      # also settles the deferred arm64-Vector concern: when the dedicated host later sets
      # VECTOR_CLI_*, the unit resolves soleur-inngest from the env-file + scoped token, never a
      # hardcoded `--project soleur`.

      # All four vector.toml journald sources hardcode `journal_directory = "/var/log/journal"`
      # (a PERSISTENT journal). On web-1 that directory is created by
      # terraform_data.journald_persistent's remote-exec — but that provisioner targets
      # `hcloud_server.web["web-1"]` ONLY. The inngest host has no such provisioner and gets a
      # persistent /var/log/journal purely by OS-image accident. If a future image ships
      # Storage=volatile, every journald source here silently reads nothing and the host goes
      # dark through the exact channel this bootstrap spent #6617a wiring up — including the new
      # liveness probe. Create it here rather than inherit the accident. Same two idempotent
      # steps journald_persistent uses (mkdir first so tmpfiles has a dir to fix ownership/ACLs
      # on), then assert, so a failure is loud at boot instead of silent forever.
      mkdir -p /var/log/journal
      systemd-tmpfiles --create --prefix /var/log/journal 2>/dev/null || true
      if [ -d /var/log/journal ]; then
        # Migrate anything still volatile in /run, so rows written before this point are not
        # stranded outside the directory Vector is about to read.
        systemctl restart systemd-journald 2>/dev/null || true
        journalctl --flush 2>/dev/null || true
        log "journald: /var/log/journal present (Vector's journal_directory); flushed"
      else
        # Fail LOUD, not closed: Vector still starts (some sources may work), but this warning
        # ships via the phone-home path and names the exact cause.
        log "warn: /var/log/journal ABSENT after mkdir — vector.toml journald sources will read nothing"
        [ -x /usr/local/bin/inngest-boot-phone-home.sh ] \
          && /usr/local/bin/inngest-boot-phone-home.sh journal-dir-MISSING "vector journal_directory /var/log/journal could not be created" || true
      fi

      systemctl daemon-reload
      # `enable --now` is a no-op when the unit is already running; the
      # new config would never be picked up by an already-running vector
      # process. Replace with explicit enable + restart so each deploy
      # gives Vector a clean reload (it reads /etc/vector/vector.toml
      # only at start, not on SIGHUP without explicit reload mapping).
      # Surfaced 2026-05-21: v1.1.7 deploy reported "active" but kept
      # running the v1.1.6 Sentry-sink config.
      systemctl enable vector.service 2>/dev/null || true
      systemctl restart vector.service || log "warn: vector.service failed to (re)start; check journalctl -u vector.service"
      log "vector observability shipper restarted"
    else
      log "warn: $VECTOR_CONFIG missing — vector installed but not started"
    fi
  fi
fi
