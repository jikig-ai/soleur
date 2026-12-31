#!/usr/bin/env bash
# `flush-count` in ci-deploy.sh (#12870, ADR-358): the host side of Guard 1. The host prints a number only when every root it must
# answer for (each worktree generation, older kept ones included, and the pre-flip trees) returned one valid result. The per-tree
# side is test/worktree-flush-count.test.ts. Docker is a stub here: it answers each run from a file named after the generation.
#
# Run: bash apps/web-platform/infra/ci-deploy-flush.test.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The scaffold supplies the mocked PATH (doppler, curl, logger, findmnt, flock, mktemp).
# shellcheck source=apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh
source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh" >/dev/null

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS=0
FAIL=0

WORK="$(mktemp -d -t ci-deploy-flush.XXXXXX)"
cleanup_flush() {
  rm -rf "${WORK:?}" "$DEPLOY_DOCKER_CONFIG_DIR" "$INNGEST_LINK_TEST_DIR" "${CANARY_PROBE_TMPDIR:?}" "$MOCK_SLEEP_CAP_MARKER" 2>/dev/null || true
}
trap cleanup_flush EXIT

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
assert_fixture_dir "$WORK"

OLD=prod-20261201T000000Z-1
CUR=prod-20261226T000000Z-7
IMAGE_ID="sha256:$(printf 'a%.0s' {1..64})"
BUNDLE_LINE='WORKTREE_FLUSH_RESULT'

# fl_totals <jq edits>: a clean root's totals, with edits applied.
fl_totals() {
  jq -nc "{listed:0,system:1,clean:0,flushed:0,settled:0,unflushed:0,reflog_only_commits:0,outside_worktrees:0,ignored_trees:0,index_locks:0,tmp_packs:0,backup_pending:0,overlay_pending:0,bytes:0} | $1"
}
# fl_complete <generation> <jq edits>: the executor's stdout, its log lines included.
fl_complete() {
  printf '{"level":40,"msg":"a tree row"}\n%s %s\n' "$BUNDLE_LINE" \
    "$(jq -nc --arg g "$1" --argjson t "$(fl_totals "$2")" '{status:"complete",copy:{host:"web-3",generation:$g},totals:$t}')"
}

# fl_new <name>: a scenario directory with two generations and the pre-flip root, every root clean.
fl_new() {
  D="$WORK/$1"
  assert_fixture_dir "$D"
  mkdir -p "$D/mnt/worktrees/$OLD/worktrees" "$D/mnt/worktrees/$CUR/worktrees" "$D/mnt/workspaces" "$D/results"
  : > "$D/runs"
  printf '%s\n' "$D/mnt/worktrees/$CUR/worktrees" > "$D/live"
  local g
  for g in workspaces "$OLD" "$CUR"; do fl_complete "$g" '.' > "$D/results/$g"; done
}

