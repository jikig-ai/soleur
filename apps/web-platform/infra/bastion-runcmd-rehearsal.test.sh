#!/usr/bin/env bash
# bastion-runcmd-rehearsal.test.sh — soleur-bastion's first boot, rehearsed under REAL cloud-init (#12941).
#
# PROPERTY. The rendered bastion user-data (bastion-cloud-init.yml through terraform's own
# templatefile, the four scripts embedded as raw text, the credential env files (heartbeat, kernel-marker) base64), seeded as NoCloud and booted by real cloud-init
# with systemd as PID 1 in the pinned ubuntu:26.04 image, reaches `fresh_boot_ready` with no fatal;
# and each named boot fault class makes it report `fresh_boot_not_ready_<stage>` (or the named
# missing evidence) for the stage that owns the fault. A stub Sentry on its own container records the
# boot trail over https, across a real network hop and through the loaded nftables chain.
#
# WHAT A GREEN RUN PROVES: bootcmd, write_files, cc_ssh, apt_configure and every runcmd item ran on
# the rendered bytes; the apt stage completes with the baseline already written; the https sources
# survive apt_configure; egress_load loads the allowlist and the allowlisted paths work for root and
# _apt only (the heartbeat's for root only); a stage failure reaches the stub with a detail naming the reason; the kernel-settle
# reboot branch re-runs runcmd once and ends ready. WHAT IT DOES NOT PROVE (divergences, CTO Q8):
#
#   divergence                                          leaves untested
#   names pinned with --add-host                        the resolver rows `ip daddr { 185.12.64.1,
#                                                       185.12.64.2 } udp/tcp dport 53` and real DNS
#                                                       under the loaded chain
#   NoCloud datasource, no metadata service             the `meta skuid 0 ip daddr 169.254.169.254
#                                                       tcp dport 80 accept` row, the Hetzner datasource
#   fixture CA, docker cp'd before start to             the real Sentry certificate chain
#     /usr/local/share/ca-certificates/brh.crt plus a
#     host-built bundle at /etc/ssl/certs (CTO Q23)
#   dummy linux-image-generic 999:0.0.0-1 and           the real kernel install and its ~895 MB download
#     linux-image-0.0.0-1-generic
#   /usr/local/sbin/uname and /usr/local/sbin/reboot    the real reboot and the real kernel string
#     shims (runcmd's PATH puts /usr/local/sbin first)
#   10.0.1.70/32 on lo (CTO Q21; the private_ip stage   the hot-attached Hetzner private NIC, and the
#     matches the address on any interface)             networkd file write_files installs for it
#   containers share the host boot_id (CTO Q24); the    `journalctl -b`'s per-boot scoping; on the real
#     same holds for `_egress_why`'s `-b               host it separates the settle reboot's two boots
#     _SYSTEMD_UNIT=` read (CTO Q29)
#   `container=docker`; systemd-sysctl, -binfmt,        nothing the template uses (it calls no sysctl,
#     -modules-load, -udevd, -udev-trigger masked;      modprobe or udev); timesyncd is NOT masked and
#     journald ReadKMsg=no (CTO Q21);                   skips itself (ConditionVirtualization=!container);
#     systemd-networkd-wait-online.service drop-in      Docker configures eth0 directly before PID 1, so
#     ExecStart=/bin/true (#13777)                      cloud-init 26.2's wait-online would hang 120 s
#   getty@, console-getty and getty.target masked       no getty runs on the real host's first boot path;
#     (CTO Q27; BRH_GETTY_UNMASKED refuses an image     under --privileged one would own the host's tty1
#     that lacks the masks, before any boot)
#   cloud-init from the archive (version printed)       whatever cloud-init the Hetzner image bakes
#   IMAGE_ASSUMED installed into the fixture            whether the Hetzner image really ships it
#   the heartbeat stub answers for uptime.betterstack   the vendor's real answers, and the /fail arm of
#     .com; containers share the host's uptime            a stale stamp (bastion.test.sh HEARTBEAT owns it)
#   tcp/80 closed in the netns of M2 and B2             the real host, where :80 answers until egress_load,
#                                                       so M2's mutation would die at apt_path
#   the empty-DSN render arm is not booted              it dies silently at egress_load by design; the
#                                                       birth interlock refuses an empty DSN
#
# TWO BASELINES (CTO Q10). Every row boots the MINIMAL image (IMAGE_ASSUMED only, built with
# --no-install-recommends so systemd's Recommends cannot add systemd-timesyncd and its user); row
# B1-C boots the CLOUD-FAITHFUL layer (CLOUD_IMAGE_PKGS, the packages of the public noble cloud image
# the template depends on). They catch opposite fault classes: the minimal image reds a template that
# relies on the image for a user its rules name (FA), the cloud image reds a template that breaks when
# a package it installs is already there (the M1 conffile class, reversed).
#
# ROWS. B1 healthy (+ B1-E egress probes, B1-P PartOf/refresh, P7 private-ip stanza), B2 reboot branch
# (two boots), M1 conffile, M2 preserve_sources_list removed (dies at connect() with tcp/80 closed, whatever
# the archive answers; never declined once booted), F1 egress_load fatal, F1-M flush removed, FA NTP user dropped, B1-C
# cloud-faithful, HB404 the heartbeat endpoint answers 404 (#13113: one heartbeat_first_beat warning, still ready).
# KERNEL MARKER (#13157): every row that reaches the beat also gets a Logs ingest stub (202 on POST /), and the
# seed is the STORED user_data (terraform's base64gzip() of the render, base64-decoded), so NoCloud boots the
# bytes Hetzner holds; B1 and B1-C assert the first-boot marker POST reached the stub with a grammar line.
# 13 rows, 14 boots (B2 boots twice), in three waves of four, four and five. B1, B2, B1-C and HB404 each get a heartbeat stub on its own address, so a
# beat proves the heartbeat's own ALLOW row. (#12867 C-a, CTO Q2) C1, in the third wave, boots the connector-on render
# degraded (no release, no origin): install and probe warnings, the unit never started, the host still ready. The probe
# warning must name exactly the origins lock's data lines, in order (#13918).
#
# VERDICTS. PASS, FAIL, SKIP (a boot row declined by the archive, ADR-188; never a PASS, CTO Q7) or
# PARTIAL (a local subset). SKIP exits 0 only on GITHUB_EVENT_NAME pull_request or push, which gate
# nothing; any other event (a dispatched birth-gate run), or none under CI, turns it into
# `FAIL (BRH_SKIP_ON_GATE_EVENT)` (CTO Q28). CI means CI or GITHUB_ACTIONS is set. Under GitHub
# Actions every red exit leaves an `::error title=bastion-boot-rehearsal::` annotation: one per failed
# assertion, or one naming the verdict reason (a refusal, the floor, a gate-event SKIP) when none failed.
#
# LOCAL SUBSETS. BRH_STATIC_ONLY=1 boots nothing (the self-tests, the image checks, S0 and S1) but
# still builds the fixture images, so it needs the archive; BRH_ROWS=B1,F1 boots
# only the named rows. Both end `bastion-runcmd-rehearsal: PARTIAL (...)`, never PASS, and both are
# refused under CI (BRH_SUBSET_REFUSED). BRH_KEEP_TMP=1 keeps the work dir on a pass (it is always kept
# on a failure, with private keys and seed user-data deleted first). BRH_ARCHIVE_PIN=<ip> pins the
# archive names to an address (Test Scenario 4, refused under CI).
#
# MUTATION ANCHORS. The template lines this file edits for M1, M2, F1-M and FA live in the ANCHORS
# block below. A miss prints `BRH_ANCHOR_MISS:<row> anchor=...`: either the template line was reworded
# (update the anchor here) or the fix the row guards was reverted (FA's anchor is the FAULT-A apt line;
# bastion.test.sh egress row 23 reds that revert on substance).
#
# STALE RUNS. A run killed without its EXIT trap leaves `brh-<pid>-*` containers and networks and a
# `brh.*` work dir under $TMPDIR (the base the work dir is created in); the
# next run reaps containers and networks whose <pid> is dead and that are over an hour old (age from
# docker's own Created field: RFC 3339 for a container, `{{.Created.Unix}}` for a network, since
# `date -d` rejects the network's Go time form), under the subnet flock, and this user's work dirs
# there older than 12 h.
#
# Run: bash apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh   (CI: job bastion-boot-rehearsal)
# pyramid-justified: e2e layer by necessity (CTO Q1, Q6): the two shipped faults (FAULT-A, nft refusing the user a package never installed; FAULT-B, the boilerplate fatal detail) were invisible to every static pin and reproduce only under real cloud-init, dpkg, nft and journald.
# Presence under apps/web-platform/infra/ IS registration — run-registered-suites.sh (#8736).
# shellcheck source-path=SCRIPTDIR
# shellcheck disable=SC2016,SC2319  # single-quoted scripts expand in the containers; "$(cond; echo $?)" turns a condition into an rc argument
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
SELF="$DIR/$(basename "${BASH_SOURCE[0]}")"
TPL="$DIR/bastion-cloud-init.yml"
EGRESS_SH="$DIR/bastion-egress.sh"
BEAT_SH="$DIR/bastion-heartbeat.sh"
BKM_SH="$DIR/bastion-kernel-marker.sh"
BJL_SH="$DIR/bastion-jump-log.sh"
PROOF_SH="$DIR/bastion-hostkey-proof.sh"
# (#12867 PR B) The jump inputs the render takes, read from the lock bastion.test.sh JUMP holds equal to bastion.tf's derivation.
JUMP_LOCK="$DIR/bastion-jump-inputs.lock"
read -r -a JUMP_TARGETS <<<"$(sed -n 's/^jump_targets //p' "$JUMP_LOCK")"
SSH_SOURCE_IP="$(sed -n 's/^ssh_source_ip //p' "$JUMP_LOCK")"
JF_TARGET="${JUMP_TARGETS[${#JUMP_TARGETS[@]}-1]}"   # JF forwards to the last permitted target (git-data's)
JF_DENIED=10.0.1.30                                    # a private address outside the jump set
# (#12867 C-a) The connector inputs: the helper raw, and the origin elements from the committed origins lock (as
# bastion.tf joins local.bastion_connector_origins). Off in every row but C1 (RENDER_CONN=true; CTO Q2): C1 boots
# the connector-on STORED render with the release fetch failing (github.com pinned to 192.0.2.1, unroutable) and
# nothing at the origin addresses (each unroutable), so it proves the degraded path only: install warning, probe
# warning, the unit never started, the host still ready. DIVERGENCE: a shell stub stands at /usr/bin/cloudflared
# (copied before start) so the probe gets past why=not_installed; no real cloudflared ever runs here.
CONN_SH="$DIR/bastion-connector.sh"
ORIGINS_LOCK="$DIR/bastion-connector-origins.lock"
ORIGIN_ELEMS="$(grep -vE '^[[:space:]]*(#|$)' "$ORIGINS_LOCK" | sed 's/:/ . /' | paste -sd, - | sed 's/,/, /g')"
# (#12868 PR 1) The host tunnel.tf's deploy. origin names, at its var.web_hosts address on :9443 (local.bastion_deploy_origin).
DEPLOY_KEY="$(sed -nE 's/^  tunnel_origin_deploy +=.*\["(web-[0-9]+)"\]\.private_ip\}:9443"$/\1/p' "$DIR/tunnel.tf")"
DEPLOY_ORIGIN="$(K="${DEPLOY_KEY:-none}" awk 'index($0, "    \"" ENVIRON["K"] "\" = {") == 1 && match($0, /private_ip = "[0-9.]+"/) { print substr($0, RSTART + 14, RLENGTH - 15) ":9443" }' "$DIR/variables.tf")"
case "$DEPLOY_ORIGIN" in *.*.*.*:9443) : ;; *) printf 'HARNESS: the deploy. origin not read from tunnel.tf and variables.tf\n' >&2; exit 2 ;; esac
CONN_TOKEN="BrhTunnelTok3n-synthesized-0000"   # synthesized; never a live value
# C1's unroutable addresses (a prohibit route each, checked on boot): the release host's pin and every origin.
C1_GITHUB_IP=192.0.2.1
C1_DEAD="$C1_GITHUB_IP $(grep -vE '^[[:space:]]*(#|$)' "$ORIGINS_LOCK" | cut -d: -f1 | sort -u | paste -sd' ' -)"
# (#13918) The whole detail C1's probe warning must carry: every lock data line, in the lock's order, and nothing else.
# _emit cuts a detail at 200 bytes, where an exact match would compare a truncated list.
C1_PROBE_WANT="why=unreachable $(grep -vE '^[[:space:]]*(#|$)' "$ORIGINS_LOCK" | paste -sd' ' -)"
if [ "$C1_PROBE_WANT" = "why=unreachable " ] || [ "${#C1_PROBE_WANT}" -gt 200 ]; then
  printf 'HARNESS: %s has no data line, or its probe detail (%s bytes) is over the 200 _emit keeps\n' "$ORIGINS_LOCK" "${#C1_PROBE_WANT}" >&2; exit 2; fi
GD_SUITE="$DIR/git-data-runcmd-rehearsal.test.sh"
CREATE_WF="$ROOT/.github/workflows/bastion-host-create.yml"
# The birth-readiness interlock both routes call (F1, #12879): its `for lit in` list is the anchor.
READINESS_LIB="$ROOT/scripts/lib/bastion-birth-readiness.sh"
TRAIL_READER="$DIR/scripts/fresh-host-boot-trail.sh"
APT_LIB="$DIR/lib/apt-bounded.sh"
TAB=$'\t'

# ── Constants (the budget is derived from these; CTO Q14) ───────────────────────────────────────
PRE_BUILD_S=70      # job start to the build's start, measured under 70 s over 30 jobs (#13286)
POST_DEADLINE_S=45  # deadline to the job's end: re-probe, verdict, failure upload (#13286)
BOOT_CAP_S=150      # per boot: about 2x the slowest single boot measured (73 s)
BUILD_CAP_S=300     # both fixture images, cold
APT_BUDGET_S=270    # apt seconds shared by the two image builds: three 90 s attempts (lib/apt-bounded.sh)
CLOUD_INIT_RECORDED=26.2
ROWS=(B1 B2 M1 M2 F1 F1-M FA B1-C HB404 HK SL SL-G C1)
# Three waves of four, four and five rows: 13 rows, 14 boots. (#12867 PR B) Three more boots in the same three waves, so the deadline (and the CI job's
# 18-minute ceiling, checked below) is unchanged. B2's container also carries RL, RB, RB-G and RB-M, which are
# restarts of an already-booted host, not cloud-init boots.
# (#12867 C-a, CTO Q2) C1 joins the third wave (its worst row still boots once, so the deadline stays 900 s).
WAVES=("B1 B2 M1 HK" "M2 F1 F1-M SL" "FA B1-C HB404 SL-G C1")
declare -A ROW_BOOTS=([B1]=1 [B2]=2 [M1]=1 [M2]=1 [F1]=1 [F1-M]=1 [FA]=1 [B1-C]=1 [HB404]=1 [HK]=1 [SL]=1 [SL-G]=1 [C1]=1)
declare -A ROW_MODE=([B1]=settled [B2]=reboot [M1]=settled [M2]=settled [F1]=settled [F1-M]=settled [FA]=settled [B1-C]=settled [HB404]=settled [HK]=settled [SL]=settled [SL-G]=settled [C1]=settled)
declare -A ROW_IMG=([B1]=min [B2]=min [M1]=min [M2]=min [F1]=min [F1-M]=min [FA]=min [B1-C]=cloud [HB404]=min [HK]=min [SL]=min [SL-G]=min [C1]=min)
# Assertions each row makes (its assert_* function); a row that makes a different number is a FAIL.
declare -A ROW_CASES=([B1]=48 [B2]=23 [M1]=4 [M2]=5 [F1]=4 [F1-M]=5 [FA]=2 [B1-C]=19 [HB404]=5 [HK]=4 [SL]=5 [SL-G]=4 [C1]=15)
STATIC_CASES=122

# IMAGE_ASSUMED — the declared contract with the Hetzner image (ADR-327 amendment) AND the minimal
# fixture's install list: packages the template uses but never installs, and the users its rules or
# its egress set name that come from the base system. systemd-timesyncd is deliberately NOT here: the
# template installs it (FAULT-A).
IMAGE_ASSUMED=(ca-certificates curl openssh-server iproute2)
IMAGE_ASSUMED_USERS=(root _apt systemd-network)
MIN_PKGS=(systemd systemd-sysv dbus cloud-init python3 openssl "${IMAGE_ASSUMED[@]}")
# CLOUD_IMAGE_PKGS — from noble-server-cloudimg-amd64.manifest, serial 20261017 (664 packages),
# retrieved 2026-11-20: the manifest's packages the template depends on or that own a user, unit or
# conffile it touches. Never fetched at run time; a refresh is a reviewed edit of this array.
CLOUD_IMAGE_PKGS=(apt ca-certificates cloud-init curl iproute2 nftables openssh-server systemd systemd-resolved systemd-timesyncd)

# The expected stage literals. The terminal three are anchored on the birth-readiness interlock
# (scripts/lib/bastion-birth-readiness.sh, which both bastion routes call) below, so one diff cannot rename a stage in the template and here at once.
ST_READY=fresh_boot_ready
ST_FATAL=fresh_boot_not_ready_
ST_COMPLETE=cloud_init_complete
# (#12867 PR B) ssh_hostkey and ssh_listen each send an info breadcrumb once passed.
HEALTHY_TRAIL=(runcmd_start egress_load ssh_hostkey ssh_listen "$ST_COMPLETE" "$ST_READY")
REBOOT_TRAIL=(runcmd_start kernel_reboot runcmd_start egress_load ssh_hostkey ssh_listen "$ST_COMPLETE" "$ST_READY")
DSN="https://pubkey123@o1.ingest.de.sentry.io/4242"   # bastion.test.sh's fixture DSN
INGEST=o1.ingest.de.sentry.io
HB_HOST=uptime.betterstack.com
HB_PATH=/api/v1/heartbeat/brh-beat       # the stub answers 200
HB_PATH_404=/api/v1/heartbeat/brh-404    # the stub answers 404
HB_ROWS=" B1 B2 B1-C HB404 SL SL-G C1 "     # rows that reach the first beat (and the first marker post, #13157)
LOGS_HOST=s0000001.fixture-region.betterstackdata.com  # the kernel marker's Logs ingest stub (#13157): the ingest shape the emitter requires, pinned to the stub by --add-host; id 0000001 is no source
LOGS_TOKEN=BrhLogsTok3n0000              # synthesized; the stub answers 202 only to this bearer
# The second beat: OnBootSec=60 can fire soon after the explicit first beat, so a pair 45 s apart can
# take until OnUnitActiveSec's next elapse (measured from a 15 s boot: 105 s).
HB_WAIT_S=110

# ── ANCHORS (template lines the mutation rows edit; see the header) ─────────────────────────────
A_M1_FROM='  - path: /etc/soleur/bastion-nftables.conf
'
A_M1_TO='  - path: /etc/nftables.conf
'
A_M2_FROM='apt:
  preserve_sources_list: true
'
A_F1M_FROM='      if [ "$STAGE" = egress_load ]; then nft flush ruleset 2>/dev/null || :; fi
'
A_FA_FROM='curl linux-image-generic nftables systemd-timesyncd;'
# (#13157) The kernel marker's boot stage, pinned statically (no boot exercises its failure arm, R5 dissent):
# the fatal timer enable under STAGE=kernel_marker_timer, and the non-fatal first post (a warning, no exit).
A_KM_ENABLE='    STAGE=kernel_marker_timer
    systemctl enable --now bastion-kernel-marker.timer || {
'
A_KM_FIRST_POST='      _emit "soleur-cloud-init boot stage" kernel_marker_first_post warning
      rm -f $D
    }
'
A_FA_TO='curl linux-image-generic nftables;'
# (#12867 PR B) HK: the pin rendered with another key's public half (the TO is built from the fixture in do_renders).
A_HK_FROM='  - path: /etc/soleur/bastion-ssh-pin
    content: |
      ${host_ssh_ed25519_public_key}
'
# SL: a fatal right after ssh_listen's positive check, with sshd up and a soleur-jump process running (its pid kept).
A_SL_FROM='[ "$i" -lt 15 ] || { _sl_why; exit 1; }; sleep 1; done
    _emit "soleur-cloud-init boot stage" ssh_listen info
'
A_SL_TO='[ "$i" -lt 15 ] || { _sl_why; exit 1; }; sleep 1; done
    setpriv --reuid=soleur-jump --regid=nogroup --clear-groups sleep 600 >/dev/null 2>&1 &
    echo $! > /var/lib/brh/sl-jump.pid
    _sl_why; exit 1
    _emit "soleur-cloud-init boot stage" ssh_listen info
'
# SL-G: the gate's env names another source, so the proof passes and the gate refuses at ssh_listen.
A_SLG_FROM='      SSH_SOURCE_IP=${ssh_source_ip}
'
A_SLG_TO='      SSH_SOURCE_IP=10.0.1.99
'

# ── Instrument (ADR-193) ───────────────────────────────────────────────────────────────────────
cases=0; passes=0; fails=0; SKIPPED_ASSERTIONS=0
# The verdict reads FAILURES (append-only), never a counter sum (#7565).
FAILURES=()
# Text from outside this file (container output, labels carrying it) reaches the log only through
# gha_defuse: `%` escaped and `::` defused, so no line, indented or not, can become a workflow command.
gha_defuse() { sed -e 's/%/%25/g' -e 's/::/: :/g'; }
gha_esc() { # one workflow-command-safe line: no newline, `%` escaped, `::` defused, 300 bytes at most
  printf '%s' "$1" | tr '\r\n' '  ' | gha_defuse | head -c 300
}
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); FAILURES+=("$1"); printf 'FAIL: %s\n' "$1" | gha_defuse >&2; [ -z "${2:-}" ] || printf '%s\n' "$2" | head -c 1500 | gha_defuse | sed 's/^/      /' >&2; }
chk() { # <label> <rc> [detail]: one assertion, rc 0 is a pass
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then pass "$1"; else fail "$1" "${3:-}"; fi
}
# A red exit with no failed assertion (a refusal, the floor, a gate-event SKIP) stores its reason;
# annotate() turns it into the run's one ::error annotation (the log carries the same FAIL line).
VERDICT_REASON=""
die_verdict() { VERDICT_REASON="$1"; printf 'bastion-runcmd-rehearsal: FAIL (%s)\n' "$1" >&2; exit 1; }
annotate() { # <rc>: under GitHub Actions, one ::error per failed assertion, else one naming the verdict reason
  local p
  { [ "$1" -ne 0 ] && [ -n "${GITHUB_ACTIONS:-}" ]; } || return 0
  if [ "${#FAILURES[@]}" -gt 0 ]; then
    for p in "${FAILURES[@]}"; do printf '::error title=bastion-boot-rehearsal::%s\n' "$(gha_esc "$p")"; done
  else
    printf '::error title=bastion-boot-rehearsal::%s\n' "$(gha_esc "${VERDICT_REASON:-exit $1 with no named reason (read the HARNESS:, FATAL: or INSTRUMENT: line above)}")"
  fi
}
trap 'annotate $?' EXIT   # replaced by cleanup (which calls annotate) once the work dir exists
_st="$( (pass x >/dev/null; fail y 2>/dev/null; printf '%s %s %s' "$passes" "$fails" "${#FAILURES[@]}") )"
if [ "$_st" != "1 1 1" ]; then printf 'FAIL INSTRUMENT: pass()/fail() self-test read "%s", expected "1 1 1"\n' "$_st" >&2
  VERDICT_REASON="INSTRUMENT: pass()/fail() self-test"; exit 1; fi

# ── Subsets and CI refusals (AC8) ──────────────────────────────────────────────────────────────
# CI is CI or GITHUB_ACTIONS: a step env `CI: ''` must not switch every refusal off.
is_ci() { [ -n "${CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ]; }
# Only this script sets the subset floor; an inherited value would replace MIN_CASES on a full run. The same for
# RENDER_MAP_EDIT: an inherited one would edit every render's map; the RED control sets it by prefix assignment.
PARTIAL=""; BRH_PARTIAL_MIN=""; RENDER_MAP_EDIT=""
if is_ci; then
  for v in BRH_ROWS BRH_STATIC_ONLY BRH_ARCHIVE_PIN; do
    if [ -n "${!v:-}" ]; then printf 'BRH_SUBSET_REFUSED: %s is set under CI; a partial or pinned run can never be read as proof\n' "$v" >&2
      die_verdict "BRH_SUBSET_REFUSED: $v under CI"; fi
  done
fi
# The refusal self-test below re-runs this file as a child with this set: a child that got past the
# refusals stops here, so a broken refusal can never recurse into another full run.
if [ -n "${BRH_REFUSAL_PROBE:-}" ]; then printf 'BRH_REFUSAL_PROBE: not refused\n' >&2; exit 3; fi
SELECTED=("${ROWS[@]}")
if [ -n "${BRH_STATIC_ONLY:-}" ]; then SELECTED=(); PARTIAL="static only"
elif [ -n "${BRH_ROWS:-}" ]; then
  SELECTED=(); IFS=',' read -r -a _want <<<"$BRH_ROWS"
  for r in "${_want[@]}"; do
    [ -n "${ROW_BOOTS[$r]:-}" ] || { printf 'HARNESS: BRH_ROWS names unknown row %s (rows: %s)\n' "$r" "${ROWS[*]}" >&2; exit 2; }
    SELECTED+=("$r")
  done
  PARTIAL="rows ${SELECTED[*]}"
fi
selected() { local s; for s in "${SELECTED[@]}"; do [ "$s" = "$1" ] && return 0; done; return 1; }

# ── Preconditions (CTO Q7) ─────────────────────────────────────────────────────────────────────
absent() {
  if is_ci; then printf 'BRH_TOOL_ABSENT:%s\n' "$1" >&2; die_verdict "BRH_TOOL_ABSENT:$1 under CI"; fi
  printf 'SKIP (loud): bastion-runcmd-rehearsal: %s absent\n' "$1"; exit 0
}
for t in docker terraform python3 ssh-keygen openssl dash curl flock ip; do command -v "$t" >/dev/null 2>&1 || absent "$t"; done
docker info >/dev/null 2>&1 || absent "docker-daemon"
DASH="$(command -v dash)"
python3 -c 'import yaml' 2>/dev/null || absent "python3-yaml"
for f in "$TPL" "$EGRESS_SH" "$BEAT_SH" "$BKM_SH" "$GD_SUITE" "$CREATE_WF" "$READINESS_LIB" "$TRAIL_READER" "$APT_LIB"; do
  [ -s "$f" ] || { printf 'HARNESS: missing %s\n' "$f" >&2; exit 2; }
done
# shellcheck source=lib/apt-bounded.sh
. "$APT_LIB"
# Canonical fixture-dir guard, copied byte-for-byte (fixture-dir-operand-assert pins every copy); it
# shadows lib/apt-bounded.sh's identical copy.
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


# The pinned base image, read from the git-data suite (provision-unit shape); rule-audit.yml watches it.
UBUNTU_BASE="$(sed -nE "s/^UBUNTU_BASE='(ubuntu:26\.04@sha256:[0-9a-f]{64})'\$/\1/p" "$GD_SUITE" 2>/dev/null | head -1)"
if [ -z "$UBUNTU_BASE" ]; then chk "pin: UBUNTU_BASE readable from git-data-runcmd-rehearsal.test.sh" 1 "no tag@sha256 pin found"
  die_verdict "no UBUNTU_BASE pin"; fi
chk "pin: UBUNTU_BASE read from git-data-runcmd-rehearsal.test.sh ($UBUNTU_BASE)" 0

# ── Work dir and the one EXIT trap ─────────────────────────────────────────────────────────────
umask 077
# The work dir and the stale-dir sweep share ONE base, $TMPDIR, so the sweep sees every dir this
# suite made. Not ${SOLEUR_SCRATCH_BASE:-…}: fixture-relative-assert cannot prove an env-supplied
# base absolute (git-data-runcmd-rehearsal carries 73 baselined sites for exactly that form).
WORK_BASE="$TMPDIR"
WORK="$(mktemp -d "${TMPDIR}/brh.XXXXXX")" || { printf 'HARNESS: mktemp failed under %s\n' "$TMPDIR" >&2; exit 2; }
assert_fixture_dir "$WORK"
declare -A WPID=()
cleanup() {
  local rc=$? p ids keep="${BRH_KEEP_TMP:-}"
  for p in "${WPID[@]}"; do kill "$p" 2>/dev/null; done
  annotate "$rc"
  ids="$(docker ps -aq --filter "name=brh-$$-" 2>/dev/null)"
  # shellcheck disable=SC2086  # one container id per word
  [ -z "$ids" ] || docker rm -f $ids >/dev/null 2>&1
  docker network ls -q --filter "name=brh-$$-" 2>/dev/null | while read -r n; do docker network rm "$n" >/dev/null 2>&1; done
  if [ "$rc" -ne 0 ] || [ -n "$keep" ]; then
    assert_fixture_dir "$WORK"
    find "$WORK" -type f \( -name '*.key' -o -name '*.pem' -o -name 'user-data' -o -name 'hk' \) -delete 2>/dev/null
    grep -rlZ 'PRIVATE KEY' "$WORK" 2>/dev/null | xargs -0 rm -f 2>/dev/null
    printf 'bastion-runcmd-rehearsal: evidence kept at %s (private keys and seed user-data removed)\n' "$WORK" >&2
  else
    assert_fixture_dir "$WORK"
    rm -rf "$WORK"
  fi
  exit "$rc"
}
trap cleanup EXIT
printf 'NOTICE: bastion-runcmd-rehearsal starts privileged systemd containers\n'

# ── Stale-run reaper (resources of runs killed without their EXIT trap) ────────────────────────
LOCKF="${TMPDIR}/brh-subnets.lock"
pid_alive() { kill -0 "$1" 2>/dev/null || [ -d "/proc/$1" ]; }   # EPERM (another user's pid) is alive
stale_owner() { # <docker name> -> rc 0 when it is brh-<pid>-* and <pid> is not alive (never this run's)
  local p
  case "$1" in brh-[0-9]*-*) p="${1#brh-}"; p="${p%%-*}" ;; *) return 1 ;; esac
  case "$p" in *[!0-9]*|"") return 1 ;; esac
  [ "$p" != "$$" ] && ! pid_alive "$p"
}
old_enough() { # <epoch seconds | RFC 3339> -> rc 0 when over an hour old (a pid from another pid namespace can look dead)
  local c
  case "$1" in
    "") return 1 ;;
    *[!0-9]*) c="$(date -d "$1" +%s 2>/dev/null)" || return 1 ;;
    *) c="$1" ;;
  esac
  [ $(( $(date +%s) - c )) -ge 3600 ]
}
reap_stale() {
  local lk n c
  assert_fixture_dir "$LOCKF"
  exec {lk}>>"$LOCKF"
  flock -w 60 "$lk" || { printf 'BRH_SUBNET_BUSY: could not take %s for the stale-run reaper\n' "$LOCKF" >&2; exec {lk}>&-; return 0; }
  for n in $(docker ps -a --format '{{.Names}}' --filter name=brh- 2>/dev/null); do
    stale_owner "$n" || continue
    c="$(docker inspect -f '{{.Created}}' "$n" 2>/dev/null)"; old_enough "$c" || continue   # RFC 3339
    docker rm -f "$n" >/dev/null 2>&1 && printf 'reaped stale container %s\n' "$n"
  done
  for n in $(docker network ls --format '{{.Name}}' --filter name=brh- 2>/dev/null); do
    stale_owner "$n" || continue
    c="$(docker network inspect -f '{{.Created.Unix}}' "$n" 2>/dev/null)"; old_enough "$c" || continue   # epoch: date -d rejects the Go time form
    docker network rm "$n" >/dev/null 2>&1 && printf 'reaped stale network %s\n' "$n"
  done
  flock -u "$lk"; exec {lk}>&-
  assert_fixture_dir "$WORK_BASE"
  find "$WORK_BASE" -maxdepth 1 -type d -name 'brh.*' -user "$(id -u)" -mmin +720 \
    -exec rm -rf {} + 2>/dev/null || true
}
reap_stale
_dead="$(sh -c 'echo $$')"
_sr=1; if ! stale_owner "brh-$$-B1" && stale_owner "brh-$_dead-B1" && ! stale_owner "brh-x$_dead-B1" && ! stale_owner "zot-$_dead-B1" \
          && ! stale_owner "brh-1-B1"; then _sr=0; fi
