#!/bin/sh
# Fresh-host bootstrap installer (#5921).
#
# WHY THIS IS A BAKED SCRIPT, NOT INLINE CLOUD-INIT: the 22 host scripts + hooks.json were
# removed from cloud-init.yml write_files: because as base64 blobs they blew Hetzner's
# 32,768-byte user_data cap. Baking them fixed most of it, but the install/verify/assert
# ceremony was ~90 lines of inline runcmd that ALSO counts toward user_data. Moving that
# ceremony here (baked into ${image_name}) costs zero user_data bytes.
#
# TRUST MODEL: cloud-init.yml's minimal launcher `docker cp`s /opt/soleur/host-scripts/. to
# a temp dir, recomputes the combined content-hash, compares it to the Terraform-computed
# host_scripts_content_hash, and ONLY THEN runs this script. So this script (itself part of
# the hashed set) executes only when every baked asset is proven intact — a stale, mis-built
# or tampered image aborts the boot before this runs.
#
# FAIL-CLOSED: runcmd is NOT under a top-level `set -e`, so the real gate is the
# /run/soleur-hostscripts.ok sentinel written LAST here — the terminal `docker run` block
# refuses to start (poweroff -f) if it is absent. On ANY failure the EXIT trap emits a
# discriminating Sentry event (SSH-free root-cause signal) then exits non-zero so no
# sentinel is written and the host stays visibly absent to the Better Stack uptime check.
#
# Args:  $1 = extracted seed dir (contains the baked host-scripts).
# Env:   WEBHOOK_DEPLOY_SECRET (injected into the baked hooks.json.tmpl at boot).
set -e
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

SEED="$1"
STAGE=install
FAILED_FILE=""
HOST_ID=$( (cat /var/lib/cloud/data/instance-id 2>/dev/null || hostname) | tr -d '"' )

# Best-effort SSH-free discriminating signal (SECONDARY; the PRIMARY detector is the
# provision-armed Better Stack absence check).
#
# _sentry_emit is the SINGLE fail-open DSN-resolve + POST boundary (#6090): it prefers
# the BAKED ${SOLEUR_SENTRY_DSN} (passed by cloud-init's bootstrap invocation) over a
# `doppler secrets get` fetch, so a fatal emit fires even when doppler is itself the
# broken boot stage — the exact blind spot #6076 closed for the seed block, extended
# here to the bootstrap block. Everything runs inside a ( set +e … ) || true subshell so
# a curl/DNS hiccup can never trip `set -e` and brick the boot. The caller assembles the
# complete Sentry JSON body (message/level/tags) and passes it as $1.
_sentry_emit() {
  ( set +e
    # Read the one token; never source it (the file is deploy-owned and this runs as root, #9639 F5).
    # Matches the canonical unquoted KEY=VALUE line only (its sole writer is cloud-init.yml); the last one wins, as under sourcing.
    _t=$(sed -n 's/^DOPPLER_TOKEN=//p' /etc/default/webhook-deploy 2>/dev/null | tail -n 1)
    # shellcheck disable=SC2034  # no export on purpose (parity with the old `.`): the doppler child inherits it only when the caller already exported one
    [ -z "$_t" ] || DOPPLER_TOKEN=$_t
    DSN="${SOLEUR_SENTRY_DSN:-}"
    [ -n "$DSN" ] || DSN=$(timeout 15 doppler secrets get SENTRY_DSN --plain --raw --project soleur --config prd 2>/dev/null \
          || timeout 15 doppler secrets get NEXT_PUBLIC_SENTRY_DSN --plain --raw --project soleur --config prd 2>/dev/null \
          || true)
    # Transport stays BYTE-IDENTICAL to cron-egress-enforce-probe.sh (its
    # cron-egress-enforce-probe.test.sh "Sentry TRANSPORT parity" drift guard asserts these
    # exact lines + indentation appear in both) — a DSN/endpoint migration must move together.
    if [ -n "$DSN" ]; then
      KEY=$(printf '%s' "$DSN" | sed -E 's#https://([^@]+)@.*#\1#')
      SHOST=$(printf '%s' "$DSN" | sed -E 's#https://[^@]+@([^/]+)/.*#\1#')
      PROJ=$(printf '%s' "$DSN" | sed -E 's#.*/([0-9]+)$#\1#')
      curl -m 10 --retry 3 -sf -X POST "https://$SHOST/api/$PROJ/store/" \
        -H 'Content-Type: application/json' \
        -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=$KEY" \
        -d "$1" >/dev/null 2>&1 || true
    fi ) || true
}

emit_fail() {
  trap - EXIT
  [ -z "${CFPQ_TMP:-}" ] || rm -f "$CFPQ_TMP" 2>/dev/null || true
  [ -z "${WTLS_CA_TMP:-}" ] || rm -f "$WTLS_CA_TMP" 2>/dev/null || true
  [ -z "${WTLS_CA_NORM:-}" ] || rm -f "$WTLS_CA_NORM" 2>/dev/null || true
  [ -z "${_wtls_err_file:-}" ] || rm -f "$_wtls_err_file" 2>/dev/null || true
  _sentry_emit "$(printf '{"message":"soleur-host-bootstrap failed","level":"fatal","tags":{"stage":"%s","failed_file":"%s","host_id":"%s"}}' "$STAGE" "$FAILED_FILE" "$HOST_ID")"
  exit 1
}
trap emit_fail EXIT

# Per-file install with AUTHORITATIVE modes (scripts 0755, units/allowlists 0644, all
# root:root). NEVER a preserve-mode copy — a firewall SCRIPT at 0644 is non-executable →
# open container egress (#5046).
for f in ci-deploy.sh ci-deploy-wrapper.sh cat-deploy-state.sh canary-bundle-claim-check.sh \
         disk-monitor.sh resource-monitor.sh container-restart-monitor.sh \
         infra-config-apply.sh cat-infra-config-state.sh \
         cron-egress-nftables.sh cron-egress-resolve.sh cron-egress-alarm.sh \
         cron-egress-postapply-assert.sh cron-egress-enforce-probe.sh \
         orphan-reaper.sh \
         web-private-nic-guard.sh web-zot-consumer-probe.sh web-git-data-probe.sh \
         web-bash-synthetic.sh host-kernel-marker.sh \
         inngest-consumer-probe.sh inngest-registry-probe.sh \
         web-probe-envwrite.sh core-pattern-harden.sh \
         egress-gateway-bootstrap.sh egress-auth-helper.sh \
         workspaces-luks-provision.sh workspaces-luks-reopen.sh workspaces-luks-emit.sh; do
  FAILED_FILE="$f"; install -D -m 0755 -o root -g root "$SEED/$f" "/usr/local/bin/$f"
done
# The shared SDK Bash verdict mapping (#10455 b) sits NEXT TO ci-deploy.sh, which sources it from its own directory, and is sourced
# (never executed) by web-bash-synthetic.sh: 0644, like the running-host install.
FAILED_FILE=sdk-bash-verdict.sh
install -D -m 0644 -o root -g root "$SEED/sdk-bash-verdict.sh" /usr/local/bin/sdk-bash-verdict.sh
# The daily LUKS probe installs WITHOUT the .sh suffix (luks-monitor.service ExecStart and the
# web-1 SSH installer both name /usr/local/bin/luks-monitor).
FAILED_FILE=luks-monitor
install -D -m 0755 -o root -g root "$SEED/luks-monitor.sh" /usr/local/bin/luks-monitor
# The pinned root-run escalation helper installs WITHOUT the .sh suffix (its sudoers grant +
# ci-deploy.sh reference /usr/local/bin/infra-config-install).
FAILED_FILE=infra-config-install
install -D -m 0755 -o root -g root "$SEED/infra-config-install.sh" /usr/local/bin/infra-config-install
# The whole-config prd env-file fetch runs as a baked helper (installed WITHOUT the .sh suffix,
# soleur-doppler-download calls it) so the bulk download line lives outside the censused surface
# (#9294 PR-B, D-2).
FAILED_FILE=soleur-doppler-fetch
install -D -m 0755 -o root -g root "$SEED/soleur-doppler-fetch.sh" /usr/local/bin/soleur-doppler-fetch
# Deploy webhook TLS 1.3 terminator fetch/health helper (#13782, ADR-346), installed WITHOUT .sh suffix.
FAILED_FILE=soleur-webhook-tls
install -D -m 0755 -o root -g root "$SEED/soleur-webhook-tls.sh" /usr/local/bin/soleur-webhook-tls
for f in container-restart-monitor.service container-restart-monitor.timer \
         cron-egress-firewall.service cron-egress-resolve.service cron-egress-resolve.timer \
         cron-egress-alarm@.service \
         orphan-reaper.service orphan-reaper.timer bwrap-userns-sysctl.service \
         web-private-nic-guard.service web-private-nic-guard.timer \
         web-bash-synthetic.service web-bash-synthetic.timer \
         host-kernel-marker.service host-kernel-marker.timer \
         web-zot-consumer-probe.service web-zot-consumer-probe.timer \
         web-git-data-probe.service web-git-data-probe.timer \
         inngest-consumer-probe.service inngest-consumer-probe.timer \
         workspaces-luks-reopen.service workspaces-luks-reopen.timer workspaces-luks-reopen-failure.service \
         soleur-webhook-tls.service soleur-webhook-tls-health.service soleur-webhook-tls-health.timer \
         luks-monitor.service luks-monitor.timer; do
  FAILED_FILE="$f"; install -D -m 0644 -o root -g root "$SEED/$f" "/etc/systemd/system/$f"
done
for f in cron-egress-allowlist.txt cron-egress-allowlist-cidr.txt egress-deny-cidrs.txt; do
  FAILED_FILE="$f"; install -D -m 0644 -o root -g root "$SEED/$f" "/etc/soleur/$f"
done
# Pinned cosign trusted root (#6005) — public trust material mounted :ro into the
# ephemeral cosign verifier by ci-deploy.sh (ADR-087). 0644 root:root; dockerd (root)
# reads the mount source, so deploy-user readability is not required.
FAILED_FILE=cosign-trusted-root.json
install -D -m 0644 -o root -g root "$SEED/cosign-trusted-root.json" /etc/soleur/cosign-trusted-root.json
# Deploy webhook TLS 1.3 stunnel4 config (#13782, #14081, ADR-346). Rendered on fresh boots with
# the host's validated non-loopback private IP; activated fail-closed in cloud-init.yml after
# webhook_bound and 99-soleur-nonlocal-bind.conf via /usr/local/bin/soleur-webhook-tls-activate.
FAILED_FILE=webhook-tls.conf
[ ! -L /etc/soleur ]
install -d -o root -g root -m 0755 /etc/soleur
case "${SOLEUR_PRIVATE_IP:-}" in
  ""|127.*|0.0.0.0|*[!0-9.]*) exit 1 ;;
esac
printf '%s\n' "${SOLEUR_PRIVATE_IP}" | grep -xE '[0-9]{1,3}(\.[0-9]{1,3}){3}' >/dev/null
[ ! -L /etc/soleur/webhook-tls.conf ]
sed "s|\${bind_ip}|${SOLEUR_PRIVATE_IP}|g" "$SEED/webhook-tls.conf.tmpl" > /etc/soleur/webhook-tls.conf
chown root:root /etc/soleur/webhook-tls.conf
chmod 0644 /etc/soleur/webhook-tls.conf
# Squid gateway config (#9534) — mounted :ro into soleur-egress-gw; the deny
# list lives at /etc/soleur (loop above) so nftables reads the same copy.
install -D -m 0644 -o root -g root "$SEED/egress-gateway-squid.conf" /usr/local/bin/egress-gateway-squid.conf
# journald persistent+bounded drop-in (baked #5921). Installed here (post-extraction) and
# applied below — before the terminal app container (--log-driver journald) starts. Was
# previously an inline write_files: base64 blob (2.4 KB), the single biggest remaining
# user_data expansion; baking it keeps the rendered user_data comfortably under the cap. The
# running-host copy is still delivered byte-identically by terraform_data.journald_persistent.
FAILED_FILE=journald-soleur.conf
install -D -m 0644 -o root -g root "$SEED/journald-soleur.conf" /etc/systemd/journald.conf.d/00-soleur.conf