# fl_run [VAR=value ...]: one `flush-count web-3 _ _`. Sets RC, REASON, COUNT (the state's flush_count) and LOG.
fl_run() {
  RC=0
  assert_fixture_dir "$D"
  (
    export SSH_ORIGINAL_COMMAND="${FL_COMMAND:-flush-count web-3 _ _}"
    M="$D/bin"
    mkdir -p "$M"
    export WORKTREE_HOST_ROOT="$D/mnt/worktrees" WORKSPACES_HOST_ROOT="$D/mnt/workspaces" FLUSH_SCRATCH_ROOT="$D/mnt/worktree-flush"
    export CI_DEPLOY_LOCK="$D/lock" CI_DEPLOY_STATE="$D/state" MOCK_LOGGER_CAPTURE_FILE="$D/log" MOCK_GAK_PRD_BODY="$D/prd.env"
    export CRON_DEPLOY_LEASE_FILE="$D/lease" CRON_DRAIN_STATE_FILE="$D/drain.json" PLUGIN_MOUNT_DIR="$D/plugin"
    export FL_D="$D" FL_IMAGE="$IMAGE_ID" DOPPLER_TOKEN=dp.st.prd.mock-token SOLEUR_PROXY_BIND_OVERRIDE=10.0.1.12 MOCK_METADATA_HOSTNAME=soleur-web-3
    printf '%s\n' GIT_DATA_STORE_ENABLED=true SUPABASE_SERVICE_ROLE_KEY=synthetic-role-value STRIPE_SECRET_KEY=synthetic-stripe LOG_LEVEL=error > "$D/prd.env"
    create_base_mocks "$M"
    # One mount source per path, so that each of the four checks can fail alone.
    mv "$M/findmnt" "$M/findmnt.base"
    cat > "$M/findmnt" << 'STUB'
#!/bin/bash
[[ -z "${FL_UNMOUNTED:-}" || "$*" != *"--target $FL_UNMOUNTED" ]] || { echo /dev/sda1; exit 0; }
exec "$0.base" "$@"
STUB
    chmod +x "$M/findmnt"
    cat > "$M/docker" << 'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$FL_D/docker.log"
case " $* " in *" --password-stdin "*) cat >/dev/null ;; esac
case "$1" in
  inspect)
    if [[ "$*" == *.Image* ]]; then printf '%s\n' "${FL_IMAGE_OUT-$FL_IMAGE}"; exit 0; fi
    [[ -z "${FL_MOUNTS_FAIL:-}" ]] || exit 1
    cat "$FL_D/live"
    ;;
  ps) [[ -z "${FL_PS_FAIL:-}" ]] || exit 1; echo c0ffee ;;
  rm) [[ ! -e "$FL_D/lock.holder" ]] && echo gone > "$FL_D/holder.at.rm" || echo named > "$FL_D/holder.at.rm" ;;
  run)
    gen="" src="" env="" prev="" script="" scratch=""
    for a in "$@"; do
      case "$prev:$a" in
        -e:SOLEUR_FLUSH_GENERATION=*) gen="${a#*=}" ;;
        --mount:*dst=/scratch*) scratch="${a#*src=}"; scratch="${scratch%%,*}" ;;
        --mount:*) src="${a#*src=}"; src="${src%%,*}" ;;
        --env-file:*) env="$a" ;;
        -c:*) script="$a" ;;
      esac
      prev="$a"
    done
    printf '%s %s\n' "$gen" "$src" >> "$FL_D/runs"
    readlink /proc/self/fd/2 >> "$FL_D/errfiles"
    cp "$FL_D/lock.holder" "$FL_D/seen.holder"
    [[ -z "${FL_SLOW:-}" || "$gen" != workspaces ]] || /bin/sleep 1.1
    cp "$env" "$FL_D/seen.env"
    if [[ ! -d "$src" ]]; then
      head -c 5000 /dev/zero | tr '\0' 'n' >&2 # what Docker prints before its last word
      echo "docker: Error response from daemon: invalid mount config: bind source path does not exist, key synthetic-role-value" >&2
      exit 125
    fi
    if [[ -n "${FL_REAL_SCRIPT:-}" ]]; then
      script="${script//\/app/$FL_D/app}"
      FLUSH_SECONDS=30 sh -c "${script//\/scratch/$scratch}"
      exit $?
    fi
    cat "$FL_D/results/$gen"
    [[ ! -f "$FL_D/results/$gen.rc" ]] || exit "$(cat "$FL_D/results/$gen.rc")"
    ;;
esac
STUB
    chmod +x "$M/docker"
    # shellcheck disable=SC2163
    for kv in "$@"; do export "$kv"; done
    export PATH="$M:$TEST_PATH_BASE"
    bash "$DEPLOY_SCRIPT"
  ) > "$D/out" 2>&1 < /dev/null || RC=$?
  REASON="$(jq -r '.reason' "$D/state" 2>/dev/null || echo no_state)"
  COUNT="$(jq -c '.flush_count // empty' "$D/state" 2>/dev/null || true)"
  LOG="$(cat "$D/log" 2>/dev/null || true)"
}

