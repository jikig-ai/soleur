#!/usr/bin/env bash
# Fresh-host POST-CONTAINER egress-enforcement probe (#5933 item 3).
#
# WHY THIS EXISTS SEPARATELY FROM cron-egress-postapply-assert.sh:
# The sibling post-apply assertion (cron-egress-postapply-assert.sh) is run by the
# web-1 SSH provisioner (terraform_data.cron_egress_firewall, server.tf) and on a
# FRESH host it SKIPS the container probes ("soleur-web-platform not running —
# enforcement probes SKIPPED (fresh-host bootstrap)"), deferring proof to "the next
# apply after deploy". On the cloud-init-only web-2 path there IS no SSH re-apply, so
# that proof never lands — a non-enforcing (inert) container-egress ruleset would serve
# silently. `nft -f` exits 0 on an inert ruleset; only a REAL in-container positive+
# negative probe proves enforcement (#5046 threat). This probe runs at boot AFTER the
# app container starts (invoked from cloud-init.yml's terminal block) and is NOT
# skippable — the container IS up when it runs.
#
# FAIL-CLOSED: on ANY failure (except the xtrace refusal below, exit 78, which is silent by design)
# this script emits a discriminating Sentry event (SSH-free
# root-cause signal, mirroring soleur-host-bootstrap.sh's emit_fail envelope + a
# probe_result tag that names WHICH hypothesis fired) then exits non-zero. The cloud-init
# caller `poweroff -f`s on that non-zero exit, so a host whose container egress is not
# provably enforcing NEVER stays up serving (an open exfil path is worse than an absent
# host — the absence is what the per-host uptime detector, #5933 item 1, pages on). A
# `trap emit_fail EXIT` (disarmed on the clean-success path) also catches an UNANTICIPATED
# errexit abort so it still emits a signal (probe_result=unknown) instead of going dark.
#
# set -e FIRST (same rationale as cron-egress-postapply-assert.sh): a bare `bash script.sh`
# is one shell with no implicit errexit. The enforcement probes capture the curl exit code
# explicitly (`|| rc=$?`) so errexit does not abort before the exit-code discrimination.
set -e
# (#7797) Refuse to run under shell tracing: emit_fail() below mints a credentialed
# Sentry POST and the gateway probe mints a session token — -x would print both.
case "$-" in
  *x*)
    printf '[cron-egress-enforce-probe] refusing to run under xtrace: this script handles a live credential and -x would print it\n' >&2
    exit 78
    ;;
esac

# Refuse to run under xtrace (#7797): emit_fail ACQUIRES credentials at runtime (the Doppler token it
# reads from the deploy-owned /etc/default/webhook-deploy, and the Sentry DSN from `doppler secrets
# get`), so tracing would print them into whatever captures stderr. Unconditional on purpose: a
# `${VAR:+x}` escape hatch would be open by construction, since the credential is not in the
# environment at launch. It tests the STATE (`$-`), so `bash -x`, SHELLOPTS=xtrace and a BASH_ENV
# `set -x` are all caught. Placed BEFORE `trap emit_fail EXIT` so emit_fail's credential steps never
# run under trace and the EXIT trap is not armed when the refusal exits. This exit is deliberately
# SILENT (no Sentry event: emitting needs the DSN, which is what is being protected); the caller
# (cloud-init.yml) powers the host off on any non-zero exit, so a traced fresh-host boot fails closed and
# is observable only by that host's absence (the refusal text reaches stderr only; tracked as #9639).
# emit_fail READS the one DOPPLER_TOKEN line of that deploy-owned file with sed and never sources it
# (#9639 F5), so a `set -x` or any code planted there is data, not executed. The terminal block of
# cloud-init.yml still sources the same file earlier in the boot (recorded on #9639, blocked on #10501).
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

CONTAINER=soleur-web-platform
STAGE=egress-enforce
PROBE_RESULT=unknown
# Strip `"` and `\` (JSON-structural) then any non-printable (newlines/control) BEFORE the
# value is interpolated into the Sentry JSON body — instance-id/hostname is cloud-metadata,
# not attacker-controlled, but a stray backslash/newline would corrupt the event envelope.
HOST_ID=$( (cat /var/lib/cloud/data/instance-id 2>/dev/null || hostname) | tr -d '"\\' | tr -cd '[:print:]' )