# Container-sandbox security-control profiles (#6629). Their only prior delivery was the
# SSH provisioners (terraform_data.docker_seccomp_config / apparmor_bwrap_profile), which
# reach RUNNING hosts only — a FRESH host came up with neither, so the terminal docker run
# ran the tenant sandbox unenforced (seccomp_profile_host_present=false). Installed here
# (post-extraction, hash-verified) and apparmor-loaded BEFORE the terminal docker run so its
# --security-opt seccomp=/etc/docker/seccomp-profiles/soleur-bwrap.json + apparmor=soleur-bwrap
# succeed on a cold host. FAIL-CLOSED: apparmor_parser -r runs under the top-level set -e +
# emit_fail trap, so a load failure aborts the boot with a named stage (no sentinel → the
# terminal docker run block poweroffs). 0644 root:root; dockerd (root) reads both.
STAGE=sandbox_profiles
FAILED_FILE=seccomp-bwrap.json
install -D -m 0644 -o root -g root "$SEED/seccomp-bwrap.json" /etc/docker/seccomp-profiles/soleur-bwrap.json
FAILED_FILE=apparmor-soleur-bwrap.profile
install -D -m 0644 -o root -g root "$SEED/apparmor-soleur-bwrap.profile" /etc/apparmor.d/soleur-bwrap
FAILED_FILE=apparmor-load
apparmor_parser -r /etc/apparmor.d/soleur-bwrap
# (#6459 Phase 2.2) bwrap unprivileged-userns sysctl drop-in — the SSH-only half of
# docker_seccomp_config, now on the fresh-boot path. Install the belt-and-braces drop-in here; the
# boot-persistent bwrap-userns-sysctl.service (baked unit, enabled `--now` by cloud-init BEFORE the
# terminal docker run) is the load-bearing re-assert. Without it, bwrap can't mount /proc and every
# Bash tool call in a cron spawn fails (#1557 / #4927 / #4928).
FAILED_FILE=99-bwrap-userns.conf
install -D -m 0644 -o root -g root "$SEED/99-bwrap-userns.conf" /etc/sysctl.d/99-bwrap-userns.conf

# Stop the kernel handing crash dumps to a program (#13946 Gate B-3); core-pattern-harden.sh owns the
# why. Report-only here: a failure must not stop the boot, so the call sits in an `if !` and either
# arm sends one event. The messages differ so Sentry does not group them; an alert must match `stage`
# and `action=failed` together, because healthy boots send the same stage. Only the script's last line
# and only plain characters go in the event: anything else would break the JSON and drop it silently.
# The script takes at most 40 s; the event can add about 47 s if Sentry hangs. Together that can pass the 60 s
# between SOLEUR_FRESH_BOOT_WINDOW_SECONDS and the boot trail's deadline; the fix is tracked on #13946 (V-4).
# Read: scripts/sentry-issue.sh --host-events <host_name> --stage core_pattern_harden (no row newer than the host = not measured).
if ! CPH_LINE=$(timeout -k 10 30 /usr/local/bin/core-pattern-harden.sh); then
  CPH_RESULT=failed CPH_LEVEL=warning
else
  CPH_RESULT=ok CPH_LEVEL=info
fi
CPH_LINE=$(printf '%s\n' "$CPH_LINE" | tail -n 1 | tr -cd 'a-zA-Z0-9_= ')
_sentry_emit "$(printf '{"message":"core_pattern_harden %s","level":"%s","tags":{"stage":"core_pattern_harden","action":"%s","detail":"%s","host_name":"%s","host_id":"%s"}}' "$CPH_RESULT" "$CPH_LEVEL" "$CPH_RESULT" "${CPH_LINE:-no_output}" "${SOLEUR_HOST_NAME:-$(hostname)}" "$HOST_ID")"

# hooks.json: the baked hooks.json.tmpl carries the Terraform token literally; inject the
# small webhook_deploy_secret at boot (jsonencode-equivalent via python3 json.dumps —
# python3 is a cloud-init dependency, always present), validate the JSON, then mirror the SSH
# bridge's post-write checks (server.tf infra_config_handler_bootstrap).
STAGE=hooks
FAILED_FILE=hooks.json
install -D -m 0640 -o root -g deploy /dev/null /etc/webhook/hooks.json
# The HMAC shape gate admits ASCII only, so json.dumps and Terraform jsonencode produce
# byte-identical secret string literals here.
python3 - "$SEED/hooks.json.tmpl" /etc/webhook/hooks.json <<'PYEOF'
import json, os, sys
src, dst = sys.argv[1], sys.argv[2]
secret = os.environ["WEBHOOK_DEPLOY_SECRET"]
# Fresh-host creation is frozen for the rotation window, so this birth renderer
# intentionally evaluates the template in its empty-next steady state only.
active = False
out = []
in_cond = False
suppress = False
for line in open(src):
    stripped = line.strip()
    if stripped == '%{ if webhook_deploy_secret_next != "" }':
        if in_cond:
            raise SystemExit("nested webhook_deploy_secret_next conditional")
        in_cond = True
        suppress = not active
        continue
    if stripped == "%{ else }":
        if not in_cond:
            raise SystemExit("else outside webhook_deploy_secret_next conditional")
        raise SystemExit("else is outside the supported webhook_deploy_secret_next conditional shape")
    if stripped == "%{ endif }":
        if not in_cond:
            raise SystemExit("endif outside webhook_deploy_secret_next conditional")
        in_cond = False
        suppress = False
        continue
    if not suppress:
        out.append(line)
if in_cond:
    raise SystemExit("unterminated webhook_deploy_secret_next conditional")
data = "".join(out)
data = data.replace("${jsonencode(webhook_deploy_secret)}", json.dumps(secret))
json.loads(data)  # abort (non-zero) if the injected result is not valid JSON
open(dst, "w").write(data)
PYEOF
chown root:deploy /etc/webhook/hooks.json
chmod 0640 /etc/webhook/hooks.json
grep -q infra-config-status /etc/webhook/hooks.json
grep -q cat_infra_config_state_sh_b64 /etc/webhook/hooks.json

# Per-file assertions: scripts executable, units + allowlists present, and the sudo-NOPASSWD
# escalation helper is exactly mode 755 (a group/other-writable root target would be a
# privilege-escalation surface).
STAGE=assert
for f in ci-deploy.sh ci-deploy-wrapper.sh cat-deploy-state.sh canary-bundle-claim-check.sh \
         disk-monitor.sh resource-monitor.sh container-restart-monitor.sh \
         infra-config-apply.sh cat-infra-config-state.sh \
         cron-egress-nftables.sh cron-egress-resolve.sh cron-egress-alarm.sh \
         cron-egress-postapply-assert.sh cron-egress-enforce-probe.sh; do
  FAILED_FILE="$f"; test -x "/usr/local/bin/$f"
done
FAILED_FILE=infra-config-install
test -x /usr/local/bin/infra-config-install
[ "$(stat -c %a /usr/local/bin/infra-config-install)" = 755 ]
for f in container-restart-monitor.service container-restart-monitor.timer \
         cron-egress-firewall.service cron-egress-resolve.service cron-egress-resolve.timer \
         cron-egress-alarm@.service; do
  FAILED_FILE="$f"; test -f "/etc/systemd/system/$f"
done
FAILED_FILE=cron-egress-allowlist.txt; test -f /etc/soleur/cron-egress-allowlist.txt
FAILED_FILE=cron-egress-allowlist-cidr.txt; test -f /etc/soleur/cron-egress-allowlist-cidr.txt
FAILED_FILE=egress-deny-cidrs.txt; test -f /etc/soleur/egress-deny-cidrs.txt
FAILED_FILE=egress-gateway-squid.conf; test -f /usr/local/bin/egress-gateway-squid.conf
FAILED_FILE=egress-gateway-bootstrap.sh; test -x /usr/local/bin/egress-gateway-bootstrap.sh
FAILED_FILE=egress-auth-helper.sh; test -x /usr/local/bin/egress-auth-helper.sh
FAILED_FILE=cosign-trusted-root.json; test -f /etc/soleur/cosign-trusted-root.json
FAILED_FILE=journald-soleur.conf; test -f /etc/systemd/journald.conf.d/00-soleur.conf
# (#6629) sandbox profiles present on-host AND the AppArmor profile is kernel-loaded — the
# terminal docker run's --security-opt apparmor=soleur-bwrap fails-to-create the container
# if the profile is not loaded, so assert the load here to fail with a NAMED stage instead.
FAILED_FILE=seccomp-bwrap.json; test -f /etc/docker/seccomp-profiles/soleur-bwrap.json
FAILED_FILE=apparmor-soleur-bwrap.profile; test -f /etc/apparmor.d/soleur-bwrap
FAILED_FILE=apparmor-loaded; aa-status 2>/dev/null | grep -cE '^[[:space:]]+soleur-bwrap$' >/dev/null

STAGE=reload
systemctl daemon-reload
systemctl disable --now stunnel4.service 2>/dev/null || true

# Make systemd-journald persistent + bounded (moved here from the early runcmd, #5921). Safe
# ordering: the only --log-driver journald consumer is the terminal app container, which
# starts after this; `journalctl --flush` migrates the early boot's volatile journal into the
# now-persistent store so nothing is lost. Mirrors terraform_data.journald_persistent.
STAGE=journald
mkdir -p /var/log/journal
systemd-tmpfiles --create --prefix /var/log/journal
systemctl restart systemd-journald
journalctl --flush