chk "reaper: a dead pid's brh-<pid>-* is stale; this run's, pid 1's, and other names are not" "$_sr" "dead=$_dead"
# old_enough reads the two shapes reap_stale hands it: a network's {{.Created.Unix}} epoch and a
# container's RFC 3339 {{.Created}} (a format it cannot parse would leave every leaked network forever).
_now="$(date +%s)"; _oe() { if old_enough "$1"; then printf y; else printf n; fi; }
_r="$(_oe "$((_now - 7200))")$(_oe "$_now")$(_oe "")"
chk "reaper: old_enough on a network's {{.Created.Unix}} epoch (2 h old yes, now no, empty no)" "$([ "$_r" = ynn ]; echo $?)" "got $_r"
_r="$(_oe "$(date -u -d "@$((_now - 7200))" +%Y-%m-%dT%H:%M:%S.123456789Z)")$(_oe "$(date -u -d "@$_now" +%Y-%m-%dT%H:%M:%S.123456789Z)")"
chk "reaper: old_enough on a container's RFC 3339 {{.Created}} (2 h old yes, now no)" "$([ "$_r" = yn ]; echo $?)" "got $_r"

# ── Static checks over this file and the anchors (seconds) ─────────────────────────────────────
# Host containment (CTO Q21): no docker run/create in this file may share a host namespace or bind
# the host root. The pattern is assembled from pieces so this line is not itself a match.
ARGV_BAD_RE='--(network|net|pid|ipc|uts)[= ]'"ho""st"'|(-v|--volume)[= ]"?/:'
argv_scan() { # <file> -> rc 1 (and the offending statements) when any docker run/create breaks containment
  local bad
  bad="$(sed 's/^[[:space:]]*#.*$//' "$1" | sed -e ':a' -e '/\\$/{N;s/\\\n/ /;ba' -e '}' \
    | grep -E 'docker[[:space:]]+(run|create)[[:space:]]' | grep -E -- "$ARGV_BAD_RE")"
  [ -z "$bad" ] && return 0
  printf '%s\n' "$bad" | cut -c1-200 | head -3; return 1
}
_out="$(argv_scan "$SELF")"; chk "containment: no docker run/create here shares a host namespace or binds /" $? "$_out"
mutate() { # <row> <src> <dst> <from> <to>: exact single occurrence, or BRH_ANCHOR_MISS
  python3 - "$@" <<'PY'
import sys
row, src, dst, a, b = sys.argv[1:]
t = open(src).read()
if t.count(a) != 1:
    print("BRH_ANCHOR_MISS:%s anchor=%r (%d occurrences): the template line was reworded (update the anchor in bastion-runcmd-rehearsal.test.sh) or the fix this row guards was reverted" % (row, a[:100], t.count(a)))
    sys.exit(1)
open(dst, "w").write(t.replace(a, b))
PY
}
_from="--cgroup-parent=docker.slice -e contain""er=docker"
if _m="$(mutate static "$SELF" "$WORK/self-mut.sh" "$_from" "$_from --network ho""st")"; then
  argv_scan "$WORK/self-mut.sh" >/dev/null; _r=$?
  chk "containment control: a boot docker create given the host network is caught (Guard 1 row 13)" "$([ "$_r" -eq 1 ]; echo $?)" "scan rc=$_r"
else chk "containment control: a boot docker create given the host network is caught (Guard 1 row 13)" 1 "$_m"; fi
_lits="$(sed -nE 's/^[[:space:]]*for lit in ([a-z_ ]+); do.*/\1/p' "$READINESS_LIB" | head -1)"
_anchor_rc=1
# Both workflows must still call the library (a body that stopped calling it would make the anchor moot).
if [ "$_lits" = "$ST_READY $ST_FATAL $ST_COMPLETE" ] && grep -qF "\"$ST_READY\"" "$TRAIL_READER" \
  && grep -qE '^[[:space:]]*bastion_birth_readiness bastion-host-create$' "$CREATE_WF" \
  && grep -qE '^[[:space:]]*bastion_birth_readiness bastion-host-replace$' "$ROOT/.github/workflows/bastion-host-replace.yml"; then _anchor_rc=0; fi
chk "anchor: the stage literals equal the birth-readiness interlock list (bastion-birth-readiness.sh, called by both routes) and the strict reader's" "$_anchor_rc" "interlock list='$_lits'"

# (#13157) The kernel marker's boot stage, statically: the enable follows the first beat and is fatal, and the
# first post's failure arm is one warning with no exit (no boot drives that arm).
km_anchor() { # <python condition over t (template text), a (A_KM_ENABLE) and b (A_KM_FIRST_POST)>
  python3 -c 'import sys; t=open(sys.argv[1]).read(); a, b = sys.argv[2], sys.argv[3]; sys.exit(0 if eval(sys.argv[4]) else 1)' "$TPL" "$A_KM_ENABLE" "$A_KM_FIRST_POST" "$1"
}
chk "anchor: STAGE=kernel_marker_timer guards one enable of bastion-kernel-marker.timer whose failure exits 1" \
  "$(km_anchor 't.count(a) == 1 and t[t.find(a):].split("\n")[2].rstrip().endswith("exit 1; }")'; echo $?)" "anchor=$A_KM_ENABLE"
chk "anchor: the first marker post's failure arm emits kernel_marker_first_post at warning and never exits" \
  "$(km_anchor 't.count(b) == 1 and "exit" not in t[t.find("timeout 90 systemctl start bastion-kernel-marker.service"):t.find(b) + len(b)]'; echo $?)" "anchor=$A_KM_FIRST_POST"
chk "anchor: the marker stage sits after the first-beat block and before cloud_init_complete" \
  "$(km_anchor '0 <= t.find("heartbeat_first_beat warning") < t.find(a) < t.find(b) < t.find("cloud_init_complete info")'; echo $?)"

# ── Fixtures (synthesized per run; cq-test-fixtures-synthesized-only) ──────────────────────────
mkfixtures() {
  assert_fixture_dir "$WORK"
  mkdir -p "$WORK/k" "$WORK/pki" "$WORK/pki-srv" "$WORK/pki-hb" "$WORK/pki-logs" "$WORK/pki-cf" "$WORK/tf" "$WORK/rows" "$WORK/static" "$WORK/recipe" "$WORK/fake"
  ssh-keygen -q -t ed25519 -N '' -C fixture -f "$WORK/k/hk" || return 1
  # (#12867 PR B) The key rendered as the jump account's (JF's client holds its private half), and a second host
  # key whose public half is the wrong pin (HK, RL, RB-G).
  ssh-keygen -q -t ed25519 -N '' -C fixture-jump -f "$WORK/k/jf" || return 1
  ssh-keygen -q -t ed25519 -N '' -C fixture-other -f "$WORK/k/other" || return 1
  # (#13782 D4) The webhook TLS trust anchor stand-in for C1's connector-on render: a P-256 leaf (CA:FALSE, > 1 day),
  # the shape bastion-connector.sh probe accepts; the fixture CA below is CA:TRUE and the probe refuses it (why=bad_ca).
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 -subj /CN=brh-webhook-tls-fixture \
    -addext "subjectAltName=IP:10.0.1.12" -addext "basicConstraints=critical,CA:FALSE" \
    -keyout "$WORK/pki/wtls.key" -out "$WORK/pki/wtls.pem" >/dev/null 2>&1 || return 1
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
    -keyout "$WORK/pki/ca.key" -out "$WORK/pki/ca.crt" -subj '/CN=brh fixture CA' \
    -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' -addext 'keyUsage=critical,keyCertSign,cRLSign' \
    -addext "nameConstraints=critical,permitted;DNS:$INGEST,permitted;DNS:decoy.example,permitted;DNS:$HB_HOST,permitted;DNS:$LOGS_HOST,permitted;DNS:api.cftunnel.com" >/dev/null 2>&1 || return 1
  openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$WORK/pki-srv/srv.key" \
    -out "$WORK/pki/srv.csr" -subj "/CN=$INGEST" >/dev/null 2>&1 || return 1
  printf 'subjectAltName=DNS:%s,DNS:decoy.example\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' "$INGEST" > "$WORK/pki/srv.ext"
  openssl x509 -req -in "$WORK/pki/srv.csr" -CA "$WORK/pki/ca.crt" -CAkey "$WORK/pki/ca.key" -CAcreateserial \
    -days 1 -extfile "$WORK/pki/srv.ext" -out "$WORK/pki-srv/srv.crt" >/dev/null 2>&1 || return 1
  # The heartbeat stub's own leaf.
  openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$WORK/pki-hb/srv.key" \
    -out "$WORK/pki/hb.csr" -subj "/CN=$HB_HOST" >/dev/null 2>&1 || return 1
  printf 'subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' "$HB_HOST" > "$WORK/pki/hb.ext"
  openssl x509 -req -in "$WORK/pki/hb.csr" -CA "$WORK/pki/ca.crt" -CAkey "$WORK/pki/ca.key" -CAcreateserial \
    -days 1 -extfile "$WORK/pki/hb.ext" -out "$WORK/pki-hb/srv.crt" >/dev/null 2>&1 || return 1
  # The Logs ingest stub's own leaf (#13157), and the bearer it accepts.
  openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$WORK/pki-logs/srv.key" \
    -out "$WORK/pki/logs.csr" -subj "/CN=$LOGS_HOST" >/dev/null 2>&1 || return 1
  printf 'subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' "$LOGS_HOST" > "$WORK/pki/logs.ext"
  openssl x509 -req -in "$WORK/pki/logs.csr" -CA "$WORK/pki/ca.crt" -CAkey "$WORK/pki/ca.key" -CAcreateserial \
    -days 1 -extfile "$WORK/pki/logs.ext" -out "$WORK/pki-logs/srv.crt" >/dev/null 2>&1 || return 1
  printf '%s\n' "$LOGS_TOKEN" > "$WORK/pki-logs/token"
  # (#14823) The api.cftunnel.com bootstrap stub's own leaf (for C1 connector-ON egress isolation).
  openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$WORK/pki-cf/srv.key" \
    -out "$WORK/pki/cf.csr" -subj "/CN=api.cftunnel.com" >/dev/null 2>&1 || return 1
  printf 'subjectAltName=DNS:api.cftunnel.com\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' > "$WORK/pki/cf.ext"
  openssl x509 -req -in "$WORK/pki/cf.csr" -CA "$WORK/pki/ca.crt" -CAkey "$WORK/pki/ca.key" -CAcreateserial \
    -days 1 -extfile "$WORK/pki/cf.ext" -out "$WORK/pki-cf/srv.crt" >/dev/null 2>&1 || return 1
  # docker cp keeps the mode, and apt's _apt sandbox user must read the bundle built from this CA.
  chmod 0644 "$WORK/pki/ca.crt"
}
mkfixtures || { printf 'HARNESS: fixture key/certificate generation failed\n' >&2; exit 2; }

# The predicates, the stub and the image recipe. Written once; the recipe text feeds the image tag.
write_helpers() {
  assert_fixture_dir "$WORK"
  cat > "$WORK/pred.py" <<'PY'
import difflib, json, re, sys, yaml
MSG = "soleur-cloud-init boot stage"
REASON = re.compile(r"\[bastion-egress\] FAIL:|: Error: |^hostkey_[a-z_]+$|^result=[a-z-]+ verdict=[a-z_]*$")

def load(path):
    try:
        lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    except OSError:
        return None, "capture missing"
    out = []
    for i, l in enumerate(lines, 1):
        if l.strip():
            try:
                out.append(json.loads(l))
            except ValueError:
                return None, "capture line %d is not JSON" % i
    return out, None

def events(path, src, hostid, port=None):
    """Every request from the bastion must be a well-formed accepted event; never stops early."""
    recs, err = load(path)
    if err:
        return None, err
    mine = [r for r in recs if r.get("src") == src]
    if not mine:
        return None, "no request from %s in the capture (%d lines in all)" % (src, len(recs))
    ev, bad = [], []
    for n, r in enumerate(mine, 1):
        why = []
        if r.get("verdict") != "accepted":
            why.append("stub verdict %s/%s" % (r.get("verdict"), r.get("why")))
        if r.get("method") != "POST":
            why.append("method %s" % r.get("method"))
        if r.get("path") != "/api/4242/store/":
            why.append("path %r" % r.get("path"))
        if r.get("key") != "pubkey123":
            why.append("sentry_key %r" % r.get("key"))
        if port is not None and r.get("port") != port:
            why.append("port %s" % r.get("port"))
        b = r.get("body")
        if not isinstance(b, dict):
            why.append("body is not JSON")
            t = {}
        else:
            t = b.get("tags") or {}
            if b.get("message") != MSG:
                why.append("message %r" % b.get("message"))
            # `warning` belongs to the first beat (#13113) and the first marker post (#13157) alone.
            # (#12867 C-a, #12868) and the connector's five warning stages (C1), never fatal.
            if b.get("level") not in (("warning",) if t.get("stage") in ("heartbeat_first_beat", "kernel_marker_first_post", "tunnel_connector_install", "tunnel_connector_probe", "tunnel_connector_degraded", "tunnel_connector_start", "tunnel_connector_id") else ("info", "fatal")):
                why.append("level %r" % b.get("level"))
            if not t.get("stage"):
                why.append("no stage tag")
            if t.get("host_name") != "soleur-bastion":
                why.append("host_name %r" % t.get("host_name"))
            if t.get("host_id") != hostid:
                why.append("host_id %r" % t.get("host_id"))
        if why:
            bad.append("request %d: %s" % (n, "; ".join(why)))
        else:
            ev.append((t["stage"], b["level"], t.get("detail", "")))
    if bad:
        return None, " | ".join(bad[:4])
    return ev, None

def detail_ok(d, has):
    if not REASON.search(d or ""):
        return "detail names no reason (only systemd boilerplate?): %r" % d
    if has and has not in d:
        return "detail lacks %r: %r" % (has, d)
    return None

def die(msg):
    print(msg); sys.exit(1)

def main(a):
    cmd = a[0]
    if cmd == "kmpost":
        # <capture> <src>: (#13157) every request from the bastion to the Logs stub is an accepted POST / on :443
        # whose body is the one-key object {"message": <a line of one of the two writers' grammars>}: the kernel
        # marker's SOLEUR_HOST_KERNEL line, or (#12867 J-log) the jump login log's SOLEUR_BASTION_JUMP line. Each
        # writer posts at least once; the jump log's posts include its event=start.
        recs, err = load(a[1])
        if err:
            die(err)
        mine = [r for r in recs if r.get("src") == a[2]]
        if not mine:
            die("no Logs post from %s (%d lines in all)" % (a[2], len(recs)))
        rx = re.compile(r"^SOLEUR_HOST_KERNEL v=1 role=bastion kernel=(unreadable|[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-[a-z0-9-]+) uptime_s=(unknown|[0-9]+) reboot_required=(0|1|unknown) sec_updates=(unknown|[0-9]+)$")
        jx = re.compile(r"^SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=[0-9a-f]{32} ts=[0-9]{1,20} event=(start|accept|failed|open|denied|refused|gap|alive)( [a-z_]+=[A-Za-z0-9.:+/=_-]+)*$")
        km, jl = [], []
        for r in mine:
            b = r.get("body")
            if (r.get("method"), r.get("path"), r.get("port"), r.get("code")) != ("POST", "/", 443, 202) or not isinstance(b, dict) \
               or list(b) != ["message"] or not isinstance(b["message"], str):
                die("a request that is not an accepted one-key post: %s" % json.dumps(r)[:300])
            m = b["message"]
            if m.startswith("SOLEUR_HOST_KERNEL ") and rx.match(m):
                km.append(m)
            elif m.startswith("SOLEUR_BASTION_JUMP ") and jx.match(m):
                jl.append(m)
            else:
                die("a post outside both writers' grammars: %s" % json.dumps(r)[:300])
        if not km:
            die("no kernel marker post among %d from %s" % (len(mine), a[2]))
        if not any(" event=start cursor=" in m for m in jl):
            die("no jump log event=start among %d jump post(s) from %s" % (len(jl), a[2]))
        print("%d marker post(s), %d jump post(s): %s | %s" % (len(km), len(jl), km[0], jl[0]))
        return
    if cmd == "beats":
        # <capture> <src> <path> <min beats> <min seconds between first and last>: every request from the
        # bastion is a GET of exactly that path (so no /fail), and there are enough of them.
        recs, err = load(a[1])
        if err:
            die(err)
        mine = [r for r in recs if r.get("src") == a[2]]
        off = ["%s %s" % (r.get("method"), r.get("path")) for r in mine if (r.get("method"), r.get("path"), r.get("port")) != ("GET", a[3], 443)]
        if off:
            die("a request other than GET %s on :443: %s" % (a[3], off[:3]))
        span = mine[-1]["t"] - mine[0]["t"] if mine else 0
        if len(mine) < int(a[4]) or span < float(a[5]):
            die("%d beat(s) spanning %.1f s, wanted %s spanning %s s" % (len(mine), span, a[4], a[5]))
        print("%d beats spanning %.1f s" % (len(mine), span))
        return
    if cmd in ("trail", "fatal", "nofatal_last", "absent", "firstbeat", "before_fatal", "warning", "warning_is"):
        port = None
        rest = a[1:]
        if rest and rest[0] == "--port":
            port = int(rest[1]); rest = rest[2:]
        cap, src, hostid = rest[0], rest[1], rest[2]
        ev, err = events(cap, src, hostid, port)
        if err:
            die(err)
        stages = [e[0] for e in ev]
        fatals = [e for e in ev if e[1] == "fatal"]
        if cmd == "trail":
            want, counts = [], {}
            for x in rest[3:]:
                if x.startswith("count:"):
                    s, n = x[6:].split("=")
                    counts[s] = int(n)
                else:
                    want.append(x)
            if fatals:
                die("fatal event(s): %s detail=%r" % (fatals[0][0], fatals[0][2]))
            i = 0
            for s in stages:
                if i < len(want) and s == want[i]:
                    i += 1
            if i < len(want):
                die("trail %s lacks %s in order (wanted %s)" % (stages, want[i], want))
            if stages[-1] != want[-1]:
                die("the last event is %s, not %s" % (stages[-1], want[-1]))
            for s, n in counts.items():
                if stages.count(s) != n:
                    die("%s occurs %d times, wanted %d (trail %s)" % (s, stages.count(s), n, stages))
            print("trail ok: %s" % stages)
            return
        if cmd == "fatal":
            allowed = ["fresh_boot_not_ready_" + s for s in rest[3].split(",")]
            has = rest[4] if len(rest) > 4 else ""
            if not fatals:
                die("no fatal event (trail %s)" % stages)
            off = [f for f in fatals if f[0] not in allowed]
            if off:
                die("fatal at %s, wanted %s" % (off[0][0], allowed))
            if "fresh_boot_ready" in stages:
                die("fresh_boot_ready also sent (trail %s)" % stages)
            if has:
                e = detail_ok(fatals[-1][2], has)
                if e:
                    die(e)
            print("fatal ok: %s detail=%r" % (fatals[-1][0], fatals[-1][2]))
            return
        if cmd == "nofatal_last":
            if fatals:
                die("a fatal reached the stub: %s" % (fatals[0],))
            if stages[-1] != rest[3]:
                die("the capture ends at %s, not %s (trail %s)" % (stages[-1], rest[3], stages))
            print("no fatal; ends at %s" % stages[-1])
            return
        if cmd == "firstbeat":
            hb = [(i, e) for i, e in enumerate(ev) if e[0] == "heartbeat_first_beat"]
            if len(hb) != 1:
                die("%d heartbeat_first_beat event(s), wanted 1 (trail %s)" % (len(hb), stages))
            if rest[3] not in hb[0][1][2].split():
                die("the detail lacks %s: %r" % (rest[3], hb[0][1][2]))
            if "fresh_boot_ready" not in stages[hb[0][0]:]:
                die("no fresh_boot_ready after it (trail %s)" % stages)
            print("one first-beat warning: %r" % hb[0][1][2])
            return
        # (#12867 C-a) warning <stage> <has>: exactly one event of that stage, a warning whose detail carries <has>.
        # (#13918) warning_is <stage> <detail>: the same, but the detail EQUALS <detail>.
        if cmd in ("warning", "warning_is"):
            w = [e for e in ev if e[0] == rest[3]]
            if len(w) != 1 or w[0][1] != "warning":
                die("%d %s event(s), wanted one warning (trail %s)" % (len(w), rest[3], stages))
            if cmd == "warning_is" and w[0][2] != rest[4]:
                die("the %s detail is %r, wanted exactly %r" % (rest[3], w[0][2], rest[4]))
            if rest[4] not in w[0][2]:
                die("the %s detail lacks %s: %r" % (rest[3], rest[4], w[0][2]))
            print("one %s warning: %r" % (rest[3], w[0][2]))
            return
        if cmd == "before_fatal":  # (#12867 PR B) the wanted stages, in order, before the first fatal
            if not fatals:
                die("no fatal event (trail %s)" % stages)
            head = stages[:[e[1] for e in ev].index("fatal")]
            i = 0
            for s in head:
                if i < len(rest[3:]) and s == rest[3 + i]:
                    i += 1
            if i < len(rest[3:]):
                die("lacks %s before the fatal (trail %s)" % (rest[3 + i], stages))
            print("before the fatal: %s" % rest[3:])
            return
        if cmd == "absent":
            hit = [s for s in rest[3:] if s in stages]
            if hit:
                die("present: %s (trail %s)" % (hit, stages))
            print("absent: %s" % rest[3:])
            return
    if cmd == "detail":
        e = detail_ok(a[1], a[2] if len(a) > 2 else "")
        if e:
            die(e)
        return
    if cmd == "probe":
        recs, err = load(a[1])
        if err:
            die(err)
        hit = [r for r in recs if r.get("src") == a[2] and r.get("path") == a[3]]
        if not hit:
            die("no request for %s from %s" % (a[3], a[2]))
        print("seen %d" % len(hit))
        return
    if cmd == "selftest":
        recs, err = load(a[1])
        if err:
            die(err)
        nb = [r for r in recs if r.get("src") != a[2] and r.get("port") == 443]
        rej = sorted(r.get("why") for r in nb if r.get("verdict") == "rejected")
        acc = [r for r in nb if r.get("verdict") == "accepted"]
        if rej != ["key", "method", "no_auth", "path"] or len(acc) != 1 or acc[0].get("body") != {"brh_selftest": 1}:
            die("neighbour requests: rejected=%s accepted=%d" % (rej, len(acc)))
        print("selftest ok")
        return
    if cmd == "last":
        recs, _ = load(a[1])
        mine = [r for r in (recs or []) if r.get("src") == a[2] and isinstance(r.get("body"), dict)]
        if not mine:
            print("last_stage=none (no event from the bastion)")
            return
        b = mine[-1]["body"]; t = b.get("tags") or {}
        fat = [m["body"] for m in mine if m["body"].get("level") == "fatal"]
        s = "last_stage=%s level=%s" % (t.get("stage"), b.get("level"))
        if fat:
            s += " fatal=%s detail=%r" % ((fat[-1].get("tags") or {}).get("stage"), (fat[-1].get("tags") or {}).get("detail"))
        print(s)
        return
    if cmd == "fatalstage":
        recs, _ = load(a[1])
        fat = [r["body"] for r in (recs or []) if r.get("src") == a[2] and isinstance(r.get("body"), dict) and r["body"].get("level") == "fatal"]
        if fat:
            print(((fat[-1].get("tags") or {}).get("stage") or "").replace("fresh_boot_not_ready_", ""))
        return
    if cmd in ("status", "status_ok", "datasource"):
        try:
            d = json.load(open(a[1]))
        except (OSError, ValueError):
            d = {}
        # `status` is the lifecycle (running/done/error); `extended_status` adds "degraded" for
        # recoverable warnings even WHILE running (the fixture lacks lsb_release), so it never ends a wait.
        s = str(d.get("status", "unknown"))
        if cmd == "status":
            print(s); return
        if cmd == "status_ok":
            if s != "done" or d.get("errors"):
                die("status=%s errors=%s" % (s, d.get("errors")))
            print("status done, errors []"); return
        blob = (str(d.get("datasource", "")) + " " + str(d.get("detail", ""))).lower()
        if "nocloud" not in blob:
            die("datasource %r detail %r" % (d.get("datasource"), d.get("detail")))
        print("datasource NoCloud"); return
    if cmd in ("sources_https", "sources_http"):
        t = open(a[1], errors="replace").read()
        body, _, rest = t.partition("--- d\n")
        listing, _, size = rest.partition("--- l\n")
        uris = [l.split(":", 1)[1].strip() for l in body.splitlines() if l.startswith("URIs:")]
        if cmd == "sources_http":
            if not uris or not all(u.startswith("http://") for u in uris):
                die("URIs %s are not all http://" % uris)
            print("rewritten to %s" % uris); return
        want = ["https://archive.ubuntu.com/ubuntu", "https://security.ubuntu.com/ubuntu"]
        if uris != want or listing.split() != ["ubuntu.sources"] or size.strip() != "0":
            die("URIs=%s sources.list.d=%s sources.list bytes=%s" % (uris, listing.split(), size.strip()))
        print("https sources only"); return
    if cmd == "extract":
        doc = yaml.safe_load(open(a[1]))
        items = [i for i in doc.get("runcmd", []) if isinstance(i, str)]
        out = a[2]
        open(out + "/joined.sh", "w").write("#!/bin/sh\n" + "\n".join(items) + "\n")
        open(out + "/joined-red.sh", "w").write("#!/bin/sh\n" + "\n".join(items) + "\nfi\n")
        fn, p7 = [], ""
        for it in items:
            ls = it.splitlines()
            for i, l in enumerate(ls):
                if l.startswith("_egress_why() {"):
                    for m in ls[i:]:
                        fn.append(m)
                        if m == "}":
                            break
                if l.startswith("i=0; until ip -4 -o addr show"):
                    p7 = l
        if fn and fn[-1] == "}":
            open(out + "/egress_why.sh", "w").write("\n".join(fn) + "\n")
        if p7:
            open(out + "/p7.sh", "w").write("D=/var/lib/brh/p7.detail\n" + p7 + "\n")
        return
    if cmd == "deleted":
        x = open(a[1]).read().splitlines(); y = open(a[2]).read().splitlines()
        d = [l for l in difflib.ndiff(x, y) if l[:2] in ("- ", "+ ")]
        if [l[2:].strip() for l in d] != a[3:] or any(not l.startswith("- ") for l in d):
            die("diff is %s" % d[:4])
        print("exactly the deleted lines: %s" % " / ".join(a[3:])); return
    if cmd == "onelinediff":
        x = open(a[1]).read().splitlines(); y = open(a[2]).read().splitlines()
        d = [l for l in difflib.ndiff(x, y) if l[:2] in ("- ", "+ ")]
        if len(d) != 1 or not d[0].startswith("- ") or a[3] not in d[0]:
            die("diff is %s" % d[:4])
        print("exactly one deleted line: %s" % d[0][2:].strip()); return
    die("unknown predicate %s" % cmd)

main(sys.argv[1:])
PY
  cat > "$WORK/stub.py" <<'PY'
import http.server, json, re, ssl, sys, threading, time
OUT = sys.argv[1]
LOCK = threading.Lock()
def rec(d):
    with LOCK:
        with open(OUT + "/capture.log", "a") as f:
            f.write(json.dumps(d, sort_keys=True) + "\n"); f.flush()
class H(http.server.BaseHTTPRequestHandler):
    def _base(self, m):
        return {"t": time.time(), "port": self.server.server_port, "src": self.client_address[0], "method": m, "path": self.path}
    def _done(self, code, d):
        rec(d)
        self.send_response(code); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"{}")
    def do_POST(self):
        d = self._base("POST")
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8", "replace")
        auth = self.headers.get("X-Sentry-Auth") or ""
        m = re.search(r"sentry_key=([^,\s]+)", auth); d["key"] = m.group(1) if m else None
        try:
            d["body"] = json.loads(raw)
        except ValueError:
            d["body"] = None; d["raw"] = raw[:400]
        why = None
        if self.path != "/api/4242/store/": why = "path"
        elif not auth: why = "no_auth"
        elif d["key"] != "pubkey123": why = "key"
        elif d["body"] is None: why = "body"
        d["verdict"] = "rejected" if why else "accepted"
        if why: d["why"] = why
        self._done(400 if why else 200, d)
    def do_GET(self):
        d = self._base("GET"); d["verdict"] = "rejected"; d["why"] = "method"; self._done(405, d)
    def log_message(self, *a): pass
def serve(port, tls):
    s = http.server.ThreadingHTTPServer(("0.0.0.0", port), H)
    if tls:
        c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain("/pki/srv.crt", "/pki/srv.key")
        s.socket = c.wrap_socket(s.socket, server_side=True)
    return s
a, b = serve(80, False), serve(443, True)
threading.Thread(target=a.serve_forever, daemon=True).start()
open(OUT + "/stub.ready", "w").write("1")
b.serve_forever()
PY
  cat > "$WORK/hb-stub.py" <<'PY'
import http.server, json, ssl, sys, time
OUT, OK, GONE = sys.argv[1], sys.argv[2], sys.argv[3]
class H(http.server.BaseHTTPRequestHandler):
    def _go(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8", "replace")
        code = 400
        if self.command == "GET" and self.path == OK: code = 200
        elif self.command == "GET" and self.path == GONE: code = 404
        elif self.command == "POST" and self.path == OK + "/fail": code = 200   # (#12867 PR B) the heartbeat's /fail, body kept
        with open(OUT + "/capture.log", "a") as f:
            f.write(json.dumps({"t": time.time(), "port": 443, "src": self.client_address[0], "method": self.command, "path": self.path, "code": code, "body": body}) + "\n")
        self.send_response(code); self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"OK")
    do_GET = do_POST = _go
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(("0.0.0.0", 443), H)
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain("/pki/srv.crt", "/pki/srv.key")
s.socket = c.wrap_socket(s.socket, server_side=True)
open(OUT + "/stub.ready", "w").write("1")
s.serve_forever()
PY
  # (#13157) The Logs ingest stub: 202 to a POST / carrying the fixture bearer and a JSON body, 400 to anything else.
  cat > "$WORK/logs-stub.py" <<'PY'
import http.server, json, ssl, sys, time
OUT = sys.argv[1]
TOK = open("/pki/token").read().strip()
class H(http.server.BaseHTTPRequestHandler):
    def _go(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        try:
            body = json.loads(raw.decode())
        except ValueError:
            body = None
        ok = self.command == "POST" and self.path == "/" and self.headers.get("Authorization") == "Bearer " + TOK and body is not None
        code = 202 if ok else 400
        with open(OUT + "/capture.log", "a") as f:
            f.write(json.dumps({"t": time.time(), "port": 443, "src": self.client_address[0], "method": self.command, "path": self.path, "code": code, "body": body}) + "\n")
        self.send_response(code); self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"OK")
    do_GET = do_POST = _go
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(("0.0.0.0", 443), H)
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain("/pki/srv.crt", "/pki/srv.key")
s.socket = c.wrap_socket(s.socket, server_side=True)
open(OUT + "/stub.ready", "w").write("1")
s.serve_forever()
PY
  cat > "$WORK/neighbour.sh" <<'SH'