# Best-effort SSH-free discriminating signal, byte-compatible (TRANSPORT lines) with the
# soleur-host-bootstrap.sh emit_fail envelope (tags: stage / failed_file / host_id) plus
# a probe_result tag that discriminates ALL competing root-cause hypotheses in ONE event
# (#5933 §2.9.2 blind-surface): negative_fail (under-enforcing = the exfil hole),
# negative_inconclusive (could not prove DROP → fail-closed), positive_fail (over-blocking),
# structure_fail (unit/chain missing), container_absent. DSN via the on-host Doppler token
# written to /etc/default/webhook-deploy. Never fatal. Disarms the EXIT trap first so an
# explicit `emit_fail; exit 1` does not re-fire it, and a clean exit does not emit.
emit_fail() {
  trap - EXIT
  ( set +e
    # Read the one token; never source it (the file is deploy-owned and this runs as root, #9639 F5).
    # Matches the canonical unquoted KEY=VALUE line only (its sole writer is cloud-init.yml); the last one wins, as under sourcing.
    _t=$(sed -n 's/^DOPPLER_TOKEN=//p' /etc/default/webhook-deploy 2>/dev/null | tail -n 1)
    # shellcheck disable=SC2034  # no export on purpose (parity with the old `.`): the doppler child inherits it only when the caller already exported one
    [ -z "$_t" ] || DOPPLER_TOKEN=$_t
    DSN=$(timeout 15 doppler secrets get SENTRY_DSN --plain --project soleur --config prd 2>/dev/null \
          || timeout 15 doppler secrets get NEXT_PUBLIC_SENTRY_DSN --plain --project soleur --config prd 2>/dev/null \
          || true)
    if [ -n "$DSN" ]; then
      KEY=$(printf '%s' "$DSN" | sed -E 's#https://([^@]+)@.*#\1#')
      SHOST=$(printf '%s' "$DSN" | sed -E 's#https://[^@]+@([^/]+)/.*#\1#')
      PROJ=$(printf '%s' "$DSN" | sed -E 's#.*/([0-9]+)$#\1#')
      BODY=$(printf '{"message":"soleur egress-enforce probe failed","level":"fatal","tags":{"stage":"%s","failed_file":"cron-egress-enforce-probe.sh","host_id":"%s","probe_result":"%s"}}' "$STAGE" "$HOST_ID" "$PROBE_RESULT")
      curl -m 10 --retry 3 -sf -X POST "https://$SHOST/api/$PROJ/store/" \
        -H 'Content-Type: application/json' \
        -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=$KEY" \
        -d "$BODY" >/dev/null 2>&1 || true
    fi ) || true
}
trap emit_fail EXIT

# 1. Container readiness — bounded wait (the container starts moments before this runs;
#    a missing container is itself a failure, not a skip, on this path).
# The grep predicates in this script read the whole stream (grep -c, count discarded) so a producer never takes
# EPIPE. It sets no pipefail today; this keeps the exit status identical if one is added or inherited via
# SHELLOPTS. See the header of .claude/hooks/grep-q-pipe-guard.test.sh.
N=0
until docker ps --format '{{.Names}}' | grep -cx "$CONTAINER" >/dev/null; do
  N=$((N + 1))
  if [ "$N" -ge 30 ]; then
    PROBE_RESULT=container_absent
    echo "ASSERT-FAILED: container-absent ($CONTAINER not running within readiness window)"
    emit_fail
    exit 1
  fi
  sleep 2
done

# 2. Structure — the egress chain must be wired and the loader unit active BEFORE trusting
#    the behavioral probes (a missing jump would make the negative probe pass for the wrong
#    reason). `nft`/`systemctl` failures here mean the firewall never came up.
if ! nft list chain ip filter DOCKER-USER 2>/dev/null | grep -c 'jump SOLEUR-EGRESS' >/dev/null; then
  PROBE_RESULT=structure_fail
  echo 'ASSERT-FAILED: docker-user-jump (SOLEUR-EGRESS jump absent from DOCKER-USER)'
  emit_fail
  exit 1