# Author the shared post-bootstrap Sentry emitter + readiness poller (#6090) for the
# DOWNSTREAM cloud-init region (cloudflared → webhook → app-run), which today carries NO
# Sentry trap at all — the deeper blind spot beyond the bootstrap block. Baked HERE (0
# user_data; the rendered cloud-init has only ~0.4 KB headroom under the 32,768-byte cap,
# so a per-block emit body is infeasible). The baked ${SOLEUR_SENTRY_DSN} is spliced in via
# a placeholder + sed (avoids per-`$` heredoc escaping); a non-`/` delimiter tolerates the
# DSN URL. FAIL-CLOSED authoring (runs under the top-level set -e + emit_fail trap): a write
# miss emits a NAMED stage=boot_emit fatal and aborts, NOT a later anonymous abort at the
# fail-closed readiness gates (`soleur-wait-ready … || exit 1`) with no signal. The install
# loop above already proved /usr/local/bin writable, so this won't spuriously fire.
STAGE=boot_emit; FAILED_FILE=soleur-boot-emit
cat > /usr/local/bin/soleur-boot-emit <<'EMITEOF'
#!/bin/sh
# Fail-open Sentry breadcrumb/fatal emitter for the cloud-init post-bootstrap region
# (#6090). usage: soleur-boot-emit <stage> [info|warning|fatal]. Always returns 0.
( set +e
  STAGE="$1"; LEVEL="$2"; [ -n "$LEVEL" ] || LEVEL=info
  HOST_ID=$( (cat /var/lib/cloud/data/instance-id 2>/dev/null || hostname) | tr -d '"' )
  # (#6969) host_name attribution. Baked from the TF-injected SOLEUR_HOST_NAME via a second
  # sentinel splice; falls back to the kernel hostname. Attributing the web-2 dark boot
  # required a separate Hetzner API lookup to turn host_id=155488316 into a name — friction at
  # exactly the wrong moment on a Sentry project shared with web-1 traffic.
  HOST_NAME='@@SOLEUR_HOST_NAME@@'
  [ -n "$HOST_NAME" ] || HOST_NAME=$(hostname)
  DSN='@@SOLEUR_SENTRY_DSN@@'
  [ -n "$DSN" ] || exit 0
  KEY=$(printf '%s' "$DSN" | sed -E 's#https://([^@]+)@.*#\1#')
  SHOST=$(printf '%s' "$DSN" | sed -E 's#https://[^@]+@([^/]+)/.*#\1#')
  PROJ=$(printf '%s' "$DSN" | sed -E 's#.*/([0-9]+)$#\1#')
  # (#6969) per-stage detail channel: /run/soleur-stage-detail.d/<stage>, and NOTHING else.
  # A detail written for one stage can never surface under another.
  #
  # There is deliberately NO fallback to the legacy single-buffer /run/soleur-stage-detail.
  # An earlier revision of this PR added one "for compatibility", which silently made all nine
  # soleur-boot-emit stages read a SHARED buffer holding another stage's content (the seed
  # pull errors written by cloud-init). None of those stages has a legacy producer, so the
  # fallback bought nothing and cost cross-stage contamination — and a plausible WRONG cause is
  # worse than an empty one. The legacy buffer and its five producers are untouched; the inline
  # `_emit` in cloud-init.yml still reads it exactly as before.
  DDIR="${SOLEUR_STAGE_DETAIL_DIR:-/run/soleur-stage-detail.d}"
  SRC="$DDIR/$STAGE"
  # Sanitizer order is load-bearing (ADR-147). The preamble drop comes FIRST: the Doppler CLI
  # writes two `Using DOPPLER_* from the environment` lines (173 B measured on the pinned
  # v3.75.3) ahead of the real error, so a leading-bytes cap would ship pure noise and truncate
  # the cause away. Newline folding is a correctness requirement, not tidiness — newlines are
  # documented as impermissible in Sentry tag values and captured stderr is multi-line by
  # nature. The printable-ASCII pass runs AFTER the cap so a byte-wise cut can never emit a
  # partial multi-byte sequence.
  # Credential redaction lives HERE, in the emitter, because the emitter is the single choke
  # point every producer flows through — the per-stage files, the legacy buffer, and any
  # producer added later. Putting it only in the doppler helper (where it started) left the
  # `docker_run` stderr path with no redactor at all, and that path carries the stderr of the
  # one command handed the entire prd secret set.
  #   - dp\.[A-Za-z0-9_.-]* is greedy over DOTS: a config-scoped Doppler service token is
  #     dp.st.<config>.<entropy>, i.e. FOUR segments. A class excluding `.` stops at the second
  #     dot and redacts the CONFIG NAME while preserving the entropy.
  #   - URI userinfo and Bearer cover credential shapes the dp. rule cannot see.
  #   - The PEM sentinel truncates at the header: key material is multi-line, and the newline
  #     fold below would otherwise splice it onto one line inside the cap.
  ESC=$(printf '\033')
  DETAIL=$(LC_ALL=C sed -e '/^Using /d' -e "s/${ESC}\\[[0-9;]*[a-zA-Z]//g" "$SRC" 2>/dev/null \
    | LC_ALL=C sed -e 's/dp\.\(st\|pt\|sa\|ct\|scim\|audit\)\.[A-Za-z0-9._-]\{10,\}/dp.REDACTED/g' \
                -e 's#gh[pousr]_[A-Za-z0-9._~+/=-]\{20,\}#REDACTED_GH#g' \
                  -e 's#github_pat_[A-Za-z0-9._~+/=-]\{20,\}#REDACTED_GH#g' \
                -e 's#://[A-Za-z0-9._%+-]\{1,\}:[^@/[:space:]]\{1,\}@#://REDACTED@#g' \
                -e 's/[Bb]earer[[:space:]]\{1,\}[A-Za-z0-9._~+/=-]\{8,\}/Bearer REDACTED/g' \
                -e 's/--token\([[:space:]]\{1,\}\|=\)["'\'']*[^[:space:]"'\'']\{1,\}["'\'']*/--token REDACTED/g' \
                -e 's/TUNNEL_TOKEN=["'\'']*[^[:space:]"'\'']\{1,\}["'\'']*/TUNNEL_TOKEN=REDACTED/g' \
                -e 's/"s"[[:space:]]*:[[:space:]]*"[^"]*"/"s":"REDACTED"/g' \
                -e 's/eyJ[A-Za-z0-9._+/=-]\{20,\}/REDACTED_JWT/g' \
                -e 's/-----BEGIN [A-Z ]*PRIVATE KEY-----.*/[PRIVATE KEY REDACTED]/' \
    | LC_ALL=C tr -d '\000-\010\013\014\016-\037\177' \
    | LC_ALL=C tr -d '"\\' \
    | LC_ALL=C tr '\011\012\015' '   ' \
    | LC_ALL=C sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
    | tail -c 180 \
    | LC_ALL=C tr -cd '\040-\176')
  BODY=$(printf '{"message":"soleur-cloud-init boot stage","level":"%s","tags":{"stage":"%s","host_id":"%s","region":"cloud-init","host_name":"%s","detail":"%s"}}' "$LEVEL" "$STAGE" "$HOST_ID" "$HOST_NAME" "$DETAIL")
  curl -m 10 --retry 3 -sf -X POST "https://$SHOST/api/$PROJ/store/" \
    -H 'Content-Type: application/json' \
    -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=$KEY" \
    -d "$BODY" >/dev/null 2>&1 || true
) || true
exit 0
EMITEOF
sed -i "s|@@SOLEUR_SENTRY_DSN@@|${SOLEUR_SENTRY_DSN:-}|" /usr/local/bin/soleur-boot-emit
# (#6969) second splice, same non-`/` delimiter idiom + the same ${SOLEUR_HOST_NAME:-$(hostname)}
# fallback vector.toml already uses. A residual @@ would ship host_name=@@SOLEUR_HOST_NAME@@ on
# every event, silently — asserted below.
sed -i "s|@@SOLEUR_HOST_NAME@@|${SOLEUR_HOST_NAME:-}|" /usr/local/bin/soleur-boot-emit
# chmod BEFORE the sentinel assertion. The assertion aborts the boot on a residual sentinel, and
# the terminal block's own `hostscripts_incomplete` fatal is emitted BY this binary — so aborting
# while it is still mode 0644 means the abort itself cannot be reported, and the host poweroffs
# unpaged. Make it executable first, then assert.
chmod 0755 /usr/local/bin/soleur-boot-emit
# `if`, NOT `grep -q ... && { false; }`: the latter is an AND-OR list whose own exit status is
# the statement's, so a CLEAN file (grep exits 1) would abort the boot under set -e. An `if`
# condition is set -e-exempt in both dash and bash.
if grep -q '@@' /usr/local/bin/soleur-boot-emit; then
  STAGE=boot_emit_sentinel; FAILED_FILE=soleur-boot-emit; false
fi
# (#6969) the per-stage detail directory must exist before the terminal block's `docker run`
# redirects its stderr into it. /run is tmpfs and this bootstrap runs in an earlier runcmd item
# of the same boot, so the directory is guaranteed present by the time the terminal block runs.
mkdir -m 700 -p /run/soleur-stage-detail.d
# Bounded readiness poll (#6090, H4) — baked (0 user_data; only ~0.4 KB cap headroom, so the
# poll body cannot live inline). systemd enable commands
# return 0 the instant a unit launches, NOT when it connects/binds; this polls the real
# invariant so an ASYNC death (the primary "cloudflared never comes up / :9000 never binds"
# symptom) becomes a NAMED fatal instead of a silent green-and-broken boot. Callers do
# `|| exit 1` to abort the boot on timeout — a never-ready service SHOULD fail it.
cat > /usr/local/bin/soleur-wait-ready <<'WAITEOF'
#!/bin/sh
# usage: soleur-wait-ready service <unit> <stage> | soleur-wait-ready port <port> <stage>
KIND="$1"; NAME="$2"; STAGE="$3"; n=0
while :; do
  case "$KIND" in
    service) systemctl is-active --quiet "$NAME" && break ;;
    port) { ss -ltn 2>/dev/null | grep -c ":$NAME" >/dev/null || curl -s -o /dev/null --max-time 3 "http://localhost:$NAME/" 2>/dev/null; } && break ;;
  esac
  n=$((n+1))
  if [ "$n" -ge 30 ]; then
    if [ "$KIND" = "service" ]; then
      # (#13770) Capture bounded, redacted recent journal lines + unit state before fatal emit
      # so fresh-host-boot-trail.sh surfaces SSH-free startup diagnostics (never ExecStart or
      # `systemctl status`, which carry --token <jwt>). Unit state is emitted LAST so
      # soleur-boot-emit's `tail -c 180` always preserves ActiveState/SubState/Result/ExecMainStatus.
      case "$STAGE" in
        ''|*/*|*..*|*[!A-Za-z0-9_.-]*) ;;
        *)
          DDIR="${SOLEUR_STAGE_DETAIL_DIR:-/run/soleur-stage-detail.d}"
          if [ ! -L "$DDIR" ]; then
            [ -d "$DDIR" ] || mkdir -m 700 -p "$DDIR" 2>/dev/null || true
            chmod 700 "$DDIR" 2>/dev/null || true
            if [ -d "$DDIR" ] && [ ! -L "$DDIR" ] && [ ! -L "$DDIR/$STAGE" ]; then
              (
                umask 077
                {
                  timeout 5 journalctl -u "$NAME" -n 5 --no-pager -o cat 2>/dev/null || true
                  timeout 5 systemctl show -p ActiveState,SubState,Result,ExecMainStatus "$NAME" 2>/dev/null || true
                } | LC_ALL=C sed -E \
                  -e 's/--token([[:space:]]+|=)["'\'']*[^[:space:]"'\'']+["'\'']*/--token REDACTED/g' \
                  -e 's/TUNNEL_TOKEN=["'\'']*[^[:space:]"'\'']+["'\'']*/TUNNEL_TOKEN=REDACTED/g' \
                  -e 's/"s"[[:space:]]*:[[:space:]]*"[^"]*"/"s":"REDACTED"/g' \
                  -e 's/eyJ[A-Za-z0-9._+/=-]{20,}/REDACTED_JWT/g' \
                  > "$DDIR/$STAGE"
              ) 2>/dev/null || true
            fi
          fi
          ;;
      esac
    fi
    soleur-boot-emit "$STAGE" fatal; exit 1
  fi
  sleep 2
done
soleur-boot-emit "$STAGE" info
WAITEOF
chmod 0755 /usr/local/bin/soleur-wait-ready

# (#6969) Bounded, self-reporting Doppler secrets download for the cloud-init terminal block.
# Baked (0 user_data; only ~0.5 KB of gzipped cap headroom remains, so this body cannot live
# inline). Authored as a heredoc like soleur-boot-emit — NOT via the `install -D "$SEED/$f"`
# loop above, which only handles files that come from the seed tarball; a seed file would force
# edits to local.host_script_files, the image bake and the coherence preflight.
#
# Replaces a single unbounded attempt whose stderr and exit code were discarded. That call was
# the ONLY unbounded Doppler invocation in cloud-init.yml (11 siblings are timeout-wrapped), so
# a hang emitted nothing at all and the channel was structurally blind to the leading
# hypothesis' most common shape.
STAGE=doppler_download_helper; FAILED_FILE=soleur-doppler-download
cat > /usr/local/bin/soleur-doppler-download <<'DDLEOF'
#!/bin/sh
# usage: soleur-doppler-download <target-env-file>
#
# STDOUT IS RESERVED FOR THE SECRET PAYLOAD. `--format docker` writes the entire prd secret set
# to stdout, and the caller feeds the target file to `docker run --env-file`. Every diagnostic
# here goes to stderr or to the per-stage detail files; a stray stdout write would corrupt the
# env file and misattribute the resulting fatal to stage=docker_run. Never `2>&1`, never `&>`.
set -u
# (#6981) Second layer, independent of the caller. cloud-init's runcmd now exports HOME, but this
# helper is a baked binary on PATH that anything may invoke, and the Doppler CLI hard-fails
# ("Unable to determine home directory") when HOME is unset — BEFORE it reads DOPPLER_CONFIG_DIR,
# so the config dir the caller sets is not a substitute. `:=` assigns only when unset or empty, so
# a caller that already has a correct HOME (systemd supplies one to any unit with `User=`, e.g.
# webhook.service as `deploy`) keeps it; only the no-HOME root context gets the /root default.
: "${HOME:=/root}"
export HOME
OUT="$1"
DDIR="${SOLEUR_STAGE_DETAIL_DIR:-/run/soleur-stage-detail.d}"
ATTEMPTS="${SOLEUR_DOPPLER_ATTEMPTS:-3}"
# 20 s, not 45 s. Measured against the live prd config (129 secrets): 0.27-0.33 s per download,
# so 20 s is ~60x headroom on the success path while bounding the FAILURE path far more tightly.
# The budget matters: soleur-host-bootstrap.sh's own 900 s fresh-boot derivation sums to exactly
# 900 with no slack term AND does not include this stage at all (the pre-#6969 call was unbounded
# and implicitly costed at 0). Overshooting 900 s converts a DIAGNOSABLE fatal verdict into an
# undiagnosable `timeout` — the retry degrading the very channel it rides on — and also trips the
# Better Stack absence alert that uses the same window as its grace period.
TMO="${SOLEUR_DOPPLER_TIMEOUT:-20}"
B1="${SOLEUR_DOPPLER_BACKOFF_1:-5}"
B2="${SOLEUR_DOPPLER_BACKOFF_2:-10}"
# Worst case: 3 x (20 s + 5 s SIGKILL grace) + 5 s + 10 s backoff + 2 x 12 s bounded emit = 114 s.
# (#8609) After a successful prd download, the GitHub App key overlay adds at most
# 3 x (20 s + 5 s) + 2 s + 4 s backoff = 81 s (its isolated fetch retries only on a non-zero exit),
# plus one 12 s bounded emit if the check cannot be launched: 93 s on the success arm.
EMIT_TMO="${SOLEUR_DOPPLER_EMIT_TIMEOUT:-12}"
# Mode at CREATION, not chmod-after: the buffers hold scrubbed, capped process stderr on a
# root-owned tmpfs, and there is no window in which they should be world-readable. Not
# `mkdir -p -m`: with -p the mode applies only to the deepest component (SC2174), which is
# misleading here even though /run always exists. The chmod is the idempotent belt.
[ -d "$DDIR" ] || mkdir -m 700 "$DDIR" 2>/dev/null || true
chmod 700 "$DDIR" 2>/dev/null || true
# /run, not /tmp. The host's /tmp is NOT a tmpfs (the only --tmpfs is the CONTAINER flag in
# cloud-init.yml and there is no host `mounts:` entry), so a /tmp buffer would put UNSCRUBBED
# stderr on the unencrypted root disk, where `rm -f` unlinks without erasing the blocks. /run is
# systemd tmpfs — RAM-backed, never touches a block device, gone at power-off.
# The dir is a seam (default = the real host path) only so the suite can run unprivileged; /run
# is root-only, and the tests must not need root to exercise the failure paths.
ERRDIR="${SOLEUR_DOPPLER_ERRDIR:-/run}"
ERRF=$(mktemp "$ERRDIR/doppler-err.XXXXXX") || {
  # Even this path must leave the trap a cause to emit. Without it the terminal fatal ships an
  # EMPTY detail, which is byte-for-byte the #6969 symptom this helper exists to end.
  printf 'doppler_download rc=70 cond=mktemp_failed attempts=0' > "$DDIR/doppler_download" 2>/dev/null || true
  exit 70
}
chmod 600 "$ERRF" 2>/dev/null || true
# This helper is a SEPARATE PROCESS from the cloud-init terminal block, so that block's EXIT
# trap cannot see $ERRF. The helper owns its own cleanup.
# ${_gak_tmp}: the #8609 overlay's merge temp file beside $OUT (named there while it exists).
trap 'rm -f "$ERRF" ${_gak_tmp:+"$_gak_tmp"}' EXIT INT TERM HUP
# (#8609) GitHub App key overlay. The block between the sentinels is byte-identical to
# ci-deploy.sh's; the emitter and the finish step below it are this file's own.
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
# github_app_key_emit <classification> <level> [detail]: the boot half of the block's emitter
# contract. journald under the allowlisted `ci-deploy` tag (one Better Stack query covers both
# assembly sites), never stdout. The Sentry signal is the github_app_key_* stage that
# soleur-github-app-key-check sends with the state github_app_key_boot_finish records.
github_app_key_emit() {
  logger -t ci-deploy "GITHUB_APP_KEY_BOOT: class=$1 level=$2${3:+ $3}" 2>/dev/null || true
}
# github_app_key_boot_finish: the prd payload is on disk. Overlay the isolated key BEFORE the
# caller's `docker run`, record the outcome for the post-run check, launch it, and exit the helper.
github_app_key_boot_finish() {
  GITHUB_APP_DOPPLER_TOKEN=
  CRED="${SOLEUR_DOPPLER_TOKEN_FILE:-/etc/default/soleur-doppler-token}"
  if [ -r "$CRED" ]; then
    # PARSED, not sourced (ci-deploy.sh's rule for this file): a value is data, never code.
    while IFS='=' read -r _k _v || [ -n "$_k" ]; do
      if [ "$_k" = GITHUB_APP_DOPPLER_TOKEN ] && [ -n "$_v" ]; then GITHUB_APP_DOPPLER_TOKEN=$_v; fi
    done < "$CRED"
  fi
  # (#8609 c) The boot image is the Terraform-pinned digest the seed block resolved, and nothing on
  # this path cosign-verifies it. It is handed to the overlay as verified ONLY when its digest
  # equals the last digest ci-deploy.sh verified under the main-pinned identity on this host
  # (GITHUB_APP_KEY_VERIFIED_REF_FILE there, on the re-attached /mnt/data volume). No record, a
  # symlink, or another digest: an empty ref, so `unverified_image` — no key, and the post-run check
  # reports it (ok_fallback before R6, missing after). A registry-side tag swap never yields the key.
  GAK_REF=$(head -c 512 "${SOLEUR_IMAGE_REF_FILE:-/run/soleur-image-ref}" 2>/dev/null)
  GAK_REC_FILE="${SOLEUR_GAK_VERIFIED_REF_FILE:-/mnt/data/github-app-key-verified-ref}"
  GAK_VREF=
  GAK_VCHK=absent
  if [ -f "$GAK_REC_FILE" ] && [ ! -L "$GAK_REC_FILE" ]; then
    GAK_REC=$(head -n 1 "$GAK_REC_FILE" 2>/dev/null | head -c 512)
    GAK_VCHK=mismatch
    if [ -n "$GAK_REC" ] && [ -n "$GAK_REF" ] && [ "${GAK_REF##*@}" = "${GAK_REC##*@}" ]; then
      GAK_VREF=$GAK_REF
      GAK_VCHK=match
    fi
  fi
  GAK_ORC=0
  overlay_github_app_key "$OUT" "$GAK_VREF" || GAK_ORC=$?
  if [ "$GAK_ORC" -ne 0 ]; then
    if [ "$GAK_ORC" = 1 ]; then GAK_COND=github_app_key_env_hijack; else GAK_COND=github_app_key_merge_failed; fi
    printf 'doppler_download rc=72 cond=%s attempt=%s/%s' "$GAK_COND" "$n" "$ATTEMPTS" > "$DDIR/doppler_download"
    exit 72
  fi
  GAK_PRESENT=0
  if github_app_key_present "$OUT"; then GAK_PRESENT=1; fi
  GAK_STATE="source=$GITHUB_APP_KEY_SOURCE fetch=$GITHUB_APP_KEY_FETCH present=$GAK_PRESENT vref=$GAK_VCHK"
  printf '%s\n' "$GAK_STATE" > "${SOLEUR_GAK_STATE_FILE:-/run/soleur-github-app-key.state}" 2>/dev/null || true
  # A transient unit, not a cloud-init line: the check must run AFTER the caller's `docker run`,
  # and user_data has no headroom for another runcmd line. The unit name is unique per boot and
  # invocation, so a leftover unit can never swallow the launch; a failed launch is reported here,
  # synchronously, because the check that would have reported anything never runs.
  GAK_CHECK="${SOLEUR_GAK_CHECK:-/usr/local/bin/soleur-github-app-key-check}"
  GAK_UNIT="soleur-github-app-key-check-$(tr -dc '0-9a-f' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)-$$"
  if [ -x "$GAK_CHECK" ] && command -v systemd-run >/dev/null 2>/dev/null \
    && systemd-run --no-block --quiet --collect --unit="$GAK_UNIT" "$GAK_CHECK" >/dev/null 2>/dev/null; then
    exit 0
  fi
  printf '%s probe=exec_failed launch=failed rc=0 up=0' "$GAK_STATE" > "$DDIR/github_app_key_exec_failed" 2>/dev/null || true
  logger -t ci-deploy "GITHUB_APP_KEY_BOOT: stage=github_app_key_exec_failed $GAK_STATE launch=failed" 2>/dev/null || true
  timeout "$EMIT_TMO" soleur-boot-emit github_app_key_exec_failed error >/dev/null 2>/dev/null || true
  exit 0
}
rc=0
n=1
while :; do
  : > "$ERRF"
  # -k 5: plain `timeout` sends SIGTERM and then waits FOREVER for a child that ignores it. The
  # Doppler CLI is Go and installs its own handlers, so without -k a TERM-ignoring hang is still
  # unbounded — the exact structural blindness this bound exists to remove.
  NO_COLOR=1 timeout -k 5 "$TMO" soleur-doppler-fetch > "$OUT" 2>"$ERRF" && rc=0 || rc=$?
  # rc=0 is NOT sufficient. `doppler` can exit 0 having written nothing, and
  # `docker run --env-file <empty>` then STARTS the container: the host reaches
  # cloud_init_complete, the gate reports "booted clean", and it is serving with zero prd
  # secrets. A green-and-secretless host is strictly worse than a dark one, so treat an empty
  # payload as a distinct named failure rather than success.
  if [ "$rc" = 0 ] && [ ! -s "$OUT" ]; then
    rc=71
    printf 'doppler exited 0 but wrote an EMPTY secret payload\n' > "$ERRF"
  fi
  [ "$rc" = 0 ] && github_app_key_boot_finish
  # Scrub BEFORE any write. The "stderr does not echo the token" measurement is pinned to CLI
  # v3.75.3 and CLI-version behaviour is itself a live hypothesis, so this is defence in depth.
  # The preamble drop and the cap happen here too: the emitter re-caps at 180, and capping a
  # preamble-laden string there would tail away the actual cause.
  SCRUB=$(LC_ALL=C sed -e '/^Using /d' -e 's/dp\.\(st\|pt\|sa\|ct\|scim\|audit\)\.[A-Za-z0-9._-]\{10,\}/dp.REDACTED/g' "$ERRF" 2>/dev/null \
    | LC_ALL=C tr '\011\012\015' '   ' | tail -c 100)
  if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then COND=timeout
  elif [ "$rc" = 71 ]; then COND=empty_payload
  else COND=error; fi
  # Ordering is load-bearing: capture rc -> scrub -> write the detail -> emit -> increment ->
  # exhaust-check -> sleep. `n=$((n+1))` resets $?, and emitting after the exhaust-check would
  # lose the final attempt's breadcrumb.
  if [ "$n" -lt "$ATTEMPTS" ]; then
    # stage=doppler_retry, never `doppler_download_attempt`: the latter string-PREFIXES the
    # alert-filtered stage, which would make the op-contract anti-rename test vacuous. The
    # alert has no level filter and its shared group is perpetually hot, so a warning reusing a
    # filtered stage name would page the founder on a healthy boot.
    printf 'doppler_retry rc=%s cond=%s attempt=%s/%s %s' "$rc" "$COND" "$n" "$ATTEMPTS" "$SCRUB" > "$DDIR/doppler_retry"
    # BOUNDED. The emitter's transport is `curl -m 10 --retry 3`, and -m is PER TRANSFER, so
    # --retry multiplies it: one emit's worst case is ~47 s, not 10 s. Worse, the emit is slowest
    # exactly when it is called — the faults that fail the Doppler fetch (no resolver, no route,
    # egress drop) are the same ones that make the Sentry POST time out rather than fail fast.
    # Unbounded, two in-loop emits added ~94 s of failure-correlated latency to the boot window.
    timeout "$EMIT_TMO" soleur-boot-emit doppler_retry warning || true
  fi
  n=$((n+1))
  [ "$n" -gt "$ATTEMPTS" ] && break
  if [ "$n" = 2 ]; then sleep "$B1"; else sleep "$B2"; fi
done
# The terminal block's trap emits stage=doppler_download and reads THIS file. Writing it before
# returning non-zero is what keeps the headline fatal from shipping an empty detail — an empty
# detail is byte-for-byte the #6969 symptom this helper exists to end.
printf 'doppler_download rc=%s cond=%s attempts=%s %s' "$rc" "$COND" "$ATTEMPTS" "$SCRUB" > "$DDIR/doppler_download"
exit "$rc"
DDLEOF
chmod 0755 /usr/local/bin/soleur-doppler-download

# (#8609) Boot-side GitHub App key check (plan §3.4). soleur-doppler-download launches it as a
# transient unit once the overlay has run; it waits for the web container, runs the baked probe
# INSIDE it (the key is read from the container's own env, under `env -i` with absolute paths, as
# ci-deploy.sh's canary check does) and sends exactly one soleur-boot-emit stage:
#   github_app_key_ok           info     the probe accepted the key AND it came from the isolated
#                                        project (state `source=isolated fetch=ok`)
#   github_app_key_ok_no_token  info     the probe accepted the PRD key and the host holds no read
#                                        token (expected before R3; not paged, but never `_ok`)
#   github_app_key_ok_fallback  warning  the probe accepted the PRD key although a token IS present
#                                        (isolated fetch failed, image unverified) — paged; R5/R6
#                                        must not pass on it
#   github_app_key_transport / _probe_absent  warning
#   github_app_key_rejected / _missing / _exec_failed  error (the boot is not aborted; the container
#                                        keeps running, so this is not a fatal)
# with `source= fetch= present= vref= probe= [reason=] rc= up=` in the per-stage detail file, plus
# the same line to journald under the allowlisted `ci-deploy` tag. A missing event counts as a
# failure: the emitter exits silently on an empty DSN.
STAGE=github_app_key_check_helper; FAILED_FILE=soleur-github-app-key-check
cat > /usr/local/bin/soleur-github-app-key-check <<'GAKEOF'
#!/bin/sh
# usage: soleur-github-app-key-check   (no arguments; reads the state soleur-doppler-download wrote)
set -u
DDIR="${SOLEUR_STAGE_DETAIL_DIR:-/run/soleur-stage-detail.d}"
STATE=$(head -n 1 "${SOLEUR_GAK_STATE_FILE:-/run/soleur-github-app-key.state}" 2>/dev/null)
# The probe the image bakes (Dockerfile COPY; ci-deploy.sh GITHUB_APP_KEY_PROBE_MJS is the same path).
P="${SOLEUR_GAK_PROBE_MJS:-/app/scripts/github-app-key-probe.mjs}"
C=soleur-web-platform
n=0; UP=0; RC=0; OUT=; R=
while [ "$n" -lt "${SOLEUR_GAK_WAIT_POLLS:-90}" ]; do
  if [ "$(docker inspect -f '{{.State.Running}}' "$C" 2>/dev/null)" = true ]; then UP=1; break; fi
  n=$((n+1)); sleep "${SOLEUR_GAK_WAIT_SECS:-2}"
done
case "$STATE" in
  *present=1*)
    if [ "$UP" = 1 ]; then
      # `[ -f … ] || exit 127`: an image older than the probe reads as absent, not rejected.
      OUT=$(docker exec "$C" /bin/sh -c '[ -f "$1" ] || exit 127; exec /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin GITHUB_APP_ID="$GITHUB_APP_ID" GITHUB_APP_PRIVATE_KEY="$GITHUB_APP_PRIVATE_KEY" /usr/local/bin/node "$1"' \
        github-app-key-probe "$P" 2>/dev/null) || RC=$?
    fi
    # The WHOLE output must be one enum line; anything else is not a verdict.
    case "$OUT" in
      github_app_key_probe=ok)
        case "$STATE" in
          "source=isolated fetch=ok "*) S=ok; L=info ;;
          *" fetch=no_token "*) S=ok_no_token; L=info ;;
          *) S=ok_fallback; L=warning ;;
        esac
        ;;
      github_app_key_probe=transport) S=transport; L=warning ;;
      github_app_key_probe=rejected) S=rejected; L=error; R=unspecified ;;
      "github_app_key_probe=rejected reason="*)
        R=${OUT#github_app_key_probe=rejected reason=}
        case "$R" in
          no_app_id|unparseable_key|http_401|http_404|wrong_app|http_other) S=rejected; L=error ;;
          *) R=; S=exec_failed; L=error ;;
        esac
        ;;
      *) if [ "$UP" = 1 ] && [ "$RC" = 127 ]; then S=probe_absent; L=warning; else S=exec_failed; L=error; fi ;;
    esac
    ;;
  *) S=missing; L=error ;;