# fl_is <jq predicate over flush_count>
fl_is() { [[ -n "$COUNT" ]] || return 1; jq -e "$1" >/dev/null 2>&1 <<<"$COUNT"; }
# fl_check <description> <command...>
fl_check() {
  local desc="$1"
  shift
  CASES=$((CASES + 1))
  if "$@"; then pass "$desc"; else fail "$desc (rc=$RC reason=$REASON count=$COUNT)"; tail -5 "$D/out" | sed 's/^/        /'; fi
}
fl_counted() { [[ "$RC" -eq 0 && "$REASON" == flush_counted ]] || return 1; fl_is "$1"; }
fl_unknown() { # <reason code>: no number anywhere, and the reason is named
  [[ "$RC" -ne 0 && "$REASON" == flush_count_unknown ]] || return 1
  fl_is ".unflushed_work == \"unknown\" and .dirty_worktrees == \"unknown\" and .git_index_locks == \"unknown\" and .clean == \"unknown\" and .reasons == [\"$1\"]"
}

echo "=== ci-deploy-flush.test.sh ==="

# --- the total ---------------------------------------------------------------------------------------------
fl_new clean
fl_run FL_SLOW=1
fl_check "every root clean: zero, and all three roots were read" fl_counted '.unflushed_work == 0 and .dirty_worktrees == 0 and .roots == 3 and .reasons == []'
fl_check "each root is mounted from its own directory" \
  bash -c 'diff <(sort "$1/runs") <(printf "%s\n" "$2 $1/mnt/worktrees/$2/worktrees" "$3 $1/mnt/worktrees/$3/worktrees" "workspaces $1/mnt/workspaces" | sort)' _ "$D" "$OLD" "$CUR"
fl_check "the executor gets the named variables only" \
  bash -c 'diff <(sort "$1/seen.env") <(printf "%s\n" GIT_DATA_STORE_ENABLED=true SUPABASE_SERVICE_ROLE_KEY=synthetic-role-value)' _ "$D"
fl_check "the image is the one the app runs, read-only, without capabilities" \
  bash -c 'l="$(grep "^run " "$1/docker.log" | head -1)"; [[ "$l" == *" $2 -c "* && "$l" == *",readonly "* && "$l" == *"--cap-drop ALL"* && "$l" == *"-u 1001"* ]]' _ "$D" "$IMAGE_ID"
fl_check "no peer is told, no image is pulled, nothing is deployed" \
  bash -c '[[ "$1" != *FANOUT* ]] && ! grep -qE "^(pull|stop|exec|login) " "$2/docker.log"' _ "$LOG" "$D"
fl_check "no env file is left behind" bash -c '! grep -oE "/tmp/(flush|doppler)-env\.[A-Za-z0-9]+" "$1/docker.log" | sort -u | xargs -r ls 2>/dev/null | grep -c . >/dev/null' _ "$D"
fl_check "it yields the CPU to the app and cannot fork without limit" grep -qE '^run .* --cpu-shares 256 --pids-limit 256 ' "$D/docker.log"
fl_check "the error file is Docker's stderr, and it is gone" \
  bash -c '[[ -s "$1/errfiles" ]] && while read -r f; do [[ "$f" == /* && ! -e "$f" ]] || exit 1; done < "$1/errfiles"' _ "$D"
fl_check "the result carries the time of its start line, and its end is later" \
  bash -c 's="$(grep -oE "\"started_at\":[0-9]+" <<<"$1" | head -1)"; jq -e --argjson s "${s##*:}" ".verified_at == \$s and .finished_at > \$s" <<<"$2" >/dev/null' _ "$LOG" "$COUNT"
fl_check "both times are in the result, the start first" fl_is '.verified_at <= .finished_at and .finished_at - .verified_at < 600 and .verified_at > 1.7e9'
fl_check "nothing outside the known roots" fl_is '.unknown_data_entries == 0 and .outside_worktrees == 0'
fl_check "a line that the count started comes before its result" \
  bash -c 'grep -o "WORKTREE_FLUSH_COUNT: .*" <<<"$1" | head -1 | grep -cE >/dev/null "^WORKTREE_FLUSH_COUNT: .\"host\":\"web-3\",\"started_at\":[0-9]+.$"' _ "$LOG"
