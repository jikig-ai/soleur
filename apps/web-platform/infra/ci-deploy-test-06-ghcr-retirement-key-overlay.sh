# shellcheck shell=bash
set -euo pipefail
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
if [[ "$(cat "$T6428/rc")" == "0" && "$_f2_traces" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" ]] \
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

# #9795 (lint Rule E, #9597) -- fan_out_to_peers must feed the HMAC signature header on curl's
# STDIN config, never its argv (/proc/<pid>/cmdline and `ps` are readable by every local user).
# Executes the real function with a curl stub that APPENDS its argv and its stdin to separate
# files, then pins the request shape (URL, body, content type, one call) and the CORRECT signature.
# #14081 PR 2a (Guard 1): the peer is dialed at https://<peer>:9443 with --proto =https --proto-redir =https --tlsv1.3
# --cacert <pinned CA>, never -k/--insecure and never :9000; the logger stub captures, so the accepted line's
# via=https:9443 suffix is pinned too. The CA is a synthesized PEM-shaped text fixture (the stub never parses it).
FO_FIX="$(mktemp -d)"
FO_ARGV="$FO_FIX/argv"; FO_ARGV0="$FO_FIX/argv0"; FO_STDIN="$FO_FIX/stdin"; FO_LOG="$FO_FIX/log"
: > "$FO_ARGV"; : > "$FO_ARGV0"; : > "$FO_STDIN"; : > "$FO_LOG"
printf '%s\n' '[{"id":"deploy-peer","trigger-rule":{"match":{"type":"payload-hmac-sha256","secret":"fixture-fanout-secret"}}}]' > "$FO_FIX/hooks.json"
printf '%s\n' '-----BEGIN CERTIFICATE-----' 'c3ludGhlc2l6ZWQtZml4dHVyZS1ub3QtYS1jZXJ0aWZpY2F0ZQ==' '-----END CERTIFICATE-----' > "$FO_FIX/ca.pem"
awk '/^fan_out_to_peers\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT" > "$FO_FIX/fn.sh"
FO_PAYLOAD='{"command":"deploy fixture"}'
FO_WANT_SIG="$(printf '%s' "$FO_PAYLOAD" | openssl dgst -sha256 -hmac fixture-fanout-secret | sed 's/.*= //')"
FO_RC=0
(
  set -uo pipefail
  export LOG_TAG=fanout-test SOLEUR_DEPLOY_PEERS="10.9.9.9" SOLEUR_HOOKS_JSON="$FO_FIX/hooks.json" SOLEUR_WEBHOOK_TLS_CA_FILE="$FO_FIX/ca.pem"
  SSH_ORIGINAL_COMMAND="deploy fixture"; ip() { return 0; }; logger() { printf '%s\n' "$*" >> "$FO_LOG"; }
  # A bounded read: a mutant that stops feeding stdin must fail the rows, not hang the suite on the runner's stdin.
  # $FO_ARGV0 keeps every argv token NUL-terminated, so the whole list is compared token by token below (TD-1/SS-3).
  curl() { printf '%s\n' "$*" >> "$FO_ARGV"; printf '%s\0' "$@" >> "$FO_ARGV0"; timeout 2 cat >> "$FO_STDIN" || true; printf 202; }
  # shellcheck disable=SC1091
  source "$FO_FIX/fn.sh"
  fan_out_to_peers
) > /dev/null 2>&1 < /dev/null || FO_RC=$?
# The WHOLE argv must EQUAL this list (nothing varies here: the peer, the CA path and the payload are all fixtures). An
# added flag anywhere (`-s` -> `-sk`, a trailing `--tlsv1.2 --proto =all`) breaks equality.
printf '%s\0' --disable --noproxy '*' -s -o /dev/null -w '%{http_code}' --max-time 30 \
  --proto '=https' --proto-redir '=https' --tlsv1.3 --cacert "$FO_FIX/ca.pem" \
  -X POST "https://10.9.9.9:9443/hooks/deploy-peer" -H "Content-Type: application/json" \
  --config - --data-binary "$FO_PAYLOAD" > "$FO_FIX/want.argv0"
# _t06_argv_forbidden <argv0-file>: prints each forbidden token (empty = clean): -k/--insecure and any short-flag bundle
# carrying k, x or L (-sk, -kL, -x), --proxy/--location/--capath in any spelling, a TLS floor below 1.3, and a
# --proto/--proto-redir whose value is not exactly =https. (Same scan as cat-deploy-state.test.sh's _argv_forbidden.)
_t06_argv_forbidden() {
  local -a t=(); local i
  mapfile -d '' -t t < "$1"
  for i in "${!t[@]}"; do
    case "${t[$i]}" in
      --insecure|--proxy|--proxy=*|--proxy-*|--location|--location-trusted|--capath|--capath=*|--tlsv1|--tlsv1.0|--tlsv1.1|--tlsv1.2|--sslv2|--sslv3|--proto=*|--proto-redir=*|--proto-default*)
        printf '%s ' "${t[$i]}" ;;
      --proto|--proto-redir)
        [[ "${t[$((i + 1))]-}" == "=https" ]] || printf '%s ' "${t[$i]} ${t[$((i + 1))]-}" ;;
    esac
    [[ "${t[$i]}" =~ ^-[A-Za-z]*[kxL][A-Za-z]*$ ]] && printf '%s ' "${t[$i]}"
  done
  return 0
}
_t06_argv_count() {  # _t06_argv_count <argv0-file> <token>: exact-token occurrences
  local -a t=(); local n=0 x
  mapfile -d '' -t t < "$1"
  for x in "${t[@]}"; do [[ "$x" == "$2" ]] && n=$((n + 1)); done
  printf '%s' "$n"
}
FO_FORBID="$(_t06_argv_forbidden "$FO_ARGV0")"
FO_ONCE_BAD=""
for _tok in --proto --proto-redir --tlsv1.3 --cacert; do
  _n="$(_t06_argv_count "$FO_ARGV0" "$_tok")"; [[ "$_n" == 1 ]] || FO_ONCE_BAD+=" $_tok=$_n"