esac
[ -d "$DDIR" ] || mkdir -m 700 "$DDIR" 2>/dev/null || true
D=$(printf '%s probe=%s%s rc=%s up=%s' "${STATE:-state=absent}" "$S" "${R:+ reason=$R}" "$RC" "$UP")
printf '%s' "$D" > "$DDIR/github_app_key_$S" 2>/dev/null || true
logger -t ci-deploy "GITHUB_APP_KEY_BOOT: stage=github_app_key_$S $D" 2>/dev/null || true
soleur-boot-emit "github_app_key_$S" "$L"
exit 0
GAKEOF
chmod 0755 /usr/local/bin/soleur-github-app-key-check

# (#14081, ADR-346) Fresh-host fail-closed terminator activator (0 user_data bytes; authored
# before STAGE=cloudflared_pq to stay outside PQ-2's awk slice). Uses `set -u` ONLY so
# webhook-tls.test.sh wca_stage.py / mbse stay invariant on top-level `set -e`.
STAGE=webhook_tls_activate_helper; FAILED_FILE=soleur-webhook-tls-activate
cat > /usr/local/bin/soleur-webhook-tls-activate <<'WTLSACTEOF'
#!/bin/sh
# usage: soleur-webhook-tls-activate (invoked from cloud-init.yml after webhook_bound + nonlocal-bind)
set -u
STUNNEL_BIN="${SOLEUR_WTLS_STUNNEL_BIN:-/usr/bin/stunnel4}"
ENV_FILE="${SOLEUR_WTLS_ENV_FILE:-/etc/default/webhook-tls-doppler}"
CONF_FILE="${SOLEUR_WTLS_CONF_FILE:-/etc/soleur/webhook-tls.conf}"
CA_FILE="${SOLEUR_WTLS_CA_FILE:-/etc/soleur/webhook-tls-ca.pem}"
RUN_DIR="${SOLEUR_WTLS_RUN_DIR:-/run/soleur-webhook-tls}"
DDIR="${SOLEUR_STAGE_DETAIL_DIR:-/run/soleur-stage-detail.d}"
BIND_IP=""

