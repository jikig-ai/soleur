# shellcheck shell=bash
set -euo pipefail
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
# One counted row: this perturbation leaves the verdict, the rollback line and the teardown order as they are. Reads D1_BASE_RB, the
# rollback line of an unperturbed failed probe, which the fragment that calls it sets first.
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

DIAGD=$(mktemp -d); assert_fixture_dir "$DIAGD"