done
printf '%s\0' --disable -sk --proto =all --tlsv1.2 -x http://p:1 -L --capath /x --proxy http://p > "$FO_FIX/bad.argv0"
TOTAL=$((TOTAL + 1))
if [[ -s "$FO_FIX/fn.sh" && "$FO_RC" -eq 0 && "$(wc -l < "$FO_ARGV")" -eq 1 && "${#FO_WANT_SIG}" -eq 64 ]] \
   && cmp -s "$FO_ARGV0" "$FO_FIX/want.argv0" \
   && [[ -z "$FO_FORBID" && -z "$FO_ONCE_BAD" ]] \
   && [[ "$(_t06_argv_forbidden "$FO_FIX/bad.argv0")" == '-sk --proto =all --tlsv1.2 -x -L --capath --proxy ' ]] \
   && ! /usr/bin/grep -qiE 'x-signature|sha256=|[0-9a-f]{64}' "$FO_ARGV" \
   && /usr/bin/grep -qE -- '(^| )--config -( |$)' "$FO_ARGV" \
   && /usr/bin/grep -qE -- '^--disable --noproxy \* ' "$FO_ARGV" \
   && /usr/bin/grep -qF -- '-X POST https://10.9.9.9:9443/hooks/deploy-peer' "$FO_ARGV" \
   && /usr/bin/grep -qF -- '--proto =https ' "$FO_ARGV" \
   && /usr/bin/grep -qF -- '--proto-redir =https ' "$FO_ARGV" \
   && /usr/bin/grep -qE -- '(^| )--tlsv1\.3( |$)' "$FO_ARGV" \
   && /usr/bin/grep -qF -- "--cacert $FO_FIX/ca.pem " "$FO_ARGV" \
   && ! /usr/bin/grep -qE -- '(^| )(-k|--insecure)( |$)' "$FO_ARGV" \
   && ! /usr/bin/grep -qF -- ':9000' "$FO_ARGV" \
   && /usr/bin/grep -qE -- 'FANOUT: peer 10\.9\.9\.9 accepted deploy \(HTTP 202\) via=https:9443$' "$FO_LOG" \
   && /usr/bin/grep -qF -- "-H Content-Type: application/json" "$FO_ARGV" \
   && /usr/bin/grep -qF -- "--data-binary $FO_PAYLOAD" "$FO_ARGV"; then
  PASS=$((PASS + 1)); echo "  PASS: T-9795-1 fan-out: one curl whose WHOLE argv equals the pinned list (no forbidden token: -k/-sk/--insecure, --proxy/-x, -L/--location, --capath, --tlsv1.2, --proto =all; --proto/--proto-redir/--tlsv1.3/--cacert exactly once) to https://<peer>:9443/hooks/deploy-peer with --proto/--proto-redir =https, --tlsv1.3 and --cacert <pinned CA> (no -k/--insecure, no :9000), the JSON body and content type, no signature or 64-hex run in argv, --config - present, transport confined (--disable --noproxy), and the accepted line ends via=https:9443"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9795-1 fan-out argv carries the signature or a 64-hex run, lacks --config -, is not transport-confined, is not TLS 1.3 :9443 against the pinned CA, or the request/log shape is wrong (rc=$FO_RC forbidden=[$FO_FORBID] once=[$FO_ONCE_BAD] argv: $(cut -c1-300 "$FO_ARGV" 2>/dev/null) log: $(cut -c1-120 "$FO_LOG" 2>/dev/null | head -1))"