_read_fetch_rc() {
  if [ -f "$RUN_DIR/fetch.rc" ] && [ ! -L "$RUN_DIR/fetch.rc" ]; then
    cat "$RUN_DIR/fetch.rc" 2>/dev/null
  fi
}

_fail() {
  _reason="$1"
  _unit=$(systemctl is-active soleur-webhook-tls.service 2>/dev/null)
  [ -n "$_unit" ] || _unit="unknown"
  _frc=$(_read_fetch_rc)
  [ -n "$_frc" ] || _frc="missing"
  _bind=$(ss -ltnH 'sport = :9443' 2>/dev/null | awk '{print $4}' | head -n 1)
  [ -n "$_bind" ] || _bind="none"
  _summary=$(printf 'reason=%s unit=%s fetch_rc=%s bind=%s' "$_reason" "$_unit" "$_frc" "$_bind" \
    | LC_ALL=C sed -E 's/dp\.(st|pt|sa|ct|scim|audit)\.[A-Za-z0-9._-]{10,}/[REDACTED]/g; s/PRIVATE KEY/[REDACTED]/g')
  if [ ! -L "$DDIR" ]; then
    [ -d "$DDIR" ] || mkdir -m 700 "$DDIR" 2>/dev/null || true
    if [ -d "$DDIR" ] && [ ! -L "$DDIR/webhook_tls_ready" ]; then
      ( umask 077; printf '%s\n' "$_summary" > "$DDIR/webhook_tls_ready" ) 2>/dev/null || true
    fi
  fi
  soleur-boot-emit webhook_tls_ready fatal
  exit 1
}

if [ ! -x "$STUNNEL_BIN" ]; then
  _fail "stunnel4_missing"
fi
for _req in "$ENV_FILE" "$CONF_FILE" "$CA_FILE"; do
  if [ ! -f "$_req" ] || [ ! -r "$_req" ] || [ -L "$_req" ]; then
    _fail "prereq_file_invalid:$(basename "$_req")"
  fi
done
BIND_IP=$(sed -n 's/^[[:space:]]*accept[[:space:]]*=[[:space:]]*\([^:[:space:]]*\):9443.*/\1/p' "$CONF_FILE" 2>/dev/null | head -n 1)
case "$BIND_IP" in
  ""|127.*|0.0.0.0|*[!0-9.]*) _fail "bind_ip_invalid" ;;
esac
if ! printf '%s\n' "$BIND_IP" | grep -xE '[0-9]{1,3}(\.[0-9]{1,3}){3}' >/dev/null; then
  _fail "bind_ip_invalid"
fi

if ! systemctl enable soleur-webhook-tls.service soleur-webhook-tls-health.timer >/dev/null 2>&1; then
  _fail "systemctl_enable_failed"
fi

READY=0
_try=0
while [ "$_try" -lt 3 ]; do
  _try=$((_try + 1))
  if systemctl restart soleur-webhook-tls.service >/dev/null 2>&1; then
    _frc=$(_read_fetch_rc)
    if [ "$_frc" = "0" ]; then
      _p=0
      while [ "$_p" -lt 20 ]; do
        _p=$((_p + 1))
        if systemctl is-active --quiet soleur-webhook-tls.service 2>/dev/null \
           && ss -ltnH 'sport = :9443' 2>/dev/null | awk -v want="${BIND_IP}:9443" '$4 == want {found=1} END {exit !found}'; then
          READY=1
          break
        fi
        sleep 0.5
      done
    fi
  fi
  if [ "$READY" -eq 1 ]; then
    break
  fi
  if [ "$_try" -lt 3 ]; then
    sleep 5
  fi
done
if [ "$READY" -ne 1 ]; then
  _fail "not_ready"
fi

IP_BIN="${SOLEUR_WTLS_IP_BIN:-}"
if [ -z "$IP_BIN" ]; then
  IP_BIN=$(command -v ip 2>/dev/null)
  [ -n "$IP_BIN" ] || IP_BIN="/usr/sbin/ip"
fi
IP_RC=0
IP_OUT=$("$IP_BIN" -4 -o addr show 2>/dev/null) || IP_RC=$?
if [ "$IP_RC" -eq 0 ] && [ -n "$IP_OUT" ] && ! printf '%s\n' "$IP_OUT" | grep -F "inet ${BIND_IP}/" >/dev/null; then
  soleur-boot-emit webhook_tls_nic_deferred warning
else
  if ! timeout -k 3 10 openssl s_client -connect "${BIND_IP}:9443" -tls1_3 \
       -CAfile "$CA_FILE" -verify_return_error -verify_ip "$BIND_IP" </dev/null >/dev/null 2>&1; then
    _fail "tls13_handshake_failed"
  fi
  if timeout -k 3 10 openssl s_client -connect "${BIND_IP}:9443" -tls1_2 </dev/null >/dev/null 2>&1; then
    _fail "tls12_accepted"
  fi
  soleur-webhook-tls >/dev/null 2>&1 || true
fi

systemctl restart soleur-webhook-tls-health.timer >/dev/null 2>&1 || true
soleur-boot-emit webhook_tls_ready info
exit 0
WTLSACTEOF
chmod 0755 /usr/local/bin/soleur-webhook-tls-activate

# (#13770, ADR-343 Wave 1.3) Strict hybrid post-quantum KEX on the cloudflared tunnel
# connector (web-2). Written before `cloudflared service install` runs in cloud-init.yml
# so systemd loads TUNNEL_POST_QUANTUM=true on first start with 0 user_data bytes.
# Safe ungated on non-connector hosts (systemd ignores drop-ins for absent units; matches
# the ungated cloudflared .deb install so promoted hosts inherit PQ automatically).
STAGE=cloudflared_pq; FAILED_FILE=10-post-quantum.conf
CFPQ_DIR=/etc/systemd/system/cloudflared.service.d
CFPQ_FILE="$CFPQ_DIR/10-post-quantum.conf"
[ ! -L "$CFPQ_DIR" ]
install -d -o root -g root -m 0755 "$CFPQ_DIR"
[ ! -L "$CFPQ_FILE" ]
CFPQ_TMP=$(mktemp "$CFPQ_DIR/.10-post-quantum.conf.XXXXXX")
cat > "$CFPQ_TMP" <<'CFPQEOF'
[Service]
Environment=TUNNEL_POST_QUANTUM=true
TimeoutStartSec=60
CFPQEOF
chown root:root "$CFPQ_TMP"
chmod 0644 "$CFPQ_TMP"
mv -f "$CFPQ_TMP" "$CFPQ_FILE"
CFPQ_TMP=""

