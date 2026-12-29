# shellcheck shell=bash
set -euo pipefail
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
  rendered="$(sed -E -e '/^[[:space:]]*%\{[[:space:]]*(if|else|endif)([^%]*)\}[[:space:]]*$/d' -e 's/\$\{jsonencode\([^)]*\)\}/"REDACTED"/g' "$HOOKS_TMPL")"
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
  while IFS= read -r -d '' f; do files+=("$f"); done < <(find "$SCRIPT_DIR" -type f -name '*.sh' ! -name '*.test.sh' ! -name 'ci-deploy-test-*.sh' -print0)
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