c() { curl -sS -o /dev/null -w '%{http_code}' --cacert /brh/ca.crt --connect-timeout 3 -m 6 "$@" 2>/dev/null || :; }
A='X-Sentry-Auth: Sentry sentry_version=7, sentry_key=pubkey123'
U=https://o1.ingest.de.sentry.io
echo "wrongpath $(c -X POST -H "$A" -d '{}' "$U/api/9999/store/")"
echo "noauth $(c -X POST -d '{}' "$U/api/4242/store/")"
echo "wrongkey $(c -X POST -H 'X-Sentry-Auth: Sentry sentry_version=7, sentry_key=wrong' -d '{}' "$U/api/4242/store/")"
echo "get $(c "$U/api/4242/store/")"
echo "good $(c -X POST -H "$A" -d '{"brh_selftest":1}' "$U/api/4242/store/")"
if [ -n "${BRH_LIVE:-}" ]; then
  echo "live80 $(c http://o1.ingest.de.sentry.io:80/brh-live)"
  echo "livedecoy $(c https://decoy.example/brh-live)"
fi
if [ -n "${BRH_HB:-}" ]; then
  echo "hbgood $(c "https://uptime.betterstack.com$BRH_HB")"
  echo "hbbad $(c "https://uptime.betterstack.com$BRH_HB/fail")"
fi
if [ -n "${BRH_CF:-}" ]; then
  echo "livecf80 $(c http://api.cftunnel.com:80/brh-live)"
  echo "livecf443 $(c https://api.cftunnel.com/brh-live)"
fi
SH
  # (#12867 PR B) JF: run as root inside the booted bastion. Two network namespaces stand for the connector holder
  # (js, at the rendered ssh source) and the jump targets (jt, at one permitted target and one address outside the
  # set), each joined to the host namespace by a veth, so the client's packets arrive on a non-loopback interface
  # (the connector input row) and sshd's forwards leave by one (the uid-bound jump output row). One line per probe.
  cat > "$WORK/jf.sh" <<'SH'
S=$1 T=$2 N=$3 B=10.0.1.70 D=/var/lib/brh/jf
K=$D/k
ip netns add js && ip netns add jt || { echo "setup netns"; exit 0; }
# B is on lo here; the real host carries it on its NIC. The container runs arp_ignore=1 (answer only for an address
# on the receiving link), so B goes on each host-side veth too, or neither namespace resolves it (measured 2026-12-05).
ip link add vs0 type veth peer name vs1 && ip link set vs1 netns js && ip link set vs0 up && ip addr add "$B/32" dev vs0 || { echo "setup js"; exit 0; }
ip link add vt0 type veth peer name vt1 && ip link set vt1 netns jt && ip link set vt0 up && ip addr add "$B/32" dev vt0 || { echo "setup jt"; exit 0; }
ip route add "$S/32" dev vs0 src "$B"; ip route add "$T/32" dev vt0 src "$B"; ip route add "$N/32" dev vt0 src "$B"
ip -n js link set lo up; ip -n js link set vs1 up; ip -n js addr add "$S/32" dev vs1; ip -n js route add "$B/32" dev vs1 src "$S"
ip -n jt link set lo up; ip -n jt link set vt1 up; ip -n jt addr add "$T/32" dev vt1; ip -n jt addr add "$N/32" dev vt1; ip -n jt route add default dev vt1
ip netns exec jt python3 "$D/tgt.py" "$D" > "$D/tgt.err" 2>&1 &
i=0; until [ -e "$D/tgt.ready" ]; do i=$((i+1)); [ "$i" -lt 40 ] || { echo "setup target"; exit 0; }; sleep 0.25; done
# The client pins the key sshd serves, never trust-on-first-use (test-no-tofu-ssh): the on-host ed25519 public key,
# which the host-key proof has already matched to the Terraform pin. A mismatch fails every probe, fwd included.
printf '%s %s\n' "$B" "$(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub 2>/dev/null)" > "$D/kh" \
  && grep -cE '^[0-9.]+ ssh-ed25519 [A-Za-z0-9+/=]+$' "$D/kh" >/dev/null || { echo "setup kh"; exit 0; }
c() { # <probe> <ssh args...>
  n=$1; shift
  timeout 20 ip netns exec js ssh -F /dev/null -i "$K" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile="$D/kh" -o HostKeyAlgorithms=ssh-ed25519 -o ConnectTimeout=5 -o LogLevel=ERROR "$@" < /dev/null > "$D/$n.out" 2> "$D/$n.err"
  r=$?
  printf '%s rc=%s tgt=%s out=[%s] err=[%s]\n' "$n" "$r" "$(wc -l < "$D/tgt.log")" "$(tr -cd '[:print:]' < "$D/$n.out" | head -c 80)" "$(tr '\n' ' ' < "$D/$n.err" | tr -cd '[:print:]' | head -c 200)"
}
ckex() { # <probe> <extra ssh args...> (#13771: DEBUG1 KEX negotiation probe, zero -W target connections)
  n=$1; shift
  timeout 20 ip netns exec js ssh -F /dev/null -i "$K" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile="$D/kh" -o HostKeyAlgorithms=ssh-ed25519 -o ConnectTimeout=5 -o LogLevel=DEBUG1 "$@" "soleur-jump@$B" true < /dev/null > "$D/$n.out" 2> "$D/$n.err"
  r=$?
  k=$(awk '{ sub(/\r$/, "") } /^debug1: kex: algorithm: /{ k = $NF } END { print k }' "$D/$n.err")
  a=$(awk '{ sub(/\r$/, "") } /^Authenticated to .* using "publickey"\.$/ { c++ } END { print c + 0 }' "$D/$n.err")
  printf '%s rc=%s tgt=%s kex=%s auth=%s\n' "$n" "$r" "$(wc -l < "$D/tgt.log")" "${k:-none}" "$a"
}
c fwd -W "$T:22" "soleur-jump@$B"
c denied -W "$N:22" "soleur-jump@$B"
c port -W "$T:2222" "soleur-jump@$B"
c exec "soleur-jump@$B" echo BRH-EXEC
c shell -T "soleur-jump@$B"
c remote -N -o ExitOnForwardFailure=yes -R "$B:2299:$T:22" "soleur-jump@$B"
c tun -N -o ExitOnForwardFailure=yes -w 0:0 "soleur-jump@$B"
c unix -W /run/brh-jf.sock "soleur-jump@$B"
c user -W "$T:22" "ubuntu@$B"
ckex kexpq
ckex kexclassic -o KexAlgorithms=curve25519-sha256
printf 'listen2299 [%s]\n' "$(ss -Htln 'sport = :2299' | tr '\n' ' ')"
printf 'tgtlog [%s]\n' "$(tr '\n' ',' < "$D/tgt.log")"
SH
  cat > "$WORK/jf-tgt.py" <<'PY'
import os, socket, sys, threading
D = sys.argv[1]
def serve(s, name):
    while True:
        c, _ = s.accept()
        with open(D + "/tgt.log", "a") as f:
            f.write("%s\n" % (name if s.family == socket.AF_UNIX else "%s:%s" % c.getsockname()[:2]))
        try:
            c.sendall(b"BRH-JF-TARGET\n")
        finally:
            c.close()
socks = []
for port in (22, 2222):
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", port)); s.listen(8); socks.append((s, "tcp"))
u = socket.socket(socket.AF_UNIX); u.bind("/run/brh-jf.sock"); os.chmod("/run/brh-jf.sock", 0o666); u.listen(8); socks.append((u, "unix"))
open(D + "/tgt.log", "a").close()
for s, n in socks:
    threading.Thread(target=serve, args=(s, n), daemon=True).start()
open(D + "/tgt.ready", "w").write("1")
threading.Event().wait()
PY
  cat > "$WORK/recipe/debs.sh" <<'SH'
set -e
mkdir -p /tmp/brh-debs
for p in linux-image-0.0.0-1-generic linux-image-generic; do
  d=/tmp/brh-debs/$p; mkdir -p "$d/DEBIAN"
  if [ "$p" = linux-image-generic ]; then v=999:0.0.0-1; dep='Depends: linux-image-0.0.0-1-generic'; else v=0.0.0-1; dep=''; fi
  { printf 'Package: %s\nVersion: %s\nArchitecture: all\nMaintainer: brh fixture <brh@invalid>\n' "$p" "$v"
    [ -z "$dep" ] || printf '%s\n' "$dep"
    printf 'Description: bastion rehearsal fixture (not a kernel)\n'; } > "$d/DEBIAN/control"
  dpkg-deb --build "$d" "/tmp/brh-debs/$p.deb" >/dev/null
done
SH
  cat > "$WORK/recipe/post.sh" <<'SH'
set -e
mkdir -p /usr/local/sbin /var/lib/brh /etc/brh /etc/systemd/journald.conf.d /var/log/journal
cat > /usr/local/sbin/uname <<'U'
#!/bin/sh
# brh shim: only `uname -r` is answered from the row's mode; everything else is the real uname.
if [ "$#" -eq 1 ] && [ "$1" = -r ]; then
  case "$(cat /etc/brh/uname-mode 2>/dev/null)" in
    settled) echo 0.0.0-1-generic; exit 0 ;;
    reboot) if [ -e /var/lib/soleur/kernel-settle ]; then echo 0.0.0-1-generic; else echo 0.0.0-0-generic; fi; exit 0 ;;
  esac
fi
exec /usr/bin/uname "$@"
U
cat > /usr/local/sbin/reboot <<'R'
#!/bin/sh
# brh shim: record the reboot, then power the container off; the harness `docker start`s boot two.
printf '%s reboot %s\n' "$(date +%s)" "$*" >> /var/lib/brh/reboot.log
exec /usr/bin/systemctl poweroff
R
chmod 0755 /usr/local/sbin/uname /usr/local/sbin/reboot
printf '[Journal]\nReadKMsg=no\n' > /etc/systemd/journald.conf.d/brh.conf
# Docker configures eth0 directly outside systemd-networkd; cloud-init 26.2's NetworkdActivator
# runs `systemctl start systemd-networkd-wait-online.service`, which otherwise blocks 120 s (#13777).
mkdir -p /etc/systemd/system/systemd-networkd-wait-online.service.d
printf '[Service]\nExecStart=\nExecStart=/bin/true\n' > /etc/systemd/system/systemd-networkd-wait-online.service.d/brh.conf
systemctl mask systemd-sysctl.service systemd-binfmt.service systemd-modules-load.service systemd-udevd.service systemd-udev-trigger.service getty@.service console-getty.service getty.target
rm -rf /var/lib/apt/lists/* /etc/ssh/ssh_host_*
cloud-init --version
SH
  # The image build's apt config, https only, one host (the archive also serves resolute-security). The URI keeps the trailing slash: B1's sources_https compares
  # the slashless form, so a copy left in the image would red B1.
  cat > "$WORK/recipe/https.sources" <<'SRCS'
Types: deb
URIs: https://archive.ubuntu.com/ubuntu/
Suites: resolute resolute-updates resolute-security
Components: main
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
SRCS
  cat > "$WORK/recipe/apt-https.conf" <<'CONF'
Dir::Etc::sourcelist "/recipe/https.sources";
Dir::Etc::sourceparts "-";
Acquire::https::CaInfo "/recipe/ca.crt";
CONF
  # Both builds run this before apt: apt only warns about a missing APT_CONFIG, and 94 is never a decline.
  cat > "$WORK/recipe/https-check.sh" <<'SH'
r=""
S=; P=; C=; AI=; AD=; AW=
eval "$(apt-config shell S Dir::Etc::sourcelist/f P Dir::Etc::sourceparts/d C Acquire::https::CaInfo \
  AI Acquire::AllowInsecureRepositories/b AD Acquire::AllowDowngradeToInsecureRepositories/b AW Acquire::AllowWeakRepositories/b 2>/dev/null)"
[ "$S" = /recipe/https.sources ] || r="$r sourcelist=${S:-unset}"
[ -n "$P" ] && [ ! -e "$P" ] || r="$r sourceparts=${P:-unset}"
[ "${C:-}" = /recipe/ca.crt ] && [ -s /recipe/ca.crt ] || r="$r cainfo=${C:-unset}"
U="$(grep '^URIs:' /recipe/https.sources 2>/dev/null)"
[ -n "$U" ] && [ -z "$(printf '%s\n' "$U" | grep -av '^URIs: https://[^ ]*/$')" ] || r="$r uris=[$U]"
grep -q 'http:' /recipe/https.sources 2>/dev/null; [ $? -eq 1 ] || r="$r plain-http-or-unreadable"
! grep -qi '^Trusted:' /recipe/https.sources || r="$r trusted"
# The recipe sets none of these, so any value is refused (apt reads off, 0x0, disable... as false).
V="$(apt-config dump 2>/dev/null | grep -aiE '::Verify-(Peer|Host) |^Acquire::https::[^ ]+::|^APT::Get::AllowUnauthenticated ')"
[ -z "$V" ] || r="$r verify-or-per-host"
[ "$AI$AD$AW" = falsefalsefalse ] || r="$r allow-insecure=$AI/$AD/$AW"
[ -z "$r" ] || { echo "BRH_BUILD_NOT_HTTPS:$r" >&2; exit 1; }
SH
  # BRH_FAKE_HANG names the reads that hang (sync reason unit show-nft show-egress show-st).
  cat > "$WORK/fake/journalctl" <<'SH'
#!/bin/sh
printf 'journalctl %s\n' "$*" >> "$BRH_FAKE_LOG"
hang() { case " ${BRH_FAKE_HANG:-} " in *" $1 "*) exec sleep 30 ;; esac; }
case "$*" in
  "--sync") hang sync; exit 0 ;;
  "-b -u nftables.service -u bastion-egress.service --no-pager -o cat") hang reason; cat "$BRH_FAKE_JOURNAL"; exit 0 ;;
  "-b _SYSTEMD_UNIT=bastion-egress.service --no-pager -o cat") hang unit; cat "${BRH_FAKE_UNITOUT:-/dev/null}"; exit 0 ;;
esac
exit 3
SH
  cat > "$WORK/fake/systemctl" <<'SH'
#!/bin/sh
hang() { case " ${BRH_FAKE_HANG:-} " in *" $1 "*) exec sleep 30 ;; esac; }
case "$*" in
  "show -p Result --value nftables.service") hang show-nft; echo "$BRH_FAKE_NFT" ;;
  "show -p Result --value bastion-egress.service") hang show-egress; echo "$BRH_FAKE_EGRESS" ;;
  "show -p ExecMainStatus --value bastion-egress.service") hang show-st; echo "$BRH_FAKE_ST" ;;
  *) printf 'BADARGV systemctl %s\n' "$*" >> "$BRH_FAKE_LOG"; exit 3 ;;
esac
SH
  chmod 0700 "$WORK/fake/journalctl" "$WORK/fake/systemctl"
}
write_helpers
PRED="$WORK/pred.py"
pred() { python3 "$PRED" "$@" 2>&1; }

# ── Row verdict helpers (defined before any boot so the instrument self-test below drives them) ─
RB=()
rk() { # <label> <rc> [detail]: a row assertion, buffered until the row is classified (ADR-188)
  if [ "$2" -eq 0 ]; then RB+=("P${TAB}$1${TAB}"); else RB+=("F${TAB}$1${TAB}$(printf '%s' "${3:-}" | tr '\t\n' '  ' | head -c 900)"); fi
}
rf() { cat "$RD/f/$1" 2>/dev/null; }
rc_is() { [ "$(rf "$1")" = "$2" ]; }
eacces80() { # <log>: apt's own error names the closed plain-http port of archive.ubuntu.com, errno 13
  grep -qE '(^|[^.[:alnum:]-])archive\.ubuntu\.com:80 \([^)]*\)\. - connect \(13: Permission denied\)' "$1" 2>/dev/null
}
build_tls_fault() { # <build log>: the harness's trust failed, which the archive cannot cause (never a decline)
  grep -qE 'Certificate verification failed|\(CaInfo option\)|No system certificates available' "$1" 2>/dev/null
}
closed80() { rc_is rules.rc 2 && grep -q 'Permission denied' "$RD/f/rules.out" 2>/dev/null; } # tcp/80 still unroutable at the end
row_stage() { # the stage a failed row died at: its fatal, else the apt process alive at the cap
  local s
  s="$(python3 "$PRED" fatalstage "$RD/capture-boot.log" "$SRC" 2>/dev/null)"
  if [ -z "$s" ] && [ "$(rf end)" = cap ]; then
    if grep -q ' update' "$RD/f/boot.cap-apt" "$RD/f/boot1.cap-apt" "$RD/f/boot2.cap-apt" 2>/dev/null; then s=apt_update
    elif grep -q ' install' "$RD/f/boot.cap-apt" "$RD/f/boot1.cap-apt" "$RD/f/boot2.cap-apt" 2>/dev/null; then s=apt_install; fi
  fi
  printf '%s' "$s"
}
row_brief() {
  local b
  b="$(python3 "$PRED" last "$RD/capture-boot.log" "$SRC" 2>/dev/null) end=$(rf end) elapsed=$(rf elapsed)s"
  [ -f "$RD/f/harness" ] && b="HARNESS: $(rf harness); $b"
  [ -f "$RD/f/deadline" ] && b="$(rf deadline); $b"
  [ "$(rf end)" = cap ] && b="BRH_BOOT_CAP:$ROW stage=$(row_stage) elapsed=$(rf elapsed); $b"
  printf '%s' "$b"
}
row_ctx() {
  printf '      %s journal reason: %s\n' "$ROW" "$(grep -aE '\[bastion-egress\] FAIL:|: Error: ' "$RD/journal.txt" 2>/dev/null | tail -n 3 | tr '\n' ' ' | head -c 400)"
  printf '      %s last 20 lines of cloud-init-output.log:\n' "$ROW"
  tail -n 20 "$RD/cloud-init-output.log" 2>/dev/null | sed -e 's/::/: :/g' -e 's/^/        | /'
}
SKIPPED_ROWS=(); ROWS_BOOTED=0; ROWS_SKIPPED_UNBOOTED=0
flush_row() {
  local n="${#RB[@]}" want="${ROW_CASES[$ROW]}" nf=0 e st lbl det brief stg
  for e in "${RB[@]}"; do [ "${e%%"$TAB"*}" = F ] && nf=$((nf + 1)); done
  if [ "$n" -ne "$want" ]; then chk "$ROW: the row made $n assertions, ROW_CASES says $want" 1; fi
  if [ "$nf" -gt 0 ] && grep -q 'Hash Sum mismatch' "$RD/cloud-init-output.log" 2>/dev/null; then
    chk "BRH_APT_MIRROR_INCONSISTENT:$ROW (apt Hash Sum mismatch; re-run, never a skip)" 1
  elif [ "$nf" -gt 0 ]; then
    stg="$(row_stage)"
    # M1's designed fatal is apt_install: it is an environment decline only when the conffile marker
    # (the property M1 exists for) is absent. Measured under an archive outage (Test Scenario 4):
    # `apt-get update` exits 0 on a dead mirror, so rows die at apt_install; the cloud-faithful image
    # already carries every package, so B1-C dies at apt_path.
    [ "$ROW" = M1 ] && grep -q 'conffile prompt' "$RD/cloud-init-output.log" 2>/dev/null && stg=designed
    # M2 dies at connect(), without the archive: a red M2 that booted is a FAIL, never a decline.
    [ "$ROW" = M2 ] && stg=designed
    case "$stg" in
      apt_update|apt_install|apt_path)
        reprobe
        if [ "$PROBE_OK" -eq 0 ] || [ "$REPROBE_OK" -eq 0 ]; then
          cases=$((cases + n)); SKIPPED_ASSERTIONS=$((SKIPPED_ASSERTIONS + n)); SKIPPED_ROWS+=("$ROW")
          printf 'SKIP (loud): %s ADR-188: died at %s with the archive probe failing (first: %s; at classification: %s)\n' "$ROW" "$stg" "$PROBE_LINE" "$REPROBE_LINE"
          RB=(); return
        fi ;;
    esac
  fi
  brief="$(row_brief)"
  for e in "${RB[@]}"; do
    IFS="$TAB" read -r st lbl det <<<"$e"
    cases=$((cases + 1))
    if [ "$st" = P ]; then pass "$ROW: $lbl"; else fail "$ROW: $lbl [$brief]" "$det"; fi
  done
  [ "$nf" -eq 0 ] || row_ctx >&2
  RB=()
}
# Instrument self-test, part two: the verdict-owning helpers through their real dispatch (chk; rk ->
# flush_row), in a subshell, so this run's counters, ledger and case tally are untouched (the subshell
# is the unwind). Reported by printf + exit, never by the helpers under test.
_st="$( (cases=0; passes=0; fails=0; SKIPPED_ASSERTIONS=0; FAILURES=(); RB=(); SKIPPED_ROWS=()
  ROW=_st; ROW_CASES[_st]=2; RD="$WORK/st-none"; SRC=198.18.0.10
  chk st-a 0 >/dev/null 2>&1; chk st-b 1 >/dev/null 2>&1; rk st-p 0; rk st-f 1 d; flush_row >/dev/null 2>&1
  _f1="${FAILURES[1]:-}"
  printf '%s %s %s %s %s|%s|%s' "$cases" "$passes" "$fails" "$SKIPPED_ASSERTIONS" "${#RB[@]}" "${FAILURES[0]:-}" "${_f1%% \[*}") )"
if [ "$_st" != "4 2 2 0 0|st-b|_st: st-f" ]; then printf 'FAIL INSTRUMENT: chk/rk/flush_row self-test read "%s", expected "4 2 2 0 0|st-b|_st: st-f"\n' "$_st" >&2
  VERDICT_REASON="INSTRUMENT: chk/rk/flush_row self-test"; exit 1; fi

# ── SKIP on a gate event (CTO Q28) and the CI definition (B1), offline ─────────────────────────
# A SKIP exits 0 only on pull_request and push (they gate nothing; ADR-188); any other event, or
# none under CI, is a gate run and a SKIP there is a FAIL.
_skip_is_failure() { case "${GITHUB_EVENT_NAME-__unset__}" in __unset__) is_ci ;; pull_request|push) return 1 ;; *) return 0 ;; esac; }
_sk=""
for _c in "none|" "ci|CI=true" "gha|GITHUB_ACTIONS=true" "pr|GITHUB_EVENT_NAME=pull_request" "push|GITHUB_EVENT_NAME=push" \
          "dispatch|GITHUB_EVENT_NAME=workflow_dispatch" "schedule|GITHUB_EVENT_NAME=schedule" "empty|GITHUB_EVENT_NAME="; do
  _r="$( unset CI GITHUB_ACTIONS GITHUB_EVENT_NAME; [ -z "${_c#*|}" ] || export "${_c#*|}"; _skip_is_failure && echo yes || echo no )"
  _sk="$_sk ${_c%%|*}=$_r"
done
chk "verdict: SKIP fails on a gate event (dispatch, schedule, empty, or unset under CI) and not on pull_request/push" \
  "$([ "$_sk" = " none=no ci=yes gha=yes pr=no push=no dispatch=yes schedule=yes empty=yes" ]; echo $?)" "table:$_sk"
_o="$(env -i PATH="$PATH" HOME="${HOME:-/tmp}" CI= GITHUB_ACTIONS=true BRH_STATIC_ONLY=1 BRH_REFUSAL_PROBE=1 timeout 60 bash "$SELF" 2>&1)"; _r=$?
chk "CI refusals: GITHUB_ACTIONS=true with CI='' still refuses BRH_STATIC_ONLY (BRH_SUBSET_REFUSED, and its ::error annotation)" \
  "$([ "$_r" -eq 1 ] && grep -q '^BRH_SUBSET_REFUSED: BRH_STATIC_ONLY' <<<"$_o" \
    && grep -qx '::error title=bastion-boot-rehearsal::BRH_SUBSET_REFUSED: BRH_STATIC_ONLY under CI' <<<"$_o"; echo $?)" "rc=$_r $(head -c 400 <<<"$_o")"
# The annotation contract: a red exit with no failed assertion names its stored reason; failed
# assertions get one each; nothing on rc 0 or outside GitHub Actions; `::` and `%` are defused.
_r="$( GITHUB_ACTIONS=true; FAILURES=(); VERDICT_REASON='BRH_X: a::b 5%'; annotate 1; FAILURES=(f1 'f2::x'); annotate 1; annotate 0
  unset GITHUB_ACTIONS; annotate 1; fail 'l::m' 2>&1 >/dev/null )"
# ... and the EXIT trap after the work dir exists (cleanup) still annotates: a red exit in a subshell
# whose WORK is a scratch dir (no container or network of this run exists yet).
mkdir -p "$WORK/cl"
_c="$( exec 2>/dev/null; WORK="$WORK/cl"; GITHUB_ACTIONS=true; FAILURES=(); VERDICT_REASON=BRH_CLEANUP_PROBE; trap cleanup EXIT; exit 1 )"
chk "verdict: annotate names the stored reason when no assertion failed, one ::error per failure otherwise (also from cleanup); fail() defuses ::" \
  "$([ "$_r" = "$(printf '%s\n' '::error title=bastion-boot-rehearsal::BRH_X: a: :b 5%25' '::error title=bastion-boot-rehearsal::f1' \
    '::error title=bastion-boot-rehearsal::f2: :x' 'FAIL: l: :m')" ] && [ "$_c" = '::error title=bastion-boot-rehearsal::BRH_CLEANUP_PROBE' ]; echo $?)" "got [$_r] cleanup [$_c]"
# blk_extract <start-line prefix> <end-line ERE> <max lines>: this file's block from the ONE line that
# starts with the prefix through the first end line after it, or rc 1 and why. An eval'd block is never
# the rest of the file: a reworded end anchor or a block grown past the bound is a named red, no eval.
blk_extract() {
  BS="$1" BE="$2" BM="$3" awk '
    index($0, ENVIRON["BS"]) == 1 { starts++; if (!on && !done) on = 1 }
    on { buf = buf $0 "\n"; n++; if (n > 1 && $0 ~ ENVIRON["BE"]) { on = 0; done = 1 } }
    END {
      if (starts != 1) { printf "BLK_BAD: %d lines start with [%s] (expected 1)\n", starts, ENVIRON["BS"]; exit 1 }
      if (!done) { printf "BLK_BAD: no line matching /%s/ ends the block after [%s]\n", ENVIRON["BE"], ENVIRON["BS"]; exit 1 }
      if (n > ENVIRON["BM"] + 0) { printf "BLK_BAD: the block is %d lines, over its bound %d\n", n, ENVIRON["BM"]; exit 1 }
      printf "%s", buf
    }' "$SELF"
}
_lbl="floor: a full run ignores an inherited BRH_PARTIAL_MIN (the subset block resets it)"
if _blk="$(blk_extract '# ── Subsets and CI refusals' '^selected\(\) \{' 40)"; then
  _blk="$(printf '%s\n' "$_blk" | sed '$d')"
  _r="$( unset CI GITHUB_ACTIONS BRH_ROWS BRH_STATIC_ONLY BRH_ARCHIVE_PIN; BRH_PARTIAL_MIN=1; ROW_BOOTS=([B1]=1); ROWS=(B1)
    eval "$_blk" >/dev/null 2>&1; printf '[%s][%s]' "${PARTIAL-unset}" "${BRH_PARTIAL_MIN-unset}" )"
  chk "$_lbl" "$([ "$_r" = "[][]" ] && [ -n "$_blk" ]; echo $?)" "after the subset block: PARTIAL/BRH_PARTIAL_MIN=$_r"
else chk "$_lbl" 1 "$_blk"; fi
# CTO Q28 wiring: the verdict's own SKIP branch, run with one skipped row, reds on a dispatched gate run
# and stays SKIP (rc 0) on pull_request; pinning _skip_is_failure alone would pass an `if false` swap.
_lbl="verdict: the SKIP branch calls _skip_is_failure (workflow_dispatch: rc 1, BRH_SKIP_ON_GATE_EVENT; pull_request: rc 0, SKIP)"
if _vb="$(blk_extract 'if [ "${#SKIPPED_ROWS[@]}" -gt 0 ]; then' '^fi$' 20)"; then
  _vd="$( unset CI GITHUB_ACTIONS; export GITHUB_EVENT_NAME=workflow_dispatch; SKIPPED_ROWS=(B1); SELECTED=(B1); SKIPPED_ASSERTIONS=23
    eval "$_vb" 2>&1 )"; _vdr=$?
  _vp="$( unset CI GITHUB_ACTIONS; export GITHUB_EVENT_NAME=pull_request; SKIPPED_ROWS=(B1); SELECTED=(B1); SKIPPED_ASSERTIONS=23
    eval "$_vb" 2>&1 )"; _vpr=$?
  chk "$_lbl" "$([ "$_vdr" = 1 ] && grep -qx 'BRH_SKIP_ON_GATE_EVENT: event=workflow_dispatch rows=B1' <<<"$_vd" \
    && [ "$_vpr" = 0 ] && grep -q '^bastion-runcmd-rehearsal: SKIP (1 of 1 boot rows skipped: B1;' <<<"$_vp" \
    && ! grep -q BRH_SKIP_ON_GATE_EVENT <<<"$_vp"; echo $?)" "dispatch rc=$_vdr [$(head -c 300 <<<"$_vd")] pull_request rc=$_vpr [$(head -c 300 <<<"$_vp")]"
else chk "$_lbl" 1 "$_vb"; fi