fl_check "the lock's holder is on record while the count runs" grep -qx flush-count "$D/seen.holder"
fl_check "and until its container is gone" grep -qx named "$D/holder.at.rm"
fl_check "and not after it" test ! -e "$D/lock.holder"
FL_COMMAND="restart inngest _ _" fl_run
fl_check "another action records its own name" grep -qx restart "$D/lock.holder"
fl_run
fl_check "the result is in the journal for the status script" bash -c '[[ "$1" == *"WORKTREE_FLUSH_COUNT: {"*"\"unflushed_work\":0"* ]]' _ "$LOG"

fl_new older-dirty
fl_complete "$OLD" '.listed=2|.clean=1|.unflushed=1' > "$D/results/$OLD"
fl_complete workspaces '.listed=3|.unflushed=2|.flushed=1' > "$D/results/workspaces"
fl_run
older_dirty_ok() { fl_counted '.unflushed_work == 3 and .dirty_worktrees == 3 and .listed == 5 and .clean == 1 and .flushed == 1'; }
fl_check "an older kept generation and the pre-flip trees are in the total" older_dirty_ok

fl_new locks
fl_complete "$OLD" '.index_locks=4|.tmp_packs=1|.backup_pending=2' > "$D/results/$OLD"
fl_complete "$CUR" '.index_locks=1|.tmp_packs=2|.overlay_pending=1' > "$D/results/$CUR"
fl_run
fl_check "locks and temporary packs count only where a running container mounts the root; markers count everywhere" \
  fl_counted '.git_index_locks == 1 and .tmp_packs == 2 and .backup_pending == 2 and .overlay_pending == 1'
fl_run FL_PS_FAIL=1
fl_check "a failed container list is no empty list" fl_counted '.git_index_locks == "unknown" and .tmp_packs == "unknown"'
fl_run FL_MOUNTS_FAIL=1
fl_check "unreadable mounts make those two unknown, not zero, and leave the total" \
  fl_counted '.git_index_locks == "unknown" and .tmp_packs == "unknown" and .unflushed_work == 0'

fl_new elsewhere
fl_complete "$CUR" '.outside_worktrees=2' > "$D/results/$CUR"
mkdir -p "$D/mnt/redis" "$D/mnt/lost+found" "$D/mnt/old-workspaces" "$D/mnt/00000000-0000-4000-8000-000000000001"
: > "$D/mnt/ci-deploy-sandbox-canary.json.Ab12cD"
fl_run
fl_check "linked worktrees elsewhere, and unknown entries on the data volume, are counted beside the total" \
  fl_counted '.unflushed_work == 0 and .outside_worktrees == 2 and .unknown_data_entries == 2'
fl_check "an unknown entry is named only when its name is a plain word" \
  bash -c '[[ "$1" == *"UNKNOWN_DATA: name=old-workspaces"* && "$1" == *"UNKNOWN_DATA: name=<not a plain word>"* && "$1" != *00000000-0000* ]]' _ "$LOG"