# (#6969) Existence assertions for the two HEREDOC-authored helpers. These MUST sit AFTER both
# heredocs: the `test -x` loop far above covers only SEED-installed files, which are installed
# before it runs, whereas these two are authored here. An earlier revision of this PR put these
# assertions in that upstream `STAGE=assert` block — where, under the file's top-level `set -e`,
# they asserted files that did not exist yet and would have aborted EVERY fresh boot before the
# emitter was ever written. The suite missed it because the assertion only grepped that the
# `test -x` line and the `cat >` line co-existed, not that they were ordered.
# Why assert at all: the install loop's `test -x` sweep does not cover heredoc-authored files, so
# a truncated heredoc would still let the boot write /run/soleur-hostscripts.ok and the terminal
# block would then die `command not found` (127) with no attributable stage.
STAGE=assert_baked
FAILED_FILE=soleur-boot-emit
test -x /usr/local/bin/soleur-boot-emit
FAILED_FILE=soleur-doppler-download
test -x /usr/local/bin/soleur-doppler-download
FAILED_FILE=soleur-doppler-fetch
test -x /usr/local/bin/soleur-doppler-fetch
FAILED_FILE=soleur-github-app-key-check
test -x /usr/local/bin/soleur-github-app-key-check
FAILED_FILE=soleur-webhook-tls
test -x /usr/local/bin/soleur-webhook-tls
FAILED_FILE=webhook-tls.conf
test -f /etc/soleur/webhook-tls.conf
FAILED_FILE=soleur-webhook-tls-activate
test -x /usr/local/bin/soleur-webhook-tls-activate
FAILED_FILE=cloudflared-10-post-quantum.conf
[ ! -L /etc/systemd/system/cloudflared.service.d ]
[ ! -L /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf ]
test -f /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf
[ "$(stat -c %a /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf)" = 644 ]
[ "$(find /etc/systemd/system/cloudflared.service.d -maxdepth 1 -type f -name '*.conf' | wc -l)" -eq 1 ]
[ "$(cat /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf)" = "$(printf '[Service]\nEnvironment=TUNNEL_POST_QUANTUM=true\nTimeoutStartSec=60')" ]

# (#13782, ADR-346) Public CA trust anchor for deploy.soleur.ai -> web-1:9443 TLS 1.3.
# Fetched from soleur/prd (public base64 cert only, never private key) before cloudflared starts.
# FAIL-CLOSED on every branch since the #13782 cutover (D3): an absent secret, a failed fetch or a
# malformed PEM exits 1 (the EXIT trap sends the fatal stage event), because the tunnel's deploy.
# rule verifies against this file and a connector without it cannot serve deploy. The fail-closed
# property: every failure path in this stage reaches `exit 1`, either directly or through a bare
# gate line that `set -e` stops on (the EXIT trap then exits 1). Each gate is its own line: in
# `a && b` a failing `a` does not trip `set -e`, so the byte-count bounds are two lines. No pipefail
# is set, so a `base64 -d` error in the decode pipeline is masked (tr's status wins); the byte-count
# and PEM gates then judge whatever bytes were decoded. The cert is checked once (-checkend 86400
# plus notBefore <= now + 300s skew, #14081 CTO R7) on the temp file before it is normalised and installed.
# webhook-tls.test.sh T3n runs this block with plain `sh`, behind this file's own `set` lines above
# it (so the top-level `set -e` is what arms the gates), on synthesized certs (behavioural rows).
STAGE=webhook_tls_ca; FAILED_FILE=webhook-tls-ca.pem
[ ! -L /etc/soleur ]
install -d -o root -g root -m 0755 /etc/soleur
[ ! -L /etc/soleur/webhook-tls-ca.pem ]
WTLS_TOK=$(sed -n 's/^DOPPLER_TOKEN=//p' /etc/default/webhook-deploy 2>/dev/null | tail -n 1 || true)
[ -n "$WTLS_TOK" ]
WTLS_B64=""
: "${HOME:=/root}"; export HOME
_wtls_try=0
while [ "$_wtls_try" -lt 3 ]; do
  _wtls_try=$((_wtls_try + 1))
  if WTLS_B64=$( (DOPPLER_TOKEN="$WTLS_TOK" timeout -k 5 15 doppler secrets get WEBHOOK_TLS_CA --plain --raw --project soleur --config prd) ) && [ -n "$WTLS_B64" ]; then
    break
  fi
  WTLS_B64=""
  if [ "$_wtls_try" -lt 3 ]; then sleep 3; fi
done
if [ -n "$WTLS_B64" ]; then
  WTLS_CA_TMP=$(mktemp /etc/soleur/.webhook-tls-ca.XXXXXX)
  printf '%s' "$WTLS_B64" | base64 -d | tr -d '\r' > "$WTLS_CA_TMP"
  WTLS_CA_BYTES=$(wc -c < "$WTLS_CA_TMP")
  [ "$WTLS_CA_BYTES" -gt 0 ]
  [ "$WTLS_CA_BYTES" -le 16384 ]
  if grep -q 'PRIVATE KEY' "$WTLS_CA_TMP"; then
    rm -f "$WTLS_CA_TMP"
    exit 1
  fi
  [ "$(grep -c -- '-----BEGIN ' "$WTLS_CA_TMP")" -eq 1 ]
  [ "$(grep -c -- '-----END ' "$WTLS_CA_TMP")" -eq 1 ]
  [ "$(grep -c 'BEGIN CERTIFICATE' "$WTLS_CA_TMP")" -eq 1 ]
  [ "$(grep -c 'END CERTIFICATE' "$WTLS_CA_TMP")" -eq 1 ]
  openssl x509 -in "$WTLS_CA_TMP" -noout -checkend 86400 >/dev/null
  WTLS_CA_NB_RAW=$(openssl x509 -in "$WTLS_CA_TMP" -noout -startdate)
  WTLS_CA_NB=${WTLS_CA_NB_RAW#notBefore=}
  printf '%s\n' "$WTLS_CA_NB" | grep '[A-Za-z0-9]' >/dev/null
  [ "$WTLS_CA_NB" != "$WTLS_CA_NB_RAW" ]
  WTLS_CA_NB_EPOCH=$(LC_ALL=C date -u -d "$WTLS_CA_NB" +%s)
  WTLS_NOW_EPOCH=$(date -u +%s)
  printf '%s\n' "$WTLS_CA_NB_EPOCH" | grep -xE '[0-9]+' >/dev/null
  [ "$WTLS_CA_NB_EPOCH" -le $((WTLS_NOW_EPOCH + 300)) ]
  WTLS_CA_TEXT=$(openssl x509 -in "$WTLS_CA_TMP" -noout -text)
  case "$WTLS_CA_TEXT" in
    *'CA:TRUE'*|*'Certificate Sign'*)
      rm -f "$WTLS_CA_TMP"
      exit 1
      ;;
  esac
  WTLS_CA_NORM=$(mktemp /etc/soleur/.webhook-tls-ca-norm.XXXXXX)
  openssl x509 -in "$WTLS_CA_TMP" -out "$WTLS_CA_NORM"
  install -D -m 0644 -o root -g root "$WTLS_CA_NORM" /etc/soleur/webhook-tls-ca.pem
  rm -f "$WTLS_CA_TMP" "$WTLS_CA_NORM"
  WTLS_CA_TMP=""
  WTLS_CA_NORM=""
else
  exit 1
fi

# Bounded private-NIC wait (#6441, ADR-114 I1) — baked (0 user_data; the call site is the
# only inline cost). DELIBERATELY fail-OPEN, unlike its fail-CLOSED neighbour
# soleur-wait-ready directly above — the two gate the same cloudflared step a few lines
# apart, so the asymmetry needs stating or it reads as an inconsistency:
#
#   - soleur-wait-ready runs AFTER the unit exists. A never-ready cloudflared is a TERMINAL
#     condition, so its `|| exit 1` caller contract is defensible.
#   - soleur-wait-nic runs BEFORE the unit exists, on a condition that provably SELF-HEALS:
#     cloudflared dials its ingress origin per CONNECTION, not at process start, so a
#     connector that registered NIC-less begins serving the instant the attach lands — no
#     restart, no operator action. Aborting here would destroy the recovery channel to
#     prevent a condition that resolves itself.
#
# And aborting is not a small cost: runcmd is ONE /bin/sh and does not re-run after this point (ADR-326's one
# kernel-settle reboot happens earlier, before Doppler), so an
# `exit 1` does not skip a step — it terminates cloudflared install, the webhook binary, the
# :9000 readiness gate, the disk/resource monitors and the container egress firewall, for the
# life of that instance (CF-5). A NIC that converges at minute 11 would then be irrelevant.
# No reboot either: web-1 is the SOLE live origin, and ADR-115's converge-by-reboot grant is
# registry-host-scoped by explicit normative blocker, not class-wide (CF-6).
STAGE=wait_nic; FAILED_FILE=soleur-wait-nic
cat > /usr/local/bin/soleur-wait-nic <<'NICEOF'
#!/bin/sh
# usage: soleur-wait-nic <expected-ip>
# ALWAYS exits 0. Emits EXACTLY ONE event, from three mutually-exclusive arms. Never aborts
# the boot, never reboots. The emit is the ONLY evidence this gate ran: a fresh cloud-init
# boot is a blind surface (no SSH, no shell), so an arm that emitted nothing would be
# indistinguishable from a gate that never shipped.
EXPECTED="$1"
# (0) ARGUMENT GUARD — load-bearing, and the direction that matters. `grep -cwF -- ""` matches
# EVERY line, so an empty argument would make the first probe succeed and emit
# private_nic_ready: positive evidence that a check passed which was never performed. That is
# strictly worse than the fail-open this helper is designed for, and it inverts the #6415
# doctrine below (asserting PRESENCE on zero evidence). var.web_hosts validates private_ip
# against ^10\.0\.1\.[0-9]{1,3}$, but that defence lives in another file behind a templatefile
# map — "works today, fails silently on a future host" is the shape this repo keeps getting
# bitten by, so the helper defends itself. Mirrors web-private-nic-guard.sh's own EXPECTED_IP
# check, which is terminal there; here it takes the probe-fault arm to preserve exit 0.
[ -n "$EXPECTED" ] || { soleur-boot-emit private_nic_probe_fault warning; exit 0; }
# (1) PROBE RESOLUTION FIRST, and short-circuit before the wait. An unresolvable probe is ZERO
# EVIDENCE — it must never be conflated with "the address is absent" (#6415), hence a THIRD arm
# rather than folding probe-fault into the timeout arm. Short-circuiting also avoids spending
# the full 60 s budget on a missing binary. `ip` is the one that actually motivates this (it
# lives in /usr/sbin, absent from some minimal PATHs) but grep is checked too: without it the
# match can never succeed, and reporting THAT as "the address is absent" is the same mislabel.
IP_BIN=$(command -v ip 2>/dev/null || true)
GREP_BIN=$(command -v grep 2>/dev/null || true)
PROBE_OK=true
[ -n "$IP_BIN" ] && [ -x "$IP_BIN" ] || PROBE_OK=false
[ -n "$GREP_BIN" ] && [ -x "$GREP_BIN" ] || PROBE_OK=false
if [ "$PROBE_OK" != true ]; then
  soleur-boot-emit private_nic_probe_fault warning
  exit 0
fi
# (2) Probe. The probe's EXIT is captured separately from the match result, because a pipeline
# reports only grep's status: `ip … 2>/dev/null | grep -cwF` makes an `ip` that RUNS AND FAILS
# (netlink denied, truncated image) indistinguishable from one that ran and found nothing —
# reporting "could not measure" as "absent", the #6415 mislabel arriving through a second door.
# probe_ran records whether the instrument EVER worked; the fault arm fires only if it never did
# (so a transient failure that later recovers is not misreported).
# -w + -F + --: exact word, fixed string, end-of-options — so 10.0.1.1 can never match inside
# 10.0.1.10 and the dots are not regex wildcards. Mirrors web-private-nic-guard.sh.
# (No pipefail is set in this helper, so grep's exit governs the match.)
nic_ok=false
probe_ran=false
if OUT=$("$IP_BIN" -4 -o addr show 2>/dev/null); then
  probe_ran=true
  printf '%s\n' "$OUT" | grep -cwF -- "$EXPECTED" >/dev/null && nic_ok=true