# ── Offline predicate self-tests (no docker; run first) ────────────────────────────────────────
ev() { # <stage> <level> [host_name] [host_id] [path] [key] [detail] [port] [verdict] [message] [method]: one synthesized capture line
  python3 -c '
import json, sys
s, l, hn, hi, p, k, d, po, v, msg, m = sys.argv[1:]
print(json.dumps({"src": "198.18.0.10", "port": int(po), "method": m, "path": p, "key": k or None, "verdict": v,
  "body": {"message": msg, "level": l, "tags": {"stage": s, "host_id": hi, "detail": d, "host_name": hn}}}))' \
    "$1" "$2" "${3:-soleur-bastion}" "${4:-i-brh-T}" "${5:-/api/4242/store/}" "${6-pubkey123}" "${7:-}" "${8:-443}" "${9:-accepted}" \
    "${10:-soleur-cloud-init boot stage}" "${11:-POST}"
}
selftest_preds() {
  assert_fixture_dir "$WORK"
  local d="$WORK/pt" out rc
  mkdir -p "$d"
  { ev runcmd_start info; ev egress_load info; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/healthy"
  { ev runcmd_start info; ev egress_load info; ev egress_load info; ev apt_path info; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/extra"
  { ev runcmd_start info; ev kernel_reboot info; ev runcmd_start info; ev egress_load info; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/b2"
  { cat "$d/healthy"; ev fresh_boot_not_ready_ssh_listen fatal; } > "$d/latefatal"
  { ev runcmd_start info; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/noegress"
  { ev runcmd_start info; ev fresh_boot_ready info; ev egress_load info; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; } > "$d/order"
  { ev runcmd_start info; ev egress_load info soleur-web-1; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/hostname"
  { ev runcmd_start info; ev egress_load info; ev ssh_hostkey info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/nolisten"
  : > "$d/empty"
  { ev runcmd_start info; ev egress_load info soleur-bastion i-brh-T /api/9999/store/; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/path"
  { ev runcmd_start info; ev egress_load info soleur-bastion i-brh-T /api/4242/store/ ""; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/nokey"
  local T=(198.18.0.10 i-brh-T "${HEALTHY_TRAIL[@]}") B=(198.18.0.10 i-brh-T "${REBOOT_TRAIL[@]}" count:runcmd_start=2 count:kernel_reboot=1)
  out="$(pred trail "$d/healthy" "${T[@]}")"; chk "predicate must-PASS: the canonical healthy trail" $? "$out"
  out="$(pred trail "$d/extra" "${T[@]}")"; chk "predicate must-PASS: a healthy trail with extra info events between stages" $? "$out"
  out="$(pred trail "$d/b2" "${B[@]}")"; chk "predicate must-PASS: the B2 trail (kernel_reboot, two runcmd_start)" $? "$out"
  # Each must-RED row names the reason it must red for: pred.py exits 1 on an uncaught exception too,
  # so a bare rc 1 would pass a broken call.
  for c in "latefatal|fatal event(s): fresh_boot_not_ready_ssh_listen|fresh_boot_ready then a later fatal" \
           "noegress|lacks egress_load in order|a trail missing egress_load" \
           "nolisten|lacks ssh_listen in order|a trail missing ssh_listen (#12867 PR B)" \
           "order|lacks fresh_boot_ready in order|fresh_boot_ready before egress_load" \
           "hostname|host_name 'soleur-web-1'|a wrong host_name" \
           "empty|no request from 198.18.0.10 in the capture (0 lines in all)|an empty capture" \
           "path|path '/api/9999/store/'|a body posted to a wrong path" \
           "nokey|sentry_key None|a body without sentry_key=pubkey123"; do
    IFS='|' read -r _f _w _l <<<"$c"
    out="$(pred trail "$d/$_f" "${T[@]}")"; rc=$?
    chk "predicate must-RED: $_l" "$([ "$rc" -eq 1 ] && case "$out" in *"$_w"*) true ;; *) false ;; esac; echo $?)" "rc=$rc want [$_w] got $out"
  done
  # Every predicate a boot row's verdict rests on gets its own must-PASS/must-RED rows here: the live
  # rows are built to produce the expected verdict, so a neutered predicate would never red there.
  local FD='[bastion-egress] FAIL: lookup failed for nx-ingest.invalid (cloud-init); the loaded ruleset is unchanged'
  local TP=(198.18.0.10 i-brh-T "${HEALTHY_TRAIL[@]}") H=(198.18.0.10 i-brh-T)
  { ev runcmd_start info; ev egress_load info; ev fresh_boot_not_ready_egress_load fatal "" "" "" pubkey123 "$FD"; } > "$d/f1"
  { cat "$d/f1"; ev fresh_boot_ready info; } > "$d/fready"
  { ev runcmd_start info; ev egress_load info; } > "$d/endeg"
  { ev runcmd_start info; ev egress_load info "" "" "" pubkey123 "" 80; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/port80"
  { ev runcmd_start info; ev egress_load info soleur-bastion i-brh-X; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/hostid"
  { ev runcmd_start info; ev egress_load info "" "" "" pubkey123 "" 443 rejected; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/rejected"
  { cat "$d/healthy"; ev egress_load info; } > "$d/infotail"
  { ev runcmd_start info; ev kernel_reboot info; ev runcmd_start info; ev runcmd_start info; ev egress_load info; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/b2three"
  { ev runcmd_start info; ev egress_load warning; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/level"
  { ev runcmd_start info; ev egress_load info "" "" "" pubkey123 "" 443 accepted "another message"; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/message"
  { ev runcmd_start info; ev egress_load info "" "" "" pubkey123 "" 443 accepted "" GET; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/method"
  out="$(pred fatal "$d/f1" "${H[@]}" egress_load 'lookup failed for nx-ingest.invalid')"; chk "predicate must-PASS: fatal at the wanted stage, detail naming the wanted reason" $? "$out"
  out="$(pred absent "$d/noegress" "${H[@]}" egress_load)"; chk "predicate must-PASS: absent on a trail without the stage" $? "$out"
  { ev runcmd_start info; ev egress_load info; ev fresh_boot_not_ready_ssh_listen fatal; ev ssh_hostkey info; } > "$d/fafter"
  out="$(pred before_fatal "$d/f1" "${H[@]}" runcmd_start egress_load)"; chk "predicate must-PASS: before_fatal on stages sent before the fatal (#12867 PR B)" $? "$out"
  out="$(pred nofatal_last "$d/endeg" "${H[@]}" egress_load)"; chk "predicate must-PASS: nofatal_last on a fatal-free trail ending at egress_load" $? "$out"
  out="$(pred detail '/etc/nftables.conf:16:48-60: Error: User does not exist' 'User does not exist')"; chk "predicate must-PASS: detail on nft's real FAULT-A refusal" $? "$out"
  # (#12867 PR B) The two ssh-stage detail forms (ssh_hostkey's word, ssh_listen's Result and gate verdict) are reasons.
  out="$(pred detail 'hostkey_mismatch' 'hostkey_mismatch')"; chk "predicate must-PASS: detail on ssh_hostkey's hostkey_mismatch" $? "$out"
  out="$(pred detail 'result=exit-code verdict=connector_row_absent' 'verdict=connector_row_absent')"; chk "predicate must-PASS: detail on ssh_listen's result and verdict" $? "$out"
  # Each must-RED row also names the reason it must red for, so a row that reds for another reason
  # (a malformed call, a missing file) is a FAIL, not a pass.
  for c in "fatal|healthy|egress_load|-|no fatal event|fatal: a trail with no fatal" \
           "fatal|f1|apt_install|-|fatal at fresh_boot_not_ready_egress_load|fatal: a fatal at a stage other than the wanted one" \
           "fatal|fready|egress_load|-|fresh_boot_ready also sent|fatal: a fatal followed by fresh_boot_ready" \
           "fatal|f1|egress_load|User does not exist|detail lacks|fatal: a detail naming a reason but not the wanted one" \
           "absent|healthy|egress_load|-|present:|absent: the stage is present" \
           "before_fatal|fafter|ssh_hostkey|-|lacks ssh_hostkey before the fatal|before_fatal: the stage arrives only after the fatal" \
           "before_fatal|healthy|egress_load|-|no fatal event|before_fatal: a trail with no fatal" \
           "nofatal_last|f1|egress_load|-|a fatal reached the stub|nofatal_last: a fatal reached the stub"; do
    IFS='|' read -r _p _f _s _h _w _l <<<"$c"
    if [ "$_h" = - ]; then out="$(pred "$_p" "$d/$_f" "${H[@]}" "$_s")"; else out="$(pred "$_p" "$d/$_f" "${H[@]}" "$_s" "$_h")"; fi; rc=$?
    chk "predicate must-RED: $_l" "$([ "$rc" -eq 1 ] && case "$out" in *"$_w"*) true ;; *) false ;; esac; echo $?)" "rc=$rc want [$_w] got $out"
  done
  for c in "port80|port 80|an event on :80 under --port 443" "hostid|host_id 'i-brh-X'|an event with a wrong host_id" \
           "rejected|stub verdict rejected|an event the stub rejected" "infotail|the last event is egress_load|an info event after fresh_boot_ready" \
           "level|level 'warning'|an event at level warning" "message|message 'another message'|an event with another message" \
           "method|method GET|an event sent with GET"; do
    IFS='|' read -r _f _w _l <<<"$c"
    out="$(pred trail --port 443 "$d/$_f" "${TP[@]}")"; rc=$?
    chk "predicate must-RED: trail: $_l" "$([ "$rc" -eq 1 ] && case "$out" in *"$_w"*) true ;; *) false ;; esac; echo $?)" "rc=$rc want [$_w] got $out"
  done
  out="$(pred trail "$d/b2three" "${B[@]}")"; rc=$?
  chk "predicate must-RED: trail: three runcmd_start against count:runcmd_start=2" \
    "$([ "$rc" -eq 1 ] && case "$out" in *"runcmd_start occurs 3 times"*) true ;; *) false ;; esac; echo $?)" "rc=$rc got $out"
  # The prototype's real FAULT-A detail (CTO Q18: replaces the cut F1-D boot).
  out="$(pred detail 'Dependency failed for bastion-egress.service - soleur-bastion egress allowlist (#12866). Failed to start bastion-egress.service - soleur-bastion egress allowlist (#12866).' '')"; rc=$?
  chk "predicate must-RED: a detail carrying only systemd boilerplate (the real FAULT-A detail)" \
    "$([ "$rc" -eq 1 ] && case "$out" in *"detail names no reason"*) true ;; *) false ;; esac; echo $?)" "rc=$rc $out"
  out="$(pred nofatal_last "$d/healthy" "${H[@]}" egress_load)"; rc=$?
  chk "predicate must-RED: nofatal_last: a fatal-free trail that ends past egress_load" \
    "$([ "$rc" -eq 1 ] && case "$out" in *"the capture ends at fresh_boot_ready, not egress_load"*) true ;; *) false ;; esac; echo $?)" "rc=$rc $out"
  # The beat (#13113): the warning level belongs to heartbeat_first_beat alone, one warning names its
  # code, and the heartbeat stub's capture holds nothing but beats.
  local WD='Result=exit-code ExecMainStatus=104 '
  { ev runcmd_start info; ev egress_load info; ev heartbeat_first_beat warning "" "" "" pubkey123 "$WD"; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/hb404"
  { ev runcmd_start info; ev egress_load info; ev heartbeat_first_beat info "" "" "" pubkey123 "$WD"; ev ssh_hostkey info; ev ssh_listen info; ev cloud_init_complete info; ev fresh_boot_ready info; } > "$d/hbinfo"
  { ev runcmd_start info; ev heartbeat_first_beat warning "" "" "" pubkey123 "$WD"; ev heartbeat_first_beat warning "" "" "" pubkey123 "$WD"; ev fresh_boot_ready info; } > "$d/hbtwo"
  { ev runcmd_start info; ev heartbeat_first_beat warning "" "" "" pubkey123 'Result=exit-code ExecMainStatus=28 '; ev fresh_boot_ready info; } > "$d/hb28"
  { ev runcmd_start info; ev heartbeat_first_beat warning "" "" "" pubkey123 "$WD"; } > "$d/hbend"
  out="$(pred trail "$d/hb404" "${T[@]}")"; chk "predicate must-PASS: a healthy trail with one heartbeat_first_beat warning" $? "$out"
  out="$(pred firstbeat "$d/hb404" "${H[@]}" ExecMainStatus=104)"; chk "predicate must-PASS: firstbeat naming 104, then ready" $? "$out"
  for c in "hbinfo|level 'info'|heartbeat_first_beat at level info" "hbtwo|2 heartbeat_first_beat event(s)|two first-beat warnings" \
           "hb28|the detail lacks ExecMainStatus=104|a first-beat warning naming another code" "hbend|no fresh_boot_ready after it|a first-beat warning that ends the boot" \
           "healthy|0 heartbeat_first_beat event(s)|no first-beat warning"; do
    IFS='|' read -r _f _w _l <<<"$c"
    out="$(pred firstbeat "$d/$_f" "${H[@]}" ExecMainStatus=104)"; rc=$?
    chk "predicate must-RED: firstbeat: $_l" "$([ "$rc" -eq 1 ] && case "$out" in *"$_w"*) true ;; *) false ;; esac; echo $?)" "rc=$rc want [$_w] got $out"
  done
  # (#13918) C1's probe warning: the detail equals the lock's list. Each RED detail is one edit of the wanted one.
  local PW="$C1_PROBE_WANT" _o _d
  _o="${PW#why=unreachable }"
  pw() { { ev runcmd_start info; ev tunnel_connector_probe warning "" "" "" pubkey123 "$1"; ev fresh_boot_ready info; } > "$d/pw"; }
  pw "$PW"; out="$(pred warning_is "$d/pw" "${H[@]}" tunnel_connector_probe "$PW")"
  chk "predicate must-PASS: warning_is on the exact probe detail" $? "$out"
  for c in "${PW% *}|a missing origin" "$PW $C1_GITHUB_IP:22|an extra trailing origin" \
           "why=unreachable $(tr ' ' '\n' <<<"$_o" | tac | paste -sd' ' -)|the origins reordered" "$PW (timeout)|trailing text"; do
    IFS='|' read -r _d _l <<<"$c"
    pw "$_d"; out="$(pred warning_is "$d/pw" "${H[@]}" tunnel_connector_probe "$PW")"; rc=$?
    chk "predicate must-RED: warning_is: $_l" "$([ "$rc" -eq 1 ] && case "$out" in *"the tunnel_connector_probe detail is "*", wanted exactly "*) true ;; *) false ;; esac; echo $?)" "rc=$rc got $out"
  done
  bt() { printf '{"t": %s, "port": 443, "src": "198.18.0.10", "method": "%s", "path": "%s", "code": 200}\n' "$1" "$2" "$3"; }
  { bt 100 GET "$HB_PATH"; bt 160 GET "$HB_PATH"; } > "$d/bt-two"
  { bt 100 GET "$HB_PATH"; bt 120 GET "$HB_PATH"; } > "$d/bt-close"
  { bt 100 GET "$HB_PATH"; bt 160 POST "$HB_PATH/fail"; bt 170 GET "$HB_PATH"; } > "$d/bt-fail"
  bt 100 GET "$HB_PATH" > "$d/bt-one"
  out="$(pred beats "$d/bt-two" 198.18.0.10 "$HB_PATH" 2 45)"; chk "predicate must-PASS: two beats 60 s apart" $? "$out"
  for c in "bt-close|2 beat(s) spanning 20.0 s|two beats 20 s apart" "bt-fail|a request other than GET|a /fail among the beats" \
           "bt-one|1 beat(s) spanning 0.0 s|a single beat" "empty|0 beat(s)|no beat at all"; do
    IFS='|' read -r _f _w _l <<<"$c"
    out="$(pred beats "$d/$_f" 198.18.0.10 "$HB_PATH" 2 45)"; rc=$?
    chk "predicate must-RED: beats: $_l" "$([ "$rc" -eq 1 ] && case "$out" in *"$_w"*) true ;; *) false ;; esac; echo $?)" "rc=$rc want [$_w] got $out"
  done
  # The file predicates the boot rows read (status, datasource, apt sources), both ways.
  printf '{"status": "done", "errors": []}' > "$d/st-done"
  printf '{"status": "running", "errors": []}' > "$d/st-running"
  printf '{"status": "done", "errors": ["x"]}' > "$d/st-errors"
  printf '{"datasource": "nocloud", "detail": "DataSourceNoCloud [seed=/var/lib/cloud/seed/nocloud]"}' > "$d/ds-nocloud"
  printf '{"datasource": "", "detail": "DataSourceNone"}' > "$d/ds-none"
  _src() { printf 'Types: deb\nURIs: %s://archive.ubuntu.com/ubuntu\nSuites: resolute\n\nTypes: deb\nURIs: %s://security.ubuntu.com/ubuntu\nSuites: resolute-security\n--- d\n%b--- l\n0\n' "$1" "$2" "$3"; }
  _src https https 'ubuntu.sources\n' > "$d/src-https"; _src http http 'ubuntu.sources\n' > "$d/src-http"
  _src http https 'ubuntu.sources\n' > "$d/src-mixed"; _src https https 'extra.list\nubuntu.sources\n' > "$d/src-extra"
  for c in "status_ok|st-done|status done, errors []" "datasource|ds-nocloud|datasource NoCloud" \
           "sources_https|src-https|https sources only" "sources_http|src-http|rewritten to"; do
    IFS='|' read -r _p _f _w <<<"$c"
    out="$(pred "$_p" "$d/$_f")"; rc=$?
    chk "predicate must-PASS: $_p on $_f" "$([ "$rc" -eq 0 ] && case "$out" in *"$_w"*) true ;; *) false ;; esac; echo $?)" "rc=$rc got $out"
  done
  for c in "status_ok|st-running|status=running|status_ok: cloud-init still running" \
           "status_ok|st-errors|errors=['x']|status_ok: done with errors" \
           "datasource|ds-none|detail 'DataSourceNone'|datasource: DataSourceNone" \
           "sources_https|src-mixed|URIs=['http://archive.ubuntu.com/ubuntu'|sources_https: an http URI" \
           "sources_https|src-extra|sources.list.d=['extra.list', 'ubuntu.sources']|sources_https: another sources.list.d file" \
           "sources_http|src-https|are not all http://|sources_http: the https sources"; do
    IFS='|' read -r _p _f _w _l <<<"$c"
    out="$(pred "$_p" "$d/$_f")"; rc=$?
    chk "predicate must-RED: $_l" "$([ "$rc" -eq 1 ] && case "$out" in *"$_w"*) true ;; *) false ;; esac; echo $?)" "rc=$rc want [$_w] got $out"
  done
}
selftest_preds

# ── Renders (terraform templatefile; bastion.test.sh render() shape) ───────────────────────────
render() { # <template> <egress-sh> <out.yml> [sentry_ingest_host] [heartbeat path]
  assert_fixture_dir "$WORK"
  local inputs
  inputs="$(printf '{ host_name="soleur-bastion", sentry_dsn="%s", sentry_ingest_host="%s", private_ip="10.0.1.70", host_ssh_ed25519_private_key=file("%s"), host_ssh_ed25519_public_key=trimspace(file("%s")), bastion_egress_sh=file("%s"), bastion_heartbeat_env_b64=base64encode("HEARTBEAT_URL=https://%s%s\\n"), bastion_heartbeat_sh=file("%s"), bastion_kernel_marker_sh=file("%s"), bastion_kernel_marker_env_b64=base64encode("LOGS_TOKEN=%s\\nLOGS_INGEST_URL=https://%s/\\n"), bastion_betterstack_ingest_host="%s", bastion_jump_log_sh=file("%s"), bastion_hostkey_proof_sh=file("%s"), bastion_permitopen="%s", bastion_jump_set="%s", ssh_source_ip="%s", jump_authorized_key=trimspace(file("%s")), bastion_tunnel_connector=%s, bastion_tunnel_token_env_b64=%s, bastion_connector_sh=file("%s"), bastion_connector_origin_elems="%s", bastion_deploy_origin="%s", bastion_webhook_tls_ca_b64=%s, bastion_identity_dsn="%s" }' \
    "$DSN" "${4:-$INGEST}" "$WORK/k/hk" "$WORK/k/hk.pub" "$2" "$HB_HOST" "${5:-$HB_PATH}" "$BEAT_SH" "$BKM_SH" "$LOGS_TOKEN" "$LOGS_HOST" "$LOGS_HOST" \
    "$BJL_SH" "$PROOF_SH" "$(printf '%s:22 ' "${JUMP_TARGETS[@]}" | sed 's/ $//')" "$(printf '%s, ' "${JUMP_TARGETS[@]}" | sed 's/, $//')" "$SSH_SOURCE_IP" "$WORK/k/jf.pub" \
    "${RENDER_CONN:-false}" "$([ "${RENDER_CONN:-false}" = true ] && printf 'base64encode("TUNNEL_TOKEN=%s\\n")' "$CONN_TOKEN" || printf '""')" "$CONN_SH" "$ORIGIN_ELEMS" "$DEPLOY_ORIGIN" \
    "$([ "${RENDER_CONN:-false}" = true ] && printf 'filebase64("%s")' "$WORK/pki/wtls.pem" || printf '""')" \
    "$([ "${RENDER_CONN:-false}" = true ] && printf 'https://fixtureidkey0@%s/222' "${4:-$INGEST}")")"
  # RENDER_MAP_EDIT: a sed expression over the map, set only by the raw-script check's RED control.
  [ -z "${RENDER_MAP_EDIT:-}" ] || inputs="$(sed "$RENDER_MAP_EDIT" <<<"$inputs")"
  printf 'templatefile("%s", %s)\n' "$1" "$inputs" | terraform -chdir="$WORK/tf" console > "$3.raw" 2> "$3.err" || return 1
  # (#13157) The STORED form the seed boots: bastion.tf's base64gzip(), through terraform's own function.
  printf 'base64gzip(templatefile("%s", %s))\n' "$1" "$inputs" | terraform -chdir="$WORK/tf" console > "$3.b64" 2>> "$3.err" || return 1
  tr -d '"\n' < "$3.b64" | base64 -d > "$3.gz" 2>> "$3.err" || return 1
  python3 - "$3.raw" "$3" <<'PY'
import sys
L = open(sys.argv[1]).read().splitlines()
if L and L[0].lstrip().startswith("<<"): L = L[1:-1]
open(sys.argv[2], "w").write("\n".join(L) + "\n")
PY
  [ "$(head -1 "$3")" = "#cloud-config" ]
}
declare -A ROW_RENDER=()
do_renders() {
  assert_fixture_dir "$WORK"
  local R="$WORK/render" out
  mkdir -p "$R"
  if render "$TPL" "$EGRESS_SH" "$R/real.yml"; then
    chk "render: the real template renders through terraform console and starts with #cloud-config" 0
    # (#13157, Guard 5 row 4) The bytes every row seeds are the gzip bastion.tf stores (magic 1f8b), so a boot
    # proves cloud-init's gzip decode; NoCloud would boot plain YAML too, so only this check tells them apart.
    chk "render: the stored form the seed boots is gzip (magic 1f8b), not plain YAML" \
      "$([ "$(head -c 2 "$R/real.yml.gz" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 1f8b ]; echo $?)" "head=$(head -c 2 "$R/real.yml.gz" 2>/dev/null | od -An -tx1)"
    ROW_RENDER[B1]="$R/real.yml"; ROW_RENDER[B2]="$R/real.yml"; ROW_RENDER[B1-C]="$R/real.yml"
  else chk "render: the real template renders through terraform console and starts with #cloud-config" 1 "$(head -c 400 "$R/real.yml.err")"; fi
  # (#13414, CTO R8) This suite's own render() map, before any boot: each installed script is raw text (no
  # encoding key) byte-identical to its repo file, and no other /usr/local/sbin/bastion-*.sh is written, so a
  # base64 value left in a raw slot here fails without a boot.
  scripts_raw() { python3 - "$1" "$EGRESS_SH" "$BEAT_SH" "$BKM_SH" "$BJL_SH" "$PROOF_SH" 2>&1 <<'PY'
import re, sys, yaml
f = {w["path"]: w for w in yaml.safe_load(open(sys.argv[1]))["write_files"]}
want = {"/usr/local/sbin/" + s.rsplit("/", 1)[-1]: s for s in sys.argv[2:]}
got = sorted(p for p in f if re.fullmatch(r"/usr/local/sbin/bastion-.*\.sh", p))
if got != sorted(want): sys.exit("script paths %s, want %s" % (got, sorted(want)))
for p, src in sorted(want.items()):
    if "encoding" in f[p]: sys.exit("%s has encoding %r (raw text expected)" % (p, f[p]["encoding"]))
    if str(f[p].get("content", "")).encode() != open(src, "rb").read(): sys.exit("%s differs from %s" % (p, src))
PY
  }
  out="$(scripts_raw "$R/real.yml")"
  chk "render: the five scripts are raw text byte-identical to their repo files, and no other bastion script is written" "$?" "$out"
  # Its RED control: this suite's map with the egress value base64encode(file(...)) installs base64 text,
  # which the check must name (a map edit that misses leaves the render real, and this row reds).
  if RENDER_MAP_EDIT='s|bastion_egress_sh=file(\("[^"]*"\))|bastion_egress_sh=base64encode(file(\1))|' render "$TPL" "$EGRESS_SH" "$R/b64.yml"; then
    out="$(scripts_raw "$R/b64.yml")"; _r=$?
    chk "render RED control: a base64encode(file(...)) egress value in this suite's map fails the raw-script check" \
      "$([ "$_r" -ne 0 ] && [[ "$out" == *"bastion-egress.sh differs from"* ]]; echo $?)" "rc=$_r $out"
  else chk "render RED control: a base64encode(file(...)) egress value in this suite's map fails the raw-script check" 1 "$(head -c 300 "$R/b64.yml.err" 2>/dev/null)"; fi
  # Its second RED control, the has-encoding branch: a template whose egress slot is `encoding: b64` again.
  if out="$(mutate static "$TPL" "$R/enc.tpl" '  - path: /usr/local/sbin/bastion-egress.sh
    content: |
      ${indent(6, bastion_egress_sh)}
' '  - path: /usr/local/sbin/bastion-egress.sh
    encoding: b64
    content: ${base64encode(bastion_egress_sh)}
')" && render "$R/enc.tpl" "$EGRESS_SH" "$R/enc.yml"; then
    out="$(scripts_raw "$R/enc.yml")"; _r=$?
    chk "render RED control: an encoding: b64 egress slot fails the raw-script check" \
      "$([ "$_r" -ne 0 ] && [[ "$out" == *"bastion-egress.sh has encoding 'b64'"* ]]; echo $?)" "rc=$_r $out"
  else chk "render RED control: an encoding: b64 egress slot fails the raw-script check" 1 "$out $(head -c 300 "$R/enc.yml.err" 2>/dev/null)"; fi
  mrow() { # <row> <label> <from> <to> <name>
    if out="$(mutate "$1" "$TPL" "$R/$5.tpl" "$3" "$4")" && render "$R/$5.tpl" "$EGRESS_SH" "$R/$5.yml"; then
      chk "render $1: $2 (anchor landed, render ok)" 0; ROW_RENDER[$1]="$R/$5.yml"
    else chk "render $1: $2 (anchor landed, render ok)" 1 "$out $(head -c 300 "$R/$5.yml.err" 2>/dev/null)"; fi
  }
  mrow M1 "the baseline written at /etc/nftables.conf" "$A_M1_FROM" "$A_M1_TO" m1
  # M2's render differs from the real one by exactly the two deleted lines (the anchor's content is pinned).
  if out="$(mutate M2 "$TPL" "$R/m2.tpl" "$A_M2_FROM" "")" && render "$R/m2.tpl" "$EGRESS_SH" "$R/m2.yml" \
     && out="$(pred deleted "$R/real.yml" "$R/m2.yml" 'apt:' 'preserve_sources_list: true')"; then
    chk "render M2: apt preserve_sources_list deleted (anchor landed, render ok)" 0; ROW_RENDER[M2]="$R/m2.yml"
  else chk "render M2: apt preserve_sources_list deleted (anchor landed, render ok)" 1 "$out $(head -c 300 "$R/m2.yml.err" 2>/dev/null)"; fi
  printf 'a\nb\nc\n' > "$R/d0"; printf 'c\n' > "$R/d1"; printf 'a\nc\n' > "$R/d2"; printf 'c\nx\n' > "$R/d3"
  _p="ok=$(pred deleted "$R/d0" "$R/d1" a b >/dev/null 2>&1; echo $?) one=$(pred deleted "$R/d0" "$R/d2" a b >/dev/null 2>&1; echo $?)"
  _p="$_p extra=$(pred deleted "$R/d0" "$R/d1" a >/dev/null 2>&1; echo $?) added=$(pred deleted "$R/d0" "$R/d3" a b >/dev/null 2>&1; echo $?)"
  chk "render: the deleted predicate passes exactly the named deletions (not one fewer, one more, or an added line)" \
    "$([ "$_p" = "ok=0 one=1 extra=1 added=1" ]; echo $?)" "$_p"
  mrow FA "systemd-timesyncd dropped from the apt_install list" "$A_FA_FROM" "$A_FA_TO" fa
  # (#12867 PR B) HK, SL and SL-G.
  mrow HK "the pin rendered with another key's public half" "$A_HK_FROM" "  - path: /etc/soleur/bastion-ssh-pin
    content: |
      $(cat "$WORK/k/other.pub")
" hk
  mrow SL "a fatal right after ssh_listen's positive check, with a soleur-jump process running" "$A_SL_FROM" "$A_SL_TO" sl
  mrow SL-G "the gate env's SSH_SOURCE_IP made another address" "$A_SLG_FROM" "$A_SLG_TO" slg
  # (#12867 C-a, CTO Q2) C1: the connector-on render (the synthesized token, the origins lock's elements).
  if RENDER_CONN=true render "$TPL" "$EGRESS_SH" "$R/c1.yml" && grep -qx '  - path: /etc/soleur/bastion-tunnel.env' "$R/c1.yml"; then
    chk "render C1: the connector-on render renders and writes the token env file" 0; ROW_RENDER[C1]="$R/c1.yml"
  else chk "render C1: the connector-on render renders and writes the token env file" 1 "$(head -c 300 "$R/c1.yml.err" 2>/dev/null)"; fi
  if render "$TPL" "$EGRESS_SH" "$R/f1.yml" nx-ingest.invalid && out="$(python3 -c '
import sys
a = open(sys.argv[1]).read().splitlines(); b = open(sys.argv[2]).read().splitlines()
d = [(x, y) for x, y in zip(a, b) if x != y]
sys.exit(0 if len(a) == len(b) and len(d) == 1 and "SENTRY_INGEST_HOST=nx-ingest.invalid" in d[0][1] else 1)' "$R/real.yml" "$R/f1.yml")"; then
    chk "render F1: sentry_ingest_host=nx-ingest.invalid changes exactly the env line" 0; ROW_RENDER[F1]="$R/f1.yml"
  else chk "render F1: sentry_ingest_host=nx-ingest.invalid changes exactly the env line" 1 "$out"; fi
  if render "$TPL" "$EGRESS_SH" "$R/hb404.yml" "$INGEST" "$HB_PATH_404" && out="$(python3 -c '
import base64, sys
a = open(sys.argv[1]).read().splitlines(); b = open(sys.argv[2]).read().splitlines()
d = [(x, y) for x, y in zip(a, b) if x != y]
ok = len(a) == len(b) and len(d) == 1 and base64.b64decode(d[0][1].split("content:")[1]).decode() == "HEARTBEAT_URL=https://%s%s\n" % (sys.argv[3], sys.argv[4])
sys.exit(0 if ok else 1)' "$R/real.yml" "$R/hb404.yml" "$HB_HOST" "$HB_PATH_404" 2>&1)"; then
    chk "render HB404: the 404 heartbeat path changes exactly the heartbeat env line" 0; ROW_RENDER[HB404]="$R/hb404.yml"
  else chk "render HB404: the 404 heartbeat path changes exactly the heartbeat env line" 1 "$out"; fi
  if out="$(mutate F1-M "$TPL" "$R/f1m.tpl" "$A_F1M_FROM" "")" && render "$R/f1m.tpl" "$EGRESS_SH" "$R/f1m.yml" nx-ingest.invalid \
     && out="$(pred onelinediff "$R/f1.yml" "$R/f1m.yml" 'nft flush ruleset')"; then
    chk "render F1-M: differs from F1's render by exactly the deleted on_err flush line" 0 ; ROW_RENDER[F1-M]="$R/f1m.yml"
  else chk "render F1-M: differs from F1's render by exactly the deleted on_err flush line" 1 "$out"; fi
}
do_renders

# ── Offline _egress_why test (CTO Q19, Q15, Q24; no docker): the function from the render, dash ─
egress_why_test() {
  assert_fixture_dir "$WORK"
  local d="$WORK/ew" fn out rc i
  mkdir -p "$d"
  [ -n "${ROW_RENDER[B1]:-}" ] && python3 "$PRED" extract "${ROW_RENDER[B1]}" "$d" >/dev/null 2>&1
  fn="$d/egress_why.sh"
  run_ew() { # <fn-file> <journal-file> -> D's contents; reads EW_NFT EW_EGRESS EW_ST EW_UNITOUT EW_HANG EW_LC EW_OUTER EW_DIR
    local -a lc=()
    local w="${EW_DIR:-$d}"
    assert_fixture_dir "$w"
    [ -z "${EW_LC:-}" ] || lc=(LC_ALL="$EW_LC")
    mkdir -p "$w"; : > "$w/log"; rm -f "$w/D"
    timeout "${EW_OUTER:-60}" env -i PATH="$WORK/fake:/usr/bin:/bin" "${lc[@]}" BRH_FAKE_LOG="$w/log" BRH_FAKE_JOURNAL="$2" \
      BRH_FAKE_NFT="${EW_NFT:-exit-code}" BRH_FAKE_EGRESS="${EW_EGRESS:-success}" BRH_FAKE_ST="${EW_ST:-0}" \
      BRH_FAKE_UNITOUT="${EW_UNITOUT:-/dev/null}" BRH_FAKE_HANG="${EW_HANG:-}" \
      "$DASH" -c '. "$1"; D="$2"; _egress_why' _ "$1" "$w/D" >/dev/null 2>&1
    echo "$?" > "$w/rc"
    cat "$w/D" 2>/dev/null
  }
  synced() { grep -qE '^1:journalctl --sync 2:journalctl -b ' < <(grep -n . "$d/log" | head -2 | tr '\n' ' '); }
  printf '%s\n' 'Starting bastion-egress.service - soleur-bastion egress allowlist (#12866)...' \
    '[bastion-egress] FAIL: lookup failed for nx-ingest.invalid (cloud-init); the loaded ruleset is unchanged' \
    'bastion-egress.service: Main process exited, code=exited, status=1/FAILURE' \
    'Failed to start bastion-egress.service - soleur-bastion egress allowlist (#12866).' > "$d/j-fail"
  printf '%s\n' '/etc/nftables.conf:16:48-60: Error: User does not exist' \
    'add rule inet soleur_bastion output meta skuid systemd-timesync udp dport 123 accept' \
    'nftables.service: Main process exited, code=exited, status=1/FAILURE' \
    'Dependency failed for bastion-egress.service - soleur-bastion egress allowlist (#12866).' > "$d/j-nft"
  { for i in 1 2; do printf '[bastion-egress] FAIL: %0150d\n' 0; done; } > "$d/j-long"
  printf '%s\n' 'Dependency failed for bastion-egress.service - soleur-bastion egress allowlist (#12866).' \
    'Failed to start bastion-egress.service.' > "$d/j-none"
  # Three reasons from both units, interleaved with boilerplate: exactly the LAST two, in order.
  printf '%s\n' '[bastion-egress] FAIL: lookup failed for a.invalid (cloud-init); the loaded ruleset is unchanged' \
    'bastion-egress.service: Main process exited, code=exited, status=1/FAILURE' \
    '/etc/nftables.conf:16:48-60: Error: User does not exist' \
    'nftables.service: Main process exited, code=exited, status=1/FAILURE' \
    '[bastion-egress] FAIL: lookup failed for b.invalid (cloud-init)' \
    'Failed to start bastion-egress.service - soleur-bastion egress allowlist (#12866).' > "$d/j-three"
  { printf '[bastion-egress] FAIL: '; printf '%0200d\n' 0; } > "$d/j-one-long"
  printf '%s\n' 'Starting bastion-egress.service: a note quoting [bastion-egress] FAIL: mid-line' \
    '[bastion-egress] FAIL: lookup failed for nx-ingest.invalid (cloud-init)' > "$d/j-mid"
  printf '[bastion-egress] FAIL: lookup failed for \377\376.invalid (cloud-init)\n' > "$d/j-bytes"
  printf '%s\n' 'bastion-egress.service: Starting' '/usr/local/sbin/bastion-egress.sh: line 57: RESOLVERS: unbound variable' > "$d/u-unbound"
  if [ ! -s "$fn" ]; then
    for i in "selects the [bastion-egress] FAIL: line after --sync" "selects nft's ': Error: ' refusal" "cuts at 180 bytes" \
             "no reason line -> why=no_reason_line nft=exit-code egress=success st=0 last=" "mutation RED: -b dropped" "mutation RED: --sync dropped" \
             "egress died outside die -> st and its own last output line" \
             "a hung journalctl --sync is cut and D still names the reason" "a hung reason read is cut and the fallback still names the cause" \
             "a hung nftables Result read -> nft=unread" "a hung egress Result read -> egress=unread" \
             "a hung ExecMainStatus read -> st=unread" "a hung last-line read -> last=unread" \
             "three reasons from both units -> exactly the last two" "one line over 180 bytes is cut to 180" \
             "a mid-line [bastion-egress] FAIL: is not a reason (^ anchor)" "non-UTF-8 bytes: byte-for-byte in C; the fallback under C.UTF-8"; do
      chk "_egress_why: $i" 1 "no _egress_why() { ... } function in the rendered runcmd (FAULT-B fix absent)"
    done
    return
  fi
  out="$(run_ew "$fn" "$d/j-fail")"; rc=1
  [ "$out" = "[bastion-egress] FAIL: lookup failed for nx-ingest.invalid (cloud-init); the loaded ruleset is unchanged " ] && synced && rc=0
  chk "_egress_why: selects the [bastion-egress] FAIL: line after --sync" "$rc" "D=[$out] argv=$(tr '\n' '|' < "$d/log")"
  out="$(run_ew "$fn" "$d/j-nft")"; rc=1
  [ "$out" = "/etc/nftables.conf:16:48-60: Error: User does not exist " ] && rc=0
  chk "_egress_why: selects nft's ': Error: ' refusal" "$rc" "D=[$out]"
  out="$(run_ew "$fn" "$d/j-long")"; rc=1
  [ "${#out}" -eq 180 ] && [ "${out:0:22}" = "[bastion-egress] FAIL:" ] && rc=0
  chk "_egress_why: cuts at 180 bytes" "$rc" "len=${#out}"
  # nftables refused (exit-code) and the egress unit never ran: real Result values (CTO Q29).
  out="$(run_ew "$fn" "$d/j-none")"; rc=1
  [ "$out" = "why=no_reason_line nft=exit-code egress=success st=0 last=" ] && rc=0
  chk "_egress_why: no reason line -> why=no_reason_line nft=exit-code egress=success st=0 last=" "$rc" "D=[$out]"
  local ul='/usr/local/sbin/bastion-egress.sh: line 57: RESOLVERS: unbound variable'
  out="$(EW_NFT=success EW_EGRESS=exit-code EW_ST=1 EW_UNITOUT="$d/u-unbound" run_ew "$fn" "$d/j-none")"; rc=1
  [ "$out" = "why=no_reason_line nft=success egress=exit-code st=1 last=${ul:0:60}" ] && rc=0
  chk "_egress_why: egress died outside die -> st and its own last output line" "$rc" "D=[$out]"
  # CTO Q29: every read is bounded and falls back. Each hang row hangs one read (30 s) under an outer
  # 25 s cap, so only `timeout 10` lets it finish; the six run side by side (one ~10 s wait in all).
  local fb='why=no_reason_line nft=exit-code egress=success st=0 last=' fl='[bastion-egress] FAIL: lookup failed for nx-ingest.invalid (cloud-init); the loaded ruleset is unchanged '
  local -a hp=() hrows=(
    "sync|j-fail|$fl|a hung journalctl --sync is cut and D still names the reason"
    "reason|j-fail|$fb|a hung reason read is cut and the fallback still names the cause"
    "show-nft|j-none|why=no_reason_line nft=unread egress=success st=0 last=|a hung nftables Result read -> nft=unread"
    "show-egress|j-none|why=no_reason_line nft=exit-code egress=unread st=0 last=|a hung egress Result read -> egress=unread"
    "show-st|j-none|why=no_reason_line nft=exit-code egress=success st=unread last=|a hung ExecMainStatus read -> st=unread"
    "unit|j-none|why=no_reason_line nft=exit-code egress=success st=0 last=unread|a hung last-line read -> last=unread")
  local hk hj hw hl
  for i in "${hrows[@]}"; do
    IFS='|' read -r hk hj hw hl <<<"$i"
    ( EW_HANG="$hk" EW_DIR="$d/hang-$hk" EW_OUTER=25 run_ew "$fn" "$d/$hj" > "$d/hang-$hk.out" ) &
    hp+=("$!")
  done
  wait "${hp[@]}"
  for i in "${hrows[@]}"; do
    IFS='|' read -r hk hj hw hl <<<"$i"
    out="$(cat "$d/hang-$hk.out")"; rc=1
    [ "$(cat "$d/hang-$hk/rc" 2>/dev/null)" = 0 ] && [ "$out" = "$hw" ] && rc=0
    chk "_egress_why: $hl" "$rc" "rc=$(cat "$d/hang-$hk/rc" 2>/dev/null) (124 = the outer cap: a read was not bounded) D=[$out]"
  done
  out="$(run_ew "$fn" "$d/j-three")"; rc=1
  [ "$out" = "/etc/nftables.conf:16:48-60: Error: User does not exist [bastion-egress] FAIL: lookup failed for b.invalid (cloud-init) " ] && rc=0
  chk "_egress_why: three reasons from both units -> exactly the last two" "$rc" "D=[$out]"
  out="$(run_ew "$fn" "$d/j-one-long")"; rc=1
  [ "${#out}" -eq 180 ] && [ "$out" = "$(head -c 180 "$d/j-one-long")" ] && rc=0
  chk "_egress_why: one line over 180 bytes is cut to 180" "$rc" "len=${#out}"
  out="$(run_ew "$fn" "$d/j-mid")"; rc=1
  [ "$out" = "[bastion-egress] FAIL: lookup failed for nx-ingest.invalid (cloud-init) " ] && rc=0
  chk "_egress_why: a mid-line [bastion-egress] FAIL: is not a reason (^ anchor)" "$rc" "D=[$out]"
  # In C the line passes byte for byte (tr and head are byte-oriented); under C.UTF-8 grep treats it as
  # binary and selects nothing, and the fallback still names the cause (journalctl -o cat prints such a
  # message as a blob placeholder on the real host, so this is the robustness edge, not the usual path).
  out="$(run_ew "$fn" "$d/j-bytes")"; rc=1
  local u8; u8="$(EW_LC=C.UTF-8 run_ew "$fn" "$d/j-bytes")"
  [ "$out" = "$(printf '[bastion-egress] FAIL: lookup failed for \377\376.invalid (cloud-init) ')" ] \
    && case "$u8" in "[bastion-egress] FAIL: "*|"why=no_reason_line nft="*) true ;; *) false ;; esac && rc=0
  chk "_egress_why: non-UTF-8 bytes: byte-for-byte in C; the fallback under C.UTF-8" "$rc" "C=[$(printf '%s' "$out" | od -An -c | tr -s ' ' | head -c 200)] C.UTF-8=[$u8]"
  if out="$(mutate ew "$fn" "$d/nob.sh" 'journalctl -b -u' 'journalctl -u')"; then
    out="$(run_ew "$d/nob.sh" "$d/j-fail")"; rc=1
    # Red for its reason: the un-scoped read is not this boot's (the fake refuses it), so no reason line.
    case "$out" in why=no_reason_line*) grep -qx 'journalctl -u nftables.service -u bastion-egress.service --no-pager -o cat' "$d/log" && rc=0 ;; esac
    chk "_egress_why: mutation RED: -b dropped" "$rc" "the mutant produced [$out] argv=$(tr '\n' '|' < "$d/log")"
  else chk "_egress_why: mutation RED: -b dropped" 1 "$out"; fi
  if out="$(mutate ew "$fn" "$d/nosync.sh" '  timeout 10 journalctl --sync 2>/dev/null || :
' '')"; then
    run_ew "$d/nosync.sh" "$d/j-fail" >/dev/null; rc=1
    # Red for its reason: the journal is read with no --sync before it.
    ! synced && ! grep -q -e '--sync' "$d/log" && grep -q '^journalctl -b -u ' < <(head -1 "$d/log") && rc=0
    chk "_egress_why: mutation RED: --sync dropped" "$rc" "argv=$(tr '\n' '|' < "$d/log")"
  else chk "_egress_why: mutation RED: --sync dropped" 1 "$out"; fi
}
egress_why_test

# ── Archive addresses and the ADR-188 corroboration probe ─────────────────────────────────────
resolve_public() { # <name> -> one public IPv4 (a private, loopback, link-local or benchmark answer is refused)
  local ip
  ip="$(getent ahostsv4 "$1" 2>/dev/null | awk '{print $1}' | sort -u | head -1)"
  python3 -c 'import ipaddress,sys; a=ipaddress.ip_address(sys.argv[1]); sys.exit(1 if (a.is_private or a.is_loopback or a.is_link_local or a.is_reserved) else 0)' "${ip:-0.0.0.0}" 2>/dev/null || return 1
  printf '%s' "$ip"
}
if [ -n "${BRH_ARCHIVE_PIN:-}" ]; then
  [[ "$BRH_ARCHIVE_PIN" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || die_verdict "BRH_ARCHIVE_PIN is not an IPv4 address"
  ARCHIVE_IP="$BRH_ARCHIVE_PIN"; SECURITY_IP="$BRH_ARCHIVE_PIN"
  printf 'NOTICE: BRH_ARCHIVE_PIN pins the archive names to %s (Test Scenario 4)\n' "$BRH_ARCHIVE_PIN"
else
  ARCHIVE_IP="$(resolve_public archive.ubuntu.com)"; SECURITY_IP="$(resolve_public security.ubuntu.com)"
fi
archive_probe() { # -> PROBE_LINE; rc 0 when both InRelease files answer 200 at the pinned addresses
  local a s
  a="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 --resolve "archive.ubuntu.com:443:${ARCHIVE_IP:-0.0.0.0}" https://archive.ubuntu.com/ubuntu/dists/resolute/InRelease 2>&1 | tr '\n' ' ')"
  s="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 --resolve "security.ubuntu.com:443:${SECURITY_IP:-0.0.0.0}" https://security.ubuntu.com/ubuntu/dists/resolute-security/InRelease 2>&1 | tr '\n' ' ')"
  PROBE_LINE="archive=$a security=$s (pinned ${ARCHIVE_IP:-none}/${SECURITY_IP:-none})"
  PROBE_ARCHIVE_OK=0; [ "$a" = 200 ] && PROBE_ARCHIVE_OK=1
  [ "$a" = 200 ] && [ "$s" = 200 ]
}
PROBE_OK=0; archive_probe && PROBE_OK=1; PROBE_A_OK=$PROBE_ARCHIVE_OK
printf 'archive probe: %s\n' "$PROBE_LINE"
REPROBE_DONE=0; REPROBE_OK=0; REPROBE_A_OK=0; REPROBE_LINE=""
reprobe() { # the classification-time probe (an outage that began mid-run), once
  [ "$REPROBE_DONE" -eq 1 ] && return
  REPROBE_DONE=1; archive_probe && REPROBE_OK=1; REPROBE_A_OK=$PROBE_ARCHIVE_OK; REPROBE_LINE="$PROBE_LINE"
}

# M2's attribution predicate, offline: the rule's EACCES line, and the near misses that are not it.
_e=""
for _c in "eacces|Cannot initiate the connection to archive.ubuntu.com:80 (185.125.190.81). - connect (13: Permission denied)" \
          "404|Err:4 http://archive.ubuntu.com/ubuntu UNAVAILABLE Release  404  Not Found [IP: 185.125.190.81 80]" \
          "timeout|Could not connect to archive.ubuntu.com:80 (185.125.190.81), connection timed out" \
          "refused|Cannot initiate the connection to archive.ubuntu.com:80 (185.125.190.81). - connect (111: Connection refused)" \
          "unreachable|Cannot initiate the connection to archive.ubuntu.com:80 (185.125.190.81). - connect (101: Network is unreachable)" \
          "port443|Cannot initiate the connection to archive.ubuntu.com:443 (185.125.190.81). - connect (13: Permission denied)" \
          "mirror|Cannot initiate the connection to de.archive.ubuntu.com:80 (141.30.62.22). - connect (13: Permission denied)" \
          "security|Cannot initiate the connection to security.ubuntu.com:80 (185.125.190.82). - connect (13: Permission denied)" \
          "multiseg|Cannot initiate the connection to archive.ubuntu.com:80 (2620:2d:4000:1::101). - connect (101: Network is unreachable) Cannot initiate the connection to security.ubuntu.com:80 (185.125.190.82). - connect (13: Permission denied)"; do
  eacces80 <(printf '%s\n' "${_c#*|}"); _e="$_e${_c%%|*}=$? "
done
chk "M2 evidence: only apt's EACCES line for archive.ubuntu.com:80 counts (not a 404, a timeout, another errno, port, host or mirror)" \
  "$([ "$_e" = "eacces=0 404=1 timeout=1 refused=1 unreachable=1 port443=1 mirror=1 security=1 multiseg=1 " ]; echo $?)" "$_e"
# A failure of the harness's own trust is never an archive decline; a timeout or a failed handshake still is.
_t=""
for _c in "cert|  Certificate verification failed: The certificate is NOT trusted. The certificate issuer is unknown." \
          "cainfo|  Could not load certificates from /recipe/ca.crt (CaInfo option)" \
          "nosys|  No system certificates available. Try installing ca-certificates." \
          "handshake|  Could not handshake: Error in the pull function. [IP: 185.125.190.81 443]" \
          "timeout|  Could not connect to archive.ubuntu.com:443 (185.125.190.81), connection timed out"; do
  build_tls_fault <(printf 'Err:1 https://archive.ubuntu.com/ubuntu resolute InRelease\n%s\n' "${_c#*|}"); _t="$_t${_c%%|*}=$? "
done
chk "build: a certificate failure is never an archive decline (a timeout or a failed handshake still can be)" \
  "$([ "$_t" = "cert=0 cainfo=0 nosys=0 handshake=1 timeout=1 " ]; echo $?)" "$_t"
# A booted M2 is never declined (its death needs no answer from the archive); F1 and B2 still are.
_decline() { # <row> <dir> <probe ok 0|1> [reprobe ok 0|1, default 0]: "skipped/failed" for one failed assertion
  assert_fixture_dir "$WORK"
  ( cases=0; passes=0; fails=0; SKIPPED_ASSERTIONS=0; FAILURES=(); SKIPPED_ROWS=(); RB=(); ROW="$1"; ROW_CASES[$1]=1
    PROBE_OK="$3"; REPROBE_DONE=1; REPROBE_OK="${4:-0}"; RD="$WORK/$2"; SRC=198.18.0.10
    rk d 1 d; flush_row >/dev/null 2>&1; printf '%s/%s' "$SKIPPED_ASSERTIONS" "$fails" )
}
mkdir -p "$WORK/st-dec/f" "$WORK/st-cap/f"; ev "${ST_FATAL}apt_update" fatal > "$WORK/st-dec/capture-boot.log"
: > "$WORK/st-cap/capture-boot.log"; echo cap > "$WORK/st-cap/f/end"; echo '123 apt-get install -y nftables' > "$WORK/st-cap/f/boot.cap-apt"
_d="F1=$(_decline F1 st-dec 0) B2=$(_decline B2 st-dec 0) F1-one-probe=$(_decline F1 st-dec 1) F1-cap=$(_decline F1 st-cap 0) M2=$(_decline M2 st-dec 0) M2-one-probe=$(_decline M2 st-dec 1) M2-cap=$(_decline M2 st-cap 0) F1-healthy=$(_decline F1 st-dec 1 1)"
chk "verdict: a row dead at apt_update or capped in apt_install, with a probe failing, is declined (F1, B2) but M2 fails, and nothing is declined with both probes healthy" \
  "$([ "$_d" = "F1=1/0 B2=1/0 F1-one-probe=1/0 F1-cap=1/0 M2=0/1 M2-one-probe=0/1 M2-cap=0/1 F1-healthy=0/1" ]; echo $?)" "skipped/failed $_d"

# ── Fixture images (built once per run, reused by content tag) ─────────────────────────────────
DEADLINE_S=$BUILD_CAP_S
for w in "${WAVES[@]}"; do
  worst=0; for r in $w; do [ "${ROW_BOOTS[$r]}" -gt "$worst" ] && worst="${ROW_BOOTS[$r]}"; done
  DEADLINE_S=$((DEADLINE_S + worst * BOOT_CAP_S))
done
printf 'deadline: %ss = build cap %ss + per wave (worst row boots x %ss per boot)\n' "$DEADLINE_S" "$BUILD_CAP_S" "$BOOT_CAP_S"
# The CI job's ceiling must hold the suite's own verdict: exactly one timeout-minutes in the job's block.
# Every timeout-minutes in the job's block (the job's own and any step's) must hold it; exactly one at job level.
_tm="$(awk '/^  bastion-boot-rehearsal:/{f=1; next} f && /^  [a-z]/{exit} f && /^ +timeout-minutes:/{print match($0, /[^ ]/) - 1 ":" $2}' "$ROOT/.github/workflows/infra-validation.yml")"
_tm_ok=0; _tm_job=0; _tm_sum=$((PRE_BUILD_S + DEADLINE_S + POST_DEADLINE_S))
while IFS=: read -r _ind _val; do
  if [[ "$_val" =~ ^[0-9]+$ ]] && [ $((_val * 60)) -ge "$_tm_sum" ]; then :; else _tm_ok=1; fi
  [ "$_ind" = 4 ] && _tm_job=$((_tm_job + 1))
done <<<"$_tm"
chk "budget: the CI job's timeout-minutes x 60 >= ${PRE_BUILD_S} s before the build + the ${DEADLINE_S} s deadline + ${POST_DEADLINE_S} s after it" \
  "$([ "$_tm_ok" = 0 ] && [ "$_tm_job" = 1 ]; echo $?)" "indent:timeout-minutes=[$(tr '\n' ' ' <<<"$_tm")]"
WEEK="$(date -u +%G-W%V)"
T_BUILD0=$SECONDS
SKIP_ALL=""
build_images() {
  assert_fixture_dir "$WORK"
  local rc left kb root
  root="$(docker info --format '{{.DockerRootDir}}' 2>/dev/null)"
  kb="$(df -Pk "${root:-/}" 2>/dev/null | awk 'NR==2 {print $4}')"
  [ -n "$kb" ] || kb="$(df -Pk / | awk 'NR==2 {print $4}')"
  if [ "${kb:-0}" -lt 4194304 ]; then printf 'BRH_DISK_LOW: %s KB free under %s, 4 GB needed\n' "$kb" "${root:-/}" >&2
    is_ci && die_verdict BRH_DISK_LOW; fi
  # The base image has no CA bundle: the host's is mounted (it varies by host, so it is not in the tag hash).
  # apt's _apt user reads it, and umask 077 is in force.
  if ! cp -L /etc/ssl/certs/ca-certificates.crt "$WORK/recipe/ca.crt" || ! chmod 0755 "$WORK/recipe" || ! chmod 0644 "$WORK/recipe"/*; then
    BUILD_FAIL="the host CA bundle could not be staged for the image build"; return 1; fi
  if ! docker image inspect "$IMG_MIN" >/dev/null 2>&1; then
    docker rm -f "brh-$$-build" >/dev/null 2>&1
    gd_apt_state_arm "$WORK/aptstate" "$APT_BUDGET_S" || { echo "FIXTURE-FAIL: the shared apt budget could not be armed" >&2; exit 2; }
    timeout -k 10 "$BUILD_CAP_S" docker run --name "brh-$$-build" -v "$GD_APT_STATE:/work/apt" -v "$WORK/recipe:/recipe:ro" "$UBUNTU_BASE" bash -c '
      export DEBIAN_FRONTEND=noninteractive APT_CONFIG=/recipe/apt-https.conf
      . /work/apt/apt-bounded.sh || exit 97
      bash /recipe/https-check.sh || exit 94
      bash /recipe/debs.sh || exit 96
      cd /tmp/brh-debs || exit 96
      gd_apt_install_bounded --no-install-recommends "$@" ./linux-image-0.0.0-1-generic.deb ./linux-image-generic.deb || exit $?
      bash /recipe/post.sh || exit 95
    ' _ "${MIN_PKGS[@]}" > "$WORK/build-min.log" 2>&1
    rc=$?
    gd_apt_state_summary
    if [ "$rc" -ne 0 ]; then
      docker rm -f "brh-$$-build" >/dev/null 2>&1
      BUILD_FAIL="minimal image build rc=$rc: $(gd_apt_out_tail "$WORK/build-min.log" 6 | tr '\n' ' ' | head -c 600)"
      # A certificate failure is a harness fault, never the archive's (the probe uses the host's own trust).
      [ "$rc" -eq 100 ] && ! build_tls_fault "$WORK/build-min.log" && BUILD_DECLINE=1
      return 1
    fi
    if ! docker commit "brh-$$-build" "$IMG_MIN" >/dev/null; then BUILD_FAIL="docker commit failed"; return 1; fi
    docker rm "brh-$$-build" >/dev/null
  fi
  if ! docker image inspect "$IMG_CLOUD" >/dev/null 2>&1; then
    left=$((BUILD_CAP_S - (SECONDS - T_BUILD0))); [ "$left" -lt 30 ] && left=30
    docker rm -f "brh-$$-buildc" >/dev/null 2>&1
    gd_apt_state_arm "$WORK/aptstate" "$APT_BUDGET_S" || { echo "FIXTURE-FAIL: the shared apt budget could not be armed" >&2; exit 2; }
    timeout -k 10 "$left" docker run --name "brh-$$-buildc" -v "$GD_APT_STATE:/work/apt" -v "$WORK/recipe:/recipe:ro" "$IMG_MIN" bash -c '
      export DEBIAN_FRONTEND=noninteractive APT_CONFIG=/recipe/apt-https.conf
      . /work/apt/apt-bounded.sh || exit 97
      bash /recipe/https-check.sh || exit 94
      gd_apt_install_bounded --no-install-recommends "$@" || exit $?
      rm -rf /var/lib/apt/lists/* /etc/ssh/ssh_host_*
    ' _ "${CLOUD_IMAGE_PKGS[@]}" > "$WORK/build-cloud.log" 2>&1
    rc=$?
    gd_apt_state_summary
    if [ "$rc" -ne 0 ]; then
      docker rm -f "brh-$$-buildc" >/dev/null 2>&1
      BUILD_FAIL="cloud-faithful layer build rc=$rc: $(gd_apt_out_tail "$WORK/build-cloud.log" 6 | tr '\n' ' ' | head -c 600)"
      [ "$rc" -eq 100 ] && ! build_tls_fault "$WORK/build-cloud.log" && BUILD_DECLINE=1
      return 1
    fi
    if ! docker commit "brh-$$-buildc" "$IMG_CLOUD" >/dev/null; then BUILD_FAIL="docker commit failed"; return 1; fi
    docker rm "brh-$$-buildc" >/dev/null
  fi
  printf 'images: %s %s (built or reused in %ss)\n' "$IMG_MIN" "$IMG_CLOUD" "$((SECONDS - T_BUILD0))"
}
img_run() { # <image> <dir mounted at /x, read-only> <script>: a throwaway, networkless container
  docker run --rm --network none -v "$2:/x:ro" "$1" sh -c "$3"
}
BUILD_FAIL=""; BUILD_DECLINE=0
# The tag covers the recipe, the https check, the apt lib and the build steps (not the host CA bundle).
IMG_MIN="brh-fixture:min-$( { printf '%s\n' "$UBUNTU_BASE" "${MIN_PKGS[*]}" "$WEEK"; cat "$WORK/recipe/debs.sh" "$WORK/recipe/post.sh" "$WORK/recipe/https.sources" "$WORK/recipe/apt-https.conf" "$WORK/recipe/https-check.sh" "$APT_LIB"; declare -f build_images build_tls_fault; } | sha256sum | cut -c1-12)"
IMG_CLOUD="brh-fixture:cloud-$(printf '%s\n' "$IMG_MIN" "${CLOUD_IMAGE_PKGS[*]}" "$WEEK" | sha256sum | cut -c1-12)"
if ! build_images; then
  # The build reads only archive.ubuntu.com, so only that half of the probe can decline it.
  if [ "$BUILD_DECLINE" -eq 1 ] && { [ "$PROBE_A_OK" -eq 0 ] || { reprobe; [ "$REPROBE_A_OK" -eq 0 ]; }; }; then
    SKIP_ALL="image build declined by the archive ($BUILD_FAIL) with the archive probe failing: $PROBE_LINE ${REPROBE_LINE}"
  else
    chk "images: the fixture images build" 1 "$BUILD_FAIL"
    die_verdict "fixture image build: $(head -c 300 <<<"$BUILD_FAIL")"
  fi
fi

# ── Pre-arm image checks, S0 and S1 (CTO Q1, Q18, Q27) ────────────────────────────────────────────
if [ -z "$SKIP_ALL" ]; then
  assert_fixture_dir "$WORK"
  cp "${ROW_RENDER[B1]:-/dev/null}" "$WORK/static/user-data" 2>/dev/null
  python3 "$PRED" extract "$WORK/static/user-data" "$WORK/static" >/dev/null 2>&1
  _o="$(img_run "$IMG_MIN" "$WORK/static" '
    echo "BRH_CI_VERSION=$(cloud-init --version 2>&1)"
    echo "TSD=$(dpkg-query -W -f="\${Status}" systemd-timesyncd 2>/dev/null)"
    echo "TSU=$(getent passwd systemd-timesync)"
    cloud-init schema -c /x/user-data > /tmp/s0 2>&1; echo "S0_RC=$?"; sed -n "1,8s/^/S0| /p" /tmp/s0
    dash -n /x/joined.sh; echo "S1_RC=$?"
    dash -n /x/joined-red.sh > /tmp/s1r 2>&1; echo "S1RED_RC=$?"; echo "S1RED_MSG=$(head -c 200 /tmp/s1r | tr "\n" " ")"
    for u in getty@.service console-getty.service getty.target; do echo "GETTY $u $(readlink /etc/systemd/system/$u)"; done
    echo "BRH_PROBE_DONE=1"' 2>&1)"
  _v() { printf '%s\n' "$_o" | sed -n "s/^$1=//p" | head -1; }
  CI_VERSION="$(_v BRH_CI_VERSION)"; printf 'cloud-init in the fixture: %s\n' "$CI_VERSION"
  case "$CI_VERSION" in *" $CLOUD_INIT_RECORDED"*) : ;; *) printf 'BRH_CLOUD_INIT_VERSION_DRIFT: fixture cloud-init is "%s", recorded %s (a warning, not a failure)\n' "$CI_VERSION" "$CLOUD_INIT_RECORDED" ;; esac
  # An absence proves nothing unless the probe ran to its end: no sentinel is its own failure.
  _min_rc=1; _min_tok=BRH_IMAGE_PROBE_NO_EVIDENCE
  if [ "$(_v BRH_PROBE_DONE)" = 1 ]; then _min_tok=BRH_BASELINE_NOT_MINIMAL
    if ! grep -q 'install ok installed' < <(_v TSD) && [ -z "$(_v TSU)" ]; then _min_rc=0; fi; fi
  chk "image: the minimal fixture has no systemd-timesyncd package and no systemd-timesync user" "$_min_rc" "$_min_tok: TSD=[$(_v TSD)] TSU=[$(_v TSU)] probe=[$(head -c 300 <<<"$_o")]"
  if [ "$_min_rc" -ne 0 ]; then printf '%s\n' "$_min_tok" >&2; die_verdict "$_min_tok: FA and the FAULT-A claim are void"; fi
  _c="$(img_run "$IMG_CLOUD" "$WORK/static" 'dpkg-query -W -f="\${Package} \${Status}\n" nftables systemd-timesyncd 2>&1
    for u in getty@.service console-getty.service getty.target; do echo "GETTY $u $(readlink /etc/systemd/system/$u)"; done')"
  _cl_rc=1; [ "$(printf '%s\n' "$_c" | grep -c ' install ok installed$')" -eq 2 ] && _cl_rc=0
  chk "image: the cloud-faithful fixture already carries nftables and systemd-timesyncd" "$_cl_rc" "BRH_CLOUD_NOT_FAITHFUL: $_c"
  if [ "$_cl_rc" -ne 0 ]; then printf 'BRH_CLOUD_NOT_FAITHFUL\n' >&2; die_verdict BRH_CLOUD_NOT_FAITHFUL; fi
  # CTO Q27: getty@tty1 is enabled in both images and its only guard (/dev/tty0) holds under
  # --privileged, so an unmasked getty would hang up and reset the real host's tty1 on every boot.
  _gt="$(printf '%s\n%s\n' "$_o" "$_c" | grep -cE '^GETTY (getty@\.service|console-getty\.service|getty\.target) /dev/null$')"
  chk "image: both fixtures mask getty@.service, console-getty.service and getty.target (no host-VT getty under --privileged)" \
    "$([ "$_gt" = 6 ]; echo $?)" "BRH_GETTY_UNMASKED: $(printf '%s\n%s\n' "$_o" "$_c" | grep '^GETTY' | tr '\n' ' ')"
  if [ "$_gt" != 6 ]; then printf 'BRH_GETTY_UNMASKED\n' >&2; die_verdict BRH_GETTY_UNMASKED; fi
  # https-check.sh, offline in the minimal image: the recipe passes, and each way the build could read a
  # non-https or unverified apt config is refused.
  HC_DIR="$WORK/hc"; mkdir -p "$HC_DIR"; _hcn=()
  # Each refusal must name its own reason, so a copy refused for an unrelated reason (or a crash) stays red.
  _hc() { # <case> <reason the refusal must name> <sed on https.sources> <sed on apt-https.conf> [shell run before the check]
    mkdir -p "$HC_DIR/$1"; cp "$WORK/recipe/https.sources" "$WORK/recipe/apt-https.conf" "$WORK/recipe/https-check.sh" "$WORK/recipe/ca.crt" "$HC_DIR/$1/"
    [ -z "$3" ] || sed -i "$3" "$HC_DIR/$1/https.sources"; [ -z "$4" ] || sed -i "$4" "$HC_DIR/$1/apt-https.conf"
    printf '%s\n' "${5:-:}" > "$HC_DIR/$1/pre.sh"; printf '%s' "$2" > "$HC_DIR/$1/want"; _hcn+=("$1"); }
  _hc control '' "" ""
  _hc noaptconfig 'sourcelist=' "" "" "unset APT_CONFIG"
  _hc srcmissing 'uris=[]' "" "" "rm /recipe/https.sources"
  _hc srcempty 'uris=[]' '1,$d' ""
  _hc caempty 'cainfo=/recipe/ca.crt' "" "" ": > /recipe/ca.crt"
  _hc cainfodropped 'cainfo=unset' "" '/CaInfo/d'
  _hc partsdropped 'sourceparts=/' "" '/sourceparts/d'
  _hc etcaptdash 'sourceparts=/etc/apt/-' "" "" "mkdir -p /etc/apt/-"
  _hc etcmoved 'sourceparts=/opt/e/-' "" '$a Dir::Etc "/opt/e";' "mkdir -p /opt/e/-"
  _hc listelsewhere 'sourcelist=/etc/apt/sources.list' "" 's#/recipe/https.sources#/etc/apt/sources.list#'
  _hc vpoff 'verify-or-per-host' "" '$a Acquire::https::Verify-Peer "off";'
  _hc vh0x0 'verify-or-per-host' "" '$a Acquire::https::Verify-Host "0x0";'
  _hc perhostvp 'verify-or-per-host' "" '$a Acquire::https::archive.ubuntu.com::Verify-Peer "false";'
  _hc perhostca 'verify-or-per-host' "" '$a Acquire::https::archive.ubuntu.com::CaInfo "/x";'
  _hc insecure 'allow-insecure=true/' "" '$a Acquire::AllowInsecureRepositories "enable";'
  _hc downgrade 'allow-insecure=false/true/' "" '$a Acquire::AllowDowngradeToInsecureRepositories "on";'
  _hc weak 'allow-insecure=false/false/true' "" '$a Acquire::AllowWeakRepositories "yes";'
  _hc unauth 'verify-or-per-host' "" '$a APT::Get::AllowUnauthenticated "on";'
  _hc trusted ' trusted' '/Signed-By/a Trusted: yes' ""
  _hc httpuri 'plain-http-or-unreadable' 's#https://#http://#' ""
  _hc mirroruri 'uris=[URIs: mirror://' 's#https://archive.ubuntu.com/ubuntu/#mirror://mirrors.ubuntu.com/mirrors.txt#' ""
  _hc noslash 'uris=[' 's#ubuntu/$#ubuntu#' ""
  _hc twouris 'uris=[' 's#^URIs: .*#& https://archive.ubuntu.com/ubuntu/#' ""
  _hc twolines 'uris=[URIs: https://' '/^URIs:/a URIs: file:/x/' ""
  _hr="$(docker run --rm --network none -v "$HC_DIR:/hc:ro" "$IMG_MIN" sh -c 'for d in /hc/*/; do n=$(basename "$d"); rm -rf /recipe /etc/apt/- /opt/e; cp -a "$d" /recipe
    e=$(export APT_CONFIG=/recipe/apt-https.conf; . /recipe/pre.sh; bash /recipe/https-check.sh 2>&1 >/dev/null); rc=$?; w=$(cat /recipe/want)
    m=0; if [ -z "$w" ]; then [ -n "$e" ] || m=1; else case "$e" in *"BRH_BUILD_NOT_HTTPS:"*"$w"*) m=1 ;; esac; fi; printf "%s=%s:%s " "$n" "$rc" "$m"; done' 2>&1)"
  _hw=""; while read -r _n; do [ "$_n" = control ] && _hw="${_hw}control=0:1 " || _hw="$_hw$_n=1:1 "; done < <(printf '%s\n' "${_hcn[@]}" | LC_ALL=C sort)
  chk "image: https-check.sh passes the recipe and refuses $((${#_hcn[@]} - 1)) broken copies of it" "$([ "$_hr" = "$_hw" ]; echo $?)" "got=[$_hr] want=[$_hw]"
  chk "S0: cloud-init schema accepts the render" "$([ "$(_v S0_RC)" = 0 ]; echo $?)" "$(printf '%s\n' "$_o" | grep '^S0' | head -10)"
  chk "S1: the joined runcmd items pass dash -n" "$([ "$(_v S1_RC)" = 0 ]; echo $?)" "rc=$(_v S1_RC)"
  chk "S1 control: a copy with an unbalanced fi fails dash -n on that fi" \
    "$({ [ "$(_v S1RED_RC)" = 2 ] || [ "$(_v S1RED_RC)" = 1 ]; } && grep -qF 'Syntax error: "fi" unexpected' < <(_v S1RED_MSG); echo $?)" "rc=$(_v S1RED_RC) $(_v S1RED_MSG)"
else
  printf 'SKIP (loud): S0/S1 and image checks: %s\n' "$SKIP_ALL"
  cases=$((cases + 7)); SKIPPED_ASSERTIONS=$((SKIPPED_ASSERTIONS + 7))
fi

# ── Per-row topology and evidence (background, three waves) ────────────────────────────────────
declare -A ROW_K=()
K_NEXT=1
route_busy() { # <k>: a non-default host route covers 198.18.k.0/24 (e.g. a fake-IP proxy)
  ip -4 route show 2>/dev/null | python3 -c '
import ipaddress, sys
k = sys.argv[1]; t = ipaddress.ip_network("198.18.%s.0/24" % k)
for l in sys.stdin:
    d = l.split()[0] if l.split() else ""
    if d in ("default", "0.0.0.0/0"): continue
    try:
        n = ipaddress.ip_network(d, strict=False)
    except ValueError:
        continue
    if n.overlaps(t): sys.exit(0)
sys.exit(1)' "$1"
}
alloc_net() { # <row>: a per-row docker network on a free 198.18.k.0/24, under a flock shared by concurrent runs
  local k lk
  assert_fixture_dir "$LOCKF"
  exec {lk}>>"$LOCKF"
  flock -w 60 "$lk" || { printf 'BRH_SUBNET_BUSY: could not take %s\n' "$LOCKF" >&2; return 1; }
  for k in $(seq "$K_NEXT" 250); do
    route_busy "$k" && continue
    if docker network create --subnet "198.18.$k.0/24" "brh-$$-$1" >/dev/null 2>&1; then
      ROW_K[$1]=$k; K_NEXT=$((k + 1)); flock -u "$lk"; exec {lk}>&-; return 0
    fi
  done
  flock -u "$lk"; exec {lk}>&-
  printf 'BRH_SUBNET_BUSY: no free 198.18.k.0/24 for row %s\n' "$1" >&2; return 1
}
start_stub() { # <net> <ip> <outdir> <name> [stub script] [pki dir]
  docker run -d --name "$4" --network "$1" --ip "$2" -v "${5:-$WORK/stub.py}:/brh/stub.py:ro" -v "${6:-$WORK/pki-srv}:/pki:ro" -v "$3:/out" "$IMG_MIN" python3 /brh/stub.py /out "$HB_PATH" "$HB_PATH_404" >/dev/null || return 1
  local i; for i in $(seq 1 60); do [ -f "$3/stub.ready" ] && return 0; sleep 0.25; done; return 1
}
neighbour() { # <net> <out> [docker args...]: the stub self-test (and B1's liveness) from a non-loopback neighbour
  local net="$1" out="$2"; shift 2
  assert_fixture_dir "$out"
  docker run --rm --network "$net" "$@" -v "$WORK/pki/ca.crt:/brh/ca.crt:ro" -v "$WORK/neighbour.sh:/brh/n.sh:ro" "$IMG_MIN" sh /brh/n.sh > "$out" 2>&1
}
gather() { # <row>: boots the row and copies its evidence out; never a verdict (the parent asserts)
  local row="$1" RD="$WORK/rows/$1" C="brh-$$-$1" NET="brh-$$-$1" PFX="198.18.${ROW_K[$1]}" img="$IMG_MIN" st n
  assert_fixture_dir "$RD"
  [ "${ROW_IMG[$row]}" = cloud ] && img="$IMG_CLOUD"
  X() { docker exec "$C" "$@"; }
  fact() { X sh -c "$2" > "$RD/f/$1.out" 2>&1; echo "$?" > "$RD/f/$1.rc"; }
  probe() { # <name> <user> <url>
    local -a as=()
    if [ "$2" = cloudflared ]; then as=(setpriv --reuid=cloudflared --regid=cloudflared --clear-groups)
    elif [ "$2" != root ]; then as=(setpriv --reuid="$2" --regid=nogroup --clear-groups); fi
    X "${as[@]}" curl -sS -o /dev/null --connect-timeout 3 -m 5 "$3" > "$RD/f/probe-$1.err" 2>&1; echo "$?" > "$RD/f/probe-$1.rc"
  }
  [ -n "${ROW_RENDER[$row]:-}" ] || { echo "no render (its mutation did not land)" > "$RD/f/harness"; return 1; }
  # The bytes Hetzner holds (#13157): the gzip that bastion.tf's base64gzip() stores, base64-decoded.
  cp "${ROW_RENDER[$row]}.gz" "$RD/seed/user-data" || { echo "no stored (gzip) render for this row" > "$RD/f/harness"; return 1; }
  [ "$(head -c 2 "$RD/seed/user-data" | od -An -tx1 | tr -d ' \n')" = 1f8b ] || { echo "the seeded user-data is not gzip (magic 1f8b)" > "$RD/f/harness"; return 1; }
  printf 'instance-id: i-brh-%s\nlocal-hostname: soleur-bastion\n' "$row" > "$RD/seed/meta-data"
  printf '%s\n' "${ROW_MODE[$row]}" > "$RD/uname-mode"
  chmod 0755 "$RD/seed" "$RD/out" "$RD/decoy" "$RD/hb" "$RD/logs" "$RD/cf"; chmod 0644 "$RD/seed/user-data" "$RD/seed/meta-data" "$RD/uname-mode"
  start_stub "$NET" "$PFX.20" "$RD/out" "$C-stub" || { echo "the stub did not come up" > "$RD/f/harness"; return 1; }
  local -a nb=(--add-host "$INGEST:$PFX.20")
  if [ "$row" = B1 ]; then
    start_stub "$NET" "$PFX.21" "$RD/decoy" "$C-decoy" || { echo "the decoy did not come up" > "$RD/f/harness"; return 1; }
    nb+=(--add-host "decoy.example:$PFX.21" -e BRH_LIVE=1)
  fi
  if [ "$row" = C1 ]; then
    start_stub "$NET" "$PFX.24" "$RD/cf" "$C-cf" "$WORK/stub.py" "$WORK/pki-cf" || { echo "the cf bootstrap stub did not come up" > "$RD/f/harness"; return 1; }
    nb+=(--add-host "api.cftunnel.com:$PFX.24" -e BRH_CF=1)
  fi
  case "$HB_ROWS" in *" $row "*)
    start_stub "$NET" "$PFX.22" "$RD/hb" "$C-hb" "$WORK/hb-stub.py" "$WORK/pki-hb" || { echo "the heartbeat stub did not come up" > "$RD/f/harness"; return 1; }
    nb+=(--add-host "$HB_HOST:$PFX.22" -e "BRH_HB=$HB_PATH")
    start_stub "$NET" "$PFX.23" "$RD/logs" "$C-logs" "$WORK/logs-stub.py" "$WORK/pki-logs" || { echo "the Logs ingest stub did not come up" > "$RD/f/harness"; return 1; } ;;
  esac
  neighbour "$NET" "$RD/f/selftest.out" "${nb[@]}"
  local -a ah=(--add-host "archive.ubuntu.com:$ARCHIVE_IP" --add-host "security.ubuntu.com:$SECURITY_IP" --add-host "$INGEST:$PFX.20" --add-host "$HB_HOST:$PFX.22" --add-host "$LOGS_HOST:$PFX.23")
  [ "$row" = B1 ] && ah+=(--add-host "decoy.example:$PFX.21")
  [ "$row" = C1 ] && ah+=(--add-host "github.com:$C1_GITHUB_IP" --add-host "api.cftunnel.com:$PFX.24")
  docker create --name "$C" --privileged --cgroupns=private --cgroup-parent=docker.slice -e container=docker \
    --network "$NET" --ip "$PFX.10" --tmpfs /run --tmpfs /run/lock --tmpfs /tmp "${ah[@]}" \
    -v "$RD/seed:/var/lib/cloud/seed/nocloud:ro" -v "$RD/uname-mode:/etc/brh/uname-mode:ro" \
    "$img" /lib/systemd/systemd > "$RD/f/create.out" 2>&1 || { echo "docker create failed: $(head -c 200 "$RD/f/create.out")" > "$RD/f/harness"; return 1; }
  [ "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$C")" = "$NET" ] || { echo shared > "$RD/f/netns"; return 1; }
  # CTO Q23: the fixture CA where update-ca-certificates keeps it, and a bundle that already carries it.
  docker cp "$C:/etc/ssl/certs/ca-certificates.crt" "$RD/sys-bundle.crt" >/dev/null 2>&1 || { echo "no system CA bundle in the image" > "$RD/f/harness"; return 1; }
  cat "$RD/sys-bundle.crt" "$WORK/pki/ca.crt" > "$RD/bundle.crt"; chmod 0644 "$RD/bundle.crt"
  if ! docker cp "$RD/bundle.crt" "$C:/etc/ssl/certs/ca-certificates.crt" >/dev/null \
     || ! docker cp "$WORK/pki/ca.crt" "$C:/usr/local/share/ca-certificates/brh.crt" >/dev/null; then
    echo "docker cp of the fixture CA failed" > "$RD/f/harness"; return 1
  fi
  if [ "$row" = C1 ]; then
    # DIVERGENCE (labelled, CTO Q2): a stub at /usr/bin/cloudflared, so the probe passes `command -v` and dials;
    # the real binary would come from the .deb the fetch cannot reach. It only ever exits 1.
    printf '#!/bin/sh
# brh C1 DIVERGENCE: a stub, not cloudflared (bastion-runcmd-rehearsal.test.sh)
exit 1
' > "$RD/cloudflared-stub"
    chmod 0755 "$RD/cloudflared-stub"
    docker cp "$RD/cloudflared-stub" "$C:/usr/bin/cloudflared" >/dev/null 2>&1 || { echo "docker cp of the cloudflared stub failed" > "$RD/f/harness"; return 1; }
  fi
  boot_once() { # <tag>: start, contain, wait for a terminal cloud-init status, the container's exit or the cap
    local tag="$1" t0 i n0 n1 why
    docker start "$C" >/dev/null 2>"$RD/f/$tag.start.err" || { echo "docker start failed" > "$RD/f/harness"; return 1; }
    t0=$SECONDS
    for i in $(seq 1 60); do X true 2>/dev/null && break; sleep 0.25; done
    [ "$(X readlink /proc/1/ns/net 2>/dev/null)" != "$(readlink /proc/self/ns/net)" ] || { echo shared > "$RD/f/netns"; docker rm -f "$C" >/dev/null 2>&1; return 1; }
    X ip addr add 10.0.1.70/32 dev lo 2>/dev/null
    # tcp/80 closed in the netns: apt's plain-http connect() fails at once, so M2 needs no archive answer.
    # B2 boots the real template under the same rule and must end ready, so the mutation is what kills M2.
    # The add is not the proof: the route lookup for the archive's port 80 must be refused, on every boot.
    case "$row" in M2|B2)
      why=""
      if ! X ip rule add pref 1 ipproto tcp dport 80 prohibit 2>"$RD/f/$tag.rule.err"; then why="$(head -c 200 "$RD/f/$tag.rule.err")"
      elif X ip route get "$ARCHIVE_IP" ipproto tcp dport 80 > "$RD/f/$tag.rule.err" 2>&1 || ! grep -q 'Permission denied' "$RD/f/$tag.rule.err"; then
        why="the archive's port 80 still routes: $(head -c 200 "$RD/f/$tag.rule.err")"; fi
      [ -z "$why" ] || { echo "tcp/80 not closed: $why" > "$RD/f/harness"; docker rm -f "$C" >/dev/null 2>&1; return 1; } ;;
    esac
    # (#12867 C-a) C1: the release host's pin and every origin unroutable (a prohibit route each), so the fetch and
    # each dial fail at once and nothing on the runner's own network can answer for an origin.
    if [ "$row" = C1 ]; then
      local a; why=""
      for a in $C1_DEAD; do
        if ! X ip route add prohibit "$a/32" 2>"$RD/f/$tag.c1route.err"; then why="$a: $(head -c 200 "$RD/f/$tag.c1route.err")"; break; fi
        if X ip route get "$a" > "$RD/f/$tag.c1route.err" 2>&1 || ! grep -q 'Permission denied' "$RD/f/$tag.c1route.err"; then
          why="$a still routes: $(head -c 200 "$RD/f/$tag.c1route.err")"; break; fi
      done
      [ -z "$why" ] || { echo "C1 dead addresses not closed: $why" > "$RD/f/harness"; docker rm -f "$C" >/dev/null 2>&1; return 1; }
    fi
    n0="$(X sh -c 'cat /var/lib/brh/reboot.log 2>/dev/null | wc -l' 2>/dev/null)"
    while :; do
      if [ "$(docker inspect -f '{{.State.Running}}' "$C" 2>/dev/null)" != true ]; then echo exited > "$RD/f/$tag.end"; break; fi
      X cloud-init status --format json > "$RD/f/$tag.status.json" 2>/dev/null
      case "$(python3 "$PRED" status "$RD/f/$tag.status.json")" in done|error|disabled)
        # The reboot shim's poweroff SIGTERMs cloud-final and cloud-init then records `done` while
        # the container is still going down (measured under load): a terminal status does not count
        # while a reboot this boot requested is in flight; the container's exit ends the wait.
        n1="$(X sh -c 'cat /var/lib/brh/reboot.log 2>/dev/null | wc -l' 2>/dev/null)"
        if [ -n "$n1" ] && [ "$n1" -le "${n0:-0}" ]; then echo terminal > "$RD/f/$tag.end"; break; fi ;;
      esac
      if [ $((SECONDS - t0)) -ge "$BOOT_CAP_S" ]; then
        echo cap > "$RD/f/$tag.end"
        X sh -c 'for p in /proc/[0-9]*; do tr "\0" " " < "$p/cmdline" 2>/dev/null; echo; done | grep -a "apt-ge[t] "' > "$RD/f/$tag.cap-apt" 2>&1
        break
      fi
      sleep 2
    done
    echo $((SECONDS - t0)) > "$RD/f/$tag.elapsed"
  }
  if [ "${ROW_MODE[$row]}" = reboot ]; then
    boot_once boot1 || return 1
    if [ "$(cat "$RD/f/boot1.end")" = exited ]; then
      docker cp "$C:/var/log/cloud-init-output.log" "$RD/cloud-init-output.boot1.log" >/dev/null 2>&1
      # (#12867 PR B) The settle boot ended before ssh_listen: read from the stopped container (it shares the host's
      # boot_id, so `journalctl -b -1` cannot separate the boots): the marker absent and ssh.service masked.
      mkdir -p "$RD/settle"
      docker cp "$C:/var/lib/soleur" "$RD/settle/" >/dev/null 2>&1
      docker cp "$C:/etc/systemd/system/ssh.service" "$RD/settle/ssh.service" >/dev/null 2>&1
      printf 'marker=%s mask=%s settle=%s\n' "$([ -e "$RD/settle/soleur/ssh-armed" ] && echo present || echo absent)" \
        "$(readlink "$RD/settle/ssh.service" 2>/dev/null || echo none)" "$([ -e "$RD/settle/soleur/kernel-settle" ] && echo present || echo absent)" > "$RD/f/settle1.out"
      boot_once boot2 || return 1
    fi
    st=boot2; [ -f "$RD/f/boot2.end" ] || st=boot1
  else
    boot_once boot || return 1; st=boot
  fi
  cp "$RD/f/$st.status.json" "$RD/f/status.json" 2>/dev/null; cp "$RD/f/$st.end" "$RD/f/end"; cp "$RD/f/$st.elapsed" "$RD/f/elapsed"
  cp "$RD/out/capture.log" "$RD/capture-boot.log" 2>/dev/null
  docker cp "$C:/var/log/cloud-init-output.log" "$RD/cloud-init-output.log" >/dev/null 2>&1
  if [ "$(docker inspect -f '{{.State.Running}}' "$C" 2>/dev/null)" = true ]; then
    X journalctl -b --no-pager -o short-iso > "$RD/journal.txt" 2>&1
    X cloud-init status --long > "$RD/status-long.txt" 2>&1
    fact sources 'cat /etc/apt/sources.list.d/ubuntu.sources; echo "--- d"; ls -1A /etc/apt/sources.list.d; echo "--- l"; wc -c < /etc/apt/sources.list'
    fact pkgs 'dpkg-query -W -f="\${Package} \${Status}\n" curl nftables systemd-timesyncd'
    fact conf 'cmp /etc/nftables.conf /etc/soleur/bastion-nftables.conf'
    fact units 'for u in nftables.service bastion-egress.service bastion-egress.timer bastion-heartbeat.timer bastion-kernel-marker.timer bastion-jump-log.timer; do printf "%s %s %s\n" "$u" "$(systemctl is-active "$u")" "$(systemctl is-enabled "$u")"; done'
    fact ssh 'printf "service %s %s\nsocket %s\n" "$(systemctl is-enabled ssh.service)" "$(systemctl is-active ssh.service)" "$(systemctl is-enabled ssh.socket)"'
    # (#12867 PR B) What listens on :22, the armed marker, any soleur-jump process (pgrep rc 1 = none), sshd's
    # effective configuration for the jump account and for root, the account itself and the gate's ExecStartPre record.
    fact listen "ss -Htln 'sport = :22'"
    fact marker 'test -e /var/lib/soleur/ssh-armed'
    fact jumpps 'pgrep -u soleur-jump'
    fact sshdT '/usr/sbin/sshd -T'
    fact sshdJ "/usr/sbin/sshd -T -C user=soleur-jump,host=x,addr=$SSH_SOURCE_IP"
    fact sshdR "/usr/sbin/sshd -T -C user=root,host=x,addr=$SSH_SOURCE_IP"
    fact jumpuser 'getent passwd soleur-jump'
    fact gatepre 'systemctl show -p ExecStartPre ssh.service'
    fact slpid 'p=$(cat /var/lib/brh/sl-jump.pid) && printf "pid=%s " "$p" && if kill -0 "$p" 2>/dev/null; then echo alive; else echo gone; fi'
    fact users 'for u in '"${IMAGE_ASSUMED_USERS[*]}"' $(sed -n "s/.*meta skuid \([a-z_][a-z0-9_-]*\) .*/\1/p" /etc/nftables.conf 2>/dev/null | sort -u); do if getent passwd "$u" >/dev/null; then echo "$u ok"; else echo "$u MISSING"; fi; done'
    fact ruleset 'nft list ruleset'
    fact settle 'test -e /var/lib/soleur/kernel-settle'
    fact reboot 'cat /var/lib/brh/reboot.log'
    fact rules "ip route get $ARCHIVE_IP ipproto tcp dport 80"
  fi
  cp "$RD/hb/capture.log" "$RD/hb-boot.log" 2>/dev/null
  cp "$RD/logs/capture.log" "$RD/logs-boot.log" 2>/dev/null
  if [ "$row" = B1 ] && [ "$(cat "$RD/f/end")" = terminal ]; then
    # The timer's own beat: the explicit first beat happens once, so a later one is the timer's. Before
    # B1-P, whose nftables restart empties the set.
    local w
    for w in $(seq 1 "$HB_WAIT_S"); do
      pred beats "$RD/hb/capture.log" "$PFX.10" "$HB_PATH" 2 45 >/dev/null && break
      sleep 1
    done
    echo "${w}s" > "$RD/f/beat2.wait"; cp "$RD/hb/capture.log" "$RD/hb-second.log" 2>/dev/null
    # P7: the rendered private-ip stanza, run with the address present and after deleting it.
    if [ -s "$WORK/static/p7.sh" ]; then
      docker cp "$WORK/static/p7.sh" "$C:/var/lib/brh/p7.sh" >/dev/null 2>&1
      X timeout 5 sh /var/lib/brh/p7.sh >/dev/null 2>&1; echo "$?" > "$RD/f/p7.present.rc"
      X ip addr del 10.0.1.70/32 dev lo 2>/dev/null
      X timeout 5 sh /var/lib/brh/p7.sh >/dev/null 2>&1; echo "$?" > "$RD/f/p7.absent.rc"
      X ip addr add 10.0.1.70/32 dev lo 2>/dev/null
    fi
    # B1-E: one probe command for all six paths; OPEN = curl rc 0 and a stub line, CLOSED = rc 28. Root's
    # OPEN to the heartbeat stub is the beats themselves.
    fact set 'nft list set inet soleur_bastion soleur_egress_allow'
    fact setbeat 'nft list set inet soleur_bastion soleur_egress_beat'
    fact b1cfset 'nft list set inet soleur_bastion soleur_egress_cf_bootstrap'
    fact b1cfenv 'grep -c CF_BOOTSTRAP_HOST /etc/soleur/bastion-egress.env || true'
    # (#13414, CTO T7) The bytes real cloud-init wrote (every other check parses with PyYAML).
    fact scripts 'cd /usr/local/sbin && sha256sum bastion-*.sh | sort'
    probe root443 root "https://$INGEST/brh-probe/root443"
    probe apt443 _apt "https://$INGEST/brh-probe/apt443"
    probe nobody443 nobody "https://$INGEST/brh-probe/nobody443"
    probe root80 root "http://$INGEST:80/brh-probe/root80"
    probe decoy443 root "https://decoy.example/brh-probe/decoy443"
    probe apthb443 _apt "https://$HB_HOST/brh-probe/apthb443"
    # (#12867 PR B) ORD: is ssh.service ordered after the unit that runs bootcmd? A fact, not a verdict (F3 makes
    # safety independent of it); the unit is the first of the two names this cloud-init may use that is loaded.
    fact ord 'u=none; for c in cloud-init-network.service cloud-init.service; do [ "$(systemctl show -p LoadState --value "$c")" = loaded ] && { u=$c; break; }; done; a=$(systemctl show -p After --value ssh.service); if [ "$u" = none ] || [ -z "$a" ]; then w=unknown; else case " $a " in *" $u "*) w=yes ;; *) w=no ;; esac; fi; echo "ssh_after_bootcmd=$w unit=$u"'
    # JF: the jump forward end to end (the script's header says how).
    X mkdir -p /var/lib/brh/jf
    docker cp "$WORK/k/jf" "$C:/var/lib/brh/jf/k" >/dev/null 2>&1; X chmod 0600 /var/lib/brh/jf/k
    docker cp "$WORK/jf-tgt.py" "$C:/var/lib/brh/jf/tgt.py" >/dev/null 2>&1
    docker cp "$WORK/jf.sh" "$C:/var/lib/brh/jf/jf.sh" >/dev/null 2>&1
    X timeout 240 sh /var/lib/brh/jf/jf.sh "$SSH_SOURCE_IP" "$JF_TARGET" "$JF_DENIED" > "$RD/f/jf.out" 2>&1; echo "$?" > "$RD/f/jf.rc"
    # B1-P: a restart of nftables.service re-runs bastion-egress (PartOf=) and the set comes back.
    local inv0 inv1="" i got=0
    inv0="$(X systemctl show -p InvocationID --value bastion-egress.service 2>/dev/null)"
    X systemctl restart nftables.service > "$RD/f/restart.out" 2>&1
    for i in $(seq 1 10); do
      inv1="$(X systemctl show -p InvocationID --value bastion-egress.service 2>/dev/null)"
      if [ -n "$inv1" ] && [ "$inv1" != "$inv0" ] && grep -qF "$PFX.20" < <(X nft list set inet soleur_bastion soleur_egress_allow 2>/dev/null); then got=1; break; fi
      sleep 1
    done
    printf 'inv0=%s inv1=%s set_back=%s\n' "$inv0" "$inv1" "$got" > "$RD/f/partof.out"
    # (#12867 PR B) Requires=nftables.service restarts ssh.service with it, through the gate: it must come back.
    for i in $(seq 1 20); do
      [ "$(X systemctl is-active ssh.service 2>/dev/null)" = active ] && [ -n "$(X ss -Htln 'sport = :22' 2>/dev/null)" ] && break
      sleep 0.5
    done
    printf 'active=%s listen=[%s] gate=[%s]\n' "$(X systemctl is-active ssh.service 2>/dev/null)" "$(X ss -Htln 'sport = :22' 2>/dev/null | tr '\n' ' ')" \
      "$(X systemctl show -p ExecStartPre ssh.service 2>/dev/null | grep -o 'bastion-hostkey-proof.sh gate .*' | head -c 300)" > "$RD/f/sshback.out"
    X systemctl start bastion-egress-refresh.service > "$RD/f/refresh.out" 2>&1; echo "$?" > "$RD/f/refresh.rc"
  fi
  if [ "$row" = B2 ] && [ "$(cat "$RD/f/end")" = terminal ]; then
    # (#12867 PR B) RL, RB, RB-G, RB-M: successive restarts of this ONE ready host (plan Phase 3). Each step first
    # records the state it starts from, so one failure is not blamed on the next. A restart is `systemctl poweroff`
    # (the reboot shim's own path) and `docker start`: /run is a fresh tmpfs, /var/lib and /etc persist, cloud-init
    # runs bootcmd again and skips the per-instance runcmd. The heartbeat is started directly (its run counted by
    # InvocationID) and the stub lines it added are read; the timer's own runs see the same state.
    hbn() { wc -l < "$RD/hb/capture.log" 2>/dev/null || echo 0; }
    hbrun() { # <tag>: one heartbeat run; its InvocationID change, exit status and the stub lines added meanwhile
      local n0 i0 i1
      n0="$(hbn)"; i0="$(X systemctl show -p InvocationID --value bastion-heartbeat.service 2>/dev/null)"
      X timeout 45 systemctl start bastion-heartbeat.service > /dev/null 2>&1
      i1="$(X systemctl show -p InvocationID --value bastion-heartbeat.service 2>/dev/null)"
      printf 'ran=%s status=%s\n' "$([ -n "$i1" ] && [ "$i1" != "$i0" ] && echo yes || echo no)" \
        "$(X systemctl show -p ExecMainStatus --value bastion-heartbeat.service 2>/dev/null)" > "$RD/f/$1.hb"
      tail -n +"$((n0 + 1))" "$RD/hb/capture.log" > "$RD/f/$1.stub" 2>/dev/null
    }
    restart_once() { # <tag>: power off from inside, start again, wait for the boot to settle (bounded)
      local i st=unread
      X systemctl poweroff > /dev/null 2>&1 || :
      for i in $(seq 1 60); do [ "$(docker inspect -f '{{.State.Running}}' "$C" 2>/dev/null)" = true ] || break; sleep 1; done
      [ "$(docker inspect -f '{{.State.Running}}' "$C" 2>/dev/null)" != true ] || docker stop -t 5 "$C" > /dev/null 2>&1
      date +%s > "$RD/f/$1.t0"
      docker start "$C" > /dev/null 2> "$RD/f/$1.start.err" || { echo "start=failed" > "$RD/f/$1.sysrun"; return 1; }
      for i in $(seq 1 60); do X true 2>/dev/null && break; sleep 0.25; done
      X ip addr add 10.0.1.70/32 dev lo 2>/dev/null
      for i in $(seq 1 120); do
        st="$(X systemctl is-system-running 2>/dev/null)"
        case "$st" in running|degraded) break ;; esac
        sleep 1
      done
      echo "$st" > "$RD/f/$1.sysrun"
    }
    sshstate() { # <tag>: the unit, the listener, the marker, the verdict file and any soleur-jump process
      printf 'active=%s result=%s enabled=%s listen=[%s] marker=%s verdict=[%s] jump=[%s]\n' \
        "$(X systemctl is-active ssh.service 2>/dev/null)" "$(X systemctl show -p Result --value ssh.service 2>/dev/null)" \
        "$(X systemctl is-enabled ssh.service 2>/dev/null)" "$(X ss -Htln 'sport = :22' 2>/dev/null | tr '\n' ' ')" \
        "$(X test -e /var/lib/soleur/ssh-armed && echo present || echo absent)" "$(X cat /run/soleur/ssh-gate.verdict 2>/dev/null | head -c 40)" \
        "$(X pgrep -u soleur-jump 2>/dev/null | tr '\n' ' ')" > "$RD/f/$1.ssh"
    }
    X cp -p /etc/soleur/bastion-ssh-pin /var/lib/brh/pin.orig
    X cp -p /usr/local/sbin/bastion-egress.sh /var/lib/brh/egress.orig
    X cp -p /etc/nftables.conf /var/lib/brh/nft.orig
    # RL: a reload with a wrong pin is refused while sshd keeps serving; the heartbeat names the gate's word.
    sshstate rl-pre
    docker exec -i "$C" sh -c 'cat > /etc/soleur/bastion-ssh-pin' < "$WORK/k/other.pub"
    X systemctl reload ssh.service > "$RD/f/rl-reload.out" 2>&1; echo "$?" > "$RD/f/rl-reload.rc"
    sshstate rl-bad
    hbrun rl-bad
    X cp -p /var/lib/brh/pin.orig /etc/soleur/bastion-ssh-pin
    X systemctl reload ssh.service > "$RD/f/rl-restore.out" 2>&1; echo "$?" > "$RD/f/rl-restore.rc"
    sshstate rl-ok
    hbrun rl-ok
    # RB: a plain reboot with bastion-egress failing (F4): sshd comes back through the gate on the closed chain;
    # the heartbeat, uptime pinned at 100 s through its BASTION_HEARTBEAT_UPTIME seam, sees no stamp and sends nothing.
    X sh -c 'printf "#!/bin/sh\necho brh-rb-egress-fail >&2\nexit 1\n" > /usr/local/sbin/bastion-egress.sh'
    X sh -c 'mkdir -p /etc/systemd/system/bastion-heartbeat.service.d && printf "[Service]\nEnvironment=BASTION_HEARTBEAT_UPTIME=/etc/brh/uptime\n" > /etc/systemd/system/bastion-heartbeat.service.d/brh.conf && printf "100.00 1.00\n" > /etc/brh/uptime'
    printf 'pin=%s egress=%s\n' "$(X cmp -s /etc/soleur/bastion-ssh-pin /var/lib/brh/pin.orig && echo orig || echo changed)" \
      "$(X cmp -s /usr/local/sbin/bastion-egress.sh /var/lib/brh/egress.orig && echo orig || echo failing)" > "$RD/f/rb-pre.out"
    restart_once rb
    sshstate rb
    printf 'egress=%s stamp=%s chain=[%s]\n' "$(X systemctl show -p Result --value bastion-egress.service 2>/dev/null)" \
      "$(X test -e /run/bastion-egress.ok && echo present || echo absent)" \
      "$(X nft list chain inet soleur_bastion input 2>/dev/null | grep -c 'tcp dport 22 accept')" > "$RD/f/rb.out"
    X systemctl show -p ExecStartPre ssh.service > "$RD/f/rb.gate" 2>&1
    hbrun rb
    # RB-G: egress restored and the uptime seam removed, the pin wrong, then a reboot: the gate refuses and the unit
    # retries (D8: no start limit, RestartSec=10s); the verdict outranks the unit's state in the heartbeat. Then the
    # pin is restored with no manual start: the next retry passes the gate and sshd listens (recovery).
    X cp -p /var/lib/brh/egress.orig /usr/local/sbin/bastion-egress.sh
    X rm -f /etc/systemd/system/bastion-heartbeat.service.d/brh.conf
    docker exec -i "$C" sh -c 'cat > /etc/soleur/bastion-ssh-pin' < "$WORK/k/other.pub"
    printf 'egress=%s seam=%s\n' "$(X cmp -s /usr/local/sbin/bastion-egress.sh /var/lib/brh/egress.orig && echo orig || echo changed)" \
      "$(X test -e /etc/systemd/system/bastion-heartbeat.service.d/brh.conf && echo present || echo absent)" > "$RD/f/rbg-pre.out"
    restart_once rbg
    for i in $(seq 1 45); do
      X journalctl -u ssh.service --since "@$(cat "$RD/f/rbg.t0")" --no-pager -o cat > "$RD/f/rbg.journal" 2>&1
      [ "$(grep -c 'bastion-ssh-gate: refused: hostkey_mismatch' "$RD/f/rbg.journal")" -ge 2 ] && break
      sleep 1
    done
    sshstate rbg
    printf 'stamp=%s refused=%s limit=%s\n' "$(X test -e /run/bastion-egress.ok && echo present || echo absent)" \
      "$(grep -c 'bastion-ssh-gate: refused: hostkey_mismatch' "$RD/f/rbg.journal")" "$(grep -c 'Start request repeated too quickly' "$RD/f/rbg.journal")" > "$RD/f/rbg.out"
    hbrun rbg
    X cp -p /var/lib/brh/pin.orig /etc/soleur/bastion-ssh-pin
    for i in $(seq 1 30); do
      [ "$(X systemctl is-active ssh.service 2>/dev/null)" = active ] && [ -n "$(X ss -Htln 'sport = :22' 2>/dev/null)" ] && break
      sleep 1
    done
    sshstate rbgr
    # RB-M: pin restored, the closed baseline made unloadable, uptime pinned at 5000 s: nftables.service fails,
    # ssh.service (Requires=) never starts, and the heartbeat reports the missing stamp.
    X cp -p /var/lib/brh/pin.orig /etc/soleur/bastion-ssh-pin
    X sh -c 'printf "brh-rb-m: not an nft statement\n" >> /etc/nftables.conf'
    X sh -c 'printf "[Service]\nEnvironment=BASTION_HEARTBEAT_UPTIME=/etc/brh/uptime\n" > /etc/systemd/system/bastion-heartbeat.service.d/brh.conf && printf "5000.00 1.00\n" > /etc/brh/uptime'
    printf 'pin=%s nftcheck=%s\n' "$(X cmp -s /etc/soleur/bastion-ssh-pin /var/lib/brh/pin.orig && echo orig || echo changed)" \
      "$(X nft -c -f /etc/nftables.conf > /dev/null 2>&1 && echo loads || echo refused)" > "$RD/f/rbm-pre.out"
    restart_once rbm
    sshstate rbm
    printf 'nft=%s/%s ruleset=%s\n' "$(X systemctl is-active nftables.service 2>/dev/null)" "$(X systemctl show -p Result --value nftables.service 2>/dev/null)" \
      "$(X nft list tables 2>/dev/null | grep -c soleur_bastion)" > "$RD/f/rbm.out"
    hbrun rbm
  fi
  if [ "$row" = C1 ] && [ "$(cat "$RD/f/end")" = terminal ]; then
    # (#12867 C-a, CTO Q2; #14823) The unit's state; pre- and post-refresh soleur_egress_cf_bootstrap sets and
    # connector rows across an egress swap; live per-UID/port nftables isolation probes; the token file's owner,
    # mode and cloudflared's read (defer: true, after the users exist); a loopback self-dial as soleur-jump; then
    # the journal and stub captures, for the token-absence check.
    fact c1unit 'printf "%s %s\n" "$(systemctl is-active soleur-cloudflared.service)" "$(systemctl is-enabled soleur-cloudflared.service)"'
    fact c1setboot 'for s in soleur_egress_cf_bootstrap soleur_egress_allow soleur_egress_beat soleur_egress_logs; do echo "=== $s ==="; nft list set inet soleur_bastion "$s" 2>&1; done'
    X systemctl start bastion-egress-refresh.service > "$RD/f/c1swap.out" 2>&1; echo "$?" > "$RD/f/c1swap.rc"
    fact c1setrefresh 'nft list set inet soleur_bastion soleur_egress_cf_bootstrap'
    fact c1rules 'id -u cloudflared; nft -n list chain inet soleur_bastion output'
    probe cf443 cloudflared "https://api.cftunnel.com/brh-probe/cf443"
    probe cf80 cloudflared "http://api.cftunnel.com:80/brh-probe/cf80"
    probe cfingest cloudflared "https://$INGEST/brh-probe/cfingest"
    probe rootcf root "https://api.cftunnel.com/brh-probe/rootcf"
    probe aptcf _apt "https://api.cftunnel.com/brh-probe/aptcf"
    probe nobodycf nobody "https://api.cftunnel.com/brh-probe/nobodycf"
    fact c1tok 'stat -c "%U:%G %a" /etc/soleur/bastion-tunnel.env; setpriv --reuid=cloudflared --regid=cloudflared --clear-groups cat /etc/soleur/bastion-tunnel.env | grep -c "^TUNNEL_TOKEN=."'
    X mkdir -p /var/lib/brh/c1
    docker cp "$WORK/k/jf" "$C:/var/lib/brh/c1/k" >/dev/null 2>&1; X chmod 0600 /var/lib/brh/c1/k
    fact c1dial 'D=/var/lib/brh/c1; printf "10.0.1.70 %s\n" "$(cut -d" " -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)" > $D/kh
      timeout 20 ssh -F /dev/null -i $D/k -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$D/kh \
        -o HostKeyAlgorithms=ssh-ed25519 -o ConnectTimeout=5 -b 10.0.1.70 soleur-jump@10.0.1.70 true < /dev/null > $D/out 2>&1; echo "ssh_rc=$?"
      sleep 1; journalctl -b --no-pager -o cat | grep -c "Accepted publickey for soleur-jump from 10.0.1.70 "'
    X journalctl -b --no-pager -o short-iso > "$RD/journal-c1.txt" 2>&1
    cp "$RD/out/capture.log" "$RD/capture-c1.log" 2>/dev/null; cp "$RD/logs/capture.log" "$RD/logs-c1.log" 2>/dev/null
  fi
  if [ "$row" = F1-M ]; then fact emit "curl -sS -o /dev/null --connect-timeout 3 -m 5 https://$INGEST/brh-probe/f1m"; fi
  docker rm -f "$C" "$C-stub" "$C-decoy" "$C-hb" "$C-logs" "$C-cf" >/dev/null 2>&1
  docker network rm "$NET" >/dev/null 2>&1
  touch "$RD/f/done"
}
run_wave() { # <rows...>
  local r alive
  for r in "$@"; do
    selected "$r" || continue
    assert_fixture_dir "$WORK"
    mkdir -p "$WORK/rows/$r/f" "$WORK/rows/$r/seed" "$WORK/rows/$r/out" "$WORK/rows/$r/decoy" "$WORK/rows/$r/hb" "$WORK/rows/$r/logs" "$WORK/rows/$r/cf"
    if [ $((SECONDS - T_BUILD0)) -ge "$DEADLINE_S" ]; then echo "BRH_DEADLINE:$r (not started)" > "$WORK/rows/$r/f/deadline"; continue; fi
    alloc_net "$r" || die_verdict "BRH_SUBNET_BUSY:$r"
    ( gather "$r" ) > "$WORK/rows/$r/gather.log" 2>&1 &
    WPID[$r]=$!
  done
  while :; do
    alive=0
    for r in "$@"; do [ -n "${WPID[$r]:-}" ] && kill -0 "${WPID[$r]}" 2>/dev/null && alive=1; done
    [ "$alive" -eq 1 ] || break
    if [ $((SECONDS - T_BUILD0)) -ge "$DEADLINE_S" ]; then
      for r in "$@"; do
        if [ -n "${WPID[$r]:-}" ] && kill -0 "${WPID[$r]}" 2>/dev/null; then
          kill "${WPID[$r]}" 2>/dev/null; echo "BRH_DEADLINE:$r (killed at ${DEADLINE_S}s)" > "$WORK/rows/$r/f/deadline"
          docker rm -f "brh-$$-$r" "brh-$$-$r-stub" "brh-$$-$r-decoy" "brh-$$-$r-hb" "brh-$$-$r-logs" "brh-$$-$r-cf" >/dev/null 2>&1
        fi
      done
      break
    fi
    sleep 2
  done
  wait
  for r in "$@"; do
    unset 'WPID[$r]'
    if [ -f "$WORK/rows/$r/f/netns" ]; then printf 'BRH_NETNS_SHARED:%s\n' "$r" >&2; die_verdict "BRH_NETNS_SHARED:$r"; fi
  done
}
if [ -z "$SKIP_ALL" ] && [ "${#SELECTED[@]}" -gt 0 ]; then
  for w in "${WAVES[@]}"; do
    # shellcheck disable=SC2086  # a wave is a space-separated row list
    run_wave $w
    printf 'wave [%s] done at %ss\n' "$w" "$((SECONDS - T_BUILD0))"
  done
fi

# ── Row verdicts (serial, in registry order; helpers defined above the boots) ──────────────────
selftest_rk() {
  local o; o="$(cat "$RD/f/selftest.out" 2>/dev/null)"; local rc=1 p
  case "$HB_ROWS" in *" $ROW "*)   # the heartbeat stub too: 200 on its path, 400 on any other
    if ! grep -qx 'hbgood 200' <<<"$o" || ! grep -qx 'hbbad 400' <<<"$o"; then
      rk "stub self-test: 4xx on the four bad requests, 200 on the good one, each logged" 1 "heartbeat stub: $o"; return; fi ;;
  esac
  if grep -qxE 'wrongpath 4[0-9][0-9]' <<<"$o" && grep -qxE 'noauth 4[0-9][0-9]' <<<"$o" \
     && grep -qxE 'wrongkey 4[0-9][0-9]' <<<"$o" && grep -qxE 'get 4[0-9][0-9]' <<<"$o" \
     && grep -qx 'good 200' <<<"$o" && p="$(pred selftest "$RD/capture-boot.log" "$SRC")"; then rc=0; fi
  rk "stub self-test: 4xx on the four bad requests, 200 on the good one, each logged" "$rc" "$o ${p:-}"
}
first_beat_rk() { # the bastion's beats at the end of boot are GETs of exactly HB_PATH, and no warning was sent
  local out
  out="$(pred beats "$RD/hb-boot.log" "$SRC" "$HB_PATH" 1 0 && pred absent "$RD/capture-boot.log" "$SRC" "$HID" heartbeat_first_beat)"
  rk "the first beat reached the heartbeat stub: only GET $HB_PATH, no /fail, no heartbeat_first_beat warning" $? "$out"
}
# (#12867 PR B) gate_ok <ExecStartPre record>: the gate's entry exited 0 with a pid (it ran under this systemd).
gate_ok() { grep -E 'path=/usr/local/sbin/bastion-hostkey-proof\.sh ; argv\[\]=/usr/local/sbin/bastion-hostkey-proof\.sh gate ; .* pid=[1-9][0-9]* ; code=exited ; status=0 ' "$1" > /dev/null 2>&1; }
sshd_jump_ok() { # <sshd -T -C user=soleur-jump dump>
  local f="$1" l
  for l in 'allowtcpforwarding local' "permitopen $(printf '%s:22 ' "${JUMP_TARGETS[@]}" | sed 's/ $//')" 'permittty no' \
           'forcecommand /usr/sbin/nologin' 'authorizedkeysfile /etc/ssh/authorized_keys.d/soleur-jump' 'allowagentforwarding no' \
           'allowstreamlocalforwarding no' 'x11forwarding no' 'permittunnel no' 'gatewayports no'; do
    grep -qxF "$l" "$f" 2>/dev/null || return 1
  done
}
ssh_down_masked() { # the fatal's aftermath: marker gone, ssh.service masked and not active, nothing on :22
  # inactive or failed: a gate refusal leaves the unit failed when on_err masks it (CI, 2026-12-05); either is not active.
  grep -qxE 'service masked (inactive|failed)' "$RD/f/ssh.out" && ! grep -q ':22 ' "$RD/f/listen.out" && rc_is marker.rc 1
}
healthy_rk() { # the B1 check set, shared with B1-C (19 assertions)
  local out
  selftest_rk
  out="$(pred status_ok "$RD/f/status.json")"; rk "status done, errors []" $? "$out"
  out="$(pred trail --port 443 "$RD/capture-boot.log" "$SRC" "$HID" "${HEALTHY_TRAIL[@]}")"
  rk "trail runcmd_start, egress_load, cloud_init_complete, fresh_boot_ready in order; zero fatals; zero rejected; every event soleur-bastion/$HID on :443" $? "$out"
  out="$(pred datasource "$RD/f/status.json")"; rk "the datasource is NoCloud" $? "$out"
  out="$(pred sources_https "$RD/f/sources.out")"; rk "ubuntu.sources holds exactly the two https URIs and no other source file" $? "$out"
  rk "dpkg: curl, nftables and systemd-timesyncd installed" "$([ "$(grep -c ' install ok installed$' "$RD/f/pkgs.out" 2>/dev/null)" = 3 ]; echo $?)" "$(rf pkgs.out)"
  rk "/etc/nftables.conf equals /etc/soleur/bastion-nftables.conf" "$(grep -qx 0 < <(rf conf.rc); echo $?)" "$(rf conf.out)"
  first_beat_rk
  # (#13157) The first marker post crossed the loaded chain (the optional Logs row) and reached the stub.
  # (#12867 J-log) and the jump login log's first run posted its event=start the same way.
  out="$(pred kmpost "$RD/logs-boot.log" "$SRC" && pred absent "$RD/capture-boot.log" "$SRC" "$HID" kernel_marker_first_post && pred absent "$RD/capture-boot.log" "$SRC" "$HID" jump_log_first_post)"
  rk "the first marker post and the jump log's event=start reached the Logs stub: accepted POST / of one-key {message: a writer's grammar line}, no first-post warning" $? "$out"
  rk "nftables, bastion-egress, bastion-egress.timer, bastion-heartbeat.timer, bastion-kernel-marker.timer and bastion-jump-log.timer active and enabled" "$([ "$(grep -cE '^[^ ]+ active enabled$' "$RD/f/units.out" 2>/dev/null)" = 6 ]; echo $?)" "$(rf units.out)"
  # (#12867 PR B) sshd is up through its gate, configured for the jump account only.
  rk "ssh.socket masked; ssh.service enabled and active; a listener on :22; the armed marker present" \
    "$(grep -qx 'service enabled active' "$RD/f/ssh.out" && grep -qx 'socket masked' "$RD/f/ssh.out" && grep -q ':22 ' "$RD/f/listen.out" && rc_is marker.rc 0; echo $?)" \
    "$(rf ssh.out | tr '\n' ' ') listen=[$(rf listen.out)] marker=$(rf marker.rc)"
  rk "the gate ran as ssh.service's ExecStartPre this boot and exited 0" "$(gate_ok "$RD/f/gatepre.out"; echo $?)" "$(head -c 400 "$RD/f/gatepre.out" 2>/dev/null)"
  rk "sshd -T: permitrootlogin no and exactly one hostkey" \
    "$(grep -qx 'permitrootlogin no' "$RD/f/sshdT.out" && [ "$(grep -c '^hostkey ' "$RD/f/sshdT.out")" = 1 ]; echo $?)" "$(grep -E '^(permitrootlogin|hostkey) ' "$RD/f/sshdT.out" 2>/dev/null | tr '\n' ' ')"
  rk "sshd -T: ML-KEM-first hybrid-PQ KexAlgorithms with EC fallback (#13777)" \
    "$(grep -qxF 'kexalgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521' "$RD/f/sshdT.out"; echo $?)" "$(grep '^kexalgorithms ' "$RD/f/sshdT.out" 2>/dev/null)"
  rk "sshd -T -C user=soleur-jump: local forwarding to the rendered set only, no tty, nologin forced, its own key file; agent, streamlocal, X11, tunnel and gateway ports off" \
    "$(sshd_jump_ok "$RD/f/sshdJ.out"; echo $?)" "$(grep -E '^(allowtcpforwarding|permitopen|permittty|forcecommand|authorizedkeysfile|allowagentforwarding|allowstreamlocalforwarding|x11forwarding|permittunnel|gatewayports) ' "$RD/f/sshdJ.out" 2>/dev/null | tr '\n' ' ')"
  rk "sshd -T -C user=root: allowtcpforwarding no" "$(grep -qx 'allowtcpforwarding no' "$RD/f/sshdR.out"; echo $?)" "$(grep '^allowtcpforwarding' "$RD/f/sshdR.out" 2>/dev/null)"
  rk "the ready event's detail records both units' state at the first bootcmd (ssh_at_first_bootcmd=socket=<a>/<e> service=<a>/<e>)" \
    "$(python3 -c '
import json, re, sys
d = [((r.get("body") or {}).get("tags") or {}).get("detail", "") for r in map(json.loads, filter(str.strip, open(sys.argv[1])))
     if r.get("src") == sys.argv[2] and ((r.get("body") or {}).get("tags") or {}).get("stage") == "fresh_boot_ready"]
sys.exit(0 if len(d) == 1 and re.fullmatch(r"ssh_at_first_bootcmd=socket=[a-z-]+/[a-z-]+ service=[a-z-]+/[a-z-]+", d[0]) else 1)' "$RD/capture-boot.log" "$SRC" 2>/dev/null; echo $?)" \
    "$(grep -o '"stage": "fresh_boot_ready"[^}]*' "$RD/capture-boot.log" 2>/dev/null | head -c 300)"
  rk "soleur-jump is a system account (uid < 1000) with /usr/sbin/nologin" \
    "$(awk -F: '$1 == "soleur-jump" && $3 < 1000 && $7 == "/usr/sbin/nologin" {ok = 1} END {exit !ok}' "$RD/f/jumpuser.out"; echo $?)" "$(rf jumpuser.out)"
  rk "every user the rules or IMAGE_ASSUMED name resolves (getent), systemd-timesync included" \
    "$(grep -q 'systemd-timesync ok' "$RD/f/users.out" 2>/dev/null && ! grep -q MISSING "$RD/f/users.out"; echo $?)" "$(rf users.out)"
}
closed() { [ "$(rf "probe-$1.rc")" = 28 ] && ! pred probe "$2" "$SRC" "/brh-probe/$1" >/dev/null; }
assert_B1() {
  healthy_rk
  rk "P7: the rendered private-ip stanza exits 0 with 10.0.1.70 on lo" "$(rc_is p7.present.rc 0; echo $?)" "rc=$(rf p7.present.rc)"
  rk "P7: ... and 124 (still waiting) after ip addr del" "$(rc_is p7.absent.rc 124; echo $?)" "rc=$(rf p7.absent.rc)"
  rk "B1-E liveness: from a neighbour, the stub's :80 and the decoy's :443 answer" \
    "$(grep -qxE 'live80 [1-5][0-9][0-9]' "$RD/f/selftest.out" && grep -qxE 'livedecoy [1-5][0-9][0-9]' "$RD/f/selftest.out"; echo $?)" "$(rf selftest.out)"
  local out; out="$(pred beats "$RD/hb-second.log" "$SRC" "$HB_PATH" 2 45)"
  rk "the timer beats on its own: two GETs of $HB_PATH at least 45 s apart, no /fail" $? "$out waited=$(rf beat2.wait)"
  rk "B1-E: soleur_egress_allow holds archive, security and the Sentry stub; soleur_egress_beat alone holds the heartbeat stub" \
    "$(grep -qF "$ARCHIVE_IP" "$RD/f/set.out" && grep -qF "$SECURITY_IP" "$RD/f/set.out" && grep -qF "${SRC%.10}.20" "$RD/f/set.out" && ! grep -qF "${SRC%.10}.22" "$RD/f/set.out" && grep -qF "${SRC%.10}.22" "$RD/f/setbeat.out" && ! grep -qF "${SRC%.10}.20" "$RD/f/setbeat.out"; echo $?)" "$(rf set.out) $(rf setbeat.out)"
  rk "B1-E OPEN: root -> stub:443 (curl rc 0 and the stub logged it)" "$(rc_is probe-root443.rc 0 && pred probe "$RD/out/capture.log" "$SRC" /brh-probe/root443 >/dev/null; echo $?)" "rc=$(rf probe-root443.rc) $(rf probe-root443.err)"
  rk "B1-E OPEN: _apt -> stub:443 (curl rc 0 and the stub logged it)" "$(rc_is probe-apt443.rc 0 && pred probe "$RD/out/capture.log" "$SRC" /brh-probe/apt443 >/dev/null; echo $?)" "rc=$(rf probe-apt443.rc) $(rf probe-apt443.err)"
  rk "B1-E CLOSED: nobody -> stub:443 dropped (curl rc 28, nothing logged)" "$(closed nobody443 "$RD/out/capture.log"; echo $?)" "rc=$(rf probe-nobody443.rc) $(rf probe-nobody443.err)"
  rk "B1-E CLOSED: root -> stub:80 dropped (curl rc 28, nothing logged)" "$(closed root80 "$RD/out/capture.log"; echo $?)" "rc=$(rf probe-root80.rc) $(rf probe-root80.err)"
  rk "B1-E CLOSED: root -> decoy:443 dropped (curl rc 28, nothing logged)" "$(closed decoy443 "$RD/decoy/capture.log"; echo $?)" "rc=$(rf probe-decoy443.rc) $(rf probe-decoy443.err)"
  rk "B1-E CLOSED: _apt -> the heartbeat stub:443 dropped (curl rc 28, nothing logged)" "$(closed apthb443 "$RD/hb/capture.log"; echo $?)" "rc=$(rf probe-apthb443.rc) $(rf probe-apthb443.err)"
  rk "B1-P: an nftables.service restart re-runs bastion-egress (new InvocationID) and the set is back within 10 s" "$(grep -q 'set_back=1' "$RD/f/partof.out" 2>/dev/null; echo $?)" "$(rf partof.out) $(rf restart.out)"
  rk "B1-P: bastion-egress-refresh.service exits 0" "$(rc_is refresh.rc 0; echo $?)" "rc=$(rf refresh.rc) $(rf refresh.out)"
  rk "B1-P: ssh.service came back through its gate after the nftables restart (Requires=), listening" \
    "$(grep -q '^active=active listen=\[.*:22 ' "$RD/f/sshback.out" && grep -q 'code=exited ; status=0' "$RD/f/sshback.out"; echo $?)" "$(rf sshback.out)"
  # (#12867 PR B) ORD: a fact line, never a verdict.
  printf 'BRH_FACT %s\n' "$(rf ord.out | head -1)"
  jf() { grep "^$1 rc=" "$RD/f/jf.out" 2>/dev/null; }
  jfrc() { jf "$1" | sed -n 's/^[a-z]* rc=\([0-9]*\) .*/\1/p'; }
  jfd() { printf '%s' "$(jf "$1")"; }
  rk "JF: -W $JF_TARGET:22 from the rendered source reaches the target (its banner, rc 0, one target connection)" \
    "$([ "$(jfrc fwd)" = 0 ] && grep -q 'tgt=1 out=\[BRH-JF-TARGET\]' < <(jf fwd); echo $?)" "$(jfd fwd) $(head -c 300 "$RD/f/jf.out" 2>/dev/null)"
  rk "JF refused: -W to $JF_DENIED:22, outside the set (PermitOpen)" "$(grep -q 'tgt=1 out=\[\]' < <(jf denied) && [ "$(jfrc denied)" -ne 0 ]; echo $?)" "$(jfd denied)"
  rk "JF refused: -W to a permitted address on another port ($JF_TARGET:2222)" "$(grep -q 'tgt=1 out=\[\]' < <(jf port) && [ "$(jfrc port)" -ne 0 ]; echo $?)" "$(jfd port)"
  rk "JF refused: an exec request runs the forced nologin, never the command" "$(grep -q 'tgt=1 ' < <(jf exec) && ! grep -q BRH-EXEC < <(jf exec) && [ "$(jfrc exec)" -ne 0 ]; echo $?)" "$(jfd exec)"
  rk "JF refused: a shell request runs the forced nologin" "$(grep -q 'tgt=1 ' < <(jf shell) && [ "$(jfrc shell)" -ne 0 ]; echo $?)" "$(jfd shell)"
  rk "JF refused: -R (remote forward), and nothing listens on :2299" \
    "$(grep -q 'tgt=1 ' < <(jf remote) && [ "$(jfrc remote)" -ne 0 ] && [ "$(jfrc remote)" -ne 124 ] && grep -qx 'listen2299 \[\]' "$RD/f/jf.out"; echo $?)" "$(jfd remote) $(grep listen2299 "$RD/f/jf.out" 2>/dev/null)"
  rk "JF refused: -w (tunnel)" "$(grep -q 'tgt=1 ' < <(jf tun) && [ "$(jfrc tun)" -ne 0 ] && [ "$(jfrc tun)" -ne 124 ]; echo $?)" "$(jfd tun)"
  rk "JF refused: -W to a unix-socket path (a listening one)" "$(grep -q 'tgt=1 out=\[\]' < <(jf unix) && [ "$(jfrc unix)" -ne 0 ]; echo $?)" "$(jfd unix)"
  rk "JF refused: the jump key offered for user ubuntu (AllowUsers)" "$(grep -q 'tgt=1 out=\[\]' < <(jf user) && [ "$(jfrc user)" -eq 255 ]; echo $?)" "$(jfd user)"
  rk "JF: the targets saw exactly one connection, on $JF_TARGET:22" "$(grep -qx "tgtlog \[$JF_TARGET:22,\]" "$RD/f/jf.out"; echo $?)" "$(grep tgtlog "$RD/f/jf.out" 2>/dev/null) rc=$(rf jf.rc)"
  rk "JF KEX: default client negotiates hybrid PQ (mlkem768x25519-sha256) and authenticates with publickey (#13777)" \
    "$(grep -qE ' kex=mlkem768x25519-sha256 auth=[1-9]' < <(jf kexpq) && grep -q ' tgt=1 ' < <(jf kexpq); echo $?)" "$(jfd kexpq)"
  rk "JF KEX: classical-only client (-o KexAlgorithms=curve25519-sha256) negotiates curve25519-sha256 and authenticates with publickey (#13771)" \
    "$(grep -qE ' kex=curve25519-sha256 auth=[1-9]' < <(jf kexclassic) && grep -q ' tgt=1 ' < <(jf kexclassic); echo $?)" "$(jfd kexclassic)"
  local want_sums; want_sums="$(for f in "$EGRESS_SH" "$BEAT_SH" "$BKM_SH" "$BJL_SH" "$PROOF_SH"; do printf '%s  %s\n' "$(sha256sum < "$f" | cut -d' ' -f1)" "${f##*/}"; done | sort)"
  rk "the installed /usr/local/sbin/bastion-*.sh are exactly the five repo scripts, sha256-identical (no missing or extra script)" \
    "$(rc_is scripts.rc 0 && [ "$(rf scripts.out)" = "$want_sums" ]; echo $?)" "guest=[$(rf scripts.out)] repo=[$want_sums]"
  rk "B1 connector-OFF: soleur_egress_cf_bootstrap set is absent from kernel nftables" \
    "$(rc_is b1cfset.rc 1 && grep -q 'No such file or directory' "$RD/f/b1cfset.out" && ! grep -qF 'soleur_egress_cf_bootstrap' "$RD/f/ruleset.out"; echo $?)" "rc=$(rf b1cfset.rc) $(rf b1cfset.out)"
  rk "B1 connector-OFF: /etc/soleur/bastion-egress.env carries no CF_BOOTSTRAP_HOST" "$([ "$(rf b1cfenv.out)" = 0 ]; echo $?)" "count=$(rf b1cfenv.out)"
}
assert_B1-C() { healthy_rk; }
assert_B2() {
  local out
  selftest_rk
  rk "the first boot took the reboot branch: reboot.log has exactly one line and the container stopped" \
    "$([ "$(grep -c reboot "$RD/f/reboot.out" 2>/dev/null)" = 1 ] && rc_is boot1.end exited; echo $?)" "reboot.log=[$(rf reboot.out)] boot1=$(rf boot1.end)"
  out="$(pred status_ok "$RD/f/status.json")" && closed80
  rk "after docker start (boot two), status done, errors [], with tcp/80 closed as in M2" $? "$out route=[$(rf rules.out)] rc=$(rf rules.rc)"
  out="$(pred trail --port 443 "$RD/capture-boot.log" "$SRC" "$HID" "${REBOOT_TRAIL[@]}" count:runcmd_start=2 count:kernel_reboot=1)"
  rk "trail runcmd_start, kernel_reboot, runcmd_start, egress_load, cloud_init_complete, fresh_boot_ready; exactly 2 runcmd_start, 1 kernel_reboot; zero fatals" $? "$out"
  rk "/var/lib/soleur/kernel-settle exists" "$(rc_is settle.rc 0; echo $?)" "rc=$(rf settle.rc)"
  first_beat_rk
  rk "the second boot ran on the settled kernel: boot one's cloud-init-output was copied and boot two ended terminal with no new reboot.log line" "$([ -s "$RD/cloud-init-output.boot1.log" ] && rc_is boot2.end terminal; echo $?)" "boot2=$(rf boot2.end)"
  # (#12867 PR B) The settle boot never armed sshd; the settled one did.
  rk "the settle boot ended with the kernel-settle marker written, no armed marker and ssh.service masked" \
    "$(grep -qx 'marker=absent mask=/dev/null settle=present' "$RD/f/settle1.out"; echo $?)" "$(rf settle1.out)"
  rk "after the settled boot: ssh.service active, a listener on :22, the armed marker present" \
    "$(grep -qx 'service enabled active' "$RD/f/ssh.out" && grep -q ':22 ' "$RD/f/listen.out" && rc_is marker.rc 0; echo $?)" "$(rf ssh.out | tr '\n' ' ') listen=[$(rf listen.out)]"
  # stubl <tag> <want>: every stub line the run added is <want> (GET, or POST /fail with that body), and there is one.
  stubl() { python3 -c '
import json, sys
recs = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
mine = [r for r in recs if r.get("src") == sys.argv[2]]
want = sys.argv[3]
def ok(r):
    if want == "GET": return r.get("method") == "GET" and not r.get("path", "").endswith("/fail")
    return r.get("method") == "POST" and r.get("path", "").endswith("/fail") and r.get("body") == want and r.get("code") == 200
sys.exit(0 if mine and all(ok(r) for r in mine) else 1)' "$RD/f/$1.stub" "$SRC" "$2" 2>/dev/null; }
  stubn() { python3 -c 'import json,sys; print(len([1 for l in open(sys.argv[1]) if l.strip() and json.loads(l).get("src") == sys.argv[2]]))' "$RD/f/$1.stub" "$SRC" 2>/dev/null || echo unread; }
  rk "RL: a reload with a wrong pin is refused (rc != 0) while sshd stays active and listening; the verdict file reads hostkey_mismatch" \
    "$(grep -q '^active=active .* listen=\[.*:22 .*verdict=\[\]' "$RD/f/rl-pre.ssh" && ! rc_is rl-reload.rc 0 && grep -q '^active=active .* listen=\[.*:22 .*verdict=\[hostkey_mismatch\]' "$RD/f/rl-bad.ssh"; echo $?)" \
    "pre=$(rf rl-pre.ssh) reload=$(rf rl-reload.rc) bad=$(rf rl-bad.ssh)"
  rk "RL: the heartbeat sends /fail reason=ssh_gate_hostkey_mismatch (from its sandbox)" \
    "$(grep -q '^ran=yes status=0' "$RD/f/rl-bad.hb" && stubl rl-bad 'reason=ssh_gate_hostkey_mismatch'; echo $?)" "$(rf rl-bad.hb) $(head -c 300 "$RD/f/rl-bad.stub" 2>/dev/null)"
  rk "RL: the pin restored, a reload succeeds and removes the verdict file; sshd still listening" \
    "$(rc_is rl-restore.rc 0 && grep -q '^active=active .* listen=\[.*:22 .*verdict=\[\]' "$RD/f/rl-ok.ssh"; echo $?)" "restore=$(rf rl-restore.rc) $(rf rl-restore.out) ok=$(rf rl-ok.ssh)"
  rk "RL: the next heartbeat is a clean GET" "$(grep -q '^ran=yes status=0' "$RD/f/rl-ok.hb" && stubl rl-ok GET; echo $?)" "$(rf rl-ok.hb) $(head -c 300 "$RD/f/rl-ok.stub" 2>/dev/null)"
  rk "RB: the restart began from the original pin with bastion-egress made to fail, and egress did fail this boot (no stamp)" \
    "$(grep -qx 'pin=orig egress=failing' "$RD/f/rb-pre.out" && grep -q '^egress=exit-code stamp=absent ' "$RD/f/rb.out"; echo $?)" "pre=$(rf rb-pre.out) $(rf rb.out) sysrun=$(rf rb.sysrun)"
  rk "RB: sshd listens again on the closed chain (its connector row loaded); the marker persisted; bootcmd left ssh.service enabled" \
    "$(grep -q '^active=active .* enabled=enabled listen=\[.*:22 .* marker=present ' "$RD/f/rb.ssh" && grep -q ' chain=\[1\]$' "$RD/f/rb.out"; echo $?)" "$(rf rb.ssh) $(rf rb.out)"
  rk "RB: the gate ran as ExecStartPre this boot and exited 0" "$(gate_ok "$RD/f/rb.gate"; echo $?)" "$(head -c 400 "$RD/f/rb.gate" 2>/dev/null)"
  rk "RB: the heartbeat (uptime pinned at 100 s) ran, exited 106 (no stamp yet) and sent nothing" \
    "$(grep -qx 'ran=yes status=106' "$RD/f/rb.hb" && [ "$(stubn rb)" = 0 ]; echo $?)" "$(rf rb.hb) stub=$(stubn rb)"
  rk "RB-G: began from the restored egress script without the uptime seam; the gate refused at least twice, systemd kept retrying (no start-limit line; StartLimitIntervalSec=0 itself is held by the static DROPIN_TEXT pin, since RestartSec=10s never reaches the default limit), the unit is activating (auto-restart), nothing listens and the verdict reads hostkey_mismatch" \
    "$(grep -qx 'egress=orig seam=absent' "$RD/f/rbg-pre.out" && grep -q '^active=activating .* listen=\[\] .*verdict=\[hostkey_mismatch\]' "$RD/f/rbg.ssh" \
       && grep -Eq '^stamp=[a-z]+ refused=([2-9]|[1-9][0-9]+) limit=0$' "$RD/f/rbg.out"; echo $?)" \
    "pre=$(rf rbg-pre.out) $(rf rbg.ssh) $(rf rbg.out) sysrun=$(rf rbg.sysrun)"
  rk "RB-G recovery: the pin restored, no manual start: a retry passed the gate, sshd listens on :22 and the verdict file is gone" \
    "$(grep -q '^active=active .* listen=\[.*:22 .*\] marker=present verdict=\[\] ' "$RD/f/rbgr.ssh"; echo $?)" "$(rf rbgr.ssh)"
  rk "RB-G: with a fresh stamp, the heartbeat sends /fail reason=ssh_gate_hostkey_mismatch, never ssh_down_*" \
    "$(grep -q '^stamp=present ' "$RD/f/rbg.out" && grep -q '^ran=yes status=0' "$RD/f/rbg.hb" && stubl rbg 'reason=ssh_gate_hostkey_mismatch'; echo $?)" "$(rf rbg.hb) $(head -c 300 "$RD/f/rbg.stub" 2>/dev/null)"
  rk "RB-M: began from the original pin with a baseline nft refuses, and nftables.service failed this boot (no soleur_bastion table)" \
    "$(grep -qx 'pin=orig nftcheck=refused' "$RD/f/rbm-pre.out" && grep -qx 'nft=failed/exit-code ruleset=0' "$RD/f/rbm.out"; echo $?)" "pre=$(rf rbm-pre.out) $(rf rbm.out) sysrun=$(rf rbm.sysrun)"
  rk "RB-M: ssh.service is not active (Requires=), nothing listens on :22 and no soleur-jump process remains" \
    "$(grep -q '^active=inactive .* listen=\[\] .* jump=\[\]$' "$RD/f/rbm.ssh"; echo $?)" "$(rf rbm.ssh)"
  rk "RB-M: the heartbeat (uptime pinned at 5000 s) sends /fail reason=egress_refresh_stale age_s=unknown and no beat" \
    "$(grep -q '^ran=yes status=0' "$RD/f/rbm.hb" && stubl rbm 'reason=egress_refresh_stale age_s=unknown'; echo $?)" "$(rf rbm.hb) $(head -c 300 "$RD/f/rbm.stub" 2>/dev/null)"
}
assert_M1() {
  local out
  selftest_rk
  out="$(pred fatal "$RD/capture-boot.log" "$SRC" "$HID" apt_install)"; rk "fatal fresh_boot_not_ready_apt_install" $? "$out"
  rk "cloud-init-output.log carries the dpkg conffile prompt" "$(grep -q 'conffile prompt' "$RD/cloud-init-output.log" 2>/dev/null; echo $?)"
  out="$(pred absent "$RD/capture-boot.log" "$SRC" "$HID" egress_load)"; rk "no egress_load event" $? "$out"
}
assert_M2() {
  local out
  selftest_rk
  out="$(pred sources_http "$RD/f/sources.out")"; rk "cc_apt_configure rewrote ubuntu.sources to http://" $? "$out"
  # The EACCES line, the port still closed at the end, and no :80 answer in the log (an error names its IP,
  # a fetch prints Get: or Hit: with the http URI).
  rk "apt's own error names the closed plain-http port (archive.ubuntu.com:80, EACCES); no :80 answer in the log" \
    "$(eacces80 "$RD/cloud-init-output.log" && closed80 && ! grep -qE '\[IP: [0-9a-f.:]+ 80\]|^(Get|Hit):[0-9]+ http://' "$RD/cloud-init-output.log"; echo $?)" \
    "$(grep -m2 -E 'Cannot initiate|\[IP: ' "$RD/cloud-init-output.log" 2>/dev/null | tr '\n' ' ') route=[$(rf rules.out)] rc=$(rf rules.rc)"
  # Only apt_update: with tcp/80 refused and the image's lists empty, `apt-get update` exits 100 (measured).
  out="$(pred fatal "$RD/capture-boot.log" "$SRC" "$HID" apt_update)"; rk "a fatal at apt_update" $? "$out"
  out="$(pred absent "$RD/capture-boot.log" "$SRC" "$HID" "$ST_READY")"; rk "no fresh_boot_ready" $? "$out"
}
assert_F1() {
  local out
  selftest_rk
  out="$(pred fatal "$RD/capture-boot.log" "$SRC" "$HID" egress_load 'lookup failed for nx-ingest.invalid')"
  rk "fatal fresh_boot_not_ready_egress_load reached the stub (the flush ran); its detail names 'lookup failed for nx-ingest.invalid'" $? "$out"
  rk "the ruleset is empty after the fatal (on_err flushed it)" "$(rc_is ruleset.rc 0 && ! grep -q '^table' "$RD/f/ruleset.out"; echo $?)" "$(head -c 300 "$RD/f/ruleset.out" 2>/dev/null)"
  rk "after the fatal: ssh.service masked and not active, nothing listening on :22, no armed marker (#12867 PR B)" "$(ssh_down_masked; echo $?)" \
    "$(rf ssh.out | tr '\n' ' ') listen=[$(rf listen.out)] marker=$(rf marker.rc)"
}
assert_F1-M() {
  local out
  selftest_rk
  rk "status error" "$([ "$(pred status "$RD/f/status.json")" = error ]; echo $?)" "status=$(pred status "$RD/f/status.json")"
  out="$(pred nofatal_last "$RD/capture-boot.log" "$SRC" "$HID" egress_load)"; rk "no fatal reached the stub; the capture ends at egress_load" $? "$out"
  rk "the baseline's drop chain is still loaded and holds no stub address" \
    "$(grep -q 'chain output' "$RD/f/ruleset.out" 2>/dev/null && grep -q 'policy drop' "$RD/f/ruleset.out" && ! grep -qF "${SRC%.10}.20" "$RD/f/ruleset.out"; echo $?)" "$(head -c 300 "$RD/f/ruleset.out" 2>/dev/null)"
  rk "the emit path is blocked: root curl to the ingest host is dropped (rc 28)" "$(rc_is emit.rc 28; echo $?)" "rc=$(rf emit.rc) $(rf emit.out)"
}
assert_FA() {
  local out
  selftest_rk
  out="$(pred fatal "$RD/capture-boot.log" "$SRC" "$HID" egress_load 'User does not exist')"
  rk "fatal fresh_boot_not_ready_egress_load; its detail carries nft's 'User does not exist'" $? "$out"
}
assert_HB404() {
  local out
  selftest_rk
  out="$(pred status_ok "$RD/f/status.json")"; rk "status done, errors []: a refused first beat is not fatal" $? "$out"
  out="$(pred trail --port 443 "$RD/capture-boot.log" "$SRC" "$HID" "${HEALTHY_TRAIL[@]}")"
  rk "the healthy trail is unchanged and still ends at fresh_boot_ready" $? "$out"
  out="$(pred firstbeat "$RD/capture-boot.log" "$SRC" "$HID" ExecMainStatus=104)"
  rk "exactly one heartbeat_first_beat warning, naming 104" $? "$out"
  out="$(pred beats "$RD/hb-boot.log" "$SRC" "$HB_PATH_404" 1 0)"
  rk "the refused request was a GET of $HB_PATH_404" $? "$out"
}
assert_HK() { # (#12867 PR B) the first-boot wiring: runcmd ssh_hostkey -> on_err -> Sentry stage
  local out
  selftest_rk
  out="$(pred fatal "$RD/capture-boot.log" "$SRC" "$HID" ssh_hostkey hostkey_mismatch)"
  rk "fatal fresh_boot_not_ready_ssh_hostkey, detail hostkey_mismatch" $? "$out"
  out="$(pred absent "$RD/capture-boot.log" "$SRC" "$HID" ssh_hostkey)"; rk "no ssh_hostkey breadcrumb (the proof failed)" $? "$out"
  rk "status error; ssh.service masked and not active, nothing listening on :22, no armed marker" \
    "$([ "$(pred status "$RD/f/status.json")" = error ] && ssh_down_masked; echo $?)" "status=$(pred status "$RD/f/status.json") $(rf ssh.out | tr '\n' ' ') listen=[$(rf listen.out)] marker=$(rf marker.rc)"
}
assert_SL() { # a fatal after the listener exists
  local out
  selftest_rk
  out="$(pred fatal "$RD/capture-boot.log" "$SRC" "$HID" ssh_listen 'result=success')"
  rk "fatal fresh_boot_not_ready_ssh_listen after the positive check; detail carries the unit's Result" $? "$out"
  out="$(pred before_fatal "$RD/capture-boot.log" "$SRC" "$HID" runcmd_start egress_load ssh_hostkey)"
  rk "the trail passed ssh_hostkey first" $? "$out"
  rk "after on_err: marker gone, ssh.service masked and not active, nothing listening on :22" "$(ssh_down_masked; echo $?)" \
    "$(rf ssh.out | tr '\n' ' ') listen=[$(rf listen.out)] marker=$(rf marker.rc)"
  rk "the soleur-jump process started before the fatal was killed, and none remains" \
    "$(grep -qx 'pid=[1-9][0-9]* gone' "$RD/f/slpid.out" && rc_is jumpps.rc 1; echo $?)" "$(rf slpid.out) jumpps=$(rf jumpps.rc) $(rf jumpps.out)"
}
assert_SL-G() { # the gate refuses at ssh_listen: the detail names its verdict word
  local out
  selftest_rk
  out="$(pred fatal "$RD/capture-boot.log" "$SRC" "$HID" ssh_listen 'verdict=chain_not_closed')"
  rk "fatal fresh_boot_not_ready_ssh_listen; detail names the gate's verdict chain_not_closed" $? "$out"
  out="$(pred before_fatal "$RD/capture-boot.log" "$SRC" "$HID" runcmd_start egress_load ssh_hostkey)"
  rk "the proof passed (ssh_hostkey breadcrumb) before the gate refused" $? "$out"
  rk "after on_err: marker gone, ssh.service masked and not active, nothing listening on :22" "$(ssh_down_masked; echo $?)" \
    "$(rf ssh.out | tr '\n' ' ') listen=[$(rf listen.out)] marker=$(rf marker.rc)"
}
assert_C1() { # (#12867 C-a, CTO Q2) the connector-on render, degraded: no release, no origin; the host still ready
  local out f tf=()
  selftest_rk
  out="$(pred trail --port 443 "$RD/capture-boot.log" "$SRC" "$HID" runcmd_start tunnel_connector_install egress_load ssh_hostkey \
           tunnel_connector_probe ssh_listen "$ST_COMPLETE" "$ST_READY" "count:$ST_READY=1" \
         && pred warning "$RD/capture-boot.log" "$SRC" "$HID" tunnel_connector_install why=fetch \
         && pred warning_is "$RD/capture-boot.log" "$SRC" "$HID" tunnel_connector_probe "$C1_PROBE_WANT" \
         && pred absent "$RD/capture-boot.log" "$SRC" "$HID" tunnel_connector_start tunnel_connector tunnel_origin_probe tunnel_connector_degraded)"
  rk "stages: tunnel_connector_install warning (why=fetch), egress_load, tunnel_connector_probe warning (its detail exactly why=unreachable and every origins-lock line in order; STAGE=tunnel_origin_probe), fresh_boot_ready once, no pass record, start or id event" $? "$out"
  rk "soleur-cloudflared.service inactive and not enabled" "$(grep -qx 'inactive disabled' "$RD/f/c1unit.out"; echo $?)" "$(rf c1unit.out)"
  out="$(python3 - "$RD/f/c1rules.out" "$ORIGIN_ELEMS" <<'PY' 2>&1
import re, sys
L = open(sys.argv[1]).read().splitlines()
uid = L[0].strip() if L else "?"
who = re.compile(r"meta skuid (cloudflared|\"cloudflared\"|%s) " % re.escape(uid))
mine = [l.strip() for l in L[1:] if who.search(l)]
want = sys.argv[2].split(", ")
tcp = [l for l in mine if "tcp dport 7844 accept" in l]
udp = [l for l in mine if "udp dport 7844 accept" in l]
org = [l for l in mine if "ip daddr . tcp dport {" in l and all(e in l for e in want)]
cfb = [l for l in mine if "ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept" in l]
if (len(tcp), len(udp), len(org), len(cfb), len(mine)) != (1, 1, 1, 1, 4):
    sys.exit("cloudflared rows: tcp7844=%d udp7844=%d origins=%d cfboot=%d all=%d: %s" % (len(tcp), len(udp), len(org), len(cfb), len(mine), mine))
print("4 cloudflared rows")
PY
)"; f=$?
  rk "after an egress swap (bastion-egress-refresh, rc 0) the skuid cloudflared rows remain: tcp/udp 7844, origin set, and cf-bootstrap tcp/443" \
    "$([ "$f" -eq 0 ] && rc_is c1swap.rc 0; echo $?)" "swap rc=$(rf c1swap.rc) $out"
  rk "C1 cf-bootstrap liveness: from a neighbour, api.cftunnel.com :80 and :443 answer" \
    "$(grep -qxE 'livecf80 [1-5][0-9][0-9]' "$RD/f/selftest.out" && grep -qxE 'livecf443 [1-5][0-9][0-9]' "$RD/f/selftest.out"; echo $?)" "$(rf selftest.out)"
  local cf_ip="${SRC%.10}.24"
  out="$(python3 - "$RD/f/c1setboot.out" "$RD/f/c1setrefresh.out" "$cf_ip" "$RD/f/c1setboot.rc" "$RD/f/c1setrefresh.rc" <<'PY' 2>&1
import re, sys
boot, ref, ip = open(sys.argv[1]).read(), open(sys.argv[2]).read(), sys.argv[3]
b_rc, r_rc = open(sys.argv[4]).read().strip(), open(sys.argv[5]).read().strip()
if b_rc != "0" or r_rc != "0": sys.exit("nft list set failed: boot_rc=%s refresh_rc=%s" % (b_rc, r_rc))
ip_re = re.compile(r"(?<![0-9.])" + re.escape(ip) + r"(?![0-9.])")
secs = {}
cur = None
for l in boot.splitlines():
    if l.startswith("=== ") and l.endswith(" ==="):
        cur = l[4:-4]; secs[cur] = []
    elif cur is not None:
        secs[cur].append(l)
cf_b = "\n".join(secs.get("soleur_egress_cf_bootstrap", []))
if not ip_re.search(cf_b): sys.exit("pre-refresh cf_bootstrap lacks %s: %s" % (ip, cf_b))
for other in ("soleur_egress_allow", "soleur_egress_beat", "soleur_egress_logs"):
    body = "\n".join(secs.get(other, []))
    if "elements = {" not in body: sys.exit("%s missing populated elements block: %s" % (other, body))
    if ip_re.search(body): sys.exit("cross-contamination: %s appears in %s" % (ip, other))
if not ip_re.search(ref): sys.exit("post-refresh cf_bootstrap lacks %s: %s" % (ip, ref))
print("pre+post refresh cf_bootstrap holds %s cleanly" % ip)
PY
)"
  rk "C1 cf-bootstrap set holds $cf_ip pre- and post-refresh with zero cross-contamination into allow/beat/logs" $? "$out"
  rk "C1 OPEN: cloudflared -> https://api.cftunnel.com/ (curl rc 0 and stub logged it)" \
    "$(rc_is probe-cf443.rc 0 && pred probe "$RD/cf/capture.log" "$SRC" /brh-probe/cf443 >/dev/null; echo $?)" "rc=$(rf probe-cf443.rc) $(rf probe-cf443.err)"
  rk "C1 CLOSED: cloudflared -> http://api.cftunnel.com:80/ dropped (curl rc 28, nothing logged)" "$(closed cf80 "$RD/cf/capture.log"; echo $?)" "rc=$(rf probe-cf80.rc) $(rf probe-cf80.err)"
  rk "C1 CLOSED: cloudflared -> https://$INGEST/ dropped (curl rc 28, nothing logged)" "$(closed cfingest "$RD/out/capture.log"; echo $?)" "rc=$(rf probe-cfingest.rc) $(rf probe-cfingest.err)"
  rk "C1 CLOSED: root -> https://api.cftunnel.com/ dropped (curl rc 28, nothing logged)" "$(closed rootcf "$RD/cf/capture.log"; echo $?)" "rc=$(rf probe-rootcf.rc) $(rf probe-rootcf.err)"
  rk "C1 CLOSED: _apt -> https://api.cftunnel.com/ dropped (curl rc 28, nothing logged)" "$(closed aptcf "$RD/cf/capture.log"; echo $?)" "rc=$(rf probe-aptcf.rc) $(rf probe-aptcf.err)"
  rk "C1 CLOSED: nobody -> https://api.cftunnel.com/ dropped (curl rc 28, nothing logged)" "$(closed nobodycf "$RD/cf/capture.log"; echo $?)" "rc=$(rf probe-nobodycf.rc) $(rf probe-nobodycf.err)"
  rk "the token env file is root:cloudflared 0640 and cloudflared reads it (setpriv)" \
    "$([ "$(sed -n 1p "$RD/f/c1tok.out" 2>/dev/null)" = 'root:cloudflared 640' ] && [ "$(sed -n 2p "$RD/f/c1tok.out" 2>/dev/null)" = 1 ]; echo $?)" "$(rf c1tok.out | tr '\n' ' ')"
  for f in capture-c1.log logs-c1.log cf/capture.log journal-c1.txt cloud-init-output.log; do
    [ -s "$RD/$f" ] || tf+=("$f missing")
    ! grep -qF "$CONN_TOKEN" "$RD/$f" 2>/dev/null || tf+=("$f carries the token")
  done
  rk "the stub token is in no Sentry stub body, Logs stub body, journal line or cloud-init output" "$([ "${#tf[@]}" -eq 0 ]; echo $?)" "${tf[*]:-}"
  rk "a loopback self-dial as soleur-jump to 10.0.1.70:22 with the harness key is accepted (the second from=)" \
    "$([ "$(tail -1 "$RD/f/c1dial.out" 2>/dev/null)" -ge 1 ] 2>/dev/null; echo $?)" "$(rf c1dial.out | tr '\n' ' ')"
}
for ROW in "${ROWS[@]}"; do
  selected "$ROW" || continue
  RD="$WORK/rows/$ROW"; SRC="198.18.${ROW_K[$ROW]:-0}.10"; HID="i-brh-$ROW"
  if [ -n "$SKIP_ALL" ]; then
    cases=$((cases + ROW_CASES[$ROW])); SKIPPED_ASSERTIONS=$((SKIPPED_ASSERTIONS + ROW_CASES[$ROW])); SKIPPED_ROWS+=("$ROW"); ROWS_SKIPPED_UNBOOTED=$((ROWS_SKIPPED_UNBOOTED + 1))
    printf 'SKIP (loud): %s %s\n' "$ROW" "$SKIP_ALL"; continue
  fi
  [ -s "$RD/cloud-init-output.log" ] && ROWS_BOOTED=$((ROWS_BOOTED + 1))
  "assert_$ROW"
  flush_row
done

# ── Verdict (ADR-193 floor and identity, ADR-188 skip accounting, CTO Q7/Q17/Q28) ───────────────
if is_ci; then
  _b1s=0; for r in "${SKIPPED_ROWS[@]}"; do [ "$r" = B1 ] && _b1s=1; done
  if [ "${#SKIPPED_ROWS[@]}" -gt 2 ] || [ "$_b1s" -eq 1 ]; then
    printf 'BRH_SKIP_CEILING: %d row(s) skipped (%s) under CI; the ceiling is 2 and B1 may never skip\n' "${#SKIPPED_ROWS[@]}" "${SKIPPED_ROWS[*]}" >&2
    die_verdict BRH_SKIP_CEILING
  fi
fi
if [ $((ROWS_BOOTED + ROWS_SKIPPED_UNBOOTED)) -ne "${#SELECTED[@]}" ]; then
  die_verdict "rows booted $ROWS_BOOTED + skipped unbooted $ROWS_SKIPPED_UNBOOTED != rows selected ${#SELECTED[@]}"
fi
if [ -n "$PARTIAL" ]; then
  BRH_PARTIAL_MIN=$STATIC_CASES; for r in "${SELECTED[@]}"; do BRH_PARTIAL_MIN=$((BRH_PARTIAL_MIN + ROW_CASES[$r])); done
fi
# 122 static assertions + 143 row assertions (B1 48, B2 23, M1 4, M2 5, F1 4, F1-M 5, FA 2, B1-C 19, HB404 5, HK 4,
# SL 5, SL-G 4, C1 15; #12867 C-a added C1's render row and its 7 row assertions, CTO Q2; #12867 PR B added 9 static and 53 row assertions (RB-G recovery in its review round); #13771 added 4 row assertions (B1 +3, B1-C +1); #13918 added 5 static, the warning_is self-tests; #14823 added B1 +2 and C1 +8 for soleur_egress_cf_bootstrap); a subset run (PARTIAL only) floors at
# BRH_PARTIAL_MIN, folded into the condition so the literal stays adjacent.
MIN_CASES=265
if [ $(( ${passes:-0} + ${fails:-0} + ${SKIPPED_ASSERTIONS:-0} )) -lt "${BRH_PARTIAL_MIN:-$MIN_CASES}" ]; then
  VERDICT_REASON="floor: too few assertions ran"
  printf 'bastion-runcmd-rehearsal: FAIL (only %d assertions ran or were skipped; floor %d)\n' "$(( ${passes:-0} + ${fails:-0} + ${SKIPPED_ASSERTIONS:-0} ))" "${BRH_PARTIAL_MIN:-$MIN_CASES}" >&2; exit 1
fi
if [ $((passes + fails + SKIPPED_ASSERTIONS)) -ne "$cases" ]; then
  VERDICT_REASON="accounting: passes + fails + skipped != cases"
  printf 'bastion-runcmd-rehearsal: FAIL (accounting: passes %d + fails %d + skipped %d != cases %d)\n' "$passes" "$fails" "$SKIPPED_ASSERTIONS" "$cases" >&2; exit 1
fi
gd_apt_state_summary
printf 'wall: %ss (deadline %ss)\n' "$SECONDS" "$DEADLINE_S"
if [ "${#FAILURES[@]}" -gt 0 ]; then
  printf 'bastion-runcmd-rehearsal: FAIL (%d of %d assertions failed)\n' "${#FAILURES[@]}" "$cases" >&2; exit 1
fi
if [ -n "$PARTIAL" ]; then printf 'bastion-runcmd-rehearsal: PARTIAL (%s; %d assertions, 0 failed)\n' "$PARTIAL" "$cases"; exit 0; fi
# A run that skipped any boot row is never a PASS (CTO Q7): it ends SKIP, naming the rows.
# A SKIP exits 0 only on pull_request and push (CTO Q28): on a gate event it is a FAIL.
if [ "${#SKIPPED_ROWS[@]}" -gt 0 ]; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    printf '::warning title=bastion-boot-rehearsal SKIP::%d of %d boot rows skipped (%s); this run is not a PASS (CTO Q7)\n' \
      "${#SKIPPED_ROWS[@]}" "${#SELECTED[@]}" "${SKIPPED_ROWS[*]}"
  fi
  printf 'bastion-runcmd-rehearsal: SKIP (%d of %d boot rows skipped: %s; %d assertions skipped, 0 failed)\n' \
    "${#SKIPPED_ROWS[@]}" "${#SELECTED[@]}" "${SKIPPED_ROWS[*]}" "$SKIPPED_ASSERTIONS"
  if _skip_is_failure; then
    printf 'BRH_SKIP_ON_GATE_EVENT: event=%s rows=%s\n' "${GITHUB_EVENT_NAME:-unset}" "${SKIPPED_ROWS[*]}" >&2
    die_verdict BRH_SKIP_ON_GATE_EVENT
  fi
  exit 0
fi
printf 'bastion-runcmd-rehearsal: PASS (%d assertions, 0 failed)\n' "$cases"