# --- no number without every root ----------------------------------------------------------------------------
fl_bad_result() { # <name> <reason> <exit code> <stdout for the older generation>
  fl_new "$1"
  printf '%s' "$4" > "$D/results/$OLD"
  printf '%s' "$3" > "$D/results/$OLD.rc"
  fl_run
  fl_check "$1 -> unknown ($2)" fl_unknown "$2"
}
GOOD="$(fl_complete "$OLD" '.')"
fl_bad_result "an image without the executor" executor_absent 44 ""
fl_bad_result "a run that ran out of time" timed_out 124 "$GOOD"
fl_bad_result "a killed run" killed 137 "$GOOD"
fl_bad_result "a crashed executor" executor_failed 1 "$GOOD"
fl_bad_result "no result line" result_invalid 0 "nothing"
fl_bad_result "two result lines" result_invalid 0 "$GOOD"$'\n'"$GOOD"
fl_bad_result "a cut-off result" result_invalid 0 "${GOOD:0:$((${#GOOD} - 3))}"
fl_bad_result "another generation's result" result_invalid 0 "$(fl_complete "$CUR" '.')"
fl_bad_result "another host's result" result_invalid 0 "${GOOD//web-3/web-2}"
fl_bad_result "classes that do not add up" result_invalid 0 "$(fl_complete "$OLD" '.listed=2|.clean=1')"
fl_bad_result "a number as text" result_invalid 0 "$(fl_complete "$OLD" '.unflushed="0"')"
fl_bad_result "a missing field" result_invalid 0 "$(fl_complete "$OLD" 'del(.unflushed)')"
fl_bad_result "the executor's own unknown" root_not_mounted 3 "$BUNDLE_LINE $(jq -nc --arg g "$OLD" '{status:"unknown",copy:{host:"web-3",generation:$g},reason:"root_not_mounted"}')"
fl_bad_result "an unknown that exits 0" result_invalid 0 "$BUNDLE_LINE $(jq -nc --arg g "$OLD" '{status:"unknown",copy:{host:"web-3",generation:$g},reason:"root_not_mounted"}')"
fl_bad_result "a reason outside the closed set" result_invalid 3 "$BUNDLE_LINE $(jq -nc --arg g "$OLD" '{status:"unknown",copy:{host:"web-3",generation:$g},reason:"\",\"x\":\"y"}')"

fl_new gone
rmdir "$D/mnt/worktrees/$OLD/worktrees"
fl_run
fl_check "a generation without its worktrees directory -> unknown, and the directory is not created" \
  bash -c '[[ "$1" == *container_refused* && ! -e "$2" ]]' _ "$COUNT" "$D/mnt/worktrees/$OLD/worktrees"
fl_check "Docker's own refusal is logged, without the secret it quotes" \
  bash -c '[[ "$1" == *"WORKTREE_FLUSH_DOCKER_REFUSED: generation=$2 err="*"does not exist"*"<redacted:SUPABASE_SERVICE_ROLE_KEY>"* && "$1" != *synthetic-role-value* ]]' _ "$LOG" "$OLD"

fl_new stray
mkdir "$D/mnt/worktrees/backup of prod"
fl_run
fl_check "an unrecognised entry beside the generations -> unknown" fl_unknown generation_unrecognised

fl_new linked
ln -s "$D/mnt/workspaces" "$D/mnt/worktrees/prod-20261202T000000Z-2"
fl_run
fl_check "a generation that is a symlink -> unknown" fl_unknown generation_unrecognised
fl_new trailing-space
mkdir "$D/mnt/worktrees/$CUR "
fl_run
fl_check "a folder named like a generation, with a space at the end, is not that generation" fl_unknown generation_unrecognised
fl_check "a result without totals adds up to unknown, not to 0" bash -c '
  source <(awk "/^flush_count_reduce\(\) \{\$/,/^\}\$/" "$1"); HOST_KEY=web-3
  out="$(printf "%s" "{\"generation\":\"workspaces\"}" | flush_count_reduce "$(printf "workspaces\t/x")" "" 1000 0)"
  jq -e ".unflushed_work == \"unknown\" and .reasons == [\"result_invalid\"]" >/dev/null <<<"$out"' _ "$SCRIPT_DIR/ci-deploy.sh"

fl_new budget
fl_run FLUSH_COUNT_BUDGET_SECS=0
fl_check "a spent budget -> unknown, and nothing is started" bash -c '[[ "$1" == *timed_out* ]] && ! grep -q "^run " "$2/docker.log"' _ "$COUNT" "$D"

