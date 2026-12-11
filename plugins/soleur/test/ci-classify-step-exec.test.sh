#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Guard — the ci.yml classify steps (`e2e`, `shard-totality-mutations`, `test-webplat-mutations`) DECIDE correctly when EXECUTED (#9729, #12717).
#
# PROPERTY. The run: block of each `Classify … applicability` step, extracted from ci.yml and executed under the
# shell Actions uses (`bash --noprofile --norc -eo pipefail`) against a real git fixture, (1) emits its false output
# (`applicable=false` or `run_battery=false`) for a markdown-only pull request whose base ref carries the classifier,
# (2) emits true for a code diff, (2b) emits true when the markdown is not an ordinary file (an added symlinked `.md`,
# an added exec-bit `.md`, an exec-bit flip on a tracked `.md`: #10416, the modes come from REAL `git diff --raw` output), and
# (2c) emits true when the BASE ref still carries the pre-change (name-status) classifier and so cannot
# read the new raw feed (the self-judging transition of the PR that introduced the feed), and (3) when the diff cannot be resolved (no `origin/<base>` ref, i.e. a shallow clone) falls back to
# true AND names the measured cause in its warning instead of discarding git's stderr.
#
# WHY EXECUTED. A text pin certified `fetch-depth: ... && 0 || 1` for weeks while the expression evaluated to 1 and
# every pull request fell back; the wiring anchors in ci-e2e-skip-anchors.test.sh, ci-shard-totality-skip.test.sh and
# ci-webplat-mutations-skip.test.sh pin spelling, this suite pins behaviour.
#
# Auto-discovered by scripts/test-all.sh (`plugins/soleur/test/*.test.sh`).
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CI_YML="$REPO_ROOT/.github/workflows/ci.yml"

PASS=0
FAIL=0
# One owning root for every fixture, removed on ANY exit path (a die between allocation and the per-case rm would
# otherwise leak the fixture repository).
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
WORK_ROOT="$(mktemp -d "${TMPDIR:-/var/tmp}/ci-classify-exec.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK_ROOT"
trap 'rm -rf "$WORK_ROOT"' EXIT
pass() { PASS=$((PASS + 1)); echo "ok   $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }

_p0=$PASS; _f0=$FAIL
pass "instrument self-test (expected)" >/dev/null
fail "instrument self-test (expected, subtracted)" >/dev/null
if [ "$PASS" -ne $((_p0 + 1)) ] || [ "$FAIL" -ne $((_f0 + 1)) ]; then
  printf 'FATAL: pass()/fail() did not each move their counter\n' >&2
  exit 1
fi
PASS=$_p0; FAIL=$_f0

# Extract the run: block of a named step inside a named job. One PyYAML program, not a regex over text.
extract_step() { # <job> <step-name-prefix> <out-file>
  python3 - "$CI_YML" "$1" "$2" "$3" <<'PY'
import sys, yaml
path, job, prefix, out = sys.argv[1:5]
doc = yaml.safe_load(open(path))
for step in doc["jobs"][job]["steps"]:
    if str(step.get("name", "")).startswith(prefix):
        open(out, "w").write(step["run"])
        sys.exit(0)
sys.stderr.write("step not found: %s / %s\n" % (job, prefix))
sys.exit(3)
PY
}

# FROZEN copy of the PRE-change (#10416) classifier parse: the first whitespace token of a row is the status. It is the
# base-ref copy the `transition` mode plants, so the test never depends on what origin/main holds today. Fed the new raw rows
# its status token is `:100644`, which is neither M nor A, so it fails closed. `arm` is the one allowlist arm that differs.
frozen_classifier() { # <job: e2e|shard>
  local arm='knowledge-base/*) ;;'
  [ "$1" = shard ] && arm='knowledge-base/*.md) ;;'
  cat <<EOF
#!/usr/bin/env bash
set -uo pipefail
emit() { printf '%s\n' "\$1"; exit 0; }
event="\${1:-}"
case "\$event" in
  --enum-failed) emit true ;;
  pull_request) ;;
  *) emit true ;;