fi
TOTAL=$((TOTAL + 1))
if [[ "$(cat "$FO_STDIN")" == "header = \"X-Signature-256: sha256=${FO_WANT_SIG}\"" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-9795-2 fan-out: the stdin config is exactly the HMAC-SHA256 of the payload under the hook secret"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-9795-2 fan-out stdin config is not the expected X-Signature-256 header for this payload and secret (stdin: $(cut -c1-140 "$FO_STDIN" 2>/dev/null))"
fi
rm -rf "$FO_FIX"; unset FO_FIX FO_ARGV FO_ARGV0 FO_STDIN FO_LOG FO_RC FO_PAYLOAD FO_WANT_SIG FO_FORBID FO_ONCE_BAD _tok _n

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
# #14081 PR 2a: the CA precheck runs before the secret read, so every row below needs the pinned-CA fixture to reach
# the signer (synthesized PEM-shaped text; the curl stub never parses it).
printf '%s\n' '-----BEGIN CERTIFICATE-----' 'c3ludGhlc2l6ZWQtZml4dHVyZS1ub3QtYS1jZXJ0aWZpY2F0ZQ==' '-----END CERTIFICATE-----' > "$FO99/ca.pem"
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
    export LOG_TAG=fanout-test SOLEUR_DEPLOY_PEERS="10.9.9.9" SOLEUR_HOOKS_JSON="$d/hooks.json" SOLEUR_WEBHOOK_TLS_CA_FILE="$FO99/ca.pem"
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
FO99_E="$FO99_E" FO99_FN="$FO99/fn.sh" FO99_CA="$FO99/ca.pem" bash --noprofile --norc -c '
  set -euo pipefail
  export LOG_TAG=fanout-test SOLEUR_DEPLOY_PEERS=10.9.9.9 SOLEUR_HOOKS_JSON="$FO99_E/hooks.json" SOLEUR_WEBHOOK_TLS_CA_FILE="$FO99_CA"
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

# #14081 PR 2a (Guard 1) -- fan_out_to_peers dials https://<peer>:9443 over TLS 1.3 against the pinned webhook CA. Its order
# is: dormant exit, the non-self peer set (empty = silent no-op), the CA precheck, the secret read, sign, dial. These rows
# EXECUTE the extracted function with a capturing logger, a curl stub that prints a status code and exits with a chosen rc,
# and a jq wrapper that counts calls (the secret is read with jq, so zero jq calls = the secret was never read).
# fot_run <ca_path> <hooks_path> <peers_csv> <self_ip|-> <curl_code> <curl_rc>: one call in a fresh $FOT/run.
# Leaves: rc log curl.argv jq.n.
FOT="$(mktemp -d)"
assert_fixture_dir "$FOT"
awk '/^fan_out_to_peers\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT" > "$FOT/fn.sh"
# Synthesized PEM-shaped text, never a real certificate: the curl stub never parses it.
printf '%s\n' '-----BEGIN CERTIFICATE-----' 'c3ludGhlc2l6ZWQtZml4dHVyZS1ub3QtYS1jZXJ0aWZpY2F0ZQ==' '-----END CERTIFICATE-----' > "$FOT/ca.pem"
jq -n '[{id:"deploy-peer","trigger-rule":{match:{type:"payload-hmac-sha256",secret:"fixture-fanout-secret"}}}]' > "$FOT/hooks.json"
fot_run() {
  local ca="$1" hooks="$2" peers="$3" self="$4" ccode="$5" crc="$6" d="$FOT/run"
  assert_fixture_dir "$d"
  rm -rf "$d"; mkdir -p "$d"
  : > "$d/log"; : > "$d/curl.argv"; : > "$d/jq.n"
  local rc=0
  (
    set -uo pipefail
    export LOG_TAG=fanout-test SOLEUR_DEPLOY_PEERS="$peers" SOLEUR_HOOKS_JSON="$hooks" SOLEUR_WEBHOOK_TLS_CA_FILE="$ca"
    [[ "$ca" != "<unset>" ]] || unset SOLEUR_WEBHOOK_TLS_CA_FILE # (i): the script's own default path applies
    SSH_ORIGINAL_COMMAND="deploy fixture"
    if [[ "$self" == "-" ]]; then
      ip() { return 0; }
    else
      ip() { printf '2: eth1    inet %s/24 brd 10.9.9.255 scope global eth1\n' "$self"; }
    fi
    logger() { printf '%s\n' "$*" >> "$d/log"; }
    jq() { printf 'x\n' >> "$d/jq.n"; command jq "$@"; }
    # The stub reads FOT_STUB_* globals, not fot_run's locals: the function under test declares its own `local code crc`,
    # and bash's dynamic scoping would hand the stub THOSE (crc=0) instead of the row's values.
    FOT_STUB_CODE="$ccode"; FOT_STUB_RC="$crc"
    curl() { printf '%s\n' "$*" >> "$d/curl.argv"; timeout 2 cat > /dev/null || true; printf '%s' "$FOT_STUB_CODE"; return "$FOT_STUB_RC"; }
    # shellcheck disable=SC1091
    source "$FOT/fn.sh"
    fan_out_to_peers
  ) > /dev/null 2>&1 < /dev/null || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}
fot_state() { printf 'rc=%s curl_calls=%s jq_calls=%s log=%s' "$(cat "$FOT/run/rc")" "$(wc -l < "$FOT/run/curl.argv")" \
  "$(wc -l < "$FOT/run/jq.n")" "$(cut -c1-110 "$FOT/run/log" | head -1)"; }

# (a)-(d): an unusable CA file refuses BEFORE the secret read: rc 1, the CA line, zero curl calls, zero jq calls, and the
# (absent) hooks.json is never reached, so the "webhook secret unavailable" line must not appear.
ln -s "$FOT/ca.pem" "$FOT/ca-link.pem"
mkdir "$FOT/ca-dir"
cp "$FOT/ca.pem" "$FOT/ca-000.pem"; chmod 000 "$FOT/ca-000.pem"
for _case in "a|absent|$FOT/no-such-ca.pem" "b|symlink|$FOT/ca-link.pem" "c|directory|$FOT/ca-dir" "d|mode-000|$FOT/ca-000.pem"; do
  IFS='|' read -r _row _label _ca <<< "$_case"
  if [[ "$_row" == d && "$(id -u)" -eq 0 ]]; then
    echo "  SKIP: T-14081-$_row fan-out CA $_label (running as root, which reads any mode)"
    CI_DEPLOY_ROOT_SKIPS=$((CI_DEPLOY_ROOT_SKIPS + 1))
    continue
  fi
  fot_run "$_ca" "$FOT/no-such-hooks.json" "10.9.9.9" - 202 0
  TOTAL=$((TOTAL + 1))
  if [[ "$(cat "$FOT/run/rc")" == "1" && ! -s "$FOT/run/curl.argv" && ! -s "$FOT/run/jq.n" ]] \
     && /usr/bin/grep -qF -- "FANOUT: webhook TLS CA unavailable ($_ca)" "$FOT/run/log" \
     && ! /usr/bin/grep -qF -- 'webhook secret unavailable' "$FOT/run/log"; then
    PASS=$((PASS + 1)); echo "  PASS: T-14081-$_row fan-out with the CA $_label returns 1, logs 'webhook TLS CA unavailable', never calls curl and never reads the secret"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-14081-$_row fan-out with the CA $_label did not refuse before the secret read ($(fot_state))"
  fi
done
chmod 600 "$FOT/ca-000.pem"

# (e) CTO C12: a list naming only this host is a silent no-op even with no CA and no hooks.json (the header's promise).
fot_run "$FOT/no-such-ca.pem" "$FOT/no-such-hooks.json" "10.9.9.5" 10.9.9.5 202 0
TOTAL=$((TOTAL + 1))
if [[ "$(cat "$FOT/run/rc")" == "0" && ! -s "$FOT/run/log" && ! -s "$FOT/run/curl.argv" && ! -s "$FOT/run/jq.n" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-14081-e fan-out with a self-only peer list is a silent no-op (rc 0, no log line, no curl, no secret read) even with no CA and no hooks.json"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-14081-e self-only peer list is not a silent no-op ($(fot_state))"
fi

# (f) Table-driven: a status-less failure (code 000) is tls_error for every rc in the set, unreachable otherwise.
FOT_F_OK=1; FOT_F_MSG=""; FOT_F_N=0
for _case in 35:tls_error 51:tls_error 58:tls_error 59:tls_error 60:tls_error 66:tls_error 77:tls_error 83:tls_error \
             90:tls_error 91:tls_error 56:unreachable 28:unreachable 7:unreachable 6:unreachable; do
  _crc="${_case%%:*}"; _cls="${_case#*:}"
  fot_run "$FOT/ca.pem" "$FOT/hooks.json" "10.9.9.9" - 000 "$_crc"
  FOT_F_N=$((FOT_F_N + 1))
  if [[ "$(cat "$FOT/run/rc")" != "1" || "$(wc -l < "$FOT/run/curl.argv")" -ne 1 ]] \
     || ! /usr/bin/grep -qF -- "FANOUT: peer 10.9.9.9 NOT accepted (HTTP 000 curl_rc=$_crc class=$_cls)" "$FOT/run/log"; then
    FOT_F_OK=0; FOT_F_MSG+=" [rc$_crc want=$_cls $(fot_state)]"
  fi
done
TOTAL=$((TOTAL + 1))
if [[ "$FOT_F_OK" -eq 1 && "$FOT_F_N" -eq 14 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-14081-f fan-out classifies a status-less failure: curl rc 35/51/58/59/60/66/77/83/90/91 log class=tls_error and rc 56/28/7/6 log class=unreachable, each with its curl_rc, and return 1"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-14081-f fan-out TLS/unreachable classification (cases run: $FOT_F_N, want 14):$FOT_F_MSG"
fi

# (g) CTO C14: the status line is the peer's verdict, captured apart from curl's rc. One log line per run, which must
# EQUAL the expected text as a whole line (-x: the accepted line ENDS at via=https:9443; the NOT-accepted line ends
# with its "— deploy-status will surface per-host state" tail).
_fot_tail=" — deploy-status will surface per-host state"
for _case in "g1|403|0|1|FANOUT: peer 10.9.9.9 NOT accepted (HTTP 403 curl_rc=0 class=http)$_fot_tail" \
             "g2|502|56|1|FANOUT: peer 10.9.9.9 NOT accepted (HTTP 502 curl_rc=56 class=http)$_fot_tail" \
             "g3|202|28|0|FANOUT: peer 10.9.9.9 accepted deploy (HTTP 202) via=https:9443"; do
  IFS='|' read -r _row _code _crc _want_rc _want_line <<< "$_case"
  fot_run "$FOT/ca.pem" "$FOT/hooks.json" "10.9.9.9" - "$_code" "$_crc"
  TOTAL=$((TOTAL + 1))
  if [[ "$(cat "$FOT/run/rc")" == "$_want_rc" && "$(wc -l < "$FOT/run/log")" -eq 1 ]] \
     && /usr/bin/grep -qxF -- "-t fanout-test $_want_line" "$FOT/run/log"; then
    PASS=$((PASS + 1)); echo "  PASS: T-14081-$_row fan-out HTTP $_code with curl rc $_crc returns $_want_rc and logs '$_want_line'"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-14081-$_row fan-out HTTP $_code with curl rc $_crc (want rc $_want_rc and '$_want_line'; got $(fot_state))"
  fi
done

# (h) Census (P2-1, structural Guard 1). CONTRACT: every client dial of a webhook HOOK (any id the webhook itself
# serves, read from hooks.json.tmpl, so a new hook joins by existing) from shell code under apps/web-platform/infra/
# and scripts/ is https with a verified CA. Population: every non-test *.sh at ANY depth under apps/web-platform/infra/ and scripts/ whose non-comment
# lines name /hooks/<served id>, plus the three named dialers. Over the LOGICAL non-comment lines (backslash
# continuations joined; a prose placeholder host such as <web-1> is not dialable and is skipped) it is red on: an
# http:// URL reaching /hooks or :9000/:9443; a curl carrying -k/--insecure or any short bundle with k (-sk), quoted
# or not; and any <scheme>://…:9000|9443, scheme-less ${var}:9000|9443, or :9000|9443/hooks dial outside the explicit
# allowlist (each approved literal exactly once in its file, nothing else on :9000/:9443 on its line); a line whose
# command is echo/printf/logger is a message and is exempt from the dial arm only (its http:// and -k arms still run). The three
# predicates are proven to FIRE on a synthetic dialer before the real tree is judged (must-fire control).
# RESIDUALS (not seen by a static census; each needs a runtime check, not another pattern): a URL assembled across
# variables or quotes so neither the scheme nor the port sits next to the host; TLS weakened outside the curl line
# (a curlrc, CURL_* env, `insecure` in a --config file other than the pinned stdin, which T-9795 pins by exact
# argv/stdin equality instead); dial sites in non-shell files (workflow YAML, cloud-init/terraform templates) or in
# shell outside the two trees (plugins/, .github/, apps/*/scripts other than infra/); and
# non-curl clients (wget, openssl s_client to a peer). Self-probes of the local listener (openssl s_client to
# ${BIND_IP}:9443 in soleur-webhook-tls.sh / soleur-host-bootstrap.sh) name no hook and are out of scope by contract.
FOT_H_REPO="$(cd "$SCRIPT_DIR/../../.." && pwd)"
_fot_h_logical() {  # <file>: "<start-line>:<logical line>" for every non-comment logical line
  # The body of a `cat >&2 <<TAG` heredoc is operator text: each of its lines is emitted as an `echo` message line, so
  # only the dial arm skips it. Any other heredoc (a curl --config body, a script) is scanned as code.
  awk '{ if (hd != "") { if ($0 ~ ("^[[:space:]]*" hd "[[:space:]]*$")) { hd = ""; next } print NR ":echo " $0; next }
         if (buf == "" && $0 ~ /^[[:space:]]*#/) next; if (buf == "") start = NR; line = $0
         if (line ~ /^[[:space:]]*cat[[:space:]].*>&2.*<<-?[[:space:]]*["\047]?[A-Za-z_]+/) {
           t = line; sub(/.*<<-?[[:space:]]*["\047]?/, "", t); match(t, /^[A-Za-z_]+/); hd = substr(t, 1, RLENGTH) }
         if (line ~ /\\$/) { buf = buf substr(line, 1, length(line) - 1) " "; next }
         print start ":" buf line; buf = "" } END { if (buf != "") print start ":" buf }' "$1"
}
FOT_H_IDS="$(/usr/bin/grep -oE '"id"[[:space:]]*:[[:space:]]*"[a-z][a-z0-9-]*"' "$SCRIPT_DIR/hooks.json.tmpl" \
  | sed -E 's/.*"([a-z][a-z0-9-]*)"$/\1/' | paste -sd'|' -)" || true  # empty ids fail the T-14081-h assertion below
FOT_H_FILES=()
while IFS= read -r _f; do FOT_H_FILES+=("$_f"); done < <(
  { printf '%s\n' "$DEPLOY_SCRIPT" "$SCRIPT_DIR/cat-deploy-state.sh" "$FOT_H_REPO/scripts/cutover-inngest.sh"
    find "$SCRIPT_DIR" "$FOT_H_REPO/scripts" -type f -name '*.sh' ! -name '*.test.sh' ! -name 'ci-deploy-test-*.sh' \
      -exec /usr/bin/grep -lE "^[^#]*/hooks/($FOT_H_IDS)([^a-z0-9-]|\$)" {} + | sort; } | awk '!seen[$0]++')
# Approved dials: the two peer clients, and the cloudflared ingress ORIGIN pins, deploy. and per host (https, verified by the connector).
FOT_H_ALLOW=('ci-deploy.sh|"https://${peer}:9443/hooks/deploy-peer"'
             'cat-deploy-state.sh|"https://${p}:9443/hooks/deploy-status"'
             'verify-tunnel-ingress-origin.sh|"deploy|https://${WEB1_IP}:9443"'
             'verify-tunnel-ingress-origin.sh|want="https://${ip}:9443"')
_fot_h_re_http='http://[^[:space:]"'"'"']*(/hooks|:9000|:9443)'
_fot_h_re_curl='(^|[^[:alnum:]_])curl([[:space:]]|$)'
_fot_h_re_k='(^|[[:space:]])["'"'"']?(--insecure|-[A-Za-z]*k[A-Za-z]*)["'"'"']?([[:space:]=]|$)'
_fot_h_re_port=':(9000|9443)/hooks|[a-z][a-z0-9+.-]*://[^[:space:]"'"'"'<>]*:(9000|9443)([^0-9]|$)|[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?:(9000|9443)([^0-9]|$)'
_fot_h_re_anyport=':(9000|9443)'
_fot_h_re_msg='^[[:space:]]*(echo|printf|logger)[[:space:]]'
_fot_h_scan() {  # <file> <basename used for the allowlist>: appends to FOT_H_BAD, counts FOT_H_SEEN[<allow index>]
  local _f="$1" _b="$2" _l _ln _t _ok _i _a _lit _rest
  while IFS= read -r _l; do
    _ln="${_l%%:*}"; _t="${_l#*:}"
    if [[ "$_t" =~ $_fot_h_re_http ]]; then FOT_H_BAD+=" $_b:$_ln:http"; fi
    if [[ "$_t" =~ $_fot_h_re_curl && "$_t" =~ $_fot_h_re_k ]]; then FOT_H_BAD+=" $_b:$_ln:curl-insecure"; fi
    # A message line (echo/printf/logger as the command) names a host:port for the operator; it dials nothing.
    if [[ "$_t" =~ $_fot_h_re_port && ! "$_t" =~ $_fot_h_re_msg ]]; then
      _ok=""
      for _i in "${!FOT_H_ALLOW[@]}"; do
        _a="${FOT_H_ALLOW[$_i]}"; [[ "$_b" == "${_a%%|*}" ]] || continue
        _lit="${_a#*|}"; _rest="${_t/"$_lit"/}"
        if [[ "$_rest" != "$_t" && "$_rest" != *"$_lit"* && ! "$_rest" =~ $_fot_h_re_anyport ]]; then _ok="$_i"; fi
      done
      if [[ -n "$_ok" ]]; then FOT_H_SEEN[$_ok]=$((${FOT_H_SEEN[$_ok]:-0} + 1)); else FOT_H_BAD+=" $_b:$_ln:peer-port"; fi
    fi
  done < <(_fot_h_logical "$_f")
}
# Must-fire control: each predicate fires on a synthetic dialer, and a benign mention fires nothing.
FOT_H_BAD=""; declare -A FOT_H_SEEN=()
printf '%s\n' 'curl -sk "https://${x}:9443/hooks/deploy-peer"' 'curl -s "http://${x}:9000/hooks/deploy"' \
  'curl --cacert "$c" "https://${y}:9443/hooks/deploy-status"' 'echo "web-1:9443 is the terminator"' \
  'U="${peer}:9000"' "curl -s '-k' \"https://\${z}/x\"" 'echo "::error::the origin ${W}:9443 refused"' \
  'cat >&2 <<EOF' 'the origin ${W}:9443 refused' 'EOF' 'V="${q}:9443"' > "$FOT/census-probe.sh"
_fot_h_scan "$FOT/census-probe.sh" census-probe.sh
FOT_H_CTL="$FOT_H_BAD"
FOT_H_CTL_WANT=" census-probe.sh:1:curl-insecure census-probe.sh:1:peer-port census-probe.sh:2:http census-probe.sh:2:peer-port census-probe.sh:3:peer-port census-probe.sh:5:peer-port census-probe.sh:6:curl-insecure census-probe.sh:11:peer-port"
# The real tree.
FOT_H_BAD=""; FOT_H_MISSING=""; FOT_H_SUBDIR=0; declare -A FOT_H_SEEN=()
for _f in "$DEPLOY_SCRIPT" "$SCRIPT_DIR/cat-deploy-state.sh" "$FOT_H_REPO/scripts/cutover-inngest.sh"; do
  [[ -r "$_f" ]] || FOT_H_MISSING+=" $_f"
done
for _f in "${FOT_H_FILES[@]}"; do
  case "$_f" in "$SCRIPT_DIR"/*/*) FOT_H_SUBDIR=1 ;; esac
  _fot_h_scan "$_f" "${_f##*/}"
done
FOT_H_OK=1
for _i in "${!FOT_H_ALLOW[@]}"; do [[ "${FOT_H_SEEN[$_i]:-0}" -eq 1 ]] || FOT_H_OK=0; done
TOTAL=$((TOTAL + 1))
if [[ "$FOT_H_CTL" == "$FOT_H_CTL_WANT" && -n "$FOT_H_IDS" && "$FOT_H_IDS" == *deploy-peer* && "$FOT_H_SUBDIR" == 1 \
      && -z "$FOT_H_MISSING" && -z "$FOT_H_BAD" && "${#FOT_H_FILES[@]}" -ge 4 && "$FOT_H_OK" == 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-14081-h dial-site census over ${#FOT_H_FILES[@]} files (hook ids from hooks.json.tmpl, any depth): each of the ${#FOT_H_ALLOW[@]} allowlisted https dials exactly once, no http:// hook dial, no curl -k/--insecure, no other :9000/:9443 dial; must-fire control fired"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-14081-h dial-site census: control=[$FOT_H_CTL] (want [$FOT_H_CTL_WANT]) ids=[${FOT_H_IDS:0:80}] subdir=$FOT_H_SUBDIR allow-seen=[$(for _i in "${!FOT_H_ALLOW[@]}"; do printf '%s=%s ' "$_i" "${FOT_H_SEEN[$_i]:-0}"; done)] files=${#FOT_H_FILES[@]} missing=[$FOT_H_MISSING] violations=[$(printf '%s' "$FOT_H_BAD" | cut -c1-300)]"
fi

# (i) TD-2: with SOLEUR_WEBHOOK_TLS_CA_FILE UNSET the script's own default applies, and it must be the path the installer
# writes (read off soleur-host-bootstrap.sh's `install ... "$WTLS_CA_NORM" <path>`, not hard-coded here). That path is
# absent on a test host, so the fan-out refuses before the secret read and names the default in its log line.
FOT_I_CA="$(/usr/bin/grep -vE '^[[:space:]]*#' "$SCRIPT_DIR/soleur-host-bootstrap.sh" | /usr/bin/grep -oE 'install -D [^;|&]*"[$]WTLS_CA_NORM" [^[:space:];]+' | awk '{print $NF}' | sort -u || true)"
fot_run "<unset>" "$FOT/no-such-hooks.json" "10.9.9.9" - 202 0
TOTAL=$((TOTAL + 1))
if [[ "$FOT_I_CA" == /* && "$FOT_I_CA" != *$'\n'* && ! -e "$FOT_I_CA" && "$(cat "$FOT/run/rc")" == "1" ]] \
   && [[ ! -s "$FOT/run/curl.argv" && ! -s "$FOT/run/jq.n" ]] \
   && /usr/bin/grep -qxF -- "-t fanout-test FANOUT: webhook TLS CA unavailable ($FOT_I_CA) — cannot forward to peers" "$FOT/run/log"; then
  PASS=$((PASS + 1)); echo "  PASS: T-14081-i fan-out with SOLEUR_WEBHOOK_TLS_CA_FILE unset uses the installer's CA path ($FOT_I_CA, absent here): refuses before the secret read and names it"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-14081-i fan-out with the CA variable unset did not refuse on the installer path '$FOT_I_CA' ($(fot_state))"
fi
rm -rf "$FOT"; unset FOT FOT_F_OK FOT_F_MSG FOT_F_N FOT_H_REPO FOT_H_FILES FOT_H_ALLOW FOT_H_BAD FOT_H_OK FOT_H_MISSING FOT_H_SEEN FOT_I_CA \
  _fot_h_re_http _fot_h_re_curl _fot_h_re_k _fot_h_re_port _fot_h_re_anyport _fot_tail \
  _case _row _label _ca _crc _cls _code _want_rc _want_line; unset -f fot_run fot_state _fot_h_logical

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
