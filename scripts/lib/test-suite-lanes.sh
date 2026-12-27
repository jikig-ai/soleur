# shellcheck shell=bash
# shellcheck disable=SC2034  # the override arrays are consumed by files that SOURCE this one
#   (scripts/test-all.sh, scripts/lib/test-suite-lanes.test.sh); shellcheck analyses one file
#   at a time and cannot see a cross-file consumer.
# test-suite-lanes.sh — per-suite concurrency-lane declarations for
# scripts/test-all.sh's parallel scheduling mode (#8231).
#
# THE MODEL. Every suite carries a set of resource TOKENS. Two suites may not be
# in flight together when their token sets intersect; the token `*` intersects
# EVERYTHING, which is what makes it a drain barrier (the pool must be empty
# before a `*` suite launches and stays empty until it is reaped). In the pooled
# backfill scheduler the runner PARKS a `*` suite and launches it at the drain,
# after every non-`*` suite (#12231): exclusive but ordered last, delaying nothing
# registered behind it. SOLEUR_PJ_FIFO=1 and the serial fallbacks keep the old
# registration-position behaviour. Suites that share a non-`*` token keep
# registration order. An empty token set is a fully independent suite.
#
# WHY TOKENS AND NOT LANES. A `parallel` / `serial` / `serial-after:<label>`
# vocabulary cannot express what the collision inventory actually contains:
# `serial` still leaves P-1 siblings in flight (the cf-tunnel battery fails on
# ANY concurrent change under scripts/ or .github/ — it needs a drained pool,
# not a slot), and `serial-after` orders one pair while doing nothing about a
# third writer (ordering is not exclusion). One mechanism — a token set whose
# members are mutually exclusive — expresses both.
#
# DECLARATIONS ARE DERIVED FIRST AND HAND-WRITTEN SECOND. A table that started
# empty against ~680 registrations and defaulted unlisted labels to a barrier
# would ship a parallel mode SLOWER than serial. The classifier below reads the
# suite's own source for the signals it can see; the override table covers what
# a grep cannot see (the collision inventory: whole-box observers, shared
# artifacts, live-worktree assertions). An override WINS — it is the full token
# set for that label, not an addition — because an override exists precisely
# when derivation cannot see the real resource. An EMPTY override may only clear
# a named non-lock false positive (a comment-line repo:index, cpu:pool or
# artifact:_site hit, named in its reason); it may never mask lock:test-all,
# which after #14252 is a code-line mention of the runner by definition — move
# the mention off the code line instead. Section 6 of the lanes test enforces it.
#
# FAIL CLOSED, PER SUITE, NEVER PER RUN. A suite the classifier cannot map to a
# readable file resolves to `*` — that suite gets a drain barrier, the run does
# not fall back. Every override entry carries a machine-checked `reason`, the
# exclusion shape scripts/lint-orphan-test-suites.sh already uses (#7076).
#
# CONSUMERS. scripts/test-all.sh and scripts/workflow-consumer-suites.sh call
# lane_tokens_for at dispatch. The census (scripts/lib/test-suite-lanes.test.sh)
# walks the same entries against --enumerate output: every emitted label
# resolves, every override names an emitted label, every override carries a
# non-empty reason.
#
# BASH 3.2. No `declare -A`: the runner indexes by linear scan over parallel
# arrays, the same idiom as _SHARD_M_* in test-all.sh. This file may execute no
# command at source time beyond array assignments and function definitions —
# every consumer sources it, and a side effect in one lands in all of them.

LANE_OVERRIDE_LABELS=()
LANE_OVERRIDE_TOKENS=()
LANE_OVERRIDE_REASONS=()

# lane_declare <label> <tokens> <reason>
#   <label>  the registration label --enumerate emits, NEVER a file path (the
#            two drift: orphan-process-reaper-mutations registers the singular
#            orphan-process-reaper-mutation.test.sh; blog-link-validation names
#            no path at all).
#   <tokens> space-separated resource tokens, or `*` for a drain barrier.
#   <reason> a citation a reviewer can check — the collision-inventory row or
#            the mechanism name. Empty reasons fail the census.
lane_declare() {
  LANE_OVERRIDE_LABELS+=("$1")
  LANE_OVERRIDE_TOKENS+=("$2")
  LANE_OVERRIDE_REASONS+=("$3")
}

# --- The override table ------------------------------------------------------
# Seeded from the collision inventory in
# knowledge-base/project/plans/archive/20261013-051752-2026-09-17-feat-parallel-local-test-all-suites-plan.md
# (C1-C8), each verified against the live tree.