# --- refusals ------------------------------------------------------------------------------------------------
fl_refused() { # <reason>
  [[ "$RC" -ne 0 && "$REASON" == "$1" && -z "$COUNT" ]] || return 1
  ! grep -q '^run ' "$D/docker.log" 2>/dev/null
}
fl_new wrong-host
FL_COMMAND="flush-count web-2 _ _" fl_run
fl_check "a request for another host is refused" fl_refused flush_count_wrong_host
fl_new malformed
FL_COMMAND='flush-count web-3 _ latest' fl_run
fl_check "a request with an extra word is refused" fl_refused command_malformed
fl_new no-image
fl_run FL_IMAGE_OUT=
fl_check "no app container, no count" fl_refused flush_count_no_image
fl_check "and the holder's name goes with the run that ends early" test ! -e "$D/lock.holder"
fl_new unmounted
fl_run MOCK_FINDMNT_SOURCE=/dev/sda1
fl_check "an unmounted volume gives no count, and no scratch directory on the root disk" \
  bash -c '[[ "$1" == worktrees_luks_not_mounted && ! -e "$2" ]]' _ "$REASON" "$D/mnt/worktree-flush"
for t in worktrees workspaces worktree-flush/scratch .; do
  fl_new "unmounted-${t//[^a-z]/}x"
  target="$D/mnt/$t"; [[ "$t" != . ]] || target="$D/mnt"
  fl_run FL_UNMOUNTED="$target"
  fl_check "an unmounted $t alone gives no count" fl_refused worktrees_luks_not_mounted
done
fl_check "a count that ends early still leaves its start as the newest line" \
  bash -c '[[ "$(grep -o "WORKTREE_FLUSH_COUNT: .*" <<<"$1" | tail -1)" == *started_at* ]]' _ "$LOG"
fl_new contended
fl_run MOCK_FLOCK_CONTENDED=1
fl_check "a held deploy lock refuses the count" fl_refused lock_contention
fl_check "a refused count leaves no line that it started" bash -c '[[ "$1" != *WORKTREE_FLUSH_COUNT* ]]' _ "$LOG"
printf 'flush-count' > "$D/lock.holder"
rm -f "$D/log"
FL_COMMAND="restart inngest _ _" fl_run MOCK_FLOCK_CONTENDED=1
fl_check "a restart that a count refuses is told so" fl_refused flush_count_running
fl_check "and is not told that the holder brings it current" bash -c '[[ "$1" != *deferred_to_in_flight* ]]' _ "$LOG"
printf 'deploy' > "$D/lock.holder"
FL_COMMAND="restart inngest _ _" fl_run MOCK_FLOCK_CONTENDED=1
fl_check "a restart that a deploy refuses reads as before" fl_refused lock_contention
fl_new unlistable
mkdir -p "$D/bin"
printf '#!/bin/sh\nexit 1\n' > "$D/bin/find"
chmod +x "$D/bin/find"
fl_run
fl_check "generations that cannot be listed give no count" fl_refused flush_count_unlistable

# --- the in-container script, run for real --------------------------------------------------------------------
fl_new script-absent
mkdir -p "$D/app" "$D/mnt/worktree-flush/scratch/left-over"
fl_run FL_REAL_SCRIPT=1
fl_check "an image that predates the executor reports it" fl_unknown executor_absent
fl_check "and an earlier run's index copies do not wait for one that has it" test ! -e "$D/mnt/worktree-flush/scratch/left-over"
fl_new script-ok
mkdir -p "$D/app/dist/server" "$D/mnt/worktree-flush/scratch/left-over/deep" "$D/bin"
: > "$D/app/dist/server/worktree-flush.cjs"
cat > "$D/bin/node" << 'STUB'
#!/bin/bash
[[ -z "$(ls -A "$FL_D/mnt/worktree-flush/scratch")" ]] || exit 1
touch "$FL_D/mnt/worktree-flush/scratch/new"
exit 7
STUB
chmod +x "$D/bin/node"
fl_run FL_REAL_SCRIPT=1
fl_check "the scratch space is emptied before and after, and the exit code is the executor's" \
  bash -c '[[ "$1" == *executor_failed* && -d "$2" && -z "$(ls -A "$2")" ]]' _ "$COUNT" "$D/mnt/worktree-flush/scratch"

