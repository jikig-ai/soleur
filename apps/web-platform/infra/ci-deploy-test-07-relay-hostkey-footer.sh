# shellcheck shell=bash
set -euo pipefail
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
    timeout 120 node "$PE_DIR/srv.js" "$PE_DIR" "${PE_M%%:*}" "$((PE_PORT_BASE + ${PE_M##*:}))" >/dev/null 2>&1 &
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
    PE_GOT=""; PE_JS_RC=0
    PE_GOT="$(pe_js "$PE_P" "$PE_PEM")" || PE_JS_RC=$?
    if [[ "$PE_JS_RC" -ne 0 ]]; then
      PE_OK=0; PE_MSG+=" [want $PE_WANT probe rc=$PE_JS_RC got '$PE_GOT' (port +$((PE_P - PE_PORT_BASE)))]"
    else
      [[ "$PE_GOT" == "$PE_WANT" ]] || { PE_OK=0; PE_MSG+=" [want $PE_WANT got '$PE_GOT' (port +$((PE_P - PE_PORT_BASE)))]"; }
    fi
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

echo ""
echo "--- #13311 / ADR-337 CTO T2: blocking KB semantic canary probe (Layer 6) ---"
# Promoted from dark-launch non-blocking to deploy-blocking after #13455 72h OOM soak passed.
# Blocking failures set CANARY_FAIL_REASON="canary_kb_semantic_probe_failed" and tear down only
# soleur-web-platform-canary (skipping run_sdk_bash_smoke). Pre-Stage-3 probe_absent (pre_rc != 0)
# and #4941 infra exit codes (124/125/126/127/137/143 -> verdict=infra_error) stay non-blocking.
kb_deploy() {
  local d out
  d="$(mktemp -d)"
  if out="$(
    # shellcheck disable=SC2030,SC2031 # subshell-local exports for run_deploy_traced mocks
    export CI_DEPLOY_STATE="$d/state" MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt" \
      MOCK_DOCKER_STOPRM_LOG="$d/stoprm.log" MOCK_EXEC_ALL_LOG="$d/exec-all.log" \
      MOCK_SMOKE_LOG="$d/smoke.log"
    # shellcheck disable=SC2163 # each kv is a VAR=value pair, exported as such
    for kv in "$@"; do export "$kv"; done
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  )"; then
    KB_RC=0
  else
    KB_RC=$?
  fi
  KB_REASON="$(jq -r '.reason' "$d/state" 2>/dev/null || true)"
  KB_EXIT_CODE="$(jq -r '.exit_code' "$d/state" 2>/dev/null || true)"
  KB_TRACE="$(printf '%s\n' "$out" | { grep '^DOCKER_TRACE:' || true; } | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//')"
  KB_LOG="$(cat "$d/logger.txt" 2>/dev/null || true)"
  KB_STOPRM="$(cat "$d/stoprm.log" 2>/dev/null || true)"
  KB_EXEC_ALL="$(cat "$d/exec-all.log" 2>/dev/null || true)"
  KB_SMOKE="$(cat "$d/smoke.log" 2>/dev/null || true)"
  rm -rf "$d"
  return 0
}
kb_tls_deploy() {
  local d out ca_b64
  KB_TRACE=""
  KB_STOPRM=""
  d="$(mktemp -d)"
  ca_b64=""
  if [[ "${IL_CERT_OK:-0}" -eq 1 && -n "${IL_GOOD_B64:-}" ]]; then
    ca_b64="$IL_GOOD_B64"
  elif command -v openssl >/dev/null 2>&1 \
     && openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$d/k.pem" -out "$d/good.pem" -days 30 -subj /CN=kb-il-test \
          -addext subjectAltName=IP:10.0.1.40 -addext basicConstraints=critical,CA:FALSE -addext extendedKeyUsage=serverAuth >/dev/null 2>&1; then
    ca_b64="$(base64 < "$d/good.pem" 2>/dev/null | tr -d '\r\n' || true)"
  fi
  if [[ -z "$ca_b64" ]]; then
    KB_RC=99
    KB_REASON="test_prereq_openssl_missing"
    KB_EXIT_CODE=""
    KB_LOG=""
    KB_EXEC_ALL=""
    KB_SMOKE=""
    rm -rf "$d"
    return 0
  fi
  printf 'KEY=value\nDOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nDOPPLER_ENVIRONMENT=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\nINNGEST_LINK_TLS=1\nINNGEST_TLS_CA=%s\n' \
    "$ca_b64" > "$d/prd.env"
  : > "$d/il.runs"
  if out="$(
    # shellcheck disable=SC2030,SC2031 # subshell-local exports for run_deploy mocks
    export INNGEST_LINK_DIR="$d/inngest-link" MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_CANARY=1 \
      MOCK_IL_RUN_LOG="$d/il.runs" MOCK_GAK_PRD_BODY="$d/prd.env" \
      CI_DEPLOY_STATE="$d/state" MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt" \
      MOCK_EXEC_ALL_LOG="$d/exec-all.log" MOCK_SMOKE_LOG="$d/smoke.log"
    # shellcheck disable=SC2163 # each kv is a VAR=value pair, exported as such
    for kv in "$@"; do export "$kv"; done
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  )"; then
    KB_RC=0
  else
    KB_RC=$?
  fi
  KB_REASON="$(jq -r '.reason' "$d/state" 2>/dev/null || true)"
  KB_EXIT_CODE="$(jq -r '.exit_code' "$d/state" 2>/dev/null || true)"
  KB_LOG="$(cat "$d/logger.txt" 2>/dev/null || true)"
  KB_EXEC_ALL="$(cat "$d/exec-all.log" 2>/dev/null || true)"
  KB_SMOKE="$(cat "$d/smoke.log" 2>/dev/null || true)"
  rm -rf "$d"
  return 0
}
kb_check() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == ok ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $1"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $1 (rc=${KB_RC:-?} exit_code=${KB_EXIT_CODE:-?} reason=${KB_REASON:-?} trace=${KB_TRACE:-?} smoke_lines=$(grep -c . <<<"${KB_SMOKE:-}" || true))"
  fi
  return 0
}