# C1+C2: asserts on the LIVE worktree — TREE_BEFORE/TREE_AFTER are a
# `git -C "$REPO_ROOT" status --porcelain` pair bracketing every mutation arm,
# so ANY suite that creates, modifies or deletes a file under scripts/ or
# .github/ during its window produces a false FAIL reading as a sandbox escape.
# A slot is not enough; it needs a drained pool.
lane_declare "scripts/cf-tunnel-liveness-gate-mutations" "*" \
  "C1/C2: live-worktree TREE_BEFORE/TREE_AFTER assertion over scripts/+.github/, plus a bare git status that rewrites .git/index"

# C8: whole-box observers — a suite whose verdict reads the machine's process
# table observes a population the pool changed. The reaper walks /proc for
# orphans; the capacity suite's subject IS the sibling-run census.
lane_declare "scripts/orphan-process-reaper" "*" \
  "C8: walks /proc and reaps by process-set observation — a worker pool is exactly the population it reads"
lane_declare "scripts/orphan-process-reaper-mutations" "*" \
  "C8: mutation half of the same /proc-observing subject"
lane_declare "scripts/test-all-capacity-signal" "*" \
  "C8: its subject is the host's sibling-run capacity verdict — meaningless beside a worker pool"

# C6: the infra runner is a suite that IS a pool — run-registered-suites.sh
# dispatches at xargs -P min(nproc,6). Beside J workers that is J + 6 processes
# of load, and it is the suite #7376 names. A drain barrier bounds it honestly.
lane_declare "apps/web-platform/infra/run-registered-suites.sh" "*" \
  "C6: carries its own xargs -P min(nproc,6) inner pool — a slot still oversubscribes by its inner width"
lane_declare "plugins/soleur/test/apply-delivery-gap-follower.test.sh" "*" \
  "C6 (#14131): carries its own xargs -P 8 inner pool — starved scripts/test-all-parallel-scheduler on Leg 12/12 (run 49551880375)"

# C7: the two vitest registrations share apps/web-platform's node_modules/.vite
# cache and working directory. Mutual exclusion between the pair; the rest of
# the pool cannot reach the cache.
lane_declare "apps/web-platform [repo-wide+component]" "fs:node_modules_vite" \
  "C7: shares apps/web-platform/node_modules/.vite with the [unit] registration"
lane_declare "apps/web-platform [unit]" "fs:node_modules_vite" \
  "C7: shares apps/web-platform/node_modules/.vite with the [repo-wide+component] registration"

# C3: _site/ is a SHARED WRITE TARGET two registrations produce — a
# producer/producer race, invisible to the repo-write boundary because _site/
# is gitignored. The shared token excludes every writer including a third one
# an after= edge could not name. Registration order already launches the
# producer first, so no separate ordering edge is needed.
lane_declare "blog-link-validation" "artifact:_site" \
  "C3: builds the Eleventy _site/ output the bun-side suites can also touch"
lane_declare "plugins/soleur" "artifact:_site" \
  "C3: the bun-test recursion covers the built-site suites (seo-aeo-drift-guard, segment-b-positioning-guard, apply-form-contract via test/lib/built-site.ts), which read repo _site/ under SEO_AEO_SKIP_BUILD=1"

# #6496: the corpus's one wall-clock ASSERTION — `elapsedMs < 500` inside
# scripts/md-to-mrkdwn.test.mjs. Concurrent load is the exact input that fires
# it, and there is no margin: unlike a `timeout N` safety bound on a fixture
# (headroom is built in), an assertion against elapsed time reads the load
# directly.
lane_declare "scripts/md-to-mrkdwn" "*" \
  "#6496: asserts elapsed_ms < 500 — a wall-clock verdict, not a safety bound"

# #14131: asserts parser execution finishes under a tight wall-clock bound (RS-PARSE:bound
# M40 nest-xargs explicitly fails on CPU load rather than a catch; observed in W=4 smoke run
# 49515382807 Leg 2/12).
lane_declare "plugins/soleur/test/review-seat-guard-hook.test.sh" "*" \
  "#14131: asserts RS-PARSE:bound M40 parser wall-clock budget — fails under concurrent CPU load (smoke run 49515382807 Leg 2/12)"

# #14131: R3g/R3h asserts exact poll count (2 reads) inside a 4s integer-second wall-clock
# budget with 2s delays + 1s interval; CPU scheduling jitter under W=4 drops reads from 2 to 1
# (observed in r1 w4 run 49583068436 Leg 6/12).
lane_declare "tests/scripts/keyward-enroll-readback" "*" \
  "#14131: asserts R3g/R3h exact read count inside 4s real-time budget — fails under concurrent CPU load (run 49583068436 Leg 6/12)"