fi
# (3) Bounded wait — 30 x 2 s = 60 s. Spent BEFORE `cloudflared service install`, so this budget
# is SEQUENTIAL with the downstream cloudflared_ready gate's own ~60 s budget rather than nested
# inside it. A POSIX counter rather than `for i in $(seq 1 30)`: an unresolvable `seq` yields an
# EMPTY word list, so the loop body would run ZERO times and the helper would report a 60 s
# timeout it never waited — a no-op that looks like it ran. One fewer binary to depend on, and
# the loop variable was unused anyway.
if [ "$nic_ok" = false ]; then
  n=0
  while [ "$n" -lt 30 ]; do
    n=$((n + 1))
    sleep 2
    if OUT=$("$IP_BIN" -4 -o addr show 2>/dev/null); then
      probe_ran=true
      printf '%s\n' "$OUT" | grep -cwF -- "$EXPECTED" >/dev/null && { nic_ok=true; break; }
    fi
  done
fi
# (4) Exactly one event, mutually exclusive and total.
if [ "$nic_ok" = true ]; then
  soleur-boot-emit private_nic_ready info
elif [ "$probe_ran" = false ]; then
  soleur-boot-emit private_nic_probe_fault warning
else
  soleur-boot-emit private_nic_timeout warning
fi
exit 0
NICEOF
chmod 0755 /usr/local/bin/soleur-wait-nic

# Completion breadcrumb (#6090): the SINGLE signal distinguishing "died IN bootstrap"
# (emit_fail names a bootstrap stage) from "bootstrap COMPLETED, died downstream" (this
# breadcrumb present + a later cloud-init stage fatal). Fail-open via _sentry_emit.
STAGE=bootstrap_complete
_sentry_emit "$(printf '{"message":"soleur-host-bootstrap complete","level":"info","tags":{"stage":"bootstrap_complete","host_id":"%s","region":"bootstrap"}}' "$HOST_ID")"

# ---------------------------------------------------------------------------
# Vector observability shipper — UNGATED web-host path (#6396). ADR-100 moved
# scheduling off the web host (web_colocate_inngest default false), so a fresh
# web host installs NO Vector via the inngest path and ships NO logs. This
# decouples the shipper: stage the baked config here (SEED is rm -rf'd after
# bootstrap), then author /usr/local/bin/soleur-vector-install for the ungated,
# fail-open, timeout-bounded end-of-cloud-init run (AFTER the app binds :80/:3000,
# so observing the boot can NEVER break serving). Same journald/host_metrics data
# class already ships from the inngest source — no new processor.
#
# The STAGING below is under `set -e` + emit_fail ON PURPOSE: vector.toml is a
# hash-verified baked file (host_scripts_content_hash gate), so its absence is a
# coherence violation (fail-closed, like every other baked asset). The RUNTIME
# install (binary download, unit start) is where fail-open lives — see the helper.
STAGE=vector_stage; FAILED_FILE=vector.toml
mkdir -p /opt/soleur /etc/vector
# Persist the shared config with @@HOST_NAME@@ resolved to THIS host's TF-injected server
# name (SOLEUR_HOST_NAME, passed by cloud-init). Distinct per host so web-1/web-2 do not
# collapse into one host_name in the shared Better Stack source 2457081.
sed "s|@@HOST_NAME@@|${SOLEUR_HOST_NAME:-$(hostname)}|g" "$SEED/vector.toml" > /opt/soleur/vector.toml

STAGE=vector_install_author; FAILED_FILE=soleur-vector-install
cat > /usr/local/bin/soleur-vector-install <<'VINEOF'
#!/bin/sh
# Fail-open Vector installer for the ungated web-host path (#6396). Invoked once at
# end-of-cloud-init as `timeout 60 sh -c 'soleur-vector-install' || true`, AFTER the app
# container binds :80/:3000. Vector is observability, NEVER serving-critical: EVERY step
# here is swallowed (the outer ( set +e … ) || true), so a slow/failed fetch or unit start
# can never wedge the boot. Idempotent: version-pinned + sha-verified + skip-on-match.
( set +e
  # Pin MUST stay in lockstep with vector.tf locals (vector_version / vector_sha256[_arm64]);
  # soleur-host-bootstrap-observability.test.sh AC22 asserts byte-identity vs vector.tf.
  VECTOR_VERSION="0.43.1"
  case "$(uname -m)" in
    x86_64|amd64)  VEC_TRIPLE="x86_64-unknown-linux-musl";  VEC_SHA="8a3cc62d18ec88bb8433159d1d3455d3c77fefff73ce46d4f8cc464e100f65f1" ;;
    aarch64|arm64) VEC_TRIPLE="aarch64-unknown-linux-musl"; VEC_SHA="365bab73244780083eb95b3e42161a9179f23a0811ffa6180f613c3af06ed8e6" ;;
    *) echo "soleur-vector-install: unsupported arch $(uname -m); skipping" >&2; exit 0 ;;
  esac
  BIN=/usr/local/bin/vector
  VERFILE=/var/lib/vector/version
  CFG=/etc/vector/vector.toml
  UNIT=/etc/systemd/system/vector.service

  # #6396: on a (deprecated) web_colocate_inngest=true host the inngest path already installed +
  # started an inngest-OWNED vector.service (host_name=soleur-inngest-prd,
  # EnvironmentFile=/etc/default/inngest-server). Do NOT clobber it — the two Vector paths are
  # made mutually exclusive by THIS runtime guard, not by runcmd ordering (a template gate can't
  # negate the string-"false" rollback value cleanly). Default hosts (colocate=false) have no
  # such unit, so the web install proceeds.
  if [ -f "$UNIT" ] && grep -q '/etc/default/inngest-server' "$UNIT" 2>/dev/null; then
    echo "soleur-vector-install: inngest-owned vector.service present; skipping web install" >&2
    exit 0
  fi

  [ -f /opt/soleur/vector.toml ] || { echo "soleur-vector-install: staged config missing; skipping" >&2; exit 0; }
  mkdir -p /etc/vector /var/lib/vector
  install -m 0644 /opt/soleur/vector.toml "$CFG"
  chown -R deploy:deploy /var/lib/vector 2>/dev/null || true

  cur=""; [ -f "$VERFILE" ] && cur="$(cat "$VERFILE" 2>/dev/null)"
  if [ "$cur" != "$VECTOR_VERSION" ] || [ ! -x "$BIN" ]; then
    tmp="$(mktemp -d)" || exit 0
    url="https://packages.timber.io/vector/${VECTOR_VERSION}/vector-${VECTOR_VERSION}-${VEC_TRIPLE}.tar.gz"
    if curl -fsSL --max-time 120 -o "$tmp/v.tgz" "$url"; then
      got="$(sha256sum "$tmp/v.tgz" | awk '{print $1}')"
      if [ "$got" = "$VEC_SHA" ]; then
        if tar -xzf "$tmp/v.tgz" -C "$tmp" && install -m 0755 "$tmp/vector-${VEC_TRIPLE}/bin/vector" "$BIN"; then
          printf '%s\n' "$VECTOR_VERSION" > "$VERFILE"
        fi
      else
        echo "soleur-vector-install: sha mismatch (exp $VEC_SHA got $got); skipping" >&2
      fi
    fi
    rm -rf "$tmp"
  fi
  [ -x "$BIN" ] || { echo "soleur-vector-install: vector binary absent; skipping unit" >&2; exit 0; }

  # Web-host unit — DOPPLER_TOKEN comes from /etc/default/webhook-deploy (present on EVERY web
  # host), NOT /etc/default/inngest-server (inngest-only). Without it `doppler run` has no token
  # → Vector never starts → fail-open masks it → silent absent host_name source (spec-flow P0).
  # Project is always `soleur` for a web host (dev!=prd; web reads --config prd).
  # doppler is resolved via `command -v` (NOT a hardcoded /usr/bin/doppler): on the web host the
  # doppler CLI is tarball-installed to /usr/local/bin (cloud-init.yml), NOT /usr/bin — every
  # sibling web-host unit (cron-egress-firewall.service etc.) uses this same resolution to avoid
  # a 203/EXEC crash-loop. Fail-open else-branch: if doppler/token is somehow absent, exec vector
  # directly (it starts but the Better Stack sink 401s — ships nothing — rather than crash-looping).
  cat > "$UNIT" <<'UNITEOF'
[Unit]
Description=Vector observability shipper (journald + host_metrics -> Better Stack Logs)
After=network-online.target docker.service
Wants=network-online.target
# DELIBERATELY UNCONDITIONED (#10078, CTO ruling): no ConditionPathExists on
# /etc/default/webhook-deploy — it is written unconditionally by cloud-init before
# this unit's first start, so absence is a real fault, not benign ordering. A
# skipped Type=simple shipper never re-evaluates the condition (no self-heal):
# the RestartSec=10 crash-loop is the designed signal, and ingest-side darkness
# stays the Better Stack detector either way.

[Service]
Type=simple
EnvironmentFile=/etc/default/webhook-deploy
ExecStart=/bin/sh -c 'D="$(command -v doppler || true)"; if [ -n "$D" ] && [ -n "$DOPPLER_TOKEN" ]; then exec "$D" run --project soleur --config prd -- /usr/local/bin/vector --config /etc/vector/vector.toml; else exec /usr/local/bin/vector --config /etc/vector/vector.toml; fi'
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
UNITEOF
  systemctl daemon-reload 2>/dev/null || true
  # enable + restart --no-block (NOT enable --now: --now no-ops on an already-running unit and
  # keeps a stale config; --no-block keeps the fail-open install off the serving-latency path).
  systemctl enable vector.service 2>/dev/null || true
  systemctl restart --no-block vector.service 2>/dev/null || true
) || true
exit 0
VINEOF
chmod 0755 /usr/local/bin/soleur-vector-install

# (#6931) The former baked STRUCTURAL /mnt/data mapper gate (soleur-luks-structural-gate) is GONE: it
# was authored here but never invoked by anything, and its crypttab write (a foreign by-label line
# with `luks,nofail`) would have collided with the canonical line the provisioner writes. Its three
# properties — the `docker.service.d` RequiresMountsFor drop-in, the immutable covered mountpoint inode
# and the crypttab declaration — are now owned by /usr/local/bin/workspaces-luks-provision.sh, which
# cloud-init runs BEFORE anything writes under /mnt/data and which is byte-parity-pinned to the SSH
# installer's canonical lines (fresh-boot-parity.test.sh).