# --- the guards above fail when their code is removed ---------------------------------------------------------
# fl_mutant <description> <old text> <new text> <row that must now fail>
fl_mutant() {
  local desc="$1" from="$2" to="$3" row="$4" rc=0 mutant="$WORK/mutant-ci-deploy.sh"
  python3 -I - "$SCRIPT_DIR/ci-deploy.sh" "$mutant" "$from" "$to" << 'PY' || rc=$?
import sys
src, dst, old, new = sys.argv[1:]
text = open(src, encoding="utf-8").read()
if text.count(old) != 1:
    sys.exit("anchor found %d times: %s" % (text.count(old), old))
open(dst, "w", encoding="utf-8").write(text.replace(old, new))
PY
  CASES=$((CASES + 1))
  if [[ "$rc" -ne 0 ]]; then fail "mutant not built: $desc"; return 0; fi
  rm -f "$D/state" "$D/log" "$D/docker.log"
  DEPLOY_SCRIPT="$mutant" fl_run
  if "$row"; then fail "mutant survived: $desc"; else pass "mutant caught: $desc"; fi
}
m_foreign_refused() { fl_unknown result_invalid; }
m_unlistable() { fl_refused flush_count_unlistable; }
fl_new m-older
fl_complete "$OLD" '.listed=1|.unflushed=1' > "$D/results/$OLD"
m_one() { fl_counted '.unflushed_work == 1 and .roots == 3'; }
fl_run
fl_check "baseline of the mutants: one unflushed tree in the older generation, three roots" m_one
# shellcheck disable=SC2016
{
  fl_mutant "the older generation is left out of the list" '    [[ -n "$name" ]] || continue' '    [[ -n "$name" && "$name" != *prod-20261201* ]] || continue' m_one
  fl_mutant "the pre-flip root is left out of the list" "  printf 'workspaces\\t%s\\t/workspaces\\n' \"\$WORKSPACES_HOST_ROOT\"" '  :' m_one
  fl_mutant "a listed root is never counted" '    if [[ "$_fl_gen" == unrecognised ]]; then' '    [[ "$_fl_gen" != prod-20261201* ]] || continue; if [[ "$_fl_gen" == unrecognised ]]; then' m_one
  fl_check "a listed root that is never counted gives no number" fl_unknown root_missing
}
fl_new m-foreign
fl_complete "$CUR" '.' > "$D/results/$OLD"
# shellcheck disable=SC2016
fl_mutant "another generation's result is accepted" 'if .copy != {host: $h, generation: $g} then empty' 'if false then empty' m_foreign_refused
# fl_find_fails <dir>: only the listing of that directory fails.
fl_find_fails() {
  mkdir -p "$D/bin"
  printf '#!/bin/sh\n[ "$1" != "%s" ] || exit 1\nexec %s "$@"\n' "$1" "$(command -v find)" > "$D/bin/find"
  chmod +x "$D/bin/find"
}
fl_new m-unlistable
fl_find_fails "$D/mnt/worktrees"
fl_run
fl_check "baseline: generations that cannot be listed" m_unlistable
# shellcheck disable=SC2016
fl_mutant "a failed listing is read as no generations" "-printf '%y %f\\n' 2>/dev/null)\" || return 1" "-printf '%y %f\\n' 2>/dev/null)\" || true" m_unlistable
fl_new m-undata
fl_find_fails "$D/mnt"
fl_run
fl_check "baseline: a data volume that cannot be listed" m_unlistable
# shellcheck disable=SC2016
fl_mutant "a failed listing of the data volume is read as nothing unknown" "-maxdepth 1 -printf '%f\\n' 2>/dev/null)\" || return 1" "-maxdepth 1 -printf '%f\\n' 2>/dev/null)\" || true" m_unlistable

echo
echo "ci-deploy-flush.test.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=74
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