# The scheduler's own suites. They drive sandboxed copies of the runner through
# fixture registrations; the fixtures' scheduling assertions are meaningless if
# the suites themselves are scheduled beside arbitrary load (#14131: bf5's 50ms
# S:indB<E:holdT overlap window missed by 16ms beside apply-delivery-gap-follower
# on Leg 12/12 in run 49551880375). Keep contention on lock:test-all and drain-
# isolate the timing-sensitive scheduler and benchmark suites with `*`.
lane_declare "scripts/test-all-parallel-scheduler" "*" \
  "self-SUT (#14131): drives 50ms overlap fixtures in sandboxed test-all.sh copies (flaked beside xargs -P 8 load in run 49551880375 Leg 12/12)"
lane_declare "scripts/test-all-parallel-contention" "lock:test-all" \
  "self-SUT: drives the advisory-lock and token-serialization arms"
lane_declare "scripts/test-all-parallel-benchmark" "*" \
  "self-SUT (#14131): times sandboxed runner arms — wall-clock is the measurement and requires a quiet host"


# --- The classifier ----------------------------------------------------------

# _lane_suite_file <argv...> — map a registration's argv to the suite's readable
# source file. Prints the repo-relative path on success, nothing on failure.
#
# Covers the measured argv shapes in --enumerate-commands output:
#   bash <path>                          -> $2
#   python3 [safe-flags] <path>.py       -> <path>.py (skips -I|-B|-u|-s|-S|-E|-O|-OO; other -* fails closed)
#   python3 [safe-flags] -m unittest m   -> m with . -> / + .py
#   python3 [safe-flags] -m pytest [0-arg flags] <single-path> -> <single-path> (fails closed on bare/multi/unknown -*)
#   node --test <path>                   -> last element
#   bun test <path-or-dir>               -> last element (a directory maps to itself)
#   env [VAR= ...] bash <script>         -> the bash operand
#   <direct-path>                        -> $1
_lane_suite_file() {
  local a0="${1:-}"
  case "$a0" in
    bash|sh|dash|zsh|ksh)
      [[ -n "${2:-}" ]] && printf '%s\n' "$2"
      return 0
      ;;
    python3|python|pytest)
      shift
      while [[ $# -gt 0 ]]; do
        case "$1" in
          -m)
            case "${2:-}" in
              unittest)
                local mod="${3:-}"
                [[ -n "$mod" ]] && printf '%s\n' "${mod//.//}.py"
                return 0
                ;;
              pytest)
                # pytest [0-arg flags] <single-path> — fail closed on bare `-m pytest`,
                # unknown/value-taking flags (`-c`, `-k`, `--ignore`), or multiple targets.
                shift 2
                local _pt_target="" _pt_n=0
                while [[ $# -gt 0 ]]; do
                  case "$1" in
                    -q|-v|-vv|-vvv|-s|-x|--quiet|--verbose|--no-header) shift ;;
                    -*) return 0 ;;
                    *)
                      _pt_target="$1"
                      _pt_n=$(( _pt_n + 1 ))
                      (( _pt_n > 1 )) && return 0
                      shift
                      ;;
                  esac
                done
                [[ $_pt_n -eq 1 ]] && printf '%s\n' "$_pt_target"
                return 0
                ;;
            esac
            return 0
            ;;
          -I|-B|-u|-s|-S|-E|-O|-OO) shift ;;
          # `-c` (inline code) and unknown options (e.g. `-W <arg>`) fail closed to empty -> `*`.
          -*) return 0 ;;
          *) printf '%s\n' "$1"; return 0 ;;
        esac
      done
      return 0
      ;;
    node|bun)
      # `node --test <path>` / `bun test <path>` — the path is the last argument.
      local last="${!#}"
      [[ "$last" != "$a0" && -n "$last" ]] && printf '%s\n' "$last"
      return 0
      ;;
    env)
      # `env [VAR= ...] bash <script>` — the element after `bash`.
      local seen_bash=0 a
      for a in "$@"; do
        if (( seen_bash == 1 )); then printf '%s\n' "$a"; return 0; fi
        [[ "$a" == "bash" ]] && seen_bash=1
      done
      return 0
      ;;
    *)
      # A direct executable path or an unrecognised argv0.
      printf '%s\n' "$a0"
      return 0
      ;;
  esac
}