fi
if ! systemctl is-active cron-egress-firewall.service >/dev/null 2>&1; then
  PROBE_RESULT=structure_fail
  echo 'ASSERT-FAILED: firewall-not-active (cron-egress-firewall.service not active)'
  emit_fail
  exit 1
fi

# 3. ENFORCEMENT — the only proof an inert ruleset cannot fake.
#    positive: an allowlisted host is reachable FROM INSIDE the container. `--retry 3` so a
#    transient api.github.com/DNS hiccup at cold boot does not trigger a DESTRUCTIVE
#    poweroff (this is an availability call — retrying does NOT weaken the security property).
if ! docker exec "$CONTAINER" curl -s -o /dev/null --max-time 20 --retry 3 https://api.github.com; then
  PROBE_RESULT=positive_fail
  echo 'ASSERT-FAILED: egress-probe-positive (allowlisted host unreachable from container — over-blocking)'
  emit_fail
  exit 1
fi
echo egress-probe-positive-ok

#    negative: a NON-allowlisted host must be DROPPED. The loader's default rule is nftables
#    `drop` (silent discard), so an ENFORCING ruleset resolves DNS (`time_namelookup > 0`)
#    and then hangs before TCP SYN/ACK (`time_connect == 0`) until --max-time → curl exit 28.
#    Discriminate exit codes AND curl connect/DNS timing (CTO T47c) so ONLY a proven
#    pre-connect timeout counts as "enforcing":
#      - exit 0                             → reachable → ruleset is INERT        → fail-closed poweroff
#      - exit 28 + time_connect > 0         → TCP connected before timeout (INERT)→ fail-closed poweroff
#      - exit 28 + time_namelookup == 0     → DNS hung before SYN (cannot prove   → fail-closed poweroff
#                                              firewall DROP)
#      - exit 28 + time_namelookup > 0 +    → DNS resolved & SYN dropped          → healthy pass
#        time_connect == 0
#      - other (6/7/125/126/malformed)      → DNS/refused/docker-exec/parse err   → INCONCLUSIVE → fail-closed
#    Single-shot on purpose (NO --retry): a retry could mask a real open path.
neg_rc=0
neg_timing=$(docker exec "$CONTAINER" curl -s -o /dev/null --max-time 8 -w '%{time_namelookup}:%{time_connect}' https://example.com) || neg_rc=$?
if [ "$neg_rc" -eq 0 ]; then
  PROBE_RESULT=negative_fail
  echo 'ASSERT-FAILED: egress-probe-negative (ruleset INERT — non-allowlisted host reachable from container)'
  emit_fail
  exit 1
elif [ "$neg_rc" -ne 28 ]; then
  PROBE_RESULT=negative_inconclusive
  echo "ASSERT-FAILED: egress-probe-negative-inconclusive (curl exit $neg_rc != 28/timeout — cannot prove DROP; fail-closed)"
  emit_fail
  exit 1
fi
neg_dns="${neg_timing%%:*}"
neg_connect="${neg_timing#*:}"
if [[ "$neg_timing" != *:* ]] || [[ ! "$neg_dns" =~ ^[0-9]+(\.[0-9]+)?$ ]] || [[ ! "$neg_connect" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
  PROBE_RESULT=negative_inconclusive
  echo "ASSERT-FAILED: egress-probe-negative-inconclusive (malformed curl timing '$neg_timing' — cannot prove DROP; fail-closed)"
  emit_fail
  exit 1
fi
if [[ ! "$neg_connect" =~ ^0(\.0+)?$ ]]; then
  PROBE_RESULT=negative_fail
  echo "ASSERT-FAILED: egress-probe-negative (ruleset INERT — TCP connect succeeded time_connect=$neg_connect before timeout)"
  emit_fail
  exit 1
fi
if [[ "$neg_dns" =~ ^0(\.0+)?$ ]]; then
  PROBE_RESULT=negative_inconclusive
  echo "ASSERT-FAILED: egress-probe-negative-inconclusive (DNS timeout time_namelookup=$neg_dns — cannot prove firewall DROP; fail-closed)"
  emit_fail
  exit 1
fi
echo egress-probe-negative-ok

# 4. Egress gateway (#9534) — fresh-host bring-up is PROVEN, not assumed: the gw
#    container must be up, and a real authenticated CONNECT pair must traverse it
#    (one allow, one deny through the Squid ACLs). The probe mints a one-run
#    session token into the host token dir (revocation = file absence), drives
#    both CONNECTs from INSIDE the app container, and removes the token after.
#    A gateway that cannot reach the metadata-deny path on a fresh host would
#    otherwise dark-launch broken while every monitor stays green.
GW_CONTAINER=soleur-egress-gw
GW_TOKEN_DIR="${EGRESS_GW_TOKEN_DIR:-/var/lib/soleur/egress-tokens}"
if ! grep -qx "$GW_CONTAINER" < <(docker ps --format '{{.Names}}'); then
  PROBE_RESULT=gw_absent
  echo "ASSERT-FAILED: egress-gw-absent ($GW_CONTAINER not running — gateway bootstrap did not land)"
  emit_fail
  exit 1
fi
GW_IP=$(docker inspect "$GW_CONTAINER" -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' 2>/dev/null || true)
case "$GW_IP" in
  ''|*[!0-9.]*)
    PROBE_RESULT=gw_absent
    echo "ASSERT-FAILED: egress-gw-no-ip ($GW_CONTAINER has no derived IP)"
    emit_fail
    exit 1
    ;;
esac
GW_TOK="probe-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
# #11361: the token FILE'S CONTENT must equal the presented username — egress-auth-helper.sh
# answers OK iff `"$user" == "$(<"$TOKDIR/$pass")"`. An empty mint (the `: >` form this line
# was) makes every CONNECT a 407 → gw_allow_fail → poweroff. Byte-parity with the sibling
# mint in `apps/web-platform/infra/cron-egress-resolve.sh` (`printf 'probe' >`).
if ! printf 'probe' > "$GW_TOKEN_DIR/$GW_TOK" 2>/dev/null; then
  PROBE_RESULT=gw_absent
  echo "ASSERT-FAILED: egress-gw-token-dir ($GW_TOKEN_DIR missing or unwritable — token mount did not land)"
  emit_fail
  exit 1
fi
# allow leg: authenticated CONNECT to an allowlisted public host must complete
# (any real upstream HTTP status counts; 000/407 = tunnel failed).
gw_rc=0
GW_CODE=$(docker exec "$CONTAINER" curl -s -o /dev/null \
  --proxy "http://probe:${GW_TOK}@${GW_IP}:8443" \
  --connect-timeout 8 --max-time 15 --retry 2 \
  -w '%{http_code}' https://api.github.com/ 2>/dev/null || true) || gw_rc=$?
if [ "$gw_rc" -ne 0 ] || [ "$GW_CODE" = "000" ] || [ "$GW_CODE" = "407" ]; then
  rm -f "$GW_TOKEN_DIR/$GW_TOK"
  PROBE_RESULT=gw_allow_fail
  echo "ASSERT-FAILED: egress-gw-allow (authenticated CONNECT to api.github.com failed: rc=$gw_rc code=$GW_CODE)"
  emit_fail
  exit 1
fi
echo egress-gw-allow-ok
# deny leg: CONNECT to the instance-metadata IP must be refused BY the proxy
# (rc != 0). A zero exit means the ACL set is broken on this host.
gw_rc=0
docker exec "$CONTAINER" curl -s -o /dev/null \
  --proxy "http://probe:${GW_TOK}@${GW_IP}:8443" \
  --connect-timeout 5 --max-time 10 https://169.254.169.254/ 2>/dev/null || gw_rc=$?
rm -f "$GW_TOKEN_DIR/$GW_TOK"
if [ "$gw_rc" -eq 0 ]; then
  PROBE_RESULT=gw_deny_fail
  echo 'ASSERT-FAILED: egress-gw-deny (CONNECT to 169.254.169.254 NOT refused — deny ACLs broken)'
  emit_fail
  exit 1
fi
echo egress-gw-deny-ok

PROBE_RESULT=ok
trap - EXIT   # disarm: a clean success must NOT emit a fatal event
echo egress-enforce-ok