KB_STOPRM_CANARY_TWICE="stop soleur-web-platform-canary"$'\n'"rm soleur-web-platform-canary"$'\n'"rm -f soleur-plugin-seed"$'\n'"stop soleur-web-platform-canary"$'\n'"rm soleur-web-platform-canary"

# KB-1: Passing probe promotes, preserves trailing space on verdict=ok, logs blocking=true, and runs smoke.
kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=0
if [[ "$KB_RC" -eq 0 && "$KB_EXIT_CODE" == "0" && "$KB_REASON" == "ok" \
   && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail="* \
   && "$KB_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" \
   && -n "$KB_SMOKE" ]]; then
  kb_check "KB-1 passing probe (verdict=ok): promotes, preserves soak-query prefix, runs smoke" ok
else
  kb_check "KB-1 passing probe (verdict=ok): promotes, preserves soak-query prefix, runs smoke" bad
fi

# KB-2: Blocking failures (rc=1 with fail JSON, rc=2, rc=1 with empty output) refuse promotion,
# tear down only canary, skip smoke, write canary_kb_semantic_probe_failed, and log DEPLOY_ROLLBACK.
for _kb_case in "1:failjson" "2:rc2" "1:empty"; do
  _kb_rc="${_kb_case%%:*}"
  _kb_kind="${_kb_case#*:}"
  _kb_want_detail=""
  if [[ "$_kb_kind" == "empty" ]]; then
    kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 "MOCK_KB_SEMANTIC_PROBE_RC=$_kb_rc" "MOCK_KB_SEMANTIC_PROBE_OUT="
  elif [[ "$_kb_kind" == "failjson" ]]; then
    _kb_want_detail='{"verdict":"fail","code":"E_MODEL_SHA256","message":"integrity mismatch"}'
    kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 "MOCK_KB_SEMANTIC_PROBE_RC=$_kb_rc" \
      "MOCK_KB_SEMANTIC_PROBE_OUT=${_kb_want_detail}"
  else
    _kb_want_detail='{"verdict":"fail","code":"E_FTS5_FAILED"}'
    kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 "MOCK_KB_SEMANTIC_PROBE_RC=$_kb_rc" \
      "MOCK_KB_SEMANTIC_PROBE_OUT=${_kb_want_detail}"
  fi
  _kb_detail_ok=0
  if [[ "$_kb_kind" == "empty" ]]; then
    if grep -qE "KB_SEMANTIC_CANARY_PROBE verdict=fail rc=${_kb_rc} blocking=true detail=$" <<< "$KB_LOG"; then
      _kb_detail_ok=1
    fi
  else
    if grep -qF "KB_SEMANTIC_CANARY_PROBE verdict=fail rc=${_kb_rc} blocking=true detail=${_kb_want_detail}" <<< "$KB_LOG"; then
      _kb_detail_ok=1
    fi
  fi
  if [[ "$KB_RC" -eq 1 && "$KB_EXIT_CODE" == "1" && "$KB_REASON" == "canary_kb_semantic_probe_failed" \
     && "$KB_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm" \
     && "$KB_STOPRM" == "$KB_STOPRM_CANARY_TWICE" \
     && -z "$KB_SMOKE" \
     && "$_kb_detail_ok" -eq 1 \
     && "$KB_LOG" == *"DEPLOY_ROLLBACK: canary failed for "*" (reason=canary_kb_semantic_probe_failed)"* ]]; then
    kb_check "KB-2 blocking failure (${_kb_kind}, rc=${_kb_rc}): canary_kb_semantic_probe_failed, canary-only teardown, smoke skipped" ok
  else
    kb_check "KB-2 blocking failure (${_kb_kind}, rc=${_kb_rc}): canary_kb_semantic_probe_failed, canary-only teardown, smoke skipped" bad
  fi
done
unset _kb_case _kb_rc _kb_kind _kb_want_detail _kb_detail_ok

# KB-3: Pre-Stage-3 rollback image (probe_absent: pre_rc=1 and pre_rc=124) stays non-blocking and skips node.
for _kb_abs in 1 124; do
  kb_deploy "MOCK_KB_SEMANTIC_PROBE_ABSENT=$_kb_abs" MOCK_KB_SEMANTIC_PROBE_RC=1
  if [[ "$KB_RC" -eq 0 && "$KB_EXIT_CODE" == "0" && "$KB_REASON" == "ok" \
     && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${_kb_abs} non_blocking=true"* \
     && "$KB_EXEC_ALL" != *"node /app/scripts/kb-semantic-canary-probe.mjs"* \
     && "$KB_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" ]]; then
    kb_check "KB-3 probe_absent (pre_rc=${_kb_abs}): non-blocking rollback safety, node exec skipped" ok
  else
    kb_check "KB-3 probe_absent (pre_rc=${_kb_abs}): non-blocking rollback safety, node exec skipped" bad
  fi
done
unset _kb_abs

# KB-4: All six #4941 infrastructure exit codes (124/125/126/127/137/143) log verdict=infra_error non-blocking.
for _kb_irc in 124 125 126 127 137 143; do
  kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 "MOCK_KB_SEMANTIC_PROBE_RC=$_kb_irc" \
    "MOCK_KB_SEMANTIC_PROBE_OUT=infra-fault-rc-${_kb_irc}"
  if [[ "$KB_RC" -eq 0 && "$KB_EXIT_CODE" == "0" && "$KB_REASON" == "ok" \
     && "$KB_LOG" != *"DEPLOY_ROLLBACK"* \
     && "$KB_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" ]] \
     && grep -qF "KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=${_kb_irc} non_blocking=true detail=infra-fault-rc-${_kb_irc}" <<< "$KB_LOG"; then
    kb_check "KB-4 #4941 infra exit code rc=${_kb_irc}: verdict=infra_error, non-blocking, promotes cleanly" ok
  else
    kb_check "KB-4 #4941 infra exit code rc=${_kb_irc}: verdict=infra_error, non-blocking, promotes cleanly" bad
  fi
done
unset _kb_irc

# KB-5: Runtime ordering: inngest_link_canary_check -> run_kb_semantic_canary_probe -> run_sdk_bash_smoke.
kb_tls_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=0
_kb_l_il="$(printf '%s\n' "$KB_EXEC_ALL" | { grep -n 'inngest_link_canary' || true; } | tail -n 1 | cut -d: -f1)"
_kb_l_kb="$(printf '%s\n' "$KB_EXEC_ALL" | { grep -n 'kb-semantic-canary-probe.mjs' || true; } | head -n 1 | cut -d: -f1)"
_kb_l_sm="$(printf '%s\n' "$KB_EXEC_ALL" | { grep -n 'sdk-bash-probe.mjs' || true; } | head -n 1 | cut -d: -f1)"
if [[ "$KB_RC" -eq 0 && "$KB_REASON" == "ok" \
   && -n "$_kb_l_il" && -n "$_kb_l_kb" && -n "$_kb_l_sm" \
   && "$_kb_l_il" -lt "$_kb_l_kb" && "$_kb_l_kb" -lt "$_kb_l_sm" ]]; then
  kb_check "KB-5 runtime ordering: inngest_link_canary (${_kb_l_il}) < kb-semantic-canary-probe (${_kb_l_kb}) < sdk-bash-probe (${_kb_l_sm})" ok
else
  kb_check "KB-5 runtime ordering: inngest_link_canary (${_kb_l_il:-?}) < kb-semantic-canary-probe (${_kb_l_kb:-?}) < sdk-bash-probe (${_kb_l_sm:-?})" bad
fi
unset _kb_l_il _kb_l_kb _kb_l_sm

# KB-6: Upstream inngest_link_canary_check failure short-circuits before run_kb_semantic_canary_probe.
kb_tls_deploy MOCK_IL_NEG=inngest_link_canary_neg=accepted MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=1
if [[ "$KB_RC" -eq 1 && "$KB_REASON" == "canary_inngest_link_failed" \
   && "$KB_EXEC_ALL" != *"kb-semantic-canary-probe.mjs"* ]]; then
  kb_check "KB-6 upstream gate failure short-circuit: inngest_link failure skips kb-semantic probe and preserves reason" ok
else
  kb_check "KB-6 upstream gate failure short-circuit: inngest_link failure skips kb-semantic probe and preserves reason" bad
fi

# KB-7: Realistic 2-line Node 22 ExperimentalWarning stderr merged via 2>&1 on rc=0 collapses to one line and preserves full JSON payload.
_kb_warn_l1='(node:42) ExperimentalWarning: SQLite is an experimental feature and might change at any time'
_kb_warn_l2='(Use `node --trace-warnings ...` to show where the warning was created)'
_kb_warn_json='{"verdict":"ok","files":5,"transformersResolved":true,"sqliteFts5":true,"rssMiB":12.4}'
kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=0 \
  "MOCK_KB_SEMANTIC_PROBE_OUT=${_kb_warn_l1}"$'\n'"${_kb_warn_l2}"$'\n'"${_kb_warn_json}"
_kb_want_flat="KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=${_kb_warn_l1} ${_kb_warn_l2} ${_kb_warn_json}"
_kb_ok_lines="$(printf '%s\n' "$KB_LOG" | { grep -cF "$_kb_want_flat" || true; })"
if [[ "$KB_RC" -eq 0 && "$KB_REASON" == "ok" && "$_kb_ok_lines" -eq 1 ]]; then
  kb_check "KB-7 Node 22 ExperimentalWarning 2-line stderr on rc=0: collapses to single line and preserves full JSON payload" ok
else
  kb_check "KB-7 Node 22 ExperimentalWarning 2-line stderr on rc=0: collapses to single line and preserves full JSON payload" bad
fi
unset _kb_warn_l1 _kb_warn_l2 _kb_warn_json _kb_want_flat _kb_ok_lines

# KB-8: Static source & isolation pins on comment-stripped ci-deploy.sh.
_kb_src_ok="$(python3 - "$DEPLOY_SCRIPT" <<'PYKB8'
import re, sys

with open(sys.argv[1], encoding="utf-8") as fh:
    lines = fh.read().splitlines()

def strip_inline_comment(line: str) -> str:
    if re.match(r'^\s*#', line):
        return ""
    in_sq = False
    in_dq = False
    esc = False
    for idx, ch in enumerate(line):
        if esc:
            esc = False
            continue
        if ch == '\\' and not in_sq:
            esc = True
            continue
        if ch == "'" and not in_dq:
            in_sq = not in_sq
        elif ch == '"' and not in_sq:
            in_dq = not in_dq
        elif ch == '#' and not in_sq and not in_dq and (idx == 0 or line[idx - 1].isspace()):
            return line[:idx].rstrip()
    return line

code = [strip_inline_comment(l) for l in lines]

blocking_calls = [i + 1 for i, l in enumerate(code) if re.match(r'^\s*if \[\[ "\$CANARY_HEALTHY" == "true" \]\] && ! run_kb_semantic_canary_probe; then\s*$', l)]
all_kb_refs = [i + 1 for i, l in enumerate(code) if re.search(r'\brun_kb_semantic_canary_probe\b', l)]
or_true_calls = [i + 1 for i, l in enumerate(code) if re.search(r'\brun_kb_semantic_canary_probe\b.*\|\|\s*true', l)]
inngest_calls = [i + 1 for i, l in enumerate(code) if re.match(r'^\s*if \[\[ "\$CANARY_HEALTHY" == "true" \]\] && ! inngest_link_canary_check; then\s*$', l)]
smoke_calls = [i + 1 for i, l in enumerate(code) if re.match(r'^\s*run_sdk_bash_smoke \|\| true\s*$', l)]

fn_start = next((i for i, l in enumerate(code) if re.match(r'^run_kb_semantic_canary_probe\(\)\s*\{', l)), None)
fn_end = next((i for i in range(fn_start + 1, len(code)) if re.match(r'^\}\s*$', code[i])), None) if fn_start is not None else None
fn_body = "\n".join(code[fn_start:fn_end + 1]) if fn_start is not None and fn_end is not None else ""

exec_lines = [l for l in fn_body.splitlines() if "docker exec" in l]
next_body_line = code[blocking_calls[0]].strip() if len(blocking_calls) == 1 and blocking_calls[0] < len(code) else ""
ok = (
    len(blocking_calls) == 1
    and next_body_line == "CANARY_HEALTHY=false"
    and len(all_kb_refs) == 2
    and len(or_true_calls) == 0
    and len(inngest_calls) == 1
    and len(smoke_calls) == 1
    and inngest_calls[0] < blocking_calls[0] < smoke_calls[0]
    and 'local ctr="soleur-web-platform-canary"' in fn_body
    and len(exec_lines) == 2
    and all('timeout "$KB_SEMANTIC_CANARY_PROBE_TIMEOUT" docker exec "$ctr"' in l and '200>&-' in l for l in exec_lines)
    and any('env -i PATH=/usr/local/bin:/usr/bin:/bin node "$KB_SEMANTIC_CANARY_PROBE"' in l for l in exec_lines)
    and not re.search(r'soleur-web-platform(?!-canary\b)', fn_body)
)
print("ok" if ok else f"bad:blocking={blocking_calls},body={next_body_line},refs={all_kb_refs},or_true={or_true_calls},inngest={inngest_calls},smoke={smoke_calls},execs={len(exec_lines)}")
PYKB8
)"
if [[ "$_kb_src_ok" == "ok" ]]; then
  kb_check "KB-8 static source & isolation pins (single blocking call, ordering, canary-only, env -i, 200>&-, timeout)" ok
else
  kb_check "KB-8 static source & isolation pins ($_kb_src_ok)" bad
fi
unset _kb_src_ok

# KB-9: Guard mutation self-checks (anchored 2-line fail mutant, #4941 mutant, and probe_absent mutant; verified landed via ! cmp -s).
_kb_mut_dir="$(mktemp -d)"
_kb_mut1="$_kb_mut_dir/ci-deploy-mut1.sh"
_kb_mut2="$_kb_mut_dir/ci-deploy-mut2.sh"
_kb_mut3="$_kb_mut_dir/ci-deploy-mut3.sh"
_kb_mut_prep="$(python3 - "$DEPLOY_SCRIPT" "$_kb_mut1" "$_kb_mut2" "$_kb_mut3" <<'PYKB9'
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    src = fh.read()
needle1 = '  CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"\n  return 1'
repl1 = '  CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"\n  return 0'
needle2 = '    124|125|126|127|137|143)'
repl2 = '    124|125|126|127|143)'
needle3 = '    logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${pre_rc} non_blocking=true" || true\n    return 0'
repl3 = '    logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${pre_rc} non_blocking=true" || true\n    return 1'

if src.count(needle1) != 1 or src.count(needle2) != 1 or src.count(needle3) != 1:
    print(f"missing:{src.count(needle1)}:{src.count(needle2)}:{src.count(needle3)}")
    sys.exit(0)

with open(sys.argv[2], "w", encoding="utf-8") as fh:
    fh.write(src.replace(needle1, repl1, 1))
with open(sys.argv[3], "w", encoding="utf-8") as fh:
    fh.write(src.replace(needle2, repl2, 1))
with open(sys.argv[4], "w", encoding="utf-8") as fh:
    fh.write(src.replace(needle3, repl3, 1))
print("ok")
PYKB9
)"
if [[ "$_kb_mut_prep" == "ok" ]] && ! cmp -s "$DEPLOY_SCRIPT" "$_kb_mut1" && ! cmp -s "$DEPLOY_SCRIPT" "$_kb_mut2" && ! cmp -s "$DEPLOY_SCRIPT" "$_kb_mut3"; then
  # Mutant 1: return 1 -> return 0 on fail branch must produce exact inverse (promotes rc=0/ok despite fail log).
  DEPLOY_SCRIPT="$_kb_mut1" kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=1
  _kb_m1_caught=0
  if [[ "$KB_RC" -eq 0 && "$KB_REASON" == "ok" && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=fail rc=1 blocking=true"* ]]; then _kb_m1_caught=1; fi
  # Mutant 2: dropping 137 from #4941 case must produce exact inverse (blocks rc=1 with canary_kb_semantic_probe_failed).
  DEPLOY_SCRIPT="$_kb_mut2" kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=137
  _kb_m2_caught=0
  if [[ "$KB_RC" -eq 1 && "$KB_REASON" == "canary_kb_semantic_probe_failed" && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=fail rc=137 blocking=true"* ]]; then _kb_m2_caught=1; fi
  # Mutant 3: return 0 -> return 1 on probe_absent branch must produce exact inverse (blocks rc=1 despite probe_absent log).
  DEPLOY_SCRIPT="$_kb_mut3" kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=1 MOCK_KB_SEMANTIC_PROBE_RC=0
  _kb_m3_caught=0
  if [[ "$KB_RC" -eq 1 && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=1 non_blocking=true"* ]]; then _kb_m3_caught=1; fi
  if [[ "$_kb_m1_caught" -eq 1 && "$_kb_m2_caught" -eq 1 && "$_kb_m3_caught" -eq 1 ]]; then
    kb_check "KB-9 guard mutation self-checks (fail return 1->0, dropping 137, probe_absent return 0->1 all produce exact inverse)" ok
  else
    kb_check "KB-9 guard mutation self-checks (m1=${_kb_m1_caught} m2=${_kb_m2_caught} m3=${_kb_m3_caught})" bad
  fi
  unset _kb_m1_caught _kb_m2_caught _kb_m3_caught
else
  kb_check "KB-9 guard mutation self-checks (mutants did not land: ${_kb_mut_prep:-cmp})" bad
fi
rm -rf "$_kb_mut_dir"
unset _kb_mut_dir _kb_mut1 _kb_mut2 _kb_mut3 _kb_mut_prep KB_STOPRM_CANARY_TWICE KB_RC KB_REASON KB_EXIT_CODE KB_TRACE KB_LOG KB_STOPRM KB_EXEC_ALL KB_SMOKE
unset -f kb_deploy kb_tls_deploy kb_check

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
# #13335 (#12857/#13227 plugin-mount gate): 829 -> 834 (+5), PM-1, PM-2 x3 (rc 11/12/13) and PM-3 (the captured check script run
# against fixtures), measured 834/834.
# #13311 / ADR-337 CTO T2 (blocking KB semantic canary probe): 836 (measured on main; 2 rows arrived since 834) -> 853 (+17),
# KB-1, KB-2 x3 (rc=1 failjson, rc=2, rc=1 empty), KB-3 x2 (probe_absent pre_rc 1/124), KB-4 x6 (#4941 exit codes
# 124/125/126/127/137/143), KB-5 (runtime order), KB-6 (upstream short-circuit), KB-7 (Node 22 ExperimentalWarning tolerance),
# KB-8 (static source & isolation pins), KB-9 (anchored mutation self-checks).
# #14081 PR 2a (peer fan-out TLS cutover): 853 (main's floor) -> 869 (this PR's measured total, receipt in mutation-evidence-ws-a.md), T-14081-a..h in test-06 (CA absent, symlink,
# directory, mode 000, self-only no-op, rc table, 403/502+rc56/202+rc28, dial-site census), measured 869 total.
# #14081 PR 2a review fix round: 869 -> 870 (+1), T-14081-i (CA variable unset → the installer's default path, read off
# soleur-host-bootstrap.sh). T-9795-1 now pins the whole argv and T-14081-h became the multi-file dial-site census, both
# in place (+0). 870 is computed from the added row, not yet measured (the full run timed out under host load; the fan-out
# slice of test-06 ran 13/13 in isolation).
# #9250 (shim evidence): 870 -> 873 (+3), SBS-2e precondition, SBS-2e and SBS-2f (a shim_bypassed verdict pages and does not block),
# measured 873/873.
# #9250 (soak restart): 873 -> 874 (+1), SBS-6d (a pass under the old ledger stamp does not count), measured 874/874.
# #14551 (gate for a bypassed shim, shipped disarmed): 874 -> 892 (+18), SBS-13a, SBS-13b and SBS-13c for seven verdict classes each,
# SBS-13d, SBS-13e and SBS-13f.
# A root run skips exactly the T-14081-d mode-000 row (CI_DEPLOY_ROOT_SKIPS, set in test-06), so the floor drops by
# the rows it SKIPPED, never more.
(( ${CI_DEPLOY_ROOT_SKIPS:-0} <= 1 )) || { printf 'FAIL: CI_DEPLOY_ROOT_SKIPS=%s exceeds the one root-skippable row\n' "$CI_DEPLOY_ROOT_SKIPS"; exit 1; }
CI_DEPLOY_ASSERT_FLOOR=$((892 - ${CI_DEPLOY_ROOT_SKIPS:-0}))
if [[ "$TOTAL" -lt "$CI_DEPLOY_ASSERT_FLOOR" || $((PASS + FAIL)) -ne "$TOTAL" ]]; then
  printf 'FAIL: assertion-count floor: TOTAL=%s (PASS+FAIL=%s), expected TOTAL >= %s and PASS+FAIL == TOTAL — the suite narrowed or a row miscounted.\n' \
    "$TOTAL" "$((PASS + FAIL))" "$CI_DEPLOY_ASSERT_FLOOR"
  exit 1
fi

if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
