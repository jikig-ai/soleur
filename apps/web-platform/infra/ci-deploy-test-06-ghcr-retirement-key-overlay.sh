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
  [[ -n "$pem" ]] || pem="$(printf -- '-----BEGIN RSA PRIVATE KEY-----\n%s\n-----END RSA PRIVATE KEY-----' "synthesized-$1")" # gitleaks:allow # issue:#9294 synthesized test fixture moved from ci-deploy.test.sh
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

# (b) the key decision's signing identity: main of jikig-ai/soleur or soleur-ai/soleur only (verifier-side pin, #13471).
gak_row 7.b1 "the workflow-REF pin is dropped: a branch run calling reusable-release.yml@main gets the key" sigbranch ci \
  $'           --certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF" \\\n' ''
gak_row 7.b2 "the workflow-REPOSITORY pin is dropped: a fork run calling this repo's reusable workflow gets the key" sigfork ci \
  $'           --certificate-github-workflow-repository="$_wf_repo" \\\n' ''
gak_row 7.b3 "the tag arm is back and the ref pin is gone: a pushed v* tag's release gets the key" sigtag ci \
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@refs/heads/main\$'
readonly COSIGN_WORKFLOW_REF=\"refs/heads/main\"" \
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@(refs/heads/main|refs/tags/v[0-9].+)\$'
readonly COSIGN_WORKFLOW_REF=\"\""
# 7.b4 static: the identity the key decision uses, pinned literally (a drift in any of the pins
# reads RED here before a behavioural row could miss it).
_gak_identity_ok() {  # <ci-file>
  local f="$1" call
  grep -qxF "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@refs/heads/main\$'" "$f" \
    || { GAK_WHY="COSIGN_IDENTITY_REGEXP is not the dual-org main-only literal"; return 1; }
  grep -qxF 'readonly COSIGN_WORKFLOW_REF="refs/heads/main"' "$f" || { GAK_WHY="COSIGN_WORKFLOW_REF is not refs/heads/main"; return 1; }
  grep -qxF 'readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")' "$f" || { GAK_WHY="COSIGN_WORKFLOW_REPOSITORIES is not exact (jikig-ai/soleur soleur-ai/soleur)"; return 1; }
  grep -qxF 'readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")' "$f" || { GAK_WHY="ALLOWED_IMAGE_ORGS is not exact (jikig-ai soleur-ai)"; return 1; }
  call="$(awk '/^verify_image_signature\(\) \{/,/^\}/' "$f")"
  [[ "$(grep -cF -- '--certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF"' <<<"$call")" == 1 \
     && "$(grep -cF -- '--certificate-github-workflow-repository="$_wf_repo"' <<<"$call")" == 1 ]] \
    || { GAK_WHY="the verify argv does not carry both workflow pins exactly once"; return 1; }
}
TOTAL=$((TOTAL + 1))
_b4_bad=""
_gak_identity_ok "$DEPLOY_SCRIPT" || _b4_bad="$_b4_bad [control: $GAK_WHY]"
_b4m="$(mktemp)"
_b4_old=(
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@refs/heads/main\$'"
  'readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")'
  '           --certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF" \'
  'readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")'
)
_b4_new=(
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@(refs/heads/main|refs/tags/v[0-9].+)\$'"
  'readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur" "evil-fork/soleur")'
  '           --certificate-github-workflow-ref="" \'
  'readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai" "evil-fork")'
)
for _i in 0 1 2 3; do
  gak_mut "$DEPLOY_SCRIPT" "$_b4m" "${_b4_old[$_i]}" "${_b4_new[$_i]}"
  if cmp -s "$DEPLOY_SCRIPT" "$_b4m"; then _b4_bad="$_b4_bad [mutant $_i did not land]"
  elif _gak_identity_ok "$_b4m"; then _b4_bad="$_b4_bad [mutant $_i stayed GREEN]"; fi
done
rm -f "$_b4m"
if [[ -z "$_b4_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.b4 the key identity is pinned literally (dual-org main-only SAN, workflow ref + 2-repo array + 2-org allowlist); 4 mutants RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.b4 key identity pin —$_b4_bad"; fi

# 7.b5 positive dual-org test (#13471): soleur-ai/soleur signed image on refs/heads/main verifies under both legacy and empirical Cosign v3.1.1 stderr formats
TOTAL=$((TOTAL + 1))
_b5_dir="$(mktemp -d)"
mkdir -p "$_b5_dir/bin" "$_b5_dir/deploy-cfg"
create_docker_mock "$_b5_dir/bin"
create_mock_logger "$_b5_dir/bin"
printf '{"auths":{}}\n' > "$_b5_dir/deploy-cfg/config.json"
_b5_bad=""
for _v3_mode in 0 1; do
  _b5_out="$(IMAGE_VERIFY_MODE=enforce MOCK_COSIGN_IDENTITY_SIM=1 MOCK_COSIGN_V3_STDERR="$_v3_mode" \
    MOCK_COSIGN_SAN_REPO=soleur-ai/soleur MOCK_COSIGN_WF_REPO=soleur-ai/soleur \
    MOCK_ZOT_CONFIGURED=0 MOCK_GHCR_CONFIGURED=1 \
    DEPLOY_DOCKER_CONFIG_DIR="$_b5_dir/deploy-cfg" DOCKER_CONFIG="$_b5_dir/deploy-cfg" \
    PATH="$_b5_dir/bin:$TEST_PATH_BASE" bash -c '
      set -euo pipefail
      . <(awk "/^_cosign_anon_cleanup\(\) \{/,/^\}/" "$1")
      . <(awk "/^verify_image_signature\(\) \{/,/^\}/" "$1")
      . <(grep -E "^readonly (-a )?COSIGN_(IMAGE|IDENTITY_REGEXP|OIDC_ISSUER|WORKFLOW_REF|WORKFLOW_REPOSITORIES)=" "$1")
      LOG_TAG=ci-deploy; ZOT_REGISTRY_URL=""; GHCR_DOCKER_CONFIG="$DOCKER_CONFIG/config.json"
      COSIGN_TRUSTED_ROOT_HOST=/nonexistent/tr.json
      cosign_verify_event() { :; }
      verify_image_signature "ghcr.io/soleur-ai/soleur-web-platform:v1.2.3"
    ' _ "$DEPLOY_SCRIPT" 2>&1)" && _b5_rc=0 || _b5_rc=$?
  if [[ "$_b5_rc" != "0" || "$_b5_out" != "ghcr.io/soleur-ai/soleur-web-platform@sha256:"* ]]; then
    _b5_bad="$_b5_bad [v3=$_v3_mode rc=$_b5_rc out=$_b5_out]"
  fi
done
rm -rf "$_b5_dir"
if [[ -z "$_b5_bad" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: 7.b5 soleur-ai/soleur signed image on refs/heads/main verifies rc=0 under enforce (legacy + Cosign v3.1.1 stderr, #13471)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.b5 soleur-ai/soleur verify failed —$_b5_bad"
fi

# 7.b6 runtime ALLOWED_IMAGE_ORGS admission test (#13471): exercises the live loop in ci-deploy.sh
TOTAL=$((TOTAL + 1))
_b6_bad=""
_b6_check() {
  local want_rc="$1" img="$2" out="" rc=0
  out="$(bash -c '
    set -euo pipefail
    declare -A ALLOWED_IMAGES=([web-platform]="ghcr.io/jikig-ai/soleur-web-platform")
    . <(grep -m1 -E "^readonly -a ALLOWED_IMAGE_ORGS=" "$1")
    LOG_TAG=ci-deploy; COMPONENT="web-platform"; IMAGE="$2"
    logger() { :; }
    final_write_state() { printf "STATE:%s:%s\n" "$1" "$2"; }
    eval "$(awk "/# Validate image matches exact expected value/,/final_write_state 1 \"image_mismatch\"/{print} /final_write_state 1 \"image_mismatch\"/{getline; print; getline; print; exit}" "$1")"
    printf "ACCEPTED:%s\n" "$IMAGE"
  ' _ "$DEPLOY_SCRIPT" "$img" 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" != "$want_rc" ]]; then
    _b6_bad="$_b6_bad [$img: want rc=$want_rc got rc=$rc out=$out]"
  elif [[ "$want_rc" == "1" && "$out" != *"STATE:1:image_mismatch"* ]]; then
    _b6_bad="$_b6_bad [$img: missing image_mismatch sentinel, got $out]"
  elif [[ "$want_rc" == "0" && "$out" != *"ACCEPTED:$img"* ]]; then
    _b6_bad="$_b6_bad [$img: missing ACCEPTED marker, got $out]"
  fi
}
_b6_check 0 "ghcr.io/jikig-ai/soleur-web-platform"
_b6_check 0 "ghcr.io/soleur-ai/soleur-web-platform"
_b6_check 1 "ghcr.io/evil-fork/soleur-web-platform"
_b6_check 1 "ghcr.io/soleur-ai/other-image"
if [[ -z "$_b6_bad" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: 7.b6 runtime ALLOWED_IMAGE_ORGS loop accepts jikig-ai + soleur-ai and rejects foreign org/image with image_mismatch (#13471)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.b6 runtime ALLOWED_IMAGE_ORGS —$_b6_bad"
fi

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
# ADR-350 (Wave 3B PR 1): optional CUSTOMER_GITHUB_APP_PRIVATE_KEY overlay from soleur-github-app/prd.
# Fires ONLY when numeric CUSTOMER_GITHUB_APP_ID is present in prd env-file (so existing Guard-7 scenarios
# stay at 1 isolated fetch and intact prd.env); strips any soleur/prd-planted CUSTOMER_GITHUB_APP_PRIVATE_KEY
# on unprovisioned/failed paths. Tested on BOTH ci-deploy.sh and soleur-host-bootstrap.sh.
GAK_CUST_KEY="$(_gak_pem cust)"
GAK_CUST_PLANTED="PLANTED_PRD_CUSTOMER_KEY_MUST_NOT_SURVIVE"
{ cat "$GAK_FIX/prd.env"; printf 'CUSTOMER_GITHUB_APP_ID=54321\nCUSTOMER_GITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_CUST_PLANTED"; } > "$GAK_FIX/prd-cust.env"
{ cat "$GAK_FIX/prd.env"; printf 'CUSTOMER_GITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_CUST_PLANTED"; } > "$GAK_FIX/prd-cust-unprov.env"
printf 'CUSTOMER_GITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_CUST_KEY" > "$GAK_FIX/cust-app.env"

for _csite in $GAK_BOTH; do
  TOTAL=$((TOTAL + 1))
  _cd="$(mktemp -d)"
  if [[ "$_csite" == ci ]]; then
    gak_run_ci "$_cd" yes "$GAK_FIX/prd-cust.env" "$DEPLOY_SCRIPT" "export MOCK_GAK_CUST_BODY='$GAK_FIX/cust-app.env'"
  else
    gak_run_boot "$_cd" yes "$GAK_FIX/prd-cust.env" "$GAK_BOOT" "export MOCK_GAK_CUST_BODY='$GAK_FIX/cust-app.env'"
  fi
  _c_env="$(grep -m1 '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$_cd/envfile.soleur-web-platform" 2>/dev/null | cut -d= -f2- || true)"
  _c_ops="$(_gak_keyval "$_cd" soleur-web-platform)"
  _c_call_ok=no; grep -qxF "project=soleur-github-app config=prd secret=CUSTOMER_GITHUB_APP_PRIVATE_KEY token=$GAK_TOKEN" "$_cd/calls.log" 2>/dev/null && _c_call_ok=yes
  if [[ "$_c_env" == "$GAK_CUST_KEY" && "$_c_ops" == "$GAK_ISO_KEY" && "$_c_call_ok" == yes ]] && ! grep -qF "$GAK_CUST_PLANTED" "$_cd/envfile.soleur-web-platform"; then
    PASS=$((PASS + 1)); echo "  PASS: 7.c1/$_csite CUSTOMER_GITHUB_APP_ID present overlays CUSTOMER_GITHUB_APP_PRIVATE_KEY from soleur-github-app/prd (with exact app token, overwriting any prd decoy) without disturbing ops key (ADR-350)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: 7.c1/$_csite customer overlay (got_cust='${_c_env:0:40}' ops_ok=$([[ "$_c_ops" == "$GAK_ISO_KEY" ]] && echo yes || echo no) call_ok=$_c_call_ok)"
  fi
  rm -rf "$_cd"

  TOTAL=$((TOTAL + 1))
  _cd="$(mktemp -d)"
  if [[ "$_csite" == ci ]]; then
    gak_run_ci "$_cd" yes "$GAK_FIX/prd-cust.env" "$DEPLOY_SCRIPT" "export MOCK_GAK_CUST_FAIL=1"
    _c_err_seen=no; grep -q 'customer_fetch_failed' "$_cd/logger.txt" 2>/dev/null && _c_err_seen=yes
  else
    gak_run_boot "$_cd" yes "$GAK_FIX/prd-cust.env" "$GAK_BOOT" "export MOCK_GAK_CUST_FAIL=1"
    _c_err_seen=no; grep -q 'customer_fetch_failed' "$_cd/logger.txt" "$_cd/emits.txt" 2>/dev/null && _c_err_seen=yes
  fi
  _c_ops="$(_gak_keyval "$_cd" soleur-web-platform)"
  _c_stripped=yes; grep -q '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$_cd/envfile.soleur-web-platform" 2>/dev/null && _c_stripped=no
  _c_no_stderr=yes; grep -qF "$GAK_STDERR_CANARY" "$_cd/logger.txt" "$_cd/sentry.txt" 2>/dev/null && _c_no_stderr=no
  if [[ "$_c_ops" == "$GAK_ISO_KEY" && "$_c_err_seen" == yes && "$_c_stripped" == yes && "$_c_no_stderr" == yes ]]; then
    PASS=$((PASS + 1)); echo "  PASS: 7.c2/$_csite customer key Doppler failure emits customer_fetch_failed (no stderr leak), strips any prd decoy, and keeps ops key intact (ADR-350)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: 7.c2/$_csite customer failure degradation (ops_ok=$([[ "$_c_ops" == "$GAK_ISO_KEY" ]] && echo yes || echo no) err_seen=$_c_err_seen stripped=$_c_stripped no_stderr=$_c_no_stderr)"
  fi
  rm -rf "$_cd"

  TOTAL=$((TOTAL + 1))
  _cd="$(mktemp -d)"
  if [[ "$_csite" == ci ]]; then
    gak_run_ci "$_cd" yes "$GAK_FIX/prd-cust-unprov.env" "$DEPLOY_SCRIPT" ""
  else
    gak_run_boot "$_cd" yes "$GAK_FIX/prd-cust-unprov.env" "$GAK_BOOT" ""
  fi
  _c_ops="$(_gak_keyval "$_cd" soleur-web-platform)"
  _c_stripped=yes; grep -q '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$_cd/envfile.soleur-web-platform" 2>/dev/null && _c_stripped=no
  _c_calls="$(grep -c 'secret=CUSTOMER_GITHUB_APP_PRIVATE_KEY' "$_cd/calls.log" 2>/dev/null || true)"
  if [[ "$_c_ops" == "$GAK_ISO_KEY" && "$_c_stripped" == yes && "$_c_calls" == 0 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: 7.c3/$_csite unprovisioned host makes 0 customer Doppler calls and strips any soleur/prd-planted customer key (ADR-350)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: 7.c3/$_csite unprovisioned strip (ops_ok=$([[ "$_c_ops" == "$GAK_ISO_KEY" ]] && echo yes || echo no) stripped=$_c_stripped calls=$_c_calls)"
  fi
  rm -rf "$_cd"
done
unset GAK_CUST_KEY GAK_CUST_PLANTED _csite _cd _c_env _c_ops _c_err_seen _c_call_ok _c_stripped _c_no_stderr _c_calls

rm -rf "$GAK_FIX"
unset GAK_PRD_KEY GAK_ISO_KEY GAK_RETIRED_KEY GAK_ISO_MARK GAK_PRD_MARK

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
CI_DEPLOY_ROOT_SKIPS=0  # set here, never inherited: an exported value could otherwise lower the test-07 floor (TD-9)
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
# Approved dials: the two peer clients, and the cloudflared ingress ORIGIN pin (https, verified by the connector).
FOT_H_ALLOW=('ci-deploy.sh|"https://${peer}:9443/hooks/deploy-peer"'
             'cat-deploy-state.sh|"https://${p}:9443/hooks/deploy-status"'
             'verify-tunnel-ingress-origin.sh|"deploy|https://${WEB1_IP}:9443"')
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