# lane_tokens_for <label> <argv...> — the suite's resource-token set, printed
# space-separated (empty means fully independent). Consults the override table
# first — an override IS the label's token set, not an addition — then derives
# from the suite's own source.
#
# Derived signals, each conservative in the direction it can be wrong:
#   test-all.sh mentioned on a non-comment line -> lock:test-all  (self-SUT
#       spawner: drives a nested copy of this runner — sandboxed, enumerated or
#       lock-neutered today, and mutually serialized here so two of them never
#       run their nested walks side by side). Full-line `#` comments, indented
#       or not, are stripped first: a header that only names the runner is not
#       a spawner (#14252). A trailing `cmd  # test-all.sh` still counts.
#   The three signals below still match comment lines too.
#   git -C $REPO_ROOT <state-changing verb>  -> repo:index     (live-repo git
#       that refreshes .git/index — index.lock contention is a measured failure
#       mode of this boundary; read-only verbs ls-files/rev-parse/grep/show/
#       cat-file do not refresh and are not matched)
#   xargs ... -P / --max-pool-size           -> cpu:pool       (the suite carries
#       its own inner pool; mutually serialized so inner widths never multiply)
#   _site/ mentioned in the body             -> artifact:_site (shared build
#       output, gitignored — the boundary cannot see the race)
#   suite file unmappable or unreadable      -> *              (fail closed:
#       a suite the classifier cannot read gets a drain barrier, never a guess)
lane_tokens_for() {
  local label="$1"; shift
  local i
  for (( i = 0; i < ${#LANE_OVERRIDE_LABELS[@]}; i++ )); do
    if [[ "${LANE_OVERRIDE_LABELS[i]}" == "$label" ]]; then
      printf '%s\n' "${LANE_OVERRIDE_TOKENS[i]}"
      return 0
    fi
  done
  _lane_derive "$@"
}

# _lane_derive <argv...> — the classifier WITHOUT the override lookup: the token set the suite's own source
# derives. lane_tokens_for calls it after the lookup misses (behaviour unchanged); a guard calls it directly to ask
# what the classifier derives for a label whose override would otherwise mask the answer (#12013).
_lane_derive() {
  local f
  f="$(_lane_suite_file "$@")"
  if [[ -z "$f" || ! -r "$f" || -d "$f" ]]; then
    printf '*\n'
    return 0
  fi
  local toks=""
  # Full-line comments do not count for the lock signal only (#14252): a header that merely NAMES the runner is not a
  # spawner. ONE anchored grep on the file: the first non-blank character of the matching line is not `#`
  # (`^[[:space:]]*` then an optional run that starts with a non-space non-`#` character). Never `grep -v | grep -q`
  # (under pipefail the early-exiting consumer SIGPIPEs the producer on a large body and the lock silently vanishes),
  # and no capture + here-string either: that costs a subshell and a temp file per lookup (~9 ms vs ~2 ms, measured).
  # LC_ALL=C (byte-wise): under a UTF-8 locale `.*` cannot cross an invalid byte, so the lock silently dropped on such a
  # line, and comment-heavy bodies ran ~30x slower through the multibyte matcher (105 ms vs 5 ms on 16 K lines).
  LC_ALL=C grep -qE '^[[:space:]]*([^[:space:]#].*)?test-all\.sh' "$f" 2>/dev/null && toks+="lock:test-all "
  grep -qE 'git -C ["'"'"']?\$[{]?(REPO_ROOT|REPO)["'"'"']? (status|diff|add|commit|checkout|restore|reset|stash|worktree|tag|merge|rebase|push|pull|fetch)' "$f" 2>/dev/null \
    && toks+="repo:index "
  grep -qE 'xargs[^|]*-P|--max-pool-size' "$f" 2>/dev/null && toks+="cpu:pool "
  grep -qE '_site/' "$f" 2>/dev/null && toks+="artifact:_site "
  printf '%s\n' "${toks% }"
}

# lane_tokens_conflict <setA> <setB> — exit 0 when the two token sets may not be
# in flight together: `*` intersects everything (the drain barrier; the pooled
# backfill runner launches such a suite last, at the drain), any shared token
# intersects pairwise. Pure — no filesystem access, safe in hot loops.
#
# `read -ra` on a herestring, NOT `for x in $1`: word splitting alone leaves the
# `*` token to pathname expansion, which would dissolve the drain barrier into
# the current directory's file list — measured bug, the * arm of the scheduler
# guard caught it.
lane_tokens_conflict() {
  local -a _A _B
  read -ra _A <<<"$1"
  read -ra _B <<<"$2"
  local a b
  for a in "${_A[@]+"${_A[@]}"}"; do
    [[ "$a" == "*" ]] && return 0
    for b in "${_B[@]+"${_B[@]}"}"; do
      [[ "$b" == "*" || "$a" == "$b" ]] && return 0
    done
  done
  for b in "${_B[@]+"${_B[@]}"}"; do [[ "$b" == "*" ]] && return 0; done
  return 1
}

# lane_tokens_has_star <set> — exit 0 when the token set contains the `*` token. The scheduler's "is this a
# drain-barrier suite" test: it tokenizes as lane_tokens_conflict does (read -ra: any whitespace, first line only), so
# the park decision and the conflict rule agree about what a star is. The agreement is pinned by test section 5b (#12231).
lane_tokens_has_star() {
  local -a _T
  read -ra _T <<<"$1"
  local t
  for t in "${_T[@]+"${_T[@]}"}"; do
    [[ "$t" == "*" ]] && return 0
  done
  return 1
}
