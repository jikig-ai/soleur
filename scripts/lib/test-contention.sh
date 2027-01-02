#!/usr/bin/env bash
# test-contention.sh — contention instrumentation for scripts/test-all.sh (#6789).
#
# WHY THIS EXISTS
# ---------------
# Parallel worktrees are this repo's documented workflow, but two sessions
# running `scripts/test-all.sh` concurrently could produce failures that look
# like real regressions. The mitigation used to be prose telling the operator
# to run `ps -ef | grep test-all` and wait — detection guidance for a human,
# not isolation, and it made every overlap a manual serialization.
#
# The contended resource is NOT a colliding path. It is a capacity: every
# suite's `mktemp` lands in the same machine-global tmpfs, which is RAM-backed,
# so its occupancy is memory withheld from both concurrent runs. The failure
# mode both implicated suites already document in-repo is a TIMEOUT
# (skill-security-scan.test.ts #4096; vitest.config.ts #3817/#4128), never a
# path collision. See the plan's Research Reconciliation table for the two
# refuted hypotheses and their discriminators.
#
# The probe functions only OBSERVE. The exception is tc_acquire's FIFO ticket
# queue (#8579): it mints/locks/sweeps ticket files under
# $LOCK_DIR/<name>.queue.d — that is the mechanism, and every failure arm still
# degrades to the pre-queue direct-acquire path. Every function is safe to call
# under `set -euo pipefail`.
#
# The live-wedged-holder class (#7697) is handled by two instruments: the
# lock wait itself is exec-bounded in session-state.sh (`timeout -k` around
# `flock -w`, because an inherited blocked SIGALRM mask defeats the in-process
# expiry — the bound signals only our own flock child), and each heartbeat
# reads the acquirer-minted $LOCK_DIR/<name>.holder marker so a wedged holder
# shows a frozen holder_progress_age while a corpse reads holder_alive=0.
# Neither path ever aborts or signals the holder.
#
# TEST SEAMS (all default to the real system; overridden only by the suite):
#   TC_PROC_ROOT     procfs root                  (default /proc)
#   TC_TMPDIR        the tmpfs under observation  (default ${TMPDIR:-/tmp})
#   TC_XDG_DIR       runtime dir                  (default $XDG_RUNTIME_DIR)
#   TC_SELF_PID      pid to exclude from the scan (default $$)
#   TC_MIN_AVAIL_MB  headroom floor in MB         (default 1024)
#   TC_NPROC         core count                   (default `nproc`)
#   TC_DF_CMD        the `df` binary              (default `df`)
#   TC_WAIT_HEARTBEAT_S  lock-wait heartbeat interval in seconds (default 60)
#   TC_QUEUE_TIMEOUT     ticket-queue wait budget  (default $TC_LOCK_TIMEOUT)
#   TC_QUEUE_POLL_S      queue head-check cadence  (default 5)
#   TC_LOADAVG_FILE      loadavg file path         (default $TC_PROC_ROOT/loadavg)
#   TC_CORES_OVERRIDE    core count override       (default $TC_NPROC / nproc)
#   TC_LOAD_WARN_MULT    high-load warn multiplier (default 1)

# Guard against double-source within a single shell (session-state.sh idiom).
if [[ "${_SOLEUR_TEST_CONTENTION_LOADED:-}" == "1" ]]; then
  return 0 2>/dev/null || true
fi
_SOLEUR_TEST_CONTENTION_LOADED=1

TC_PROC_ROOT="${TC_PROC_ROOT:-/proc}"
TC_TMPDIR="${TC_TMPDIR:-${TMPDIR:-/tmp}}"
TC_XDG_DIR="${TC_XDG_DIR:-${XDG_RUNTIME_DIR:-}}"
TC_SELF_PID="${TC_SELF_PID:-$$}"
TC_MIN_AVAIL_MB="${TC_MIN_AVAIL_MB:-1024}"
_TC_CLK_TCK="$(getconf CLK_TCK 2>/dev/null || echo 100)"

# session-state.sh supplies the advisory lock (Phase 3). Resolved relative to
# this lib so it works from any CWD; overridable for tests.
_tc_lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
TC_SESSION_STATE="${TC_SESSION_STATE:-$_tc_lib_dir/../../plugins/soleur/scripts/lib/session-state.sh}"
# A test-all.sh run is minutes, not seconds. with_lock's 30s default would fire
# the advisory path on essentially every genuine overlap, so size the wait to a
# full suite.
#
# RAISED 900 -> 3600 (#7545). 900s was SHORTER THAN THE THING IT WAITS FOR: the
# uncontended full gate is ~45 min (~2700 s) per ADR-133, and siblings were
# observed holding for 3,775 / 5,787 / 5,763 s. A budget at a third of the hold
# time cannot serialize two full gates — it expires by construction, fires
# LOCK_CONTENDED_PROCEEDING, and every queued run proceeds at once. That is the
# mechanism behind the six-concurrent-runs incident, not the absence of a lock.
#
# This is TUNING of ADR-133 Decision 3's own parameter, not a mechanism change:
# the timeout still PROCEEDS on expiry and NEVER aborts. ADR-133's 2026-08-11
# addendum names raising it as "a candidate the original Alternatives never
# considered", which is what distinguishes it from abort-on-timeout (a recorded
# rejection). Source of the 2700 s figure is ADR-133's recorded baseline rather
# than a fresh measurement — see the addendum for why one was not taken.
TC_LOCK_TIMEOUT="${TC_LOCK_TIMEOUT:-3600}"
# Shape-assert: a non-numeric value used to degrade to a graceful rc=99
# contended path via `flock -w`; since #8579 it also reaches `(( ))`
# arithmetic, where garbage is a fatal unbound-var abort under `set -u`.
[[ "$TC_LOCK_TIMEOUT" =~ ^[0-9]+$ ]] || TC_LOCK_TIMEOUT=3600

# How often to announce, while blocked, that this run is queued rather than hung.
#
# A silent multi-minute block is indistinguishable from a hang, and that
# ambiguity is what produces hand-kills and hand-queueing — the operator
# behaviour #7545 was filed about. Raising the budget above makes the silence
# LONGER, so the heartbeat ships with it rather than after it.
TC_WAIT_HEARTBEAT_S="${TC_WAIT_HEARTBEAT_S:-60}"