# ── Fresh-boot readiness marker (#6459 / #6538 dark-host fix) ──────────────────────────────────
# Author /usr/local/bin/soleur-fresh-boot-ready: a one-shot, Vector-INDEPENDENT readiness marker
# invoked as the LAST first-boot cloud-init item (AFTER the app binds and soleur-vector-install).
# Baked here → 0 user_data cost. Its ABSENCE past its own boot-window = the host booted dark.
STAGE=fresh_boot_ready_author; FAILED_FILE=soleur-fresh-boot-ready
cat > /usr/local/bin/soleur-fresh-boot-ready <<'FRESHREADYEOF'
#!/bin/sh
# SOLEUR_FRESH_BOOT_READY — one-shot fresh-boot readiness marker (#6459 / #6538 dark-host fix).
# Runs as the LAST first-boot cloud-init item, AFTER the app binds :80/:3000 and soleur-vector-install.
# Dual-channel + Vector-INDEPENDENT so absence/not-ready stays observable when Vector is the thing
# that broke (a marker shipped THROUGH Vector would vanish exactly when a dark Vector is the fault):
#   1. curl            → Better Stack Logs (direct, best-effort; the discoverability-test read path)
#   2. soleur-boot-emit → baked-DSN Sentry (always available)
#   3. logger -t       → local journald breadcrumb (on-host `journalctl -t SOLEUR_FRESH_BOOT_READY`)
# OBSERVABILITY marker, NOT a gate: always exits 0 (the app is already up; a poweroff here is worse
# than a loud ready=0). Absence past SOLEUR_FRESH_BOOT_WINDOW_SECONDS = the host booted dark.
set -u
# (#6981) Same two-line guard as soleur-doppler-download, for the same reason: this helper is
# chmod 0755 on PATH and calls `doppler secrets get BETTERSTACK_LOGS_TOKEN` below, and the Doppler
# CLI hard-fails ("Unable to determine home directory") when HOME is unset — BEFORE it reads
# DOPPLER_CONFIG_DIR. Its only current caller is inside runcmd, which now exports HOME, so this is
# belt-and-braces today; it stops the helper being silently non-self-sufficient for the next caller.
# `:=` assigns only when unset or empty, so a caller with a correct HOME (systemd supplies one to
# any unit declaring `User=`) keeps it. The `export` is the load-bearing half — `:=` alone creates a
# SHELL variable, which a child `doppler` process does not inherit.
: "${HOME:=/root}"
export HOME
# Absence-detection deadline (seconds). Derivation — worst-case bounded first-boot span:
# soleur-wait-ready x2 (webhook :9000 + cloudflared) 120s + soleur-wait-nic <=120s + `timeout 180`
# vector install 180s + image-pull budget (web+app+plugin-seed) ~300s + apt/docker install ~120s +
# Hetzner create->runcmd overhead ~60s ~= 900s, plus 240s for the one kernel-settle reboot
# (#12008: kernel + initramfs install ~90s, reboot ~60s, the re-run apt update and runcmd head
# ~90s) = 1140s. fresh-host-boot-trail.sh's DEADLINE is this plus 60s; kernel-currency.test.sh
# pins the two together. Keep any absence-alert period in lockstep.
SOLEUR_FRESH_BOOT_WINDOW_SECONDS=1140
# Path seams (defaults = the real host paths; overridable so the unit test can drive each branch).
WEBHOOK_ENV_FILE="${WEBHOOK_ENV_FILE:-/etc/default/webhook-deploy}"
WORKSPACES_MOUNT="${WORKSPACES_MOUNT:-/mnt/data}"
LUKS_MAPPER="${LUKS_MAPPER:-/dev/mapper/workspaces}"
# token: the Doppler token actually reached the host — fail LOUD (reason=token), never a silent env
# fallback (2026-04-03 doppler-not-installed-env-fallback-outage).
if [ -s "$WEBHOOK_ENV_FILE" ] && grep -q '^DOPPLER_TOKEN=..*' "$WEBHOOK_ENV_FILE" 2>/dev/null; then T=1; else T=0; fi
# vector: the ungated Vector installed AND its unit is active — vector=0 IS the #6538 dark signal.
if command -v vector >/dev/null 2>&1 && systemctl is-active --quiet vector 2>/dev/null; then V=1; else V=0; fi
# volume: the workspace volume is mounted. luks=1 iff the LUKS mapper IS the /mnt/data source (an
# existing-but-unmounted mapper is not LUKS-backed), and luks is GATED: a fresh host whose data
# volume is not on the mapper is not ready (#6931 — the guest-side fresh-boot path,
# workspaces-luks-provision.sh, makes LUKS-from-birth true; ADR-263). luks_arm/escrow are what that
# provisioner recorded (formatted|opened|noop, ok|missing) — REPORTED, not gated: a missing off-host
# header copy pages on its own and is the soak marker's fence, it must not hold an empty standby dark.
# boot_id is DIAGNOSTIC (the boot this row was written on; the verify join is instance-level, since this
# row is per INSTANCE and the probe row per boot, ADR-263); host attributes the direct-curl row (it
# carries no Vector host_name).
if mountpoint -q "$WORKSPACES_MOUNT" 2>/dev/null; then VOL=1; else VOL=0; fi
if [ "$VOL" = 1 ] && [ "$(findmnt -no SOURCE "$WORKSPACES_MOUNT" 2>/dev/null)" = "$LUKS_MAPPER" ]; then LUKS=1; else LUKS=0; fi
LUKS_ARM_FILE="${LUKS_ARM_FILE:-/run/soleur/workspaces-luks-arm}"
ARM=$(sed -n 's/^luks_arm=\(formatted\|opened\|noop\)$/\1/p' "$LUKS_ARM_FILE" 2>/dev/null | head -1); [ -n "$ARM" ] || ARM=none
ESC=$(sed -n 's/^escrow=\(ok\|missing\)$/\1/p' "$LUKS_ARM_FILE" 2>/dev/null | head -1); [ -n "$ESC" ] || ESC=none
BOOT_ID=$(tr 'A-F' 'a-f' 2>/dev/null < "${BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}" | tr -cd '0-9a-f-' | head -c 36); [ -n "$BOOT_ID" ] || BOOT_ID=unknown
# The Terraform host name (spliced by the bootstrap, like soleur-boot-emit's): the verify leg joins on it
# EXACTLY, so an OS hostname that differs from it must not decide the value. Unspliced -> the kernel name.
HOST='@@SOLEUR_HOST_NAME@@'
case "$HOST" in @@*) HOST="" ;; esac
[ -n "$HOST" ] || HOST=$(hostname 2>/dev/null)
HOST=$(printf '%s' "$HOST" | tr -cd 'A-Za-z0-9.-' | head -c 63); [ -n "$HOST" ] || HOST=unknown
# kernel (#12008): the running kernel IS the one the installed linux-image-generic points to — what
# cloud-init's kernel-settle reboot makes true at birth (ADR-326). GATED; an empty or unreadable
# target is never a match.
KT=$(dpkg-query -W -f='${Depends}' linux-image-generic 2>/dev/null | grep -o 'linux-image-[0-9][^ ,]*' | head -1 | cut -c13-)
if [ -n "$KT" ] && [ "$KT" = "$(uname -r 2>/dev/null)" ]; then K=1; else K=0; fi
READY=0; REASON=none
if [ "$T" = 1 ] && [ "$V" = 1 ] && [ "$VOL" = 1 ] && [ "$LUKS" = 1 ] && [ "$K" = 1 ]; then
  READY=1
elif [ "$T" != 1 ]; then REASON=token
elif [ "$V" != 1 ]; then REASON=vector
elif [ "$VOL" != 1 ]; then REASON=volume
elif [ "$LUKS" != 1 ]; then REASON=luks
else REASON=kernel
fi
LINE="SOLEUR_FRESH_BOOT_READY ready=$READY stage=cloud_init_complete token=$T vector=$V volume=$VOL luks=$LUKS luks_arm=$ARM escrow=$ESC boot_id=$BOOT_ID host=$HOST reason=$REASON boot_window_s=$SOLEUR_FRESH_BOOT_WINDOW_SECONDS kernel=$K"
# (3) local journald breadcrumb — free, no Better Stack quota (deliberately NOT in the Vector
# SYSLOG_IDENTIFIER allowlist; Better Stack delivery is the direct curl below, not via Vector).
logger -t SOLEUR_FRESH_BOOT_READY "$LINE" 2>/dev/null || true
# (1) Better Stack Logs direct-curl — best-effort, gated on BOTH creds (an unprovisioned host
# degrades to Sentry-only, never aborts). Double-post mirrors web-private-nic-guard.
# Token: prefer an injected env var, else fetch from Doppler HERE (baked -> 0 user_data; mirrors the
# soleur-boot-emit baked-DSN + doppler-fallback shape). `|| true` so a doppler hiccup never aborts.
TOKEN="${BETTERSTACK_LOGS_TOKEN:-}"
[ -n "$TOKEN" ] || TOKEN=$(doppler secrets get BETTERSTACK_LOGS_TOKEN --plain --raw --project soleur --config prd 2>/dev/null || true)
INGEST_URL="${BETTERSTACK_INGEST_URL:-}"
# (#7797) The bearer goes only to the one Better Stack source it belongs to (the same literal as
# zot-registry.tf local.betterstack_logs_ingest_url). Any other value skips this channel and keeps
# Sentry, like an unprovisioned host; the marker must never abort.
readonly INGEST_URL_PINNED="https://s2457081.eu-fsn-3.betterstackdata.com/"
# (#9597) The bearer rides curl's STDIN config channel, never its argument list (readable by every
# local user via /proc/<pid>/cmdline). A token with a newline, quote or space would inject a config
# directive, so it is shape-checked first. POSIX sh: no `local`, so the C-locale pin lives in a
# subshell body, and the pipe form below stands in for the process substitution /bin/sh lacks.
bearer_ok() ( LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac )
# A skipped or failed direct POST is NOT silent: this row is one of the soak marker's two inputs, and its
# absence reads as "not live yet". It raises a distinct WARNING stage whose Sentry detail carries the same
# joinable fields the row would have (reason, luks_arm, escrow, boot_id); the row grammar is unchanged.
DDIR="${SOLEUR_STAGE_DETAIL_DIR:-/run/soleur-stage-detail.d}"
detail() { # <stage> <text>: the per-stage detail channel soleur-boot-emit reads
  [ -d "$DDIR" ] || mkdir -m 700 "$DDIR" 2>/dev/null || true
  printf '%s' "$2" > "$DDIR/$1" 2>/dev/null || true
}
BS_WHY=""
if [ -n "$TOKEN" ] && [ "$INGEST_URL" = "$INGEST_URL_PINNED" ] && bearer_ok "$TOKEN"; then
  post() { printf 'header = "Authorization: Bearer %s"\n' "$TOKEN" | curl --disable --noproxy '*' -fsS -m 10 --config - -H 'Content-Type: application/json' "$INGEST_URL" --data-raw "{\"message\":\"$LINE\"}" >/dev/null 2>&1; }
  post || post || { BS_WHY=post_failed; echo "[fresh-boot-ready] Better Stack egress FAILED: $LINE" >&2; }
elif [ -n "$TOKEN" ] && [ "$INGEST_URL" = "$INGEST_URL_PINNED" ]; then
  # Pinned destination, but the token failed the shape check: SKIP-AND-REPORT, never fail-stop
  # (this runs under set -e from cloud-init and sits above the dark-host detector). It is reported
  # as its own reason, not misread as an unpinned URL.
  BS_WHY=bad_token_shape
  echo "[fresh-boot-ready] refusing a Better Stack token that failed the shape check; Sentry only" >&2
elif [ -n "$TOKEN" ] && [ -n "$INGEST_URL" ]; then
  BS_WHY=unpinned_url
  echo "[fresh-boot-ready] refusing to send the Better Stack token to an unpinned destination; Sentry only" >&2
elif [ -z "$TOKEN" ]; then BS_WHY=no_token
else BS_WHY=no_url
fi
if [ -n "$BS_WHY" ]; then
  detail fresh_boot_ready_bs_egress "reason=$BS_WHY luks_arm=$ARM escrow=$ESC boot_id=$BOOT_ID"
  soleur-boot-emit fresh_boot_ready_bs_egress warning
fi
# (2) Sentry — always. ready -> info breadcrumb; not-ready -> fatal (the stage names the unmet field, the
# detail carries the whole field set so the page needs no second lookup).
if [ "$READY" = 1 ]; then
  detail fresh_boot_ready "token=$T vector=$V volume=$VOL luks=$LUKS luks_arm=$ARM escrow=$ESC boot_id=$BOOT_ID kernel=$K"
  soleur-boot-emit fresh_boot_ready info
else
  detail "fresh_boot_not_ready_$REASON" "token=$T vector=$V volume=$VOL luks=$LUKS luks_arm=$ARM escrow=$ESC boot_id=$BOOT_ID kernel=$K"
  soleur-boot-emit "fresh_boot_not_ready_$REASON" fatal
fi
exit 0
FRESHREADYEOF
# (#6931) splice the Terraform host name into the readiness marker (same non-`/` delimiter idiom as above).
sed -i "s|@@SOLEUR_HOST_NAME@@|${SOLEUR_HOST_NAME:-}|" /usr/local/bin/soleur-fresh-boot-ready
chmod 0755 /usr/local/bin/soleur-fresh-boot-ready

# Sentinel LAST: extraction + install proven complete. The terminal `docker run` block gates
# on this file; without it the host poweroffs (fail-closed) instead of serving with an
# unconfigured egress firewall / missing deploy scripts.
trap - EXIT
: > /run/soleur-hostscripts.ok