esac
saw_any=0
while IFS= read -r line || [ -n "\$line" ]; do
  [ -z "\$line" ] && continue
  saw_any=1
  if [[ "\$line" == *[[:space:]]* ]]; then
    status="\${line%%[[:space:]]*}"
    rest="\${line#"\$status"}"
    path="\${rest#"\${rest%%[![:space:]]*}"}"
  else
    status="M"
    path="\$line"
  fi
  case "\$status" in
    M|A) ;;
    *) emit true ;;
  esac
  case "\$path" in
    $arm
    *.md)
      case "\$path" in */*) emit true ;; esac ;;
    *) emit true ;;
  esac
done
[ "\$saw_any" -eq 1 ] || emit true
emit false
EOF
}

# FROZEN copy of the PRE-#13850 (#10416) raw-row e2e classifier: admits `pull_request` on plain 100644 raw rows
# and unconditionally returns `true` for `merge_group`. Proves non-vacuously that the merge_group branch in ci.yml
# passes `merge_group` (not `pull_request`) to the base-sourced classifier (TD-1).
frozen_pr_only_raw_classifier() {
  sed 's/pull_request|merge_group) ;;/pull_request) ;;\n  merge_group) emit true ;;/' "$REPO_ROOT/scripts/ci-e2e-classify.sh"
}

# run_case <job> <step-prefix> <classifier-relpath> <mode> <expect-verdict> [warn-needle...]
#   mode = md      : markdown-only PR diff, base ref carries the classifier
#          code    : app-code PR diff, base ref carries the classifier
#          shallow : no origin/<base> ref at all (the depth-1 clone shape)
#          weak    : code diff, and the CHECKED-OUT classifier is replaced by one that always says false (uncommitted, so it is
#                    not in the diff): the step must judge by the BASE ref's copy, so the verdict stays true
#          mixed   : a markdown row sorted BEFORE a code row in one diff: every row must be read, not only the first
#          symlink : an ADDED symlinked `.md` (git mode 120000) under knowledge-base/: not markdown, so the job runs
#          execbit : an ADDED executable `.md` (git mode 100755)
#          modeflip: an exec-bit flip (100644 -> 100755) on a tracked root README.md
#          typechg : a tracked root README.md replaced by a symlink (git T row, 100644 -> 120000)
#          delete  : a tracked root README.md deleted (git D row)
#          transition: a markdown-only diff, but the BASE ref carries the FROZEN pre-change classifier, which cannot read raw rows
#          nonpr   : merge_group with a candidate classifier replaced by one that always says false: the full-battery authority
#                    must be a constant true and must never execute candidate-controlled classifier code
#          big     : a code row first, then ~1500 markdown rows (> 64 KB listing): the early-exit classifier must not
#                    SIGPIPE the producer and red the step
run_case() {
  local job="$1" prefix="$2" classifier="$3" mode="$4" expect="$5"; shift 5
  local root work out step_file rc got warn outkey
  assert_fixture_dir "$WORK_ROOT"
  root="$WORK_ROOT/$job-$mode"
  mkdir -p "$root" || { fail "mkdir failed ($job/$mode)"; return; }
  assert_fixture_dir "$root"
  work="$root/work"
  assert_fixture_dir "$work"
  out="$root/github_output"
  step_file="$root/step.sh"
  mkdir -p "$work" "$root/tmp"
  extract_step "$job" "$prefix" "$step_file" || { fail "extract step ($job/$mode)"; rm -rf "$root"; return; }

  local g=(env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY
           -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE -u GIT_CEILING_DIRECTORIES
           GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t
           GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t git -C "$work")
  "${g[@]}" init -q -b main
  mkdir -p "$work/scripts" "$work/knowledge-base"
  if [ "$mode" = "transition" ]; then
    case "$job" in shard-totality-mutations|test-webplat-mutations) frozen_classifier shard ;; *) frozen_classifier e2e ;; esac > "$work/$classifier"
  else
    cp "$REPO_ROOT/$classifier" "$work/$classifier"
  fi
  printf 'x\n' > "$work/knowledge-base/a.md"
  printf 'readme\n' > "$work/README.md"
  "${g[@]}" add -A
  "${g[@]}" commit -q -m base
  if [ "$mode" != "shallow" ]; then
    "${g[@]}" update-ref refs/remotes/origin/main HEAD
  fi
  "${g[@]}" checkout -q -b pr
  case "$mode" in
    code|weak)
      mkdir -p "$work/apps"
      printf 'y\n' > "$work/apps/x.ts" ;;
    mixed)
      mkdir -p "$work/zz"
      printf 'z\n' > "$work/knowledge-base/a.md"
      printf 'y\n' > "$work/zz/x.ts" ;;
    symlink)
      ln -s ../README.md "$work/knowledge-base/link.md" ;;
    execbit)
      printf 'z\n' > "$work/knowledge-base/exec.md" ;;
    modeflip)
      : ;;
    typechg)
      rm -f "$work/README.md"
      ln -s knowledge-base/a.md "$work/README.md" ;;
    delete)
      rm -f "$work/README.md" ;;
    big)
      mkdir -p "$work/aa" "$work/knowledge-base/big"
      printf 'y\n' > "$work/aa/x.ts"
      local i=0
      while [ "$i" -lt 1500 ]; do
        printf 'z\n' > "$work/knowledge-base/big/a-rather-long-markdown-file-name-to-fill-the-pipe-buffer-$i.md"
        i=$((i + 1))
      done ;;
    *)
      printf 'z\n' > "$work/knowledge-base/a.md" ;;
  esac
  "${g[@]}" add -A
  case "$mode" in
    execbit)  "${g[@]}" update-index --chmod=+x knowledge-base/exec.md ;;
    modeflip) "${g[@]}" update-index --chmod=+x README.md ;;
  esac
  "${g[@]}" commit -q -m change
  if [ "$mode" = "weak" ] || [ "$mode" = "nonpr" ]; then
    printf '#!/usr/bin/env bash\nprintf "false\\n"\n' > "$work/$classifier"
  fi

  pr_head_sha="$("${g[@]}" rev-parse HEAD)"
  : > "$out"
  warn="$root/stdout"
  # The cwd is the fixture repo; the step reads scripts/<classifier> from it on the fallback path. HOME and
  # the global config are pinned so the host's gitconfig cannot change the verdict.
  local ev_name="pull_request"
  [ "$mode" = "nonpr" ] && ev_name="merge_group"
  local step_env=(
    HOME="$root" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
    EVENT_NAME="$ev_name"
    RUNNER_TEMP="$root/tmp" GITHUB_OUTPUT="$out"
  )
  # Per-event env parity: GITHUB_BASE_REF is only populated on pull_request; MERGE_GROUP_*_SHA only on merge_group.
  if [ "$ev_name" = "pull_request" ]; then
    step_env+=(GITHUB_BASE_REF=main)
  fi
  # Match production env exactly per consumer: only test-webplat-mutations declares PR_HEAD_SHA. Passing it to the
  # sibling e2e/shard steps would mask an accidental cross-consumer reference that production does not provide.
  [ "$job" = "test-webplat-mutations" ] && step_env+=(PR_HEAD_SHA="$pr_head_sha")
  (
    cd "$work" || exit 97
    env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE \
      "${step_env[@]}" \
      bash --noprofile --norc -eo pipefail "$step_file"
  ) > "$warn" 2>&1
  rc=$?
  outkey=applicable
  [ "$job" = "test-webplat-mutations" ] && outkey=run_battery
  got="$(sed -n "s/^${outkey}=//p" "$out" | tail -1)"
  if [ "$rc" -eq 0 ] && [ "$got" = "$expect" ]; then
    pass "$job/$mode: ${outkey}=$expect"
  else
    fail "$job/$mode: want ${outkey}=$expect got='${got}' rc=$rc ($(tr '\n' ' ' < "$warn" | cut -c1-200))"
  fi
  # A true verdict must come from the classifier refusing the rows, not from the enum-failed fallback (a broken diff feed also
  # prints true): the fallback's warning must be absent for every mode that reaches the classifier with a real diff.
  case "$mode" in
    symlink|execbit|modeflip|typechg|delete|transition)
      if grep -qF 'fell back to enum-failed' "$warn"; then
        fail "$job/$mode: true came from the enum-failed fallback, not the classifier ($(tr '\n' ' ' < "$warn" | cut -c1-200))"
      else
        pass "$job/$mode: verdict came from the classifier, not the enum-failed fallback"
      fi ;;
  esac
  local needle
  for needle in "$@"; do
    if grep -qF -e "$needle" "$warn"; then
      pass "$job/$mode: warning names the measured cause ($needle)"
    else
      fail "$job/$mode: warning lacks '$needle' ($(tr '\n' ' ' < "$warn" | cut -c1-200))"
    fi
  done
  rm -rf "$root"
}

# Control on the transition instrument: the frozen pre-change classifier must say false on a legacy name-status markdown row,
# otherwise a heredoc that always fails closed would keep the `transition` case green for the wrong reason.
for _arm in e2e shard; do
  _fz="$WORK_ROOT/frozen-$_arm.sh"
  frozen_classifier "$_arm" > "$_fz"
  _fv="$(printf 'M\tknowledge-base/a.md\n' | bash "$_fz" pull_request 2>&1)"
  if [ "$_fv" = false ]; then pass "frozen $_arm classifier reads a name-status markdown row as false (control)"
  else fail "frozen $_arm classifier control: want false got '$_fv'"; fi
done
_fz_mg="$WORK_ROOT/frozen-pr-only-raw.sh"
frozen_pr_only_raw_classifier > "$_fz_mg"
_raw_sample="$(printf ':100644 100644 1111111 2222222 M\tknowledge-base/a.md\n')"
if [ "$(printf '%s\n' "$_raw_sample" | bash "$_fz_mg" pull_request 2>&1)" = false ] \
  && [ "$(printf '%s\n' "$_raw_sample" | bash "$_fz_mg" merge_group 2>&1)" = true ]; then
  pass "frozen pre-#13850 raw-row classifier emits false on pull_request and true on merge_group (control)"
else
  fail "frozen pre-#13850 raw-row classifier control failed"
fi

for spec in \
  "e2e|Classify e2e applicability|scripts/ci-e2e-classify.sh" \
  "shard-totality-mutations|Classify shard-totality applicability|scripts/ci-shard-totality-classify.sh" \
  "test-webplat-mutations|Classify webplat-mutations applicability|scripts/ci-shard-totality-classify.sh"; do
  job="${spec%%|*}"; rest="${spec#*|}"; prefix="${rest%%|*}"; classifier="${rest#*|}"
  echo "── $job"
  run_case "$job" "$prefix" "$classifier" md      false
  run_case "$job" "$prefix" "$classifier" code    true
  run_case "$job" "$prefix" "$classifier" shallow true "base_ref_resolves=no" "fatal:"
  run_case "$job" "$prefix" "$classifier" weak    true
  run_case "$job" "$prefix" "$classifier" mixed   true
  run_case "$job" "$prefix" "$classifier" big     true
  run_case "$job" "$prefix" "$classifier" symlink    true
  run_case "$job" "$prefix" "$classifier" execbit    true
  run_case "$job" "$prefix" "$classifier" modeflip   true
  run_case "$job" "$prefix" "$classifier" typechg    true
  run_case "$job" "$prefix" "$classifier" delete     true
  run_case "$job" "$prefix" "$classifier" transition true
  if [ "$job" = "test-webplat-mutations" ]; then
    run_case "$job" "$prefix" "$classifier" nonpr true
  fi
done

# ── e2e merge_group + push + #10287 ownership-shim executed cases (#13850) ──
run_e2e_mg_case() { # <mode> <expect: true|false> <expect_fallback: 0|1> [warn-needle...]
  local mode="$1" expect="$2" expect_fb="$3"; shift 3
  local root work out step_file rc got warn base_sha head_sha ev_name="merge_group"
  assert_fixture_dir "$WORK_ROOT"
  root="$WORK_ROOT/e2e-$mode"
  mkdir -p "$root" || { fail "mkdir failed (e2e/$mode)"; return; }
  assert_fixture_dir "$root"
  work="$root/work"
  assert_fixture_dir "$work"
  out="$root/github_output"
  step_file="$root/step.sh"
  mkdir -p "$work" "$root/tmp"
  extract_step "e2e" "Classify e2e applicability" "$step_file" || { fail "extract step (e2e/$mode)"; rm -rf "$root"; return; }

  local g=(env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY
           -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE -u GIT_CEILING_DIRECTORIES
           GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t
           GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t git -C "$work")
  "${g[@]}" init -q -b main
  mkdir -p "$work/scripts" "$work/knowledge-base"
  if [ "$mode" = "mg_transition" ]; then
    frozen_pr_only_raw_classifier > "$work/scripts/ci-e2e-classify.sh"
  else
    cp "$REPO_ROOT/scripts/ci-e2e-classify.sh" "$work/scripts/ci-e2e-classify.sh"
  fi
  printf 'x\n' > "$work/knowledge-base/a.md"
  printf 'readme\n' > "$work/README.md"
  "${g[@]}" add -A
  "${g[@]}" commit -q -m base
  base_sha="$("${g[@]}" rev-parse HEAD)"

  case "$mode" in
    mg_md)
      printf 'z\n' > "$work/knowledge-base/a.md"
      "${g[@]}" add -A; "${g[@]}" commit -q -m doc1 ;;
    mg_md2)
      printf 'z1\n' > "$work/knowledge-base/a.md"
      "${g[@]}" add -A; "${g[@]}" commit -q -m doc1
      printf 'z2\n' > "$work/README.md"
      "${g[@]}" add -A; "${g[@]}" commit -q -m doc2 ;;
    mg_code|mg_weak|push_tampered)
      mkdir -p "$work/apps"
      printf 'y\n' > "$work/apps/x.ts"
      "${g[@]}" add -A; "${g[@]}" commit -q -m code1 ;;
    mg_mixed)
      printf 'z\n' > "$work/knowledge-base/a.md"
      "${g[@]}" add -A; "${g[@]}" commit -q -m doc1
      mkdir -p "$work/apps"
      printf 'y\n' > "$work/apps/x.ts"
      "${g[@]}" add -A; "${g[@]}" commit -q -m code2 ;;
    mg_delete)
      rm -f "$work/README.md"
      "${g[@]}" add -A; "${g[@]}" commit -q -m del1 ;;
    mg_symlink)
      ln -s ../README.md "$work/knowledge-base/link.md"
      "${g[@]}" add -A; "${g[@]}" commit -q -m sym1 ;;
    mg_execbit)
      printf 'z\n' > "$work/knowledge-base/exec.md"
      "${g[@]}" add -A; "${g[@]}" update-index --chmod=+x knowledge-base/exec.md
      "${g[@]}" commit -q -m exec1 ;;
    mg_gitlink)
      "${g[@]}" update-index --add --cacheinfo "160000,$base_sha,knowledge-base/sub.md"
      "${g[@]}" commit -q -m gitlink1 ;;
    mg_big)
      mkdir -p "$work/aa" "$work/knowledge-base/big"
      printf 'y\n' > "$work/aa/x.ts"
      local i=0
      while [ "$i" -lt 1500 ]; do
        printf 'z\n' > "$work/knowledge-base/big/a-rather-long-markdown-file-name-to-fill-the-pipe-buffer-$i.md"
        i=$((i + 1))
      done
      "${g[@]}" add -A; "${g[@]}" commit -q -m big1 ;;
    mg_non_ancestor)
      "${g[@]}" checkout -q --orphan side
      printf 'side\n' > "$work/knowledge-base/a.md"
      "${g[@]}" add -A; "${g[@]}" commit -q -m side1 ;;
    *)
      printf 'z\n' > "$work/knowledge-base/a.md"
      "${g[@]}" add -A; "${g[@]}" commit -q -m doc1 ;;
  esac
  head_sha="$("${g[@]}" rev-parse HEAD)"

  if [ "$mode" = "mg_weak" ]; then
    # Commit tampered classifier in head_sha too so BOTH working-tree exec and `git show MERGE_GROUP_HEAD_SHA:...` fail (TD-3).
    printf '#!/usr/bin/env bash\nprintf "false\\n"\n' > "$work/scripts/ci-e2e-classify.sh"
    "${g[@]}" add scripts/ci-e2e-classify.sh
    "${g[@]}" commit -q -m tamper
    head_sha="$("${g[@]}" rev-parse HEAD)"
  elif [ "$mode" = "push_tampered" ]; then
    printf '#!/usr/bin/env bash\nprintf "false\\n"\n' > "$work/scripts/ci-e2e-classify.sh"
  fi
  if [ "$mode" = "mg_tag_sha" ]; then
    "${g[@]}" tag -a -m "annotated base" vbase "$base_sha"
    base_sha="$("${g[@]}" rev-parse vbase)"
  fi
  # Pass resolvable 7-hex short SHA (passes `git cat-file -t` without 40-hex regex) to prove the regex non-vacuously (TD-3).
  [ "$mode" = "mg_bad_sha" ] && base_sha="${base_sha:0:7}"
  [ "$mode" = "mg_missing_sha" ] && head_sha=""
  [ "$mode" = "mg_head_mismatch" ] && head_sha="$base_sha"
  [ "$mode" = "push_tampered" ] && ev_name="push"

  : > "$out"
  warn="$root/stdout"
  local step_env=(
    HOME="$root" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
    EVENT_NAME="$ev_name"
    RUNNER_TEMP="$root/tmp" GITHUB_OUTPUT="$out"
  )
  if [ "$ev_name" = "merge_group" ]; then
    step_env+=(MERGE_GROUP_BASE_SHA="$base_sha" MERGE_GROUP_HEAD_SHA="$head_sha")
  fi
  (
    cd "$work" || exit 97
    env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE \
      "${step_env[@]}" \
      bash --noprofile --norc -eo pipefail "$step_file"
  ) > "$warn" 2>&1
  rc=$?
  got="$(sed -n 's/^applicable=//p' "$out" | tail -1)"
  if [ "$rc" -eq 0 ] && [ "$got" = "$expect" ]; then
    pass "e2e/$mode: applicable=$expect"
  else
    fail "e2e/$mode: want applicable=$expect got='${got}' rc=$rc ($(tr '\n' ' ' < "$warn" | cut -c1-240))"
  fi
  if [ "$expect_fb" = "0" ]; then
    if grep -qF 'fell back to enum-failed' "$warn"; then
      fail "e2e/$mode: unexpected enum-failed fallback ($(tr '\n' ' ' < "$warn" | cut -c1-240))"
    else
      pass "e2e/$mode: zero enum-failed fallback"
    fi
  else
    if grep -qF 'fell back to enum-failed' "$warn"; then
      pass "e2e/$mode: emitted enum-failed fallback warning"
    else
      fail "e2e/$mode: missing enum-failed fallback warning ($(tr '\n' ' ' < "$warn" | cut -c1-240))"
    fi
  fi
  local needle
  for needle in "$@"; do
    if grep -qF -e "$needle" "$warn"; then
      pass "e2e/$mode: warning names cause ($needle)"
    else
      fail "e2e/$mode: warning lacks '$needle' ($(tr '\n' ' ' < "$warn" | cut -c1-240))"
    fi
  done
  rm -rf "$root"
}

run_e2e_dubious_ownership_case() { # #10287: git 2.34.1 dubious-ownership shim over symlinked repo path
  local root real_work link_work shim_dir out step_file real_git base_sha head_sha rc got warn
  assert_fixture_dir "$WORK_ROOT"
  root="$WORK_ROOT/e2e-ownership"
  mkdir -p "$root" || { fail "mkdir failed (e2e/ownership)"; return; }
  assert_fixture_dir "$root"
  real_work="$root/real-repo"
  link_work="$root/link-repo"
  shim_dir="$root/shim-bin"
  assert_fixture_dir "$real_work"
  assert_fixture_dir "$shim_dir"
  mkdir -p "$real_work" "$shim_dir" "$root/tmp"
  ln -s "$real_work" "$link_work"
  step_file="$root/step.sh"
  extract_step "e2e" "Classify e2e applicability" "$step_file" || { fail "extract step (e2e/ownership)"; rm -rf "$root"; return; }

  local g=(env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY
           -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE -u GIT_CEILING_DIRECTORIES
           GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t
           GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t git -C "$real_work")
  "${g[@]}" init -q -b main
  mkdir -p "$real_work/scripts" "$real_work/knowledge-base"
  cp "$REPO_ROOT/scripts/ci-e2e-classify.sh" "$real_work/scripts/ci-e2e-classify.sh"
  printf 'x\n' > "$real_work/knowledge-base/a.md"
  "${g[@]}" add -A
  "${g[@]}" commit -q -m base
  base_sha="$("${g[@]}" rev-parse HEAD)"
  "${g[@]}" update-ref refs/remotes/origin/main HEAD
  "${g[@]}" checkout -q -b pr
  printf 'z\n' > "$real_work/knowledge-base/a.md"
  "${g[@]}" add -A
  "${g[@]}" commit -q -m doc1
  head_sha="$("${g[@]}" rev-parse HEAD)"

  real_git="$(command -v git)"
  cat > "$shim_dir/git" <<SHIM
#!/usr/bin/env bash
REAL_GIT="$real_git"
# Allow writing/reading explicit config files (mirrors git config --file running outside repo discovery)
if [ "\${1:-}" = "config" ] && [ "\${2:-}" = "--file" ]; then
  exec "\$REAL_GIT" "\$@"
fi
# Emulate Git 2.34.1 CVE-2022-24765 safe.directory check: ignore -c safe.directory, require exact physical
# \$(pwd -P) entry inside a readable GIT_CONFIG_GLOBAL file outside RUNNER_TEMP (live pre-trap check).
phys="\$(pwd -P)"
ok=0
if [ -n "\${GIT_CONFIG_GLOBAL:-}" ] && [ -f "\$GIT_CONFIG_GLOBAL" ] && [ -r "\$GIT_CONFIG_GLOBAL" ]; then
  case "\$GIT_CONFIG_GLOBAL" in
    "\${RUNNER_TEMP:-/nonexistent}"/*)
      printf 'fatal: GIT_CONFIG_GLOBAL must not reside under host-mounted RUNNER_TEMP\n' >&2
      exit 127
      ;;
  esac
  while IFS= read -r entry; do
    if [ "\$entry" = "\$phys" ]; then ok=1; break; fi
  done < <("\$REAL_GIT" config --file "\$GIT_CONFIG_GLOBAL" --get-all safe.directory 2>/dev/null || true)
fi
if [ "\$ok" -ne 1 ]; then
  printf 'fatal: detected dubious ownership in repository at '\''%s'\''\n' "\$phys" >&2
  exit 128
fi
exec "\$REAL_GIT" "\$@"
SHIM
  chmod +x "$shim_dir/git"

  # Negative controls proving the shim is non-vacuous
  local neg_rc=0
  ( cd "$link_work" && PATH="$shim_dir:$PATH" GIT_CONFIG_GLOBAL=/dev/null "$shim_dir/git" rev-parse HEAD ) >/dev/null 2>&1 || neg_rc=$?
  if [ "$neg_rc" -eq 128 ]; then pass "e2e/ownership shim control: /dev/null exits 128"
  else fail "e2e/ownership shim control: /dev/null want 128 got $neg_rc"; fi

  local bad_cfg="$root/logical.gitconfig"
  "$real_git" config --file "$bad_cfg" --add safe.directory "$link_work"
  neg_rc=0
  ( cd "$link_work" && PATH="$shim_dir:$PATH" GIT_CONFIG_GLOBAL="$bad_cfg" "$shim_dir/git" rev-parse HEAD ) >/dev/null 2>&1 || neg_rc=$?
  if [ "$neg_rc" -eq 128 ]; then pass "e2e/ownership shim control: logical symlink path exits 128"
  else fail "e2e/ownership shim control: logical symlink path want 128 got $neg_rc"; fi

  neg_rc=0
  ( cd "$link_work" && PATH="$shim_dir:$PATH" GIT_CONFIG_GLOBAL=/dev/null "$shim_dir/git" -c "safe.directory=$real_work" rev-parse HEAD ) >/dev/null 2>&1 || neg_rc=$?
  if [ "$neg_rc" -eq 128 ]; then pass "e2e/ownership shim control: -c safe.directory ignored (exits 128)"
  else fail "e2e/ownership shim control: -c safe.directory want 128 got $neg_rc"; fi

  # Positive PR + merge_group runs through the symlinked path under dubious-ownership shim
  out="$root/gh-pr.out"; : > "$out"; warn="$root/pr.stdout"
  (
    cd "$link_work" || exit 97
    env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE \
      PATH="$shim_dir:$PATH" HOME="$root" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
      EVENT_NAME=pull_request GITHUB_BASE_REF=main RUNNER_TEMP="$root/tmp" GITHUB_OUTPUT="$out" \
      bash --noprofile --norc -eo pipefail "$step_file"
  ) > "$warn" 2>&1
  rc=$?; got="$(sed -n 's/^applicable=//p' "$out" | tail -1)"
  if [ "$rc" -eq 0 ] && [ "$got" = "false" ] && ! grep -qF 'fell back to enum-failed' "$warn"; then
    pass "e2e/ownership pull_request docs-only resolves under git 2.34.1 shim (applicable=false, #10287)"
  else
    fail "e2e/ownership pull_request failed: rc=$rc got='$got' ($(tr '\n' ' ' < "$warn" | cut -c1-240))"
  fi

  out="$root/gh-mg.out"; : > "$out"; warn="$root/mg.stdout"
  (
    cd "$link_work" || exit 97
    env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE \
      PATH="$shim_dir:$PATH" HOME="$root" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
      EVENT_NAME=merge_group MERGE_GROUP_BASE_SHA="$base_sha" MERGE_GROUP_HEAD_SHA="$head_sha" \
      RUNNER_TEMP="$root/tmp" GITHUB_OUTPUT="$out" \
      bash --noprofile --norc -eo pipefail "$step_file"
  ) > "$warn" 2>&1
  rc=$?; got="$(sed -n 's/^applicable=//p' "$out" | tail -1)"
  if [ "$rc" -eq 0 ] && [ "$got" = "false" ] && ! grep -qF 'fell back to enum-failed' "$warn"; then
    pass "e2e/ownership merge_group docs-only resolves under git 2.34.1 shim (applicable=false)"
  else
    fail "e2e/ownership merge_group failed: rc=$rc got='$got' ($(tr '\n' ' ' < "$warn" | cut -c1-240))"
  fi
  # Verify container-local /tmp scratch dir was used and zero files leaked into host-mounted $RUNNER_TEMP (SE-G2-05).
  if [ -z "$(ls -A "$root/tmp")" ]; then
    pass "e2e/ownership RUNNER_TEMP stayed empty (zero host bind-mount leaks)"
  else
    fail "e2e/ownership leaked files into RUNNER_TEMP: $(ls -A "$root/tmp")"
  fi
  rm -rf "$root"
}

echo "── e2e merge_group + push + #10287 ownership-shim"
run_e2e_mg_case mg_md            false 0
run_e2e_mg_case mg_md2           false 0
run_e2e_mg_case mg_code          true  0
run_e2e_mg_case mg_mixed         true  0
run_e2e_mg_case mg_delete        true  0
run_e2e_mg_case mg_symlink       true  0
run_e2e_mg_case mg_execbit       true  0
run_e2e_mg_case mg_gitlink       true  0
run_e2e_mg_case mg_weak          true  0
run_e2e_mg_case mg_transition    true  0
run_e2e_mg_case mg_big           true  0
run_e2e_mg_case mg_bad_sha       true  1 "mg_base_ok=no"
run_e2e_mg_case mg_missing_sha   true  1 "mg_head_ok=no"
run_e2e_mg_case mg_tag_sha       true  1 "mg_base_ok=no"
run_e2e_mg_case mg_head_mismatch true  1 "head_match=no"
run_e2e_mg_case mg_non_ancestor  true  1 "is_ancestor=no"
run_e2e_mg_case push_tampered    true  0
run_e2e_dubious_ownership_case

total=$((PASS + FAIL))
if [ "$total" -lt 109 ]; then
  printf '[FATAL] assertion floor: only %s assertions ran, want >=109\n' "$total" >&2
  exit 1
fi
echo
echo "Guard: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