# FIFO ticket queue in front of the advisory lock (#8579).
#
# WHY: `flock -w` has no application-level queue. Every waiter ran the same
# independent bounded wait, so a holder outlasting TC_LOCK_TIMEOUT released ALL
# waiters at once — the six-concurrent-runs pileup moved, it did not leave
# (8,070 s measured 2026-09-22). Tickets under $LOCK_DIR/<name>.queue.d make
# only the queue head attempt the bounded acquire, so an overrun releases one
# run at a time, in mint order.
#
# TC_QUEUE_TIMEOUT bounds only the ticket wait and defaults to the lock
# budget: worst case stays today's shape (bounded wait -> contended proceed,
# never abort), spaced by arrival rather than synchronized. A non-head waiter
# past it proceeds contended with queue_timeout=1.
TC_QUEUE_TIMEOUT="${TC_QUEUE_TIMEOUT:-$TC_LOCK_TIMEOUT}"
# Head-check cadence: one flock -n probe per earlier ticket plus a readdir —
# deliberately cheap, not the ~6 s /proc walk the holder-naming draft cost
# (ADR-133).
TC_QUEUE_POLL_S="${TC_QUEUE_POLL_S:-5}"
# Shape-assert both knobs like every other operator-facing value in this file:
# a non-numeric TC_QUEUE_TIMEOUT is an unbound-var arithmetic error under
# `set -u` (aborts tc_acquire — violates never-abort), and TC_QUEUE_POLL_S=0
# makes _tc_queue_wait's `sleep` fail into a busy-spin on .alloc.
# [1-9] not [0-9]: `budget=0` never satisfies `_tc_queue_wait`'s
# `(( budget > 0 && waited >= budget ))` — 0 would be an UNBOUNDED wait, the
# wedge the knob exists to prevent.
[[ "$TC_QUEUE_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || TC_QUEUE_TIMEOUT="$TC_LOCK_TIMEOUT"
[[ "$TC_QUEUE_POLL_S" =~ ^[1-9][0-9]*$ ]] || TC_QUEUE_POLL_S=5

# Wall-clock ceiling above which a test-all.sh run is treated as no longer
# having a consumer (#7869).
#
# TWO consumers, deliberately sharing one number: tc_preamble excludes a sibling
# past it from the refusal count (so a run nobody is reading cannot hold this
# machine's full-gate capacity at zero), and the runner uses it to stop starting
# further suites in its own process. One knob, because two would drift and the
# pair only makes sense read together.
#
# THE VALUE IS SIZED ON CONTENDED ELAPSED RUNTIME, NOT ON THE UNCONTENDED BASELINE.
# ADR-133 records a ~2700 s uncontended full gate, and its 2026-08-11 addendum records
# 3775 / 5787 / 5763 s for three runs that were executing CONCURRENTLY. Those are
# elapsed-at-probe readings, NOT hold times — the 2026-08-19 addendum published a
# correction saying so, and at most one of the three held the lock. The distinction
# mattered for TC_LOCK_TIMEOUT, which is about holding; it does not diminish them here,
# because the quantity THIS knob compares against IS elapsed runtime. So 5787 s is a
# legitimate reading of how long a healthy run can be executing under contention, and a
# ceiling below it would curtail live work.
#
# 14400 s is ~2.5x that reading. Note the working margin is smaller than the raw ratio:
# _RUN_START_EPOCH is stamped before tc_acquire, so up to
# TC_QUEUE_TIMEOUT + TC_LOCK_TIMEOUT (7200 s at defaults — the ticket queue's
# wait plus the lock wait, #8579) is charged against the ceiling, leaving
# ~7200 s of execution budget — ~1.25x. Charging the wait is deliberate (it is
# the holder's own lifetime that must be bounded), but a future tuner should
# size against 7200, not 14400.
# NOT sanitized here: tc_report's sibling filter deliberately treats an
# unusable ceiling as "filter disabled — count every sibling" (fail-open to
# honest capacity). Callers doing arithmetic on it validate locally.
TC_RUNTIME_CEILING_S="${TC_RUNTIME_CEILING_S:-14400}"

# --- Capacity probes -------------------------------------------------------
# `df -P` pins POSIX single-line output so a long device name cannot wrap and
# shift the awk field indices. TC_DF_CMD is a test seam so a suite can pin a
# KNOWN avail/used% (the real `df` cannot be fixtured); it defaults to the real
# binary and every caller invokes it exactly as `df` would be.
TC_DF_CMD="${TC_DF_CMD:-df}"

tc_tmp_entry_count() {
  local d="${1:-$TC_TMPDIR}"
  [[ -d "$d" ]] || { printf '0\n'; return 0; }
  local n
  n=$(find "$d" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l) || n=0
  printf '%s\n' "${n// /}"
}

tc_avail_mb() {
  local d="${1:-$TC_TMPDIR}" kb
  kb=$("$TC_DF_CMD" -P -k "$d" 2>/dev/null | awk 'NR==2 {print $4}') || kb=""
  [[ "$kb" =~ ^[0-9]+$ ]] || { printf '0\n'; return 0; }
  printf '%s\n' $(( kb / 1024 ))
}

# Availability WITH a validity flag: prints "<mb> <ok>" from ONE df call.
#
# WHY A FLAG AND NOT JUST THE VALUE. tc_avail_mb above (and tc_used_pct /
# tc_used_bytes below) degrade an unreadable or unparseable probe to `0` — which
# is BELOW EVERY FLOOR. So "could not read the filesystem" and "read a
# critically low number" are the same number, and any consumer reading the value
# alone reports a degraded probe as a measured emergency. #7545's constraint 3
# forbids exactly that collapse: no uncertainty may be reported as a healthy
# box — and, symmetrically, none may be reported as a confident unhealthy one,
# because a verdict nobody can distinguish from a real reading is not a
# measurement.
#
# The existing degrade-to-0 contract is UNCHANGED for tc_avail_mb's callers;
# this is an additive second reader for the callers that need to tell the two
# apart. Pinned by M11b in scripts/test-all-capacity-signal.test.sh.
# shellcheck disable=SC2120  # optional dir arg mirrors tc_avail_mb; callers may pass one
tc_avail_mb_v() {
  local d="${1:-$TC_TMPDIR}" kb
  kb=$("$TC_DF_CMD" -P -k "$d" 2>/dev/null | awk 'NR==2 {print $4}') || kb=""
  if [[ "$kb" =~ ^[0-9]+$ ]]; then
    printf '%s 1\n' $(( kb / 1024 ))
    return 0
  fi
  printf '0 0\n'
  return 0
}

tc_used_pct() {
  local d="${1:-$TC_TMPDIR}" p
  p=$("$TC_DF_CMD" -P -k "$d" 2>/dev/null | awk 'NR==2 {gsub(/%/,"",$5); print $5}') || p=""
  [[ "$p" =~ ^[0-9]+$ ]] || { printf '0\n'; return 0; }
  printf '%s\n' "$p"
}

# Used BYTES on the mount a directory lives on.
#
# WHY THIS EXISTS. The per-suite probe records `tmp_delta=<ENTRY COUNT>`, but
# ADR-133's capacity verdict is about BYTES -- that ADR explicitly rejected
# count-based reasoning because 4,294 small entries held 160 MB (4.5%) while
# three trees held 3.1 GiB (88%). The quantity the advisory lock exists to
# protect had never been measured by the instrument shipped to measure it.
#
# `df`, NOT `du`. ADR-133's question is a MOUNT's capacity ("a machine-global
# RAM-backed 4 GiB /tmp at 86% full"), not a directory's size, and df answers it
# in O(1) with no recursive walk. Measured on this machine: `du -sk /tmp` took
# 2.15 s and `du -sk /var/tmp` did not finish in 115 s, so a du-based probe would
# have added an unbounded observer effect to the very run it instruments.
#
# PER-MOUNT BY CONSTRUCTION. It takes a directory and reports the mount that
# directory lives on; there is deliberately no "total scratch" variant. TMPDIR
# (/var/tmp, disk-backed) and TC_TMPDIR (/tmp, the tmpfs) are different mounts ON
# PURPOSE, and a single number spanning both would report health from whichever
# is roomier -- indistinguishable from a healthy mount, which is the exact
# fail-open the comment at test-all.sh:18-29 was written to prevent.
#
# Field 3 of `df -P -k` is Used in 1024-blocks. Degrades to 0 rather than
# failing: callers run inside the gate, so an exception on an unparseable
# reading would take a whole run down mid-flight.
tc_used_bytes() {
  local d="${1:-$TC_TMPDIR}" kb
  kb=$("$TC_DF_CMD" -P -k "$d" 2>/dev/null | awk 'NR==2 {print $3}') || kb=""
  [[ "$kb" =~ ^[0-9]+$ ]] || { printf '0\n'; return 0; }
  printf '%s\n' $(( kb * 1024 ))
}

# --- Sibling scan ----------------------------------------------------------
#
# /proc/<pid>/stat field 22 is starttime in clock ticks since boot; combined
# with /proc/uptime it yields elapsed seconds with no `ps` dependency, which
# keeps the whole scan hermetically testable against a synthesized procfs.
#
# comm (field 2) is parenthesized and MAY contain spaces and close-parens, so
# the parser strips through the LAST ') ' rather than splitting on whitespace.
# A naive `awk '{print $22}'` mis-indexes on any such process.

_tc_stat_field() {
  # $1 = path to a /proc/<pid>/stat file, $2 = field index AFTER the comm strip
  # (i.e. overall field N maps to N-2 here).
  local f="$1" idx="$2" line rest
  [[ -r "$f" ]] || return 0
  line=$(cat "$f" 2>/dev/null) || return 0
  rest="${line##*') '}"
  awk -v i="$idx" '{print $i}' <<<"$rest"
}

# Overall field 22 (starttime) => field 20 after the comm strip.
_tc_starttime_ticks() { _tc_stat_field "$1" 20; }
# Overall field 4 (ppid) => field 2 after the comm strip.
_tc_ppid() { _tc_stat_field "$1" 2; }
# Overall field 5 (pgrp) => field 3 after the comm strip.
_tc_pgrp() { _tc_stat_field "$1" 3; }

# Self plus every ancestor pid.
#
# WHY THE WHOLE CHAIN, not just $$: this runner is normally launched through a
# wrapper (`bash -c '... bash scripts/test-all.sh ...'`, a CI step shell, an
# agent harness), and that wrapper's OWN cmdline contains the string
# "test-all.sh". Excluding only $$ therefore reports the caller's own
# invocation as a concurrent sibling on EVERY run — a banner that always fires
# is indistinguishable from one that never fires, which is precisely the
# "a guard that warns is not a guard that guards" failure this module exists
# to correct. Observed live during development: a clean solo run reported 2
# phantom siblings, both links in its own ancestor chain.
_tc_self_and_ancestors() {
  local pid="$TC_SELF_PID" out="" guard=0
  while [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 0 && guard < 64 )); do
    out+="$pid "
    local ppid
    ppid=$(_tc_ppid "$TC_PROC_ROOT/$pid/stat") || ppid=""
    [[ "$ppid" =~ ^[0-9]+$ ]] || break
    [[ "$ppid" == "$pid" ]] && break
    pid="$ppid"
    guard=$(( guard + 1 ))
  done
  printf '%s' "$out"
}

# Applies the RUN predicate to one /proc/<pid> directory. Exit 0 on a match.
#
# Match on ARGV POSITION, never on the substring anywhere in the joined
# cmdline (cq-assert-anchor-not-bare-token applied to process matching).
# A process counts as a RUN only when either:
#   (a) argv[0] is the runner itself (direct shebang exec), or
#   (b) argv[0] is a shell AND some later argument is a whitespace-free
#       path whose basename is test-all.sh.
#
# Every weaker rule was tried and rejected against real cmdlines:
#   - substring over the joined cmdline matches any process that merely
#     MENTIONS the runner (a `bash -c` with it in a trailing COMMENT
#     matched itself during development);
#   - "any token whose basename is test-all.sh" still matches that comment,
#     because `${tok##*/}` on `... # scripts/test-all.sh` yields exactly
#     `test-all.sh`, and it also matches `grep -rn test-all.sh scripts/`.
# A false sibling makes the banner fire on every solo run, and a banner
# that always fires carries no information.
#
# Extracted from the scan loop UNCHANGED (#7424 Phase 4). It is now called from
# two places — the classifier below and the ancestry walk — and the ancestry
# walk needs the PREDICATE, not the match SET: an ancestor may legitimately be
# excluded from the scan (it is in the self/pgid exclusion, or it is $$ itself)
# and must still cancel its children.
_tc_is_run_proc() {
  local d="$1"
  [[ -r "$d/cmdline" ]] || return 1
  local -a argv=()
  mapfile -t -d '' argv < "$d/cmdline" 2>/dev/null || true
  (( ${#argv[@]} > 0 )) || return 1

  local a0="${argv[0]##*/}" matched=0
  if [[ "$a0" == "test-all.sh" ]]; then
    matched=1
  elif [[ "$a0" == bash || "$a0" == sh || "$a0" == dash || "$a0" == zsh || "$a0" == ksh ]]; then
    local tok i
    for (( i = 1; i < ${#argv[@]}; i++ )); do
      tok="${argv[i]}"
      [[ "$tok" == *[[:space:]]* ]] && continue
      if [[ "${tok##*/}" == "test-all.sh" ]]; then matched=1; break; fi
    done
  fi
  (( matched )) || return 1
  return 0
}

# Does this path name an INDIVIDUAL suite? `*.test.sh`, or `test-*.sh` that is
# not the runner.
#
# THE `test-all.sh` EXCLUSION. The runner's own basename matches `test-*.sh`, so
# without it a full run would ALSO read as an individual suite and
# SIBLING_SUITE_DETECTED would fire on every solo run — the exact "a banner that
# always fires carries no information" failure the block above exists to prevent.
#
# MEASURED CORRECTION (2026-08-11, mutation battery): as _tc_scan_procs is
# written today the exclusion is the SECOND line of defence, not the first —
# classification tests the RUN predicate first, and every cmdline that would
# newly match here already classified as `run`, so deleting this clause changes
# no verdict through the scan. It is kept, and pinned by a predicate-level arm,
# because the thing standing between a solo run and a permanently-firing banner
# would otherwise be the ORDER of one if/elif.
#
# Two further scope edges, both measured, neither fatal:
#   - deliberately OVER-broad in one direction: `scripts/lib/test-contention.sh`
#     matches `test-*.sh`. It is sourced, never executed, so no process ever
#     carries it at argv[0] or as a bare token — latent, not live.
#   - deliberately UNDER-broad in another: `tests/hooks/test_incidents.sh` uses
#     an underscore and matches neither rule, and `timeout N bash <suite>` puts
#     a non-shell at argv[0] (a real shape in this repo, as does the webplat
#     `env … bash -c …` registration). Ancestry cancellation below is what keeps
#     the under-broad cases from mattering for the run-CHILD case, which is the
#     one that would otherwise produce a wrong count rather than a missing line.
_tc_is_suite_basename() {
  local b="${1##*/}"
  if [[ "$b" == *.test.sh ]]; then return 0; fi
  if [[ "$b" == test-*.sh && "$b" != "test-all.sh" ]]; then return 0; fi
  return 1
}

# Applies the SUITE predicate to one /proc/<pid> directory, with the SAME
# argv-position discipline as _tc_is_run_proc: argv[0] itself, or a
# whitespace-free later token under a shell argv[0]. The whitespace guard is
# what stops `bash -c 'grep -rn x tests/scripts/test-foo.sh'` — a command
# STRING, not an invocation — from counting as a running suite.
_tc_is_suite_proc() {
  local d="$1"
  [[ -r "$d/cmdline" ]] || return 1
  local -a argv=()
  mapfile -t -d '' argv < "$d/cmdline" 2>/dev/null || true
  (( ${#argv[@]} > 0 )) || return 1

  local a0="${argv[0]}" matched=0
  if _tc_is_suite_basename "$a0"; then
    matched=1
  else
    local b0="${a0##*/}"
    if [[ "$b0" == bash || "$b0" == sh || "$b0" == dash || "$b0" == zsh || "$b0" == ksh ]]; then
      local tok i
      for (( i = 1; i < ${#argv[@]}; i++ )); do
        tok="${argv[i]}"
        [[ "$tok" == *[[:space:]]* ]] && continue
        if _tc_is_suite_basename "$tok"; then matched=1; break; fi
      done
    fi
  fi
  (( matched )) || return 1
  return 0
}

# Walks a pid's ppid chain under the same 64-step guard as
# _tc_self_and_ancestors and reports whether ANY ancestor is a sibling run.
#
# WHY ANCESTRY AND NOT A cwd SET-DIFFERENCE. Three measured ways the cwd
# difference produces a wrong count:
#   - suites routinely `cd` into a `mktemp -d` sandbox, so one worktree appears
#     under two unequal cwd strings and the difference FAILS to cancel —
#     double-reporting the very worktree it existed to protect;
#   - `<unreadable>` is substituted for every cwd that cannot be read, so all
#     such processes share one pseudo-worktree and a SINGLE unreadable run would
#     subtract EVERY unreadable suite;
#   - a run behind `timeout … bash scripts/test-all.sh` has a non-shell argv[0],
#     so no run match exists at all while its suite children do — reporting a
#     full run as "a worktree running an individual suite".
# Ancestry is invariant under `cd`, immune to `<unreadable>`, and reaches
# through wrapper processes that match neither predicate.
_tc_has_run_ancestor() {
  local pid="$1" guard=0 ppid
  while [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 0 && guard < 64 )); do
    ppid=$(_tc_ppid "$TC_PROC_ROOT/$pid/stat") || ppid=""
    [[ "$ppid" =~ ^[0-9]+$ ]] || return 1
    (( ppid > 0 )) || return 1
    [[ "$ppid" == "$pid" ]] && return 1
    if _tc_is_run_proc "$TC_PROC_ROOT/$ppid"; then return 0; fi
    pid="$ppid"
    guard=$(( guard + 1 ))
  done
  return 1
}

# ONE /proc walk. Emits "class<TAB>pid<TAB>cwd<TAB>elapsed_s", class ∈ run|suite.
#
# WHY ONE WALK AND NOT TWO VIEWS: cancellation is a CROSS-BUCKET predicate — a
# suite match survives only if no run match is its ancestor — so the run set must
# be in scope during the same pass. Two walks are two non-atomic snapshots, over
# which a difference is computed on inconsistent sets.
#
# Own-suite children cannot self-match here: tc_preamble runs BEFORE the first
# run_suite, so no child exists yet, and the self_pgrp exclusion below covers
# this run's children in any case. Both statements are the precondition for any
# later "call the preamble mid-run" edit.
_tc_scan_procs() {
  local proc="$TC_PROC_ROOT"
  [[ -d "$proc" ]] || return 0

  local uptime_s=0
  if [[ -r "$proc/uptime" ]]; then
    uptime_s=$(awk '{print int($1)}' "$proc/uptime" 2>/dev/null) || uptime_s=0
  fi
  [[ "$uptime_s" =~ ^[0-9]+$ ]] || uptime_s=0

  local excluded
  excluded=" $(_tc_self_and_ancestors)"

  # Own process GROUP. The `&`-backgrounding shells and command-substitution
  # subshells of THIS very test-all.sh invocation share its pgid but are NOT in
  # the preamble's ancestor chain, so ancestor-exclusion alone lets a run flag a
  # transient fork of ITSELF as a concurrent sibling (observed: a "running 0s"
  # self-phantom at startup). A genuinely separate run — another worktree,
  # another terminal — has a DIFFERENT pgid, so pgid is the exact discriminator.
  # Empty when self has no readable stat (the synthetic-self test path), which
  # correctly disables this extra exclusion there.
  local self_pgrp
  self_pgrp=$(_tc_pgrp "$proc/$TC_SELF_PID/stat" 2>/dev/null) || self_pgrp=""
  [[ "$self_pgrp" =~ ^[0-9]+$ ]] || self_pgrp=""

  # Run pgids are accumulated space-delimited so the fallback below is a
  # substring test on a bounded string rather than a nested loop.
  local run_pgrps=" "
  local -a suite_pids=() suite_rows=() suite_pgrps=()
  local d pid cwd starttime elapsed pgrp kind
  for d in "$proc"/[0-9]*; do
    [[ -d "$d" ]] || continue
    pid="${d##*/}"
    [[ "$excluded" == *" $pid "* ]] && continue
    pgrp=$(_tc_pgrp "$d/stat") || pgrp=""
    if [[ -n "$self_pgrp" ]]; then
      [[ "$pgrp" == "$self_pgrp" ]] && continue
    fi
    [[ -r "$d/cmdline" ]] || continue

    kind=""
    if _tc_is_run_proc "$d"; then
      kind="run"
    elif _tc_is_suite_proc "$d"; then
      kind="suite"
    else
      continue
    fi

    cwd=$(readlink "$d/cwd" 2>/dev/null) || cwd="<unreadable>"
    [[ -n "$cwd" ]] || cwd="<unreadable>"

    starttime=$(_tc_starttime_ticks "$d/stat") || starttime=""
    elapsed=0
    if [[ "$starttime" =~ ^[0-9]+$ ]] && (( uptime_s > 0 )); then
      elapsed=$(( uptime_s - starttime / _TC_CLK_TCK ))
      (( elapsed < 0 )) && elapsed=0
    fi

    if [[ "$kind" == "run" ]]; then
      # pgid 0 is not a real process group; admitting it would make every
      # process whose pgid could not be read cancel every other such process.
      if [[ "$pgrp" =~ ^[0-9]+$ ]] && (( pgrp > 0 )); then
        run_pgrps+="$pgrp "
      fi
      printf 'run\t%s\t%s\t%s\n' "$pid" "$cwd" "$elapsed"
    else
      suite_pids+=("$pid")
      suite_rows+=("$pid"$'\t'"$cwd"$'\t'"$elapsed")
      suite_pgrps+=("$pgrp")
    fi
  done

  # Cancellation pass. A suite match that belongs to a sibling RUN is that run's
  # own child, already reported by the run line; emitting it too would count one
  # worktree twice and label a full run "an individual test suite".
  local i spg
  for (( i = 0; i < ${#suite_pids[@]}; i++ )); do
    if _tc_has_run_ancestor "${suite_pids[i]}"; then continue; fi
    # Fallback for the reparented case: a run_suite child inherits the runner's
    # pgid under a non-interactive shell, so a shared pgid still identifies it
    # after the ppid chain has been cut by the parent's exit.
    spg="${suite_pgrps[i]}"
    if [[ "$spg" =~ ^[0-9]+$ ]] && (( spg > 0 )) && [[ "$run_pgrps" == *" $spg "* ]]; then
      continue
    fi
    printf 'suite\t%s\n' "${suite_rows[i]}"
  done
  return 0
}

# Back-compat views over the single snapshot. Both emit the historical
# "pid<TAB>cwd<TAB>elapsed_s" shape and take no arguments, so every existing
# tc_siblings call site keeps working byte-for-byte.
tc_siblings()       { _tc_scan_procs | awk -F'\t' '$1=="run"   {print $2"\t"$3"\t"$4}'; }
tc_suite_siblings() { _tc_scan_procs | awk -F'\t' '$1=="suite" {print $2"\t"$3"\t"$4}'; }

# --- Preamble --------------------------------------------------------------
#
# Emitted before the first suite. Banners are NAMED (LOW_TMP_HEADROOM /
# SIBLING_RUN_DETECTED) so a reader is never left inferring which condition
# fired — that inference is exactly what turned #6726 into a regression hunt.

tc_preamble() {
  local used_pct avail_mb entries scan sibs suite_sibs sib_count suite_count
  local _st_pid _st_cwd _st_elapsed
  local load cores memavail_kb
  used_pct=$(tc_used_pct)
  # Read the value AND its validity in one df call. `avail_mb` keeps its
  # historical degrade-to-0 value so every printf below is byte-identical to
  # what it has always emitted (AC9) — only the FLAG is new, and flags are not
  # printed.
  local _avail_pair
  _avail_pair=$(tc_avail_mb_v)
  avail_mb="${_avail_pair%% *}"
  local _avail_ok="${_avail_pair##* }"
  entries=$(tc_tmp_entry_count)
  # ONE /proc walk, split into the two views here. Calling the two view
  # functions instead would take two non-atomic snapshots.
  # Validity comes from the walk itself, never a separate probe: a second glob is
  # a second snapshot, and an "any entry readable" test additionally could not
  # see PARTIAL masking (hidepid=2 leaves your own pids readable while hiding
  # every other user's, so it answers yes on a structurally blind scan).
  local _scan_ok=0
  if [[ -d "$TC_PROC_ROOT" ]] && compgen -G "$TC_PROC_ROOT/[0-9]*" >/dev/null 2>&1; then
    _scan_ok=1
  fi
  scan=$(_tc_scan_procs || true)
  sibs=$(awk -F'\t' '$1=="run"   {print $2"\t"$3"\t"$4}' <<<"$scan")
  suite_sibs=$(awk -F'\t' '$1=="suite" {print $2"\t"$3"\t"$4}' <<<"$scan")
  # Stale-sibling exclusion (#7869).
  #
  # SCOPED TO THE REFUSAL, NOT TO THE REPORT — and that distinction is the whole of it. One
  # `sibs` derivation feeds consumers asking two DIFFERENT questions:
  #
  #   * `tc_capacity_line` and the `-> pid` detail rows ask "can this box absorb another full
  #     gate?". An orphan is still burning tmpfs, RAM and CPU, so the honest answer counts it.
  #   * The exported TC_SIBLING_RUN_COUNT, which scripts/test-all.sh refuses on, asks "is anyone
  #     reading the run that is already in flight?". An orphan is exactly what that must ignore.
  #
  # An earlier revision filtered `sibs` itself. That answered the first question with the
  # second's instrument: with a 46 h orphan live, `--capacity` printed `CAPACITY_OK
  # measured_runs=0` and enumerated nothing — an idle verdict on a wedged box, in the one
  # diagnostic work/SKILL.md routes the operator to from the lock-wait banner. The promotion
  # block below already carries a comment about a verdict of "idle" printed above enumerated
  # siblings; this would have been the same defect with the rows removed too.
  #
  # FAILS TOWARD COUNTING. A row is excluded only when its elapsed field is a valid integer at
  # or above the ceiling. `_tc_scan_procs` emits `elapsed=0` when starttime is unparseable, so an
  # unreadable reading is indistinguishable from a fresh one and both COUNT — the conservative
  # direction for a capacity gate is to refuse, never to admit. A non-numeric or non-positive
  # ceiling disables the exclusion entirely rather than silently excluding everything.
  #
  # `10#` on the ceiling: bash reads a leading zero as octal and awk does not, so without it a
  # zero-padded value meant one thing to this filter and another to the runner's own ceiling.
  local _stale_sibs="" _fresh_sibs="$sibs" _ceiling_n=0
  if [[ "${TC_RUNTIME_CEILING_S:-}" =~ ^[0-9]+$ ]] && (( 10#${TC_RUNTIME_CEILING_S} > 0 )); then
    _ceiling_n=$(( 10#${TC_RUNTIME_CEILING_S} ))
    _stale_sibs=$(awk -F'\t' -v c="$_ceiling_n" \
      '$3 ~ /^[0-9]+$/ && $3 + 0 >= c' <<<"$sibs" || true)
    _fresh_sibs=$(awk -F'\t' -v c="$_ceiling_n" \
      '!($3 ~ /^[0-9]+$/ && $3 + 0 >= c)' <<<"$sibs" || true)
  fi

  # Count DISTINCT worktrees, not raw pids: one logical run legitimately shows
  # up as several processes (the script plus its wrapper shell), so a pid count
  # overstates how many concurrent runs are actually competing for the tmpfs.
  # The per-pid detail lines below keep the raw view available.
  sib_count=0
  if [[ -n "${sibs//[[:space:]]/}" ]]; then
    sib_count=$(cut -f2 <<<"$sibs" | sort -u | grep -c . || true)
  fi
  suite_count=0
  if [[ -n "${suite_sibs//[[:space:]]/}" ]]; then
    suite_count=$(cut -f2 <<<"$suite_sibs" | sort -u | grep -c . || true)
  fi

  load="?"
  if [[ -r "$TC_PROC_ROOT/loadavg" ]]; then
    load=$(awk '{print $1}' "$TC_PROC_ROOT/loadavg" 2>/dev/null) || load="?"
  fi
  cores="${TC_NPROC:-$(nproc 2>/dev/null || echo '?')}"
  memavail_kb="?"
  if [[ -r "$TC_PROC_ROOT/meminfo" ]]; then
    memavail_kb=$(awk '/^MemAvailable:/ {print $2}' "$TC_PROC_ROOT/meminfo" 2>/dev/null) || memavail_kb="?"
  fi
  local memavail_mb="?"
  [[ "$memavail_kb" =~ ^[0-9]+$ ]] && memavail_mb=$(( memavail_kb / 1024 ))

  # --- Promote this walk's readings to script scope (#7545) -----------------
  #
  # The capacity verdict CONSUMES these rather than taking its own /proc walk.
  # That is not an optimization (though _tc_scan_procs was measured at ~6.6 s):
  # a second walk is a second NON-ATOMIC snapshot, so a run could print
  # CAPACITY_OK and then SIBLING_RUN_DETECTED: 2 about the same machine, from
  # the same script, seconds apart. One walk, one source of truth — AC10 pins
  # the agreement and M9 is the mutation that breaks it.
  #
  # Each value carries a 0|1 VALIDITY FLAG set from the shape assertion this
  # function already performs, because every probe here degrades an unreadable
  # reading to a NUMBER (0, or "?") rather than to "unknown". See tc_avail_mb_v.
  #
  # ZERO OUTPUT BYTES CHANGE: these are assignments only. work/SKILL.md greps
  # the `[contention] BANNER` names as a contract, and AC9 asserts byte-identity
  # against origin/main's tc_preamble on a fixed fake /proc.
  TC_LAST_SIB_COUNT="$sib_count"
  TC_LAST_SIB_COUNT_OK="$_scan_ok"
  # The ROWS, not only the count. Without them a consumer wanting per-sibling
  # detail had to walk /proc AGAIN, and --capacity then printed
  # `CAPACITY_OK measured_runs=0` directly above three enumerated siblings
  # (reproduced on this box) because count and rows came from walks ~6 s apart.
  TC_LAST_SIB_ROWS="$sibs"
  # SUITE siblings are the same capacity contention one level down — work/SKILL.md
  # says so in those words — and omitting them made CAPACITY_OK reachable on a box
  # whose own SIBLING_SUITE_DETECTED banner was firing in the same run.
  TC_LAST_SUITE_COUNT="$suite_count"
  TC_LAST_SUITE_COUNT_OK="$_scan_ok"
  TC_LAST_AVAIL_MB="$avail_mb"
  TC_LAST_AVAIL_MB_OK="$_avail_ok"
  TC_LAST_MEMAVAIL_MB="$memavail_mb"
  TC_LAST_MEMAVAIL_MB_OK=0
  if [[ "$memavail_kb" =~ ^[0-9]+$ ]]; then TC_LAST_MEMAVAIL_MB_OK=1; fi

  echo "=== test-all.sh contention preamble (#6789) ==="
  printf '[contention] tmp %s: %s%% used, %sMB avail, %s entries\n' \
    "$TC_TMPDIR" "$used_pct" "$avail_mb" "$entries"
  if [[ -n "$TC_XDG_DIR" && -d "$TC_XDG_DIR" ]]; then
    printf '[contention] runtime %s: %s%% used, %sMB avail, %s entries\n' \
      "$TC_XDG_DIR" "$(tc_used_pct "$TC_XDG_DIR")" "$(tc_avail_mb "$TC_XDG_DIR")" \
      "$(tc_tmp_entry_count "$TC_XDG_DIR")"
  fi
  printf '[contention] machine: %s cores, load %s, MemAvailable %sMB\n' \
    "$cores" "$load" "$memavail_mb"
  printf '[contention] siblings: %s other worktree(s) running test-all.sh\n' "$sib_count"
  # Named per excluded run, on stderr with the BANNER prefix, so the triage grep in
  # work/SKILL.md surfaces it and the operator sees WHICH worktree was discounted from the
  # refusal — while the rows above still show it as present on the machine.
  #
  # `_proc_sanitize`-style control-character strip on the cwd: it is an arbitrary directory
  # name, and a newline in it would otherwise split the here-string into a second record and
  # forge an extra `[contention] BANNER` line into the stream operators and greps read.
  if [[ -n "${_stale_sibs//[[:space:]]/}" ]]; then
    while IFS=$'\t' read -r _st_pid _st_cwd _st_elapsed; do
      [[ -n "$_st_pid" ]] || continue
      _st_cwd=$(printf '%s' "$_st_cwd" | LC_ALL=C tr -c '[:print:]' '?')
      printf '[contention] BANNER SOLEUR_TEST_ALL_STALE_SIBLING_EXCLUDED pid=%s elapsed_s=%s ceiling_s=%s cwd=%s — past the runtime ceiling, so it is not counted against the full-gate refusal (it IS still counted against capacity).\n' \
        "$_st_pid" "$_st_elapsed" "$_ceiling_n" "$_st_cwd" >&2
    done <<<"$_stale_sibs"
  fi

  # Exported so a POLICY at the call site can read it. Deliberately NOT acted on here: this
  # function is a REPORTER, and burying a refusal in a measurement function is how the next
  # reader ends up trusting a comment that is no longer true. scripts/test-all.sh decides.
  # The REFUSAL's operand, derived from the fresh set — distinct from `sib_count`, which stays
  # whole because the capacity verdict and the detail rows above must describe the real machine.
  local _fresh_count=0
  if [[ -n "${_fresh_sibs//[[:space:]]/}" ]]; then
    _fresh_count=$(cut -f2 <<<"$_fresh_sibs" | sort -u | grep -c . || true)
  fi
  [[ "$_fresh_count" =~ ^[0-9]+$ ]] || _fresh_count=0
  TC_SIBLING_RUN_COUNT="$_fresh_count"
  export TC_SIBLING_RUN_COUNT
  # PROVENANCE, and deliberately NOT exported. TC_SIBLING_RUN_COUNT is exported, so a nested
  # runner INHERITS it — including one whose own tc_preamble was neutered by a test sandbox, and
  # which therefore measured nothing at all. A policy reading the bare count cannot tell "I
  # measured 4 siblings" from "an ancestor measured 4 siblings and told me", which is the
  # DECLARED antecedent ADR-196 exists to move away from. This stamp is what makes the count
  # this process's own measurement.
  #
  # What actually protects the invariant is that `$$` DIFFERS in a forked child — not that the
  # variable fails to propagate. Bash retains the export attribute on a name already present in
  # the environment, so a plain `VAR=$$` on an inherited-and-exported name stays exported
  # (measured: `export V=x; bash -c 'V=$$; ...'` leaves V exported). `export -n` first, so the
  # stamp cannot be carried into a child that did no measuring of its own. Both mechanisms are
  # needed, and only the `$$` one is load-bearing.
  export -n TC_SIBLING_RUN_COUNT_PID 2>/dev/null || true
  # shellcheck disable=SC2034  # read by scripts/test-all.sh, which SOURCES this lib, so the
  # variable is in scope there; it is deliberately NOT exported, which is the whole point.
  TC_SIBLING_RUN_COUNT_PID=$$

  if (( sib_count > 0 )); then
    while IFS=$'\t' read -r p c e; do
      [[ -n "$p" ]] || continue
      printf '[contention]   -> pid %s in %s (running %ss)\n' "$p" "$c" "$e"
    done <<< "$sibs"
  fi

  printf '[contention] suite siblings: %s other worktree(s) running an individual test suite\n' \
    "$suite_count"
  if (( suite_count > 0 )); then
    while IFS=$'\t' read -r p c e; do
      [[ -n "$p" ]] || continue
      printf '[contention]   -> pid %s in %s (running %ss)\n' "$p" "$c" "$e"
    done <<< "$suite_sibs"
  fi

  # Named banners. Everything THIS FUNCTION does is advisory: nothing below changes the run's
  # outcome, and tc_preamble still always returns 0.
  #
  # But `SIBLING_RUN_DETECTED` is no longer purely advisory END-TO-END (#7553). The count it
  # reports is exported as TC_SIBLING_RUN_COUNT, and scripts/test-all.sh refuses a full-gate run
  # on it unless SOLEUR_ALLOW_FULL_GATE=1. The refusal lives there, not here, so the policy sits
  # next to the SOLEUR_SUBAGENT refusal it joins rather than inside the reporter.
  if [[ "$avail_mb" =~ ^[0-9]+$ ]] && (( avail_mb < TC_MIN_AVAIL_MB )); then
    printf '[contention] BANNER LOW_TMP_HEADROOM: %sMB avail is below the %sMB floor. A failure in this run may be resource contention, not a regression — re-run the failing suite in isolation before diagnosing.\n' \
      "$avail_mb" "$TC_MIN_AVAIL_MB" >&2
  fi
  if (( sib_count > 0 )); then
    printf '[contention] BANNER SIBLING_RUN_DETECTED: test-all.sh is running in %s other worktree(s) (listed above). Confirm a failure three ways — isolated re-run, the matching CI gate, and a clean full re-run once the sibling exits — before accepting it as real.\n' \
      "$sib_count" >&2
  fi
  # A separate banner, NOT a widening of the one above: the two answer different
  # questions, and folding suites into SIBLING_RUN_DETECTED would silently change
  # what every already-logged instance of that name meant.
  if (( suite_count > 0 )); then
    printf '[contention] BANNER SIBLING_SUITE_DETECTED: an individual test suite is running in %s other worktree(s) (listed above). This runner competes with it for the same tmpfs capacity. Confirm a failure three ways — isolated re-run, the matching CI gate, and a clean full re-run once the sibling exits — before accepting it as real.\n' \
      "$suite_count" >&2
  fi
  return 0
}

# --- Capacity verdict (#7545) ----------------------------------------------
#
# ONE named line answering "can this box absorb another full gate?", derived
# entirely from the readings tc_preamble promoted above.
#
# IT IS A STATEMENT, NOT A REFUSAL. It changes no exit code and prevents no
# suite from running. The first draft of #7545 declined an over-capacity run
# with `exit 4`; that was cut on review against ADR-133's own record of a wait
# `LOCK_ACQUIRED … after 616310ms` — REDEEMED at 616 s behind two siblings,
# which a `>= 1` sibling decline refuses at t=0, converting a gate that
# COMPLETED into no coverage at all. A decline would also have blocked
# `git commit` (lefthook's pre-commit hook runs this runner) and would have been
# read at /ship as the subagent refusal, whose documented remedy sets the very
# override that re-creates the incident. See the ADR-133 addendum.
#
# EVERY LINE CARRIES THE MEASURED VALUE AND THE THRESHOLD, so a reader can judge
# rather than obey — which is the whole difference between an instrument and a
# gate.
#
# DEGRADED READINGS RENDER AS `?`, NEVER AS A NUMBER. The probes degrade to 0,
# and 0 is below every floor, so printing the value alone would report "could
# not read" as "critically low". Uncertainty is evaluated PER SIGNAL: one
# unreadable reading does not suppress a CONTENDED verdict derived from a
# different, healthy one — it is named in a `degraded=` field instead.
#
# PRECEDENCE, stated because leaving it undefined is what made the first draft's
# own mutation rows unsound: CONTENDED when any threshold is crossed (listing
# every reason, plus any degraded readings); UNKNOWN when no threshold is
# crossed and at least one reading is degraded; OK only when every reading is
# healthy AND present.
tc_capacity_line() {
  # The NOTICE threshold: it selects when to SAY something, never whether to run,
  # so an operator has nothing to tune and it is deliberately not a seam.
  local sib_threshold=1

  # `+x` DISTINGUISHES UNSET FROM SET-AND-INVALID. `${VAR:-0}` collapses them and
  # they are different faults: unset means tc_preamble never ran, invalid means a
  # probe ran and returned garbage. Reporting the second when the first is true
  # sent a reader to investigate a hardened /proc, a broken df and a missing
  # meminfo, none of which was the problem.
  if [[ -z "${TC_LAST_SIB_COUNT_OK+x}" ]]; then
    printf '[contention] BANNER CAPACITY_UNKNOWN reason=not_probed measured_runs=? measured_suites=? sibling_threshold=%s tmp_avail_mb=? tmp_floor_mb=%s memavail_mb=?\n' \
      "$sib_threshold" "${TC_MIN_AVAIL_MB:-?}"
    return 0
  fi

  local sib="${TC_LAST_SIB_COUNT:-0}"      sib_ok="${TC_LAST_SIB_COUNT_OK:-0}"
  local suite="${TC_LAST_SUITE_COUNT:-0}"  suite_ok="${TC_LAST_SUITE_COUNT_OK:-0}"
  local avail="${TC_LAST_AVAIL_MB:-0}"     avail_ok="${TC_LAST_AVAIL_MB_OK:-0}"
  local mem="${TC_LAST_MEMAVAIL_MB:-0}"    mem_ok="${TC_LAST_MEMAVAIL_MB_OK:-0}"

  # THE FLOOR IS AN OPERATOR SEAM AND IS SHAPE-ASSERTED LIKE THE REST. Measured
  # before this guard: `TC_MIN_AVAIL_MB=2G` — the natural mistake for a value
  # documented "in MB" — printed CAPACITY_OK on a tmpfs with 4 MB free, rc=0,
  # with the failed signal not even named as degraded; and a non-numeric value
  # aborted the whole runner under `set -u` with no output at all.
  local floor="${TC_MIN_AVAIL_MB:-}" floor_ok=1
  [[ "$floor" =~ ^[0-9]+$ ]] || floor_ok=0

  [[ "$sib"   =~ ^[0-9]+$ ]] || { sib=0;   sib_ok=0; }
  [[ "$suite" =~ ^[0-9]+$ ]] || { suite=0; suite_ok=0; }
  [[ "$avail" =~ ^[0-9]+$ ]] || { avail=0; avail_ok=0; }
  [[ "$mem"   =~ ^[0-9]+$ ]] || { mem=0;   mem_ok=0; }
  [[ "$sib_ok"   == 1 ]] || sib_ok=0
  [[ "$suite_ok" == 1 ]] || suite_ok=0
  [[ "$avail_ok" == 1 ]] || avail_ok=0
  [[ "$mem_ok"   == 1 ]] || mem_ok=0

  local contended="" degraded=""
  if (( sib_ok )); then
    (( sib >= sib_threshold )) && contended="${contended:+$contended,}sibling_runs"
  else
    degraded="${degraded:+$degraded,}unreadable_proc"
  fi
  if (( suite_ok )); then
    (( suite >= sib_threshold )) && contended="${contended:+$contended,}sibling_suites"
  fi
  if (( avail_ok && floor_ok )); then
    (( avail < floor )) && contended="${contended:+$contended,}low_tmp"
  elif (( ! avail_ok )); then
    degraded="${degraded:+$degraded,}unparseable_df"
  fi
  (( floor_ok )) || degraded="${degraded:+$degraded,}unusable_floor"
  (( mem_ok ))   || degraded="${degraded:+$degraded,}unparseable_meminfo"

  # A DEGRADED READING RENDERS AS `?`, NEVER A DIGIT. Every probe degrades to 0,
  # and 0 is below every floor — so the value alone reports "could not read" as
  # "critically low", and `measured_runs=0` for an unmeasurable procfs is an
  # absence of measurement rendered as a measurement of absence.
  local sib_f="?" suite_f="?" avail_f="?" mem_f="?" floor_f="?"
  (( sib_ok ))   && sib_f="$sib"
  (( suite_ok )) && suite_f="$suite"
  (( avail_ok )) && avail_f="$avail"
  (( mem_ok ))   && mem_f="$mem"
  (( floor_ok )) && floor_f="$floor"

  local tail
  tail="measured_runs=$sib_f measured_suites=$suite_f sibling_threshold=$sib_threshold"
  tail="$tail tmp_avail_mb=$avail_f tmp_floor_mb=$floor_f memavail_mb=$mem_f"

  # CONTENDED and UNKNOWN carry the BANNER prefix so work/SKILL.md's documented
  # triage grep (anchored on `[contention] BANNER`) catches them. OK stays plain:
  # it fires on every run, and an always-firing banner carries no information —
  # which is exactly why LOCK_WAITING is deliberately not one either.
  if [[ -n "$contended" ]]; then
    printf '[contention] BANNER CAPACITY_CONTENDED reason=%s%s %s\n' \
      "$contended" "${degraded:+ degraded=$degraded}" "$tail"
  elif [[ -n "$degraded" ]]; then
    printf '[contention] BANNER CAPACITY_UNKNOWN reason=%s %s\n' "$degraded" "$tail"
  else
    printf '[contention] CAPACITY_OK %s\n' "$tail"
  fi
  return 0
}

# --- Epilogue --------------------------------------------------------------
#
# The whole-run delta. A non-zero delta means the run leaked tempfiles; the
# per-suite delta (appended to TEST_TIMING_LOG by run_suite) attributes it to
# a named suite. That per-suite attribution is the probe for hypothesis H4 —
# a shared derived tempfile path in some suite reached by the runner.

# --- Advisory queue (Phase 3) ----------------------------------------------
#
# Replaces the manual `ps -ef | grep test-all` ritual with a git-common-dir
# advisory lock (session-state.sh's acquire_lock, so all worktrees of one repo
# share one lock). It is ADVISORY — the load-bearing safety property: on
# timeout it PROCEEDS with a named banner, NEVER aborts. Aborting would turn
# today's silent 10-minute wait into a hard failure, strictly worse than the
# status quo; proceeding-with-announcement preserves today's worst case (an
# interleaved run) while making it attributable, which is the actual defect.
# Because it never blocks, no failure mode of the lock can wedge a session.
#
# Emits named status lines so the reason is never inferred:
#   LOCK_SKIPPED_DISABLED / LOCK_SKIPPED_CI / LOCK_UNAVAILABLE /
#   LOCK_ACQUIRED / LOCK_CONTENDED_PROCEEDING /
#   LOCK_WAITING / LOCK_QUEUED / LOCK_QUEUE_DEGRADED / LOCK_QUEUE_TIMEOUT (#8579)
#
# Deliberately NO stale-holder detection (Phase 3.6): flock is kernel-managed
# and inode-bound, released automatically once the last fd holder dies (proven
# by AC5b). A "dead pid still holds the lock" state is unreachable with real
# flock, so code defending it would be dead code.

# Elapsed between two EPOCHREALTIME readings, formatted for a banner:
# "<N>ms", or the literal "unknown".
#
# DELIBERATE DUPLICATION of run_suite's arithmetic in scripts/test-all.sh (find
# it there by the `local elapsed_ms=0` block). Not shared, and the reason is NOT
# a dependency cycle — the de-duplicating direction is script->lib, which is the
# direction that already exists. It is that test-all.sh degrades this lib to a
# silent noop stub when it cannot be sourced (`tc_acquire() { :; }`), so routing
# run_suite's REQUIRED timing through an OPTIONALLY-present function would trade
# 5 duplicated lines for a new silent-zero failure mode in the most load-bearing
# script in the repo.
#
# WHY "unknown" AND NOT 0: a fabricated zero is indistinguishable from a lock
# that was free on the first try — the exact false claim this change removes.
# Enforced behaviourally by the degraded-timing arm in scripts/test-contention.test.sh
# (search it for `unset EPOCHREALTIME`), which also pins the `${EPOCHREALTIME:-}`
# discipline below.
#
# EVERY read of EPOCHREALTIME here and in tc_acquire is `${EPOCHREALTIME:-}`,
# never bare: test-all.sh sources this lib under `set -euo pipefail`, where a
# bare read is an unbound-variable ABORT inside the one function whose contract
# is that it cannot abort (ADR-133 Decision 3).
_tc_ms_since() {
  local start="${1:-}" end="${2:-}"
  # The separator is LOCALE-dependent: bash renders EPOCHREALTIME using
  # LC_NUMERIC's radix, so a comma-locale operator (fr_FR, de_DE, ru_RU, pt_BR …)
  # gets `1786573806,515545`. Accept both, and require PURE DIGITS on each side.
  # The previous `*.*` glob was a SHAPE test, not a numeric one, so `100.` and
  # `x.1` passed it and reached the arithmetic — where they abort the caller
  # under `set -e`. Measured: comma locale blanked every banner to `unknown`
  # AND reddened three gate arms on a healthy bash 5 with a working clock.
  local re='^([0-9]+)[.,]([0-9]+)$'
  [[ "$start" =~ $re ]] || { printf 'unknown'; return 0; }
  local s_i="${BASH_REMATCH[1]}" s_f="${BASH_REMATCH[2]}"
  [[ "$end" =~ $re ]] || { printf 'unknown'; return 0; }
  local e_i="${BASH_REMATCH[1]}" e_f="${BASH_REMATCH[2]}"
  # `10#` forces base-10 so a leading zero in the microseconds field is not read
  # as octal.
  printf '%sms' $(( (e_i * 1000000 + 10#$e_f - s_i * 1000000 - 10#$s_f) / 1000 ))
}

# Announce, on a real clock, that a blocked run is QUEUED rather than hung.
#
# WHAT THIS DELIBERATELY DOES NOT DO: guess the holder from /proc. The first
# draft printed `holder pid=… worktree=…` from `head -1` of a _tc_scan_procs
# walk — whichever sibling the glob enumerated first, with NO relationship to
# lock ownership. Measured during review: the reported pid CHANGED ON EVERY
# BEAT and was `unknown` on 2 of 9 beats, and on the six-run pileup this
# exists for, five of six candidates are fellow WAITERS — so it named a
# waiter ~83% of the time while work/SKILL.md told the operator to read it
# before killing something. Killing the named process would not have released
# the lock.
#
# It also cost what it was diagnosing: a full _tc_scan_procs per beat is ~6 s
# and ~2,850 forks, so a 3600 s wait burned ~313 CPU-seconds and ~154,000
# process creations PER WAITER. On a box whose failure mode is fork/exec
# starvation, that diagnostic participates in the incident.
#
# So a beat carries the facts it can actually know — which lock, how long
# THIS run has waited, and (since the #7697 marker landed below) what the
# holder itself wrote down — and points at `--capacity` for a /proc census.
# Cost per beat: two awk field reads + one kill -0 (plus the queue-position
# fork when a ticket is held).
#
# ELAPSED IS MEASURED, NOT ACCUMULATED. Summing the nominal interval ignored the
# work each beat did: 14 beats reported `waited=840s` across a 941 s wait (~11%
# low), and the self-terminate a comment called "the fix" for orphan lifetime
# overshot to ~4000 s on a 3600 s budget.
# Args: interval_s, overrun_s, budget_s, name, [queue_dir ticket_serial].
# overrun_s is the LOCK budget: once waited >= it the beat's token switches to
# LOCK_WAIT_OVERRUN — the detected-long-hold signal (#8579). budget_s bounds
# the heartbeat's own lifetime (queue wait + lock wait). When a ticket is held
# the beat reports position=N, recomputed each beat from the ticket files —
# advisory instrumentation, never a control input (the queue's own loop is).
#
# Holder observability (#7697): each beat also reads the marker the ACQUIRER
# minted (<name>.holder beside the lock file), so a waiter can tell "holder is
# progressing" (rising stamps) from "holder wedged" (frozen progress_epoch) or
# "holder is a corpse" (holder_alive=0). Read-and-report only — the beat never
# aborts on it and never signals the holder. holder=none means the holder went
# through plain flock (or pre-marker code); holder=unreadable means the marker
# existed but did not parse — neither is an error. Caveats: holder_alive is
# `kill -0` liveness — EPERM on a foreign-uid holder reads as 0 (a false
# corpse in the shared-/tmp fallback case), and a recycled pid reads as 1
# (the lease layer closes this with a stat starttime, the marker's
# acquired_epoch is only a wall-clock hint); holder_progress_age is computed
# only when progress_epoch reads as a positive epoch — a bash<5 holder stamps
# 0, which renders as `?`, never a bogus number.
_tc_wait_heartbeat() {
  local interval="${1:-60}" overrun_s="${2:-3600}" budget="${3:-0}" name="${4:-}"
  local qdir="${5:-}" serial="${6:-}"
  # Drop the caller's ticket fd: this subshell outlives a killed waiter, and an
  # orphaned heartbeat holding the ticket would keep a dead run's queue slot
  # locked until its own bound fired. Suite children deliberately DO inherit it
  # (they keep the main lock alive the same way); the heartbeat is not a suite.
  if [[ -n "${_TC_TICKET_FD:-}" ]]; then
    { eval "exec ${_TC_TICKET_FD}>&-"; } 2>/dev/null || true
  fi
  [[ "$interval" =~ ^[0-9]+$ ]] || interval=60
  [[ "$overrun_s" =~ ^[0-9]+$ ]] || overrun_s=3600
  [[ "$budget"   =~ ^[0-9]+$ ]] || budget=0
  (( interval > 0 )) || return 0

  local t0="${EPOCHSECONDS:-0}" waited=0 _hb_sleep="" token pos
  # Kill the sleep child too. Without this every tc_acquire — including the
  # uncontended ones, which spawn and immediately stop the heartbeat — leaked one
  # `sleep <interval>` visible to anyone running ps to diagnose contention.
  trap '[[ -n "$_hb_sleep" ]] && kill "$_hb_sleep" 2>/dev/null; exit 0' TERM
  while :; do
    sleep "$interval" & _hb_sleep=$!
    wait "$_hb_sleep" 2>/dev/null || return 0
    _hb_sleep=""
    waited=$(( "${EPOCHSECONDS:-0}" - t0 ))
    (( budget > 0 && waited >= budget )) && return 0
    token="LOCK_WAIT_HEARTBEAT"
    (( waited >= overrun_s )) && token="LOCK_WAIT_OVERRUN"
    pos=""
    if [[ -n "$qdir" && -n "$serial" ]]; then
      pos=" position=$(_tc_queue_position "$qdir" "$serial" 2>/dev/null || echo '?')"
    fi
    # One marker read per beat, all failures collapsing to a label. `pid=` is
    # the only field the beat trusts enough to name; everything else is
    # holder=unreadable. holder_alive is kill -0 liveness only — never a kill.
    # The name reaches a filesystem path here — same charset as the mint.
    local _hfield=""
    if [[ -n "$name" && "$name" =~ ^[A-Za-z0-9._-]+$ && -n "${LOCK_DIR:-}" ]]; then
      local _hf="${LOCK_DIR%/}/$name.holder" _hpid="" _hprog="" _halive=0 _hage="?"
      if [[ -e "$_hf" ]]; then
        _hpid="$(awk -F= '/^pid=/{print $2; exit}' "$_hf" 2>/dev/null || true)"
        _hprog="$(awk -F= '/^progress_epoch=/{print $2; exit}' "$_hf" 2>/dev/null || true)"
        if [[ "$_hpid" =~ ^[0-9]+$ ]]; then
          kill -0 "$_hpid" 2>/dev/null && _halive=1
          # A non-positive epoch (bash<5 holder stamped 0, or a zeroed
          # marker) is not a timestamp — report `?` rather than a bogus age.
          # Same for a bash<5 WAITER: EPOCHSECONDS is absent, so the
          # subtraction would print a bogus negative age. Digit-capped so a
          # tampered marker can't reach unbounded arithmetic.
          [[ "$_hprog" =~ ^[1-9][0-9]{0,18}$ && "${EPOCHSECONDS:-0}" -gt 0 ]] \
            && _hage=$(( EPOCHSECONDS - _hprog ))
          _hfield=" holder_pid=$_hpid holder_alive=$_halive holder_progress_age=${_hage}s"
        else
          _hfield=" holder=unreadable"
        fi
      else
        _hfield=" holder=none"
      fi
    fi
    printf '[contention] BANNER %s: queued, not hung — %s waited=%ss of %ss%s%s. Run `bash scripts/test-all.sh --capacity` in another shell to see which worktrees are running.\n' \
      "$token" "${name:-<unnamed>}" "$waited" "$budget" "$pos" "$_hfield" >&2
  done
}

# ---------------------------------------------------------------------------
# FIFO ticket queue (#8579)
#
# `flock -w` has no application-level queue: every waiter ran the same bounded
# wait, so a holder outlasting TC_LOCK_TIMEOUT released ALL waiters at once —
# the pileup ADR-133 exists to kill, recurring above a higher waterline. The
# queue adds flock-anchored tickets in $LOCK_DIR/<name>.queue.d so only the
# queue head makes the bounded acquire_lock call; a holder's overrun now
# releases queued runs one at a time, in mint order.
#
#   <name>.queue.d/.alloc      serializes mint/scan/head-check (~ms holds)
#   <name>.queue.d/00000007    a ticket: flock -x held by its owner's shell
#
# Constraints the code below is built around:
#   - NO `flock -w` anywhere. #7697 measured a waiter parked 4.6 days in
#     locks_lock_inode_wait (masked-SIGALRM hypothesis); every wait here is a
#     `flock -n` probe or a counted-retry loop on `.alloc`.
#   - Ticket fd stays open for the process lifetime (`_TC_TICKET_FD`), exactly
#     like _SESSION_LOCK_FDS — closing it on tc_acquire's return would re-create
#     the simultaneous-release defect one level down. The kernel releases on
#     death; there is no reaper and none is needed (AC5b-measured).
#   - Mint (create + flock) and head-check (scan + probe) both run inside the
#     `.alloc` critical section — a created-but-unlocked ticket is the only real
#     race, and the critical section closes it.
#   - Every failure arm degrades to the pre-queue direct-acquire path; the queue
#     can never wedge a run.
#   - The ticket fd is inheritable (deliberately — suite children keep the main
#     lock alive the same way). The cost: a SIGKILLed waiter mid-acquire_lock
#     leaves an orphaned `flock -w` child holding the ticket until ITS wait
#     resolves (bounded by timeout_s, same as _SESSION_LOCK_FDS today). The
#     heartbeat subshell is the exception — it closes its copy on entry so a
#     dead run's diagnostics cannot hold its queue slot.
# ---------------------------------------------------------------------------

_TC_TICKET_FD=""
_TC_TICKET_SERIAL=""
_TC_TICKET_QDIR=""

# Resolve the ticket-queue dir for lock <name>, creating it. rc 1 when the
# session-state layer is stubbed or the state root is unresolvable (the
# capacity suite injects a session-state stub defining only acquire_lock) —
# the caller then degrades to today's direct-acquire path.
# Stdout contract: the resolved dir path on success, `FAIL:<reason>` on
# failure — the caller runs this in command substitution, so a module-global
# reason channel would not propagate. Reasons: bad_name, no_state_root,
# mkdir_failed, qdir_unsafe.
_tc_queue_dir() {
  local name="${1:-}"
  # `name` becomes a path component; a `/` or `..` would escape LOCK_DIR for
  # the mint's creates and the sweep's rm. Callers pass literals today, but
  # the charset assert costs one line and the failure arm already degrades.
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "FAIL:bad_name"; return 1; }
  declare -F _session_state_init_dirs >/dev/null 2>&1 || { echo "FAIL:no_state_root"; return 1; }
  # session-state.sh already ran init at source time; re-run only when the
  # dir is missing (deleted post-source) — it forks `git rev-parse`.
  [[ -n "${LOCK_DIR:-}" && -d "$LOCK_DIR" ]] || _session_state_init_dirs 2>/dev/null || true
  [[ -n "${LOCK_DIR:-}" ]] || { echo "FAIL:no_state_root"; return 1; }
  local qdir="$LOCK_DIR/$name.queue.d"
  mkdir -p "$qdir" 2>/dev/null || { echo "FAIL:mkdir_failed"; return 1; }
  # mkdir -p silently succeeds on a pre-existing dir. When LOCK_DIR resolves to
  # the /tmp orphan fallback (session-state.sh, outside any repo) a different
  # local user could own it first and symlink qdir at a victim directory —
  # the mint's `: >` and `>>` would then truncate/append attacker-chosen
  # paths. -d + ! -L + -O closes the cross-user case; residual same-user
  # TOCTOU is the documented threat-model boundary.
  [[ -d "$qdir" && ! -L "$qdir" && -O "$qdir" ]] || { echo "FAIL:qdir_unsafe"; return 1; }
  printf '%s\n' "$qdir"
}

# Acquire the `.alloc` critical section via flock -n in a counted retry loop —
# ~2.5 s of headroom against a hold measured in milliseconds. On rc 0 the fd
# is in _TC_ALLOC_FD; on rc 1 the caller treats the queue as unavailable.
_TC_ALLOC_FD=""
_tc_alloc_lock() {
  local qdir="$1" i
  _TC_ALLOC_FD=""
  # The brace group matters: `exec {fd}>>file 2>/dev/null` redirects the
  # CALLING SHELL's stderr permanently — exec with only redirections applies
  # them to the shell, so the "harmless" dev/null silences every later >&2
  # line (every LOCK_* banner) for the rest of the process.
  { exec {_TC_ALLOC_FD}>>"$qdir/.alloc"; } 2>/dev/null || return 1
  # One open, retried flock -n: a failed probe leaves the fd valid and
  # unlocked, so re-opening per iteration would be pure syscall waste.
  for (( i = 0; i < 50; i++ )); do
    if flock -n -x "$_TC_ALLOC_FD" 2>/dev/null; then return 0; fi
    sleep 0.05
  done
  { eval "exec ${_TC_ALLOC_FD}>&-"; } 2>/dev/null || true
  _TC_ALLOC_FD=""
  return 1
}

_tc_alloc_unlock() {
  [[ -n "$_TC_ALLOC_FD" ]] || return 0
  { eval "exec ${_TC_ALLOC_FD}>&-"; } 2>/dev/null || true
  _TC_ALLOC_FD=""
}

# Remove tickets that are BOTH unlocked and older than the runtime ceiling.
# Runs inside .alloc only. Locked tickets are never swept, so max+1 numbering
# can never regress below a live ticket; an unlocked file's owner is already
# gone (flock is fd-bound — AC5b).
_tc_ticket_sweep() {
  local qdir="$1" f base mt now="${EPOCHSECONDS:-0}"
  # Local ceiling validation: arithmetic on a non-numeric knob resolves it as
  # a variable name (0), which would sweep EVERY unlocked ticket. The global
  # knob stays unsanitized because tc_report's fail-open contract depends on
  # reading the raw value (see the TC_RUNTIME_CEILING_S assignment above).
  local _sweep_ceiling=14400
  [[ "$TC_RUNTIME_CEILING_S" =~ ^[0-9]+$ ]] && _sweep_ceiling=$(( 10#$TC_RUNTIME_CEILING_S ))
  for f in "$qdir"/*; do
    [[ -e "$f" ]] || continue
    base="${f##*/}"
    [[ "$base" =~ ^[0-9]+$ ]] || continue
    # A failed probe is "held" OR "can't open" (EACCES/foreign uid on the
    # shared common-dir) — indistinguishable to flock but not to -r/-w. An
    # unflockable file would otherwise be a permanent head-of-line blocker
    # that is also never swept; treat unreadable/unwritable as sweepable.
    if flock -n -x "$f" -c true 2>/dev/null \
       || [[ ! -r "$f" || ! -w "$f" ]]; then
      # stat failure must fail toward KEEPING (this file's convention), not
      # toward "infinitely old" — a swept-everything outcome on a stat hiccup.
      mt="$(stat -c %Y "$f" 2>/dev/null)" || continue
      if (( now - mt > _sweep_ceiling )); then
        rm -f "$f" 2>/dev/null || true
      fi
    fi
  done
}

# Mint a ticket for this run: under .alloc, serial = 1 + max(numeric entries),
# create the file, flock -x it BEFORE releasing .alloc (never observable as
# created-but-unlocked), record `pid worktree epoch` as diagnostics. Sets
# _TC_TICKET_FD + _TC_TICKET_SERIAL. rc 1 on any failure — caller degrades.
_tc_ticket_mint() {
  local qdir="$1" f base max=0 tfile
  # Idempotent like _acquire_lock_impl: a second tc_acquire for the SAME queue
  # in one shell would otherwise mint serial N+1 while serial N is still held
  # BY ITSELF — a self-block for the full TC_QUEUE_TIMEOUT. A DIFFERENT queue
  # would orphan the first fd's bookkeeping scalar (the kernel still holds the
  # lock — bounded by process exit), so degrade that call rather than mint.
  [[ -n "$_TC_TICKET_FD" && -n "$_TC_TICKET_SERIAL" ]] \
    && { [[ "$_TC_TICKET_QDIR" == "$qdir" ]] || return 1; return 0; }
  _TC_TICKET_FD=""; _TC_TICKET_SERIAL=""; _TC_TICKET_QDIR=""
  _tc_alloc_lock "$qdir" || return 1

  _tc_ticket_sweep "$qdir"

  for f in "$qdir"/*; do
    [[ -e "$f" ]] || continue
    base="${f##*/}"
    [[ "$base" =~ ^[0-9]+$ ]] || continue
    (( 10#$base > max )) && max=$((10#$base))
  done
  _TC_TICKET_SERIAL=$((max + 1))
  tfile="$(printf '%s/%08d' "$qdir" "$_TC_TICKET_SERIAL")"
  # A planted symlink at the minted name would make `: >` truncate and `>>`
  # append an attacker-chosen path (only reachable under the same-user threat
  # model, since _tc_queue_dir already rejected a foreign-owned queue dir).
  [[ -L "$tfile" ]] && { _tc_alloc_unlock; return 1; }
  if ! : > "$tfile" 2>/dev/null; then
    _tc_alloc_unlock; return 1
  fi
  if ! { exec {_TC_TICKET_FD}>>"$tfile"; } 2>/dev/null \
     || ! flock -n -x "$_TC_TICKET_FD" 2>/dev/null; then
    if [[ -n "$_TC_TICKET_FD" ]]; then
      { eval "exec ${_TC_TICKET_FD}>&-"; } 2>/dev/null || true
    fi
    _TC_TICKET_FD=""; _TC_TICKET_SERIAL=""; _TC_TICKET_QDIR=""
    # Deliberately no `rm -f "$tfile"`: under broken flock exclusion (NFS on
    # the shared git-common-dir) the flock could have failed because ANOTHER
    # host's minter holds this exact file — rm would unlink a live ticket's
    # directory entry. A created-but-unlocked leftover blocks nothing and the
    # sweep collects it.
    _tc_alloc_unlock; return 1
  fi
  printf '%s %s %s\n' "$$" "${PWD##*/}" "${EPOCHSECONDS:-0}" >>"$tfile" 2>/dev/null || true
  _TC_TICKET_QDIR="$qdir"
  _tc_alloc_unlock
  return 0
}

# Is <serial> the queue head? Under .alloc, probe every strictly-earlier
# numeric entry with flock -n; head iff none is held. An .alloc failure reads
# as not-head — the wait loop's TC_QUEUE_TIMEOUT bounds that case, so the
# queue still cannot wedge a run.
_tc_queue_is_head() {
  local qdir="$1" serial="$2" f base blocked=0
  _tc_alloc_lock "$qdir" || return 1
  for f in "$qdir"/*; do
    [[ -e "$f" ]] || continue
    base="${f##*/}"
    [[ "$base" =~ ^[0-9]+$ ]] || continue
    (( 10#$base < 10#$serial )) || continue
    if ! flock -n -x "$f" -c true 2>/dev/null; then blocked=1; break; fi
  done
  _tc_alloc_unlock
  return $blocked
}

# Advisory position for the heartbeat: 1 + the count of strictly-earlier
# tickets still held. No .alloc — a stale reading changes a log line, never a
# decision. It also cannot collide with a concurrent mint's create→flock
# window: a minting serial is always max+1, strictly greater than the
# prober's own serial, so the `base < serial` filter skips it untouched.
_tc_queue_position() {
  local qdir="$1" serial="$2" f base n=1
  for f in "$qdir"/*; do
    [[ -e "$f" ]] || continue
    base="${f##*/}"
    [[ "$base" =~ ^[0-9]+$ ]] || continue
    (( 10#$base < 10#$serial )) || continue
    flock -n -x "$f" -c true 2>/dev/null || n=$((n + 1))
  done
  printf '%s\n' "$n"
}

# Poll the head-check every TC_QUEUE_POLL_S until head (rc 0) or budget (rc 1).
# A bounded wait that still ends in proceed — never an abort.
# SECONDS, not ${EPOCHSECONDS:-0}: bash <5 lacks EPOCHSECONDS, and the
# `${EPOCHSECONDS:-0}` fallback pins `waited` at 0 forever — the budget would
# never fire and the wait would be unbounded, the wedge this knob exists to
# prevent. SECONDS is integer wall-clock and exists on bash 3.2.
_tc_queue_wait() {
  local qdir="$1" serial="$2" budget="${3:-$TC_QUEUE_TIMEOUT}"
  local t0="$SECONDS" waited=0
  while :; do
    if _tc_queue_is_head "$qdir" "$serial"; then return 0; fi
    waited=$(( SECONDS - t0 ))
    (( budget > 0 && waited >= budget )) && return 1
    sleep "${TC_QUEUE_POLL_S:-5}"
  done
}

tc_acquire() {
  # `${1:-}`, never bare `$1`. Under the `set -euo pipefail` that test-all.sh
  # sources this lib into, a zero-arg call is an unbound-variable ABORT one line
  # into the function whose whole contract is that it cannot abort — the same
  # class as the EPOCHREALTIME reads, one construct further out, and `|| true`
  # at the call site does not rescue it (a `set -u` expansion error is not
  # suppressible that way).
  local name="${1:-}"
  local timeout_s="${2:-$TC_LOCK_TIMEOUT}"
  # A non-numeric budget used to degrade to rc=99 contended via `flock -w`;
  # it now also reaches `(( ))` arithmetic (heartbeat bound), where garbage is
  # a fatal unbound-var abort under `set -u`. Normalize, never abort.
  [[ "$timeout_s" =~ ^[0-9]+$ ]] || timeout_s=3600
  if [[ -z "$name" ]]; then
    echo "[contention] LOCK_UNAVAILABLE: tc_acquire called with no lock name; proceeding without serialization." >&2
    return 0
  fi

  # Kill switch — honoured before anything else so an operator can always
  # disable the layer in an emergency.
  if [[ "${SOLEUR_DISABLE_SESSION_STATE:-}" == "1" ]]; then
    echo "[contention] LOCK_SKIPPED_DISABLED: SOLEUR_DISABLE_SESSION_STATE=1; not serializing." >&2
    return 0
  fi

  # CI exemption. Matrix shards run one job per runner, so a lock buys nothing
  # and risks wedging a matrix.
  if [[ -n "${CI:-}" ]]; then
    echo "[contention] LOCK_SKIPPED_CI: CI is set; matrix shards are already isolated." >&2
    return 0
  fi

  if [[ ! -f "$TC_SESSION_STATE" ]]; then
    echo "[contention] LOCK_UNAVAILABLE: session-state.sh not found at $TC_SESSION_STATE; proceeding without serialization." >&2
    return 0
  fi

  # The serialization primitive itself. acquire_lock returns the SAME 99 for
  # "waited the whole budget" and "flock(1) is not installed", so without this
  # precheck a run that never waited at all takes the contended path and then
  # reports a duration for a wait that never happened.
  #
  # It removes the DOMINANT such source, not all of them: `exec {fd}>>` failing
  # on an unwritable lock dir also returns 99 and still reports as contention
  # (measured: `gave up after 5ms of 900s`). The measured elapsed is what keeps
  # that case self-diagnosing rather than a flat lie — classifying it by an
  # elapsed threshold was considered and rejected as approximate where
  # `command -v` is exact.
  #
  # Placed AFTER the session-state check so a flock-less host still reports a
  # MISSING LIB when that is also true — that line is the tell for the
  # #7426 / ADR-178 plugin-path regression class, and checking flock first
  # masked it. Carries session-state's own remediation, which this early return
  # means we never reach.
  if ! command -v flock >/dev/null 2>&1; then
    echo "[contention] LOCK_UNAVAILABLE: flock(1) not found on PATH; proceeding without serialization." >&2
    echo "[contention]   macOS: brew install util-linux && add \$(brew --prefix util-linux)/sbin to PATH" >&2
    return 0
  fi
  # shellcheck source=/dev/null
  source "$TC_SESSION_STATE" 2>/dev/null || true
  if ! declare -F acquire_lock >/dev/null 2>&1; then
    echo "[contention] LOCK_UNAVAILABLE: acquire_lock not defined after sourcing; proceeding." >&2
    return 0
  fi

  # Emitted after every skip path, so its PRESENCE is a fact about control flow:
  # this run reached the wait. It is a live-stderr affordance — a 15-minute
  # block reads as a queue rather than a hang — and deliberately a plain line
  # rather than a BANNER, because it fires on every run that gets here and
  # work/SKILL.md's contention grep is anchored specifically to avoid
  # always-firing hits.
  echo "[contention] LOCK_WAITING: '$name' — waiting up to ${timeout_s}s for the advisory lock." >&2

  # The two readings bracket the WHOLE wait — queue stage plus the blocking
  # acquire — so `waited` on a queue_timeout arm measures the ticket wait, not
  # a lock wait (the `queue_timeout=1` suffix carries that distinction).
  # `_tc_ms_since` is called AFTER the end reading is captured, so its command
  # substitution cannot inflate the number it formats.
  local t0="${EPOCHREALTIME:-}" t1 waited

  # --- FIFO ticket queue (#8579) -------------------------------------------
  # Mint a ticket BEFORE waiting so only the queue head makes the bounded
  # acquire_lock call. Degradation is always to the pre-queue path — never an
  # abort and never a wedge (every wait here is flock -n or a counted retry).
  local _qdir="" _qt_serial="" _qt_timeout=0 _qd_err=""
  _qdir="$(_tc_queue_dir "$name" 2>/dev/null)" || true
  case "$_qdir" in
    FAIL:*) _qd_err="${_qdir#FAIL:}"; _qdir="" ;;
  esac
  if [[ -n "$_qdir" ]]; then
    if _tc_ticket_mint "$_qdir"; then
      _qt_serial="$_TC_TICKET_SERIAL"
      printf "[contention] LOCK_QUEUED: '%s' holds ticket %08d — earlier queued runs release first.\n" "$name" "$_qt_serial" >&2
    else
      # BANNER, not a plain line: a degraded run silently loses the FIFO
      # protection, and the triage grep only surfaces BANNER-tagged lines.
      echo "[contention] BANNER LOCK_QUEUE_DEGRADED reason=mint_failed — direct bounded acquire; queue not engaged." >&2
    fi
  else
    echo "[contention] BANNER LOCK_QUEUE_DEGRADED reason=${_qd_err:-no_state_root} — direct bounded acquire; queue not engaged." >&2
  fi

  # The heartbeat brackets the WHOLE wait — queue stage plus lock stage — so
  # its self-terminate bound is TC_QUEUE_TIMEOUT + timeout_s when a ticket is
  # held and just timeout_s on the degraded path. The overrun_s argument keeps
  # the LOCK_WAIT_OVERRUN token pinned to the lock budget, not the sum.
  local _hb_budget="$timeout_s"
  [[ -n "$_qt_serial" ]] && _hb_budget=$(( ${TC_QUEUE_TIMEOUT:-$timeout_s} + timeout_s ))
  local _hb_pid=""
  _tc_wait_heartbeat "${TC_WAIT_HEARTBEAT_S:-60}" "$timeout_s" "$_hb_budget" "$name" "$_qdir" "$_qt_serial" & _hb_pid=$!
  # SIGNAL ONLY A JOB WE STILL OWN. If the heartbeat exited early (a
  # TC_WAIT_HEARTBEAT_S=0, the documented way to disable it, or a failed sleep)
  # bash reaps the child and the pid returns to the kernel — so a bare kill up to
  # an hour later signals whatever now holds it, on a box that forks tens of
  # thousands of processes an hour. `jobs -p` and not `kill -0`, because
  # scripts/test-contention.test.sh Arm 15 forbids that token in this lib to
  # protect ADR-133 Phase 3.6.
  _tc_stop_heartbeat() {
    [[ -n "${_hb_pid:-}" ]] || return 0
    if jobs -p 2>/dev/null | grep -cx >/dev/null "$_hb_pid"; then
      kill "$_hb_pid" 2>/dev/null || true
      wait "$_hb_pid" 2>/dev/null || true
    fi
    _hb_pid=""
  }

  # Queue stage: only the head ticket makes the bounded acquire below. A
  # non-head past TC_QUEUE_TIMEOUT still proceeds contended — never aborts —
  # but an overrun holder now releases runs ONE at a time instead of firing
  # every waiter's timer at the same instant.
  if [[ -n "$_qt_serial" ]] \
     && ! _tc_queue_wait "$_qdir" "$_qt_serial" "${TC_QUEUE_TIMEOUT:-$timeout_s}"; then
    _qt_timeout=1
    echo "[contention] LOCK_QUEUE_TIMEOUT: '$name' — earlier tickets still held after ${TC_QUEUE_TIMEOUT:-$timeout_s}s; proceeding without further queueing." >&2
  fi

  if (( _qt_timeout == 0 )) && acquire_lock "$name" "$timeout_s"; then
    t1="${EPOCHREALTIME:-}"
    _tc_stop_heartbeat
    waited="$(_tc_ms_since "$t0" "$t1")"
    echo "[contention] LOCK_ACQUIRED: '$name' after $waited (worktrees of this repo serialize on it)." >&2
    return 0
  fi
  t1="${EPOCHREALTIME:-}"
  _tc_stop_heartbeat
  waited="$(_tc_ms_since "$t0" "$t1")"

  # RE-SAMPLE the sibling count. tc_preamble's reading was taken before a wait
  # that may have lasted the entire budget, so reporting it here states a fact
  # about a machine up to an hour stale.
  #
  # THE TRAILING `|| true` IS LOAD-BEARING AND MUST NOT BE "TIDIED" AWAY.
  # `grep -c` exits 1 when the count is ZERO. Without the guard this assignment
  # returns 1, and under `set -e` that aborts tc_acquire mid-function — and
  # because `tc_acquire "test-all"` is a bare top-level command in the runner,
  # the entire run dies with no summary, no rc file and no [FAIL] line. Zero
  # siblings is the EXPECTED post-wait state (the holder exited; that is why the
  # lock was released), so the unguarded form fails on the single most common
  # path. Deliberately NOT wrapped in an `if [[ -n … ]]` emptiness guard: that
  # would keep the zero case away from `grep -c` and make M18 vacuous — the
  # guard would then be untested rather than unnecessary.
  local sibs_now
  sibs_now=$(tc_siblings 2>/dev/null | cut -f2 | sort -u | grep -c . || true)
  [[ "$sibs_now" =~ ^[0-9]+$ ]] || sibs_now=0

  # Advisory: proceed, never abort. Reports the duration that was MEASURED
  # against the budget it was given. The previous text asserted `still held
  # after <timeout>s` unconditionally, which was false whenever acquire_lock
  # returned without waiting — the case the flock precheck above now removes.
  # queue_timeout=1 marks the arm where the TICKET wait expired while this run
  # was still behind earlier tickets (#8579); work/SKILL.md's triage grep keys
  # on LOCK_CONTENDED, so the proceed token stays canonical.
  local _qt_suffix=""
  (( _qt_timeout == 1 )) && _qt_suffix=" queue_timeout=1;"
  echo "[contention] LOCK_CONTENDED_PROCEEDING: '$name' — gave up after $waited of ${timeout_s}s; siblings_now=$sibs_now (re-sampled after the wait, not the preamble's reading);${_qt_suffix} proceeding anyway (advisory). A failure now may be interleaving — re-run the failing suite in isolation before diagnosing." >&2
  return 0
}

tc_epilogue() {
  local start_count="${1:-0}"
  local now delta
  now=$(tc_tmp_entry_count)
  delta=$(( now - start_count ))
  echo "=== test-all.sh contention epilogue (#6789) ==="
  printf '[contention] tmp entries %s -> %s (delta %s), %s%% used, %sMB avail\n' \
    "$start_count" "$now" "$delta" "$(tc_used_pct)" "$(tc_avail_mb)"
  if (( delta > 0 )); then
    printf '[contention] NOTE: this run left %s new entries in %s. Per-suite deltas are in TEST_TIMING_LOG when set.\n' \
      "$delta" "$TC_TMPDIR"
  fi
  return 0
}

# --- High-load stdout advisory (14839-08, CTO T1) ---------------------------
#
# Prints one non-blocking stdout note when the 1-minute load average exceeds
# cores * TC_LOAD_WARN_MULT (default 1). Skipped silently under CI or when
# load/cores are unreadable or non-numeric. Always returns 0; safe under
# `set -euo pipefail`.
tc_high_load_advisory() {
  [[ -n "${CI:-}" ]] && return 0

  local mult="${TC_LOAD_WARN_MULT:-1}"
  [[ "$mult" =~ ^[1-9][0-9]*([.][0-9]+)?$ ]] || mult=1

  local loadavg_file="${TC_LOADAVG_FILE:-${TC_PROC_ROOT:-/proc}/loadavg}"
  [[ -r "$loadavg_file" ]] || return 0
  local load1=""
  IFS=$' \t' read -r -n 64 load1 _ <"$loadavg_file" 2>/dev/null || [[ -n "$load1" ]] || return 0
  [[ "$load1" =~ ^[0-9]+([.][0-9]+)?$ ]] || return 0

  local cores="${TC_CORES_OVERRIDE:-${TC_NPROC:-}}"
  if [[ -z "$cores" ]]; then
    cores="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || true)"
  fi
  [[ "$cores" =~ ^[0-9]+$ ]] || return 0
  (( 10#$cores >= 1 )) || return 0
  cores=$(( 10#$cores ))

  if [[ "$mult" == "1" ]]; then
    local _l1_int_raw="${load1%%.*}"
    if (( ${#_l1_int_raw} <= 9 )); then
      local _l1_int=$(( 10#$_l1_int_raw ))
      if (( _l1_int > cores )) \
         || { (( _l1_int == cores )) && [[ "$load1" == *.* && "${load1#*.}" =~ [1-9] ]]; }; then
        printf 'note: host load (%s) exceeds core count (%s); box is busy -- consider relying on CI instead\n' \
          "$load1" "$cores"
      fi
      return 0
    fi
  fi

  local thresh=""
  thresh="$(LC_ALL=C awk -v l1="$load1" -v c="$cores" -v m="$mult" \
    'BEGIN { t = c * m; if (l1 + 0 > t) { printf "%.6g\n", t; exit 0 } exit 1 }' 2>/dev/null || true)"
  [[ -n "$thresh" ]] || return 0

  if [[ "$mult" == "1" ]]; then
    printf 'note: host load (%s) exceeds core count (%s); box is busy -- consider relying on CI instead\n' \
      "$load1" "$cores"
  else
    printf 'note: host load (%s) exceeds %s (%s cores x %s); box is busy -- consider relying on CI instead\n' \
      "$load1" "$thresh" "$cores" "$mult"
  fi
  return 0
}
