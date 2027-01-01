#!/usr/bin/env bash
set -euo pipefail

# EXIT CONTRACT (#7424)
#   0  every registered suite passed
#   1  >= 1 suite FAILED (an assertion verdict) — failure dominates when both are present
#      ALSO 1: a suite WROTE TO THE LIVE REPOSITORY. Counted into `failed` rather than given a
#      new code, because every consumer of this runner is binary on non-zero and a fifth code
#      buys nothing; the [FATAL] line above the summary names it unambiguously. See the
#      REPO WRITE BOUNDARY blocks (#7553/#7652).
#      NOT 1: the REPORT class — an observation, never a verdict. A ref belonging to a branch
#      that `git worktree list` says is checked out in ANOTHER worktree moved during this run.
#      That is a sibling session doing its own work, not this run corrupting anything, so a
#      REPORT class increments nothing and changes no exit code — it is printed, and that is
#      the whole of its effect. It is
#      documented here because a result class the runner can produce but its own contract does
#      not describe is the same claim/check drift this boundary exists to fix (#7652).
#   3  UNRESOLVED — not measured, and NOT green. THREE producers:
#      (a) 0 failures and >= 1 suite KILLED;
#      (b) the run crossed TC_RUNTIME_CEILING_S and stopped starting suites, so
#          >= 1 suite was DECLINED and its coverage was not obtained (#7869).
#      (c) in CI, a sharded leg owned suites and STARTED none of them (#15088). One
#          exception: a pull_request on which every suite of the leg was declined on
#          purpose (ADR-262) stays green and prints the count.
#      All mean the same thing to a consumer — coverage is incomplete and the
#      run is neither green nor a verdict about the diff — which is why (b) and (c)
#      reuse 3 rather than minting a code. It is NOT 4: 4 means nothing ran at
#      all, and a curtailed run has real results for the suites it did reach.
#      `suite_exit_class` is untouched by (b); its byte-identical parity with
#      .github/scripts/test/run-all.sh is pinned by a dedicated suite.
#      3 is a TOP-LEVEL contract only: a nested runner returning 3 into run_suite classifies
#      as a plain FAIL, because rc=3 is not signal-shaped. Do not adopt 3 in a nested runner
#      without revisiting this.
#      NOT 1 either: the UNMEASURABLE class. A boundary dimension was captured at one end of the
#      run and not the other, so its delta is meaningless — neither clean nor dirty. It is printed,
#      counted into the breakdown, and changes no exit code, because a run that could not measure
#      something must not report a verdict about it.
#   2  usage error — TEST_GROUP took an unsupported value (predates the above), OR the
#      relevance-predicate data file is missing, OR scripts/lib/repo-write-boundary.sh is missing
#      or stale (added #7652 — a gate whose boundary is undefined refuses rather than running at
#      reduced meaning), OR apps/web-platform/node_modules is absent while the webplat group is
#      selected (#8580 — the arm's suites all resolve binaries out of the app's install, so the
#      group cannot run at all; the refusal names the `npm ci` remediation). All are "this
#      runner cannot run", not a
#      verdict about any suite; ADR-181 declined a separate code because every consumer is
#      binary and a second usage-shaped code buys nothing.
#   4  REFUSED before anything ran. SIX producers. The first two are
#      overridden by SOLEUR_ALLOW_FULL_GATE=1:
#        (a) SOLEUR_SUBAGENT=1 is set — a DECLARED spawned agent;
#        (b) a sibling full-gate run is already in flight — a MEASURED condition (#7553).
#        (b) is the reachable one: nothing in this repo sets SOLEUR_SUBAGENT, so (a)'s
#        antecedent only holds when someone exports it deliberately.
#      The next two are affected-mode SELECTION refusals (#8322) — no hatch:
#        (c) AFFECTED_UNRESOLVED reason=zero-selected — the diff selects zero
#            runnable registrations, which is no gate;
#        (d) AFFECTED_UNRESOLVED reason=below-floor — the always-on set fell
#            below _MIN_ALWAYS_ON_DECLARED, meaning the index was gutted.
#      The last two are #8761's enumerate/deleted-checkout protections:
#        (e) working tree missing — a deleted cwd detected up-front, or
#            mid-walk while still in enumerate mode or before the first
#            registration (the deleted-checkout probe is mode-agnostic, but
#            once an EXECUTING battery's walk has begun it exits 3 instead — a mid-run
#            abort leaves real coverage unresolved, which is 3's shape);
#        (f) enumerate deadline — the graceful per-registration bound for the
#            enumerate family. Its hard-bound sibling is the watchdog's
#            SIGTERM/SIGKILL (143/137), which is not a runner code at all: a
#            walk that stopped advancing is killed, not refused.
#      (ADR-181). Distinct from 3 on purpose: 3 says a suite was terminated and its coverage
#      is unresolved; 4 says nothing ran, by design, and nothing is unresolved. Sharing 3
#      would make a refused run read as a killed suite.
#
# Every consumer was binary zero/non-zero BEFORE this change (lefthook, the three ci.yml
# shards, package.json, main-health-monitor.yml) and still blocks on any non-zero, so 3 is
# safe for all of them; exiting 0 on a killed suite would silently green every one.
# grok-pre-push-gate.sh is the exception THIS change creates: it now reads 3, renders
# [UNRESOLVED] instead of [FAIL], and forwards 3 — its own consumer (ship Phase 6) is binary. Note that ci.yml's
# aggregate `test` job reads `needs.<shard>.result`, whose domain is
# {success,failure,cancelled,skipped} — so the REQUIRED context cannot carry 3. CI collapses
# killed into failure, and the distinction survives in the shard log and the [KILLED] lines.

# --- Auto-discovered suite globs (the ONLY declaration; see --print-suite-globs) ---------
#
# These are the patterns the glob loop further down expands. They live HERE, in an array with
# a machine-readable accessor, for one reason: scripts/lint-orphan-test-suites.sh must diff
# `git ls-files '*.test.sh'` against what this runner actually registers, and the only safe way
# for it to know these patterns is to ASK. A second copy of the list inside the linter would
# make the linter blind to the one mutation it exists to catch — delete a pattern here and the
# suites it covered stop running while the linter, reading its own stale copy, still reports
# `orphan test suites: none` (Guard 1 row M5). Deriving turns a duplicated list into a contract.
#
# QUOTED, individually. An unquoted array literal is pathname-expanded AT ASSIGNMENT, which
# would freeze today's matches into the array and silently stop registering files added later.
#
# `plugins/soleur/skills/*/scripts/*.test.sh` is deliberately NOT here: measured, it matches
# zero tracked files (the four linear-fetch suites #7402 recorded under `scripts/` were
# `git mv`d to `.../test/` by #7482 and are covered by the `skills/*/test/` entry above it).
# A glob matching nothing is not coverage — it is a line that makes a future suite
# auto-register without anyone deciding to. The linter's orphan report is that decision point.
SUITE_GLOBS=(
  'plugins/soleur/test/*.test.sh'
  'plugins/soleur/skills/*/test/*.test.sh'
  'plugins/soleur/scripts/*.test.sh'
  '.claude/hooks/*.test.sh'
  # `.claude/hooks/lib/*.test.sh` is a separate entry because shell globs do not cross `/`:
  # the `.claude/hooks/*.test.sh` entry above never reached the lib/ subdirectory and
  # freeze-lock.test.sh had never gated CI (#7409).
  '.claude/hooks/lib/*.test.sh'
  'apps/cla-evidence/scripts/*.test.sh'
  'apps/web-platform/scripts/*.test.sh'
  'apps/web-platform/scripts/lib/*.test.sh'
  'scripts/lib/*.test.sh'
)

# Answer the linter's question and exit, BEFORE anything with a side effect: no TMPDIR export,
# no bare-repo guard, no TEST_GROUP validation (which would reject this argv as a group name and
# exit 2), no tc_acquire — the linter runs INSIDE the advisory lock this runner holds, so a code
# path that blocks on it would deadlock the gate on itself.
# Query flags are position-INDEPENDENT: `--affected --capacity` must still be
# the capacity probe, not an affected run. Scan the whole argv rather than
# pinning $1 — a mode flag before the query flag would otherwise turn a
# lock-free probe into a battery dispatch.
_query_globs=0
_query_capacity=0
for _qarg in "$@"; do
  case "$_qarg" in
    --print-suite-globs) _query_globs=1 ;;
    --capacity)          _query_capacity=1 ;;
  esac
done
unset _qarg
if (( _query_globs == 1 )); then
  printf '%s\n' "${SUITE_GLOBS[@]}"
  exit 0
fi

# Answer "can this box absorb another full gate?" and exit, under the SAME
# discipline as --print-suite-globs above: BEFORE anything with a side effect —
# no TMPDIR export, no bare-repo guard, no TEST_GROUP validation, and above all
# no tc_acquire, since a pre-launch probe that blocked on the lock would queue
# behind the very run the caller is asking whether to start (#7545).
#
# THIS IS THE DELIVERABLE FOR THE ISSUE'S TITLE. "A session cannot tell before
# launching whether the box can absorb another full gate" — it can now, in under
# a second, without running a suite or taking the lock.
#
# IT ALWAYS EXITS 0, including on a contended box. The verdict is a STATEMENT:
# it reports and the caller decides. An `exit 1` here would make every consumer
# a gate — lefthook's pre-commit hook runs this runner, so a non-zero would
# block `git commit` — and that decline was cut on measured evidence (see
# tc_capacity_line's header and the ADR-133 addendum).
#
# Sources the lib INDEPENDENTLY, because the normal source site sits below the
# bare-repo guard this branch deliberately precedes. Same defensive shape: a
# missing lib degrades to a named CAPACITY_UNKNOWN rather than to silence, so
# the answer can never simply vanish.
if (( _query_capacity == 1 )); then
  # Mirrors the pin below: the contention lib observes the /tmp TMPFS, not
  # whatever TMPDIR the caller happens to carry.
  export TC_TMPDIR="${TC_TMPDIR:-/tmp}"
  _cap_lib="$(dirname "${BASH_SOURCE[0]}")/lib/test-contention.sh"
  if [[ -f "$_cap_lib" ]]; then
    # shellcheck source=scripts/lib/test-contention.sh
    source "$_cap_lib" || true
  fi
  if declare -F tc_capacity_line >/dev/null 2>&1 && declare -F tc_preamble >/dev/null 2>&1; then
    # tc_preamble is what performs the single /proc walk and promotes its
    # readings; its own output is not wanted here, only the verdict built from
    # them. One walk, one source of truth.
    tc_preamble >/dev/null 2>&1 || true
    tc_capacity_line
    # The per-sibling detail is what makes the verdict ACTIONABLE: "contended"
    # tells you to wait, "pid 2266786 in .worktrees/feat-x, 1214s in" tells you
    # what you are waiting for.
    # The rows tc_preamble ALREADY resolved on the walk above. Calling
    # tc_siblings here was a SECOND non-atomic walk, and it produced exactly the
    # contradiction the promotion exists to prevent — reproduced on this box:
    #   CAPACITY_OK measured_siblings=0
    #     -> pid 1497146 in .../feat-one-shot-7545... (running 3s)
    #     -> pid 1497376 ...
    #     -> pid 1503142 ...
    # a verdict of "idle" printed directly above three enumerated siblings,
    # because the count came from walk #1 and the rows from walk #2 six seconds
    # later. It also doubled this branch's latency.
    _cap_rows="${TC_LAST_SIB_ROWS:-}"
    if [[ -n "${_cap_rows//[[:space:]]/}" ]]; then
      while IFS=$'\t' read -r _cp _cc _ce; do
        [[ -n "$_cp" ]] || continue
        printf '[contention]   -> pid %s in %s (running %ss)\n' "$_cp" "$_cc" "$_ce"
      done <<< "$_cap_rows"
    fi
  else
    echo '[contention] BANNER CAPACITY_UNKNOWN reason=lib_unavailable'
  fi
  exit 0
fi

# --- Shard partition: --enumerate and SCRIPTS_SHARD (#7902) --------------------------------
#
# Parsed HERE, under the same discipline as --print-suite-globs and --capacity above: BEFORE
# the TMPDIR export, the bare-repo guard, TEST_GROUP validation, and above all before
# tc_acquire. The shard-totality guard invokes this runner once per leg to enumerate that
# leg's ASSIGNED registrations, and it runs INSIDE the advisory lock a real gate run holds —
# so an enumerate path that blocked on that lock would deadlock the gate on itself, exactly as
# the --print-suite-globs path would.
#
# --enumerate is SHIFTED off argv so the group is still read positionally below
# (`bash scripts/test-all.sh --enumerate scripts`), keeping one argv convention.
_ENUMERATE=0
_EMIT_COMMANDS=0

# --- Mode flags (#8322) ------------------------------------------------------
#
# --affected   THE LOCAL DEFAULT. Run the suites this diff can move plus every
#              declared always-on ratchet; decline the rest as not-affected.
#              Honest scope note: affected+ratchets does NOT exercise
#              suite×suite interaction — the backstop for that class is CI's
#              sharded full battery (the required `test` context), not any
#              local run. A green affected run is not a full-coverage claim.
# --full       The whole battery — what CI runs on push, merge_group and dispatch (a
#              pull_request run declines fifteen self-test mutation batteries whose subject
#              the diff does not touch, ADR-262). Refused under SOLEUR_SUBAGENT=1
#              or measured sibling contention unless SOLEUR_ALLOW_FULL_GATE=1.
# --print-affected-set   Enumerate-shaped plumbing: walks every registration and
#              emits AFFECTED_CLASS\t<label>\t<class> receipts, runs nothing.
# --print-selection      The diff-aware counterpart (#9307): runs the pre-pass a real
#              --affected run applies and prints AFFECTED_SELECTED\t<label>\t0|1
#              per runnable suite plus one AFFECTED_SUMMARY, running nothing.
#
# Parsed as a WHILE-LOOP over leading flags, replacing the $1-only if/elif that
# predated the mode flags — `--enumerate-commands --affected scripts` composes.
# An unknown `--flag` is NOT consumed: it falls through to the TEST_GROUP
# positional below and dies on validation — fail-closed, unchanged.
_AFFECTED_REQ=0        # --affected (or --print-affected-set) named explicitly
# The bare --affected flag ONLY — print arms also raise _AFFECTED_REQ, so it
# cannot witness "the --affected spelling was named twice" for the alias
# ambiguity refusal below.
_AFFECTED_FLAG=0
_FULL_REQ=0            # --full named explicitly
_PRINT_AFFECTED=0
# --print-selection (#9307): run the affected pre-pass and print what THIS diff
# selects (AFFECTED_SELECTED per runnable suite + one AFFECTED_SUMMARY), running
# no suite. --print-affected-set prints CLASSES and ignores the diff.
_PRINT_SELECTION=0
# --paths=<a,b,...> (#9307): with --print-selection only, select against THESE paths
# instead of the real diff -- "what would these files select?". Print-only by
# construction (--print-selection exits before any suite runs), so it can never
# narrow a real run's diff. Elements are normalized at the parse arm (#10117):
# a leading ./ is stripped to fixpoint, and unclean spellings refuse rc 2 — a
# bad element must never silently select nothing.
_PRINT_PATHS=""
_PRINT_PATHS_REQ=0
# --affected-scope=branch|staged (#9173): which diff the affected axis selects
# on. `staged` swaps the selection window to the index (`git diff --cached`) —
# the pre-commit hook's unit of work is the commit, not the branch. Valid only
# where an affected axis consumes _diff_names; rejected with --full, an unknown
# enum, or a non-affected TEST_GROUP (post-parse validation below).
_AFF_SCOPE=branch
_AFF_SCOPE_REQ=0
# --jobs=N / SOLEUR_TEST_JOBS (#8231, #14131): the parallel-scheduler width (local
# and opt-in CI). Unset resolves to SERIAL — the explicit, measured default (see the mode
# resolution block and knowledge-base/project/plans/2026-10-27-fix-8231-parallel-testall-plan.md).
# `auto` resolves the width from measured host capacity; an explicit N is
# validated (exit 2 on a malformed value) and clamped to that capacity. The
# flag wins over the env var, matching the flag-over-env convention the other
# mode flags follow. Parallel scheduling applies to the RUN path only —
# selection (--affected, --print-selection, --enumerate) is untouched.
# SOLEUR_PJ_FIFO (#12013) — launch order of the parallel pool. Unset/0: conservative BACKFILL. A suite
# blocked on a token no longer idles the free slots; a later suite launches iff it conflicts with no live
# suite and with nothing still
# queued ahead of it (so suites that share a token keep registration order). A `*` (drain-barrier) suite is
# PARKED: it holds nothing back, and launches alone at the drain, after every other suite (#12231; the contract
# is written once, in the _pj_fill comment). SOLEUR_PJ_FIFO=1 restores the previous strict FIFO — the A/B
# control of the measurement, not a tuning knob. Tests: scripts/test-all-parallel-scheduler.test.sh.
_JOBS_REQ=""
# Wall-clock bound for the enumerate family (#8761). Overridable by
# SOLEUR_ENUM_DEADLINE_S (digits only, else the default holds); the deadline is
# a safety bound on a seconds-scale walk, not a performance assertion — a clean
# walk measures ~35s, a loaded host has taken >300s, so the default sits well
# above either while still capping the multi-hour incident class.
_ENUM_DEADLINE_S=900
while [[ "${1:-}" == --* ]]; do
  case "$1" in
    --enumerate)
      _ENUMERATE=1
      ;;
    --enumerate-commands)
      # --enumerate-commands publishes the COMMAND each registration would run, not just its
      # label. It raises the enumerate flag as WELL as its own, deliberately: conditionals in
      # this file gate on `_ENUMERATE`, and one of them is the entire "takes no lock" property.
      # The mechanism is worth stating precisely, because the obvious reading is wrong: `tc_acquire`
      # is NOT skipped. It is called unconditionally; the gated line sets
      # SOLEUR_DISABLE_SESSION_STATE=1, and `scripts/lib/test-contention.sh` returns early on that
      # without serialising. The OUTCOME — this path cannot deadlock a gate run that already holds
      # the lock — is what matters and is unchanged. A mode that set only its own flag would take
      # the lock and reintroduce the deadlock `--enumerate` exists to avoid, so the two flags are
      # not independent and must not be made so.
      #
      # RECORD CONTRACT. This mode emits two record types, both TAB-delimited, one per line. It does
      # NOT own the whole stream: unrelated preamble lines reach stdout too (measured — the orphan
      # reaper's `ORPHAN_SCAN valid=1 …` line, space-delimited, emitted before any registration). A
      # consumer MUST select by record prefix rather than assume every line is a record; the guard
      # does exactly that. An earlier revision of this comment said "two record types, one per line"
      # full stop, which would have misled the next consumer into a strict parse.
      #   SUITE_COMMAND\t<label>\t<argv0>\t<argv1>...   — from run_suite; fields 3..N are the
      #                                                    exact argv the runner would exec.
      #   SUITE_COMMAND_DECLINED\t<label>\t<rerun>       — from skip_suite; field 3 is a HUMAN
      #                                                    DISPLAY string, never argv. The two
      #                                                    types are distinct precisely so a
      #                                                    consumer cannot parse a display string
      #                                                    as a command.
      # ESCAPING: none. A TAB or NEWLINE inside an argv element would corrupt the record, so the
      # emitter REFUSES rather than emitting a corrupt line (fail closed, exit 2). No registration
      # in this file carries such an element today; if one ever does, the consumer must learn a
      # real encoding rather than the emitter silently mangling it.
      _ENUMERATE=1
      _EMIT_COMMANDS=1
      ;;
    --affected)
      _AFFECTED_REQ=1
      _AFFECTED_FLAG=1
      ;;
    --affected-scope=*)
      _AFF_SCOPE="${1#--affected-scope=}"
      _AFF_SCOPE_REQ=1
      ;;
    --jobs=*)
      # An explicit empty operand is a bad invocation, not "unset" — reject it
      # like every other --flag= form instead of silently falling to the env.
      _JOBS_REQ="${1#--jobs=}"
      if [[ -z "$_JOBS_REQ" ]]; then
        echo "ERROR: --jobs requires a value (N or auto), e.g. --jobs=4 or --jobs=auto." >&2
        exit 2
      fi
      ;;
    --full)
      _FULL_REQ=1
      ;;
    --print-selection)
      _PRINT_SELECTION=1
      _AFFECTED_REQ=1
      ;;
    --paths=*)
      # Per-element normalize+reject (#10117). The comma-joined list stands in
      # for a diff-name blob downstream; an unclean element never matches a git
      # path line — `./x` silently selected nothing, which is a lie in a
      # diagnostic. The rejects run on the RAW element (named error echoing
      # the element + a valid example, rc 2), then a leading `./` run is
      # stripped to fixpoint — ordering is load-bearing: every shape the strip
      # could leave behind (.., //, /., a trailing /) is already present
      # pre-strip, so normalization can never mint a reject shape that escaped
      # the case and no post-strip re-check is needed. Rejected shapes: empty
      # elements (a,,b / a
      # trailing comma / --paths= — bare `.`/`./` and trailing-`/` elements are
      # dir refs, not file diff paths, and land in the last case arm),
      # absolute paths, `..` SEGMENTS (substring `..` is legal name content —
      # foo..bar.sh passes), `//` or `/.` segments/trails (a/./b; the
      # doubled-head ././x carries one), and control bytes (the ingestion point
      # joins on commas and the edge matcher splits on TAB — a C0/DEL byte
      # mints fake diff lines and is C-quoted by git anyway, so the spelling
      # can never match a real path line; the C1 range is a deliberate
      # over-reject margin, matched only under C1-aware locales).
      # A repeated --paths= is last-wins. Legal
      # name bytes that simply cannot match (glob metachars, `~`, `\`, a
      # comma inside one filename) stay admitted — the reject set names the
      # lie classes, not every unmatchable spelling; a comma is the delimiter
      # and cannot be expressed inside an element. _affected_normpath is
      # deliberately NOT called: it is defined ~2500 lines below this top-level
      # parse loop, and it collapses a/../b where this arm rejects.
      _PRINT_PATHS=""
      _pp_rest="${1#--paths=},"
      while [[ -n "$_pp_rest" ]]; do
        _pp="${_pp_rest%%,*}"
        _pp_rest="${_pp_rest#*,}"
        _pp_orig="$_pp"
        _pp_why=""
        # `..` is checked before `/.` — `a/../.` carries both and the traversal
        # is the reason worth naming.
        case "$_pp" in
          "")                  _pp_why="empty element" ;;
          /*)                  _pp_why="absolute path" ;;
          *[[:cntrl:]]*)       _pp_why="control byte" ;;
          *//*)                _pp_why="// segment" ;;
          ..|../*|*/..|*/../*) _pp_why=".. path segment" ;;
          */./*|*/.)           _pp_why="/. segment" ;;
          .|*/)                _pp_why="not a file diff path" ;;
        esac
        while [[ "$_pp" == ./* ]]; do _pp="${_pp#./}"; done
        if [[ -n "$_pp_why" ]]; then
          # the element is arbitrary operator input — scrub control bytes so
          # the rejected bytes cannot forge stderr lines
          echo "ERROR: --paths element '${_pp_orig//[[:cntrl:]]/?}' rejected (${_pp_why}); expected a comma-joined list of clean repo-relative paths, e.g. --paths=scripts/foo.sh,docs/a.md" >&2
          exit 2
        fi
        _PRINT_PATHS+="${_PRINT_PATHS:+,}${_pp}"
      done
      _PRINT_PATHS_REQ=1
      ;;
    --print-affected-set)
      # Plumbing, not an early exit: it RAISES enumerate so the walk below emits
      # receipts without running a suite, and terminates at the enumerate exit.
      _PRINT_AFFECTED=1
      _AFFECTED_REQ=1
      _ENUMERATE=1
      ;;
    --help)
      cat <<'USAGE'
Usage: bash scripts/test-all.sh [flags] [all|webplat|bun|scripts|infra]
   or: TEST_GROUP=<value> bash scripts/test-all.sh [flags]

Modes (local default is --affected; CI runs the full battery, except that a pull_request run
declines fifteen self-test mutation batteries whose subject the diff does not touch — ADR-262):
  --affected            run the suites this diff can move, plus every always-on
                        repo-global ratchet. Exempt from the full-gate refusals.
                        TEST_GROUP=affected is a deprecated compat alias of this
                        flag (#8621 — the #8591 heuristic selector was folded).
  --full                the whole battery. Refused under SOLEUR_SUBAGENT=1 or
                        measured sibling contention unless SOLEUR_ALLOW_FULL_GATE=1.
  --print-affected-set  emit AFFECTED_CLASS receipts per registration; runs nothing.
  --print-selection     print what THIS diff selects (AFFECTED_SELECTED per suite +
                        AFFECTED_SUMMARY); runs nothing. --print-affected-set prints
                        classes and ignores the diff.
  --paths=a,b           with --print-selection: select against these paths instead
                        of the real diff (print-only; never narrows a real run).
                        Elements normalize (a leading ./ is stripped); unclean
                        spellings — empty elements, absolute, .. or /. or //
                        segments, a trailing /, control bytes — refuse rc 2.
  --affected-scope=V    diff source for affected selection: branch (default) or
                        staged (the index — what the pre-commit hook gates on).
                        Selects on the INDEX only: committed edits are not in that
                        window, and a NEW suite is selected only if its files are staged.
  --jobs=N|auto         parallel suite scheduling width (#8231, #14131). SOLEUR_TEST_JOBS
                        is the env spelling; the flag wins. Unset or jobs=1 runs
                        silent serial (local and CI). `auto` measures the host
                        (nproc + MemAvailable) and resolves a capped width; an
                        explicit N is clamped to that capacity. Only suite-body
                        execution is concurrent: verdict lines print in
                        registration order after drain, and the exit contract
                        is unchanged. Serial fallback (announced) on: bash < 5.1,
                        the advisory lock not held (local runs, or CI with
                        SOLEUR_DISABLE_SESSION_STATE=1), the lane table
                        unreadable, or a resolved width of 1.
  --enumerate           emit the leg's assigned registration labels; runs nothing.
  --enumerate-commands  emit each registration's argv as SUITE_COMMAND records.
  --capacity            report whether the box can absorb another full gate.
  --print-suite-globs   print the registration glob list.
  --help                this text.

RUNNER EDITS (a diff touching scripts/test-all.sh or scripts/lib/test-affected-paths.sh):
  Those two files ARE the gate's selection logic, so such a diff degrades --affected to
  the FULL battery and prints AFFECTED_FALLBACK reason=runner-changed plus a banner that
  states the expected duration. Registering a new suite is itself such an edit, so a
  REGISTRATION-ONLY diff (nothing but new single-line run_suite registrations for NEW
  suites, each directly below another registration, plus, for each suite the same diff
  registers, its own AFFECTED_*_PATHS block and ALWAYS_ON_SUITES entry)
  takes the bounded selection instead: the run prints AFFECTED_RUNNER_IN_SCOPE
  reason=registration-only and AFFECTED_SUMMARY ... fallback=none. Any other line, in
  either file, keeps the fallback.
  reason=extraction-failed is another cause of the same fallback: a command failed while the
  selection was derived, and the line [affected] <file or label>: on stderr says what to do.
  Preview what any diff selects, running nothing:
      bash scripts/test-all.sh --print-selection
  Scope an edit you have judged safe (selects on the INDEX only, so stage the new
  suite's files too):
      git add <files> && bash scripts/test-all.sh --affected --affected-scope=staged
  TEST_GROUP=affected is a deprecated compat ALIAS of --affected (#8621 — the
  #8591 heuristic selector was folded into the declared-edge axis): it carries
  the same runner-changed fallback and cannot be combined with --affected or --full.

Recovery levers: --full (explicit), SOLEUR_TEST_FORCE_ALL=1 (legacy spelling of
the same intent), SOLEUR_ALLOW_FULL_GATE=1 (names a refusal you mean to bypass),
SOLEUR_AFFECTED_DERIVE_CACHE=0 (bypass the per-worktree derive cache at
.soleur/cache/affected-derive/ — selection is unchanged either way; a run that
consulted it prints AFFECTED_DERIVE_CACHE hits=/misses=/derived=),
SOLEUR_SELECTION_CACHE=0 (bypass the shared tree-keyed --print-selection
snapshot cache at <git-common-dir>/soleur-cache/selection/v1/;
SOLEUR_SELECTION_CACHE_DIR overrides its root).

Run machinery (#8993/#8940): the parent-death watchdog self-terminates an
orphaned run plus its suite children — SOLEUR_TEST_ALL_ALLOW_ORPHAN=1 opts
out (deliberate backgrounding), SOLEUR_TEST_ALL_WD_POLL_S sets its poll
interval (default 1, floor 1). Each suite tees to a per-run scratch log;
non-ok classes copy it under
${SOLEUR_SCRATCH_BASE:-/var/tmp}/soleur-test-all-logs/ and print
log=<path> on the summary line — SOLEUR_TEST_ALL_LOG_DIR relocates it.

Weight drift (#9814): local affected-shaped runs (TEST_TIMING_LOG unset, CI
unset, --affected / the TEST_GROUP=affected alias / the all-group local
default) default TEST_TIMING_LOG
to <log-dir>/suite-timings.tsv and the epilogue compares each ran suite's
local ms against committed scripts/suite-durations*.tsv weights — warn-only
WEIGHT_DRIFT <label> committed=<ms|unmeasured> [basis=floor] local=<ms>
lines when local > 2x committed AND > 10s, WEIGHT_DRIFT_UNAVAILABLE when a
bash-3.2 host writes all-zero elapsed, WEIGHT_DRIFT_LOG <path> trailer.
Caller-set TEST_TIMING_LOG wins; CI never defaults; enumerate/print paths
decline. Lines emit to stdout AND stderr — dedupe when capturing merged.

Enumerate modes die at a hard wall-clock deadline — SOLEUR_ENUM_DEADLINE_S
seconds (default 900); a deleted-cwd walk exits 4, it never spins.
USAGE
      exit 0
      ;;
    *)
      break
      ;;
  esac
  shift
done
if (( _AFFECTED_REQ == 1 && _FULL_REQ == 1 )); then
  echo "ERROR: --affected and --full are mutually exclusive." >&2
  exit 2
fi
if (( $# > 1 )); then
  echo "ERROR: at most one TEST_GROUP positional is accepted (got: $*)." >&2
  exit 2
fi

# Mode resolution. --full raises _FULL_GATE, which arms _diff_touches's
# always-true arm AND the infra registration's run conjunct — an explicit ask
# for the whole battery includes infra.
#
# SOLEUR_TEST_FORCE_ALL is deliberately NOT wired to _FULL_GATE: it is the
# older, narrower "force the relevance gates" spelling, and runner-SUT
# fixtures lean on exactly that narrowness (test-all-infra-coverage-notice
# sets it to pin the relevance-gated batteries ON while it moves ONLY the
# infra variable — a FORCE_ALL that also force-ran infra would collapse the
# very distinction that suite isolates). Under affected mode FORCE_ALL still
# degrades to a full selection via the force-all fallback below; only the
# infra conjunct stays exclusively --full's.
_FULL_GATE=0
if (( _FULL_REQ == 1 )); then
  _FULL_GATE=1
fi
_AFFECTED=0
# TEST_GROUP=affected is no longer a distinct selector (#8621): the #8591
# heuristic was folded into #8322's declared-edge axis after the decline-set
# comparison measured misses on every corpus diff
# (knowledge-base/project/specs/feat-one-shot-8621-converge-selectors/measurements.md).
# The spelling survives as a compat ALIAS of --affected: naming it arms this
# axis exactly like the explicit flag. The positional group is still $1 here
# (TEST_GROUP resolves below); computing the effective group early keeps the
# alias decision ahead of TEST_GROUP's own resolution.
_TG_AFFECTED_ALIAS=0
_aff_group_req="${TEST_GROUP:-${1:-all}}"
if [[ "$_aff_group_req" == "affected" ]]; then
  _TG_AFFECTED_ALIAS=1
  _AFFECTED=1
elif (( _AFFECTED_REQ == 1 )) || { [[ -z "${CI:-}" ]] && (( _FULL_GATE == 0 )); }; then
  _AFFECTED=1
fi

# SCRIPTS_SHARD=k/N partitions the group across CI matrix legs.
#
# UNSET runs the full group. SET-BUT-MALFORMED — including empty or whitespace-only — FAILS
# CLOSED with exit 2, following the TEST_GROUP validation precedent below.
#
# The unset-vs-set-empty distinction is deliberate and is the SAFE direction.
# `SCRIPTS_SHARD: ${{ matrix.shard }}` always resolves to a non-empty value, so an EMPTY value
# under CI means the interpolation broke — a renamed matrix key, a dropped `env:`. Treating
# that as "unset" would make the leg silently re-run the WHOLE group and report green, which
# is the "a leg lost its env" failure this partition must not have. Falling back to running
# NOTHING would be worse still: a required check green over zero coverage.
#
# `${SCRIPTS_SHARD+x}`, not `${SCRIPTS_SHARD:-}`, is what distinguishes unset from set-empty.
_SHARD_K=0
_SHARD_N=0
if [[ -n "${SCRIPTS_SHARD+x}" ]]; then
  _shard_raw="${SCRIPTS_SHARD//[[:space:]]/}"
  # The digits are ENUMERATED rather than ranged, and bounded to 9, for two measured reasons.
  #
  # (a) `[0-9]` inside `[[ =~ ]]` is COLLATION-dependent: under en_US.UTF-8 it matches U+FF11
  #     FULLWIDTH DIGIT ONE. `10#１` is then a fatal arithmetic-expansion error, and bash aborts
  #     the enclosing `if…fi` compound and RESUMES AFTER `fi` with status 0 — `set -uo pipefail`
  #     does not fire, the range check below never runs, and _SHARD_K/_SHARD_N keep their initial
  #     0, which `_shard_selects` reads as "not sharding" and runs the FULL group. Measured:
  #     a fullwidth-digit spec printed `k/N=0/0` and assigned all 375 registrations. A validator
  #     whose whole contract is `exit 2` must not have a fall-through, even a safe-direction one.
  #     An explicit `[0123456789]` cannot be widened by collation; `LC_ALL=C` is NOT usable here
  #     because `[[` is a shell keyword, not a command, so it takes no env prefix.
  # (b) an unbounded run overflows 64-bit: `10#99999999999999999999` wraps, so `1 <= k <= N`
  #     holds for a pair that matches no ordinal.
  if [[ ! "$_shard_raw" =~ ^([0123456789]{1,9})/([0123456789]{1,9})$ ]]; then
    echo "ERROR: SCRIPTS_SHARD must be k/N with 1 <= k <= N (got: '${SCRIPTS_SHARD}')." >&2
    echo "       Unset it to run the full group. A malformed value is never inferred: it fails" >&2
    echo "       closed rather than silently running everything or nothing." >&2
    exit 2
  fi
  _SHARD_K=$(( 10#${BASH_REMATCH[1]} ))
  _SHARD_N=$(( 10#${BASH_REMATCH[2]} ))
  if (( _SHARD_N < 1 || _SHARD_K < 1 || _SHARD_K > _SHARD_N )); then
    echo "ERROR: SCRIPTS_SHARD must be k/N with 1 <= k <= N (got: '${SCRIPTS_SHARD}')." >&2
    echo "       Unset it to run the full group. A malformed value is never inferred: it fails" >&2
    echo "       closed rather than silently running everything or nothing." >&2
    exit 2
  fi
  # Echoed so a leg's resolved assignment is readable in its own CI log, and so the guard can
  # assert N DISTINCT values across N legs — which is what detects a leg that lost its env.
  echo "[shard] SCRIPTS_SHARD resolved k/N = ${_SHARD_K}/${_SHARD_N}"
fi

# Default TMPDIR to /var/tmp (disk-backed) rather than /tmp.
#
# /tmp on this machine class is a ~4 GiB SHARED tmpfs, and parallel worktrees are this
# repo's documented workflow — so two concurrent runs compete for the same RAM-backed
# capacity. The observed failure is a suite TIMEOUT that reads exactly like a real
# regression (documented in-repo for skill-security-scan #4096 and vitest.config.ts
# #3817/#4128), plus abandoned sibling scratch dirs that produced a false RED and a
# blocked tool-output failure. Six separate places in the repo currently DOCUMENT the
# workaround "run with TMPDIR=/var/tmp"; setting it here removes the footgun instead of
# documenting it a seventh time.
#
# Respects an explicit caller value — CI or an operator pinning TMPDIR keeps it.
export TMPDIR="${TMPDIR:-/var/tmp}"

# Session scratch root (#7004): allocate <base>/soleur-run.<pid>.XXXXXXXX under
# the effective TMPDIR's base, export TMPDIR at it so every descendant mktemp
# lands inside the session root, and write .soleur-owned so Reaper 3 and the
# session-start sweep can reclaim a dead run's residue without name heuristics.
# Sourced opportunistically — a missing lib degrades to the pre-#7004 shape,
# never blocks the gate. The EXIT trap at the acquire site gains
# `_soleur_scratch_cleanup` (spliced, not a second trap — ADR-129).
_SCRATCH_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/scratch-root.sh"
if [[ -f "$_SCRATCH_LIB" ]]; then
  # shellcheck source=scripts/lib/scratch-root.sh
  source "$_SCRATCH_LIB" || true
fi
if declare -F soleur_scratch_session_begin >/dev/null 2>&1; then
  soleur_scratch_session_begin "$TMPDIR" || true
fi
declare -F _soleur_scratch_cleanup >/dev/null 2>&1 || _soleur_scratch_cleanup() { :; }
# #9814: opportunistic weight-drift comparator — a missing lib degrades the
# epilogue emit to "no WEIGHT_DRIFT block" (the declare -F gate there), never
# blocks the gate.
_WDRIFT_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/test-weight-drift.sh"
if [[ -f "$_WDRIFT_LIB" ]]; then
  # shellcheck source=scripts/lib/test-weight-drift.sh
  source "$_WDRIFT_LIB" || true
fi
# #8231: the concurrency-lane classifier the parallel scheduler reads per
# suite. Sourced opportunistically like the other optional libs — a missing
# lib degrades the scheduler to serial (the lanes-unavailable fallback arm of
# _pj_resolve_run_mode), never to a guessed classification.
_LANES_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/test-suite-lanes.sh"
if [[ -f "$_LANES_LIB" ]]; then
  # shellcheck source=scripts/lib/test-suite-lanes.sh
  source "$_LANES_LIB" || true
fi
# Hoisted above _provisional_scratch_exit (#14437) so --print-selection (which exits
# early before _run_log_retain / the full EXIT trap) disarms its watchdog cleanly and
# _wd_descendants is already defined when the watchdog subshell fires.
# Explicit init prevents an ambient exported _ENUM_WD_PID env var from signaling an
# arbitrary PID on early exits (e.g. --help).
_ENUM_WD_PID=""
_enum_wd_disarm() {
  if [[ -n "${_ENUM_WD_PID:-}" ]]; then
    kill "$_ENUM_WD_PID" 2>/dev/null || true
    # SIGTERM can be inherited MASKED — the watchdog's TERM trap then never
    # runs and a bare wait would block until the deadline fires (its TERM is
    # blocked too, and the KILL lands on a healthy run mid-trap). Poll ~2s —
    # a live trap exits in ms; a zombie answers kill -0, so it is excluded —
    # then escalate to SIGKILL (reaping direct children first), which no mask stops.
    local _d=0 _wd_kid
    while (( _d < 20 )) \
      && kill -0 "$_ENUM_WD_PID" 2>/dev/null \
      && [[ "$(ps -o stat= -p "$_ENUM_WD_PID" 2>/dev/null)" != Z* ]]; do
      sleep 0.1; _d=$(( _d + 1 ))
    done
    if (( _d >= 20 )) \
      && kill -0 "$_ENUM_WD_PID" 2>/dev/null \
      && [[ "$(ps -o stat= -p "$_ENUM_WD_PID" 2>/dev/null)" != Z* ]]; then
      for _wd_kid in $(pgrep -P "$_ENUM_WD_PID" 2>/dev/null || true); do
        kill -KILL "$_wd_kid" 2>/dev/null || true
      done
      kill -KILL "$_ENUM_WD_PID" 2>/dev/null || true
    fi
    wait "$_ENUM_WD_PID" 2>/dev/null || true
    _ENUM_WD_PID=""
  fi
  return 0
}

# Transitive descendants of the given pids, excluding the watchdog's own
# subtree. `pgrep -P` enumerates ONE generation — a suite's vitest/worker
# grandchildren (or a --print-selection subshell's git/awk children) inherit the
# same pipe/lock fd and would survive a direct-child sweep. Walks the ps table
# once: a pid prints when its ancestor chain reaches a root before reaching the
# excluded pid.
_wd_descendants() {  # _wd_descendants <exclude-pid> <root-pid...>
  local _excl="$1"; shift
  ps -eo pid=,ppid= 2>/dev/null | awk -v roots="$*" -v excl="$_excl" '
    { pp[$1] = $2 }
    END {
      n = split(roots, R, " ")
      for (p in pp) {
        for (a = p; a != ""; a = pp[a]) {
          if (a == excl) break
          for (i = 1; i <= n; i++)
            if (a == R[i] && p != a) { print p; a = ""; break }
        }
      }
    }'
}

# Provisional owner for the window below: the full EXIT trap (which composes this cleanup) is installed ~2900
# lines down, and every early `exit` before it (flag modes, usage errors, a timeout kill) left a marker-only
# root behind -- measured: --enumerate-commands, --list and a bad flag each leaked one per invocation. The
# later trap REPLACES this one and carries the same cleanup (ADR-129: one EXIT trap per shell).
_provisional_scratch_exit() { _soleur_scratch_cleanup || true; _enum_wd_disarm; }
trap _provisional_scratch_exit EXIT

# Pin the #6789 contention instrumentation to /tmp, INDEPENDENTLY of TMPDIR above.
#
# test-contention.sh binds `TC_TMPDIR="${TC_TMPDIR:-${TMPDIR:-/tmp}}"` at SOURCE time, so
# without this line the TMPDIR default above silently repoints it at /var/tmp. That is
# fail-open in the worst way: the lib exists to observe headroom on the /tmp TMPFS, and
# /var/tmp is disk-backed with hundreds of GB free, so every reading would come back
# healthy while the mount it was built to watch went unobserved. Instrumentation aimed at
# the wrong mount is indistinguishable from a healthy mount.
#
# The two settings are deliberately separate and must stay that way (see the
# "RELATIONSHIP TO test-contention.sh" section of scripts/lib/scratch-root.sh): suites get
# a disk-backed scratch dir, the janitor keeps watching the tmpfs.
export TC_TMPDIR="${TC_TMPDIR:-/tmp}"

# Sequential test runner that isolates test suites to avoid Bun's FPE crash
# when running all tests via recursive directory discovery.
# See: knowledge-base/project/learnings/2026-03-20-bun-fpe-spawn-count-sensitivity.md
#
# Per-suite timing: when TEST_TIMING_LOG is set to a writable path, each
# run_suite()/skip_suite() invocation appends "<label>\t<elapsed_ms>[\t<class>]"
# to that path. Field 3 is the labelled class slot: `skip=<reason>` marks a
# counted decline, a bare class (FAIL / KILLED / TRIPWIRE) marks a ran-but-not-ok
# suite — wall-clock is consumed either way — and `tmp_delta=`/`bytes_tmp=` are
# instrumentation, not suite rows. Extension convention (#9814's comparator is
# the first external consumer): new decline classes carry the `^skip=` prefix;
# any other labelled class defaults to "ran". KILLED means signal-shaped and
# UNRESOLVED, not failed (#7424).
# Elapsed time uses bash 5.0+ EPOCHREALTIME (microsecond precision, no
# coreutils dependency, portable across Linux + Homebrew bash on macOS).
# CI runs ubuntu-latest (bash 5.x). macOS default /bin/bash is 3.2 — install
# bash 5 from Homebrew if you need timing locally; otherwise EPOCHREALTIME is
# unset and elapsed_ms computes 0 silently.
#
# Both reads below are `${EPOCHREALTIME:-}`, never bare. This file runs under
# `set -euo pipefail` (line 2), so a BARE read on a shell without the variable
# is an unbound-variable ABORT in run_suite — the runner would die on its FIRST
# suite with no summary, no rc file and no [FAIL], which is exactly the shape
# work/SKILL.md's triage table attributes to a harness REAP, sending the
# operator into a relaunch loop that reproduces it forever. The `*.*` guard
# below only works if the read reaches it. (#7484 review; the same class was
# found and fixed in scripts/lib/test-contention.sh.)

# --- Version Check ---
# Gated on bun being installed so the script runs cleanly in a bun-free
# environment. The parenthetical here used to read "TEST_GROUP=scripts in CI
# omits setup-bun by design"; that is FALSE and has been since #7566 (verified
# 2026-09-17: ci.yml's test-scripts job runs `oven-sh/setup-bun` and names its
# step "bash + python3 + bun"). ci.yml corrected its own copy of the claim
# in-place — "`setup-bun` IS required (#7332)" — and this twin was never swept,
# so the stale sentence survived precisely where a reader of THIS file would
# look. CI is bun-BEARING; the gate below still matters because a developer host
# need not be, and because `command -v` answers a different question either way.
# The node point is unchanged and still true: the scripts shard needs no node
# *version pin* — it uses stock ubuntu-latest node, unpinned, for the one
# `node --test` suite below.
#
# `command -v bun` is NOT a sufficient test for "bun works", and the difference is not cosmetic.
# A version-manager SHIM resolves on PATH while being unable to run: a `mise` shim with no
# version pinned prints `mise ERROR No version is set for shim: bun` to stderr and exits
# non-zero. This file is `set -euo pipefail` (line 2), so the bare `actual=$(bun --version)` was
# an ABORT rather than a skipped check — and it sits ABOVE every registration emit, so the
# observable failure was not a missing warning. It was EVERY invocation of this runner exiting
# rc 1 having emitted nothing, on a host where nothing about the battery was wrong.
#
# WHAT THAT BREAKS. Two consumers fail closed on the `--enumerate` record stream and go red for
# a cause neither can name: `scripts/battery-tag-authorship.test.sh` › the `--enumerate-commands`
# root-set guard (rc AND count) and `plugins/soleur/test/scripts-shard-totality.test.sh` ›
# `enumerate_leg()` (each call runs as a background child whose rc the guard captures via
# per-pid `wait` — a dead child fails its leg row loudly).
# `scripts/lint-orphan-test-suites.sh` › the `--print-suite-globs` derivation is the same
# fail-closed shape on the SIBLING stream and the same prologue window.
#
# SCOPE, stated narrowly on purpose. This guards ONE tool. The prologue above the first
# registration emit still aborts rc-1-with-zero-records if `tr`, `dirname`, `mktemp` or `mkdir`
# fails, and the `dirname` sites do it with no runner-authored stderr at all. `command v as a
# liveness claim` is a repo-wide class (tracked separately); do not read this block as closing
# it. `scripts/orphan-process-reaper.sh` › the `logger` guard is the in-repo reference shape.
#
# The DEGRADED case is reported rather than silently swallowed, and the report carries the exit
# status instead of asserting a cause this code never measured: 126 is a bad interpreter, 127 a
# binary that vanished between `command -v` and the call, 1 a shim refusing. `timeout` and the
# `||` arm are BOTH load-bearing and cover different failures — see the same argument made for
# `crane` further down this file; `|| actual=""` covers a non-zero exit and cannot rescue a shim
# that never returns (a version manager may go to the network to install a missing runtime).
#
# Pinned by scripts/test-all-enumerate-toolchain.test.sh, whose R5 row is what stops this from
# being "fixed" by deleting the check. (#8231)
if [[ -f .bun-version ]]; then
  # `tr` gets the same treatment as `bun` below, for the same reason and one line earlier: a
  # bare command substitution here is an ABORT under `set -e`, above every registration emit.
  expected=$(tr -d '[:space:]' < .bun-version) || expected=""
fi
if [[ -n "${expected:-}" ]] && command -v bun >/dev/null 2>&1; then
  _bun_rc=0
  actual=$(timeout 10 bun --version 2>/dev/null) || _bun_rc=$?
  # Normalise the COMMAND's output, not just the file's: a shim emitting CRLF or a banner line
  # otherwise compares unequal to a byte-identical pinned version and this block emits
  # `Bun 1.3.14 installed, expected 1.3.14` — a warning that contradicts itself.
  actual=$(printf '%s' "${actual:-}" | tr -d '[:space:]') || actual=""
  if [[ -z "$actual" ]]; then
    echo "WARNING: 'bun --version' produced no version (exit ${_bun_rc}); skipping the version check" >&2
  elif [[ "$actual" != "$expected" ]]; then
    # %q, not raw: $actual is PATH-controlled, and a shim can otherwise emit control characters
    # or U+2028 and forge a line shaped like this runner's own status output into a CI log.
    printf 'WARNING: Bun %q installed, expected %q (from .bun-version)\n' "$actual" "$expected" >&2
    echo "Run: bun upgrade" >&2
  fi
fi

# --- Git Hook Isolation ---
# When invoked as a lefthook pre-commit hook, git sets GIT_DIR, GIT_INDEX_FILE,
# and GIT_WORK_TREE in the environment. These override GIT_CEILING_DIRECTORIES
# and cause test-spawned git commands to operate on the parent repo instead of
# their temp directories. Unsetting them restores normal git discovery behavior.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_TEMPLATE_DIR GIT_EXEC_PATH
# Incident-telemetry sandbox belt (#7853). The five chokepoints already export this; a runner is the
# outer boundary, so it sets a default for anything they do not reach -- a suite invoked from a
# third cwd, or one whose runtime loads no preload.
#
# Fail-loud, and both conditions matter. An UNSET root is not a degraded sandbox:
# _incidents_repo_root() walks up to the operator real .claude/.rule-incidents.jsonl. An EMPTY value
# reads as unset to that same function while still looking "set" to any static check for the
# variable name, which is the shape that let two previous per-call-site sweeps report clean while
# they leaked.
# Validate an INHERITED root too, not only one we mint. `[ -z ]` alone lets a NON-ABSOLUTE value
# through, and `_incidents_repo_root()` returns any non-empty value verbatim -- so
# `INCIDENTS_REPO_ROOT=.` resolves to `./.claude/.rule-incidents.jsonl` against the HOOK's cwd,
# i.e. the operator's real ledger for any hook spawned at the checkout root, while every static
# check for the variable's name reports it set. The TS and Python siblings both require an
# absolute path; these shell arms did not.
case "${INCIDENTS_REPO_ROOT:-}" in
  /?*) : ;;                       # absolute inherited root: honour it
  "")  _soleur_inc_sb="$(mktemp -d -t soleur-inc-XXXXXX 2>&1)" || {
         printf "FATAL: could not create an incident-telemetry sandbox: %s\n" "${_soleur_inc_sb}" >&2
         printf "  Refusing to run: an unset INCIDENTS_REPO_ROOT points test telemetry at the\n" >&2
         printf "  operator real .claude/.rule-incidents.jsonl. Check free space on %s.\n" \
           "${TMPDIR:-/tmp}" >&2
         exit 1
       }
       case "${_soleur_inc_sb:-}" in
         /?*) : ;;
         *)   printf "FATAL: mktemp produced a non-absolute sandbox path: %s\n" \
                "${_soleur_inc_sb:-<empty>}" >&2; exit 1 ;;
       esac
       # FAIL LOUD, not `|| true`. `emit_incident` drops a row without a sentinel when its parent
       # dir is missing, so on a full tmpfs every test emit would be silently discarded and any
       # suite asserting on telemetry would fail for an unrelated-looking reason.
       mkdir -p "$_soleur_inc_sb/.claude" || {
         printf "FATAL: could not create %s/.claude\n" "$_soleur_inc_sb" >&2; exit 1
       }
       export INCIDENTS_REPO_ROOT="$_soleur_inc_sb"
       export SOLEUR_TEST_INCIDENT_ROOT="$_soleur_inc_sb"
       _soleur_inc_owned="$_soleur_inc_sb"
       unset _soleur_inc_sb ;;
  *)   printf "FATAL: inherited INCIDENTS_REPO_ROOT is not absolute: %s\n" \
         "$INCIDENTS_REPO_ROOT" >&2
       printf "  A relative root resolves against each hook's cwd, which for a hook spawned at\n" >&2
       printf "  the checkout root IS the operator's real ledger.\n" >&2
       exit 1 ;;
esac

# --- Bare Repo Guard ---
# Bare repos contain stale working-tree files that diverge from HEAD.
# Running tests from a bare root produces phantom failures.
# Use a worktree instead: cd .worktrees/<name> && bash ../../scripts/test-all.sh
if git rev-parse --is-bare-repository 2>/dev/null | grep -c >/dev/null true; then
  echo "ERROR: Cannot run tests from a bare repository root." >&2
  echo "Stale files at the bare root diverge from HEAD and produce phantom test failures." >&2
  echo "Run from a worktree instead: cd .worktrees/<name> && bash ../../scripts/test-all.sh" >&2
  exit 1
fi

# --- Deleted-checkout guard (#8761) -------------------------------------------
# A run whose cwd is deleted — before launch or mid-walk — must fail fast with a
# named error, never spin and never complete `exit 0` over a truncated receipt
# set (two `test-all.sh` processes spun ~97% CPU for ~5h on a deleted worktree).
# The probe is PATH-based on purpose: `[[ -e . ]]`/`[[ -d . ]]`/`stat .` stay
# TRUE on a deleted-but-open cwd (fd-relative stat resolves the retained inode);
# `[[ -d "$PWD" ]]` resolves the path and fails. Emitted to
# stderr AND stdout: an operator-protection signal must reach the harness's
# captured stdout, and the receipt stream is prefix-keyed so a non-record line
# is contract-tolerated. `exit` not `return`: the `_shard_selects` call sites
# are `|| return 0`, so a return is swallowed as non-selection. Residual edge:
# a deleted-then-RECREATED same-path directory keeps `[[ -d "$PWD" ]]` true —
# accepted; the incident shape is a removal that stays removed.
_wt_missing_die() {
  echo "ERROR: working tree missing (deleted worktree?)" >&2
  echo "ERROR: working tree missing (deleted worktree?)"
  # 4 when nothing could have run — enumerate mode executes nothing by
  # definition, and before the first registration in any mode; 3 once the
  # walk has begun in an executing battery, because a mid-run cwd loss leaves
  # coverage unresolved — the contract's 3-shape, not a refusal.
  if (( _ENUMERATE == 1 || ${_shard_ordinal:-0} == 0 )); then exit 4; else exit 3; fi
}
# NOT gated on `git rev-parse --show-toplevel`: a LIVE non-git cwd is a
# legitimate degraded run (test-all-group-affected's undeterminable-diff arms
# require fail-open there); only the path being gone is the refusal condition.
if [[ ! -d "$PWD" ]]; then
  # _soleur_inc_cleanup is not yet defined and the EXIT trap is not yet
  # armed — a refusal here would leak the minted soleur-inc-* sandbox.
  [[ -n "${_soleur_inc_owned:-}" && "$_soleur_inc_owned" == /* ]]     && rm -rf "$_soleur_inc_owned"
  _wt_missing_die
fi
# `10#` and `> 0` mirror the TC_RUNTIME_CEILING_S parse (same file): a bare
# `=~ ^[0-9]+$` accepts `08` (octal literal → `(( ))` errors on it per
# registration, silently killing the graceful layer) and `0` (fires the
# watchdog instantly on every enumerate run). Non-numeric or zero falls back
# to the default — the deadline is the fix, it cannot be disabled.
if [[ "${SOLEUR_ENUM_DEADLINE_S:-}" =~ ^[0123456789]{1,9}$ ]] && (( 10#$SOLEUR_ENUM_DEADLINE_S > 0 )); then
  _ENUM_DEADLINE_S=$(( 10#$SOLEUR_ENUM_DEADLINE_S ))
fi

# --- Enumerate watchdog (#8761) ----------------------------------------------
# The enumerate/print path answers to record-consumers and previously had NO
# wall-clock bound: a run holding a deleted cwd spun ~97% CPU for ~5h on two
# cores. The per-registration deadline in _shard_selects is the graceful first
# line; this subshell is the HARD bound — it ends the run even when control
# flow never advances (a pure-compute spin inside one loop iteration, the
# un-located incident-site class). Pure bash (sleep + kill): timeout(1) is
# absent on stock macOS; the bounded-wait precedent is lib/test-contention.sh's
# _tc_wait_heartbeat's tracked-sleep pattern. Armed HERE — before the preamble
# and the walk, so a wedge anywhere in the enumerate run is bounded; exits
# before the EXIT trap installs rely on the kill -0 poll (~1s) for disarm.
# Residual: flag-parse, the bare-repo rev-parse and the INCIDENTS mktemp sit
# above this line — bounded code, but a wedged-fs hang there is uncovered.
# Disarmed at the single enumerate terminator ([shard] enumerate complete)
# and from the EXIT trap (_enum_wd_disarm) — a terminator-only disarm would
# leak the subshell past _wt_missing_die's exit, this fix's primary path.
#
# DISARM MUST KILL THE WATCHDOG'S CHILD TOO: the sleep inherits the runner's
# stdout, so when a consumer reads the run through $( ) or a pipe, a killed
# subshell whose sleep survives orphaned keeps the write end open and the
# reader blocks for the rest of the deadline — the same "process gone, consumer
# still waits" shape this issue is about. The subshell's TERM trap kills the
# tracked sleep before exiting. The 1s granularity doubles as a parent-liveness
# poll: `kill -0` each iteration exits the watchdog within ~1s of an
# untrappable parent death (SIGKILL/OOM runs no EXIT trap, no disarm), and the
# lstart identity comparison at fire time closes pid-reuse on the kill target.
if (( _ENUMERATE == 1 || _PRINT_SELECTION == 1 )); then
  # Under --print-selection (which exits before the full EXIT trap / _pj_run), trap
  # HUP/INT/TERM to exit immediately so _provisional_scratch_exit runs cleanup and
  # disarms _ENUM_WD_PID on PID-targeted signals too.
  if (( _PRINT_SELECTION == 1 )); then
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
  fi
  _ENUM_TOP_PID=$$
  _ENUM_TOP_LSTART="$(ps -o lstart= -p $$ 2>/dev/null)"
  _ENUM_T0=$SECONDS
  (
    _wd_sleep=""
    # Prefer BASHPID (bash 4+) and fall back to a nested subshell's $PPID for
    # bash 3.2 (stock macOS), matching #9686's _RUN_WD_PID hardening.
    _wd_self="${BASHPID:-}"
    [[ -n "$_wd_self" ]] || _wd_self="$(bash -c 'echo "$PPID"')"
    trap '[[ -n "$_wd_sleep" ]] && kill -TERM "$_wd_sleep" 2>/dev/null || true; exit 0' TERM
    # SIGPIPE must not kill the watchdog mid-fire: the consumer's read end is
    # often already gone on the path that most needs the kill. printf under
    # this trap fails with EPIPE (rc>0) instead of dying.
    trap '' PIPE
    _wd_end=$(( SECONDS + _ENUM_DEADLINE_S ))
    # kill -0 alone answers true for an UNREAPED ZOMBIE parent — the stat
    # check treats a zombie as dead so the poll exits instead of waiting out
    # the deadline on a corpse (ps absent -> empty -> falls back to kill -0).
    while kill -0 "$_ENUM_TOP_PID" 2>/dev/null \
      && [[ "$(ps -o stat= -p "$_ENUM_TOP_PID" 2>/dev/null || true)" != Z* ]] \
      && (( SECONDS < _wd_end )); do
      sleep 1 >/dev/null 2>&1 & _wd_sleep=$!
      wait "$_wd_sleep" 2>/dev/null || true
      _wd_sleep=""
    done
    # The loop exits EITHER on deadline or on parent death — an untrappable
    # parent death (SIGKILL/OOM runs no EXIT trap, no disarm) releases the
    # consumer's pipe here instead of holding it to the deadline.
    if (( SECONDS >= _wd_end )) && kill -0 "$_ENUM_TOP_PID" 2>/dev/null; then
      # Identity before kill: a pid recycled after the parent's death must
      # never take the signal. Fire iff the captured start-time matches; if
      # no baseline was captured (ps absent at arm) or the fire-time read is
      # empty (pid dead or ps broke), fire anyway — the deadline is the
      # contract, and kill on a dead pid is a harmless ESRCH.
      _wd_now="$(ps -o lstart= -p "$_ENUM_TOP_PID" 2>/dev/null || true)"
      if [[ -z "$_ENUM_TOP_LSTART" || -z "$_wd_now" \
          || "$_wd_now" == "$_ENUM_TOP_LSTART" ]]; then
        # Announce FIRST (#8993): emit diagnostics before touching the process tree.
        printf 'ERROR: enumerate deadline exceeded (%ss) — terminating the walk (override: SOLEUR_ENUM_DEADLINE_S)\n' "$_ENUM_DEADLINE_S" >&2 || true
        printf 'ERROR: enumerate deadline exceeded (%ss) — terminating the walk (override: SOLEUR_ENUM_DEADLINE_S)\n' "$_ENUM_DEADLINE_S" || true
        # Fire-phase TERM/HUP trap: if an external signal kills this watchdog while
        # _ENUM_TOP_PID is SIGSTOPped, terminate _ENUM_TOP_PID with SIGKILL so it
        # is never stranded in T state and never wakes to exit 0 or write cache.
        trap 'kill -KILL "$_ENUM_TOP_PID" 2>/dev/null || true; [[ -n "$_wd_sleep" ]] && kill -TERM "$_wd_sleep" 2>/dev/null || true; _soleur_scratch_cleanup || true; exit 0' TERM HUP
        # Freeze _ENUM_TOP_PID BEFORE signaling descendants so a TERM-receptive
        # child (e.g. --enumerate-commands under `|| _aff_enum_rc=$?` or a grep
        # inside process substitution) cannot wake the parent during the 5s grace
        # window to exit 0, commit a truncated selection cache, or disarm this
        # watchdog before descendant SIGKILL completes (#8993, #14437).
        kill -STOP "$_ENUM_TOP_PID" 2>/dev/null || true
        _wd_kids="$(_wd_descendants "$_wd_self" "$_ENUM_TOP_PID" 2>/dev/null | tr ' \t' '\n' | grep -vxF "$_wd_self" || true)"
        for _wd_kid in $_wd_kids; do
          kill -TERM "$_wd_kid" 2>/dev/null || true
        done
        sleep 5 >/dev/null 2>&1 & _wd_sleep=$!
        wait "$_wd_sleep" 2>/dev/null || true
        _wd_sleep=""
        _wd_kids_after="$(_wd_descendants "$_wd_self" "$_ENUM_TOP_PID" 2>/dev/null | tr ' \t' '\n' | grep -vxF "$_wd_self" || true)"
        for _wd_kid in $_wd_kids $_wd_kids_after; do
          kill -KILL "$_wd_kid" 2>/dev/null || true
        done
        # Terminate the SIGSTOPped parent directly with SIGKILL (zero post-deadline
        # execution window, identical on masked or unmasked SIGTERM), then clean up
        # the inherited scratch root.
        kill -KILL "$_ENUM_TOP_PID" 2>/dev/null || true
        _soleur_scratch_cleanup || true
      fi
    fi
  ) &
  _ENUM_WD_PID=$!
fi

# --- Contention instrumentation (#6789) ---
# Observe-only: /tmp headroom, sibling test-all.sh runs resolved to their
# worktrees, and machine pressure. Sourced defensively — a missing or broken
# lib must degrade to a normal run, never block tests. The no-op fallbacks
# below keep every call site total.
_TC_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/test-contention.sh"
if [[ -f "$_TC_LIB" ]]; then
  # shellcheck source=scripts/lib/test-contention.sh
  source "$_TC_LIB" || true
fi
# Guard on tc_acquire AND tc_capacity_line. The single-function form was
# reproduced dying under version skew: a lib that defines tc_acquire but not
# tc_capacity_line (an origin/main-era copy in a mixed checkout, a stale plugin
# cache, a half-reverted worktree) left the stubs uninstalled, and the bare
# top-level `tc_capacity_line >&2` below exited 127 under `set -e` —
#   scripts/test-all.sh: line 814: tc_capacity_line: command not found
# with NO summary, NO rc file and NO [FAIL] line, which is the signature this
# repo documents as "a harness reap, not your diff".
#
# The old parenthetical said tc_acquire is "the LAST-defined function in the
# lib". That was FALSE and had been false on main: tc_epilogue is defined after
# it (941 vs 816 here, 660 vs 569 on main). The all-or-nothing-parse argument it
# rested on is real but covers TRUNCATION only, never skew — so the guard now
# names every function whose absence would abort, rather than one function
# believed to dominate the rest. bash parses a
# sourced file all-or-nothing, so a file truncated at an exact function boundary
# is the only state where an earlier function exists but a later one does not —
# checking the last one closes even that edge. If the lib is absent or failed to
# parse, install no-op stubs for every call site so a broken/missing lib degrades
# to a normal run rather than aborting the suite.
# Checked as a SET, not via a proxy. Guarding on one function treats "the lib
# failed to load at all" as the only failure — true for a missing or truncated
# file, false for VERSION SKEW, which is the live case (an origin/main-era lib in
# a mixed checkout, a stale plugin cache, a half-reverted worktree). Reproduced:
# a lib with tc_acquire but no tc_capacity_line left the stubs uninstalled and
# the bare top-level call below exited 127 with no summary, no rc file and no
# [FAIL] line. The list is asserted against the stub bodies by
# scripts/test-all-capacity-signal.test.sh, so adding a stub without adding its
# name here reds.
_TC_STUBBED_FNS="tc_preamble tc_epilogue tc_tmp_entry_count tc_used_bytes tc_acquire tc_capacity_line"
_tc_lib_incomplete=0
for _tc_fn in $_TC_STUBBED_FNS; do
  declare -F "$_tc_fn" >/dev/null 2>&1 || _tc_lib_incomplete=1
done
if (( _tc_lib_incomplete )); then
  echo "WARNING: contention instrumentation unavailable ($_TC_LIB); continuing without it." >&2
  tc_preamble() { :; }
  tc_epilogue() { :; }
  tc_tmp_entry_count() { printf '0\n'; }
  tc_used_bytes() { printf '0\n'; }
  tc_acquire() { :; }
  # NOT a no-op, unlike its siblings above. Every other stub here degrades an
  # OBSERVATION to a harmless zero; this one degrades an ANSWER, and an answer
  # that silently vanishes is the failure this verdict exists to prevent — a
  # reader who sees no CAPACITY_ line cannot tell "the box is fine" from "the
  # instrument is gone". AC15/M11 pin it.
  tc_capacity_line() { echo '[contention] BANNER CAPACITY_UNKNOWN reason=lib_unavailable'; }
fi

# ADR-133 amendment instrument: bytes held per mount, at RUN boundaries.
#
# WHY BYTES. The per-suite probe records `tmp_delta=<ENTRY COUNT>`, but ADR-133's
# capacity verdict is about BYTES — it explicitly rejected count-based reasoning
# because 4,294 small entries held 160 MB (4.5%) while three trees held 3.1 GiB
# (88%). The quantity the advisory lock exists to protect had never been measured
# by the instrument shipped to measure it.
#
# WHY RUN BOUNDARIES AND NOT PER SUITE. `du` is a RECURSIVE walk, unlike the
# shallow `find -maxdepth 1` the entry-count probe uses. At two edges x ~289
# suites that is ~578 walks per mount over multi-GiB trees — the same
# observer-effect confound that got a background sampler rejected during
# planning. Four walks answer the question ADR-133 actually asks: how many bytes
# did this run hold on each mount. WHICH suite holds them is the coincident-peak
# question, and that belongs to the deferred multi-run experiment.
#
# TWO DIRECTORIES, NEVER SUMMED. TMPDIR is /var/tmp (disk-backed) and TC_TMPDIR
# is /tmp (the 4 GiB tmpfs) — deliberately different mounts. A single number
# spanning both would report health from whichever is roomier, which is
# indistinguishable from a healthy mount.
#
# Gated on TEST_TIMING_LOG — caller-set was opt-in; #9814's default arm also
# arms it on local affected-shaped runs, so the two df probes ride that arm.
_emit_bytes_probe() {
  [[ -n "${TEST_TIMING_LOG:-}" ]] || return 0
  local tmpfs_bytes disk_bytes jobs_field=""
  tmpfs_bytes=$(tc_used_bytes "${TC_TMPDIR:-/tmp}")
  disk_bytes=$(tc_used_bytes "${TMPDIR:-/var/tmp}")
  # #14252: the START row carries the EFFECTIVE pool width (_pj_jobs, settled by _pj_resolve_run_mode:
  # 1 on every serial fallback), never the requested SOLEUR_TEST_JOBS, which lies on a fallback.
  # regenerate-shard-manifest.py refuses to price a window stamped jobs>1. The end row stays unstamped.
  if [[ "$1" == "__run_boundary_start__" ]]; then jobs_field=$'\t'"jobs=${_pj_jobs}"; fi
  printf '%s\t0\tbytes_tmp=%s\tbytes_tmpdir=%s%s\n' \
    "$1" "$tmpfs_bytes" "$disk_bytes" "$jobs_field" >> "$TEST_TIMING_LOG"
}

# --- Relevance predicates (ADR-181) ---
# Sourced at TOP LEVEL, and deliberately NOT defensively, unlike the contention lib above. That
# one is observe-only, so a missing lib must degrade to a normal run. This one DECIDES WHETHER
# SUITES EXECUTE: were it absent and the arrays empty, every gated suite would decline silently
# and the summary would still read green — the exact "green that is not evidence" the gate
# exists to prevent, produced by the gate itself. A missing file is a hard failure.
# --- Repo-write boundary lib (#7652) ------------------------------------------------------
#
# The _REL_LIB class of contract, not the _TC_LIB `|| true` class, and the selection rule is the
# one _REL_LIB's own comment states: a lib that decides whether the gate MEANS ANYTHING is a hard
# failure when missing. Under `|| true`, `_repo_state` would be undefined, return 127 inside
# `if _repo_state_before="$(_repo_state)"` — where `set -e` does not fire — and the run would
# print "the repo-write boundary was not measured (git unavailable at run start)", naming a cause
# it did not measure. That is an AP-021 violation manufactured by the fix for #7652.
#
# `test -f` is checked too, and is not sufficient on its own: it proves a file exists, never that
# it defines what the caller will call. So the named function SET is asserted in the _TC_LIB
# shape, and a STALE lib is NAMED rather than silently narrowing the gate behind a full-width
# claim.
#
# Placed HERE, above `tc_acquire`, deliberately: both suites that drive this runner as their SUT
# splice out everything between that anchor and `tc_epilogue`, and the end block runs under
# `set -u`. A source line below the anchor is deleted in those sandboxes and surfaces as two
# unrelated red suites instead of one honest failure.
_RWB_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/repo-write-boundary.sh"
if [[ ! -f "$_RWB_LIB" ]]; then
  echo "ERROR: missing $_RWB_LIB — the repo-write boundary is undefined." >&2
  echo "Refusing to run: without it this runner cannot tell whether a suite wrote to your" >&2
  echo "repository, and a silent clean claim is worse than no claim." >&2
  echo "" >&2
  echo "  Restore it:  git checkout -- scripts/lib/repo-write-boundary.sh" >&2
  echo "  This runner also runs from lefthook's pre-commit hook. To commit before restoring:" >&2
  echo "    git commit --no-verify     (or)    LEFTHOOK=0 git commit" >&2
  exit 2
fi
# shellcheck source=scripts/lib/repo-write-boundary.sh
source "$_RWB_LIB"
_RWB_MISSING=""
for _rwb_fn in _repo_state repo_boundary_manifest \
               repo_boundary_render_inspected repo_boundary_render_not_inspected \
               repo_boundary_classify repo_boundary_next_action; do
  declare -F "$_rwb_fn" >/dev/null || _RWB_MISSING="$_RWB_MISSING $_rwb_fn"
done
if [[ -n "$_RWB_MISSING" ]]; then
  echo "ERROR: $_RWB_LIB is present but STALE — missing:$_RWB_MISSING" >&2
  echo "Refusing to run: a narrower check beneath a full-width claim is the exact defect the" >&2
  echo "boundary exists to prevent." >&2
  echo "" >&2
  echo "  Restore it:  git checkout -- scripts/lib/repo-write-boundary.sh" >&2
  echo "  To commit before restoring:  git commit --no-verify   (or)   LEFTHOOK=0 git commit" >&2
  exit 2
fi
unset _rwb_fn

_REL_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/test-relevance-paths.sh"
if [[ ! -f "$_REL_LIB" ]]; then
  echo "ERROR: missing $_REL_LIB — the suite relevance predicates are undefined." >&2
  echo "Refusing to run: without them every gated suite would decline silently while the" >&2
  echo "summary still reported green." >&2
  exit 2
fi
# The lists the two declaration libs own must come from them. `declare -p` also answers for a string exported by the
# caller, so one left in a shell would stand in for a suite's declaration, and the derive cache would store the result
# under a key that does not name it. Only these names: suites read other AFFECTED_ variables (AFFECTED_TESTS_SUT).
for _rel_v in $(compgen -v AFFECTED_ || true); do
  case "$_rel_v" in
    *[!A-Za-z0-9_]*) ;;   # bash 3.2 lists exported names that are no identifiers; `unset -v` would fail on one
    AFFECTED_*_PATHS|AFFECTED_CONSUMED_EDGES) unset -v "$_rel_v" ;;
  esac
done
unset -v ALWAYS_ON_SUITES CLOSURE_LEAF_FILES _rel_v
# shellcheck source=scripts/lib/test-relevance-paths.sh
source "$_REL_LIB"

# --- Local infra trigger set (#14381) ----------------------------------------
#
# Degrade toward SELECTING, never refuse (CTO ruling D4): an unreadable list makes
# _infra_trigger_hit answer "hit", so the infra runner is selected and the run goes on.
# The unset first means an exported string cannot stand in for an empty lib, and the
# source sits in an `if` so `set -e` cannot abort on it.
_INFRA_TRIG_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/infra-triggers.sh"
_INFRA_TRIG_OK=0
_infra_trig_cause="source failed"
unset SOLEUR_INFRA_TRIGGER_PATHS
# shellcheck source=scripts/lib/infra-triggers.sh
if [[ -r "$_INFRA_TRIG_LIB" ]] && source "$_INFRA_TRIG_LIB"; then
  if [[ "$(declare -p SOLEUR_INFRA_TRIGGER_PATHS 2>/dev/null)" != "declare -a"* ]]; then
    _infra_trig_cause="not an array"
  elif (( ${#SOLEUR_INFRA_TRIGGER_PATHS[@]} == 0 )); then
    _infra_trig_cause="empty"
  else
    _INFRA_TRIG_OK=1
    for (( _infra_trig_i=0; _infra_trig_i<${#SOLEUR_INFRA_TRIGGER_PATHS[@]}; _infra_trig_i++ )); do
      if [[ ! "${SOLEUR_INFRA_TRIGGER_PATHS[$_infra_trig_i]}" =~ ^[A-Za-z0-9._/-]+$ ]]; then
        _INFRA_TRIG_OK=0
        _infra_trig_cause="entry '${SOLEUR_INFRA_TRIGGER_PATHS[$_infra_trig_i]}' out of charset"
        break
      fi
    done
  fi
fi
if (( _INFRA_TRIG_OK != 1 )); then
  echo "ERROR: scripts/lib/infra-triggers.sh unreadable (${_infra_trig_cause}); selecting the infra runner fail-safe and continuing. Fix the file, or restore it: git checkout origin/main -- scripts/lib/infra-triggers.sh" >&2
fi

# --- Affected-mode declarations (#8322) --------------------------------------
#
# The _TC_LIB class of contract — degrade, never block — and deliberately NOT
# the _REL_LIB class above it. The asymmetry is load-bearing: a missing
# relevance lib declines every gated suite behind a green summary, but a missing
# affected lib cannot, because classification never runs without it — the
# derivation below instead emits AFFECTED_FALLBACK reason=index-missing and
# selects EVERYTHING. Blocking here would make a missing data file a wedge for
# the whole local gate; degrading keeps the gate and loses only the selection.
_AFF_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/test-affected-paths.sh"
_AFF_LIB_OK=0
if [[ -f "$_AFF_LIB" ]]; then
  # shellcheck source=scripts/lib/test-affected-paths.sh
  source "$_AFF_LIB" || true
fi
# Same degrade-never-block class as _AFF_LIB (CTO ruling, #10198): the glob
# shape classifier lives beside the declarations lib and is folded into the
# same gate — a missing helper is `index-missing` (select-all), never a
# rc-127 mid-run abort. The hit arm's `^glob:` branch additionally carries its
# own `declare -F … || return 0` fail-wide guard, because `_diff_touches`
# reaches `_diff_edge_hit` OUTSIDE the `_AFF_LIB_OK` gate for hand-placed
# `^glob:` relevance entries.
_AFF_GLOB_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/affected-glob.sh"
unset -f _affected_glob_split _affected_split 2>/dev/null || true   # an exported function must not stand in for an absent lib
if [[ -f "$_AFF_GLOB_LIB" ]]; then
  # shellcheck source=scripts/lib/affected-glob.sh
  source "$_AFF_GLOB_LIB" || true
fi
if declare -p ALWAYS_ON_SUITES >/dev/null 2>&1 \
   && declare -F _affected_glob_split _affected_split >/dev/null 2>&1; then
  _AFF_LIB_OK=1
fi

# --- Derive-result cache (#9812) --------------------------------------------------
# Same degrade-never-block class as _AFF_LIB above: a missing/broken cache lib leaves
# _affected_classify_cached undefined, _ADC_LIB_OK stays 0, and the selection walk takes the
# plain-classify arm. The lib itself is advisory-only — every failure falls back to a fresh derive.
_ADC_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/test-affected-derive-cache.sh"
_ADC_LIB_OK=0
_ADC_REC=0   # an exported 1 would switch recording on in a run that has no cache lib to reset it
unset -f _affected_classify_cached 2>/dev/null || true   # an exported function must not stand in for an absent lib
if [[ -f "$_ADC_LIB" ]]; then
  # shellcheck source=scripts/lib/test-affected-derive-cache.sh
  source "$_ADC_LIB" || true
fi
if declare -F _affected_classify_cached >/dev/null 2>&1; then
  _ADC_LIB_OK=1
fi

# --- Whole-selection cache (#14437) -----------------------------------------------
# Same degrade-never-block class as _ADC_LIB above: caches clean-tree --print-selection
# --paths=<P> stdout under <git-common-dir>/soleur-cache/selection/v1/. Advisory-only;
# unset -f prevents an exported shell function from faking lib presence.
_SC_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/test-selection-cache.sh"
_SC_LIB_OK=0
_SC_RUNNER="${BASH_SOURCE[0]}"
unset -f _sc_try_serve _sc_store 2>/dev/null || true
if [[ -f "$_SC_LIB" ]]; then
  # shellcheck source=scripts/lib/test-selection-cache.sh
  source "$_SC_LIB" || true
fi
if declare -F _sc_try_serve >/dev/null 2>&1 && declare -F _sc_store >/dev/null 2>&1; then
  _SC_LIB_OK=1
fi

# --- Test group selector ---
# TEST_GROUP partitions the suite list across CI matrix shards. Env var wins
# over positional ($1) so GitHub Actions `env:` blocks and `gh workflow run`
# compose without rewriting the call site. Default `all` preserves byte-
# identical behavior for local invocation and any caller that never set this.
#
#   all      every suite, in original order (no-args default)
#   webplat  only apps/web-platform vitest
#   bun      3 named bun tests + plugins/soleur + blog-link-validation
#   scripts  11 pre-suite bash/python + the plugins/soleur/test/*.test.sh glob (SUITE_GLOBS)
#   scripts-heavy  the four registrations carved out of `scripts` as cost-heaviest, so a
#            dedicated ci.yml matrix can run them apart from the light legs (#8006). Included
#            in `all`, so a local full-gate run covers them unchanged.
#   infra    ONLY the CI-registered apps/web-platform/infra/ runner (#7103 R5(a)).
#            This is the "TEST_GROUP asks" arm of the relevance gate below: an
#            explicit ask bypasses the diff check, so an infra run is reachable
#            without fabricating a diff. It is deliberately NOT part of `all`'s
#            shard set in ci.yml — infra gates through infra-validation.yml there.
#   affected DEPRECATED COMPAT ALIAS of --affected (#8621): resolves to `all`
#            at parse time with the declared-edge affected axis armed — every
#            registration still passes the chokepoint and run_suite declines
#            each suite the diff cannot reach (the counted-decline path, same as
#            skip_suite — declines stay in the denominator). The heuristic
#            group it used to name (#8591) was folded after the decline-set
#            measurement showed misses on every corpus diff. It is NOT a CI
#            group — the matrix keeps running the full shards — and it does not
#            satisfy the ship-time full-gate requirement (ADR-183).
#
# See `.github/workflows/ci.yml` test-{webplat,bun,scripts,scripts-heavy} jobs + the
# synthetic `test` aggregator. See plan
# `knowledge-base/project/plans/archive/20261013-014038-2026-05-12-feat-ci-test-job-speedup-plan.md`.
TEST_GROUP="${TEST_GROUP:-${1:-all}}"
case "$TEST_GROUP" in
  all|webplat|bun|scripts|scripts-heavy|infra|affected) ;;
  *)
    echo "ERROR: TEST_GROUP must be one of: all, webplat, bun, scripts, scripts-heavy, infra, affected (got: $TEST_GROUP)" >&2
    echo "Usage: bash scripts/test-all.sh [all|webplat|bun|scripts|scripts-heavy|infra|affected]" >&2
    echo "   or: TEST_GROUP=<value> bash scripts/test-all.sh" >&2
    exit 2
    ;;
esac

# TEST_GROUP=affected is a compat ALIAS of --affected (#8621: the #8591
# heuristic selector was folded into the declared-edge axis after the
# decline-set measurement — see the _AFFECTED arming above). Naming both
# spellings of the same axis on one invocation is still ambiguous, and --full
# still contradicts either, so those two combinations fail closed with the
# usage-error rc, same class as --affected/--full above. Print/enumerate
# plumbing (--print-selection, --print-affected-set, --paths, --affected-scope)
# is not ambiguous: it composes with the alias exactly as it does with the flag.
if [[ "$TEST_GROUP" == "affected" ]] \
  && (( _AFFECTED_FLAG == 1 || _FULL_REQ == 1 )); then
  echo "ERROR: TEST_GROUP=affected cannot be combined with --affected/--full." >&2
  echo "       TEST_GROUP=affected IS --affected (#8621 alias): run 'bash scripts/test-all.sh --affected'" >&2
  echo "       or the deprecated-compat 'TEST_GROUP=affected bash scripts/test-all.sh' — not both." >&2
  exit 2
fi
# The alias resolves HERE — after the ambiguity refusal above names it, before
# every downstream consumer (--print-selection's TEST_GROUP=all requirement,
# --affected-scope's group check, the want_* predicates, _affected_classify's
# group rung, the pre-pass enumerate child, and the epilogue) — so an alias run
# is byte-identical in shape to an explicit --affected run. _TG_AFFECTED_ALIAS
# (set at the _AFFECTED arming above) carries the memory of the spelling for
# the deprecation note; nothing below may branch on TEST_GROUP=affected
# because it can no longer observe that value.
if [[ "$TEST_GROUP" == "affected" ]]; then TEST_GROUP=all; fi

# --print-selection reports the affected pre-pass, which exists only for
# TEST_GROUP=all and never alongside the class-only enumerate plumbing.
if (( _PRINT_SELECTION == 1 )) && { (( _PRINT_AFFECTED == 1 )) || [[ "$TEST_GROUP" != "all" ]]; }; then
  echo "ERROR: --print-selection needs TEST_GROUP=all and cannot combine with --print-affected-set." >&2
  exit 2
fi

# --paths is print-only. Besides --print-selection it is accepted with --enumerate-commands,
# because the affected pre-pass forwards it to its enumerate child (the child decides the
# relevance-gated DECLINED records, which must read the same named paths as the parent).
# --print-affected-set also raises enumerate, but it ignores the diff, so --paths there is
# refused rather than silently dropped.
if (( _PRINT_PATHS_REQ == 1 && _PRINT_SELECTION == 0 )) \
  && { (( _ENUMERATE == 0 )) || (( _PRINT_AFFECTED == 1 )); }; then
  echo "ERROR: --paths is print-only: it is valid only with --print-selection." >&2
  exit 2
fi

# --affected-scope names WHICH diff an affected axis selects on (#9173). It is
# meaningful only where an affected axis consumes _diff_names — `--affected`
# (explicit or the local default) and `TEST_GROUP=affected` — so the three
# mis-combinations below exit 2 with usage rather than silently scoping a run
# the flag does not describe. `--affected-scope=branch` is the default spelled
# out: accepted on the same axes, identical behaviour.
if (( _AFF_SCOPE_REQ == 1 )); then
  case "$_AFF_SCOPE" in
    branch|staged) ;;
    *)
      echo "ERROR: --affected-scope must be one of: branch, staged (got: $_AFF_SCOPE)" >&2
      echo "Usage: bash scripts/test-all.sh [--affected [--affected-scope=branch|staged]] [all|webplat|bun|scripts|scripts-heavy|infra|affected]" >&2
      exit 2
      ;;
  esac
  if (( _FULL_REQ == 1 )); then
    echo "ERROR: --affected-scope cannot be combined with --full — the whole battery consults no diff." >&2
    echo "       Valid invocations: --affected [--affected-scope=branch|staged] or TEST_GROUP=affected." >&2
    exit 2
  fi
  if [[ "$TEST_GROUP" != "all" ]]; then
    echo "ERROR: --affected-scope scopes an affected selection only; TEST_GROUP=$TEST_GROUP is a different axis." >&2
    echo "       Valid invocations: --affected (explicit or the local default) or TEST_GROUP=affected." >&2
    exit 2
  fi
fi

# --- Subagent full-gate refusal (Item 6 of the 2026-08-11 test-pipeline post-mortem) ---------
# A spawned subagent runs only the suites targeting the files it was given. Three review agents
# running lints and suites concurrently inflated a measurement of the registry mutation battery
# by 1.9x (860 s -> 1675 s): the battery did not get slower, the machine did. A timing figure
# taken under that contention is not a measurement of the code — and this runner now GATES
# suites on measured cost, so a corrupted measurement propagates into what runs at all.
#
# MECHANICAL, not prose. The fan-out instructions in plugins/soleur/skills/{work,review}/SKILL.md
# carry the same rule in English, but a paragraph in a prompt IS agent discretion: a grep
# asserting that paragraph exists certifies the instruction was WRITTEN, never that it was
# obeyed. Those clauses explain this guard; this guard is what enforces it.
#
# It fires HERE — after TEST_GROUP is validated so the message can name it, but before
# tc_acquire and before the first suite — so a refused run costs nothing and never takes the
# advisory lock that a legitimate sibling run is queued on.
# SCRIPTS_SHARD IS SCOPED TO THE TWO SCRIPTS GROUPS, AND SAYS SO LOUDLY (#7902 review).
#
# `_shard_selects` sits at the chokepoint, so it is group-agnostic by construction — with the
# variable set and any other TEST_GROUP it partitions that group too. Measured before this guard
# existed: `TEST_GROUP=bun SCRIPTS_SHARD=2/3` silently ran 7 of ~21 registrations, and
# `TEST_GROUP=infra` hit the zero-assignment refusal with a message about the scripts count that
# made no sense for infra.
#
# CI is unaffected either way — the variable is bound only on ci.yml's test-scripts and
# test-scripts-heavy jobs, which pass `scripts` and `scripts-heavy` positionally (#8006). This
# is for the developer who exports it once and then runs a different group: an explicit refusal
# beats both a confusing exit 2 and a silently sharded gate.
if [[ -n "${SCRIPTS_SHARD+x}" && "$TEST_GROUP" != "scripts" && "$TEST_GROUP" != "scripts-heavy" ]]; then
  echo "ERROR: SCRIPTS_SHARD is set but TEST_GROUP is '$TEST_GROUP'." >&2
  echo "       The partition is scoped to the scripts and scripts-heavy groups; applying it to" >&2
  echo "       another group would silently run a fraction of that group and report success." >&2
  echo "       Unset SCRIPTS_SHARD, or run one of the scripts groups." >&2
  exit 2
fi

# --- Shard-assignment manifest (#8006, ADR-240) --------------------------------
#
# Positional round-robin balances by registration ORDER, not cost: measured on run
# 35840517639 it put 797s of suite time on leg 5/5 against 237s on the best leg. The
# committed manifest scripts/suite-shard-legs.tsv maps label -> leg from CI-measured
# durations (sticky-LPT, regenerated by scripts/regenerate-shard-manifest.py). The
# runner only READS it — computation stays out of the chokepoint, because
# `_shard_selects` sees one registration at a time and can never balance a set it is
# still discovering. That is also why a missing/stale manifest degrades instead of
# failing: coverage never depends on the table being present or current.
#
# ENGAGEMENT IS NARROW. All of: sharding is on (_SHARD_N > 0), TEST_GROUP is one
# of {scripts, scripts-heavy} — each bound to its OWN manifest file
# (suite-shard-legs.tsv for the light group, suite-shard-legs-heavy.tsv for
# heavy; per-group files keep the light table's insertion-stable surface
# untouched when the heavy table regenerates — ADR-240 amendment) — and the
# manifest declares `n` equal to _SHARD_N. Every other shape takes the
# positional path in `_shard_selects` — same behaviour as before manifests
# existed.
#
# SOLEUR_SHARD_MANIFEST (light) / SOLEUR_SHARD_MANIFEST_HEAVY (heavy) override the
# default path so the mutation battery can score fallback behaviour against
# fixture manifests without touching the committed file. `off` disables
# outright. A set-but-empty value, a non-absolute path, or a missing file all
# fail closed: an explicit override that cannot be honoured is a programming
# error, not a degrade. The default path being absent IS a degrade — a fresh
# clone or a mid-rebase checkout must still partition.
_shard_manifest_active=0
# Parallel indexed arrays, not an assoc map (bash 3.2) and NOT a packed-string
# pseudo-map either: a "|label=leg|" blob + `case` glob lookup backtracks over
# ~480 delimiters and measured >2min for one enumerate; a linear array scan
# with literal == is ~1.4s for the same 482x482 workload.
_shard_m_labels=()
_shard_m_legs=()
if (( _SHARD_N > 0 )) && [[ "$TEST_GROUP" == "scripts" || "$TEST_GROUP" == "scripts-heavy" ]]; then
  # The group's own file and its own override variable — bound by name so the
  # validation below can stay a single code path (the variable NAME keeps the
  # error messages naming the variable the caller actually set). The VALUE is
  # bound directly per arm, never via `${!_shard_mvar}` indirection: the
  # shell-trace credential lint reads `${!name}` as a runtime-selected
  # expansion (a credential class) and would put this runner in scope for the
  # xtrace refusal it does not need.
  if [[ "$TEST_GROUP" == "scripts-heavy" ]]; then
    _shard_mvar="SOLEUR_SHARD_MANIFEST_HEAVY"
    _shard_mfile="$(dirname "${BASH_SOURCE[0]}")/suite-shard-legs-heavy.tsv"
    _shard_mset="${SOLEUR_SHARD_MANIFEST_HEAVY+x}"
    _shard_mval="${SOLEUR_SHARD_MANIFEST_HEAVY-}"
  else
    _shard_mvar="SOLEUR_SHARD_MANIFEST"
    _shard_mfile="$(dirname "${BASH_SOURCE[0]}")/suite-shard-legs.tsv"
    _shard_mset="${SOLEUR_SHARD_MANIFEST+x}"
    _shard_mval="${SOLEUR_SHARD_MANIFEST-}"
  fi
  if [[ -n "$_shard_mset" ]]; then
    if [[ "$_shard_mval" == "off" ]]; then
      _shard_mfile=""
    elif [[ -z "$_shard_mval" ]]; then
      echo "ERROR: $_shard_mvar is set but empty." >&2
      echo "       Set it to an absolute manifest path, 'off', or unset it for the" >&2
      echo "       default $_shard_mfile." >&2
      exit 2
    elif [[ "$_shard_mval" != /* ]]; then
      echo "ERROR: $_shard_mvar must be an absolute path" >&2
      echo "       (got: '$_shard_mval') — this runner never normalises cwd." >&2
      exit 2
    elif [[ ! -f "$_shard_mval" ]]; then
      echo "ERROR: $_shard_mvar points at a file that does not exist:" >&2
      echo "       '$_shard_mval'" >&2
      exit 2
    else
      _shard_mfile="$_shard_mval"
    fi
  elif [[ ! -f "$_shard_mfile" ]]; then
    echo "[shard] no ${_shard_mfile##*/} manifest — positional assignment" >&2
    _shard_mfile=""
  fi
  unset _shard_mvar _shard_mset _shard_mval

  if [[ -n "$_shard_mfile" ]]; then
    _shard_mn=""
    while IFS= read -r _mline; do
      case "$_mline" in
        "# n="*) _shard_mn="${_mline#\# n=}"; break ;;
      esac
    done < "$_shard_mfile"
    if [[ ! "$_shard_mn" =~ ^[0123456789]{1,9}$ ]] || (( 10#${_shard_mn} != _SHARD_N )); then
      echo "[shard] manifest n='${_shard_mn:-<none>}' != SCRIPTS_SHARD N=${_SHARD_N} — positional assignment" >&2
    else
      _shard_mcount=0
      while IFS=$'\t' read -r _mlbl _mleg _mrest; do
        case "$_mlbl" in
          "" | "#"*) continue ;;
        esac
        if [[ -n "$_mrest" || ! "$_mleg" =~ ^[0123456789]{1,9}$ ]]; then
          echo "ERROR: ${_shard_mfile}: malformed row '${_mlbl}' — expected 'label<TAB>leg'" >&2
          echo "       with leg an integer in 1..${_shard_mn}. Regenerate:" >&2
          echo "         python3 scripts/regenerate-shard-manifest.py --write" >&2
          exit 2
        fi
        _mleg=$(( 10#${_mleg} ))
        if (( _mleg < 1 || _mleg > _shard_mn )); then
          echo "ERROR: ${_shard_mfile}: '$_mlbl' assigned to leg $_mleg outside 1..${_shard_mn}." >&2
          echo "       Regenerate: python3 scripts/regenerate-shard-manifest.py --write" >&2
          exit 2
        fi
        # Index loop, not `"${arr[@]}"`: an empty array's @-expansion is an unbound-
        # variable death under `set -u` on bash 3.2 (macOS's shipped shell).
        for (( _mdup = 0; _mdup < ${#_shard_m_labels[@]}; _mdup++ )); do
          if [[ "$_mlbl" == "${_shard_m_labels[_mdup]}" ]]; then
            echo "ERROR: ${_shard_mfile}: '$_mlbl' listed twice." >&2
            echo "       Regenerate: python3 scripts/regenerate-shard-manifest.py --write" >&2
            exit 2
          fi
        done
        _shard_m_labels+=("$_mlbl")
        _shard_m_legs+=("$_mleg")
        _shard_mcount=$(( _shard_mcount + 1 ))
      done < "$_shard_mfile"
      _shard_manifest_active=1
      echo "[shard] manifest assignment active: ${_shard_mcount} label(s) from ${_shard_mfile}" >&2
    fi
  fi
  unset _shard_mfile _shard_mn _mline _mlbl _mleg _mrest _mdup _shard_mcount
fi

# THE CARRIER IS CONSUMED HERE, AND MUST NOT BE INHERITED (#7902 review, P1).
#
# `SCRIPTS_SHARD` arrives as a JOB-LEVEL `env:` on ci.yml's test-scripts and
# test-scripts-heavy jobs, so it is in the
# environment of every step AND every descendant process. Four suites registered INTO the scripts
# group spawn a sandboxed copy of this runner with `TEST_GROUP=all` — they would inherit the
# variable, hit the refusal directly above, and exit 2 inside every arm. Measured on
# scripts/test-all-runtime-ceiling.test.sh: 23 passed / 0 failed unset, 8 passed / 15 FAILED with
# SCRIPTS_SHARD=1/3. Two of three legs red => test-scripts red => the required `test` check red.
#
# The decision is already made: `_SHARD_K` and `_SHARD_N` hold it, and nothing below reads the
# variable again (the zero-assignment refusal reports the parsed integers, not the raw value). So
# unset the carrier and let the parsed values speak. This is one edit at the point of coupling
# rather than `env -u SCRIPTS_SHARD` at N call sites, because the next suite that spawns this
# runner would otherwise have to remember — and the four that exist did not.
#
# It also closes a second hole for free: the sandbox builders splice out everything between
# `tc_acquire` and the epilogue, which is where the zero-assignment refusal lives. A sandbox could
# therefore carry the shard FILTER without the REFUSAL and print `0/0 suites passed` at exit 0.
# With the carrier gone, a sandbox is never sharded at all.
#
# Placement is load-bearing: AFTER the group-scope refusal above (which reads
# `${SCRIPTS_SHARD+x}`), never after the parse block — unsetting earlier makes that refusal dead
# code and reopens the silently-sharded-wrong-group case it exists to catch.
#
# `SOLEUR_SHARD_MANIFEST`/`SOLEUR_SHARD_MANIFEST_HEAVY` ride the same rule: the manifest
# is already loaded above, and a battery fixture path into a deleted $WORK must not be
# inherited by a nested runner.
unset SCRIPTS_SHARD SOLEUR_SHARD_MANIFEST SOLEUR_SHARD_MANIFEST_HEAVY

# `TEST_GROUP` rides the same rule (#11939). Env beats the positional (`${TEST_GROUP:-${1:-all}}`),
# so main-health-monitor.yml (step `env:`) and ci.yml (positional) reach this point by different
# channels, and only the env channel left the variable exported: every suite the runner spawned
# inherited `TEST_GROUP=scripts`, and a suite that itself ran a nested `--enumerate-commands` or
# `--print-selection` got a narrowed or refused answer — red under the monitor, green under ci.yml
# on the same SHA. So demote the export attribute: descendants then see the same environment
# whichever channel selected the group. Only the attribute goes; the value stays, so no reader below
# changes (every read is a shell-variable read, and the affected-walk child gets the group as an
# explicit positional). The line sits beside the SCRIPTS_SHARD unset by convention; what is
# load-bearing is that it precedes the first suite spawn. Pinned by
# scripts/test-all-group-affected.test.sh Part C.
export -n TEST_GROUP

# #12013: the pool width is a carrier too. affected-tests.sh (and an operator) request it through
# SOLEUR_TEST_JOBS; this runner reads it once in _pj_resolve_run_mode (a SHELL variable read, which
# `export -n` does not disturb) and no suite it spawns has any use for it. Left exported, a suite
# that runs a nested test-all.sh would inherit a pool request meant for its parent — the
# #11939 class, for a different variable. Pinned by scripts/test-all-parallel-scheduler.test.sh A8.
export -n SOLEUR_TEST_JOBS

# #12013: the provisional-red sidecar path is a carrier of the same kind. affected-tests.sh hands it
# to THIS runner; a suite that runs a nested sandboxed test-all.sh (its fixtures plant FAILs on
# purpose) must never append those to the outer gate's sidecar. The shell variable stays readable
# (`export -n` only demotes it from the environment of what we spawn). Pinned by
# scripts/test-all-parallel-scheduler.test.sh (the demotion count and the nested-runner arm).
export -n SOLEUR_PJ_PROVISIONAL_FILE

# #12013: SOLEUR_PJ_FIFO is read once in _pj_resolve_run_mode (a shell read) and is the OUTER pool's A/B
# control. Left exported, a suite that drives a nested/sandboxed runner (the scheduler suite's arms) would
# inherit the control and run FIFO, turning its backfill arms red and mislabelling the control reading.
export -n SOLEUR_PJ_FIFO

# #14131: ci.yml exports TEST_TIMING_LOG into the step env. Keep the shell variable
# readable by this outer runner while preventing spawned suites (which may invoke a
# nested test-all.sh) from inheriting the path and appending concurrently into the
# outer shard's suite-timings.tsv. Placed before the local weight-drift default so
# test-all-weight-drift.test.sh M6 continues to guard that site independently.
export -n TEST_TIMING_LOG

# `_ENUMERATE == 0` is a genuine exemption, not a hole: this refusal exists because concurrent
# full-gate runs inflate each other's timings, and an enumerate pass starts NO suite and takes
# NO lock, so it can inflate nothing. Without the exemption the shard-totality guard could not
# run from a spawned agent at all.
# Both affected spellings are exempt. `--affected` (#8322) is minutes-scale by
# construction and contends on nothing the full-battery measurement cares about;
# `TEST_GROUP=affected` is its compat alias (#8621) and reaches this guard with
# _AFFECTED already armed. When the `--affected` axis DEGRADES
# to full (undecidable diff, missing index, runner-changed, extraction-failed), the degraded run is
# re-refused post-derivation at the sibling arm — this early site cannot see that
# verdict yet because `_diff_names` does not exist this high in the file.
if (( _ENUMERATE == 0 && _AFFECTED == 0 )) && [[ "${SOLEUR_SUBAGENT:-}" == "1" && "${SOLEUR_ALLOW_FULL_GATE:-}" != "1" ]]; then
  echo "ERROR: refusing a full-gate run — SOLEUR_SUBAGENT=1 is set (TEST_GROUP=$TEST_GROUP)." >&2
  echo "" >&2
  echo "Spawned agents run only the suites targeting the files they were given. Concurrent" >&2
  echo "full-gate runs inflate each other's timings and corrupt the measurement. The lead runs" >&2
  echo "the gate once, after collecting fan-out work." >&2
  echo "" >&2
  echo "Run the affected set — what your diff actually reaches — instead:" >&2
  echo "    bash scripts/test-all.sh --affected" >&2
  echo "or the runner-selected diff scope:" >&2
  echo "    TEST_GROUP=affected bash scripts/test-all.sh" >&2
  echo "or the suite covering your files directly:" >&2
  echo "    bash <path/to/the/suite.test.sh>" >&2
  echo "" >&2
  echo "If you are the lead and this IS the sanctioned gate run, override explicitly:" >&2
  echo "    SOLEUR_ALLOW_FULL_GATE=1 bash scripts/test-all.sh --full" >&2
  # rc 4, deliberately NOT 3. #7424 assigned rc 3 the meaning "a suite was terminated —
  # unresolved, coverage not obtained", and that trichotomy is documented in one-shot/SKILL.md.
  # A refusal is the opposite claim (nothing ran, by design, and nothing is unresolved), so it
  # needs its own code; sharing 3 would make a refused run read as a killed suite. 1 is an
  # ordinary suite failure and 2 is a bad TEST_GROUP, so 4 is the next free value.
  exit 4
fi

# The affected axis is not a shard: selection happens per-registration at the
# run_suite chokepoint via the pre-pass `_aff_sel` map, so under it TEST_GROUP
# stays `all` — the `TEST_GROUP=affected` alias is normalised to `all` at parse
# time (#8621) and these predicates never observe it. Folding a group filter
# into the selection axis would decline whole groups silently (a `bun`-only
# diff would erase every scripts suite without a counted decline), which is
# exactly the "green that is not evidence" shape ADR-181 closes.
want_scripts() { [[ "$TEST_GROUP" == "all" || "$TEST_GROUP" == "scripts" ]]; }
# `scripts-heavy` (#8006): the four registrations carved out as cost-heaviest live under this gate so
# ci.yml's dedicated test-scripts-heavy matrix partitions them by
# scripts/suite-shard-legs-heavy.tsv (a leg may carry several). `all` must
# include them — dropping that arm would silently remove the most expensive suites from
# every full-gate run (ship Phase 4, lefthook, main-health-monitor).
want_scripts_heavy() { [[ "$TEST_GROUP" == "all" || "$TEST_GROUP" == "scripts-heavy" ]]; }
want_bun()     { [[ "$TEST_GROUP" == "all" || "$TEST_GROUP" == "bun" ]]; }
want_webplat() { [[ "$TEST_GROUP" == "all" || "$TEST_GROUP" == "webplat" ]]; }
# `infra` is reachable from `all` (so a default local run covers it when the diff is
# relevant) and from an explicit ask. It is NOT folded into `scripts`: that shard is a CI
# matrix job with no terraform/cloud-init toolchain, and registering an 87-suite runner
# into it would red a required check for want of a binary (#6454's exact shape). Under
# the affected axis it registers too — its own `_infra_in_diff` gate still decides whether it
# actually runs, which is the distinction the group/not_in_diff skip reasons carry.
want_infra()   { [[ "$TEST_GROUP" == "all" || "$TEST_GROUP" == "infra" ]]; }

# --- Run Tests Per Directory ---
failed=0
suites=0
# Beside failed/suites deliberately, and required — but for a different reason
# than an earlier revision of this comment claimed. MEASURED 2026-08-11 (bash
# 5.3.9): with `killed` unset, `set -u` aborts at the FIRST read, which is the
# breakdown gate — ABOVE the terminal marker, not below it — and the run exits
# 1, not 0. So the failure mode is a loud abort with no terminal marker, not a
# silent false green. That shape is what work/SKILL.md reads as "a failure with
# no marker", which sends a reader hunting for [FAIL] lines that do not exist.
killed=0

# Classify a suite's exit code into exactly one of: ok | failed | killed.
#
# `killed` means SIGNAL-SHAPED, not "was killed by <signal>". $? cannot tell a
# signal death from a literal exit(128+N) — `bash -c 'exit 143'` also yields 143
# — so the class is a statement about the SHAPE of the status, and the rendered
# line says so. Naming a cause here would reintroduce, one layer up, the defect
# this whole change exists to remove.
#
# All three guards are load-bearing. Measured 2026-08-10, bash 5.3.9/Linux:
#   kill -l 0   -> "EXIT"  (rc 0)          so `rc > 128` is what excludes rc=128
#   kill -l 32  -> ""      (rc 0)          glibc-internal SIGCANCEL
#   kill -l 33  -> ""      (rc 0)          glibc-internal SIGSETXID
#                                          so `-n "$name"` is what excludes 160/161
#   kill -l 143 -> "TERM"                  it MASKS values > 64
# `kill -l` is therefore NOT a validity oracle. Anyone "simplifying away the
# redundant > 128 check because kill -l already bounds it" breaks the classifier.
#
# The numeric guard closes an INPUT-side false green: without it, `(( rc == 0 ))`
# on "" or " " evaluates TRUE and returns `ok` — the one class that increments no
# counter and emits no warning. Not reachable from today's run_suite (`local rc=0`
# guarantees numeric) but reachable from the suite that certifies this function.
suite_exit_class() {
  local rc="${1-}" name
  [[ "$rc" =~ ^[0-9]+$ ]] || { printf 'failed\n'; return 0; }   # fail CLOSED on a malformed rc
  (( rc == 0 )) && { printf 'ok\n'; return 0; }
  # `<= 192` is a legibility bound and is NOT load-bearing: the call passes
  # `kill -l $(( rc - 128 ))`, so for every rc in 193..255 the operand is 65..127,
  # which kill -l rejects — the `-n "$name"` guard already excludes it. Mutating
  # this to `rc > 128` leaves every table row byte-identical, so no test pins it.
  # It is kept to state the intended domain, not because a row proves it.
  if (( rc > 128 && rc <= 192 )); then
    name=$(kill -l $(( rc - 128 )) 2>/dev/null) || name=""
    [[ -n "$name" ]] && { printf 'killed\n'; return 0; }
  fi
  printf 'failed\n'
}

# Declared wall-clock budgets for suites known to be long. A `case`, not a
# `declare -A`: no initialization ordering to get right, no associative-array
# declaration at the top of a ~1000-line script, and zero churn at the 132
# run_suite call sites. Emits nothing for an undeclared label.
#
# A budget NEVER changes a suite's status or the runner's exit code. It exists so
# that a nine-minute suite is a STATED FACT rather than a surprise — which is the
# attribution half of what a reader needs when a long suite does not come back.
_suite_budget_ms() {
  case "$1" in
    # MEASURED 2026-08-11, both runs completing rc=0 on this 16-core host:
    #   860692ms  as run BY THIS RUNNER (TEST_TIMING_LOG), one sibling worktree
    #             running an individual suite concurrently
    #   1675430ms standalone, with three concurrent agent sessions on the box
    # Load alone moves it 1.9x, so a budget near either figure would fire on
    # ordinary busy runs and become noise. Declared at ~1.5x the HIGHEST observed.
    #
    # NOT derived from the incident's 560931ms: that is elapsed AT THE KILL,
    # roughly two thirds of the way in, so it is a lower bound on the duration
    # and useless as a budget.
    tests/scripts/registry-gate-mutation-battery) printf '2500000\n' ;;
    # #12626 — the three webplat mutation batteries, mirrored from each battery's own
    # WARN-only WALL_BUDGET_S (a budget is a stated fact, never a verdict — the same
    # contract as the batteries' own warn arms). Under VITEST_SHARD these decline via
    # skip_suite and the entries are inert; unset (local full run) they restore the
    # capacity-signal visibility the webplat legs used to carry.
    apps/web-platform/test/approval-guard1-mutation) printf '3000000\n' ;;  # WALL_BUDGET_S=3000
    apps/web-platform/test/destroy-ask-mutation) printf '900000\n' ;;       # WALL_BUDGET_S=900
    # home-census-mutations declares no WALL_BUDGET_S of its own; the always-on arm is
    # the baseline/vacuity/landing/instrument control (the 23-mutant table is reviewer-only
    # behind HOME_CENSUS_MUTATIONS=1). 15 min is a generous bound for that arm.
    apps/web-platform/test/home-census-mutations) printf '900000\n' ;;
    # #12906 — serial, 232 s locally at 1217 assertions (1677 now); a later doubling should be a stated fact.
    apps/web-platform/test/remeasure-sdk-sandbox-network-cache) printf '900000\n' ;;
    *) return 0 ;;
  esac
}

# Declines (ADR-181). Beside failed/killed for the same reason: a suite that was not run
# is not a suite that passed, and the denominator must still account for it.
skipped=0

# Affected-mode state (#8322). A DISTINCT counter, not folded into `skipped`:
# `skipped` carries relevance/incident/not_in_diff declines whose semantics
# ADR-181 already fixed; `_affected_declined` is the selection axis this file
# added, and the epilogue reports it separately so the two decline classes can
# never be summed into one misleading number. `_aff_sel`/`_aff_class` are the
# per-ORDINAL selection and label maps the derivation pre-pass fills;
# `_aff_ready` is the only flag the chokepoint consults, so every unset/empty
# state (full mode, degraded fallback, enumerate) defaults to SELECT — the
# fail-safe direction. Ordinal-indexed, never associative: bash 3.2.
# `_aff_label` is the divergence guard's source of truth: ordinal N must carry
# the same label in the enumerate child and the dispatch walk, else the map is
# shifted and every later selection bit belongs to a different suite.
_affected_declined=0
_aff_ready=0
_aff_fallback=""
_aff_sel=()
_aff_label=()
_aff_cls=()
_aff_edges=()

# --- Shard selection at the registration chokepoint (#7902, #8006) ---------------------------
#
# run_suite() and skip_suite() are the two chokepoints every group registration passes through,
# and EXACTLY ONE of them is called per registration site. A filter placed at both, BEFORE each
# increments `suites`, therefore partitions the group with no registration reachable twice and
# none reachable zero times. Totality is STRUCTURAL, not asserted: every registration receives
# a verdict regardless of how that verdict is computed.
#
# TWO ASSIGNMENT MODES, selected once at parse time (see the manifest block above):
#
#   MANIFEST — when the group's own table (scripts/suite-shard-legs.tsv for `scripts`,
#   suite-shard-legs-heavy.tsv for `scripts-heavy`) is present, declares n == _SHARD_N:
#   each label's leg is a table lookup produced OFFLINE from CI-measured durations
#   (sticky-LPT; scripts/regenerate-shard-manifest.py --group light|heavy). Labels the
#   table does not know fall back to a deterministic cksum hash — coverage and disjointness
#   never depend on the table being complete or current, and inserting a suite moves no
#   existing assignment. This mode is collation-INDEPENDENT: neither the table nor the hash
#   reads registration order.
#
#   POSITIONAL — the original mechanism, still the degrade for every shape the group's
#   manifest does not cover (absent file, n mismatch, an unrelated group,
#   `SOLEUR_SHARD_MANIFEST=off` / `SOLEUR_SHARD_MANIFEST_HEAVY=off`):
#   round-robin over the registration ordinal. It stays ordinal-based rather than hash-based
#   because ~198 registrations are hand-written imperative statements and ~24 name no bash
#   path at all (`python3 -m unittest`, `node --test`) — the ordinal is the one thing every
#   registration provably has, and it already spreads neighbouring (co-located, often slow)
#   suites across legs.
#
# A NON-SELECTION IS NOT A DECLINE. It must not increment `suites`, must not increment
# `skipped`, and must not reach the runtime-ceiling accounting below. A suite this leg was
# never asked to run is not coverage this leg failed to obtain; counting it as one would either
# push every leg to ADR-181's exit 3 (UNRESOLVED) or restate the "green over a battery that
# never ran" defect ADR-181 exists to have closed.
#
# WHICH leg a suite lands on under POSITIONAL mode is LOCALE-DEPENDENT; that it lands on
# exactly one is not. The ordinal comes from registration order, and the glob loop's order is
# shell glob expansion, which collates per LC_COLLATE — measured 2026-09-07, a `_`-prefixed
# filename sorts differently under en_US.UTF-8 than under the runners' C locale, and the two
# orders diverge from index 185. Totality and disjointness hold under ANY order, so this is
# not a correctness problem; it only means positional membership is not portable between
# machines. The manifest removes even that: a tabled label lands on its tabled leg under any
# locale, and a hash fallback is collation-free.
# SCOPE NOTE: this filter lives at the chokepoint, so it is GROUP-AGNOSTIC — with SCRIPTS_SHARD
# set and TEST_GROUP=all it would partition the webplat/bun/infra registrations too. That is not
# reachable today (the variable is bound only on the test-scripts and test-scripts-heavy jobs
# of ci.yml and of main-health-monitor.yml, each alongside its own scripts group), and the name says
# `SCRIPTS_` for that reason. Anyone binding it more widely must revisit this.
_shard_ordinal=0
_shard_assigned=0

_shard_selects() {
  if (( $# < 1 )); then
    echo "ERROR: _shard_selects requires the registration label as an argument." >&2
    echo "       The manifest lookup is keyed on it — a missing argument is a programming" >&2
    echo "       error, not a suite to place." >&2
    exit 2
  fi
  # Deleted-cwd liveness (#8761): the single chokepoint every registration
  # funnels through, in EVERY mode — a checkout deleted mid-walk is caught at
  # the next dispatch rather than completing over a truncated receipt set.
  [[ -d "$PWD" ]] || _wt_missing_die
  # Enumerate-scoped graceful deadline: at the wall the watchdog's 1s poll
  # usually wins the race; this layer's value is the named exit 4 and the
  # registration ordinal when a boundary lands first (the watchdog's signal
  # death carries neither). The watchdog remains the hard bound for a spin
  # that never reaches this check.
  if (( _ENUMERATE == 1 && SECONDS - ${_ENUM_T0:-0} > _ENUM_DEADLINE_S )); then
    echo "ERROR: enumerate deadline exceeded (${_ENUM_DEADLINE_S}s, SOLEUR_ENUM_DEADLINE_S) after ${_shard_ordinal} registrations walked" >&2
    echo "ERROR: enumerate deadline exceeded (${_ENUM_DEADLINE_S}s, SOLEUR_ENUM_DEADLINE_S) after ${_shard_ordinal} registrations walked"
    exit 4
  fi
  local label="$1"
  _shard_ordinal=$(( _shard_ordinal + 1 ))
  if (( _shard_manifest_active == 1 )); then
    # Manifest mode: the leg is a label LOOKUP, not an ordinal function. A label the
    # manifest does not table — a suite added since the last regeneration — hashes
    # onto a leg deterministically (POSIX cksum), so inserting a suite never moves an
    # existing assignment and assignment is collation-independent.
    local _leg=0 _mi
    for (( _mi = 0; _mi < ${#_shard_m_labels[@]}; _mi++ )); do
      if [[ "$label" == "${_shard_m_labels[_mi]}" ]]; then
        _leg=$(( 10#${_shard_m_legs[_mi]} ))
        break
      fi
    done
    if (( _leg == 0 )); then
      _leg=$(( ($(printf '%s' "$label" | cksum | cut -d' ' -f1) % _SHARD_N) + 1 ))
    fi
    if (( _leg != _SHARD_K )); then
      return 1
    fi
    _shard_assigned=$(( _shard_assigned + 1 ))
    return 0
  fi
  if (( _SHARD_N > 0 )) && (( (_shard_ordinal - 1) % _SHARD_N != _SHARD_K - 1 )); then
    return 1
  fi
  _shard_assigned=$(( _shard_assigned + 1 ))
  return 0
}

# Sentinel-prefixed so a consumer can extract the registration list from a stdout stream that
# also carries banners and interstitial prose. A bare label line would be indistinguishable
# from the surrounding noise.
_shard_enumerate_emit() {
  printf 'SUITE_REGISTRATION\t%s\n' "$1"
}

# Emit one SUITE_COMMAND record: label, then the argv verbatim, TAB-delimited.
# Refuses (exit 2) on an element containing a TAB or NEWLINE — see the record contract at the
# --enumerate-commands parse arm. A corrupt record read as a command list is worse than no
# record, because the consumer cannot tell it was corrupted.
_shard_enumerate_command_emit() {
  local label="$1"; shift
  local a
  for a in "$label" "$@"; do
    case "$a" in
      # `$'\t'` and `$'\n'`, NOT `"$(printf '\t')"`: the command-substitution form forks once per
      # argv element per registration. Measured END TO END from a valid repo root, three runs per
      # arm, two trials: 9.48s/9.29s before vs 6.20s/5.70s after, i.e. ~3.1s -> ~2.0s per
      # enumeration. (A micro-benchmark of the `case` alone shows 1.364s vs 0.009s per 2000
      # iterations; that ratio does NOT carry to the whole mode, which is why the figure quoted
      # here is the measured one. An earlier draft of this comment quoted the micro-benchmark and
      # implied ~18s per battery run.) The guard fans out ~35 enumerate children per invocation
      # and the mutation battery invokes the guard once per row (24) plus control.
      *$'\t'* | *$'\n'*)
        printf 'ERROR: --enumerate-commands cannot encode an argv element containing a TAB or NEWLINE (label=%s)\n' "$label" >&2
        exit 2
        ;;
    esac
  done
  printf 'SUITE_COMMAND\t%s' "$label"
  for a in "$@"; do printf '\t%s' "$a"; done
  printf '\n'
}

# One dispatch point per registration function, so each function keeps a single
# enumerate-mode conjunct line, and the mode choice lives here rather than being
# duplicated at both call sites.
_shard_enumerate_dispatch() {
  local label="$1"; shift
  if (( _EMIT_COMMANDS == 1 )); then
    _shard_enumerate_command_emit "$label" "$@"
  else
    _shard_enumerate_emit "$label"
  fi
}

_shard_enumerate_declined_dispatch() {
  if (( _EMIT_COMMANDS == 1 )); then
    _shard_enumerate_declined_emit "$1" "$2"
  else
    _shard_enumerate_emit "$1"
  fi
}

# skip_suite's third positional is a human RERUN string, not argv — a distinct record type so
# a consumer can never parse it as a command.
_shard_enumerate_declined_emit() {
  # Same contract refusal as _shard_enumerate_command_emit: a field-3 rerun
  # string carrying a TAB or NEWLINE corrupts the record for consumers that
  # split on TAB (the affected pre-pass reads field 2 as the label).
  local _e
  for _e in "$1" "$2"; do
    if [[ "$_e" == *$'\t'* || "$_e" == *$'\n'* ]]; then
      printf 'ERROR: --enumerate-commands cannot encode a declined-record field containing a TAB or NEWLINE (label=%s)\n' "$1" >&2
      exit 2
    fi
  done
  printf 'SUITE_COMMAND_DECLINED\t%s\t%s\n' "$1" "$2"
}

run_suite() {
  local label="$1"; shift
  _shard_selects "$label" || return 0
  if (( _ENUMERATE == 1 )); then
    if (( _PRINT_AFFECTED == 1 )); then _affected_emit_receipt "$label" "$@"; fi
    _shard_enumerate_dispatch "$label" "$@"; return 0
  fi
  suites=$((suites + 1))
  # DIVERGENCE GUARD (#8322): `_aff_sel` is keyed on the enumerate CHILD's
  # ordinal stream but indexed by THIS walk's `_shard_ordinal`. The glob loop
  # re-expands SUITE_GLOBS per pass, so a suite file created or deleted between
  # the two walks shifts every later ordinal and would decline suites carrying
  # another suite's bit — silent under-coverage. A label mismatch means the
  # whole map is suspect: drop it (the `:-1` default below then selects
  # everything remaining) and say so loudly — fail toward coverage.
  if (( _aff_ready == 1 )) && [[ "${_aff_label[$_shard_ordinal]:-}" != "$label" ]]; then
    _aff_ready=0
    printf 'AFFECTED_DIVERGENT\tordinal=%d map=%s dispatch=%s\n' \
      "$_shard_ordinal" "${_aff_label[$_shard_ordinal]:-<none>}" "$label"
    echo "[affected] WARN: enumerate/dispatch divergence at ordinal $_shard_ordinal — selection map dropped; every remaining suite runs" >&2
  fi
  # Affected decline (#8322). AFTER `suites++`, so a declined registration stays
  # in the denominator — the ADR-181 argument verbatim, one axis up. AFTER the
  # enumerate dispatch, so the record stream never contains a selection claim
  # the run never exercised. `_aff_sel` is keyed on `_shard_ordinal`, which
  # `_shard_selects` just incremented for this registration; `${...:-1}` makes
  # any gap in the map SELECT rather than decline — the fail-safe direction.
  if (( _aff_ready == 1 )) && [[ "${_aff_sel[$_shard_ordinal]:-1}" == "0" ]]; then
    # skipped + _affected_declined, so the epilogue's skipped term carries the
    # selection declines and _affected_declined stays the per-axis count the
    # field, lever and NOTE read.
    skipped=$((skipped + 1))
    _affected_declined=$(( _affected_declined + 1 ))
    printf '[skip] %s (not-affected — the diff does not reach it)\n' "$label"
    printf '%s\t%d\tskip=not-affected\n' "$label" 0 >> "${TEST_TIMING_LOG:-/dev/null}"
    return 0
  fi
  # --- Runtime ceiling (#7869) ---------------------------------------------
  #
  # Once this run has been executing longer than the ceiling, start no further suite. An
  # orphaned run — one whose session has gone away — otherwise works through its whole suite
  # list holding the repo-global advisory lock, with nobody to read the result.
  #
  # AN EARLY `return`, NOT AN `exit`, AND THAT IS THE WHOLE DESIGN. The lock fd is inherited by
  # suite children (session-state.sh opens it with `exec {fd}>>`; bash sets no CLOEXEC and flock
  # binds to the open file description), so a mid-suite exit would release nothing. Freeing it
  # would mean tearing down descendants, and the only teardown reaching them is a process-group
  # signal — which this runner must not send, because it does not own its group: under lefthook
  # each hook command runs in its own group led by the `sh -c` wrapper lefthook supervises, and
  # under a bare git hook the leader is `git commit` itself. Returning at suite ENTRY sidesteps
  # the question: no suite child is live at that instant, so the ordinary exit closes the fd.
  #
  # THE DECLINE IS COUNTED. `suites` is incremented ABOVE this check, so a declined suite stays
  # in the denominator and is subtracted from the numerator — the terminal marker degrades to
  # `N-k/N` rather than reading a perfect `N/N` over a battery that never ran. ADR-181 records
  # that exact defect for relevance declines ("a green that is not evidence, produced by the very
  # change that added the gate"); an earlier revision of this block reproduced it.
  if (( _CEILING_S > 0 )); then
    local _elapsed_s=$(( "${EPOCHSECONDS:-0}" - _RUN_START_EPOCH ))
    if (( _elapsed_s >= _CEILING_S )); then
      _ceiling_declined=$(( _ceiling_declined + 1 ))
      printf '%s\t%d\tskip=runtime-ceiling\n' "$label" 0 >> "${TEST_TIMING_LOG:-/dev/null}"
      if (( _ceiling_tripped == 0 )); then
        _ceiling_tripped=1
        echo "" >&2
        echo "[contention] BANNER SOLEUR_TEST_ALL_RUNTIME_CEILING elapsed_s=${_elapsed_s} ceiling_s=${_CEILING_S} first_declined=${label} — this run has outlived the ceiling, so it is starting no further suite." >&2
        echo "             A run past the ceiling is treated as having no consumer. It exits 3 (UNRESOLVED): coverage was NOT obtained for the declined suites." >&2
        echo "             Raise TC_RUNTIME_CEILING_S if this run is legitimately long." >&2
      fi
      return 0
    fi
  fi
  # Every decline returned above, and both modes pass this line (#15088).
  _suites_started=$(( ${_suites_started:-0} + 1 ))
  # #8231: parallel mode does NOT execute the suite here. The chokepoint work
  # above (shard selection, the affected decline, the ceiling decline, the
  # `suites` increment) already ran, so population and decline accounting are
  # identical in both modes; what defers is only the suite BODY. The verdict
  # prints at drain, in registration order, through the same _run_suite_verdict
  # the serial path below calls.
  if (( _pj_mode == 1 )); then
    _pj_submit "$label" "$@"
    return 0
  fi
  local tmp_before=""
  if [[ -n "${TEST_TIMING_LOG:-}" ]]; then
    tmp_before=$(tc_tmp_entry_count)
  fi
  # Recorded so the repo-write boundary can NAME the suite in flight when a write happened,
  # instead of reporting "something in this run wrote to your repo" and leaving the reader the
  # same ~330-suite haystack the incident already cost someone once. One assignment per suite;
  # per-suite git snapshots would narrow it further and cost ~660 extra process spawns, which is
  # not worth it for a strictly-narrower answer.
  _repo_last_suite="$label"
  # #7697 — one holder-marker stamp per suite boundary. A waiter staring at
  # the held lock then sees last_suite/progress_epoch advancing (or NOT, which
  # is the wedge signature the heartbeat's holder_progress_age names).
  # Advisory only: silent no-op when the lib is absent or the lock isn't ours.
  if declare -F stamp_lock_holder >/dev/null 2>&1; then
    stamp_lock_holder test-all "last_suite=$label" "suites_done=$_suites_completed"
  fi
  local start="${EPOCHREALTIME:-}"
  echo "--- $label ---"
  # #8940 — tee every suite's combined output into a per-suite file inside the
  # session scratch root. The scratch root is deleted by
  # _soleur_scratch_cleanup at run exit, which is exactly the loss window the
  # issue names; a non-ok classification below copies the file to
  # _durable_log_dir (outside the scratch root) and the summary line prints
  # the durable path. Skipped/declined suites return before this point, so no
  # artifact exists for a suite that never ran. When the scratch lib did not
  # allocate a session root the tee is skipped and the suite runs bare — a
  # missing log store must never change the run itself.
  local _suite_log=""
  if [[ -n "$_suite_log_dir" ]]; then
    local _candidate="$_suite_log_dir/${label//\//__}.log"
    # Probe-create BEFORE teeing: an unwritable log store would leave tee with
    # a dead output, the suite would take SIGPIPE on its first write, and a
    # healthy suite would classify phantom-KILLED (rc 141) with no log at
    # all. A missing store degrades to the unchanged bare-exec path instead.
    if mkdir -p "$_suite_log_dir" 2>/dev/null \
       && : >"$_candidate" 2>/dev/null; then
      _suite_log="$_candidate"
    else
      printf 'WARNING: suite log store unwritable — %s runs without tee capture (#8940)\n' "$label" >&2
    fi
  fi
  # Capture the exit code rather than testing it. `if ! "$@"` is a boolean test:
  # it discards WHICH non-zero the suite returned, which is precisely the
  # information needed to tell a terminated suite from a failed one.
  # PIPESTATUS[0] reads the SUITE's rc through the tee — the pipeline's own rc
  # would be tee's without pipefail. The `||` arm neutralises set -e AND pipefail
  # in one shape; PIPESTATUS inside the `||` operand still names the pipeline.
  local rc=0
  if [[ -n "$_suite_log" ]]; then
    _suite_log_in_flight="$_suite_log"
    "$@" 2>&1 | tee "$_suite_log" || rc=${PIPESTATUS[0]}
  else
    "$@" || rc=$?
  fi
  (( _pj_mode == 0 )) && _provisional_append "$label" "$rc"
  _run_suite_verdict "$label" "$rc" "$start" "$tmp_before" "$_suite_log"
}

# #12013: when affected-tests.sh handed this runner a sidecar (SOLEUR_PJ_PROVISIONAL_FILE), record
# each red the moment it is seen: one `label<TAB>rc<TAB>epoch` line, one short O_APPEND write (atomic).
# The gate reads it only if its budget kills the run, so a red seen before the kill is not reported
# as a deferral. Exactly two callers, one per run mode (_pj_fmt_done for the pool, the serial tail of
# run_suite) so nothing is double-counted; _run_suite_verdict is NOT one (the pool reaches it at
# drain too). `tee -a`, not `>>`: the sidecar path was already proven absolute, regular and writable by the
# test below, and `tee` keeps the single append write; `>> "$f"` would add a site to the
# fixture-relative-assert operand census for a path that census cannot see is already checked. A red that
# finished but was not yet reaped when the budget killed the run is not recorded (lazy reap): that falls
# back to the old deferral, the fail-safe direction. Only the runner's own `failed` class is recorded (a
# named-signal status is unresolved, ADR-177, never a red). An interrupted run (_pj_sig) records nothing. Fail-open by design: a missing/unwritable sidecar changes nothing.
_provisional_append() {  # _provisional_append <label> <rc>
  local f="${SOLEUR_PJ_PROVISIONAL_FILE:-}" rc="${2:-}"
  [[ "$f" == /* && -f "$f" && -w "$f" ]] || return 0
  # An exit status: the bound makes "the writer records only what the reader accepts" hold by construction. It is
  # unreachable today ($? and the worker's rc file are 0..255), so deleting it is an equivalent mutant: kept as
  # defense in depth, not pinned by a row.
  [[ "$rc" =~ ^[0-9]{1,3}$ ]] && (( 10#$rc >= 1 && 10#$rc <= 255 )) || return 0
  # Exactly the runner's own `failed` class (suite_exit_class), so the sidecar and the drain verdict cannot
  # disagree: 128, 193..255 and unnamed signals are reds the drain prints [FAIL] for; a named signal (the
  # `killed` class, e.g. 130/137/143) is unresolved (ADR-177) and is never recorded. rc 0 is `ok`.
  [[ "$(suite_exit_class "$rc")" == failed ]] || return 0
  (( _pj_sig == 1 )) && return 0   # an interrupted run (INT/TERM) records nothing
  printf '%s\t%s\t%s\n' "${1//[[:cntrl:]]/?}" "$(( 10#$rc ))" "${EPOCHSECONDS:-$(date +%s)}" | tee -a -- "$f" >/dev/null 2>&1 || true
  return 0
}

# The post-exec half of run_suite, factored so the serial path and the parallel
# drain render through ONE emitter (#8231). Arguments:
#   $1 label, $2 rc, $3 start ($EPOCHREALTIME at dispatch), $4 tmp_before
#   ("" under parallel — the delta is unattributable whenever a sibling was in
#   flight, so the caller passes the override instead), $5 suite_log,
#   $6 optional tmp_delta override value (e.g. `unattributed`),
#   $7 optional end (parallel passes the reap stamp; serial computes now),
#   $8 optional runner drain signal name (set by _pj_drain when it sent SIGTERM to this live worker).
_run_suite_verdict() {
  local label="$1" rc="$2" start="${3:-}" tmp_before="${4:-}" _suite_log="${5:-}" _tmp_ov="${6:-}" _vend="${7:-}" _runner_drain_sig="${8:-}"
  # An ABORTING classifier is its own degradation and must not be absorbed into
  # the ordinary `failed` bucket: that would make a broken classifier — which can
  # mis-bucket every subsequent suite — indistinguishable from one honest test
  # failure, silently. It is routed to the same fail-closed arm as an
  # unrecognized class so it is counted FAILED and SAID OUT LOUD.
  local status="failed" cls_rc=0
  status="$(suite_exit_class "$rc" 2>/dev/null)" || cls_rc=$?
  if (( cls_rc != 0 )); then
    status="__aborted(rc=$cls_rc)__"
  fi
  case "$status" in
    ok)     ;;
    failed) failed=$((failed + 1)) ;;
    killed) killed=$((killed + 1)) ;;
    # Fail CLOSED. Without this arm an unrecognized class increments NEITHER
    # counter, and `$((suites - failed - killed))` then counts the suite as
    # PASSED — the exact false green this change exists to prevent.
    *)      echo "WARNING: suite_exit_class returned unrecognized class '$status' for rc=$rc (classifier exit=$cls_rc); counting as FAILED." >&2
            status="failed"; failed=$((failed + 1)) ;;
  esac
  # #8940 — retain a non-ok suite's tee'd log OUTSIDE the session scratch
  # root: the scratch root is deleted at run exit, so a failure diagnosis
  # that lives only inside it dies with the run. The durable path is printed
  # on the suite's summary line below via `_log_field`; a suite that never
  # produced output (skipped, declined, stillborn before the tee) has no
  # file and prints no field.
  local _log_field=""
  if [[ "$status" != "ok" && -n "$_suite_log" && -f "$_suite_log" ]]; then
    local _durable_path="$_durable_log_dir/${label//\//__}.log"
    if mkdir -p "$_durable_log_dir" 2>/dev/null \
       && cp "$_suite_log" "$_durable_path" 2>/dev/null; then
      _log_field=" log=$_durable_path"
    else
      # A retention failure must be loud: silently omitting `log=` makes it
      # indistinguishable from "nothing to retain" (#8940's own defect class).
      printf 'WARNING: durable copy failed — %s log only at %s until scratch cleanup (#8940)\n' "$label" "$_suite_log" >&2
    fi
  fi
  # Clear AFTER the retention copy: a TERM in the pipeline→copy window would
  # otherwise lose the just-failed suite's log — the retention arm's exact
  # purpose (#8940). The trap reads this variable, not the local.
  _suite_log_in_flight=""
  # Integer math on EPOCHREALTIME ("seconds.microseconds") avoids a coreutils
  # `date +%N` dependency that macOS lacks. 10# forces base-10 parsing of the
  # microseconds substring (a leading zero would otherwise trigger octal).
  # The `*.*` glob guard rejects bash-3.x values (where EPOCHREALTIME is unset
  # and the captured value is empty or non-dotted) and exits elapsed_ms=0
  # gracefully instead of arithmetic-overflowing on `${start#*.}` returning
  # the whole string.
  local end="$_vend"
  [[ -z "$end" ]] && end="${EPOCHREALTIME:-}"
  local elapsed_ms=0
  if [[ "$start" == *.* && "$end" == *.* ]]; then
    local start_us=$(( ${start%.*} * 1000000 + 10#${start#*.} ))
    local end_us=$(( ${end%.*} * 1000000 + 10#${end#*.} ))
    elapsed_ms=$(( (end_us - start_us) / 1000 ))
  fi
  # Appended as a LABELED trailing field (`tmp_delta=<N>`), never as a bare
  # positional one: field 3 already carries the `FAIL` marker, so an unlabeled
  # append would be positionally ambiguous between the ok and FAIL shapes.
  # Under parallel, a suite whose window intersected another's records
  # `tmp_delta=unattributed` — a machine-global count cannot be attributed to
  # one suite while a sibling ran (AP-021: report only what was measured).
  local tmp_field=""
  if [[ -n "$_tmp_ov" ]]; then
    tmp_field=$'\t'"tmp_delta=$_tmp_ov"
  elif [[ -n "${TEST_TIMING_LOG:-}" && -n "$tmp_before" ]]; then
    tmp_field=$'\t'"tmp_delta=$(( $(tc_tmp_entry_count) - tmp_before ))"
  fi
  # Advisory only: never changes status, never changes the exit code.
  local budget_ms; budget_ms="$(_suite_budget_ms "$label")"
  if [[ -n "$budget_ms" ]] && (( elapsed_ms > budget_ms )); then
    echo "[budget] $label ran ${elapsed_ms}ms against its declared ${budget_ms}ms budget — expected-long suite, declared here so a long run is a stated fact rather than a surprise." >&2
  fi
  # `[ok]` and `[FAIL]` keep their EXACT current text. Every monitor, learning and
  # skill anchored on `^\[FAIL\]` must keep working byte-for-byte; the new class is
  # additive, never a re-spelling of an existing one.
  if [[ "$status" == "ok" ]]; then
    echo "[ok] $label (${elapsed_ms}ms)"
    printf '%s\t%d%s\n' "$label" "$elapsed_ms" "$tmp_field" >> "${TEST_TIMING_LOG:-/dev/null}"
  elif [[ "$status" == "killed" ]]; then
    # A declared budget is named HERE, on the one line where it changes the
    # reading: it tells the reader whether this suite's elapsed time was expected.
    # Without it "560931ms" is a bare number; with it, it is two thirds of a
    # declared 2500000ms budget, i.e. the kill was not this runner running long.
    # OUTSIDE the parenthetical, deliberately. main-health-monitor.yml anchors on
    # the exact shape `(exit=N, signal-shaped 128+n = SIGNAME, Nms)`; putting the
    # budget note inside it makes that grep miss and routes every terminated suite
    # to the generic "did not complete" arm. Measured — this comment exists because
    # the note was first written inside the parens and the monitor went blind.
    local _kb; _kb="$(_suite_budget_ms "$label")"
    local _bnote=""
    [[ -n "$_kb" ]] && _bnote=" This suite declares a ${_kb}ms budget, so compare the elapsed above against it before treating the duration as anomalous."
    local _sig_name; _sig_name="$(kill -l $(( rc - 128 )) 2>/dev/null)" || _sig_name=""
    if [[ -n "$_runner_drain_sig" ]]; then
      echo "[KILLED] $label (exit=$rc, signal-shaped 128+$(( rc - 128 )) = SIG${_sig_name}, ${elapsed_ms}ms) — UNRESOLVED, not a failure: runner received ${_runner_drain_sig} and _pj_drain issued SIGTERM to this live worker (an outer wrapper may also have signalled the process group).${_bnote}${_log_field}" >&2
    else
      echo "[KILLED] $label (exit=$rc, signal-shaped 128+$(( rc - 128 )) = SIG${_sig_name}, ${elapsed_ms}ms) — UNRESOLVED, not a failure: this runner did not measure what terminated it, and exit $rc is also what a suite calling exit($rc) reports.${_bnote}${_log_field}" >&2
    fi
    printf '%s\t%d\tKILLED%s\n' "$label" "$elapsed_ms" "$tmp_field" >> "${TEST_TIMING_LOG:-/dev/null}"
  else
    # rc 97 is the git-location tripwire (#7833), not an assertion failure. It means the runner
    # ABORTED before executing a single test because it started holding GIT_DIR (or a sibling), so
    # this suite's coverage was never obtained and the cause is the ENTRY POINT, not the diff. The
    # bare `[FAIL] <label> (<ms>)` line drops rc entirely, which made a tripwire abort
    # indistinguishable from a failed assertion — the tripwire's own rationale says 97 is
    # "distinctive… attributable at a glance", and that was not true of the one runner in this repo
    # that classifies exit codes.
    if (( rc == 97 )); then
      echo "[TRIPWIRE] $label (rc=97, ${elapsed_ms}ms) — the runner aborted on an inherited git-location environment; its coverage was NOT obtained. Fix the entry point that started it (see the FATAL block above for the exact unset), then re-run. This is not a failing assertion.${_log_field}" >&2
      printf '%s\t%d\tTRIPWIRE%s\n' "$label" "$elapsed_ms" "$tmp_field" >> "${TEST_TIMING_LOG:-/dev/null}"
    else
      echo "[FAIL] $label (${elapsed_ms}ms)${_log_field}" >&2
      printf '%s\t%d\tFAIL%s\n' "$label" "$elapsed_ms" "$tmp_field" >> "${TEST_TIMING_LOG:-/dev/null}"
    fi
  fi
  _suites_completed=$(( _suites_completed + 1 ))
}

# A DECLINE IS A VERDICT, NOT AN ABSENCE (ADR-181).
#
# run_suite increments `suites` on ENTRY, so the older shape — wrapping the call in an `if` and
# echoing a notice on the else branch — silently removed the declined suite from the
# denominator. `N/N suites passed` then read IDENTICALLY whether a suite was deliberately gated
# or had been DE-REGISTERED, and the second is the #3366 class one level up: a suite running in
# zero runners behind a green summary. Counting the decline is what makes those two states
# distinguishable without reading the log body.
#
# A SIBLING of run_suite, deliberately NOT an option on it. scripts/lint-orphan-test-suites.sh
# anchors suite registration on the literal `run_suite ` token, and extracts the registered
# path from COMMAND position (the token after `bash`) on that line — so a
# `run_suite --skip-if-not-relevant "<paths>"` shape would let a path in the predicate list
# satisfy the registration check for a DIFFERENT suite than the one executed, and deleting that
# suite's real registration would still report `orphan test suites: none`. `skip_suite ` cannot
# match `^[[:space:]]*run_suite `, so it is invisible to that anchor by construction.
#
# $1 = label (must match the label the suite would have run under)
# $2 = machine-readable reason  $3 = the exact command that re-runs it
skip_suite() {
  local label="$1" reason="$2" rerun="$3"
  # The IDENTICAL filter run_suite carries, for the reason stated at _shard_selects: both
  # functions increment `suites`, so filtering only one makes per-leg denominators and the
  # epilogue's decline accounting disagree about how many registrations the leg owned.
  _shard_selects "$label" || return 0
  if (( _ENUMERATE == 1 )); then _shard_enumerate_declined_dispatch "$label" "$rerun"; return 0; fi
  suites=$((suites + 1))
  skipped=$((skipped + 1))
  if [[ "$reason" == relevance ]]; then _shard_relevance_declined=$(( ${_shard_relevance_declined:-0} + 1 )); fi
  echo ""
  echo "[skip] $label ($reason)"
  echo "      Nothing in this run is evidence for it. Re-run with:"
  echo "        $rerun"
  echo ""
  # LABELLED trailing field, never a bare positional one: field 3 already carries the `FAIL`
  # marker, so an unlabelled append would be positionally ambiguous across the ok, FAIL and
  # skip shapes. Same reasoning the tmp_delta= field above already applies.
  printf '%s\t%d\tskip=%s\n' "$label" 0 "$reason" >> "${TEST_TIMING_LOG:-/dev/null}"
}

# --- Parallel scheduler state (#8231) --------------------------------------
#
# Declared HERE, at top level and BEFORE the region the runner-SUT suites
# splice wholesale (tc_acquire .. tc_epilogue), for the same reason as the
# ceiling state above: run_suite and the scheduler functions live outside that
# window, so every variable they touch must exist before the window opens or a
# sandbox aborts under `set -u`. Mode resolution happens INSIDE the window
# (after tc_acquire, because the lock verdict is an input), so in a sandbox —
# where the window is replaced and the lock neutered — the defaults below hold:
# serial mode, no pool. The new scheduler suite's own sandbox re-arms it
# explicitly.
_pj_mode=0            # 0 = serial, 1 = parallel
_suites_started=0     # suites this run really started, serial or pool (#15088; read by the last exit arm)
_shard_relevance_declined=0  # THIS LEG's relevance declines; `_relevance_declined` counts the whole group's
_pj_jobs=1            # resolved width
_pj_lock_held=0       # advisory lock actually taken by tc_acquire
_pj_next=0            # next job index (dispatch order == registration order)
_pj_live_n=0          # workers currently in flight
_pj_submitted=0       # jobs the chokepoint handed the scheduler
_pj_rendered=0        # jobs whose verdict was printed at drain
_pj_unaccounted=0     # jobs submitted but never measured (UNACCOUNTED class)
_pj_sig=0             # set by the INT/TERM trap armed with parallel mode
_pj_sig_name=""       # first signal name caught by the parallel INT/TERM trap (empty on torn wait -n)
_pj_fifo=0            # 1 = strict FIFO launch (SOLEUR_PJ_FIFO=1, the A/B control); 0 = conservative backfill
_pj_draining=0        # set once by _pj_drain; until then a parked `*` suite is never released (#12231)
_pj_cap=""            # per-run capture dir for <idx>.out/.err files
_pj_queue=()          # FIFO of unlaunched job indices
_pj_live_pids=()      # pids currently live (kept in sync with _pj_state)
declare -a _pj_pid=() _pj_label=() _pj_tok=() _pj_argvs=() _pj_state=() _pj_star=()
declare -a _pj_rc=() _pj_start=() _pj_end=() _pj_solo=() _pj_tmp0=() _pj_tmpdelta=() _pj_term_by_runner=()
# Width inputs, overridable for host classes the measured defaults misfit.
_PJ_MEM_PER_SUITE_MB="${SOLEUR_TEST_SUITE_MEM_MB:-512}"
[[ "$_PJ_MEM_PER_SUITE_MB" =~ ^[0-9]+$ ]] && (( 10#$_PJ_MEM_PER_SUITE_MB >= 64 )) || _PJ_MEM_PER_SUITE_MB=512
_PJ_MEM_PER_SUITE_MB=$(( 10#${_PJ_MEM_PER_SUITE_MB} ))
_PJ_HARD_CAP="${SOLEUR_TEST_JOBS_CAP:-8}"
[[ "$_PJ_HARD_CAP" =~ ^[0-9]+$ ]] && (( 10#$_PJ_HARD_CAP >= 1 )) || _PJ_HARD_CAP=8
_PJ_HARD_CAP=$(( 10#${_PJ_HARD_CAP} ))

# --- Parallel scheduler functions --------------------------------------------
#
# THE DESIGN IN ONE SENTENCE: only suite-body execution is concurrent;
# accounting, classification, printing, the terminal marker and the exit
# contract stay serial and in registration order.
#
# run_suite's chokepoint stays exactly where it was — _shard_selects, the
# affected and ceiling declines, the `suites` increment — so the suite set is
# derived from the existing registration source by construction. What defers
# under _pj_mode==1 is only `"$@"`: each registration becomes a job with an
# index, a token set from scripts/lib/test-suite-lanes.sh, and a capture file
# pair. The launcher (_pj_fill) walks the queue in registration order and starts a
# job while (a) the pool has a free slot, (b) no token intersects a live job's set
# and (c) none intersects a job still queued ahead of it (backfill; strict FIFO under
# SOLEUR_PJ_FIFO=1) — `*` intersects everything, so a `*` job runs alone: the backfill pass parks it
# and releases it at the drain (see _pj_fill).
# `wait -n -p` reaps in completion order; every verdict prints at drain in index
# order through _run_suite_verdict, so [ok]/[FAIL]/[KILLED]/[TRIPWIRE]/[skip] lines,
# TEST_TIMING_LOG rows and the terminal marker are produced by the same code as
# the serial path.

_pj_say_serial() {  # _pj_say_serial <reason> — one announced fallback line.
  printf '[parallel] serial fallback — reason=%s. Rerun serial explicitly with SOLEUR_TEST_JOBS=1 or --jobs=1.\n' "$1" >&2
}

_pj_resolve_run_mode() {
  _pj_mode=0
  # SOLEUR_PJ_FIFO=1 restores the strict FIFO launch order this runner had before backfill (#12013). It is
  # read once, here, and is the A/B control of the measurement; documented in this runner's header only.
  _pj_fifo=0
  [[ "${SOLEUR_PJ_FIFO:-}" == "1" ]] && _pj_fifo=1
  local want="${_JOBS_REQ:-${SOLEUR_TEST_JOBS:-}}"
  # THE DEFAULT. Unset resolves to serial — the explicit, measured choice:
  # parallel ships opt-in (the #7376 interference diagnosis closed 2026-10-20; the
  # default stays serial until flipping it is decided separately — see the runbook
  # and the ADR-242 #12013 amendment). No banner:
  # a default must not read as a degraded arm.
  [[ -z "$want" ]] && return 0
  # Validation binds everywhere the knob is read — even enumerate/print paths —
  # because a malformed value is a bad invocation, not a mode request.
  if [[ "$want" != "auto" && ! "$want" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: --jobs/SOLEUR_TEST_JOBS must be 'auto' or a positive integer (got: '${want//[[:cntrl:]]/?}')." >&2
    echo "       Unset it for serial, or use 1 for an explicit serial request." >&2
    exit 2
  fi
  # Enumerate/print paths never execute a suite — resolve silently.
  (( _ENUMERATE == 1 || _PRINT_SELECTION == 1 )) && return 0
  # Fallback precedence — the FIRST matching condition names the banner.
  if [[ "$want" != "auto" ]] && (( 10#$want == 1 )); then return 0; fi  # explicit serial, silent
  if (( BASH_VERSINFO[0] < 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] < 1) )); then
    _pj_say_serial "bash<5.1 (wait -n -p unavailable)"; return 0
  fi
  if ! declare -F lane_tokens_for >/dev/null 2>&1 || ! declare -F lane_tokens_has_star >/dev/null 2>&1; then
    _pj_say_serial "lane-table-unavailable (scripts/lib/test-suite-lanes.sh)"; return 0
  fi
  # Under CI (truthy CI=true or CI=1 — never falsy CI=false/CI=0), each matrix
  # shard runs on an isolated ephemeral runner VM where tc_acquire intentionally
  # skips the cross-worktree advisory lock (LOCK_SKIPPED_CI, ADR-133 Decision 3).
  # Honor SOLEUR_DISABLE_SESSION_STATE=1 uniformly in both local and CI runs
  # (matching tc_acquire's precedence in scripts/lib/test-contention.sh).
  if (( _pj_lock_held != 1 )) && [[ ( "${CI:-}" != "true" && "${CI:-}" != "1" ) || "${SOLEUR_DISABLE_SESSION_STATE:-}" == "1" ]]; then
    _pj_say_serial "lock-not-held (the advisory lock was skipped, unavailable or contended)"; return 0
  fi
  local nproc_v mem_mb per_cap ceiling width
  nproc_v="$(nproc 2>/dev/null || echo 1)"; [[ "$nproc_v" =~ ^[0-9]+$ ]] || nproc_v=1
  mem_mb="$(awk '/^MemAvailable:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || true)"
  [[ "$mem_mb" =~ ^[0-9]+$ ]] || mem_mb=1024
  per_cap=$(( mem_mb / _PJ_MEM_PER_SUITE_MB )); (( per_cap < 1 )) && per_cap=1
  ceiling=$(( nproc_v < per_cap ? nproc_v : per_cap ))
  (( ceiling > _PJ_HARD_CAP )) && ceiling=$_PJ_HARD_CAP
  (( ceiling < 1 )) && ceiling=1
  if [[ "$want" == "auto" ]]; then
    width=$ceiling
  else
    width=$(( 10#$want ))
    if (( width > ceiling )); then
      printf '[parallel] NOTE: requested jobs=%s exceeds measured capacity %s (nproc=%s, avail_mem_mb=%s, per_suite_mb=%s, cap=%s) — clamped.\n' \
        "$want" "$ceiling" "$nproc_v" "$mem_mb" "$_PJ_MEM_PER_SUITE_MB" "$_PJ_HARD_CAP" >&2
      width=$ceiling
    fi
  fi
  if (( width <= 1 )); then _pj_say_serial "width-1 (measured capacity leaves one slot)"; return 0; fi
  # Capture store. The session scratch root is preferred (auto-cleaned); a
  # mktemp fallback is retained+cleaned by _pj_retain in the EXIT trap path.
  _pj_cap=""
  if [[ -n "${_suite_log_dir:-}" ]]; then
    _pj_cap="$_suite_log_dir/pool"
  else
    _pj_cap="$(mktemp -d "${TMPDIR%/}/soleur-pool.XXXXXXXX" 2>/dev/null || true)"
  fi
  if [[ -z "$_pj_cap" ]] || ! mkdir -p "$_pj_cap" 2>/dev/null; then
    _pj_cap=""
    _pj_say_serial "capture-dir-unwritable"
    return 0
  fi
  _pj_jobs=$width
  _pj_mode=1
  # A signal must stop dispatch and drain or reap the pool — armed only when
  # parallel engages so the serial path's signal behaviour is unchanged.
  # Lock first-signal capture so a second signal arriving mid-drain cannot
  # overwrite the signal name between RUNNER_SIGNAL_DRAIN and verdict render.
  _pj_sig_name=""
  trap '_pj_sig=1; : "${_pj_sig_name:=SIGINT}"' INT
  trap '_pj_sig=1; : "${_pj_sig_name:=SIGTERM}"' TERM
  printf '[parallel] mode engaged — width=%s (nproc=%s, avail_mem_mb=%s, per_suite_mb=%s, cap=%s). SOLEUR_TEST_JOBS=1 or --jobs=1 forces serial.\n' \
    "$width" "$nproc_v" "$mem_mb" "$_PJ_MEM_PER_SUITE_MB" "$_PJ_HARD_CAP" >&2
  return 0
}

_pj_fmt_done() {  # _pj_fmt_done <idx> — the live reap line (#12013), one writer for all three reap sites.
  # The drain replays [ok]/[FAIL]/[KILLED] in registration order, so this stderr line is the only
  # thing a poller sees while the pool runs. It carries the suite's wall time and, for a non-zero rc,
  # a marker saying it is NOT the verdict: the drain's text is authoritative (ADR-177 — a 128+n rc is
  # unresolved, and a real-git suite can go red only under load). The text is deliberately not
  # `[FAIL]`/`[ok]`/`[KILLED]`: those prefixes are parsed by monitors and by battery-refusal-wait.sh.
  local j="$1" rc="${_pj_rc[$1]:-}" ms="" note="" s="${_pj_start[$1]:-}" e="${_pj_end[$1]:-}"
  # Same integer arithmetic as run_suite's elapsed_ms (10# defeats octal on a leading zero; the *.*
  # guard skips bash<5, where EPOCHREALTIME is unset, rather than overflowing).
  if [[ "$s" == *.* && "$e" == *.* ]]; then
    ms=$(( ( (${e%.*} * 1000000 + 10#${e#*.}) - (${s%.*} * 1000000 + 10#${s#*.}) ) / 1000 ))
  fi
  # Same classifier the drain verdict and the provisional-red sidecar use, so the three can never disagree:
  # only a NAMED signal exit (the `killed` class) is "unresolved"; 128 and 193..255 are plain failures.
  if [[ "$rc" =~ ^[0-9]+$ ]] && [[ "$(suite_exit_class "$rc")" == killed ]]; then
    note=" — signal-shaped, unresolved until drain"
  elif [[ "$rc" != 0 ]]; then
    note=" — provisional, verdict at drain"
  fi
  printf '[run] %s done (rc=%s%s)%s\n' "${_pj_label[j]//[[:cntrl:]]/?}" "$rc" "${ms:+, ${ms}ms}" "$note" >&2
  _provisional_append "${_pj_label[j]}" "$rc"
}

_pj_launchable() {  # _pj_launchable <idx> — free slot AND no token conflict vs the live set. FIFO-only form (SOLEUR_PJ_FIFO=1): the backfill pass in _pj_fill carries this rule inline.
  local idx="$1"
  (( _pj_live_n >= _pj_jobs )) && return 1
  local j
  for (( j = 0; j < _pj_next; j++ )); do
    [[ "${_pj_state[j]:-}" == "live" ]] || continue
    lane_tokens_conflict "${_pj_tok[idx]}" "${_pj_tok[j]}" && return 1
  done
  return 0
}

_pj_launch() {
  local idx="$1"
  _pj_tmp0[idx]="$(tc_tmp_entry_count 2>/dev/null || echo 0)"
  # `( exec "$@" )` — the exec is load-bearing: a backgrounded brace group
  # keeps the PARENT's argv, so every worker would read as a sibling
  # test-all.sh run to other worktrees' sibling census, --capacity and the
  # ADR-196 refusal. exec'd, /proc/<pid>/cmdline carries the suite argv.
  # stdout and stderr are captured separately so the replay puts each byte
  # back on the fd the suite wrote it to.
  eval "( exec bash -c 'rcf=\"\$1\"; shift; \"\$@\"; _wrc=\$?; printf %s \"\$_wrc\" >\"\$rcf\"; exit \"\$_wrc\"' _ \"${_pj_cap}/${idx}.rc\" ${_pj_argvs[idx]} ) >\"${_pj_cap}/${idx}.out\" 2>\"${_pj_cap}/${idx}.err\" &"
  _pj_pid[idx]=$!
  _pj_state[idx]=live
  _pj_start[idx]="${EPOCHREALTIME:-}"
  if (( _pj_live_n == 0 )); then
    _pj_solo[idx]=1
  else
    _pj_solo[idx]=0
    local j
    for (( j = 0; j < _pj_next; j++ )); do
      [[ "${_pj_state[j]:-}" == "live" ]] && _pj_solo[j]=0
    done
  fi
  _pj_live_n=$(( _pj_live_n + 1 ))
  _pj_live_pids+=("${_pj_pid[idx]}")
  printf '[run] %s started (pid=%s)\n' "${_pj_label[idx]}" "${_pj_pid[idx]}" >&2
}

_pj_fill() {  # launch what may launch, in registration order (conservative backfill; strict FIFO under SOLEUR_PJ_FIFO=1)
  if (( _pj_fifo == 1 )); then
    while (( ${#_pj_queue[@]} > 0 )); do
      _pj_launchable "${_pj_queue[0]}" || return 0
      local idx="${_pj_queue[0]}"
      _pj_queue=("${_pj_queue[@]:1}")
      _pj_launch "$idx"
    done
    return 0
  fi
  # Backfill (#12013). One pass over the queue in registration order, so the head is always the first
  # candidate and a token-ready head is never delayed by an independent stream. A candidate launches iff
  #   (i)   a slot is free,
  #   (ii)  its tokens conflict with no LIVE suite  (live_tok: the union of the live suites' token sets),
  #   (iii) its tokens conflict with no suite still QUEUED ahead of it  (skip_tok: the union of the token
  #         sets of earlier candidates that stayed queued), so order among conflicting suites is preserved.
  # `*` conflicts with everything, so a `*` job must run alone. It is PARKED (#12231): a parked `*` is
  # invisible to backfill until the drain (it joins neither live_tok nor skip_tok, and sets no any_q), so its
  # registration position delays nothing, and it is released only when the pool is empty after the pass.
  # "Is a star" is decided ONCE, at submit, by lane_tokens_has_star (the tokenizer lane_tokens_conflict uses), and
  # read here from _pj_star[idx]. Ordering: suites that share a token keep registration order; a `*` is exclusive
  # but ordered LAST, in registration order among the `*` jobs. The release is one step after the pass: with
  # _pj_draining set (by _pj_drain), an empty pool and a non-empty rest, the head of rest launches. Invariant: if
  # _pj_live_n is 0 after the pass, rest holds only parked `*` jobs (a parked star joins neither live_tok nor
  # skip_tok, so on an empty pool the first non-`*` candidate always launches); launching the head of a pool-empty
  # queue is legal in any case. One `*` is released per fill: the next reap's fill releases the next, and after a
  # torn reap (which never fills) the drain loop's own fill does. A fill has no _pj_sig check, so a reap fill can
  # still release a star after the interrupt flag is set; _pj_drain's signal branch then TERMs it, as for any suite
  # (accepted edge, CTO ruling). A star is registered before the runtime ceiling may lapse but starts at the end of
  # the run, so the ceiling (checked at registration only) does not hold it back. Registration, render order and
  # verdicts are untouched (only launch timing moves). With any_q now set only by non-`*` candidates, `any_q == 0`
  # is also what skips lane_tokens_conflict when nothing is queued ahead.
  # lane_tokens_conflict stays the only comparison. A launch cannot unblock an earlier skipped candidate (it only
  # adds to the live set), so one pass is complete; the work per call is linear in the queue, not quadratic.
  (( ${#_pj_queue[@]} > 0 )) || return 0
  local live_tok="" skip_tok="" any_q=0 j idx tok ok
  local -a rest=()
  for (( j = 0; j < _pj_next; j++ )); do
    [[ "${_pj_state[j]:-}" == "live" ]] && live_tok+=" ${_pj_tok[j]}"
  done
  for idx in "${_pj_queue[@]}"; do
    if (( _pj_live_n >= _pj_jobs )); then rest+=("$idx"); continue; fi
    tok="${_pj_tok[idx]}"; ok=1
    if (( ${_pj_star[idx]:-1} == 1 )); then
      rest+=("$idx"); continue   # parked until the drain (see the comment above)
    fi
    lane_tokens_conflict "$tok" "$live_tok" && ok=0
    if (( ok == 1 && any_q == 1 )) && lane_tokens_conflict "$tok" "$skip_tok"; then ok=0; fi
    if (( ok == 1 )); then
      _pj_launch "$idx"
      [[ " $live_tok " == *" $tok "* ]] || live_tok+=" $tok"
    else
      rest+=("$idx"); any_q=1
      # Append-only union, de-duplicated by whole token SET (a set already present as a word-bounded run is not
      # appended again), so repeated identical sets do not grow the string that lane_tokens_conflict re-splits on
      # every call. A multi-token set is appended whole: dedupe never drops a word, so no decision changes.
      [[ " $skip_tok " == *" $tok "* ]] || skip_tok+=" $tok"
    fi
  done
  if (( _pj_draining == 1 && _pj_live_n == 0 && ${#rest[@]} > 0 )); then
    _pj_launch "${rest[0]}"
    rest=("${rest[@]:1}")
  fi
  if ((${#rest[@]})); then _pj_queue=("${rest[@]}"); else _pj_queue=(); fi
}

_pj_reap() {  # reap ONE completed worker; returns 1 when nothing live/observeable.
  (( _pj_sig == 1 )) && return 1
  (( _pj_live_n == 0 )) && return 1
  local rp="" rc=0
  wait -n -p rp -- "${_pj_live_pids[@]}" || rc=$?
  if [[ -z "${rp:-}" ]]; then
    # A completed child can leave the job table before wait -n reaches it —
    # "wait: <pid>: no such job" with an empty -p var, and -p may leave rp
    # UNSET (the ${rp:-} form is load-bearing). The sidecar .rc the worker
    # writes is the second channel: it exists for natural completions even
    # when the reap path is torn. Signal-killed workers write nothing and
    # still render through their wait status.
    local j found=0
    for (( j = 0; j < _pj_next; j++ )); do
      [[ "${_pj_state[j]:-}" == "live" && -f "${_pj_cap}/${j}.rc" ]] || continue
      _pj_rc[j]="$(<"${_pj_cap}/${j}.rc")"
      _pj_end[j]="${EPOCHREALTIME:-}"
      _pj_tmpdelta[j]=unattributed
      _pj_state[j]=done
      _pj_live_n=$(( _pj_live_n - 1 ))
      local _np=() _p
      for _p in "${_pj_live_pids[@]}"; do [[ "$_p" != "${_pj_pid[j]}" ]] && _np+=("$_p"); done
      if ((${#_np[@]})); then _pj_live_pids=("${_np[@]}"); else _pj_live_pids=(); fi
      _pj_fmt_done "$j"
      found=1
    done
    (( found == 1 )) && return 0
    # rc 127 + empty pid var = job table empty (not a suite's own exit 127).
    # 128+N + empty pid var = the PARENT was signalled — no child was reaped,
    # so rendering it as a suite's signal shape would be mimicry (ADR-187 §2).
    (( rc == 127 )) || _pj_sig=1
    return 1
  fi
  local j
  for (( j = 0; j < _pj_next; j++ )); do
    [[ "${_pj_state[j]:-}" == "live" && "${_pj_pid[j]:-}" == "$rp" ]] && break
  done
  if (( j >= _pj_next )); then
    # A reaped pid the map does not contain — refuse rather than guess which
    # suite produced it; misattribution is the worse class.
    printf 'WARNING: reaped unknown worker pid %s (rc=%s) — counted UNACCOUNTED.\n' "$rp" "$rc" >&2
    _pj_unaccounted=$(( _pj_unaccounted + 1 ))
    return 0
  fi
  _pj_rc[j]=$rc
  _pj_end[j]="${EPOCHREALTIME:-}"
  _pj_tmpdelta[j]=$(( $(tc_tmp_entry_count 2>/dev/null || echo 0) - ${_pj_tmp0[j]:-0} ))
  _pj_state[j]=done
  _pj_live_n=$(( _pj_live_n - 1 ))
  local np=() p
  for p in "${_pj_live_pids[@]}"; do [[ "$p" != "$rp" ]] && np+=("$p"); done
  if ((${#np[@]})); then _pj_live_pids=("${np[@]}"); else _pj_live_pids=(); fi
  _pj_fmt_done "$j"
  _pj_fill
  return 0
}

_pj_submit() {  # _pj_submit <label> <argv...> — the run_suite dispatch under parallel mode.
  local label="$1"; shift
  local idx=$_pj_next
  _pj_next=$(( idx + 1 ))
  _pj_submitted=$(( _pj_submitted + 1 ))
  _repo_last_suite="$label"
  if declare -F stamp_lock_holder >/dev/null 2>&1; then
    stamp_lock_holder test-all "last_suite=$label" "suites_done=$_suites_completed"
  fi
  if (( _pj_sig == 1 )); then
    _pj_state[idx]=unaccounted
    _pj_label[idx]="$label"
    _pj_unaccounted=$(( _pj_unaccounted + 1 ))
    return 0
  fi
  _pj_label[idx]="$label"
  _pj_state[idx]=queued
  _pj_tok[idx]="$(lane_tokens_for "$label" "$@" 2>/dev/null || printf '*')"
  # The predicate's presence is checked once, by _pj_resolve_run_mode (lane-table-unavailable falls back to serial).
  if lane_tokens_has_star "${_pj_tok[idx]}"; then _pj_star[idx]=1; else _pj_star[idx]=0; fi
  local enc=""
  printf -v enc '%q ' "$@"
  _pj_argvs[idx]="$enc"
  _pj_queue+=("$idx")
  _pj_fill
  # Block ONLY on a saturated pool — token-held queue heads wait for a reap.
  while (( _pj_live_n >= _pj_jobs )); do
    _pj_reap || break
    _pj_fill
  done
}

_pj_render() {  # _pj_render <idx> — print one suite's block in registration order.
  # Two `local`s, not one compound: every word expands BEFORE the builtin runs,
  # so a compound `local idx=.. label=${_pj_label[idx]}` reads idx unbound.
  local idx="$1"
  local label="${_pj_label[idx]}"
  echo "--- $label ---"
  [[ -f "${_pj_cap}/${idx}.out" ]] && cat "${_pj_cap}/${idx}.out"
  [[ -f "${_pj_cap}/${idx}.err" ]] && cat "${_pj_cap}/${idx}.err" >&2
  local _suite_log=""
  if [[ -n "$_suite_log_dir" ]]; then
    local _candidate="$_suite_log_dir/${label//\//__}.log"
    if mkdir -p "$_suite_log_dir" 2>/dev/null \
       && cat "${_pj_cap}/${idx}.out" "${_pj_cap}/${idx}.err" >"$_candidate" 2>/dev/null; then
      _suite_log="$_candidate"
    fi
  fi
  local _tov="unattributed"
  (( ${_pj_solo[idx]:-0} == 1 )) && _tov="${_pj_tmpdelta[idx]:-0}"
  _run_suite_verdict "$label" "${_pj_rc[idx]:-1}" "${_pj_start[idx]:-}" "" "$_suite_log" "$_tov" "${_pj_end[idx]:-}" "${_pj_term_by_runner[idx]:-}"
}

_pj_drain() {
  (( _pj_mode == 1 )) || return 0
  _pj_draining=1   # from here _pj_fill releases the parked `*` jobs, one per empty pool (#12231); called once, never reset
  # Fill until empty (#12013): the torn-reap branch of _pj_reap never calls _pj_fill, and under backfill one
  # fill may leave a queued suite whose blocker has just been reaped. A launch from a single trailing fill
  # would leave that suite live at render and mark it UNACCOUNTED, so reap and fill alternate until nothing
  # is live or queued. The signature guard stops a pass that changed nothing (an unlaunchable queue).
  local _dsig=""
  while (( _pj_sig == 0 )); do
    while (( _pj_live_n > 0 )) && (( _pj_sig == 0 )); do _pj_reap || break; done
    (( _pj_sig == 0 && ${#_pj_queue[@]} > 0 )) || break
    _pj_fill
    [[ "${#_pj_queue[@]}:$_pj_live_n" == "$_dsig" ]] && break
    _dsig="${#_pj_queue[@]}:$_pj_live_n"
    (( _pj_live_n > 0 )) || break
  done
  if (( _pj_sig == 1 )); then
    # Interrupted: emit RUNNER_SIGNAL_DRAIN on stdout and stderr, then TERM live
    # workers explicitly — a signal targeted at the runner (kill -TERM <runner-pid>)
    # never reaches them the way a group-directed SIGINT does. Bound the reap to a
    # fixed window and KILL what survives it: `wait -n` blocks until the NEXT natural
    # completion, so a reap-only loop cannot bound itself — poll with kill -0 instead.
    # Everything still unmeasured after the window is UNACCOUNTED, never a
    # guessed class.
    local _drain_sig="${_pj_sig_name:-unknown}"
    local _pj_drain_live=0 _pj_drain_queued=0 _pj_drain_unacc=0 _pj_drain_msg=""
    local j d=0
    for (( j = 0; j < _pj_next; j++ )); do
      case "${_pj_state[j]:-}" in
        live)        _pj_drain_live=$(( _pj_drain_live + 1 )) ;;
        queued)      _pj_drain_queued=$(( _pj_drain_queued + 1 )) ;;
        unaccounted) _pj_drain_unacc=$(( _pj_drain_unacc + 1 )) ;;
      esac
    done
    _pj_drain_msg="[parallel] RUNNER_SIGNAL_DRAIN signal=${_drain_sig} runner_pid=$$ live=${_pj_drain_live} queued=${_pj_drain_queued} unaccounted=${_pj_drain_unacc} — runner interrupted; issuing SIGTERM to live workers and marking queued suites UNACCOUNTED"
    printf '%s\n' "$_pj_drain_msg"
    printf '%s\n' "$_pj_drain_msg" >&2
    for (( j = 0; j < _pj_next; j++ )); do
      if [[ "${_pj_state[j]:-}" == "live" ]] && [[ ! -f "${_pj_cap}/${j}.rc" ]]; then
        if kill -TERM "${_pj_pid[j]}" 2>/dev/null; then
          _pj_term_by_runner[j]="$_drain_sig"
        fi
      fi
    done
    while (( _pj_live_n > 0 && d < 50 )); do
      sleep 0.1 || true; d=$(( d + 1 ))
      for (( j = 0; j < _pj_next; j++ )); do
        if [[ "${_pj_state[j]:-}" == "live" ]] && ! kill -0 "${_pj_pid[j]}" 2>/dev/null; then
          if [[ -f "${_pj_cap}/${j}.rc" ]]; then
            _pj_rc[j]="$(<"${_pj_cap}/${j}.rc")"
            # Worker finished and wrote its own .rc sidecar before SIGTERM took effect:
            # clear drain attribution so a natural signal-shaped exit is not misattributed.
            _pj_term_by_runner[j]=""
          elif wait "${_pj_pid[j]}" 2>/dev/null; then
            _pj_rc[j]=0
          else
            _wrc=$?
            (( _wrc == 127 )) && continue
            _pj_rc[j]=$_wrc
          fi
          _pj_end[j]="${EPOCHREALTIME:-}"
          _pj_tmpdelta[j]=unattributed
          _pj_state[j]=done
          _pj_live_n=$(( _pj_live_n - 1 ))
          _pj_fmt_done "$j"
        fi
      done
    done
    for (( j = 0; j < _pj_next; j++ )); do
      if [[ "${_pj_state[j]:-}" == "live" ]]; then
        kill -KILL "${_pj_pid[j]}" 2>/dev/null || true
        wait "${_pj_pid[j]}" 2>/dev/null || true
        _pj_state[j]=unaccounted
        _pj_unaccounted=$(( _pj_unaccounted + 1 ))
      elif [[ "${_pj_state[j]:-}" == "queued" ]]; then
        _pj_state[j]=unaccounted
        _pj_unaccounted=$(( _pj_unaccounted + 1 ))
      fi
    done
    _pj_live_n=0
  fi
  local i
  for (( i = 0; i < _pj_next; i++ )); do
    if [[ "${_pj_state[i]:-}" == "queued" || "${_pj_state[i]:-}" == "live" ]]; then
      # A suite still live at render (reap-failure path) is UNACCOUNTED — its
      # coverage is unresolved, not a guessed FAIL.
      _pj_state[i]=unaccounted
      _pj_unaccounted=$(( _pj_unaccounted + 1 ))
    fi
    if [[ "${_pj_state[i]:-}" == "unaccounted" ]]; then
      echo "--- ${_pj_label[i]:-<suite index $i>} ---"
      echo "[UNACCOUNTED] ${_pj_label[i]:-<suite index $i>} — dispatched but never measured; its coverage is unresolved." >&2
      _pj_rendered=$(( _pj_rendered + 1 ))
      continue
    fi
    _pj_render "$i"
    _pj_rendered=$(( _pj_rendered + 1 ))
  done
  # The in-run parity check: every submitted job produced exactly one rendered
  # verdict — the same shape of guarantee shard totality asserts statically.
  if (( _pj_rendered != _pj_submitted )); then
    printf 'ERROR: parallel accounting mismatch — submitted=%s rendered=%s.\n' "$_pj_submitted" "$_pj_rendered" >&2
    _pj_unaccounted=$(( _pj_unaccounted + 1 ))
  fi
  # Disarm on the way out: a signal landing after the drain (repo-write-boundary
  # sample, summary block) must kill the runner the way it does in serial mode —
  # leaving `_pj_sig=1` armed would swallow it and still print the green marker.
  trap - INT TERM
  (( _pj_sig == 1 )) && exit 1
  return 0
}

# EXIT-trap-side retention for parallel captures: copy captures for jobs that
# never rendered (mid-termination), then drop the mktemp capture dir if the
# session scratch root was unavailable. Called from _run_log_retain.
_pj_retain() {
  [[ -n "${_pj_cap:-}" && -d "${_pj_cap:-}" ]] || return 0
  if (( ${_pj_next:-0} > 0 )) && mkdir -p "$_durable_log_dir" 2>/dev/null; then
    local j
    for (( j = 0; j < _pj_next; j++ )); do
      [[ "${_pj_state[j]:-}" == "live" || "${_pj_state[j]:-}" == "queued" ]] || continue
      if [[ -f "${_pj_cap}/${j}.out" || -f "${_pj_cap}/${j}.err" ]]; then
        cat "${_pj_cap}/${j}.out" "${_pj_cap}/${j}.err" \
          > "$_durable_log_dir/${_pj_label[j]//\//__}.log" 2>/dev/null \
          && printf '[suite-log] mid-termination retention: %s\n' "$_durable_log_dir/${_pj_label[j]//\//__}.log" >&2 || true
      fi
    done
  fi
  case "${_pj_cap}" in */soleur-pool.*) rm -rf "$_pj_cap" 2>/dev/null || true ;; esac
  return 0
}


# This runner NOW COVERS apps/web-platform/infra/, by registering
# apps/web-platform/infra/run-registered-suites.sh as a nested suite (see the registration
# block near the end of this file). That runner DERIVES its list from
# .github/workflows/infra-validation.yml, so registering it — rather than globbing the
# suites — is what keeps this file and CI from forking.
#
# What survives from #6730/#7014 is the DETECTION, which now decides whether to RUN the
# infra runner instead of merely whether to print a notice about not running it. The
# original gap cost two sessions: a required check was RED behind a 223/223 green here
# (#6730), and an infra diff was validated by the wrong runner entirely (#6969) — both
# times "all tests pass" was read as evidence for infra the run never touched. A notice
# asking the reader to go run something else is a weaker fix than running it, which is why
# this became a gate.
#
# It still fires HERE rather than after the suites: the announcement is only actionable
# while there is still a decision to make, and at the end of a ~20-minute run the cost is
# already paid. A one-line restatement stays in the epilogue for readers who `tail` the log.
#
# Detection reads a VARIABLE, not a pipe into `grep -q`. Under this script's `set -o
# pipefail` a `producer | grep -q` pipeline reports non-zero when grep exits on a match
# while the producer is still writing — the producer takes SIGPIPE (141) and pipefail
# surfaces it — so the condition evaluates FALSE despite the match. What decides this is
# whether the producer's output exceeds the ~64 KiB pipe buffer, NOT where the match sits:
# measured on a 185-byte diff the old form matched correctly every time, and only went
# fail-open past roughly 1,300 changed paths. So the old form was not failing open on
# realistic diffs — but it made correctness a function of diff SIZE, and a herestring has
# no producer to kill. Do not generalise this to "an early match causes SIGPIPE"; that is
# the wrong rule and it was written here first.
#
# Detection failure is reported, never silently equated with "no infra in the diff". Both
# refs can legitimately fail to resolve (shallow clone, no `origin`, a fresh repo) and the
# earlier form's `2>/dev/null … || true` made that indistinguishable from a clean result —
# a fail-open sitting inside the very notice this block exists to deliver. Untracked files
# are included too: `git diff --name-only` never lists them, so a session that ADDS a new
# infra suite and runs this before committing got no notice at all.
#
# `grep -qF` without a `^` anchor, and `core.quotePath=false`: git C-quotes any path with
# non-ASCII or control characters onto a single leading-quote line, which moves the path
# off the start of the line and defeats an anchored match. Over-matching a path that merely
# CONTAINS the directory string errs toward showing the notice, which is the safe direction.
# The two refs answer DIFFERENT questions and only one of them is load-bearing. `HEAD` sees
# uncommitted work; `origin/main...HEAD` sees what the BRANCH changes, which is the question
# the notice is about. On a branch whose infra edits are already committed the HEAD diff is
# legitimately empty, so treating "either ref resolved" as success reports a confident
# no-infra verdict from the ref that could not have known — measured on a scratch repo with a
# committed infra file and no remote. Only the range ref's failure means "could not determine".
_diff_detect_ok=0
_diff_head_ok=0
_diff_names=""
# STAGED SCOPE (#9173; ADR-242 amendment). `--affected-scope=staged` swaps the
# selection diff from the branch window to the index — a pre-commit gate's unit
# of work is the commit, not the branch. `git diff --cached` runs in both forms
# (name-only for the blob, --name-status -M for the rename-source parity the
# branch assembly keeps below), and every branch-window source is guarded off:
# the HEAD diff, the origin/main...HEAD range, and all three untracked appends
# — untracked content is definitionally not in the commit. Detection keys on
# the --name-only read; its failure leaves both arms 0, so the
# undecidable-diff fail-safe fires unchanged.
#
# The `git diff --cached` reads sit AFTER this script's named `GIT_*` unset
# list near the top of the file (GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
# GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
# GIT_NAMESPACE GIT_TEMPLATE_DIR GIT_EXEC_PATH): lefthook injects
# GIT_INDEX_FILE/GIT_DIR into hook subprocesses (data-loss class,
# #7772/#7835), so post-unset the index reads rediscover the real worktree
# index — never lefthook's bookkeeping index. A FUTURE hook-exported `GIT_*`
# name not on that list would reopen the hole — the list is fixed, not a
# sweep — so a new lefthook env var is a re-check obligation, not a covered
# case.
if [[ "${_AFF_SCOPE:-branch}" == "staged" ]]; then
  if _diff_out="$(git -c core.quotePath=false diff --cached --name-only --ignore-submodules=none 2>/dev/null)"; then
    _diff_head_ok=1
    _diff_detect_ok=1
    _diff_names="${_diff_names}
${_diff_out}"
  fi
  _diff_names="${_diff_names}
$(git -c core.quotePath=false diff --cached --name-status -M --ignore-submodules=none 2>/dev/null || true)"
  # The SANDBOX_STAGED_NAMES seam is INJECTED HERE by
  # test-all-affected.test.sh's build_sandbox — never shipped inline (#9197
  # security seat: an env-readable substitution in production is the first
  # SANDBOX_* seam that could narrow a real run's diff). Intra-branch
  # placement is still required: a post-assembly substitution cannot prove
  # the branch sources below stayed dark, because a leak would land ON TOP
  # of the substituted set. The anchor is the `diff --cached --name-status`
  # line above — the injection asserts exactly one.
fi
if [[ "${_AFF_SCOPE:-branch}" != "staged" ]] && _diff_out="$(git -c core.quotePath=false diff --name-only HEAD --ignore-submodules=none 2>/dev/null)"; then
  _diff_head_ok=1
  _diff_names="${_diff_names}
${_diff_out}"
fi
if [[ "${_AFF_SCOPE:-branch}" != "staged" ]] && _diff_out="$(git -c core.quotePath=false diff --name-only origin/main...HEAD --ignore-submodules=none 2>/dev/null)"; then
  _diff_detect_ok=1
  _diff_names="${_diff_names}
${_diff_out}"
fi
# RENAME SOURCES. `--name-only` emits only the DESTINATION of a rename, so `git mv` on a declared
# predicate path leaves the OLD path — the one the array names — absent from the diff, and the
# battery declines on the single most destructive edit possible to its own SUT. `--name-status -M`
# emits `R100<TAB>old<TAB>new`; both matchers read the whole blob with TABs split to newlines (the
# substring matcher natively, `_diff_edge_hit` by an explicit split), so BOTH paths are matchable
# by an unanchored edge AND by an anchored one. (The narrow window this closes is a rename WITHOUT a matching
# array update; `lint-orphan-test-suites.sh` already reds loudly in the same run for that case, so
# it was never a silent green — this just stops the suite declining while that error prints.)
# Every `git diff` read of this assembly ends in --ignore-submodules=none (#12332): a gitlink hidden by
# `diff.ignoreSubmodules` or a committed `ignore=all` is still listed. The flag goes LAST in each read's argv, before the
# redirect; the NUL form is deliberately not used (the matchers are unanchored or unwrap C-quotes themselves).
# Skipped under staged scope: the staged branch above emits the --cached form
# of this same rename-source pairing.
if [[ "${_AFF_SCOPE:-branch}" != "staged" ]]; then
_diff_names="${_diff_names}
$(git -c core.quotePath=false diff --name-status -M HEAD --ignore-submodules=none 2>/dev/null || true)
$(git -c core.quotePath=false diff --name-status -M origin/main...HEAD --ignore-submodules=none 2>/dev/null || true)"
fi
# WIDENED from `-- apps/web-platform/infra` to the union of every prefix the relevance
# predicates declare. The narrow form was correct while the only consumer was the infra notice;
# as a suite GATE it was a fail-open, because a brand-new UNTRACKED mutation target under
# scripts/ or .github/ was invisible here — so the session that ADDS a target and runs the gate
# before committing would have had the suite declined on the very diff that needed it.
# Skipped under staged scope (untracked content is not in the commit). The
# scope check lives INSIDE the command substitution, on ONE line: the infra
# suite's real-state arm extracts this assembly by awk range terminating at
# this append's line — a wrapping conditional truncates that extraction
# mid-statement, and naming the command here would end it a line early.
_diff_names="${_diff_names}
$(if [[ "${_AFF_SCOPE:-branch}" == "staged" ]]; then :; else git -c core.quotePath=false ls-files --others --exclude-standard -- "${TEST_RELEVANCE_PREFIXES[@]}" 2>/dev/null || true; fi)"
# Affected mode ALSO appends the UNSCOPED untracked list (#8322): any untracked
# file can be an edge target — a brand-new suite file's own path is its
# self-edge, and a new file under a declared prefix must select the suite
# guarding that prefix. Scoped to the relevance prefixes, the affected axis
# would be blind to both. Expressed as a SECOND append rather than an if/else
# around the line above because test-all-infra-coverage-notice.test.sh
# extracts this assembly by awk range terminating at the first
# `git ls-files --others` line — reordering or wrapping the scoped line in a
# conditional truncates that extraction mid-statement. The scoped append under
# affected mode contributes only duplicates of what the unscoped one already
# lists, which substring matching makes a non-event.
# The same untracked-files blind spot widens to the whole tree under the affected axis: a
# brand-new suite file or SUT that has never been `git add`ed must still select the suites
# covering it, and no curated prefix list enumerates "anywhere a test could live". The
# `TEST_GROUP=affected` alias arms `_AFFECTED` identically (#8621), so this one block
# covers both spellings — the heuristic-era twin append that gated on the group value
# directly was removed with the fold.
if (( _AFFECTED == 1 )); then
  # Skipped under staged scope — untracked content is not in the commit. The
  # guard is nested rather than merged into the opener because
  # test-all-affected.test.sh's w1 arm extracts this block from the exact
  # `if (( _AFFECTED == 1 )); then` opener to its first column-0 `fi`.
  if [[ "${_AFF_SCOPE:-branch}" != "staged" ]]; then
  _diff_names="${_diff_names}
$(git -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null || true)"
  fi
fi
# --paths (#9307): the caller named the paths, so they ARE the diff. Both detection
# arms are set -- a named path list is fully determined, so neither undecidable-diff
# arm can fire -- while the runner-changed arm still reads the names honestly (a
# list naming the runner itself degrades, as a real diff would).
if (( _PRINT_PATHS_REQ == 1 )); then
  _diff_names="${_PRINT_PATHS//,/$'\n'}"
  _diff_detect_ok=1
  _diff_head_ok=1
fi

# Newline constant for the anchored edge matcher below. A variable rather than an
# inline $'\n' so each mutation-battery row rewrites ONE plain line of it.
_NL=$'\n'

# Anchored edge match (#9307). `_affected_add_edge` mints `^`-prefixed edges:
# `^dir/` is a path PREFIX (a diff line that STARTS with dir/), `^file` an EXACT
# line, and `^glob:<pattern>` (#9813) a bash-pattern match over the whole line
# (`*` crosses `/`; every malformed shape matches, so the kind can only widen).
# The legacy substring match let the bare command word `test` in
# `bun test <file>` -- which resolves to the repo-root test/ directory -- select
# its suite for any diff path that merely CONTAINED "test", a knowledge-base-only
# diff included. Edges without the `^` mark (the relevance arrays, which reach
# `_diff_touches` directly) keep the substring semantics.
#
# The blob also carries `--name-status -M` rows (`R100<TAB>old<TAB>new`, the rename-source
# pairing above), so TABs are split to newlines first: an anchored edge must match the OLD
# path of a rename exactly as it matches a plain `--name-only` line, or `git mv` out of a
# declared directory would decline the suite that guards it. The split copy is memoised on
# the blob (a string compare per call, not a rebuild), since the pre-pass calls this ~9000x.
_DEH_SRC=""
_DEH_N=""
_diff_edge_hit() {
  local e="$1"
  if [[ "$_DEH_SRC" != "$_diff_names" ]]; then
    _DEH_SRC="$_diff_names"
    _DEH_N="${_NL}${_diff_names//$'\t'/${_NL}}${_NL}"
    # git C-quotes a path holding a non-ASCII byte, `"`, `\` or a control character: the line
    # arrives wrapped in `"…"`, which a line-start anchor can never match. Unwrap it (an
    # ASCII prefix edge still matches the unescaped head of the name).
    _DEH_N="${_DEH_N//${_NL}\"/${_NL}}"
    _DEH_N="${_DEH_N//\"${_NL}/${_NL}}"
  fi
  local _n="$_DEH_N"
  case "$e" in
    glob:*)
      # Third edge kind (#9813): glob:<literal-head>/<glob-tail> minted by
      # _affected_add_edge. A diff line under <literal-head> matching <glob-tail>
      # (bash [[ == ]] semantics — `*` crosses `/`, so `knowledge-base/**.sh`
      # covers `knowledge-base/x.sh` and `knowledge-base/a/b/c.sh` alike).
      # malformed-shape invariant — ONE doctrine, ONE classifier: every bash
      # site classifies through _affected_glob_split (the mint arms in
      # _affected_add_edge and _affected_add_declared_edge, this in-flight revalidation, the census arm in
      # scripts/lint-orphan-test-suites.sh, and materialise() in
      # scripts/lint-orphan-test-suites.test.sh); the covers() oracle in
      # scripts/test-affected-kb-consumers.test.sh is the surviving Python
      # mirror pinned by differential fixtures (the edge_hit() mirror retired
      # with the S4 evidence layer, 2026-11-09); GLOBENT (registration-only classifier) is a
      # deliberate superset — admission can only widen, never narrow (see the
      # mint arm).
      # Every malformed shape returns MATCH here — a glob edge can only widen a
      # selection, never narrow it. The deeper arms (non-repo-relative head,
      # non-`/` head, `*`-less tail) are unreachable from minted edges (their
      # `:` trips the charset arm first) but ARE reachable via hand-placed
      # `^glob:` entries in relevance arrays — defense-in-depth for that channel.
      # Fail-WIDE guard (CTO ruling, #10198): `_diff_touches` reaches this arm
      # OUTSIDE the `_AFF_LIB_OK` gate for hand-placed `^glob:` relevance
      # entries, so a missing classifier or split helper must match, never rc-127 into a silent
      # narrow under `set -euo pipefail`.
      declare -F _affected_glob_split _affected_split >/dev/null || return 0
      local _g="${e#glob:}" _line
      _affected_glob_split "$_g"
      case "$_AGS_CLASS" in
        dir)
          # Cheap head pre-check — no line under the head means no line can match.
          [[ "$_n" == *"${_NL}${_AGS_HEAD}"* ]] || return 1
          # No here-string: bash writes a long one to a temp file, and with no space for it the loop would read nothing and
          # the path would count as "not touched".
          _affected_split "$_DEH_N" "$_NL"
          for _line in ${_ASL[@]+"${_ASL[@]}"}; do
            [[ "$_line" == "$_AGS_HEAD"* && "$_line" == $_g ]] && return 0
          done
          return 1
          ;;
        root)
          # Root-anchored (#10198): only DIR-LESS diff lines can match — [[ == ]]
          # lets `*` cross `/`, so the `!= */*` conjunct is the load-bearing
          # narrowing, not a belt. An empty head degenerates the pre-check to
          # always-true — keep it conditional on a non-empty head.
          [[ -z "$_AGS_HEAD" || "$_n" == *"${_NL}${_AGS_HEAD}"* ]] || return 1
          _affected_split "$_DEH_N" "$_NL"
          for _line in ${_ASL[@]+"${_ASL[@]}"}; do
            [[ "$_line" != */* && "$_line" == $_g ]] && return 0
          done
          return 1
          ;;
        # `literal|malformed|*)` — the `*)` is piped, never space-led: the
        # killed-classification battery's budget arms rewrite a space-led
        # default-case substring exactly once and assert on its uniqueness.
        literal|malformed|*) return 0 ;;   # literal + every malformed shape → match (widen-only)
      esac
      ;;
    */) [[ "$_n" == *"${_NL}${e}"* ]] ;;
    *)  [[ "$_n" == *"${_NL}${e}${_NL}"* ]] ;;
  esac
}

# Registration-only runner-diff classifier (ADR-242 decision 20).
#
# WHY. The runner and the declarations lib are their own SUT, so any diff touching either
# degrades --affected to the full battery (`runner-changed`). Registering a NEW suite is itself
# such an edit, which made every suite-adding PR pay the whole battery. This classifier decides
# whether a runner-file diff is NOTHING BUT new-suite registration; if so the pre-pass takes the
# bounded selection, otherwise the full fallback stands. It FAILS CLOSED: the grammar is a closed
# allowlist of whole-line shapes (it models none of bash's syntax), every unknown is `semantic`,
# and every inability to decide is `undecidable` (treated as semantic).
#
# THE GRAMMAR (violating any rule makes the WHOLE diff semantic; the first offender is reported):
#   G0  headers: only diff/index/---/+++/@@. Any mode, rename, copy, delete, new-file, binary or
#       no-newline marker is semantic.
#   G1  zero removed lines in either file (an edited line is a removal plus an addition).
#   G2  every line added to scripts/test-all.sh is exactly one of: a blank line, a `#` comment
#       line, or `  run_suite "<label>" <argv0> <args...>` (single line, closed charset, argv0 in
#       bash|python3|bun|node; the first argument is a plain repo-relative path: not option-shaped,
#       no leading `/`, no `..` segment; `bun` takes `test <path>`, and `python3 -m` only
#       unittest|pytest). And the ANCHOR rule binds every added line: the nearest preceding
#       post-image line that is neither blank nor a comment must itself be a complete single-line
#       registration, which keeps added lines out of backslash continuations, heredocs and
#       multi-line strings. Every added line must also equal the working-tree line it claims to
#       be (a line-ending or filter differential between the diff text and the file is refused).
#   G3  index file: only (a) ONE contiguous added `AFFECTED_<MAP(label)>_PATHS=( ... )` block per
#       added suite (opener directly below another array's `)` or entry, closer a lone `)`, all in
#       one hunk) and (b) added entries of ALWAYS_ON_SUITES, each bound (G5) to a label ADDED in this
#       same diff. The array name must be defined exactly once, not be an AFFECTED_CONSUMED_EDGES
#       target, and not be the name any OTHER live label maps to. Checked post-walk against the
#       live stream: no added label may map to an array this diff does not declare (it would
#       inherit that suite's edges), and no other live label may map to a declared array. Any
#       other added index line is semantic.
#   G4  `bash -n` passes on both post-image files.
# The post-walk pre-pass additionally requires every added label to occur EXACTLY ONCE in the live
# enumerate stream and every anchor label at least once. The anchor check is by LABEL, not by line:
# it relies on every two-space `run_suite "` literal in the runner being a live call site (a
# registration-shaped line inside a string is text, not a registration). Re-check that invariant
# if a literal ever moves into a heredoc or an untaken branch.
#
# The verdict covers ONLY the two trigger files. A registration that rides along with an edit to a
# third runner-sourced file (scripts/lib/test-relevance-paths.sh, test-contention.sh, ...) gets that
# file's ordinary edge-based selection, exactly as editing it alone does.
#
# Sets (CURRENT shell, never inside $(...)): _aff_runner_class (registration-only|semantic|
# undecidable), _aff_runner_reason, _aff_runner_off_n, _aff_runner_offenders ("<file>:<line> <code>"),
# _aff_runner_added_labels, _aff_runner_anchor_labels, _aff_runner_index_arrays,
# _aff_runner_index_entries, _aff_runner_index_pairs ("<array>|<label>"). Reads only git and the
# post-image files; writes nothing.
# Reads are separate functions so a battery can replace them at build time (never shipped inline:
# an env-readable substitution here would be the first seam able to narrow a real run's diff).
_aff_rd_root() {
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git rev-parse --show-toplevel 2>/dev/null
}
_aff_rd_diff() {
  local _b
  _b="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git merge-base origin/main HEAD 2>/dev/null)" || return 1
  [[ -n "$_b" ]] || return 1
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_EXTERNAL_DIFF -u GIT_DIFF_OPTS \
      -u GIT_CONFIG -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS \
    git -c core.quotePath=false -c diff.mnemonicPrefix=false -c diff.noprefix=false \
      -c core.autocrlf=false -c core.eol=lf -c core.safecrlf=false \
      diff --no-color --no-ext-diff --no-textconv --no-renames --no-relative \
      --src-prefix=a/ --dst-prefix=b/ -U0 "$_b" -- scripts/test-all.sh scripts/lib/test-affected-paths.sh 2>/dev/null
}
# The blob id of a trigger file's RAW working-tree bytes (no clean filters). The diff text shows what
# git BELIEVES the file holds; with `skip-worktree`, `assume-unchanged` or a clean filter, the bytes
# bash will run can differ from it. A file the diff shows must hash to the `index <a>..<b>` id; a
# trigger file the diff does NOT show must hash to its merge-base blob (_aff_rd_base_hash).
_aff_rd_hash() {
  local _r
  _r="$(_aff_rd_root)" || return 1
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$_r" hash-object --no-filters -- "$1" 2>/dev/null
}
_aff_rd_base_hash() {
  local _r _b
  _r="$(_aff_rd_root)" || return 1
  _b="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$_r" merge-base origin/main HEAD 2>/dev/null)" || return 1
  [[ -n "$_b" ]] || return 1
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$_r" rev-parse "${_b}:$1" 2>/dev/null
}
# aff-rd-seam-end
# The census normalisation of a registration label into its AFFECTED_<LABEL>_PATHS array name:
# uppercased, every non-alphanumeric to `_`, ONE leading `_` dropped (byte-for-byte what
# `_affected_classify` and scripts/lint-orphan-test-suites.sh compute; a third spelling that
# disagreed would let a declared array be visible to exactly one of them). NOT injective
# (`a/b-c` and `a/b_c` collide), which is why an index declaration is bound to a label added in
# the same diff and the pre-pass checks no other live label maps to the same name.
_aff_label_map() {
  local _u
  _u="$(printf '%s' "$1" | tr 'a-z' 'A-Z')"
  _u="${_u//[!A-Z0-9]/_}"
  printf '%s' "${_u#_}"
}
# Record one grammar offender: bump the count, keep the first three for the banner. Always
# returns 0 (callers run it as a plain statement under errexit-suppressed context).
_aff_runner_offend() {
  _aff_runner_off_n=$(( _aff_runner_off_n + 1 ))
  if (( ${#_aff_runner_offenders[@]} < 3 )); then _aff_runner_offenders+=("$1 $2"); fi
  return 0
}
_aff_classify_runner_diff() {
  _aff_runner_class=""
  _aff_runner_reason=""
  _aff_runner_off_n=0
  _aff_runner_offenders=()
  _aff_runner_added_labels=()
  _aff_runner_anchor_labels=()
  _aff_runner_index_arrays=()
  _aff_runner_index_entries=()
  _aff_runner_index_pairs=()
  local _hfiles=() _hvals=() _hi _hv _bh
  local _root _text _rc _tag _a _b _f _l _m _ok
  _root="$(_aff_rd_root)" || { _aff_runner_class=undecidable; _aff_runner_reason="no-repo-root"; return 0; }
  [[ -n "$_root" && -f "$_root/scripts/test-all.sh" ]] || { _aff_runner_class=undecidable; _aff_runner_reason="no-post-image"; return 0; }
  _rc=0
  _text="$(_aff_rd_diff)" || _rc=$?
  if (( _rc != 0 )); then _aff_runner_class=undecidable; _aff_runner_reason="no-merge-base-or-git-error"; return 0; fi
  if [[ -z "$_text" ]]; then _aff_runner_class=undecidable; _aff_runner_reason="empty-diff-text"; return 0; fi
  local _out
  _out="$(AFF_RD_ROOT="$_root" LC_ALL=C awk '
    function viol(code, f, n) { printf "V\t%s\t%s:%d\n", code, f, n }
    function plain_path(s) {
      return (s ~ /^[A-Za-z0-9_.\/-]+$/ && substr(s, 1, 1) != "-" && substr(s, 1, 1) != "/" && s !~ /(^|\/)\.\.(\/|$)/)
    }
    function reg_ok(l,    rest, q, label, n, a, i, argv0) {
      # A complete single-line registration. Closed charset; nothing else is admitted.
      if (substr(l, 1, 13) != "  run_suite \"") return ""
      rest = substr(l, 14)
      q = index(rest, "\"")
      if (q < 2) return ""
      label = substr(rest, 1, q - 1)
      if (label !~ /^[A-Za-z0-9_.\/ -]+$/) return ""
      if (index(label, "..") > 0) return ""
      if (substr(label, 1, 1) == "-") return ""
      rest = substr(rest, q + 1)
      if (substr(rest, 1, 1) != " ") return ""
      rest = substr(rest, 2)
      if (rest == "" || rest ~ / $/ || rest ~ /  /) return ""
      n = split(rest, a, " ")
      if (n < 2) return ""
      argv0 = a[1]
      if (argv0 != "bash" && argv0 != "python3" && argv0 != "bun" && argv0 != "node") return ""
      if (argv0 == "bun") {
        if (a[2] != "test") return ""
        if (n < 3) return ""
        if (!plain_path(a[3])) return ""
        i = 4
      } else if (argv0 == "python3" && a[2] == "-m") {
        if (n < 3 || (a[3] != "unittest" && a[3] != "pytest")) return ""
        i = 4
      } else {
        if (!plain_path(a[2])) return ""
        i = 3
      }
      for (; i <= n; i++) if (a[i] !~ /^[A-Za-z0-9_.\/@=:-]+$/) return ""
      return label
    }
    function endblk(f, n) { if (blk == 1) { viol("INDEX-BLOCK", f, n); blk = 0 } }
    function load(f, arr,    k, line, path) {
      path = root "/" f; k = 0
      while ((getline line < path) > 0) { k++; arr[f, k] = line }
      close(path)
    }
    BEGIN { RUNNER = "scripts/test-all.sh"; INDEX = "scripts/lib/test-affected-paths.sh"
            file = ""; inhunk = 0; seen = 0; nadd = 0; blk = 0
            root = ENVIRON["AFF_RD_ROOT"]
            # GLOBENT (#9813): the third declared-member shape, admitted wherever the
            # grammar reads an array-entry line — `glob:<head>/<tail>` with a
            # metachar-free head ending in /, a tail carrying * and no ?/[.
            # Anything outside this shape stays semantic — the closed grammar.
            GLOBENT = "^  \"glob:[A-Za-z0-9_.\\/-]+\\/[A-Za-z0-9_.\\/*-]*\\*[A-Za-z0-9_.\\/*-]*\"( +#.*)?$"
            # GLOBROOT (#10198): the root-anchored form — a slash-free head
            # (empty allowed) and a slash-free tail carrying `*`. Deliberate
            # superset like the dir arm: admission can only widen, never
            # narrow; a /-bearing tail (glob:x*/y) stays semantic.
            GLOBROOT = "^  \"glob:[A-Za-z0-9_.*-]*\\*[A-Za-z0-9_.*-]*\"( +#.*)?$"
            load(RUNNER, post); load(INDEX, post) }
    {
      line = $0
      if (inhunk) {
        c = substr(line, 1, 1)
        if (c == "-") { viol("G1-removal", file, nl_old); rem_old--; nl_old++ }
        else if (c == "+") {
          body = substr(line, 2); rem_new--
          cur = nl_new; nl_new++; nadd++
          # The diff text must be the file text: a line-ending or filter differential (or a file
          # edited between the diff and this read) would make every context rule below judge
          # bytes bash never runs.
          if (body !~ /\r/ && post[file, cur] != body) viol("G2-postimage", file, cur)
          if (file == INDEX) {
            # Index declarations (G3): contiguous added AFFECTED_<MAP>_PATHS=( ... ) blocks and added
            # ALWAYS_ON_SUITES entries. Everything else in this file is semantic. Binding each to a
            # label added in the same diff, and the injectivity rules, are checked by the caller.
            if (body ~ /\r/) { viol("G2-cr", file, cur) }
            else if (blk == 1) {
              if (body ~ /^  "[A-Za-z0-9_.\/-]+\/?"( +#.*)?$/ || body ~ GLOBENT || body ~ GLOBROOT || body ~ /^[ \t]*$/ || body ~ /^[ \t]*#/) { }
              else if (body == ")") { blk = 0 }
              else { viol("INDEX-SHAPE", file, cur); blk = 0 }
            } else if (body ~ /^[ \t]*$/ || body ~ /^[ \t]*#/) {
              j = cur - 1
              while (j >= 1 && (post[file, j] ~ /^[ \t]*$/ || post[file, j] ~ /^[ \t]*#/)) j--
              if (!(j >= 1 && (post[file, j] == ")" || post[file, j] ~ /^  "[A-Za-z0-9_.\/-]+\/?"( +#.*)?$/ || post[file, j] ~ GLOBENT || post[file, j] ~ GLOBROOT))) viol("INDEX-ANCHOR", file, cur)
            } else if (body ~ /^AFFECTED_[A-Z0-9_]+_PATHS=\($/) {
              j = cur - 1
              while (j >= 1 && (post[file, j] ~ /^[ \t]*$/ || post[file, j] ~ /^[ \t]*#/)) j--
              if (j >= 1 && (post[file, j] == ")" || post[file, j] ~ /^  "[A-Za-z0-9_.\/-]+\/?"( +#.*)?$/ || post[file, j] ~ GLOBENT || post[file, j] ~ GLOBROOT)) {
                blk = 1; nm = body; sub(/=\($/, "", nm); printf "R\t%s\n", nm
              } else viol("INDEX-ANCHOR", file, cur)
            } else if (body ~ /^  "[A-Za-z0-9_.\/-]+"( +#.*)?$/) {
              j = cur - 1; enc = ""
              while (j >= 1) {
                if (post[file, j] == ")") break
                if (post[file, j] ~ /^[A-Za-z_][A-Za-z0-9_]*=\($/) { enc = post[file, j]; break }
                j--
              }
              if (enc == "ALWAYS_ON_SUITES=(") { lab = body; sub(/^  "/, "", lab); sub(/".*$/, "", lab); printf "E\t%s\n", lab }
              else viol("INDEX-SHAPE", file, cur)
            } else viol("INDEX-SHAPE", file, cur)
          }
          else {
            if (body ~ /\r/) { viol("G2-cr", file, cur) }
            else if (body ~ /^[ \t]*$/ || body ~ /^[ \t]*#/) { }
            else {
              lab = reg_ok(body)
              if (lab == "") { viol((body ~ /^  run_suite /) ? "G2-charset" : "G2-shape", file, cur) }
              else {
                if (lab in addl) viol("G2-label-dup", file, cur)
                addl[lab] = 1; printf "L\t%s\n", lab
              }
            }
            # Anchor rule, for every added line of the runner file.
            if (body !~ /\r/) {
              j = cur - 1
              while (j >= 1 && (post[file, j] ~ /^[ \t]*$/ || post[file, j] ~ /^[ \t]*#/)) j--
              al = (j >= 1) ? reg_ok(post[file, j]) : ""
              if (al == "") viol("G2-anchor", file, cur)
              else printf "A\t%s\n", al
            }
          }
        }
        else { viol("G0-header", file, 0); inhunk = 0; endblk(file, nl_new); next }
        if (rem_old <= 0 && rem_new <= 0) { inhunk = 0; endblk(file, nl_new) }
        next
      }
      if (line ~ /^diff --git a\/[^ ]+ b\/[^ ]+$/) {
        file = line; sub(/^diff --git a\//, "", file); sub(/ b\/.*$/, "", file)
        if (file != RUNNER && file != INDEX) viol("G0-header", file, 0)
        seen++; next
      }
      if (line ~ /^index [0-9a-f]+\.\.[0-9a-f]+ [0-7]+$/) {
        h = line; sub(/^index [0-9a-f]+\.\./, "", h); sub(/ .*$/, "", h)
        printf "H\t%s\t%s\n", file, h
        next
      }
      if (line ~ /^--- a\// || line ~ /^\+\+\+ b\//) next
      if (line ~ /^@@ -[0-9]+(,[0-9]+)? \+[0-9]+(,[0-9]+)? @@/) {
        h = line; sub(/^@@ -/, "", h)
        split(h, p, " ")
        o = p[1]; n = p[2]; sub(/^\+/, "", n)
        if (index(o, ",")) { split(o, oo, ","); nl_old = oo[1]; rem_old = oo[2] } else { nl_old = o; rem_old = 1 }
        if (index(n, ",")) { split(n, nn, ","); nl_new = nn[1]; rem_new = nn[2] } else { nl_new = n; rem_new = 1 }
        if (rem_old == 0 && rem_new == 0) { viol("G0-header", file, 0); next }
        inhunk = (rem_old > 0 || rem_new > 0)
        next
      }
      viol("G0-header", file, 0)
    }
    END { endblk(file, nl_new); if (seen == 0) print "Z\tno-diff-header"; printf "N\t%d\n", nadd }
  ' <<<"$_text")" || { _aff_runner_class=undecidable; _aff_runner_reason="awk-failed"; return 0; }
  local _n_added=0
  while IFS=$'\t' read -r _tag _a _b; do
    case "$_tag" in
      V) _aff_runner_offend "$_b" "$_a" ;;
      L) _aff_runner_added_labels+=("$_a") ;;
      A) _aff_runner_anchor_labels+=("$_a") ;;
      Z) _aff_runner_class=undecidable; _aff_runner_reason="$_a" ;;
      R) _aff_runner_index_arrays+=("$_a") ;;
      E) _aff_runner_index_entries+=("$_a") ;;
      H) _hfiles+=("$_a"); _hvals+=("$_b") ;;
      N) _n_added="$_a" ;;
    esac
  done <<<"$_out"
  [[ "$_aff_runner_class" == undecidable ]] && return 0
  if (( _aff_runner_off_n > 0 )); then _aff_runner_class=semantic; return 0; fi
  if (( _n_added == 0 )); then _aff_runner_class=undecidable; _aff_runner_reason="no-added-lines"; return 0; fi
  # G5 binding and array-name injectivity (index declarations). Every declared array / always-on
  # entry must name a label ADDED in this diff, so a registration can never touch an existing suite's
  # selection; the array must be defined exactly once in the post-image and must not be the target of
  # an AFFECTED_CONSUMED_EDGES pair (an explicit pair can name an array no label maps to).
  local _idx="$_root/scripts/lib/test-affected-paths.sh" _bound _cnt
  for _a in ${_aff_runner_index_arrays[@]+"${_aff_runner_index_arrays[@]}"}; do
    _bound=""
    for _l in ${_aff_runner_added_labels[@]+"${_aff_runner_added_labels[@]}"}; do
      _m="AFFECTED_$(_aff_label_map "$_l")_PATHS"
      if [[ "$_m" == "$_a" ]]; then _bound="$_l"; break; fi
    done
    if [[ -z "$_bound" ]]; then
      _aff_runner_offend "scripts/lib/test-affected-paths.sh:0" INDEX-UNBOUND
      continue
    fi
    _cnt="$(grep -c -x -F -- "${_a}=(" "$_idx" 2>/dev/null)" || _cnt=0
    if [[ "$_cnt" != "1" ]] || grep -q -F -- "|${_a}\"" "$_idx" 2>/dev/null; then
      _aff_runner_offend "scripts/lib/test-affected-paths.sh:0" INDEX-ARRAY-NAME
      continue
    fi
    _aff_runner_index_pairs+=("${_a}|${_bound}")
  done
  for _a in ${_aff_runner_index_entries[@]+"${_aff_runner_index_entries[@]}"}; do
    _ok=0
    for _l in ${_aff_runner_added_labels[@]+"${_aff_runner_added_labels[@]}"}; do
      if [[ "$_l" == "$_a" ]]; then _ok=1; break; fi
    done
    if (( _ok == 0 )); then
      _aff_runner_offend "scripts/lib/test-affected-paths.sh:0" INDEX-UNBOUND
    fi
  done
  if (( _aff_runner_off_n > 0 )); then _aff_runner_class=semantic; return 0; fi
  # A diff that registers nothing is not a registration-only edit (a comment-only change could not
  # alter behaviour, but the claim this class makes is "adds new suites"): it keeps the full fallback.
  if (( ${#_aff_runner_added_labels[@]} == 0 )); then _aff_runner_class=undecidable; _aff_runner_reason="no-registration"; return 0; fi
  # The post-image blob id of every changed file must be the id the diff reports: otherwise the
  # file bash will run holds bytes the diff text did not show (skip-worktree, assume-unchanged, a
  # clean filter). Fails closed.
  _hi=0
  for _a in ${_hfiles[@]+"${_hfiles[@]}"}; do
    _hv="$(_aff_rd_hash "$_a")" || _hv=""
    if [[ -z "$_hv" || "$_hv" != "${_hvals[$_hi]}"* ]]; then
      _aff_runner_class=semantic
      _aff_runner_off_n=1
      _aff_runner_offenders=("${_a}:0 G2-postimage")
      return 0
    fi
    _hi=$(( _hi + 1 ))
  done
  # A trigger file the diff does not show must be byte-identical to its merge-base blob: a file hidden
  # from git (skip-worktree / assume-unchanged) never appears in the diff at all.
  for _f in scripts/test-all.sh scripts/lib/test-affected-paths.sh; do
    _ok=0
    for _a in ${_hfiles[@]+"${_hfiles[@]}"}; do
      if [[ "$_a" == "$_f" ]]; then _ok=1; fi
    done
    if (( _ok == 1 )); then continue; fi
    _hv="$(_aff_rd_hash "$_f")" || _hv=""
    _bh="$(_aff_rd_base_hash "$_f")" || _bh=""
    if [[ -z "$_hv" || "$_hv" != "$_bh" ]]; then
      _aff_runner_class=semantic
      _aff_runner_off_n=1
      _aff_runner_offenders=("${_f}:0 G2-postimage")
      return 0
    fi
  done
  # G4: both post-images must parse. `-n` only parses; the ambient environment cannot run code.
  for _f in scripts/test-all.sh scripts/lib/test-affected-paths.sh; do
    if [[ -L "$_root/$_f" || ! -f "$_root/$_f" ]] \
       || ! env -u BASH_ENV -u ENV bash --noprofile --norc -n "$_root/$_f" >/dev/null 2>&1; then
      _aff_runner_class=semantic
      _aff_runner_off_n=1
      _aff_runner_offenders=("${_f}:0 G4-syntax")
      return 0
    fi
  done
  _aff_runner_class=registration-only
  return 0
}

# Does this run's diff touch any of the given paths? Used to decline suites that guard code the
# diff does not reach. An entry WITHOUT a `^` mark is a substring match, matching the existing
# infra check: over-matching a path that merely CONTAINS the string errs toward RUNNING the
# suite, which is the safe direction. A `^`-marked entry (minted by `_affected_add_edge`) is
# ANCHORED instead — see `_diff_edge_hit` above — and errs toward NOT running on a path that
# only contains the word; knowledge-base/project/specs/archive/20261013-062704-feat-affected-parallel-test-gate/
# edge-anchoring-corpus.md records the measurement behind that trade.
#
# `_diff_touches --pr-gated <paths...>` (ADR-262) is the one call-site opt-in for a self-test
# mutation battery that should ALSO decline on a pull_request CI run. Everything else keeps the
# ADR-181 contract: under CI a decline is unreachable. The flag changes exactly one thing: the `CI`
# bypass is skipped when CI is set AND GITHUB_EVENT_NAME is `pull_request` AND this is not an
# enumeration AND the in-runner canary below has not tripped. `push`, `merge_group`,
# `workflow_dispatch`, `schedule`, an unset event name, `--full` and SOLEUR_TEST_FORCE_ALL=1 all
# still run the suite, so the full battery is retained on every main push and on the 6-hourly
# main-health-monitor run, which is ADR-262's coverage backstop.
#
# Reads a VARIABLE via a herestring, never `producer | grep -q`. Under this script's `set -o
# pipefail` that pipeline reports non-zero when grep exits on a match while the producer is
# still writing (SIGPIPE 141), which would make the condition evaluate FALSE despite the match —
# a fail-open whose likelihood scales with diff size. A herestring has no producer to kill.
_diff_touches() {
  local _pr_gated=0
  if [[ "${1:-}" == "--pr-gated" ]]; then _pr_gated=1; shift; fi
  # The FORCE_ALL and --full bypasses are UNCONDITIONAL early returns, not flags consulted later;
  # the CI bypass is unconditional too, except for the --pr-gated PR arm below.
  #
  # Under CI a decline is therefore UNREACHABLE rather than merely detected — EXCEPT for a
  # `--pr-gated` call site on a pull_request event (ADR-262), below. That is strictly
  # stronger than the assertion this replaced, and it is what keeps main-health-monitor green:
  # on `main` both diff refs resolve and return EMPTY, so _diff_detect_ok is 1 (the fail-SAFE
  # arm does not rescue it) and every gated suite would decline — an "assert no skips occurred"
  # design would have reddened that workflow every six hours.
  #
  # Written as explicit `if` blocks rather than `[[ … ]] && return 0`. Under this script's
  # `set -e` the short form's exit status depends on the CALL SITE — harmless inside an `if`
  # condition, an abort anywhere else — and a predicate that decides whether suites run must not
  # carry a landmine for the next caller.
  if [[ "${SOLEUR_TEST_FORCE_ALL:-}" == "1" ]]; then return 0; fi
  # --full (#8322): the whole battery is the ask, so no diff-based gate may
  # decline. Distinct from the FORCE_ALL arm above so the help text can name a
  # spelling an operator will actually find.
  if (( _FULL_GATE == 1 )); then return 0; fi
  if [[ -n "${CI:-}" ]]; then
    # PR ARM (ADR-262). Every condition below is an AND, and any miss falls back to "run": an
    # unset/other event name, an enumeration (--enumerate* answers "what is registered", ADR-242
    # decision 5, so it must stay byte-identical under the PR env), a call site that did not opt in,
    # or a tripped canary. Explicit `if` blocks, not `[[ … ]] && …`, for the set -e reason above.
    if (( _pr_gated == 1 )) && (( _ENUMERATE != 1 )) \
       && [[ "${GITHUB_EVENT_NAME:-}" == "pull_request" ]] \
       && [[ "${_pr_gate_canary_failed:-0}" != "1" ]]; then
      :
    else
      return 0
    fi
  fi
  # Fail SAFE, not fail quiet: a diff the runner could not determine RUNS everything.
  #
  # BOTH arms, not just the range. The HEAD arm is what sees UNCOMMITTED work, and it can fail
  # independently — a sibling process holding `index.lock` while `git diff` refreshes the index is
  # the realistic case in this repo, where parallel worktrees are the documented workflow. With
  # only the range arm consulted, that failure is swallowed: the range looks clean, and the battery
  # declines on a working tree carrying exactly the edits it guards.
  if [[ "$_diff_detect_ok" == 0 || "$_diff_head_ok" == 0 ]]; then return 0; fi
  # A call site whose edge array resolves to NOTHING is not a decline — an emptied/unset array
  # would otherwise pass the loop zero times and return 1, skipping the suite on every
  # pull_request diff. Fail toward run; the linter's non-empty/floor checks own the regression.
  if (( $# == 0 )); then return 0; fi
  local p
  for p in "$@"; do
    case "$p" in
      \^*)
        if _diff_edge_hit "${p#^}"; then return 0; fi
        ;;
      *)
        # `[[ == ]]` with the operand quoted is a literal substring match — the
        # same semantics as the fixed-string grep it replaces, minus one fork +
        # herestring per edge per registration (the affected pre-pass calls this
        # ~440 times against multi-element edge sets).
        if [[ "$_diff_names" == *"$p"* ]]; then return 0; fi
        ;;
    esac
  done
  return 1
}

# IN-RUNNER CANARY for the PR arm (ADR-262). Evaluates the predicate once against fabricated diff
# names before the first gated call: a name carrying a gate-machinery path MUST run, and (only when
# the real diff was determinable, otherwise the fail-safe arm legitimately answers "run") an unrelated
# name MUST decline. A regression that makes the predicate decline everything or accept everything
# prints PR_GATE_CANARY_FAILED and forces run-all for the rest of this run. This defeats an accidental
# predicate regression at runtime, NOT a coordinated edit of the predicate and this canary together
# (ADR-262 residual R2).
_pr_gate_canary_failed=0
if [[ -n "${CI:-}" && "${GITHUB_EVENT_NAME:-}" == "pull_request" && "${SOLEUR_TEST_FORCE_ALL:-}" != "1" ]] \
   && (( _ENUMERATE != 1 )) && (( _FULL_GATE != 1 )); then
  _canary_saved="$_diff_names"
  _diff_names="scripts/test-all.sh"
  if _diff_touches --pr-gated "scripts/test-all.sh"; then :; else _pr_gate_canary_failed=1; fi
  _diff_names="canary/unrelated-path.txt"
  if [[ "$_diff_detect_ok" == 1 && "$_diff_head_ok" == 1 ]] && _diff_touches --pr-gated "scripts/test-all.sh"; then
    _pr_gate_canary_failed=1
  fi
  _diff_names="$_canary_saved"
  if (( _pr_gate_canary_failed == 1 )); then
    echo "PR_GATE_CANARY_FAILED: the pull_request predicate misclassified a fabricated diff; every --pr-gated battery runs in this job (ADR-262). Fix _diff_touches or its call sites in scripts/test-all.sh; nothing is skipped in this run, so the cost is runner time only." >&2
    # An annotation, so a regression is visible on the PR page and not only in a log nobody opens.
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::warning title=PR_GATE_CANARY_FAILED::the pull_request battery gate misclassified a fabricated diff and fell back to running every battery (ADR-262)"; fi
  fi
fi

# --- Affected classification (#8322) -----------------------------------------
#
# `_affected_classify <label> <argv...>` fills two globals: `_AC_CLASS` —
# `group` | `always_on` | `edge:<consumed|declared|derived>` | `unclassified` —
# and `_AC_EDGES`, the path set an `edge:*` class tests against `_diff_names`.
# The precedence order is load-bearing:
#
#   0. group — an explicit TEST_GROUP=<g> ask bypasses the affected axis
#      ENTIRELY: the operator named the group, so every registration that
#      reaches this point selects. Without this rung TEST_GROUP=infra would
#      edge-test the infra runner against a diff that does not touch infra,
#      decline it, and let `_infra_ran` record coverage for a suite that never
#      executed — the false-green this ordering exists to close.
#   1. always_on — verdict is a property of the whole tree, never of a diff.
#   2. consumed — the relevance arrays are the affected edge: the diff
#      that makes the suite relevant is the diff that selects it.
#   3. declared — AFFECTED_<LABEL>_PATHS, conventionally in scripts/lib/test-affected-paths.sh
#      (an array shared with a --pr-gated suite lives in the relevance lib instead — #9340).
#   4. derived — argv literals, `-c` payload paths, name-stem conventions, and
#      the source/import closure of the suite file itself.
#
#   Rungs 2–3 UNION with rung 4 rather than replace it: a declared array
#   records only what derivation could not reach AT WRITE TIME, so a
#   dependency the suite gains afterwards must widen its edge set — never be
#   shadowed by the declaration into a silent decline. The label keeps
#   provenance; the edge set is declared ∪ derived.
#   5. unclassified — SELECTS anyway. A suite the derivation cannot reach runs
#      rather than skipping; the census linter is what makes that state loud.
#
# Bash 3.2: no `declare -A`, no `declare -n`. Edge arrays are resolved by NAME
# through eval (the linter uses the same idiom), and per-registration state is
# ordinal-indexed on `_shard_ordinal`.

# ANY change from here through `_affected_derive` must keep selection byte-identical. ADR-242 decision 16 owns the proof:
# `bash scripts/affected-prepass-bench.sh --base <rev>` (exit 0), or the per-file and whole-stream comparison of its #13221 amendment.
_AC_CLASS=""
# bash >= 5.2 turns `patsub_replacement` on (`&` in a `${v//pat/repl}` replacement expands to the match), which
# made a captured value containing `&` resolve differently from bash 3.2. Off = literal everywhere. It applies
# to the rest of the runner process; nothing after this line uses `&` in a replacement. Keep it at column 0,
# directly below the declaration above (scripts/test-affected-derive.test.sh extracts from `_AC_CLASS=""`).
shopt -u patsub_replacement 2>/dev/null || true
# A command that feeds the derive and fails is NOT "no match" (#14651, ADR-242 decision 3): its file would lose edges and the
# selection would narrow. Every such command ends in `|| _affected_feed_broken`; the first failure stays here as
# "<status> <file or label>" and nothing clears it. The selection walk and _affected_emit_receipt read it after each classify, and
# _adc_store stores no record once it is set.
_AFF_FEED_BROKEN=""
_affected_feed_broken() { # <file or label> <status>
  if [[ -z "$_AFF_FEED_BROKEN" ]]; then
    local LC_ALL=C _n
    _n="${1//[!A-Za-z0-9_.\/:-]/?}"   # the name is printed on a line that machines split at tabs
    _AFF_FEED_BROKEN="$2 ${_n:0:200}"
  fi
  return 0
}
_affected_feed_rc() { # <status of the first command> [<status of each later one>...]
  # 1 is grep's "no match". Among several failures the LAST names the cause: when sed or sort stops early, the grep in front of it
  # dies of SIGPIPE.
  local _s _bad=0
  if (( $1 > 1 )); then _bad="$1"; fi
  shift
  for _s in ${1+"$@"}; do if (( _s != 0 )); then _bad="$_s"; fi; done
  return "$_bad"
}
_AC_EDGES=()
# Membership shadow of `_AC_EDGES` (newline-bracketed: `\n^a\n^b\n`): "already present?" is one string test, not
# an array scan. The array stays the ordered store; every assignment site goes through
# `_affected_reset_edges`/`_affected_resolve_edges` (scripts/test-affected-derive.test.sh R4 pins that).
_AC_ESET=$'\n'

_affected_in_list() {
  local _l="$1"; shift
  local _e
  for _e in "$@"; do
    if [[ "$_e" == "$_l" ]]; then return 0; fi
  done
  return 1
}

# The one reset: empties the array AND its shadow set. Defined between _affected_in_list and
# _affected_add_edge so the extraction in scripts/test-all-affected.test.sh (t11/m9) carries it.
_affected_reset_edges() {
  _AC_EDGES=()
  _AC_ESET=$'\n'
}

# Resolve an array by NAME into _AC_EDGES. eval is the bash-3.2-safe indirection;
# the element expansion is double-quoted inside so labels/edges containing
# spaces survive verbatim. The name is validated first (it reaches `eval`), and the
# shadow set is rebuilt from the loaded members because this site fills the array
# without going through _affected_add_edge.
_affected_resolve_edges() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 0
  eval "_AC_EDGES=( \${$1[@]+\"\${$1[@]}\"} )"
  local _e _nl=$'\n'
  _AC_ESET="$_nl"
  for _e in ${_AC_EDGES[@]+"${_AC_EDGES[@]}"}; do
    case "$_e" in *"$_nl"*) continue ;; esac
    _AC_ESET+="${_e}${_nl}"
  done
}

# --- derive-input recording (the cross-run derive cache, #9812) ---------------------------------
# The derive is a pure function of its inputs; to cache its output across runs the wrapper records
# every input the derive consults — file reads (recorded at _affected_file_edges entry, covering
# both fresh reads and _FE_FILES memo replays) and every existence probe. `_affected_probe` IS the
# probe: same truth table as the bare `[[ -<k> ]]` it replaces, plus a recording side-channel active
# only while the cache wrapper holds _ADC_REC=1. When the cache lib was never sourced the slots are
# unset and the ${...:-} guards make recording a no-op — the probe still evaluates correctly
# (degrade-never-block, the _AFF_LIB class of contract). The `[[ -d "$PWD" ]]` liveness probe
# (_wt_missing_die) is named-exempt: it is not an edge input.
_affected_probe() { # <e|f|d> <path> — evaluate the [[ -<k> path ]] test; record it when caching
  local _k="$1" _pp="$2" _rc=0
  case "$_k" in
    e) [[ -e "$_pp" ]] || _rc=$? ;;
    f) [[ -f "$_pp" ]] || _rc=$? ;;
    d) [[ -d "$_pp" ]] || _rc=$? ;;
    *) return 1 ;;
  esac
  if (( ${_ADC_REC:-0} )); then
    case "$_pp" in
      # An operand carrying \n or \t could never be written into a record faithfully, so poison the
      # record: the store refuses it whole rather than write an under-recorded set. The one-field entry
      # is the poison that TRAVELS: it lands in this file's _FE_PROBESETS slice, so every memo consumer
      # replays it and its store refuses too.
      *$'\n'*|*$'\t'*) _ADC_REC_BAD=1; _ADC_REC_PROBES+=("unrecordable") ;;
      # Append only. A "seen already?" test here costs the whole list per probe, and it hid probes from the
      # slice of the second file that made them (#13221); _adc_store drops the repeats once.
      *) _ADC_REC_PROBES+=("${_k}"$'\t'"${_rc}"$'\t'"${_pp}") ;;
    esac
  fi
  return $_rc
}

# Record a file the derive's output depends on. Called at _affected_file_edges entry so both the
# fresh-read and the _FE_FILES memo-replay arms count it. Deduped via the newline-bracketed shadow.
_affected_rec_read() { # <path>
  (( ${_ADC_REC:-0} )) || return 0
  case "${_ADC_REC_RSET:-$'\n'}" in
    *$'\n'"$1"$'\n'*) return 0 ;;
  esac
  _ADC_REC_READS+=("$1")
  _ADC_REC_RSET+="$1"$'\n'
  return 0
}

# The declared/consumed twin of _affected_add_edge (#9441) — IDENTICAL minus
# the `[[ -e ]]` filter. The `-e` probe exists for DERIVED tokens (argv words,
# `-c` payload strings, resolved source paths) where a non-resolving token is
# garbage that must never mint. A DECLARED entry is the opposite claim: it is
# the operator's own statement of what the suite guards, so a subject the diff
# DELETES must still mint its edge — that diff is exactly the one the suite
# exists for (the ADR-242 D12 clause this reverses). Because the `-d`
# normalisation can no longer prove dir-ness once the subject is gone, the
# declared SPELLING carries it: `dir/` mints `^dir/` (a prefix a deleted
# tree's diff lines still match) while slash-less `dir` mints `^dir` (an
# exact line a diff can never produce) — which is why the census linter
# rejects slash-less existing directories in declared arrays. Placed between
# _affected_in_list() and _affected_add_edge() so the extraction span of
# scripts/test-all-affected.test.sh rows t11/m9/m9b carries it verbatim.
_affected_add_declared_edge() {
  local _p="$1" _nl=$'\n' _g
  # A newline in a name would forge two entries in the shadow set; it cannot arise from `read` lines.
  case "$_p" in *"$_nl"*) return 0 ;; esac
  case "$_p" in
    glob:*)
      # Same glob arm as _affected_add_edge, one classifier: malformed mints
      # the verbatim always-match (widen-only), a metachar-free payload
      # recurses as a literal path — through THIS function, so a declared
      # `glob:<literal>` naming a deleted path keeps its edge too.
      _g="${_p#glob:}"
      case "$_g" in
        *[\*?[]*) : ;;                      # a metachar is present — the glob grammar applies
        *) _affected_add_declared_edge "$_g"; return 0 ;;   # none: a literal path entry
      esac
      declare -F _affected_glob_split >/dev/null && _affected_glob_split "$_g" || _AGS_CLASS=malformed
      case "$_AGS_CLASS" in
        dir)
          if _affected_probe d "$_AGS_HEAD"; then _p="^glob:${_g}"; else _p="^${_AGS_HEAD}"; fi ;;
        root)
          _p="^glob:${_g}" ;;
        *) _p="^glob:${_p}" ;;          # malformed (every why) → verbatim always-match
      esac
      ;;
    *)
      # No `[[ -e ]]` — that is the whole difference from _affected_add_edge.
      case "$_p" in
        .|..|./*|../*) ;;
        *)
          if _affected_probe d "$_p"; then _p="${_p%/}/"; fi
          _p="^$_p"
          ;;
      esac
      ;;
  esac
  [[ "${_AC_ESET-}" == *"${_nl}${_p}${_nl}"* ]] && return 0
  _AC_EDGES+=("$_p")
  [[ -n "${_AC_ESET-}" ]] || _AC_ESET="$_nl"
  _AC_ESET+="${_p}${_nl}"
}

# Append an edge if it resolves inside the repo and is not already present.
# `[[ -e ]]` is the whole test: argv words, `-c` payload tokens and resolved
# source/import paths are all filtered through it, so garbage never lands in
# the edge set. A surviving edge is stored ANCHORED (#9307): `^dir/` for a
# directory (a path prefix), `^file` for a file (an exact line), `^glob:` for a
# declared `glob:<literal-head>/<glob-tail>` entry (#9813) -- see _diff_edge_hit.
# Anything rooted at `.`/`..` keeps the legacy unanchored form:
# `.` names the whole tree, and an anchored `^./` could never match a diff line,
# which would turn a select-everything edge into a select-nothing one.
# DECLARED and CONSUMED entries do NOT come through here (#9441): they re-enter
# via _affected_add_declared_edge above — same function minus this filter.
_affected_add_edge() {
  local _p="$1" _nl=$'\n' _g
  # A newline in a name would forge two entries in the shadow set; it cannot arise from `read` lines.
  case "$_p" in *"$_nl"*) return 0 ;; esac
  case "$_p" in
    glob:*)
      # Third declared-entry kind (#9813): glob:<literal-head>/<glob-tail> — a diff
      # line under <literal-head> matching <glob-tail>. Minted `^glob:<pattern>`;
      # the hit arm in _diff_edge_hit owns the match. Fail-toward-match at every
      # step: a missing head dir degrades to `^<head>/` — the dir-prefix edge the
      # entry replaced, never narrower; a malformed entry mints `^glob:<entry
      # verbatim>`, which the hit arm's own malformed rule matches (a bare `^`
      # would evaluate `*\n\n*` and narrow).
      _g="${_p#glob:}"
      case "$_g" in
        *[\*?[]*) : ;;                      # a metachar is present — the glob grammar applies
        *) _affected_add_edge "$_g"; return 0 ;;   # none: a literal path entry
      esac
      # malformed-shape invariant — ONE doctrine, ONE classifier: every bash
      # site classifies through _affected_glob_split (this mint arm and its
      # declared/consumed twin _affected_add_declared_edge, the
      # in-flight revalidation in _diff_edge_hit's glob:* arm, the census arm in
      # scripts/lint-orphan-test-suites.sh, and materialise() in
      # scripts/lint-orphan-test-suites.test.sh); the covers() oracle in
      # scripts/test-affected-kb-consumers.test.sh is the surviving Python
      # mirror pinned by differential fixtures (the edge_hit() mirror retired
      # with the S4 evidence layer, 2026-11-09). The GLOBENT line shape in the registration-only
      # classifier is a DELIBERATE SUPERSET (admits e.g. `../` heads): admission
      # only marks a diff registration-only, a malformed member still mints
      # always-match here, and the census REDs it — the superset can never narrow.
      # The grammar is a CLOSED charset (any byte outside [-A-Za-z0-9_./:*]'s
      # entry set is malformed — ? [ \ space : are all outside it) and the head
      # must be a clean repo-relative prefix: a `..` or `/`-headed glob can pass
      # a -d probe while matching no diff line ever — a dead edge that narrows.
      # Note the arm also intercepts `glob:`-spelled tokens minted from file
      # CONTENT (not only declared arrays): a metachar-bearing one mints
      # malformed → always-match (widen-only by design); a metachar-free one
      # takes the literal-path recursion above — a real edge if the path exists,
      # nothing otherwise.
      # Fail-wide guard (symmetric with the hit arm): the receipt path
      # (_affected_emit_receipt → _affected_classify → _affected_derive) reaches
      # this arm outside the _AFF_LIB_OK gate, so a missing helper mints the
      # verbatim always-match — never an rc-127 silent narrow under `set -e`.
      # Dormant today: the declared-array walk exits at index-missing under
      # _AFF_LIB_OK==0 and file-content glob: tokens die at the -e probe, so
      # only a direct argv token reaches it — pinned by t16 in
      # test-all-affected.test.sh, which drives _affected_add_edge unsourced.
      declare -F _affected_glob_split >/dev/null && _affected_glob_split "$_g" || _AGS_CLASS=malformed
      case "$_AGS_CLASS" in
        dir)
          # Well-formed: probe the head dir — present mints `^glob:<pattern>`,
          # absent degrades to `^<head>/` (the dir-prefix edge the entry
          # replaced, never narrower).
          if _affected_probe d "$_AGS_HEAD"; then _p="^glob:${_g}"; else _p="^${_AGS_HEAD}"; fi ;;
        root)
          # Root-anchored (#10198): no -d probe — the repo root is always
          # present, so the entry mints its real edge unconditionally.
          _p="^glob:${_g}" ;;
        *) _p="^glob:${_p}" ;;          # malformed (every why) → verbatim always-match
      esac
      ;;
    *)
      [[ -n "$_p" ]] && _affected_probe e "$_p" || return 0
      case "$_p" in
        .|..|./*|../*) ;;
        *)
          if _affected_probe d "$_p"; then _p="${_p%/}/"; fi
          _p="^$_p"
          ;;
      esac
      ;;
  esac
  [[ "${_AC_ESET-}" == *"${_nl}${_p}${_nl}"* ]] && return 0
  _AC_EDGES+=("$_p")
  [[ -n "${_AC_ESET-}" ]] || _AC_ESET="$_nl"
  _AC_ESET+="${_p}${_nl}"
}

# Cheap relative-path normaliser: collapses `./` and `seg/../` enough to make
# `source ../lib/x.sh`-style references land repo-relative. Bounded loop, never
# recursive; a path that escapes the repo root is dropped by the caller's
# `-e` test (or by the leading-`/`/`..` rejection below).
_affected_normpath() {
  # Result via _NP, not stdout: this runs per extracted token, and a command-substitution call would fork each time.
  _NP="$1"
  _NP="${_NP#./}"
  local _i _pre _post _seg _out
  for _i in 1 2 3 4 5 6; do
    case "$_NP" in *../*|*/..) ;; *) break ;; esac
    case "$_NP" in
      *[![:ascii:]]*|*$'\n'*)
        # sed decides here, in the C locale: in a UTF-8 one its `[^/]` does not match an invalid byte, and the segment would stay.
        _NP="$(printf '%s' "$_NP" | LC_ALL=C sed -e 's|^\./||' -e 's|/\./|/|g' -e 's|[^/][^/]*/\.\./||g' -e 's|[^/][^/]*/\.\.$||')" \
          || { _affected_feed_broken "${_f:-unknown}" "$?"; break; }
        continue
        ;;
    esac
    # The same four expressions in bash, one pass each, INCLUDING what they leave alone: one pass never looks at text
    # it has already produced, so it takes every second `..` of a run, and an empty segment (`a//..`) is not removed.
    # Selection depends on both (the N rows of scripts/test-affected-derive.test.sh).
    _NP="${_NP#./}"
    _NP="${_NP//\/.\///}"
    _out="" _post="$_NP"
    while [[ "$_post" == *"/../"* ]]; do
      _pre="${_post%%/../*}"; _post="${_post#*/../}"; _seg="${_pre##*/}"
      if [[ -n "$_seg" ]]; then _out+="${_pre%"$_seg"}"; else _out+="$_pre/"; _post="../$_post"; fi
    done
    _NP="$_out$_post"
    if [[ "$_NP" == *"/.." ]]; then
      _pre="${_NP%/..}"; _seg="${_pre##*/}"
      [[ -z "$_seg" ]] || _NP="${_pre%"$_seg"}"
    fi
  done
}

# The tail shared by both extraction passes: variable substitution, absolute/
# escape rejection, normalisation, dedup-add. A dotted name that resolves to
# nothing literal is read as a Python module (`from pkg.mod import x`,
# `import pkg.mod`) and re-tried as pkg/mod.py — Python imports are unquoted,
# which the quoted-import arms of the sed chain never see.
_ET_NOD1=0   # 1 while the D1 fallback re-runs a token with the cd-target resolution switched off
_EB_HIT=0    # set by _affected_buf_add when the path it was offered EXISTS (a duplicate still counts)
_affected_edge_token() {
  local _p="$1" _alt=""
  _EB_HIT=0
  # `$(dirname …)` substitutions run BEFORE the quote-strip: the token may
  # legitimately carry quotes inside `$(dirname "$0")`, and stripping first
  # would cut it to `$(dirname` — which is how these tokens arrive.
  # Here and below, a plain string test in front of a pattern asks for a literal the pattern cannot match without.
  # It only saves the match attempt; it must never be narrower than the pattern.
  if [[ "$_p" == *'$(dirname "$'* ]]; then
    _p="${_p//\$\(dirname \"\$\{BASH_SOURCE\[0\]\}\"\)/$_fdir}"
    _p="${_p//\$\(dirname \"\$0\"\)/$_fdir}"
  fi
  # `X="$(cmd)" || X=""` fallback assignments: the var map's greedy quoted capture carries the
  # ` || X="` tail into the value, so a resolved operand arrives as `<val>" || <name>="<rest>`
  # (the probe idiom `libdir="$(cd …)" || libdir=""` in the stem-minted SUT learning). Remove the
  # residue before any arm runs — the quote-strip below would otherwise cut the token at that `"`
  # and drop `<rest>` (widen-only: `" || <name>="` is never a path byte, and a token whose residue
  # was already absent is untouched).
  if [[ "$_p" == *'" || '* ]]; then _p="${_p//\" || [A-Za-z_]*=\"/}"; fi
  # `$(cd "<dir>[/..]" && pwd[ -P])` resolves to its cd TARGET, normalised (D1, #9307): the dirname
  # substitutions above have already turned `<dir>` into the file's own directory, so
  # `REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"` names the repo root two levels up.
  # The greedy replacements below collapse the whole substitution to `$_fdir` and LOSE the `/..`, which
  # put `$REPO_ROOT/lib/x.sh` one or two levels below the repo root and dropped the edge; they stay as the
  # fallback for any spelling this pattern does not match. A redirect between the target and `&& pwd`
  # is tolerated — the probe idiom `source "$(cd "<dir>" 2>/dev/null && pwd)/x.sh"` carries `2>/dev/null`
  # or `2>&1` there (the unwalked-SUT learning, 2026-11-02); any other spelling falls to the greedy arm.
  if (( _ET_NOD1 == 0 )) && [[ "$_p" == *'$(cd'* ]] && [[ "$_p" =~ \$\(cd[[:space:]]+\"?([^\"\&\)]+)\"?([[:space:]]+2[>](/dev/null|&1))?[[:space:]]*\&\&[[:space:]]*pwd([[:space:]]+-P)?\) ]]; then
    local _cdm="${BASH_REMATCH[0]}" _cdt="${BASH_REMATCH[1]}"
    # An unquoted target comes with what stands between it and the `&&`: blanks and at most one redirect. The strip below must
    # know each redirect that the regex above accepts (`2>&1` cannot be in the capture, which stops at `&`): change both together.
    _cdt="${_cdt%"${_cdt##*[![:space:]]}"}"
    if [[ "$_cdt" == *[[:space:]]'2>/dev/null' ]]; then _cdt="${_cdt%2>/dev/null}"; _cdt="${_cdt%"${_cdt##*[![:space:]]}"}"; fi
    # Only a FULLY resolved target is normalised: `cd "$REPO_ROOT/.." && pwd` (a variable rebuilt from a
    # variable) cannot be resolved here, and normpath would collapse its `$REPO_ROOT/..` to `.`, a path that
    # is not what the file means. Such a token keeps the greedy fallback below, exactly as before.
    if [[ "$_cdt" != *'$'* ]]; then
      _affected_normpath "$_cdt"
      # normpath leaves `app/` or an empty string for a target that is a directory or the repo root
      _cdt="${_NP%/}"; [[ -n "$_cdt" ]] || _cdt="."
      _alt="$_p"
      _p="${_p/"$_cdm"/$_cdt}"
    fi
  fi
  # `$(cd "$(dirname …)" && pwd -P)/rest` — the physical-path idiom — resolves
  # to the file's own directory too. The glob is greedy; on the single-`$(cd)`
  # tokens the extractor emits that is exactly the span to replace.
  if [[ "$_p" == *'$(cd'* ]]; then
    _p="${_p//\$\(cd*pwd*-P\)/$_fdir}"
    _p="${_p//\$\(cd*pwd\)/$_fdir}"
  fi
  _p="${_p#\"}"; _p="${_p#\'}"
  _p="${_p%%[\"\']*}"
  if [[ "$_p" == *'$'* ]]; then
    _p="${_p//\$HERE/$_fdir}"
    _p="${_p//\$\{HERE\}/$_fdir}"
    _p="${_p//\$SCRIPT_DIR/$_fdir}"
    _p="${_p//\$\{SCRIPT_DIR\}/$_fdir}"
    _p="${_p//\$REPO_ROOT/.}"
    _p="${_p//\$\{REPO_ROOT\}/.}"
    _p="${_p//\$ROOT_DIR/.}"
    _p="${_p//\$\(dirname \"\$\{BASH_SOURCE\[0\]\}\"\)/$_fdir}"
    _p="${_p//\$\(dirname \"\$0\"\)/$_fdir}"
  fi
  _p="${_p#"$PWD"/}"
  # A rejected spelling becomes the empty string (which _affected_buf_add ignores) instead of returning here, so the
  # D1 fallback below also runs for a token D1 resolved to the repo root or outside it.
  case "$_p" in
    /*|../*|..|.) _p="" ;;
    *)
      _affected_normpath "$_p"; _p="$_NP"
      case "$_p" in ../*|..|.) _p="" ;; esac
      ;;
  esac
  if [[ -n "$_p" ]]; then
    if _affected_probe e "$_p"; then
      _affected_buf_add "$_p" 1
    elif [[ "$_p" != */* && "$_p" == *.* ]] && [[ "$_p" =~ ^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+$ ]]; then
      _p="${_p//.//}.py"
      _affected_buf_add "$_p"
    fi
  fi
  # The D1 target resolved to a path that names nothing (`R="$(cd "$(dirname "$0")/../.." && pwd)"; bash "$R/other/y.sh"` on
  # one line carries the whole line as one token, so `$R` expands to a value that ends in the rest of the line): the greedy
  # collapse D1 pre-empted gave that token the file's own directory, and dropping it would NARROW selection. D1 may only
  # widen, so a token it left without an edge is re-run exactly as it was before D1 existed.
  if [[ -n "$_alt" ]] && (( _EB_HIT == 0 )); then
    _ET_NOD1=1; _affected_edge_token "$_alt"; _ET_NOD1=0
  fi
}

# The source/import closure of one file: `source X`, `. X`, `from 'X'`,
# `import 'X'`, `import pkg.mod`, `require('X')`, plus variable-indirect
# invocations (`source "$GATE"`, `bash "$POLL"`, `python3 "$MOD"`) resolved
# against VAR=literal assignments in the same file — the tests/scripts
# harness convention carries its SUT behind exactly those names. `$HERE`,
# `$SCRIPT_DIR`, `$REPO_ROOT` and `$(dirname …)` resolve against the file's
# own directory; repo-root variables resolve to the runner's cwd
# (registrations run from the repo root).
# File-level memo: a file's edge set depends only on the file, but the closure
# walk revisits the same shared helpers (gate-suite-harness, test-helpers) once
# per suite — ~440 suites × ~10 shared files each re-scanned is the difference
# between seconds and minutes. Parallel arrays, not assoc: bash 3.2.
_FE_FILES=()
_FE_EDGES=()
# _FE_PROBESETS is the #9812 parallel memo: EVERY probe a file's extraction made, newline-separated. A memo hit
# must hand the consumer's cache record the SAME input set the extractor's record carries — without
# it, a path that probed-miss inside a shared helper validates forever for every memo consumer, and
# creating that file later would narrow their selection silently (review P1).
_FE_PROBESETS=()
# _FE_RECTRACKED: parallel flag — 1 when the entry's extraction ran under _ADC_REC=1 (slice exists),
# 0 when it ran cold. A memo consumer recording under REC=1 refuses to store on a 0-flagged entry.
_FE_RECTRACKED=()
# Index slots (#13221). `_fx_<key>` holds a file's position in _FE_FILES, `_vx_<name>` (local to one extraction) a
# variable's position in _vn: a scalar per name is what bash 3.2 has instead of an associative array. A slot is used as an array
# index, which EVALUATES it, so none may come from the environment: clear both families, and the flag that says a
# variable index exists, before the first lookup.
# shellcheck disable=SC2046 # one word per name on purpose
unset -v $(compgen -v _vx_) $(compgen -v _fx_) _have_vx || true

# `_FE_BUF` is the per-file accumulator: _affected_file_edges_uncached and
# _affected_edge_token append through _affected_buf_add so the _FE_ memo records
# the file's complete edge set — recording only what survived _AC_EDGES dedup
# would silently drop edges another suite already contributed, and replaying
# that for a later suite would under-edge it.
_FE_BUF=()
_affected_buf_add() { # <path> [1 = the caller has just probed it and it exists]
  local _p="$1"
  [[ -n "$_p" ]] || return 0
  [[ "${2-}" == 1 ]] || _affected_probe e "$_p" || return 0
  _EB_HIT=1
  _affected_in_list "$_p" ${_FE_BUF[@]+"${_FE_BUF[@]}"} && return 0
  _FE_BUF+=("$_p")
}

# Substitute only the vars actually PRESENT in the string against the file's
# _vn/_vv map — a blind every-var sweep is ~60 expansions per token and was
# the dominant pre-pass cost. Re-loops so a value carrying another $VAR also
# resolves. Two caps bound it: 12 passes, and GROWTH of at most 4096 BYTES over the input (counted in the C
# locale, so it does not depend on the user's locale). A self-referential value (`P="$P:x"`, or any value
# repeating `$NAME` of itself or a partner) multiplies the string every pass: that is cost, not information,
# and it dominated the pre-pass until capped. The cap is checked before each pass, so the first pass always
# runs and one pass can overshoot it. LIMIT: a trip stops resolution, so a LATER variable on the same line stays
# `$VAR` and dies at the caller's `-e` filter -- an edge behind a value that large is not minted (the 12-pass
# cap alone would have resolved it). Selection is identical on today's corpus (scripts/affected-prepass-bench.sh);
# a future line that trips the cap can under-select.
_RV=""
_affected_resolve_vars() {
  _RV="$1"
  local LC_ALL=C _want _vi _iter=0 _cap
  # A separate statement on purpose: `local` expands its arguments BEFORE it applies LC_ALL=C, so computing
  # the cap on the `local` line counted characters in the caller's locale against a byte-counted loop test.
  _cap=$(( ${#1} + 4096 ))
  while [[ "$_RV" =~ \$\{?([A-Za-z_][A-Za-z0-9_]*) ]] && (( _iter < 12 && ${#_RV} <= _cap )); do
    _iter=$(( _iter + 1 ))
    _want="${BASH_REMATCH[1]}"
    if (( ${_have_vx:-0} )); then
      # The regex above limits $_want to [A-Za-z0-9_], so it is safe inside the eval. An empty slot = not defined.
      eval "_vi=\${_vx_$_want-}"
      [[ -n "$_vi" && "${_vn[$_vi]-}" == "$_want" ]] || break
    else
      # No index: only a caller that brings its own _vn/_vv gets here (test rows R2 to R3e), never the extraction.
      for (( _vi=0; _vi<${#_vn[@]}; _vi++ )); do
        if [[ "${_vn[$_vi]}" == "$_want" ]]; then break; fi
      done
      (( _vi < ${#_vn[@]} )) || break
    fi
    _RV="${_RV//\$${_want}/${_vv[$_vi]}}"
    _RV="${_RV//\$\{${_want}\}/${_vv[$_vi]}}"
  done
  # The while exits on a FALSE `=~` — status 1 — which under `set -e` aborts
  # any caller using this as a plain statement. Always return 0.
  return 0
}

# The slot name for a path, via _MK. Two paths can share one (`a-b.sh`, `a_b.sh`), so a slot only suggests a position and
# the reader checks the path there. C locale: every byte outside the class becomes `_`, whatever the caller's locale.
_affected_memo_key() {
  local LC_ALL=C
  _MK="_fx_${1//[!A-Za-z0-9]/_}"
}

_affected_file_edges() {
  local _f="$1"
  _affected_probe f "$_f" || return 0
  # Record the read BEFORE the memo check: a _FE_FILES replay still consumed the file's content —
  # the memo carries an earlier read of the same bytes the validator will re-hash.
  _affected_rec_read "$_f"
  # Every append below sets its slot, so an empty slot means "not seen yet" and skips the scan. A slot that names
  # another path was taken over by a path with the same key: scan from the start.
  local _ci _mk
  _affected_memo_key "$_f"; _mk="$_MK"
  eval "_ci=\${$_mk-}"
  if [[ -z "$_ci" ]]; then _ci=${#_FE_FILES[@]}; elif [[ "${_FE_FILES[$_ci]-}" != "$_f" ]]; then _ci=0; fi
  for (( ; _ci<${#_FE_FILES[@]}; _ci++ )); do
    if [[ "${_FE_FILES[$_ci]}" == "$_f" ]]; then
      # Replay the file's probe slice into the current record as ONE element: a string copy, no syscalls.
      # Its lines are the entries the extractor recorded (kind \t rc \t path); _adc_store splits them.
      # A memo entry populated under _ADC_REC=0 has NO slice (_FE_RECTRACKED) — replaying it into
      # a record would mint an under-recorded input set. Poison the record instead: the edges are
      # still correct for this process, the record is just never stored. (Unreachable today —
      # every caching context records from the first classify — belt for a future call site.)
      if (( ${_ADC_REC:-0} )) && [[ "${_FE_RECTRACKED[$_ci]:-0}" != "1" ]]; then
        _ADC_REC_BAD=1
      fi
      if (( ${_ADC_REC:-0} )) && [[ -n "${_FE_PROBESETS[$_ci]:-}" ]]; then
        _ADC_REC_PROBES+=("${_FE_PROBESETS[$_ci]}")
      fi
      local _ce
      _affected_split "${_FE_EDGES[$_ci]}" $'\n'
      for _ce in ${_ASL[@]+"${_ASL[@]}"}; do _affected_add_edge "$_ce"; done
      return 0
    fi
  done
  _FE_BUF=()
  local _fe_ps_start=0
  if (( ${_ADC_REC:-0} )); then _fe_ps_start=${#_ADC_REC_PROBES[@]}; fi
  _affected_file_edges_uncached "$_f"
  local _j _joined=""
  for _j in ${_FE_BUF[@]+"${_FE_BUF[@]}"}; do
    _affected_add_edge "$_j"
    _joined+="$_j"$'\n'
  done
  printf -v "$_mk" '%s' "${#_FE_FILES[@]}"
  _FE_FILES+=("$_f")
  _FE_EDGES+=("$_joined")
  # _FE_RECTRACKED marks whether the extraction ran under recording (its slice is trustworthy); a
  # legitimately empty slice (a file with no candidate tokens) stays distinguishable this way.
  if (( ${_ADC_REC:-0} )); then
    local _fe_ps=""
    # Only when something was recorded: printf with no operand would still write one blank line.
    if (( ${#_ADC_REC_PROBES[@]} > _fe_ps_start )); then
      printf -v _fe_ps '%s\n' "${_ADC_REC_PROBES[@]:$_fe_ps_start}"
    fi
    _FE_PROBESETS+=("${_fe_ps%$'\n'}")
    _FE_RECTRACKED+=("1")
  else
    _FE_PROBESETS+=("")
    _FE_RECTRACKED+=("0")
  fi
}

_affected_file_edges_uncached() {
  local _f="$1"
  local _fdir
  case "$_f" in */*) _fdir="${_f%/*}" ;; *) _fdir="." ;; esac
  local _p
  # One sed pass per FILE, not per line — the same -e chain, applied to the
  # stream. At ~440 registrations each fanning out through helpers, per-line
  # subshell+sed pairs were the pre-pass's dominant fork cost.
  # The same shape for all four passes: the output is captured, so the status of every stage is read before a line of it is used,
  # and the split needs no temp file. The outer redirect hides grep's own messages. `-a`: without it GNU grep stops printing
  # lines when it finds a NUL byte (it looks ahead of the first line) and, in a UTF-8 locale, skips a matching line with an invalid byte.
  # `LC_ALL=C` for the same reason: in a UTF-8 locale neither `.` in sed nor `[^[:space:]]` in grep matches such a byte. In the C
  # locale a Unicode blank (U+3000) is no blank: one behind a load word, or right before or behind an invocation word, can cost
  # the line its edges.
  local _feed
  { _feed="$(grep -ahE '(^|[[:space:]])(source|\.)[[:space:]]+|from[[:space:]]+["'"'"']|require\(|import[[:space:]]+["'"'"']|import\(|load[[:space:]]+|^[[:space:]]*(import|from)[[:space:]]+[a-zA-Z0-9_.]' "$_f" | LC_ALL=C sed -E \
      -e "s/^.*(source|\.)[[:space:]]+['\"]?(\\\$\\(dirname[^)]*\\)[^'\"[:space:]]*).*/\2/" \
      -e "s/^.*(source|\.)[[:space:]]+['\"]?([^'\"[:space:]]+).*/\2/" \
      -e "s/^.*from[[:space:]]+['\"]([^'\"]+).*/\1/" \
      -e "s/^.*import[[:space:]]+['\"]([^'\"]+).*/\1/" \
      -e "s/^.*(require|import)\\(['\"]([^'\"]+).*/\2/" \
      -e "s/^.*load[[:space:]]+['\"]([^'\"]+).*/\1/" \
      -e "s|^[[:space:]]*from[[:space:]]+([a-zA-Z0-9_.]+)[[:space:]]+import[[:space:]].*|\1|" \
      -e "s|^[[:space:]]*import[[:space:]]+([a-zA-Z0-9_.]+).*|\1|"
      _affected_feed_rc "${PIPESTATUS[@]}")" || _affected_feed_broken "$_f" "$?"; } 2>/dev/null
  _affected_split "$_feed" $'\n'
  for _p in ${_ASL[@]+"${_ASL[@]}"}; do _affected_edge_token "$_p"; done
  # A5 (#9307, ADR-242 decision 18): the runner and its index are closure LEAVES for text
  # mentions. Real LOAD edges stay: pass 1 above, and the `source`/`.` lines of pass 2 below
  # (which resolve variables, so `source "$_AFF_LIB"` is followed). What a leaf loses is the
  # invocation words (bash|sh|python|node|bun) and pass 3's `$VAR/path` tokens, which follow what
  # the file's text merely NAMES: for these two files ~475 paths every suite reaching them
  # inherited. The file itself stays an edge of every closure that reaches it. A leading
  # `./` is stripped first (memo entries are keyed on the raw spelling).
  local _leaf _lf="${_f#./}" _is_leaf=0
  for _leaf in ${CLOSURE_LEAF_FILES[@]+"${CLOSURE_LEAF_FILES[@]}"}; do
    [[ "$_lf" == "$_leaf" ]] && { _is_leaf=1; break; }
  done
  # Variable-indirect invocations. VAR=literal assignments are collected from
  # the same file (values keep their own $REPO_ROOT-style vars for
  # _affected_edge_token to resolve); invocation sites carrying a $VAR then
  # substitute against that map. Unresolvable vars die at the -e filter.
  local -a _vn=() _vv=()
  local _vl _an _av
  { _feed="$(grep -ahE '^[[:space:]]*(export[[:space:]]+)?(declare[[:space:]]+-[a-zA-Z]+[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=' "$_f"; _affected_feed_rc "$?")" || _affected_feed_broken "$_f" "$?"; } 2>/dev/null
  _affected_split "$_feed" $'\n'
  for _vl in ${_ASL[@]+"${_ASL[@]}"}; do
    # A plain line (ASCII, only blanks before the name) is split with string operations, which cost less than two regex
    # matches per line. The grep above has already proved the shape `<blanks>NAME=`, so the text before the
    # first `=` IS the name (checked again: a grep that passes other lines on must not mint a name), and the value follows the same two rules as the regexes: up to the LAST quote on the
    # line, else up to the first blank or quote and not empty. Anything else (`export`, `declare`, a non-ASCII byte: `.`
    # refuses an invalid one, if grep let it through) falls to the regexes, which stay the definition of the answer.
    _an="${_vl#"${_vl%%[![:space:]]*}"}"; _an="${_an%%=*}"
    case "$_vl" in *[![:ascii:]]*) _an=" " ;; esac
    case "$_an" in ''|[!A-Za-z_]*|*[!A-Za-z0-9_]*) _an=" " ;; esac
    if [[ "$_an" != *[[:space:]]* ]]; then
      _av="${_vl#*=}"
      case "$_av" in
        \"*\"*) _av="${_av#\"}"; _vn+=("$_an"); _vv+=("${_av%\"*}") ;;
        *)
          _av="${_av%%[[:space:]\"\']*}"
          if [[ -n "$_av" ]]; then _vn+=("$_an"); _vv+=("$_av"); fi
          ;;
      esac
      continue
    fi
    # Greedy `"(.*)"` so a nested quote inside `$(dirname "$0")` survives —
    # `[^"]*` would cut the value at the inner quote. The unquoted fallback
    # stops at whitespace; `$(dirname "$0")`-style values are always quoted.
    if [[ "$_vl" =~ ^[[:space:]]*(export[[:space:]]+|declare[[:space:]]+-[a-zA-Z]+[[:space:]]+)*([A-Za-z_][A-Za-z0-9_]*)=\"(.*)\" ]]; then
      _vn+=("${BASH_REMATCH[2]}")
      _vv+=("${BASH_REMATCH[3]}")
    elif [[ "$_vl" =~ ^[[:space:]]*(export[[:space:]]+|declare[[:space:]]+-[a-zA-Z]+[[:space:]]+)*([A-Za-z_][A-Za-z0-9_]*)=([^[:space:]\"\'\']+) ]]; then
      _vn+=("${BASH_REMATCH[2]}")
      _vv+=("${BASH_REMATCH[3]}")
    fi
  done
  # Index the map for _affected_resolve_vars. Last to first, so the FIRST definition of a name wins, as in a scan. It must stay in this
  # function: a helper's locals would be gone when it returned. A name with a non-ASCII letter (some locales match one
  # in `[A-Za-z_]`) is no identifier and would abort the `local`; the resolver matches in the C locale and never asks for it.
  local _have_vx=1 _vi
  for (( _vi=${#_vn[@]}-1; _vi>=0; _vi-- )); do
    case "${_vn[$_vi]}" in *[![:ascii:]]*) continue ;; esac
    local "_vx_${_vn[$_vi]}=$_vi"
  done
  # Pass 2: every WHITESPACE-SEPARATED token on an invocation line, not just
  # the first argv — `python3 - "$REPO_ROOT/lefthook.yml"` carries its edge in
  # position 2. `(`, `&`, `|` and `;` in the prefix class catch invocations
  # nested in command substitutions and pipelines. Vars resolve first so
  # `bash "$POLL"` lands its value.
  local _l _tok _inv_words='source|\.|bash|sh|python3?|node|bun'
  # A leaf follows only the words that load code (`source`, `.`), including through a variable.
  (( _is_leaf )) && _inv_words='source|\.'
  { _feed="$(LC_ALL=C grep -ahE "(^|[[:space:](&|;])(${_inv_words})[[:space:]]+[\"']?[^[:space:]]" "$_f"; _affected_feed_rc "$?")" || _affected_feed_broken "$_f" "$?"; } 2>/dev/null
  _affected_split "$_feed" $'\n'
  for _l in ${_ASL[@]+"${_ASL[@]}"}; do
    _affected_resolve_vars "$_l"; _l="$_RV"
    # Every file resolves `$(dirname "${BASH_SOURCE[0]}")/` on the whole LINE before it is split into words: the
    # value of `_X="$(dirname "${BASH_SOURCE[0]}")/lib/x.sh"` carries a space, so the split below would cut
    # it in two and the lib the file really sources through `source "$_X"` would never become an edge. It only ever
    # WIDENS (a token that could never resolve becomes one that can), so it is NOT gated on `_is_leaf`: gating it
    # left the same loss in the 11 tracked hooks that use the idiom. A non-leaf file resolves only the form that is
    # followed by a `/` (a path being built); the BARE `$(dirname ...)` (a `cd "$(dirname ...)"`) would become the
    # file's own directory as a word and mint a coarse `^dir/` edge on every row (measured: 241 rows +326 edges and
    # 29-39 selected-bit flips, against 58 rows +86 edges and 0-11 flips for the slash form). A leaf keeps the
    # unconditional form (its edges are only the real source lines).
    if (( _is_leaf )); then
      _l="${_l//\$\(dirname \"\$\{BASH_SOURCE\[0\]\}\"\)/$_fdir}"
      _l="${_l//\$\(dirname \"\$0\"\)/$_fdir}"
    else
      _l="${_l//\$\(dirname \"\$\{BASH_SOURCE\[0\]\}\"\)\//$_fdir/}"
      _l="${_l//\$\(dirname \"\$0\"\)\//$_fdir/}"
    fi
    # The split helper, never `for tok in $_l`: a bare expansion would glob `*`-shaped
    # tokens (`find . -name "*.sh"`) against cwd into spurious edges. The
    # `/`-or-`$` early-out keeps the per-token substitution chain off the ~95%
    # of argv that are flags, numbers and keywords.
    # Split on both spaces and tabs (#14159): space-only IFS left tab-separated literals
    # intact as single tokens, poisoning _ADC_REC_BAD=1 in _affected_probe and preventing
    # scripts/lint-orphan-test-suites from ever caching across runs.
    _affected_split "$_l" $' \t'
    for _tok in ${_ASL[@]+"${_ASL[@]}"}; do
      [[ "$_tok" == */* || "$_tok" == *\$* ]] || continue
      _affected_edge_token "$_tok"
    done
  done
  # A leaf stops here: pass 3 (and the invocation words above) are the text that merely NAMES files.
  # Its `source`/`.` lines, including the ones that go through a variable (`source "$_AFF_LIB"`), were
  # followed above: those are the runner's real dependencies.
  (( _is_leaf )) && return 0
  # Pass 3: `$VAR/path` tokens ANYWHERE — the SUT path is often an argument two
  # positions deep, a heredoc payload, or a redirected operand no invocation
  # grep can see. Substitution resolves the vars pass 2 already collected;
  # tokens still carrying an unresolvable `$` die at the -e filter.
  { _feed="$(grep -aohE '\$[A-Za-z_{][A-Za-z0-9_}]*(/[A-Za-z0-9_.$}{-]+)+' "$_f" | sort -u; _affected_feed_rc "${PIPESTATUS[@]}")" || _affected_feed_broken "$_f" "$?"; } 2>/dev/null
  _affected_split "$_feed" $'\n'
  for _p in ${_ASL[@]+"${_ASL[@]}"}; do
    _affected_resolve_vars "$_p"; _p="$_RV"
    _affected_edge_token "$_p"
  done
}

# A runner SUBCOMMAND is not an operand (#9307): the word `test` in `bun test <file>` would
# resolve to the repo-root test/ directory and mint an edge that selects every `bun test`
# suite for any diff under it. `run test` covers npm|bun|pnpm|yarn run test. One list for
# both walks (argv and the `-c` payload), so a form added here is skipped at both.
_affected_runner_subcmd() { # <previous word> <word>
  case "$1 $2" in
    "bun test"|"npm test"|"pnpm test"|"yarn test"|"go test"|"cargo test"|"deno test"|"make test"|"run test")
      return 0 ;;
  esac
  return 1
}

# Derivation: argv literals + `-c` payload paths + name-stem + closure.
_affected_derive() {
  local _label="$1"; shift
  _affected_reset_edges
  local _tok _suite_file="" _prev=""
  for _tok in "$@"; do
    case "$_prev" in
      -c|-ec|-lc)
        # A `-c` payload is a script string, not a path: word-split it and keep
        # the tokens that resolve — `cd apps/web-platform && npm run x` yields
        # the directory edge, which is the whole point of looking inside.
        # set -f around the split: unquoted expansion would ALSO pathname-expand `*`/`?`/`[]`
        # tokens against cwd — a directory-listing input no recorded probe can later invalidate
        # (#9812 structural-enum review). The sibling invocation arm already splits glob-free
        # via `IFS=$' \t' read -ra`; this arm matches it.
        local _w _pw="" _gw=$-
        set -f
        for _w in $_tok; do
          _w="${_w%\"}"; _w="${_w#\"}"; _w="${_w%\'}"; _w="${_w#\'}"
          if _affected_runner_subcmd "$_pw" "$_w"; then _pw="$_w"; continue; fi
          _pw="$_w"
          _affected_add_edge "$_w"
        done
        case "$_gw" in *f*) : ;; *) set +f ;; esac
        ;;
    esac
    # A runner SUBCOMMAND is not an operand — see _affected_runner_subcmd.
    if _affected_runner_subcmd "$_prev" "$_tok"; then _prev="$_tok"; continue; fi
    _prev="$_tok"
    case "$_tok" in
      /*)
        # An absolute path never substring-matches a repo-relative diff name —
        # adding it would mint a dead edge that can only decline.
        ;;
      *.sh|*.ts|*.tsx|*.mjs|*.js|*.py|*.rb)
        _affected_add_edge "$_tok"
        if [[ -z "$_suite_file" ]] && _affected_probe f "$_tok"; then _suite_file="$_tok"; fi
        ;;
      *.*)
        # Literal first (`config.yml` resolves as itself); THEN the
        # dotted-module reading (`tests.scripts.test_x` -> tests/scripts/…),
        # which only lands when the literal did not.
        _affected_add_edge "$_tok"
        if ! _affected_probe e "$_tok" && [[ "$_tok" =~ ^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+$ ]]; then
          local _mod; _mod="${_tok//.//}"
          _affected_add_edge "$_mod"
          _affected_add_edge "$_mod.py"
          _affected_add_edge "$_mod.sh"
          if [[ -z "$_suite_file" ]] && _affected_probe f "$_mod.py"; then _suite_file="$_mod.py"; fi
        fi
        ;;
      *)
        # Any other token that happens to resolve (a directory operand like
        # `bun test plugins/soleur/`, an extensionless script) is an edge;
        # tokens that do not resolve are dropped by the -e test.
        _affected_add_edge "$_tok"
        ;;
    esac
  done
  if [[ -n "$_suite_file" ]]; then
    local _dir _base _stem
    case "$_suite_file" in */*) _dir="${_suite_file%/*}" ;; *) _dir="." ;; esac
    _base="${_suite_file##*/}"
    case "$_base" in
      *.test.sh)            _stem="${_base%.test.sh}.sh" ;;
      *.test.ts|*.test.tsx) _stem="${_base%.test.*}" ;;
      *.test.py)            _stem="${_base%.test.py}.py" ;;
      test-*.sh|test_*.sh)  _stem="${_base#test?}" ;;
      test-*.py|test_*.py)  _stem="${_base#test?}" ;;
      *)                    _stem="" ;;
    esac
    # Minted-edge snapshot for the stem fan below: the closure frontier reuses this
    # slice as its seed set, so only candidates that actually minted an edge are probed —
    # the fan offers up to 31 spellings per suite, most nonexistent.
    local _stem_pre=${#_AC_EDGES[@]}
    if [[ -n "$_stem" ]]; then
      # The SUT's extension does not have to match the test's — a .test.sh can
      # guard an .mjs/.ts/.py helper — so fan the bare stem across every SUT
      # extension this repo's suites actually target, at each conventional
      # location: same dir, the dir's lib/, repo scripts/, and the test/
      # sibling scripts/ dir (plugins/soleur/test/X ↔ plugins/soleur/scripts/X).
      # `-e` inside add_edge drops every candidate that does not exist.
      local _bare="${_stem%.*}"
      local _cand_dir
      for _cand_dir in "$_dir" "$_dir/lib" "scripts" "${_dir%/test}/scripts"; do
        local _ext
        for _ext in sh ts tsx mjs js py rb; do
          _affected_add_edge "$_cand_dir/$_bare.$_ext"
        done
      done
      _affected_add_edge "$_dir/$_stem"
      _affected_add_edge "$_dir/lib/$_stem"
      _affected_add_edge "scripts/$_stem"
    fi
    # Print-mode early-out: the receipt needs only the CLASS, and once any
    # non-self edge exists the class is edge:derived no matter what the
    # closure would add — the closure's only decision-relevant output is the
    # self-only/unclassified distinction. Skipping it here removes the whole
    # file-scan cost for suites whose argv/stem already prove reachability.
    # Execution mode keeps the full closure: selection needs the edge set.
    if (( _PRINT_AFFECTED == 1 )); then
      local _e _ns=0
      for _e in ${_AC_EDGES[@]+"${_AC_EDGES[@]}"}; do
        [[ "${_e#^}" == "$_suite_file" ]] || { _ns=1; break; }
      done
      if (( _ns == 1 )); then _AC_SUITE_FILE="$_suite_file"; return 0; fi
    fi
    # Closure, bounded: follow source/import edges one level at a time. The frontier
    # seeds with the suite file AND every file the stem fan minted an edge for (the
    # `_stem_pre` slice): a SUT's edge is pre-minted by the naming convention, so it
    # never appears in a walked file's newly-minted slice — an unseeded BFS never
    # extracts the SUT, and its source/invocation/$VAR/path tokens mint nothing
    # (learning 2026-11-02-stem-minted-suts-are-never-walked-by-the-derive).
    local -a _queue=("$_suite_file")
    local _sset=$'\n'"$_suite_file"$'\n' _snl=$'\n'
    local _si _sf
    for (( _si=_stem_pre; _si<${#_AC_EDGES[@]}; _si++ )); do
      _sf="${_AC_EDGES[$_si]#^}"
      if _affected_probe f "$_sf"; then
        case "$_sset" in *"$_snl$_sf$_snl"*) ;; *) _sset+="$_sf$_snl"; _queue+=("$_sf") ;; esac
      fi
    done
    local _depth=0
    while (( ${#_queue[@]} > 0 && _depth < 8 )); do
      # Deleted-cwd re-check inside the one multi-iteration site of a single
      # registration's classify (#8761) — same probe as _shard_selects.
      [[ -d "$PWD" ]] || _wt_missing_die
      _depth=$(( _depth + 1 ))
      local -a _next=()
      local _f
      for _f in "${_queue[@]}"; do
        local _pre_n=${#_AC_EDGES[@]}
        _affected_file_edges "$_f"
        local _i _new
        for (( _i=_pre_n; _i<${#_AC_EDGES[@]}; _i++ )); do
          _new="${_AC_EDGES[$_i]#^}"
          if _affected_probe f "$_new"; then
            case "$_sset" in *"$_snl$_new$_snl"*) ;; *) _sset+="$_new$_snl"; _next+=("$_new") ;; esac
          fi
        done
      done
      _queue=(${_next[@]+"${_next[@]}"})
    done
  fi
  # Exported for the classifier's self-only check: a derived edge set that
  # contains nothing but the suite's own file proves nothing about which
  # diffs reach it.
  _AC_SUITE_FILE="$_suite_file"
}

_affected_classify() {
  local _label="$1"; shift
  _AC_CLASS=""
  _affected_reset_edges
  _AC_SUITE_FILE=""

  if [[ "$TEST_GROUP" != "all" ]]; then _AC_CLASS="group"; return 0; fi
  if _affected_in_list "$_label" ${ALWAYS_ON_SUITES[@]+"${ALWAYS_ON_SUITES[@]}"}; then
    _AC_CLASS="always_on"; return 0
  fi
  local _m
  for _m in ${AFFECTED_CONSUMED_EDGES[@]+"${AFFECTED_CONSUMED_EDGES[@]}"}; do
    if [[ "${_m%%|*}" == "$_label" ]]; then
      _affected_resolve_edges "${_m#*|}"
      _AC_CLASS="edge:consumed"; break
    fi
  done
  if [[ -z "$_AC_CLASS" ]]; then
    local _arr _u
    # One fork, not a tr|tr|sed pipeline — and the SAME normalisation the
    # census linter applies (uppercase, non-alnum to _, leading _ stripped): the
    # two must compute the same name for the same label or a declared array is
    # invisible to exactly one of them.
    _u="$(printf '%s' "$_label" | tr 'a-z' 'A-Z')" || _affected_feed_broken "label:$_label" "$?"
    _u="${_u//[!A-Z0-9]/_}"
    _u="${_u#_}"
    _arr="AFFECTED_${_u}_PATHS"
    if declare -p "$_arr" >/dev/null 2>&1; then
      _affected_resolve_edges "$_arr"
      _AC_CLASS="edge:declared"
    fi
  fi
  if [[ -n "$_AC_CLASS" ]]; then
    # Union, not shadow: buffer the declared/consumed edges, derive the suite's
    # reachable set, then re-add the declared entries so the edge set is
    # declared ∪ derived. A suite that gains a dependency tomorrow selects on
    # it even though its array predates the dependency. In print mode the union
    # is skipped: the receipt carries only the class, and _AC_EDGES is read
    # nowhere on that path — the derive is the walk's entire cost.
    if (( _PRINT_AFFECTED == 0 )); then
      local _decl=( ${_AC_EDGES[@]+"${_AC_EDGES[@]}"} ) _e
      _affected_derive "$_label" "$@"
      # Declared/consumed edges re-enter through the -e-less twin (#9441): a
      # subject this diff deletes must still mint its edge — that diff is the
      # one the suite exists for.
      for _e in ${_decl[@]+"${_decl[@]}"}; do _affected_add_declared_edge "$_e"; done
    fi
    return 0
  fi
  _affected_derive "$_label" "$@"
  if (( ${#_AC_EDGES[@]} == 0 )); then _AC_CLASS="unclassified"; return 0; fi
  _AC_CLASS="edge:derived"
  # A derived edge set containing ONLY the suite's own file is derivation in
  # name only — it proves nothing about which diffs reach the suite (the SUT
  # was invoked through a subprocess or an unresolvable $VAR). Declining it
  # would be silent under-coverage: report it as unclassified so it selects
  # fail-safe AND the census flags it for a real declared edge.
  if [[ -n "${_AC_SUITE_FILE:-}" ]]; then
    local _e _nonself=0
    for _e in "${_AC_EDGES[@]}"; do
      [[ "${_e#^}" == "$_AC_SUITE_FILE" ]] || { _nonself=1; break; }
    done
    (( _nonself == 0 )) && _AC_CLASS="unclassified"
  fi
  return 0
}

_affected_feed_advice() { # sets _AFA (what happened, what to do) and _AFA_STAGED (what to do with the commit) from the mark
  local _st="${_AFF_FEED_BROKEN%% *}"
  if (( _st > 128 && _st <= 192 )); then
    _AFA="killed by signal $(( _st - 128 )); run the same command again, once. If it repeats, the machine is probably short of memory: wait for the other runs."
    _AFA_STAGED="nothing is wrong with the commit; stop this run and commit again"
  else
    # Not called permanent: a shortage of memory can also end as status 2 (grep) or 127 (a tool that cannot load its libraries).
    _AFA="could not be read or processed (status $_st); run the same command once more. If the same status and file come back, it is a real fault, and every run selects the full battery until it is fixed: check that file or label, that grep, sed, sort and tr work, free memory, and space in the temp directory."
    _AFA_STAGED="stop this run and commit again, once; if the same status and file come back, fix that first"
  fi
}
# Print-mode receipt. Emitted from the enumerate arm of run_suite so the census
# linter — and the mutation battery's arms — read the same classification the
# executing chokepoint would apply, without a second code path that could drift.
_affected_emit_receipt() {
  local _label="$1"; shift
  # The caller (scripts/lint-orphan-test-suites.sh) keeps only stdout, shows its `ERROR:` lines, and prints its own advice to
  # restore the flag above them: so the line says that this advice does not apply.
  if ! declare -F _affected_split >/dev/null; then
    echo "ERROR: affected derive failed: _affected_split is not defined"
    exit 2
  fi
  _affected_classify "$_label" "$@"
  if [[ -n "$_AFF_FEED_BROKEN" ]]; then
    _affected_feed_advice
    echo "ERROR: affected derive failed: status ${_AFF_FEED_BROKEN%% *} while reading ${_AFF_FEED_BROKEN#* }; the --print-affected-set flag is present and no classification is wrong; $_AFA"
    exit 2
  fi
  printf 'AFFECTED_CLASS\t%s\t%s\n' "$_label" "$_AC_CLASS"
}

# Counted at the run_suite chokepoint (the `_aff_sel` decline above), alongside
# but separate from `_relevance_declined`: the epilogue's FORCE_ALL lever names
# "relevance-gated" suites (the curated call sites that counter tracks), while
# an affected decline's honest recovery is the full battery.
_affected_declined=0

# Counted at the RELEVANCE call sites only. `skipped` also carries the infra runner's incident and
# not_in_diff declines, which SOLEUR_TEST_FORCE_ALL cannot force -- see the epilogue lever.
_relevance_declined=0

# Answers "does the diff touch a local infra trigger?" from scripts/lib/infra-triggers.sh.
# Fail-safe: an unreadable list answers "hit", so the runner is selected rather than declined. The
# test is a string match in the shell: a here-string that cannot be written reads as "no match" (#14651).
_infra_trigger_hit() {
  local _ith_i
  (( _INFRA_TRIG_OK == 1 )) || return 0
  for (( _ith_i=0; _ith_i<${#SOLEUR_INFRA_TRIGGER_PATHS[@]}; _ith_i++ )); do
    if [[ "$_diff_names" == *"${SOLEUR_INFRA_TRIGGER_PATHS[$_ith_i]}"* ]]; then return 0; fi
  done
  return 1
}

# Prints the INFRA_IN_DIFF receipt at most once per run (#14381); --print-selection only.
_infra_receipt_done=0
_infra_receipt() {
  (( _PRINT_SELECTION == 1 && _infra_receipt_done == 0 )) || return 0
  _infra_receipt_done=1
  printf 'INFRA_IN_DIFF\t%s\n' "$_infra_in_diff"
}

_infra_in_diff=0
# The trigger list, and each entry's reason, live in scripts/lib/infra-triggers.sh.
if _infra_trigger_hit; then
  _infra_in_diff=1
fi

if [[ "$_diff_detect_ok" == 0 ]]; then
  # Fail SAFE, not quiet: assume the boundary applies rather than assume it does not.
  _infra_in_diff=1
fi

# Observed, never predicted. Set ONLY where the runner is actually invoked; every coverage
# claim in this script keys off it.
_infra_ran=0
_infra_skip_reason=""

# Cost of the full battery for the runner-changed banner: the sum of the duration
# manifests (second column, milliseconds), in whole minutes. Fails (rc 1) when either
# manifest is absent or carries no rows, so the banner says "unknown" instead of guessing.
_aff_full_cost_min() {
  local _d _f _s _tot=0
  _d="$(dirname "${BASH_SOURCE[0]}")"
  for _f in suite-durations.tsv suite-durations-heavy.tsv; do
    [[ -r "$_d/$_f" ]] || return 1
    _s="$(LC_ALL=C awk -F'\t' '/^#/ || NF < 2 { next } $2 ~ /^[0-9]+$/ { s += $2; n++ } END { if (n > 0) printf "%d", s; else exit 1 }' "$_d/$_f")" || return 1
    _tot=$(( _tot + _s ))
  done
  printf '%d' $(( (_tot + 30000) / 60000 ))
}

# How many times a label occurs in the live enumerate stream (exact-field match over `_aff_label[]`,
# which holds both SUITE_COMMAND and SUITE_COMMAND_DECLINED labels). Prints the count.
_aff_label_count() {
  local _c=0 _x
  for _x in ${_aff_label[@]+"${_aff_label[@]}"}; do
    [[ "$_x" == "$1" ]] && _c=$(( _c + 1 ))
  done
  printf '%d' "$_c"
}

# One fixed sentence per rule code. Nothing here is derived from diff text.
_aff_rule_sentence() {
  case "$1" in
    G0-header)       echo "a mode change, rename, delete, binary or no-newline marker is not a registration" ;;
    G1-removal)      echo "a removed or edited line is a narrowing edit, not a registration" ;;
    G2-shape)        echo "an added line outside the closed registration shape (one single-line run_suite for a NEW suite, or a blank or comment line directly after one)" ;;
    G2-charset)      echo "a run_suite line outside the closed charset or argv shape (no quotes, substitutions, redirects, option-shaped first argument, a leading / or .. in a path, or a python3 -m module other than unittest or pytest)" ;;
    G2-cr)           echo "a carriage return in an added line" ;;
    G2-postimage)    echo "the working-tree line differs from the diff text (a line-ending or filter differential, or a file edited mid-run)" ;;
    G2-anchor)       echo "no registration line directly above it; first-in-group insertions are refused" ;;
    G2-label-dup)    echo "two added registrations share one label" ;;
    INDEX-SHAPE)     echo "an added line in the declarations lib outside the admitted shapes (a new AFFECTED_<LABEL>_PATHS block, or an ALWAYS_ON_SUITES entry, for a suite added in this diff)" ;;
    INDEX-ANCHOR)    echo "an added array block must start directly below another array's closing line or entry" ;;
    INDEX-BLOCK)     echo "an added array block that does not close inside the same hunk" ;;
    INDEX-UNBOUND)   echo "a declaration for a suite this diff does not register (a declaration for an existing suite can narrow its selection)" ;;
    INDEX-ARRAY-NAME) echo "the array name is defined twice, targeted by an AFFECTED_CONSUMED_EDGES pair, already declared for another suite, or also the name of another live label" ;;
    G4-syntax)       echo "a post-image does not parse, or could not be checked" ;;
    LABEL-NOT-UNIQUE) echo "an added label occurs other than exactly once in the live stream (it aliases an existing label, including loop- and glob-generated ones, or its registration is not live)" ;;
    ANCHOR-NOT-LIVE) echo "the registration above it is not live in the enumerate stream (text inside a string?)" ;;
    *)               echo "outside the registration grammar" ;;
  esac
}

# The runner-changed banner (stderr). It states the cause, the cost, the first offending line
# and the escape — and never echoes diff text: this output is read by agents, so a printed source
# line would be a prompt-injection channel. Everything printed is a fixed sentence, a path, a
# line number, a rule code, or a label already restricted to the registration charset (spaces
# shown as `_`, truncated to 64 characters). The staged-scope hint is withheld from semantic
# hunks on purpose and shown only where a narrower option is legitimate.
_aff_runner_banner() {
  local _n _o _loc _code _detail _first="" _more="" _seen=" " _sentences=() _s _staged=0 _i=0
  local LC_ALL=C
  if _n="$(_aff_full_cost_min)"; then
    echo "[affected] this diff edits the runner (scripts/test-all.sh or scripts/lib/test-affected-paths.sh); the battery is running in FULL (about ${_n} min of suite time at manifest weights, serial and uncontended; contended runs take longer)." >&2
  else
    echo "[affected] this diff edits the runner (scripts/test-all.sh or scripts/lib/test-affected-paths.sh); the battery is running in FULL (duration unknown, manifest unavailable)." >&2
  fi
  case "${_aff_runner_class:-}" in
    semantic)
      for _o in ${_aff_runner_offenders[@]+"${_aff_runner_offenders[@]}"}; do
        _loc="${_o%% *}"; _o="${_o#* }"; _code="${_o%% *}"
        _detail=""; [[ "$_o" == *" "* ]] && _detail="${_o#* }"
        _loc="${_loc//[^A-Za-z0-9_.\/:-]/?}"; _code="${_code//[^A-Za-z0-9_.-]/?}"
        _detail="${_detail//[^A-Za-z0-9_.\/ -]/?}"; _detail="${_detail// /_}"; _detail="${_detail:0:64}"
        if (( _i == 0 )); then _first="${_loc} [${_code}]${_detail:+ ${_detail}}"; else _more+=" ${_loc} [${_code}]${_detail:+ ${_detail}}"; fi
        _i=$(( _i + 1 ))
        if [[ "$_seen" != *" ${_code} "* ]]; then _seen+="${_code} "; _sentences+=("$_code"); fi
        [[ "$_code" == "G2-anchor" || "$_code" == "ANCHOR-NOT-LIVE" ]] && _staged=1
      done
      echo "[affected] edits judged over merge-base..working tree (every commit on the branch plus uncommitted edits); ${_aff_runner_off_n} finding(s) outside the registration grammar, first: ${_first}${_more:+; more:${_more}}" >&2
      for _s in ${_sentences[@]+"${_sentences[@]}"}; do echo "[affected]   ${_s}: $(_aff_rule_sentence "$_s")" >&2; done ;;
    undecidable)
      echo "[affected] could not classify this diff as registration-only (${_aff_runner_reason:-no verdict}); it is treated as a full-battery edit." >&2
      _staged=1 ;;
    *)
      echo "[affected] no diff content to classify under --paths (the classifier is not computed); a runner path in the list is treated as a full-battery edit." >&2 ;;
  esac
  if (( _PRINT_PATHS_REQ == 0 )); then
    echo "[affected] a registration-only edit (new single-line run_suite registrations for NEW suites) takes the bounded selection automatically. Preview any diff: bash scripts/test-all.sh --print-selection. If origin/main is stale the first offender may be another author's line: git fetch origin main and re-run." >&2
  else
    echo "[affected] preview any diff: bash scripts/test-all.sh --print-selection." >&2
  fi
  if (( _staged == 1 )); then
    echo "[affected] to scope an edit you have judged safe: git add it, then bash scripts/test-all.sh --affected --affected-scope=staged (selects on the INDEX only: committed edits are not in that window, and a NEW suite is selected only if its files are staged)." >&2
  fi
  echo "[affected] TEST_GROUP=affected aliases --affected (#8621) — the same fallback applies; see --help (RUNNER EDITS)." >&2
}

# --- Affected derivation pre-pass (#8322) ------------------------------------
#
# EXECUTION MODE ONLY — never under _ENUMERATE, which runs no suite and so can
# narrow nothing. The pre-pass answers, BEFORE the first suite starts, the two
# questions that decide whether the affected gate is even safe to apply:
#
#   * Is the selection TRUSTWORTHY? An undecidable diff, a missing index, an
#     edit to this file or to the declarations lib, or FORCE_ALL all degrade
#     the run to the full battery — announced as AFFECTED_FALLBACK, never
#     silently. A degraded run IS a full run: it re-faces both refusal arms at
#     the sibling check below, where tc_preamble's count now exists.
#   * What does each registration's ordinal select? One nested
#     `--enumerate-commands` self-call yields the live registration stream —
#     labels AND argv — in traversal order. Because _shard_selects ticks the
#     ordinal identically in both modes, stream record N maps to ordinal N,
#     and the chokepoint's `_aff_sel[$_shard_ordinal]` lookup is O(1).
#
# The pre-pass is also where the two PRE-EXECUTION refusals live: a declared
# always-on census below its floor means the index was gutted, and an
# effective selected set of zero means the run would certify a battery that
# never executes. Both exit 4 — "refused, nothing ran" — NOT 3, which #7424
# reserved for a suite TERMINATED mid-coverage.
# #9763: 38 heavy/stale labels withdrawn to edge-selection; the floor pins count-5.
# #8875: +1 always-on (emitter census is repo-global by construction); re-pinned at 114-5.
# #10331: +2 always-on (the lint-ratchet pair); re-pinned at 116-5.
# #7893: +1 always-on (the Art. 30 re-verification unit); re-pinned at 117-5.
# #10664: +1 always-on (the hcloud-token read-only no-fallback scan); re-pinned at 119-5.
# #10861: +1 always-on (the grep-q-pipe-guard whole-tree reader, PR4b row 6 verdict); re-pinned at 120-5.
# #11662: +2 always-on (the anti-regrow guard pair: corpus-weight-budget + always-on-ledger); re-pinned at 122-5.
# #11648: -8 always-on (the >10s drifted set: test-all-group-affected, lint-ratchet, check-deps-adapter-drift,
# token-drift-workflow-causes, grep-q-pipe-guard, lint-encryption-posture, gitleaks-merge-commit,
# lint-gh-argv-arg-live — all withdrawn to edge-selection); re-pinned at 114-5.
# #9826: +2 always-on (the image-cve public-claim guard + verdict-consumers sweep, both repo-global); re-pinned at 116-5.
# #10448: +1 always-on (boundary-prefix wholesale dir-glob sweep; measured-verdict install, 718 ms / selection over the 25% bar); re-pinned at 117-5.
# #9659: +1 always-on (lint-gh-dedupe-shape, repo-global); re-pinned at 118-5.
# #12348: +1 always-on (the -live tree scan; the unit suite is edge-selected, E5); re-pinned at 119-5.
# #12494: +1 always-on (scripts/allowlist-diff, the .gitleaks.toml pathspec read; repo-global like its rename-guard sibling); count 120.
# #11556: -1 always-on (image-cve-public-claim-guard withdrawn to edge-selection when the Lever-A
# 5-run re-price put its measured median over the 10s fast-tier cap); count 119, floor re-pinned at 119-5.
# #13849: -1 always-on (scripts/rename-guard re-priced to 13,568 ms, >10s on 5/5 runs, withdrawn
# to edge-selection per CTO ruling 2026-12-10); count 118, floor re-pinned at 118-5.
# #14288: +1 always-on (plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh, the live setup-buildx pin scan;
# its unit suite is edge-selected); count 119, floor re-pinned at 119-5.
_MIN_ALWAYS_ON_DECLARED=114
# An explicit non-`all` TEST_GROUP ask scopes the walk itself — every
# registration that reaches the chokepoint is in the named group and the
# classifier's `group` rung selects it unconditionally. The nested enumerate
# would buy nothing but a second ~440-registration walk.
if (( _AFFECTED == 1 && _ENUMERATE == 0 )) && [[ "$TEST_GROUP" == "all" ]]; then
  # Runner/index membership, computed ONCE for both consumers — the
  # branch-scope ladder arm and the staged-scope in-walk note — so the two
  # sites cannot drift and a third runner-critical path updates one place.
  # NOT _diff_touches: its unconditional bypasses (FORCE_ALL / _FULL_GATE /
  # CI) are a policy verdict, not membership — `CI=1 --affected` would report
  # runner-changed on a diff containing no such path.
  _aff_runner_in_diff=0
  if [[ "$_diff_names" == *'scripts/test-all.sh'* \
    || "$_diff_names" == *'scripts/lib/test-affected-paths.sh'* ]]; then
    _aff_runner_in_diff=1
  fi
  # Registration-only classification (ADR-242 decision 20). Computed only when it can matter:
  # `_aff_fallback` is assigned INSIDE the ladder below, so it cannot be the guard here; spell out
  # the rungs that precede the runner arm. `--paths` mode has no diff content to judge. The call
  # is failure-proof under `set -e` (`|| undecidable`), so a git/awk failure degrades to the full
  # battery and never exits the runner.
  _aff_runner_class=""
  _aff_runner_reason=""
  _aff_runner_off_n=0
  _aff_runner_offenders=()
  _aff_runner_added_labels=()
  _aff_runner_anchor_labels=()
  if [[ "${_AFF_SCOPE:-branch}" != "staged" ]] && (( _aff_runner_in_diff == 1 )) \
     && [[ "${SOLEUR_TEST_FORCE_ALL:-}" != "1" ]] && (( _AFF_LIB_OK == 1 )) \
     && [[ "$_diff_detect_ok" == "1" && "$_diff_head_ok" == "1" ]] && (( _PRINT_PATHS_REQ == 0 )); then
    _aff_classify_runner_diff || _aff_runner_class=undecidable
  fi
  if [[ "${SOLEUR_TEST_FORCE_ALL:-}" == "1" ]]; then
    _aff_fallback="force-all"
  elif (( _AFF_LIB_OK == 0 )); then
    _aff_fallback="index-missing"
  elif [[ "$_diff_detect_ok" == "0" || "$_diff_head_ok" == "0" ]]; then
    _aff_fallback="undecidable-diff"
  elif [[ "${_AFF_SCOPE:-branch}" != "staged" ]] && (( _aff_runner_in_diff == 1 )) \
       && [[ "$_aff_runner_class" != "registration-only" ]]; then
    # The runner and the index are their own SUT: a diff touching either could
    # be narrowing the very selection this run is about to apply. Under staged
    # scope this arm is DARK BY CONSTRUCTION (#9173, #9197 review): firing it
    # here would consume the elif chain and skip the bounded-selection walk
    # below — leaving _aff_ready=0, which the chokepoint reads as "select
    # everything" — a SILENT full battery wearing a bounded-selection note.
    # The staged case is handled inside the walk's else instead.
    _aff_fallback="runner-changed"
  elif (( ${#ALWAYS_ON_SUITES[@]} < _MIN_ALWAYS_ON_DECLARED )); then
    printf 'AFFECTED_UNRESOLVED\treason=below-floor declared=%d floor=%d\n' \
      "${#ALWAYS_ON_SUITES[@]}" "$_MIN_ALWAYS_ON_DECLARED"
    # Refusal-path scope provenance (#9197 review): a refused staged run must
    # still name which diff it consulted — the refusal exits before the
    # scope line below fires.
    [[ "${_AFF_SCOPE:-branch}" == "staged" ]] && printf 'AFFECTED_SCOPE\tscope=staged\n'
    echo "ERROR: refusing affected-gate run — ALWAYS_ON_SUITES declares" >&2
    echo "       ${#ALWAYS_ON_SUITES[@]} suites, below the ${_MIN_ALWAYS_ON_DECLARED} floor." >&2
    echo "       The declarations lib looks gutted; run the whole battery instead:" >&2
    echo "         bash scripts/test-all.sh --full" >&2
    exit 4
  else
    # Staged scope (#9173): a runner/index path in the STAGED set is covered by
    # construction — declared self-edges plus the unconditional always-on
    # runner-SUT battery (which includes this runner's own mutation suite) —
    # so the bounded edge walk proceeds under a loud note instead of the
    # full-corpus fallback that made ts commits unlandable inside the hook.
    # This emit MUST stay inside the walk's else: hoisting it into the elif
    # ladder consumed the chain and left every registration selecting
    # (silent full battery — #9197 review P1). The below-floor census refusal
    # above still precedes it, so a gutted-but-parseable index refuses first.
    if [[ "${_AFF_SCOPE:-branch}" == "staged" ]] && (( _aff_runner_in_diff == 1 )); then
      printf 'AFFECTED_RUNNER_IN_SCOPE\treason=runner-changed\n'
      echo "[affected] staged diff contains a runner/index path — bounded selection via self-edges + always-on battery (this scope runs the full battery only when the selection cannot be trusted)." >&2
    fi
    # The INFRA_IN_DIFF receipt precedes any served body: a cache hit prints the
    # stored AFFECTED_* rows right here, and the body format admits no other line.
    if (( _PRINT_SELECTION == 1 && _PRINT_PATHS_REQ == 1 )); then _infra_receipt; fi
    _sc_hit=0
    if (( _SC_LIB_OK == 1 && _PRINT_SELECTION == 1 && _PRINT_PATHS_REQ == 1 )); then
      if _sc_try_serve; then
        _sc_hit=1
      fi
    fi
    if (( _sc_hit == 0 )); then
    _aff_enum_rc=0
    # `env -u SCRIPTS_SHARD` is load-bearing, not hygiene: under a shard the
    # child's stream would pack only shard-selected records as ordinals 1..k
    # while this walk's `_shard_ordinal` still runs 1..N — a silently shifted
    # map. The child enumerates the UNSHARDED stream so positions align; the
    # label guard at the chokepoint is the second line. stderr goes to a file
    # rather than /dev/null so `enumerate-unavailable` can name its cause.
    _aff_enum_err="$(mktemp "${TMPDIR:-/tmp}/test-all-enum-err.XXXXXX")"
    # `--affected-scope` is forwarded so the child's DECLINED records evaluate
    # the SAME diff the parent's selection walk applies — under staged scope a
    # child still reading the branch window would decline suites the commit
    # actually reaches. `branch` is the default spelled out; explicit is the
    # same value either way, and a flag (unlike an env var) cannot leak into
    # the wrong axis — presence is ownership.
    #
    # `--paths` is forwarded for the same reason (#9307): under `--print-selection --paths=…`
    # the parent's diff IS the named list, and a child reading the real branch diff would
    # decline relevance-gated suites against a diff the report is not about.
    _aff_child_paths=()
    if (( _PRINT_PATHS_REQ == 1 )); then _aff_child_paths=(--paths="$_PRINT_PATHS"); fi
    _aff_stream="$(SOLEUR_DISABLE_SESSION_STATE=1 env -u SCRIPTS_SHARD bash "${BASH_SOURCE[0]}" --enumerate-commands --affected-scope="${_AFF_SCOPE:-branch}" ${_aff_child_paths[@]+"${_aff_child_paths[@]}"} "$TEST_GROUP" 2>"$_aff_enum_err")" || _aff_enum_rc=$?
    if (( _aff_enum_rc != 0 )); then
      _aff_fallback="enumerate-unavailable"
      if [[ -s "$_aff_enum_err" ]]; then
        echo "[affected] enumerate child stderr (first 10 lines):" >&2
        sed -n '1,10p' "$_aff_enum_err" >&2
      fi
    else
      _aff_ordinal=0
      _aff_selected=0
      _aff_cmd_records=0
      while IFS= read -r _aff_line; do
        case "$_aff_line" in
          SUITE_COMMAND_DECLINED$'\t'*|SUITE_COMMAND$'\t'*)
            _aff_ordinal=$(( _aff_ordinal + 1 ))
            IFS=$'\t' read -ra _aff_fields <<< "$_aff_line"
            _aff_label[$_aff_ordinal]="${_aff_fields[1]}"
            [[ "$_aff_line" == SUITE_COMMAND$'\t'* ]] || continue
            _aff_cmd_records=$(( _aff_cmd_records + 1 ))
            # Cache wrapper (#9812): only on the selection walk — TEST_GROUP=all and NOT
            # --print-affected-set receipt mode (whose edge set is deliberately partial, so it
            # must never write records). Kill switch and init failure degrade to plain classify.
            if (( _ADC_LIB_OK == 1 )) && [[ "${TEST_GROUP:-all}" == "all" ]] && (( _PRINT_AFFECTED == 0 )); then
              _affected_classify_cached "${_aff_fields[1]}" ${_aff_fields[@]+"${_aff_fields[@]:2}"}
            else
              _affected_classify "${_aff_fields[1]}" ${_aff_fields[@]+"${_aff_fields[@]:2}"}
            fi
            if [[ -n "$_AFF_FEED_BROKEN" ]]; then
              _aff_fallback="extraction-failed"
              _affected_feed_advice
              echo "[affected] ${_AFF_FEED_BROKEN#* }: $_AFA" >&2
              if [[ "${_AFF_SCOPE:-branch}" == "staged" ]]; then
                echo "[affected] If a commit hook started this run: $_AFA_STAGED" >&2
              elif (( _PRINT_SELECTION == 0 )); then
                echo "[affected] If this run goes on as the full battery, let it finish, or stop it before you run the command again." >&2
              fi
              break
            fi
            _aff_cls[$_aff_ordinal]="$_AC_CLASS"
            if (( _PRINT_SELECTION == 1 )); then
              _aff_ej=""
              for _aff_e in ${_AC_EDGES[@]+"${_AC_EDGES[@]}"}; do _aff_ej+="${_aff_ej:+|}${_aff_e}"; done
              _aff_edges[$_aff_ordinal]="$_aff_ej"
            fi
            if [[ "$_AC_CLASS" == edge:* && ${#_AC_EDGES[@]} -gt 0 ]] \
              && ! _diff_touches ${_AC_EDGES[@]+"${_AC_EDGES[@]}"}; then
              _aff_sel[$_aff_ordinal]=0
            else
              _aff_sel[$_aff_ordinal]=1
              _aff_selected=$(( _aff_selected + 1 ))
            fi
            ;;
        esac
      done <<< "$_aff_stream"
      # Cache telemetry (#9812): hits+misses+derived ≈ classify calls served; a warm unchanged run
      # should print misses=0 derived=0. stderr, not stdout — --print-selection's stdout is a
      # machine-compared surface (the bench's determinism gate cmp's repeat runs byte-for-byte, and
      # cold-vs-warm counters would differ legitimately). Emitted unconditionally — zeros plus
      # state=off are the honest "cache not consulted" reading; a silently-absent line is how a dead
      # cache regresses unnoticed.
      _adc_state=off
      if (( _ADC_LIB_OK == 1 )) && [[ "${SOLEUR_AFFECTED_DERIVE_CACHE:-1}" != "0" ]] \
        && (( ${_ADC_READY:-0} == 1 )); then
        _adc_state=on
      fi
      printf 'AFFECTED_DERIVE_CACHE\tstate=%s\thits=%d\tmisses=%d\tderived=%d\n' \
        "$_adc_state" "${_ADC_HITS:-0}" "${_ADC_MISSES:-0}" "${_ADC_DERIVED:-0}" >&2
      # A walk that stopped has no selection to check: skip everything that reads one, leave _aff_ready at 0 and let the
      # fallback block below select the full battery. (The body keeps its indentation.)
      if [[ -z "$_aff_fallback" ]]; then
      if (( _aff_selected == 0 )); then
        # The EFFECTIVE selected set, not the derived one: a run whose whole
        # reachable selection is empty would exit green having executed
        # nothing — the zero-coverage shape the shard guard already refuses.
        printf 'AFFECTED_UNRESOLVED\treason=zero-selected\n'
        # Refusal-path scope provenance — an empty selection under staged
        # scope is a different diagnosis from an empty branch diff; name it.
        [[ "${_AFF_SCOPE:-branch}" == "staged" ]] && printf 'AFFECTED_SCOPE\tscope=staged\n'
        echo "ERROR: refusing affected-gate run — the diff selects ZERO of the" >&2
        echo "       ${_aff_ordinal} reachable registrations. That is not a green gate; it is" >&2
        echo "       no gate. Run the whole battery:" >&2
        echo "         bash scripts/test-all.sh --full" >&2
        rm -f "$_aff_enum_err"
        exit 4
      fi
      # Registration-only runner edit: the classifier proved the diff adds only new single-line
      # registrations, but it reads TEXT, and about half the live registrations come from loops
      # and globs whose labels never appear as literals. So the live enumerate stream decides what
      # text cannot: every added label must occur EXACTLY ONCE (an alias of an existing label would
      # change an existing suite's selection) and every anchor label at least once (a
      # registration-shaped line inside a string is text, not a registration). Any other count
      # degrades to the full fallback through the same print block below — never to a silent
      # narrow, and never via a new ladder arm (that would repeat the #9197 defect).
      _aff_uniq_bad=""
      if [[ "$_aff_runner_class" == "registration-only" ]]; then
        for _aff_l in ${_aff_runner_added_labels[@]+"${_aff_runner_added_labels[@]}"}; do
          if [[ "$(_aff_label_count "$_aff_l")" != "1" ]]; then _aff_uniq_bad="LABEL-NOT-UNIQUE $_aff_l"; break; fi
        done
        if [[ -z "$_aff_uniq_bad" ]]; then
          for _aff_l in ${_aff_runner_anchor_labels[@]+"${_aff_runner_anchor_labels[@]}"}; do
            if [[ "$(_aff_label_count "$_aff_l")" == "0" ]]; then _aff_uniq_bad="ANCHOR-NOT-LIVE $_aff_l"; break; fi
          done
        fi
        # A new label whose census name is ALREADY a declared array inherits that suite's edges
        # without any index edit in this diff: only an array this diff declares may match.
        if [[ -z "$_aff_uniq_bad" ]]; then
          for _aff_l in ${_aff_runner_added_labels[@]+"${_aff_runner_added_labels[@]}"}; do
            _aff_arr="AFFECTED_$(_aff_label_map "$_aff_l")_PATHS"
            if declare -p "$_aff_arr" >/dev/null 2>&1; then
              _aff_decl=0
              for _aff_pair in ${_aff_runner_index_pairs[@]+"${_aff_runner_index_pairs[@]}"}; do
                [[ "${_aff_pair%%|*}" == "$_aff_arr" ]] && _aff_decl=1
              done
              if (( _aff_decl == 0 )); then _aff_uniq_bad="INDEX-ARRAY-NAME $_aff_l"; break; fi
            fi
          done
        fi
        # Injectivity (iv): the label-to-array map is not injective, so a declared array that some
        # OTHER live label (loop- and glob-generated ones included) also maps to would overwrite or
        # alias that suite's edges. Every pair `array|label` must have no second claimant.
        if [[ -z "$_aff_uniq_bad" && ${#_aff_runner_index_pairs[@]} -gt 0 ]]; then
          _aff_lmap=()
          for _aff_x in ${_aff_label[@]+"${_aff_label[@]}"}; do
            _aff_lmap+=("${_aff_x}|AFFECTED_$(_aff_label_map "$_aff_x")_PATHS")
          done
          for _aff_pair in "${_aff_runner_index_pairs[@]}"; do
            for _aff_x in ${_aff_lmap[@]+"${_aff_lmap[@]}"}; do
              [[ "${_aff_x%|*}" == "${_aff_pair#*|}" ]] && continue
              if [[ "${_aff_x##*|}" == "${_aff_pair%%|*}" ]]; then
                _aff_uniq_bad="INDEX-ARRAY-NAME ${_aff_pair#*|}"; break 2
              fi
            done
          done
        fi
      fi
      if [[ -n "$_aff_uniq_bad" ]]; then
        _aff_fallback="runner-changed"
        # Deliberately NOT _aff_runner_offend: this REPLACES the (clean) classifier verdict with the
        # single post-walk finding, rather than adding one to a list.
        _aff_runner_class="semantic"
        _aff_runner_off_n=1
        _aff_runner_offenders=("scripts/test-all.sh:0 ${_aff_uniq_bad%% *} ${_aff_uniq_bad#* }")
      else
        if [[ "$_aff_runner_class" == "registration-only" ]]; then
          printf 'AFFECTED_RUNNER_IN_SCOPE\treason=registration-only\n'
          echo "[affected] registration-only runner edit: taking the bounded selection (ADR-242 decision 20); the new suite(s) run with the edge-selected and always-on suites." >&2
        fi
        _aff_ready=1
        # `not-affected` counts only SUITE_COMMAND records — DECLINED records are
        # relevance/incident declines decided inside the child and reported as
        # `skipped` in the epilogue, not as selection declines.
        echo "[affected] MODE=affected selected=${_aff_selected} not-affected=$(( _aff_cmd_records - _aff_selected )) of ${_aff_cmd_records} runnable registrations" >&2
      fi
      fi
    fi
    rm -f "$_aff_enum_err"
    fi
  fi
  if [[ -n "$_aff_fallback" ]]; then
    if [[ "$_aff_fallback" == "extraction-failed" ]]; then
      # The cause goes on stdout too: several readers drop stderr.
      printf 'AFFECTED_FALLBACK\treason=%s\tstatus=%s\tat=%s\n' "$_aff_fallback" "${_AFF_FEED_BROKEN%% *}" "${_AFF_FEED_BROKEN#* }"
    else
      printf 'AFFECTED_FALLBACK\treason=%s\n' "$_aff_fallback"
    fi
    [[ "$_aff_fallback" == "runner-changed" ]] && _aff_runner_banner
    # Degraded is NOT `--full`: `_FULL_GATE` stays 0, so `not_in_diff`
    # relevance declines still apply — the banner must not claim otherwise.
    echo "[affected] MODE=full (degraded: ${_aff_fallback}) — selection declines disabled; relevance declines still apply." >&2
  fi
elif (( _ENUMERATE == 0 )); then
  if (( _AFFECTED == 1 )); then
    echo "[affected] MODE=affected (group-scoped: TEST_GROUP=$TEST_GROUP — every in-group registration selects)" >&2
  else
    echo "[affected] MODE=full" >&2
  fi
fi
# Loud about WHICH diff selected (#9173): a staged-scope run always names its
# scope beside the MODE line — silent narrowing is the failure class this
# telemetry exists against. Gated on an axis that consumes the diff (the
# `_AFFECTED` pre-pass — the TEST_GROUP=affected alias arms it too, #8621), not
# on _ENUMERATE — `--print-affected-set` receipts must name their scope too. A
# staged flag under CI/full (`_AFFECTED=0`) prints nothing: the flag is a
# no-op there and the line would claim a scope no run consulted.
if [[ "${_AFF_SCOPE:-branch}" == "staged" ]] \
  && (( _AFFECTED == 1 || _PRINT_AFFECTED == 1 )); then
  printf 'AFFECTED_SCOPE\tscope=staged\n'
fi

# Selection report (#9307). The pre-pass above is the ONLY place a selection bit
# is decided, so this reads those bits rather than recomputing them: what is
# printed is what the dispatch walk applies. Every real affected run states its
# selection on stdout; --print-selection additionally prints one row per
# runnable suite and stops here, running nothing. A degraded run has no
# per-suite bits (the whole battery runs), so it says so instead of inventing a
# selection.
# Single-source formatter shared by stdout emission and `_sc_store` (#14437) so
# cold stdout and cached `.sel` bodies cannot drift in format.
_aff_print_selection_stream() {
  local _i _na=0 _ne=0
  for (( _i=1; _i<=${_aff_ordinal:-0}; _i++ )); do
    # A DECLINED (relevance) record carries no selection bit: no row for it.
    [[ -n "${_aff_sel[$_i]:-}" ]] || continue
    if (( _PRINT_SELECTION == 1 )); then
      printf 'AFFECTED_SELECTED\t%s\t%s\t%s\t%s\n' "${_aff_label[$_i]}" "${_aff_sel[$_i]}" \
        "${_aff_cls[$_i]:-}" "${_aff_edges[$_i]:-}"
    fi
    if [[ "${_aff_sel[$_i]}" == "1" ]]; then
      case "${_aff_cls[$_i]:-}" in
        always_on) _na=$(( _na + 1 )) ;;
        edge:*)    _ne=$(( _ne + 1 )) ;;
      esac
    fi
  done
  printf 'AFFECTED_SUMMARY selected=%d of=%d always_on=%d edge=%d fallback=none\n' \
    "$_aff_selected" "$_aff_cmd_records" "$_na" "$_ne"
}

if (( _AFFECTED == 1 && _ENUMERATE == 0 )) && [[ "$TEST_GROUP" == "all" ]]; then
  # Would this diff select the infra runner? Read after the trigger block AND the
  # _diff_detect_ok fail-safe, so it is the real value (#14381). Print-only, once:
  # a selection-cache hit already printed it ahead of the served body.
  _infra_receipt
  if (( ${_sc_hit:-0} == 1 )); then
    :
  elif (( _aff_ready == 1 )); then
    _aff_print_selection_stream
  elif [[ -n "$_aff_fallback" ]]; then
    printf 'AFFECTED_SUMMARY selected=all of=all always_on=all edge=all fallback=%s\n' "$_aff_fallback"
  fi
  if (( _PRINT_SELECTION == 1 && _SC_LIB_OK == 1 )); then
    _sc_store
  fi
  if (( _PRINT_SELECTION == 1 )); then exit 0; fi
fi

# WHY THE want_infra CONJUNCT IS LOAD-BEARING. These notices used to key on `_infra_in_diff`
# alone — a fact about the DIFF — while the runner keys on `want_infra`, a fact about
# TEST_GROUP, and nothing coupled them. CI runs `test-all.sh webplat`, `bun` and `scripts`;
# want_infra is false in all three. So on every CI run of an infra-touching PR — exactly the
# case this phase exists for — three job logs affirmatively announced that the infra runner
# would be invoked, and it never was. That is strictly worse than what it replaced: the old
# text said "infra is NOT covered above", which was true in every group. Inverting the
# sentence without adding this conjunct turned a universally-true warning into a
# conditionally-false assurance.
if ! want_infra; then
  _infra_skip_reason="group"
  if [[ "$_infra_in_diff" == 1 ]]; then
    echo ""
    echo "NOTE: your diff touches apps/web-platform/infra/, but TEST_GROUP=$TEST_GROUP does"
    echo "      NOT include the infra runner. Nothing below is evidence for that directory."
    echo "      Cover it with either:"
    echo "        bash apps/web-platform/infra/run-registered-suites.sh"
    echo "        TEST_GROUP=infra bash scripts/test-all.sh"
    echo ""
  fi
elif [[ "$_diff_detect_ok" == 0 ]]; then
  echo ""
  echo "NOTE: could not determine this branch's diff (no origin/main, shallow clone, or a"
  echo "      fresh repo), so this runner cannot tell whether apps/web-platform/infra/ is"
  echo "      affected. Assuming it IS: the CI-registered infra runner will be invoked"
  echo "      below as a nested suite. This costs time on an irrelevant diff, which is the"
  echo "      safe direction — the unsafe one is a green that skipped it silently."
  echo "      Set SOLEUR_INCIDENT_SKIP=1 to skip it on an incident path — that skip is loud"
  echo "      and prints its re-run command."
  echo ""
elif [[ "$_infra_in_diff" == 1 ]]; then
  echo ""
  echo "NOTE: your diff touches apps/web-platform/infra/. The CI-registered infra runner"
  echo "      (apps/web-platform/infra/run-registered-suites.sh) will be invoked below as a"
  echo "      nested suite, so the summary DOES account for it. Set SOLEUR_INCIDENT_SKIP=1"
  echo "      to skip it on an incident path — that skip is loud and prints its re-run"
  echo "      command."
  echo ""
fi

# Contention preamble — emitted before the first `--- <suite> ---` line so a
# contended run is self-identifying and a false RED is never again diagnosed
# as a regression (AC1/AC2).
# NOT under --enumerate. tc_preamble is a full /proc walk (one awk per pid — MEASURED at 5.7s
# of an 8.2s enumerate pass, i.e. 70% of it) whose entire output is a capacity and contention
# verdict about running suites. An enumerate pass starts none and takes no lock, so every
# reading it produces is inapplicable, and the shard-totality guard invokes this path ~35 times
# per run (its fanned-out leg, altK, heavy, and probe enumerations). Skipping it takes that
# guard from 83s to ~25s.
#
# EXPRESSED AS A FUNCTION REDEFINITION, NOT AN `if` AROUND THE CALL — the call must stay at
# COLUMN 0. `scripts/test-all-killed-classification.test.sh` and
# `scripts/test-all-runtime-ceiling.test.sh` build their sandboxes by neutering this call with
# a `^tc_preamble` column-anchored `re.sub`, and unlike every neighbouring edit in those
# builders that substitution is NOT wrapped in their `sub_once()` assert — so indenting it makes
# both silently substitute nothing. Measured: the anchor matched 1 on origin/main and 0 once
# indented. The cost is not merely the ~5.7s walk per sandbox arm: killed-classification clears
# SOLEUR_ALLOW_FULL_GATE, so a live tc_preamble re-arms the sibling refusal INSIDE its
# sandboxes and their colour becomes a function of whether another gate run is in flight on the
# box. Same class as the splice-boundary and column-0-anchor breakages below.
if (( _ENUMERATE == 1 )); then
  tc_preamble() { :; }
  tc_tmp_entry_count() { printf '0\n'; }
fi
tc_preamble
_TC_RUN_START_ENTRIES=$(tc_tmp_entry_count)

# Orphaned-PROCESS probe (#7537), emitted with the contention banners because it
# answers the same question they do — "is something else on this box eating the
# capacity this run needs?" — for processes rather than for /tmp.
#
# REPORT ONLY. Nothing in this repo invokes `reap` automatically: the detector
# has never been observed firing on a real orphan, so the first strike is a
# READER'S judgment. This is the moment an actor is present and already reading
# stderr, which is what makes a report here a decision point rather than a
# declaration site.
#
# `timeout 10` AND `|| true` are both load-bearing and cover different failures:
# `|| true` covers a non-zero exit, and `timeout` covers what it cannot — an
# unresponsive NFS/FUSE/autofs mount puts readlink/stat in uninterruptible
# sleep, and a command that never returns is never rescued by `|| true`.
#
# EXCLUDE_PGID is passed EXPLICITLY rather than inferred: `timeout` runs its
# child in its own process group, so the probe computing its own pgid would get
# timeout's pid rather than this runner's, and this runner's command-
# substitution forks would not be excluded from its own reap set.
# Enumerate mode runs no suite and answers to a READER parsing records, so the
# probe's /proc walk and timeout are dead work there — the nested affected
# pre-pass pays it ~440 registrations upstream of any suite.
if [[ -z "${CI:-}" && $_ENUMERATE == 0 ]] && [[ -x scripts/orphan-process-reaper.sh || -f scripts/orphan-process-reaper.sh ]]; then
  _orphan_rc=0
  ORPHAN_REAPER_EXCLUDE_PGID="$(command ps -o pgid= -p $$ 2>/dev/null | tr -d ' ' || true)" \
    timeout 10 bash scripts/orphan-process-reaper.sh report || _orphan_rc=$?
  # The caller emits on a non-zero rc ITSELF. `|| true` hides the status, so
  # without this line "the detector did not run" is indistinguishable from "it
  # ran and found nothing" — and the second reads as an all-clear.
  if [[ "$_orphan_rc" != "0" ]]; then
    printf 'ORPHAN_SCAN valid=0 reason=rc%s\n' "$_orphan_rc"
  fi
  unset _orphan_rc
fi

# The capacity verdict (#7545), emitted BETWEEN the preamble and the lock —
# after the readings exist, before the wait that may consume them.
#
# It is built from the values tc_preamble just promoted, never from a second
# /proc walk: two walks are two non-atomic snapshots, and a run that printed
# CAPACITY_OK above SIBLING_RUN_DETECTED: 2 would be reporting on two different
# machines. One call site, because the runner has one top-level control flow.
#
# Changes NO exit code and blocks NO suite. Every run that completes today still
# completes; the only new thing is that it says what it measured.
tc_capacity_line >&2

# --- Sibling full-gate refusal (#7553) -------------------------------------------------------
#
# The SOLEUR_SUBAGENT refusal above binds to a condition an agent must DECLARE. Nothing in this
# repository sets that variable — measured across every occurrence: ADR prose, learnings, archived
# plans, two skill sentences, and tests that set it for their own arm. So its antecedent has never
# held in normal operation and the refusal has never fired for the case it was written for.
#
# This one binds to a condition the runner MEASURES. tc_preamble has already resolved how many
# OTHER worktrees are running test-all.sh (via /proc, excluding this run's own ancestors and
# process group), so no spawn-path cooperation is needed and there is no fail-open mode when some
# upstream harness changes an undocumented variable. It is also the arm CI can actually run: start
# a real sibling, assert the second invocation is refused.
#
# It fires HERE, AFTER tc_preamble (which computes the count) and BEFORE tc_acquire, deliberately.
# Refusing after tc_acquire would make a run that should never have started wait up to
# TC_LOCK_TIMEOUT (3600 s) to be told so, and take the advisory lock a legitimate sibling is queued
# on. A refused run must cost nothing.
#
# ADDITIVE, not a replacement: the SOLEUR_SUBAGENT arm above is untouched and still exits 4.
# The count must be one THIS process measured. TC_SIBLING_RUN_COUNT is exported, so a nested
# test-all.sh inherits it — and a suite that drives this runner as its SUT neuters tc_preamble
# in its sandbox, so the inherited number describes a machine state the sandbox never looked
# at. Refusing on it turned every such suite red whenever any sibling happened to be running,
# for a reason unrelated to its subject. Measured PRE-STAMP — i.e. against the tree before the
# TC_SIBLING_RUN_COUNT_PID condition below existed — `TC_SIBLING_RUN_COUNT=4` alone took
# test-all-killed-classification from 77/0 to 40/37 and test-all-infra-coverage-notice from
# 118/0 to 38/81. Those two numbers are NOT reproducible at HEAD: re-running that A/B now
# returns 77/0 and 118/0, because the stamp is exactly what makes an inherited count inert.
# tc_preamble stamps TC_SIBLING_RUN_COUNT_PID with its own $$ and does not export it, so an
# inherited count carries no stamp and cannot refuse.
# Exempt under --enumerate for the same reason as the SOLEUR_SUBAGENT refusal above: an
# enumerate pass runs no suite, so it cannot contend with the sibling this refusal protects.
# Leaving it in force would make the shard-totality guard fail whenever any sibling gate ran,
# i.e. a guard whose colour depended on another worktree.
#
# The exemption is a CONJUNCT INSIDE the existing `[[ ]]`, not a new condition in front of it,
# so the statement still begins `if [[ "${TC_SIBLING_RUN_COUNT:-0}"` at column 0.
# plugins/soleur/test/fanout-suite-scope.test.sh anchors on exactly that prefix to assert this
# refusal precedes tc_acquire — deliberately, because a comment line cannot begin with `if [[`
# — and requires EXACTLY ONE match, so a leading condition silently takes the count to 0 and the
# ordering guard stops identifying any statement at all.
# Degraded-full re-check (#8322). The early SOLEUR_SUBAGENT arm exempts affected
# runs, but an affected run that DEGRADED to full above (undecidable diff,
# missing index, runner-changed, extraction-failed, force-all) IS a full-gate run for contention
# purposes — so the refusal is re-evaluated HERE, post-derivation, where
# `_aff_fallback` now carries the verdict. Fires before tc_acquire like the
# primary arm, and for the same reason: a refused run must cost nothing.
if (( _AFFECTED == 1 && _ENUMERATE == 0 )) && [[ -n "$_aff_fallback" \
      && "${SOLEUR_SUBAGENT:-}" == "1" && "${SOLEUR_ALLOW_FULL_GATE:-}" != "1" ]]; then
  echo "ERROR: refusing a full-gate run — SOLEUR_SUBAGENT=1 is set, and affected selection" >&2
  echo "       degraded to the full battery (reason=${_aff_fallback}) (TEST_GROUP=$TEST_GROUP)." >&2
  echo "" >&2
  echo "Spawned agents run only the suites targeting the files they were given." >&2
  echo "Run the suite covering your files directly:" >&2
  echo "    bash <path/to/the/suite.test.sh>" >&2
  echo "" >&2
  echo "If you are the lead and this IS the sanctioned gate run, override explicitly:" >&2
  echo "    SOLEUR_ALLOW_FULL_GATE=1 bash scripts/test-all.sh --full" >&2
  # Said last, because the last line is what gets followed: a broken read usually clears, and then the selection is back.
  if [[ "$_aff_fallback" == "extraction-failed" ]]; then
    echo "" >&2
    echo "For reason=extraction-failed, do this first, before either of the above: ${_AFF_FEED_BROKEN#* }: $_AFA" >&2
  fi
  exit 4
fi

# The affected axis is exempt here for the same reason as the SOLEUR_SUBAGENT refusal
# above: it is the targeted substitute this refusal prescribes (in either spelling —
# TEST_GROUP=affected normalises to the --affected axis at parse, #8621), and it still
# queues on the advisory lock like any run — so an agent arriving mid-battery gets its
# scoped evidence serialised rather than refused outright (which would push it to
# lock-free per-file invocations, the very contention shape this refusal exists to prevent).
if [[ "${TC_SIBLING_RUN_COUNT:-0}" -gt 0 && "${TC_SIBLING_RUN_COUNT_PID:-}" == "$$" \
      && "$_ENUMERATE" == "0" \
      && "${SOLEUR_ALLOW_FULL_GATE:-}" != "1" \
      && ( "$_AFFECTED" == "0" || -n "$_aff_fallback" ) ]]; then
  echo "ERROR: refusing a full-gate run — ${TC_SIBLING_RUN_COUNT} sibling full-gate run(s) already in flight (TEST_GROUP=$TEST_GROUP)." >&2
  echo "" >&2
  echo "The offending worktree(s) are listed in the contention preamble above, under" >&2
  echo "'[contention] siblings:'. Concurrent full-gate runs inflate each other's timings, and on a" >&2
  echo "contended host push suites past their own timeouts — turning a green suite red for a reason" >&2
  echo "unrelated to your diff, so the next reader investigates a phantom." >&2
  echo "" >&2
  echo "Run the affected set — what your diff actually reaches — instead (it is exempt from" >&2
  echo "this refusal):" >&2
  echo "    bash scripts/test-all.sh --affected" >&2
  echo "or the runner-selected diff scope:" >&2
  echo "    TEST_GROUP=affected bash scripts/test-all.sh" >&2
  echo "or the suite covering your files directly:" >&2
  echo "    bash <path/to/the/suite.test.sh>" >&2
  echo "" >&2
  echo "Or wait for the sibling to finish. If you are the lead and this IS the sanctioned gate run," >&2
  echo "override explicitly:" >&2
  echo "    SOLEUR_ALLOW_FULL_GATE=1 bash scripts/test-all.sh --full" >&2
  # Same rc as the SOLEUR_SUBAGENT refusal: both mean REFUSED, nothing ran, nothing unresolved.
  # Deliberately NOT 3 — #7424 assigned 3 the meaning "a suite was terminated, coverage not
  # obtained", which is the opposite claim.
  exit 4
fi

# Advisory, self-announcing queue (#6789). Acquired INTERNALLY (not by a caller
# wrapping the script) so no invocation can forget it. It NEVER aborts — on
# timeout it proceeds with a named banner, so it cannot wedge a run. CI and the
# SOLEUR_DISABLE_SESSION_STATE kill switch are honoured inside tc_acquire.
# Declared BEFORE tc_acquire, i.e. OUTSIDE the region the two suites that drive this runner as
# their SUT replace wholesale. scripts/test-all-killed-classification.test.sh and its sibling
# splice their own fixture body between the lock-acquire call below and the epilogue, so a
# variable first assigned inside that window does not exist in their sandbox while the reader
# after it does — and under `set -u` that aborts the sandbox mid-run. Measured: it took AC2, AC3
# and AC8b red in a suite this branch does not otherwise touch. Exactly the shape of #7553's own
# regression, recorded in ADR-196 Decision 7.
#
# The anchors are NOT quoted verbatim here on purpose. Those fixtures locate the splice window by
# substring and require it to be UNIQUE; an earlier draft of this comment quoted the acquire call
# exactly, so the literal appeared twice and every sandbox build failed with
# "sandbox build failed: killed_only/none" — 40 passed, 51 failed, in a suite whose own code was
# untouched. A comment that names a token a parser keys on is part of that parser input
# (cq-assert-anchor-not-bare-token), which is this branch's own subject.
#
# Initialised to the NOT-MEASURED value, so a sandbox that drops the capture degrades to an
# honest "this run is not evidence" NOTE rather than either aborting or silently claiming a
# clean boundary.
# --- Runtime ceiling state (#7869) -----------------------------------------
#
# Declared HERE, at top level, deliberately: it is OUTSIDE the region that
# scripts/test-all-killed-classification.test.sh and its sibling replace
# wholesale. run_suite is defined above that region and survives into their
# sandboxes, so a variable it reads that were first assigned inside the window
# would be unbound there — and under `set -u` that aborts a suite this branch
# does not otherwise touch.
_RUN_START_EPOCH="${EPOCHSECONDS:-0}"
_ceiling_tripped=0
_ceiling_declined=0
# Suites this run has completed — stamped into the holder marker (#7697) once
# per run_suite call. Same splice-window constraint as the ceiling state.
_suites_completed=0

# --- #8940 / #8993 state ---------------------------------------------------
# Declared HERE, at top level, for the same splice-window reason as the
# ceiling state above: run_suite and the EXIT trap live inside the region
# sibling suites splice into their sandboxes, so a variable first assigned
# below the acquire statement would be unbound there under `set -u`.
#
# _suite_log_in_flight: path of the tee'd log for the suite currently
# executing — the EXIT trap retains it durably when the run dies mid-suite.
# _RUN_WD_PID: the #8993 parent-death watchdog subshell; disarmed by the
# EXIT trap. _durable_log_dir: outside the session scratch root so the
# artifact survives `_soleur_scratch_cleanup`. Age reap (#9117): run dirs in
# the DEFAULT namespace older than 14 days are removed by `_gc_durable_logs`
# below (called once, after the lock acquisition, so sandbox copies that
# replace that window never run it against a real /var/tmp). Only non-ok
# suites produce files.
_suite_log_in_flight=""
_RUN_WD_PID=""
_durable_log_dir="${SOLEUR_TEST_ALL_LOG_DIR:-${SOLEUR_SCRATCH_BASE:-/var/tmp}/soleur-test-all-logs}/$(basename -- "$PWD")-$$-${EPOCHSECONDS:-0}"
# Ownership, not presence: the exported SOLEUR_SCRATCH_SESSION_ROOT is
# inherited by every nested runner a suite spawns (sandbox copies, fixture
# invocations), and begin() deliberately keeps the parent's root for them.
# A nested run taking the tee path would BOTH write into the parent's log
# dir AND — measured — silently skip the else-branch the sandbox splices
# replace (the affected suite asserted on missing RAN receipts precisely
# this way). The allocating run is identified by the lib's own owner pid.
_suite_log_dir=""
if [[ -n "${SOLEUR_SCRATCH_SESSION_ROOT:-}" \
   && "${SOLEUR_SCRATCH_OWNER_PID:-}" == "$$" ]]; then
  _suite_log_dir="${SOLEUR_SCRATCH_SESSION_ROOT}/suite-logs"
elif [[ -n "${SOLEUR_SCRATCH_SESSION_ROOT:-}" \
   && -z "${SOLEUR_SCRATCH_OWNER_PID:-}" ]]; then
  # SESSION_ROOT set with NO owner pid at all is not the nested-runner
  # shape (begin() always pairs the two) — it is a hand-exported root, and
  # the battery is about to run bare with no durable logs. Say so.
  printf '[note] suite tee capture skipped — SOLEUR_SCRATCH_SESSION_ROOT exported without SOLEUR_SCRATCH_OWNER_PID (#8940)\n' >&2
fi
# A durable dir pointing INSIDE the scratch root would name files the
# _soleur_scratch_cleanup deletes at exit — the `log=` path would fabricate
# at read time. Relocate rather than refuse: the override's intent survives.
case "${_durable_log_dir}/" in
  "${SOLEUR_SCRATCH_SESSION_ROOT:-\0}/"* )
    _durable_log_dir="${SOLEUR_SCRATCH_BASE:-/var/tmp}/soleur-test-all-logs/$(basename -- "$PWD")-$$-${EPOCHSECONDS:-0}"
    printf '[note] SOLEUR_TEST_ALL_LOG_DIR inside the scratch root — relocated to %s (#8940)\n' "$_durable_log_dir" >&2
    ;;
esac

# wd-default-arm-begin
# #9814: a local affected-shaped run pays near-nothing for the timing data the
# weight-drift comparator needs — default TEST_TIMING_LOG into the per-run
# durable dir (it rides the #9117 age-reap like the suite logs beside it).
# In-shell, NEVER export: suite children that spawn a nested copy of this
# runner would otherwise append THEIR fixture rows into this run's log —
# phantom committed=unmeasured lines on every runner-touching diff (the
# documented hazard test-all-infra-coverage-notice.test.sh names outright;
# every consumer here — run_suite's >>, _emit_bytes_probe, the epilogue emit —
# reads it in this process). The writability probe is load-bearing: run_suite
# appends with >> under set -e, so an unwritable target aborts the run
# mid-suite — degrade to "no timing log", never to "dead runner".
# _AFFECTED==1 is the single arming fact (ADR-242): the local all-group default
# arms it, an explicit --affected arms it, and the TEST_GROUP=affected alias
# arms it identically before being normalised to `all` at parse (#8621).
# enumerate/print paths are side-effect-free by contract, so they decline
# before paying a mkdir.
if [[ -z "${TEST_TIMING_LOG:-}" ]] && [[ -z "${CI:-}" ]] \
  && (( _ENUMERATE == 0 && _PRINT_SELECTION == 0 )) \
  && { [[ "${TEST_GROUP:-all}" == "all" ]] && (( _AFFECTED == 1 )); }; then
  if mkdir -p "$_durable_log_dir" 2>/dev/null \
    && [[ -w "$_durable_log_dir" && -O "$_durable_log_dir" ]]; then
    # -O: the leaf name is predictable (basename-$$-EPOCHSECONDS); a co-tenant
    # pre-creating it could plant a read-only or symlinked suite-timings.tsv —
    # ownership required, not just writability. The truncate doubles as the
    # file-level probe AND closes the bash-3.2 (no EPOCHSECONDS) PID-reuse
    # stale-row read — a non-writable stale leaf declines the arm rather than
    # letting the first >> abort the run mid-suite.
    TEST_TIMING_LOG="$_durable_log_dir/suite-timings.tsv"
    if : > "$TEST_TIMING_LOG" 2>/dev/null; then
      printf '[note] weight-drift: timing log at %s\n' "$TEST_TIMING_LOG" >&2
    else
      printf '[note] weight-drift: timing log declined — %s not writable; WEIGHT_DRIFT lines will not emit\n' \
        "$TEST_TIMING_LOG" >&2
      TEST_TIMING_LOG=""
    fi
  else
    printf '[note] weight-drift: timing log declined — %s not writable; WEIGHT_DRIFT lines will not emit\n' \
      "$_durable_log_dir" >&2
  fi
fi
# wd-default-arm-end

# _gc_durable_logs <namespace-dir> <days> — age-reap <label>-<pid>-<epoch> run
# dirs from the DEDICATED durable-log namespace (#9117). The one place a
# recursive delete on a shared base is acceptable: this namespace is created
# only by this runner, and the guards below keep the delete inside it — the
# namespace must be literally named soleur-test-all-logs (so a
# SOLEUR_TEST_ALL_LOG_DIR override pointing at an operator directory is never
# reaped), entries are matched by shape, and only plain directories owned by
# this uid are considered (a symlink is never followed). One bounded
# `find -mindepth 1 -maxdepth 1`; an invalid or zero window reaps nothing.
_gc_durable_logs() {
  local ns="$1" days="${2:-14}" e
  [[ "$days" =~ ^[1-9][0-9]*$ ]] || return 0
  [[ "${ns##*/}" == "soleur-test-all-logs" && -d "$ns" && ! -L "$ns" ]] || return 0
  while IFS= read -r -d '' e; do
    [[ "${e##*/}" =~ ^.+-[0-9]+-[0-9]+$ && "$e" == "$ns/"* && -d "$e" && ! -L "$e" ]] || continue
    rm -rf -- "$e" 2>/dev/null || true
  done < <(find "$ns" -mindepth 1 -maxdepth 1 -type d -user "$(id -u)" -mtime "+$days" -print0 2>/dev/null)
  return 0
}

# The ceiling is resolved ONCE, here, rather than re-parsed inside run_suite on each of its
# ~194 invocations. Three defects collapse into this single evaluation:
#
#   (a) OCTAL. `(( 08 ))` is a base-8 literal in bash and an ERROR; awk has no such rule. Two
#       consumers reading one knob through two parsers therefore DIVERGED on any zero-padded
#       value — `07200` meant 3712 s here and 7200 s to the sibling filter, and 3712 s is BELOW
#       the lowest runtime this repo records for a healthy contended run. A guard that curtails
#       healthy work is worse than no guard. `10#` forces base 10; the runner already uses that
#       idiom for EPOCHREALTIME microseconds and this code failed to carry it over.
#   (b) CI. `tc_acquire` exempts CI because a shard is already isolated, and the reasoning
#       applies with more force here: the ceiling's premise is "a run past it has no consumer",
#       and in a shard the consumer is the required `test` check. GitHub's default job timeout is
#       360 min against this 240 min ceiling, so unexempted it would fire FIRST and red a
#       required check on a run that was merely slow.
#   (c) SILENCE. The one path where the guard does nothing had no signal, so "armed" and
#       "disabled since someone exported a malformed value" were indistinguishable.
#
# 0 means DISABLED. Every branch below fails toward keep-running.
_CEILING_S=0
if [[ -n "${CI:-}" ]]; then
  : # Exempt, deliberately silent: it would fire on every CI run and carry no information.
elif [[ "${TC_RUNTIME_CEILING_S:-}" =~ ^[0-9]+$ ]] && (( 10#${TC_RUNTIME_CEILING_S} > 0 )); then
  _CEILING_S=$(( 10#${TC_RUNTIME_CEILING_S} ))
else
  echo "[contention] BANNER SOLEUR_TEST_ALL_CEILING_UNAVAILABLE value=${TC_RUNTIME_CEILING_S:-<unset>} — the runtime ceiling is DISABLED for this run; it will not stop starting suites however long it runs." >&2
fi

# Sampled either side of the infra run_suite call so a ceiling-declined suite cannot be
# recorded as covered. Declared here, with its siblings, for the same splice-window reason.
_infra_declined_before=0

_repo_guard_ok=0
_repo_state_before=""
_repo_last_suite="(none started)"
# Set by the end block once the boundary has been re-read and reported. Until then the EXIT trap
# below owns the verdict.
_repo_boundary_reported=0

# Before #7652 a run that ended before the end boundary emitted nothing — the runner armed no EXIT
# trap —
# and the escape most likely to end a run early is exactly the one that would suppress the
# verdict. So "no FATAL line" is indistinguishable from "clean", which is the reading that ships.
# This trap makes that absence speak for the signals bash can trap.
#
# STATED BECAUSE IT WOULD OTHERWISE BE OVER-READ: bash cannot trap SIGKILL, so an OOM-killed or
# `kill -9`'d run still emits nothing and still reads as silence. This closes the ordinary
# early-exit and timeout cases, not the whole class. Claiming otherwise here would be the same
# AP-021 defect the boundary exists to remove.
_repo_boundary_exit_note() {
  [[ "$_repo_boundary_reported" == 1 ]] && return 0
  [[ "$_repo_guard_ok" == 1 ]] || return 0
  echo "" >&2
  echo "NOTE: this run ended before the repo-write boundary was re-read, so it is NOT evidence" >&2
  echo "      that no suite wrote to your repository. The absence of a [FATAL] line above means" >&2
  echo "      the check did not run, not that it passed. Last suite started: ${_repo_last_suite}" >&2
}
# Free the incident sandbox this runner MINTED (ADR-129 rule (c)).
#
# Registered HERE, not at the allocation site: a later bare `trap ... EXIT` CLOBBERS an earlier one
# outright (measured -- it does not compose), so a trap up there would have looked correct and freed
# nothing. Skipped when the root was INHERITED: freeing an outer runner's sandbox mid-run would
# silently re-point every later suite at the operator's real ledger.
_soleur_refguard_cleanup() {
  # The hook dir is a mktemp copy, so lefthook's auto-install lands in /tmp instead of the
  # repository. Guarded on the name so a mis-set variable cannot rm an unrelated path.
  [[ -n "${_soleur_refguard_dir:-}" && "$_soleur_refguard_dir" == */soleur-refguard.* ]] \
    && rm -rf "$_soleur_refguard_dir"
  return 0
}

_soleur_inc_cleanup() {
  [[ -n "${_soleur_inc_owned:-}" && "$_soleur_inc_owned" == */soleur-inc-* ]] && rm -rf "$_soleur_inc_owned"
  # `return 0` is LOAD-BEARING, not tidiness. When the root was INHERITED,
  # _soleur_inc_owned is unset, so the `[[ ]] && rm` compound above returns 1 --
  # and this function is the LAST command of the EXIT trap. Under `set -e`
  # (line 2) that becomes the SCRIPT's exit status, so a fully successful run
  # exits 1. Measured:
  #     set -euo pipefail, owned UNSET -> rc=1
  #     set -euo pipefail, owned SET   -> rc=0
  # The inherited case is exactly the nested one -- any suite that drives
  # test-all.sh as its subject inherits the outer run's root -- so every such
  # suite saw rc=1 on a green run. That is what reddened
  # test-all-runtime-ceiling and test-all-killed-classification.
  return 0
}

# _enum_wd_disarm() and _wd_descendants() are hoisted above _provisional_scratch_exit (#14437).

# The #8993 run-path watchdog's disarm mirrors _enum_wd_disarm exactly: TERM,
# a bounded stat!=Z poll for the live-trap exit, then KILL. Without it a
# normal run's exit leaks the watchdog subshell's tracked sleep holding an
# inherited stdout pipe open for up to _RUN_WD_POLL_S past process death —
# the enumerate watchdog's own failure shape, one level up.
_run_wd_disarm() {
  if [[ -n "${_RUN_WD_PID:-}" ]]; then
    kill "$_RUN_WD_PID" 2>/dev/null || true
    local _d=0
    while (( _d < 20 )) \
      && kill -0 "$_RUN_WD_PID" 2>/dev/null \
      && [[ "$(ps -o stat= -p "$_RUN_WD_PID" 2>/dev/null)" != Z* ]]; do
      sleep 0.1; _d=$(( _d + 1 ))
    done
    kill -KILL "$_RUN_WD_PID" 2>/dev/null || true
    wait "$_RUN_WD_PID" 2>/dev/null || true
  fi
}

# #8940 — a run terminated MID-SUITE never reaches the classification block
# that would copy the suite's tee'd log out of the scratch root, so the
# trap is the only place that arm is reachable. Runs BEFORE
# _soleur_scratch_cleanup in the trap chain — that cleanup deletes the
# scratch root the source file lives in.
_run_log_retain() {
  # #8231: parallel-mode captures for suites that never rendered, plus the
  # mktemp capture dir when the session root was unavailable. Runs BEFORE the
  # serial-mode early return — _suite_log_in_flight is only set on the serial
  # exec path, so under _pj_mode this branch would never reach the call.
  declare -F _pj_retain >/dev/null 2>&1 && _pj_retain || true
  local src="${_suite_log_in_flight:-}"
  [[ -n "$src" && -f "$src" ]] || return 0
  if mkdir -p "$_durable_log_dir" 2>/dev/null; then
    local dst="$_durable_log_dir/$(basename -- "$src")"
    if cp "$src" "$dst" 2>/dev/null; then
      printf '[suite-log] mid-termination retention: %s\n' "$dst" >&2 || true
    fi
  fi
  return 0
}
# #7697: test-all never calls release_lock — the fd dies with the process —
# so the holder marker minted at acquire needs an explicit removal or every
# completed run reads as a wedged holder to the next waiter. declare -F
# guarded: sandbox splices of this file may never source session-state.sh.
_lock_holder_cleanup() {
  declare -F release_lock >/dev/null 2>&1 || return 0
  release_lock test-all 2>/dev/null || true
}
trap '_repo_boundary_exit_note; _run_log_retain; _soleur_refguard_cleanup; _soleur_inc_cleanup; _soleur_scratch_cleanup || true; _enum_wd_disarm; _run_wd_disarm; _lock_holder_cleanup' EXIT

# NOT under --enumerate. The shard-totality guard runs this path from inside a gate run that
# already holds this lock; blocking here would deadlock the gate on itself. An enumerate pass
# executes no suite, so it needs no serialization.
#
# EXPRESSED AS THE LIB'S OWN KILL SWITCH RATHER THAN AN `if` AROUND THE CALL, and that shape is
# load-bearing twice over:
#
#   * `scripts/test-all-killed-classification.test.sh` and `scripts/test-all-runtime-ceiling.test.sh`
#     build their sandboxes by splicing THIS FILE from just after the acquire statement below to
#     just before the epilogue call. An `if` wrapped around it puts its `fi` inside that removed
#     region, so every sandbox becomes an unterminated `if` — a bash syntax error at EOF, which
#     surfaces as dozens of unrelated-looking assertion failures rather than as anything naming
#     this line. Measured: 37 failures across those two suites.
#   * `plugins/soleur/test/fanout-suite-scope.test.sh` asserts refusal-before-acquire structurally
#     on that statement at column 0, deliberately anchored so a comment cannot satisfy it.
#     Indenting it breaks that guard's ability to see the ordering it protects.
#
# `tc_acquire` honours SOLEUR_DISABLE_SESSION_STATE=1 before anything else and returns 0 with a
# named LOCK_SKIPPED_DISABLED line, so this is the layer's documented exemption rather than a
# bypass — and the statement stays at column 0, unwrapped.
#
# NOTE FOR EDITORS: the acquire statement's full text and the epilogue call's full text are both
# UNIQUENESS-ASSERTED by those sandbox builders (`assert s.count(anchor) == 1`). Quoting either
# verbatim in a comment takes the count above one and breaks every sandbox build before a single
# assertion runs — which is why the prose above describes them instead of reproducing them.
if (( _ENUMERATE == 1 )); then SOLEUR_DISABLE_SESSION_STATE=1; fi

# --- Orphan watchdog, normal run path (#8993) --------------------------------
#
# The enumerate watchdog above covers --enumerate/--print-affected-set; the
# NORMAL run path had no parent-death coverage at all — a runner orphaned
# while QUEUED on the advisory lock, or mid-suite, kept running with nobody
# to read the result and held the repo-global lock for the rest of its
# suite list (observed: a lefthook-spawned run surviving its `git commit`
# parent for hours, serializing every sibling worktree's gate behind it).
#
# Shape mirrors _ENUM_WATCHDOG, with two adaptations for a watch on the
# PARENT rather than the runner itself:
#   * $PPID is captured at SCRIPT scope — inside the watchdog subshell $PPID
#     would be the runner, not its parent.
#   * The parent's lstart is also captured at arm time and re-checked on every
#     poll: a dead parent's pid can be RECYCLED by an unrelated process, and a
#     recycled pid answers kill -0 with stat != Z — the lstart comparison is
#     what closes that hole (the enumerate watchdog needed it only at fire
#     time because its kill target is the runner, not the parent).
# A zombie or reparented-dead parent fires the same way as a dead one:
# `ps -o stat=` reports Z for an unreaped corpse.
#
# Debounce (#9686): the verdict is per-POLL, not per-READ — one anomalous
# sample (a transient `kill -0` ESRCH, a one-shot `stat==Z` answer, or an
# `lstart` mismatch under the fork churn a long suite generates) must not
# reap a live-parent run. Each poll produces a single verdict from the
# parent legs; only N CONSECUTIVE failed polls (default 3, knob
# SOLEUR_TEST_ALL_WD_FAILS_N) reach the terminate path — and only after a
# deciding-poll re-verify of the parent's identity, so a read that recovers
# on the boundary resets rather than reaps. The counter is consecutive-only,
# never cumulative: a sustained failure still terminates within ~N polls +
# the unchanged reap chain. Every failed poll prints a WARN naming the leg
# so a recurrence is self-describing. The runner-liveness leg above it gets
# the same consecutive counter — a transient ESRCH there had the identical
# false-reap blast radius.
#
# On fire: in-flight suite children are killed BEFORE the runner — a wedged
# suite child inherits the lock fd (no CLOEXEC) so terminating the runner
# alone releases nothing; killing children first is also what keeps the
# suite's tee'd log writer from outliving the run. The child list is
# snapshotted ONLY on verified-healthy runner polls (never before runner
# identity verification, so a recycled runner PID cannot poison `_wd_kids`)
# with per-child `lstart` metadata — after the runner dies the children
# reparent to init and a second pgrep -P enumerates nothing.
#
# Simultaneous runner+parent death (#9791): if the runner dies untrappably
# (SIGKILL/OOM) and its synchronous caller exits immediately, the parent-
# liveness leg can win the debounce race and `break` out of the poll loop
# before runner-liveness reaches `_RUN_WD_FAILS_N`. Both the in-loop runner-
# death threshold and the post-`break` guard check whether `_RUN_WD_TOP_PID`
# is already dead or zombie (with `! kill -0` re-checks on empty `ps` reads
# and before live-runner descendant clobber) and dispatch through the shared
# `_wd_reap_retained_kids` chokepoint without signaling a dead/recycled
# runner PID. SOLEUR_TEST_ALL_WD_POLL_S pins the poll interval for tests.
_RUN_WD_POLL_S="${SOLEUR_TEST_ALL_WD_POLL_S:-1}"
# 0 is not a valid floor — `sleep 0` busy-spins the poll into a CPU burn.
[[ "$_RUN_WD_POLL_S" =~ ^[0-9]+$ ]] && (( 10#$_RUN_WD_POLL_S >= 1 )) || _RUN_WD_POLL_S=1
# Consecutive-failure threshold (#9686). Same parse idiom as _RUN_WD_POLL_S;
# floor 1 preserves the pre-debounce single-poll semantics for tests; the
# ceiling bounds a garbage digit-string rather than letting the threshold
# become unreachable (which would silently disarm the #8993 guarantee).
# The 10# re-assignment matters: `10#` appears in the GUARD only, while the
# consumer `(( _wd_fails >= _RUN_WD_FAILS_N ))` re-parses the raw string —
# `08`/`09` would fail as octal there and turn `(( ))` permanently false.
_RUN_WD_FAILS_N="${SOLEUR_TEST_ALL_WD_FAILS_N:-3}"
[[ "$_RUN_WD_FAILS_N" =~ ^[0-9]+$ ]] && (( 10#$_RUN_WD_FAILS_N >= 1 && 10#$_RUN_WD_FAILS_N <= 3600 )) || _RUN_WD_FAILS_N=3
_RUN_WD_FAILS_N=$(( 10#${_RUN_WD_FAILS_N} ))
# Opt-out, stated rather than hidden: SOLEUR_TEST_ALL_ALLOW_ORPHAN=1 skips the
# arm for a caller that deliberately backgrounds this runner (a supervising
# wrapper that must outlive the launcher). Silence here would make "watchdog
# fired" and "watchdog never armed" indistinguishable.
if [[ "${SOLEUR_TEST_ALL_ALLOW_ORPHAN:-}" == "1" ]]; then
  printf '[contention] BANNER SOLEUR_TEST_ALL_ORPHAN_WATCHDOG_DISABLED — parent-death watchdog opted out via SOLEUR_TEST_ALL_ALLOW_ORPHAN=1; an orphaned run will hold the advisory lock until it finishes or is reaped.\n' >&2
elif (( _ENUMERATE == 0 )) && [[ -n "${PPID:-}" ]]; then
  _RUN_WD_TOP_PID=$$
  _RUN_WD_PARENT_PID=$PPID
  _RUN_WD_PARENT_LSTART="$(ps -o lstart= -p "$_RUN_WD_PARENT_PID" 2>/dev/null || true)"
  _RUN_WD_TOP_LSTART="$(ps -o lstart= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"
  (
    _wd_sleep=""
    # Own-pid discovery: $BASHPID reports THIS subshell's pid directly
    # (subshells share $$) — no fork, no ps, and no spawned child that can
    # outlive the watchdog and leak a `tr: write error` onto the run's
    # stderr if the disarm TERM lands mid-startup (measured in CI: the
    # probe+ps+tr startup raced disarm under shard load and the orphaned
    # tr printed EPIPE into the clean-run tail, breaking AC8's byte-shape
    # baseline, #9686).
    # bash 3.2 lacks BASHPID (var unset, not wrong) → the spawned-child
    # probe stays as the fallback path.
    _wd_self="${BASHPID:-}"
    if [[ -z "$_wd_self" || "$_wd_self" == "$$" ]]; then
      # A spawned child's PPID names THIS subshell unambiguously on every
      # bash version — the nested-bash `echo $PPID` cmdsub idiom is
      # unreliable because bash may fork rather than exec the inner
      # command, reporting the cmdsub's own pid. The probe child must
      # outlive the ps read (0.5s, not 0.01 — a near-zero sleep races the
      # fork+exec and loses on a loaded box); `|| true` is load-bearing
      # under pipefail or a failing ps aborts this subshell under set -e
      # before the first poll; ps column output is padded (` 691177`),
      # which silently no-ops both exact-match consumers (the
      # _wd_descendants `a == excl` ancestor break and the grep -vxF
      # whole-line filters) — a wrong _wd_self lets the watchdog's own
      # pid stay in the reap list, where the first `kill -TERM`
      # self-terminates it mid-reap (#9686).
      sleep 0.5 & _wd_probe=$!
      _wd_self="$(ps -o ppid= -p "$_wd_probe" 2>/dev/null | tr -d '[:space:]' || true)"
      [[ -n "$_wd_self" ]] || _wd_self="$(bash -c 'echo "$PPID"' || true)"
    fi
    trap '[[ -n "$_wd_sleep" ]] && kill -TERM "$_wd_sleep" 2>/dev/null || true; exit 0' TERM
    # SIGPIPE must not kill the watchdog mid-fire: the run's stderr reader is
    # often already gone on exactly the path that needs the kill.
    trap '' PIPE
    # Reap retained direct-child snapshot + transitive descendants when the
    # runner died untrappably (SIGKILL/OOM). Defined above `while :; do` so
    # both the in-loop threshold arm and the post-break dead-runner guard share
    # one chokepoint without signaling a dead/recycled runner pid (#8993/#9791).
    _wd_reap_retained_kids() {
      printf 'ERROR: runner died untrappably — reaping its in-flight suite children (#8993)\n' >&2 || true
      # Verify each retained direct child's identity (lstart when captured)
      # before walking descendants so a recycled child PID is never signaled;
      # union verified direct children with their transitive descendants, then
      # deduplicate and validate positive PIDs (>1, != self, != runner) so a
      # self-TERM or malformed token never truncates the sweep (#9686/#9791).
      local _wd_kp _wd_kls _wd_cur_ls _wd_desc _wd_cand _wd_kid
      local -a _wd_verified_roots=() _wd_targets=()
      if [[ -n "$_wd_kids_meta" ]]; then
        while IFS=$'\t' read -r _wd_kp _wd_kls; do
          if ! [[ "$_wd_kp" =~ ^[1-9][0-9]*$ ]] || (( _wd_kp <= 1 )); then
            continue
          fi
          [[ "$_wd_kp" != "$_wd_self" && "$_wd_kp" != "$_RUN_WD_TOP_PID" ]] || continue
          _wd_cur_ls="$(ps -o lstart= -p "$_wd_kp" 2>/dev/null || true)"
          if [[ -z "$_wd_cur_ls" ]] && ! kill -0 "$_wd_kp" 2>/dev/null; then
            continue
          fi
          if [[ -n "$_wd_kls" && -n "$_wd_cur_ls" && "$_wd_cur_ls" != "$_wd_kls" ]]; then
            continue
          fi
          _wd_verified_roots+=("$_wd_kp")
        done <<<"$_wd_kids_meta"
      fi
      if (( ${#_wd_verified_roots[@]} > 0 )); then
        _wd_desc="$(_wd_descendants "$_wd_self" "${_wd_verified_roots[@]}" || true)"
        while IFS= read -r _wd_cand; do
          if ! [[ "$_wd_cand" =~ ^[1-9][0-9]*$ ]] || (( _wd_cand <= 1 )); then
            continue
          fi
          [[ "$_wd_cand" != "$_wd_self" && "$_wd_cand" != "$_RUN_WD_TOP_PID" ]] || continue
          _wd_targets+=("$_wd_cand")
        done < <({ printf '%s\n' "${_wd_verified_roots[@]}"; printf '%s\n' "$_wd_desc" | tr ' \t' '\n'; } | grep -vxF "$_wd_self" | sort -u || true)
      fi
      if (( ${#_wd_targets[@]} > 0 )); then
        for _wd_kid in "${_wd_targets[@]}"; do
          kill -TERM -- "$_wd_kid" 2>/dev/null || true
        done
        sleep 2 & _wd_sleep=$!
        wait "$_wd_sleep" 2>/dev/null || true
        _wd_sleep=""
        for _wd_kid in "${_wd_targets[@]}"; do
          kill -KILL -- "$_wd_kid" 2>/dev/null || true
        done
      fi
    }
    _wd_kids=""
    _wd_kids_meta=""
    _wd_fails=0
    _wd_top_fails=0
    while :; do
      # Runner liveness FIRST (before refreshing the child snapshot, so a
      # recycled runner PID can never overwrite _wd_kids with unrelated
      # children — #9791): a runner-side untrappable death (SIGKILL/OOM)
      # while the parent lives leaves this subshell holding the inherited
      # stdout/stderr fds — a gone-but-held-pipe deadlock between a dead
      # run's watchdog and a live parent whose pipe reader never sees EOF.
      # The snapshot's children still hold the inherited lock fd — reap
      # them, then exit: there is no runner left to signal. Debounced like
      # the parent leg (#9686): a transient ESRCH on a live runner had the
      # same false-reap blast radius.
      _wd_top_bad=""
      if ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null; then
        _wd_top_bad=kill0
      else
        _wd_tstat="$(ps -o stat= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"
        if [[ "$_wd_tstat" == Z* ]]; then
          _wd_top_bad=zombie
        elif [[ -z "$_wd_tstat" ]] && ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null; then
          _wd_top_bad=kill0
        elif [[ -n "$_RUN_WD_TOP_LSTART" ]]; then
          # Identity check (#9686/#9791): a recycled runner pid still answers
          # kill -0 — only lstart tells "same pid, new process" apart. An
          # empty lstart on a LIVE runner is inconclusive, never a failure;
          # re-checking kill -0 catches death inside the ps read.
          _wd_tlstart="$(ps -o lstart= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"
          if [[ -n "$_wd_tlstart" && "$_wd_tlstart" != "$_RUN_WD_TOP_LSTART" ]]; then
            _wd_top_bad=lstart
          elif [[ -z "$_wd_tlstart" ]] && ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null; then
            _wd_top_bad=kill0
          fi
        fi
      fi
      if [[ -n "$_wd_top_bad" ]]; then
        _wd_top_fails=$(( _wd_top_fails + 1 ))
        printf 'WARN: runner-liveness poll failed (leg=%s, %s/%s consecutive) (#9686)\n' \
          "$_wd_top_bad" "$_wd_top_fails" "$_RUN_WD_FAILS_N" >&2 || true
        if (( _wd_top_fails >= _RUN_WD_FAILS_N )); then
          # No deciding-poll re-verify here: runner-liveness is already
          # debounced across _RUN_WD_FAILS_N consecutive polls, and each extra
          # poll delays fd release + retained-snapshot child reap (#9686/#9791).
          _wd_reap_retained_kids
          exit 0
        fi
      else
        _wd_top_fails=0
        # Refresh the direct-child snapshot ONLY when the runner passed
        # liveness + identity checks (#9791): keeps the last non-empty
        # snapshot across transient empty pgrep reads while preventing a
        # recycled runner PID's children from poisoning _wd_kids.
        _wd_kids_new="$(pgrep -P "$_RUN_WD_TOP_PID" 2>/dev/null | grep -vxF "$_wd_self" || true)"
        if [[ -n "$_wd_kids_new" ]]; then
          _wd_kids_meta_new=""
          while IFS= read -r _wd_kp; do
            if ! [[ "$_wd_kp" =~ ^[1-9][0-9]*$ ]] || (( _wd_kp <= 1 )); then
              continue
            fi
            _wd_kls="$(ps -o lstart= -p "$_wd_kp" 2>/dev/null || true)"
            if [[ -z "$_wd_kls" ]] && ! kill -0 "$_wd_kp" 2>/dev/null; then
              continue
            fi
            _wd_kids_meta_new="${_wd_kids_meta_new}${_wd_kp}"$'\t'"${_wd_kls}"$'\n'
          done <<<"$_wd_kids_new"
          if [[ -n "$_wd_kids_meta_new" ]]; then
            _wd_kids="$_wd_kids_new"
            _wd_kids_meta="$_wd_kids_meta_new"
          fi
        fi
      fi
      # Parent liveness verdict — ONE per poll (#9686): alive AND not-zombie
      # AND (when we captured a baseline) the SAME process — pid reuse after
      # parent death must not read as "parent still alive". A failed verdict
      # increments the consecutive counter; a healthy poll resets it.
      _wd_bad=""
      # `|| true` on every ps read: a non-zero ps (pid dying in the
      # kill-0→ps gap, fork/exec failure under churn) would otherwise abort
      # this subshell under set -e — a silent, permanent fail-open (#9686).
      if ! kill -0 "$_RUN_WD_PARENT_PID" 2>/dev/null; then
        _wd_bad=kill0
      else
        _wd_pstat="$(ps -o stat= -p "$_RUN_WD_PARENT_PID" 2>/dev/null || true)"
        if [[ "$_wd_pstat" == Z* ]]; then
          _wd_bad=zombie
        elif [[ -n "$_RUN_WD_PARENT_LSTART" ]]; then
          _wd_plstart="$(ps -o lstart= -p "$_RUN_WD_PARENT_PID" 2>/dev/null || true)"
          [[ -n "$_wd_plstart" && "$_wd_plstart" != "$_RUN_WD_PARENT_LSTART" ]] && _wd_bad=lstart
        fi
      fi
      if [[ -z "$_wd_bad" ]]; then
        _wd_fails=0
      else
        _wd_fails=$(( _wd_fails + 1 ))
        printf 'WARN: parent-liveness poll failed (leg=%s, %s/%s consecutive) (#9686)\n' \
          "$_wd_bad" "$_wd_fails" "$_RUN_WD_FAILS_N" >&2 || true
        if (( _wd_fails >= _RUN_WD_FAILS_N )); then
          # Deciding-poll re-verify (#9686): a run that reached the threshold
          # gets one fresh probe of the parent's identity before the reap —
          # a recovered read resets the counter instead of firing, closing
          # the window between the Nth sample and the kill. Keep the three
          # leg shapes IDENTICAL to the poll verdict above — a leg added to
          # one site only would accumulate to the threshold, then always be
          # erased here, and could never fire.
          _wd_bad=""
          if ! kill -0 "$_RUN_WD_PARENT_PID" 2>/dev/null; then
            _wd_bad=kill0
          else
            _wd_pstat="$(ps -o stat= -p "$_RUN_WD_PARENT_PID" 2>/dev/null || true)"
            if [[ "$_wd_pstat" == Z* ]]; then
              _wd_bad=zombie
            elif [[ -n "$_RUN_WD_PARENT_LSTART" ]]; then
              _wd_plstart="$(ps -o lstart= -p "$_RUN_WD_PARENT_PID" 2>/dev/null || true)"
              [[ -n "$_wd_plstart" && "$_wd_plstart" != "$_RUN_WD_PARENT_LSTART" ]] && _wd_bad=lstart
            fi
          fi
          if [[ -n "$_wd_bad" ]]; then
            break
          fi
          _wd_fails=0
        fi
      fi
      sleep "$_RUN_WD_POLL_S" & _wd_sleep=$!
      wait "$_wd_sleep" 2>/dev/null || true
      _wd_sleep=""
    done
    # Parent is gone (or unverifiably recycled). Simultaneous runner+parent
    # death guard (#9791): if the runner itself already died untrappably
    # (SIGKILL/OOM) and its synchronous parent exited before runner-liveness
    # hit _RUN_WD_FAILS_N, _wd_descendants on the dead runner returns empty
    # and would leave suite children holding the advisory lock. Route dead or
    # zombie runners through _wd_reap_retained_kids without signaling the
    # dead/recycled runner pid.
    if ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null \
        || [[ "$(ps -o stat= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)" == Z* ]]; then
      _wd_reap_retained_kids
      exit 0
    fi
    # Runner identity check before the kill — same pid-reuse discipline as the
    # enumerate watchdog. Re-check kill -0 if lstart read empty to close the
    # microsecond death gap between the guard above and ps (#9791).
    _wd_now="$(ps -o lstart= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"
    if [[ -z "$_wd_now" ]] && ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null; then
      _wd_reap_retained_kids
      exit 0
    fi
    if [[ -z "$_RUN_WD_TOP_LSTART" || -z "$_wd_now" \
        || "$_wd_now" == "$_RUN_WD_TOP_LSTART" ]]; then
      # Snapshot live descendants BEFORE announcing parent-death so a runner
      # that died mid-check does not clobber retained _wd_kids (#9791).
      _wd_live_kids="$(_wd_descendants "$_wd_self" "$_RUN_WD_TOP_PID" || true)"
      if [[ -z "$_wd_live_kids" ]] && { ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null \
          || [[ "$(ps -o stat= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)" == Z* ]]; }; then
        _wd_reap_retained_kids
        exit 0
      fi
      # Announce FIRST: the runner's own EXIT trap disarms this watchdog,
      # so a printf issued after the runner's TERM races our own teardown.
      printf 'ERROR: parent process gone — orphaned test-all run terminating itself and in-flight suite children (#8993)\n' >&2 || true
      # Escalate the CHILDREN to completion BEFORE signaling the runner:
      # TERM → grace → KILL. The runner's EXIT trap disarms this watchdog,
      # so a runner-TERM sent first lets a TERM-resistant suite child (the
      # wedge class the reap exists for) survive holding the inherited lock
      # fd — the disarm would land mid-grace and the -9 leg would never run.
      # _wd_descendants excludes pids whose ancestor chain reaches
      # _wd_self — but defence in depth: strip the watchdog pid itself too,
      # since a self-TERM mid-loop truncates the rest of the reap (#9686).
      _wd_kids="$(printf '%s\n' "$_wd_live_kids" | tr ' \t' '\n' | grep -vxF "$_wd_self" || true)"
      for _wd_kid in $_wd_kids; do
        if ! [[ "$_wd_kid" =~ ^[1-9][0-9]*$ ]] || (( _wd_kid <= 1 )); then
          continue
        fi
        kill -TERM "$_wd_kid" 2>/dev/null || true
      done
      sleep 3 & _wd_sleep=$!
      wait "$_wd_sleep" 2>/dev/null || true
      _wd_sleep=""
      for _wd_kid in $_wd_kids; do
        if ! [[ "$_wd_kid" =~ ^[1-9][0-9]*$ ]] || (( _wd_kid <= 1 )); then
          continue
        fi
        kill -KILL "$_wd_kid" 2>/dev/null || true
      done
      kill -TERM "$_RUN_WD_TOP_PID" 2>/dev/null || true
      sleep 5 & _wd_sleep=$!
      wait "$_wd_sleep" 2>/dev/null || true
      _wd_sleep=""
      kill -KILL "$_RUN_WD_TOP_PID" 2>/dev/null || true
    else
      # The runner pid was recycled between the Nth failure and now: the
      # verdict fired but the pid no longer names the run it would kill.
      # Say so — a silent skip leaves reparented children holding the lock
      # fd with no trace of why nobody reaped them (#9686).
      printf 'WARN: parent-death reap skipped — runner pid %s no longer names this run (identity changed) (#9686)\n' \
        "$_RUN_WD_TOP_PID" >&2 || true
    fi
  ) &
  _RUN_WD_PID=$!
fi

tc_acquire "test-all"

# #8231: read back whether the advisory lock was ACTUALLY taken. tc_acquire
# returns 0 without serializing on SOLEUR_DISABLE_SESSION_STATE, a missing
# session-state.sh, a missing flock(1), and on LOCK_CONTENDED_PROCEEDING —
# going wide with no cross-worktree serialization is the one combination that
# turns a local optimisation into a cross-worktree corruption surface, so the
# scheduler resolves against the measured verdict, not the call's rc.
_pj_lock_held=0
if declare -p _SESSION_LOCK_ACQUIRED >/dev/null 2>&1 \
   && [[ -n "${_SESSION_LOCK_ACQUIRED[test-all]:-}" ]]; then
  _pj_lock_held=1
fi
_pj_resolve_run_mode

# #9117: age-reap stale durable logs now that this run holds the lock. Default
# namespace only; SOLEUR_TEST_ALL_LOG_GC_DAYS (default 14) is the window.
_gc_durable_logs "${SOLEUR_SCRATCH_BASE:-/var/tmp}/soleur-test-all-logs" "${SOLEUR_TEST_ALL_LOG_GC_DAYS:-14}" || true

# --- ARM THE REF-STORE STATE PREDICATE (#7917, AP-025) --------------------------------------
# `scripts/battery-tag-authorship.test.sh` is a STATIC census: it enumerates the ways a
# tag-authoring command can be REACHED. AP-025 says a hazard that is a property of runtime STATE
# wants a self-refusal the artifact CARRIES, because a list of ways to reach a state cannot be
# proven complete — and that guard's header enumerates eight places where it is not. This arms
# the complement: a `reference-transaction` hook that refuses a refs/tags/* CREATE in THIS
# repository for the duration of the run, whatever spelling produced it.
#
# Env-scoped, so there is nothing to install and nothing to tear down: GIT_CONFIG_* is inherited
# by the whole process tree and dies with it. A suite that sets `-c core.hooksPath=…` per command
# still wins (command-line config outranks env), which is how the eleven suites that legitimately
# create tags in mktemp sandboxes stay unaffected — and they are unaffected anyway, because the
# hook compares --git-common-dir against THIS repo and ignores every other ref store.
#
# THE HOOK DIRECTORY HOLDS ONLY THIS HOOK, DELIBERATELY. `core.hooksPath` replaces the hooks
# directory wholesale, so the alternative — pointing it at a directory that also carries copies of
# `scripts/hooks/pre-commit` and `pre-push` — would start running those in EVERY fixture repo the
# battery creates, since the env config reaches fixtures too. A `git init` fixture has no hooks
# today; with a single-hook directory it still effectively has none, because this hook is inert for
# non-tag refs and for every ref store that is not this one. The cost of the narrow directory is
# that the operator's own hooks are displaced for git calls made DURING a gate run — which is a
# non-event, since a suite that commits to the live repository is the thing
# `scripts/lib/repo-write-boundary.sh` exists to catch.
#
# Skipped under --enumerate: no suite runs, and the mode's contract is that it takes no lock and
# changes no state.
if (( _ENUMERATE == 0 )); then
  _bt_common="$(git rev-parse --git-common-dir 2>/dev/null || true)"
  if [[ -n "$_bt_common" ]]; then
    case "$_bt_common" in /*) : ;; *) _bt_common="$PWD/$_bt_common" ;; esac
    _bt_common="$(cd "$_bt_common" 2>/dev/null && pwd -P || true)"
  fi
  # SHARED NAMESPACE, stated rather than engineered around: plugins/soleur/test/lib/git-fixture-env.sh
  # also writes the count-indexed GIT_CONFIG_* namespace (commit.gpgsign), and unconditionally, so
  # every fixture built through that chokepoint clobbers this arming — which is exactly why fixtures
  # stay hermetic under it. Benign at COUNT=1 on both sides; fragile above it. Do not build
  # indirection for this, just do not raise either count without reading the other.
  if [[ -n "$_bt_common" && -x scripts/hooks/battery-ref-guard/reference-transaction ]]; then
    # POINT core.hooksPath AT A RUN-SCOPED COPY, NEVER AT THE TRACKED DIRECTORY.
    #
    # An earlier revision pointed it straight at scripts/hooks/battery-ref-guard, which is a
    # TRACKED source path — and lefthook auto-installs into whatever core.hooksPath names. A full
    # gate run therefore ended with an untracked `pre-commit` sitting in the repository and the
    # write-boundary sentinel firing "[FATAL] A SUITE WROTE TO THE LIVE REPOSITORY", worktree
    # dimension. `scripts/lib/repo-write-boundary.sh` already excludes the contents of .git/hooks
    # "so `lefthook install` does not fire here"; redirecting hooksPath at a tracked path routed
    # around that exclusion and put the install where it DOES fire. Only a full gate run surfaces
    # this: nothing installs hooks during a single suite.
    #
    # A temp copy costs the "nothing to install, nothing to tear down" property the env-scoped
    # design started with. That property was not survivable, and a stray file in /tmp is a strictly
    # better failure than a stray file in the repository.
    _bt_hookdir="$(mktemp -d -t soleur-refguard.XXXXXXXX)" || _bt_hookdir=""
    if [[ -n "$_bt_hookdir" && -d "$_bt_hookdir" ]] \
       && cp scripts/hooks/battery-ref-guard/reference-transaction "$_bt_hookdir/" 2>/dev/null; then
      chmod +x "$_bt_hookdir/reference-transaction" 2>/dev/null || true
      _soleur_refguard_dir="$_bt_hookdir"
      export BATTERY_TAG_LIVE_COMMON_DIR="$_bt_common"
      export GIT_CONFIG_COUNT=1
      export GIT_CONFIG_KEY_0=core.hooksPath
      export GIT_CONFIG_VALUE_0="$_bt_hookdir"
    else
      printf 'WARNING: ref-store state predicate NOT armed (could not stage a run-scoped hook dir) — this run is guarded by the static census alone.\n' >&2
    fi
  else
    # Never silent: "the predicate is armed" and "the predicate could not arm" must not render
    # identically, or a disarmed run reads exactly like a protected one.
    printf 'WARNING: ref-store state predicate NOT armed (common-dir=%s, hook present=%s) — this run is guarded by the static census alone.\n' \
      "${_bt_common:-<unresolved>}" "$([[ -x scripts/hooks/battery-ref-guard/reference-transaction ]] && echo yes || echo no)" >&2
  fi
  unset _bt_common
fi

# AFTER tc_acquire, deliberately. A run that queued behind a sibling can wait up
# to TC_LOCK_TIMEOUT (3600 s) here, so a reading taken before the wait describes a
# machine state up to an hour stale and makes the start/end delta
# meaningless. Sampled at the moment this run actually begins doing work.
_emit_bytes_probe "__run_boundary_start__"

# --- REPO WRITE BOUNDARY (start) ---------------------------------------------------------
#
# This runner is READ-ONLY with respect to the repository it is run from. Nothing it registers
# may commit, check out, stage, or move a ref here. That is a property nobody was measuring,
# and on 2026-08-20 it was violated: a suite silenced its `git worktree add` failures and then
# ran `git add`/`git commit` in an unguarded subshell, so the commands executed in the CALLER
# CWD — the developer's live worktree. Four escapes across three sessions in under two hours;
# fixture commits landed on feature branches AND on local main, one worktree was checked out to
# main, and hours of uncommitted work were destroyed. Every suite reported green throughout.
#
# The site-level fix (a guard in that suite) is necessary and not sufficient: it protects the
# sites it covers, in the file it lives in. This is the BOUNDARY check, and it is deliberately
# characterised by the INVARIANT rather than by any fingerprint of that fixture. Detection by
# commit message, by the fixture's pinned committer date, or by author all key on incidental
# properties of today's escape and fail SILENTLY CLEAN against a future one that differs. "The
# gate wrote to the repo" does not.
#
# Sampled AFTER tc_acquire for the same reason the bytes probe is: a run that queued behind a
# sibling can wait here, and a reading taken before the wait describes a stale tree.
#
# Degrades OPEN. A missing or failing git must not wedge the gate — an unmeasurable boundary is
# reported at the end, never turned into a false RED.
# Skipped under _ENUMERATE: enumerate exits before the boundary epilogue, so
# the sampling subprocess would be dead work the nested affected pre-pass
# pays once per dispatch.
if (( _ENUMERATE == 0 )); then
  if _repo_state_before="$(_repo_state)"; then
    _repo_guard_ok=1
  fi
fi

# Pre-suite bash/python tests — scripts shard.
if want_scripts; then
  # START-FIRST (#12013): these arms are registered first on purpose. In the pooled
  # local gate a suite starts as the registration stream reaches it, so an empty-token
  # suite such as an arm starts as soon as a slot is free. (A `*` drain-barrier suite
  # no longer holds later launches back: it is parked until the drain, #12231.)
  # The arms include the longest suite of the gate (-a), so registered late
  # they ended the run. The three move together: -b and -c are the next-longest
  # suites after -a, so leaving them registered late would let them end the run
  # instead. Applies to a pooled run only (the
  # local --affected gate); serial runs and CI shard legs get the same order but no
  # wall-time change. Pinned by scripts/lib/test-suite-lanes.test.sh section 7;
  # numbers and rationale: ADR-242, decision 29.
  #
  # ROWS-SPLIT (#11562 / lint-orphan #8864 shape): as one ~25-min atomic suite this
  # battery was the test-scripts shard's worst leg, so it registers THREE times —
  # the -a/-b/-c arms that follow carrying complementary --rows ranges over its
  # DECLARED_TOTAL gated sites. Unconditional (no relevance gate,
  # so no skip_suite pairing — the suite is never declined). The boundary lives in
  # the FLAG ARGUMENT, never the label; the union tiling 1..DECLARED_TOTAL is
  # asserted by plugins/soleur/test/scripts-shard-totality.test.sh, and the ranges
  # must pin to distinct legs in the committed manifests. A DECLARED_TOTAL bump in
  # the battery must land in the same commit as a re-split of these ranges.
  # Literal path in argv, never "$f": the totality checker resolves each arm's
  # battery from the run_suite command token and dies on <unresolved>.
  run_suite "tests/hooks/incidents" bash tests/hooks/test_incidents.sh
  run_suite "tests/hooks/emissions" bash tests/hooks/test_hook_emissions.sh
  # Registered explicitly (#8322): tests/hooks/ has no auto-discovery glob, and the
  # `test_<name>.sh` convention is outside lint-orphan-test-suites.sh's `*.test.sh`
  # producer, so an unregistered suite here gates nothing while reading as coverage.
  #
  # `tests/hooks/openhands-guardrails` was registered here until 2026-09-23 (ADR-245):
  # its suite tested the hand-ported `.openhands/` PreToolUse mirror, and both the mirror
  # and the suite are deleted. Keeping the registration would abort the runner on a
  # missing file; dropping it is the deletion, not a narrowing of coverage.
  run_suite "tests/hooks/drop-sentinel-parity" bash tests/hooks/test_drop_sentinel_parity.sh
  run_suite "tests/scripts/lint-rule-ids" python3 -m unittest tests.scripts.test_lint_rule_ids
  run_suite "scripts/lint-rule-ids-live" python3 scripts/lint-rule-ids.py --retired-file scripts/retired-rule-ids.txt --index-file AGENTS.md AGENTS.md AGENTS.rules.md
  # Hard-rule body-weakening gate (#6103, ADR-091): hermetic fixtures + a live
  # calibration (base HEAD → zero findings on the committed corpus). The real
  # merge-blocking gate is the `rule-body-lint` member step of ci.yml's `guards-ruleset` umbrella with
  # --base <merge-base>; this live line is the calibration + orphan-suite guard.
  run_suite "tests/scripts/lint-rule-bodies" python3 -m unittest tests.scripts.test_lint_rule_bodies
  run_suite "scripts/lint-rule-bodies-live" python3 scripts/lint-rule-bodies.py --check --base HEAD
  # AGENTS B_ALWAYS rule-budget gate — CI-wired in #4599 (was lefthook pre-commit only).
  run_suite "scripts/lint-agents-rule-budget-live" python3 scripts/lint-agents-rule-budget.py AGENTS.md AGENTS.rules.md
  run_suite "scripts/lint-agents-rule-budget-unit" bash scripts/lint-agents-rule-budget.test.sh
  # The sync guard was lefthook-only, so a --no-verify commit bypassed it and
  # the byte-budget constant drifted across five artifacts unnoticed (#6461).
  # -live asserts the tree is in sync; -unit asserts the guard can still fail.
  run_suite "scripts/lint-agents-compound-sync-live" bash scripts/lint-agents-compound-sync.sh
  run_suite "scripts/lint-agents-compound-sync-unit" bash scripts/lint-agents-compound-sync.test.sh
  # Enforcement-tag parity — CI-wired in #7172 (was lefthook pre-commit only,
  # so main drifted to 13 unresolved tags with every local run green). -live
  # asserts the shipped corpus resolves AND that a non-zero number of tags was
  # actually scanned; -unit asserts the linter can still fail.
  run_suite "scripts/lint-agents-enforcement-tags-live" python3 scripts/lint-agents-enforcement-tags.py AGENTS.md AGENTS.rules.md
  run_suite "scripts/lint-agents-enforcement-tags-unit" bash scripts/lint-agents-enforcement-tags.test.sh
  # #8030 / PR #8175: rules migrated out of AGENTS.rules.md are invisible to every check that
  # reads that file. The live run checks each registry row's placement and body hash; the unit
  # suite is the mutation matrix. Registered explicitly — scripts/*.test.sh is not auto-globbed.
  run_suite "scripts/lint-migrated-rule-ids-live" bash scripts/lint-migrated-rule-ids.sh
  run_suite "scripts/lint-migrated-rule-ids-unit" bash scripts/lint-migrated-rule-ids.test.sh
  run_suite "scripts/lint-infra-no-human-steps" bash scripts/lint-infra-no-human-steps.test.sh
  # Image CVE scan (W3, epic #9601): hermetic suite (stub Grype/curl, file:// /health); scripts/*.test.sh is
  # not in SUITE_GLOBS, so it is registered explicitly.
  run_suite "scripts/image-cve-scan" bash scripts/image-cve-scan.test.sh
  # Slice 2a (#9826): triage (hermetic, stub query script), public-claim guard (state test over public
  # surfaces); scripts/*.test.sh is not in SUITE_GLOBS, so each is registered explicitly.
  run_suite "scripts/image-cve-db-pin" bash scripts/image-cve-db-pin.test.sh
  run_suite "scripts/image-cve-verdict" bash scripts/image-cve-verdict.test.sh
  run_suite "scripts/image-cve-verdict-consumers" bash scripts/image-cve-verdict-consumers.test.sh
  run_suite "scripts/image-cve-triage" bash scripts/image-cve-triage.test.sh
  run_suite "scripts/image-cve-public-claim-guard" bash scripts/image-cve-public-claim-guard.test.sh
  # ADR-343 §2 C5 whole-surface PQC public-claim & C1 merge-base anti-self-certification guard (#13779).
  run_suite "scripts/pqc-public-claim-guard" bash scripts/pqc-public-claim-guard.test.sh
  # Egress audit rollup retention/freshness probe (#9545, ADR-288): hermetic (curl PATH shim, stub gateway
  # query); scripts/*.test.sh is not in SUITE_GLOBS, so it is registered explicitly.
  run_suite "scripts/egress-audit-retention-check" bash scripts/egress-audit-retention-check.test.sh
  # Doppler's API caps a doppler_* `description` at 255; the provider schema and `terraform plan`
  # do not, so a 273-char doppler_project.infra_privileged reddened every push apply after the
  # credential-tiering merge. -live asserts the real tree; -unit is the mutation matrix.
  run_suite "scripts/lint-doppler-description-length-live" python3 scripts/lint-doppler-description-length.py
  run_suite "scripts/lint-doppler-description-length-unit" bash scripts/lint-doppler-description-length.test.sh
  # markdownlint's guard (#7927). Registered EXPLICITLY for the reason spelled out
  # just below: `scripts/*.test.sh` is not in SUITE_GLOBS, so nothing discovers it.
  #
  # UNIT ONLY, exactly ONE line. The repo-wide sweep runs in its own CI job, not here:
  # a `-live` line would put a 1,345-file lint inside every shard of the required
  # `test` context, and the orphan linter treats a suite carrying BOTH a run_suite
  # line and a workflow `run:` step as double coverage.
  # scripts/markdown-lint.test.sh is DELIBERATELY NOT REGISTERED HERE, and the reason is
  # structural rather than preferential. It drives the real pinned binary through a
  # hermetic sandbox that symlinks node_modules; these legs install no node deps, so on
  # CI it would abort on a RED sandbox control. Guarding the registration behind
  # `if [[ -x node_modules/.bin/markdownlint ]]` looks like the fix and is not: this
  # file's registrations are parsed STATICALLY to derive the shard-totality reference, so
  # a conditional one is counted in the reference (385) and assigned to no leg (384) --
  # scripts-shard-totality-mutations calls that "runs nowhere while the required 'test'
  # check reports green", which is precisely the defect class it exists to catch, and it
  # caught this. A registration here must be unconditional or absent.
  #
  # It runs in the `markdown-lint` member of the `quality-guards` umbrella in .github/workflows/pr-quality-guards.yml, which
  # does `npm ci --ignore-scripts` first. That is a runner lint-orphan-test-suites
  # recognises, and row W1e of the suite itself asserts the workflow still carries the
  # step, so deleting it reddens the suite rather than silently ending its coverage.
  # Locally: npm ci --ignore-scripts && bash scripts/markdown-lint.test.sh
  # Supabase Management API deprecation + host-pin assembly guard, and the
  # retained-log helper. Registered EXPLICITLY because neither directory is in
  # SUITE_GLOBS: `--print-suite-globs` lists `scripts/lib/*.test.sh` but not
  # `scripts/*.test.sh`, and `tests/scripts/` is absent entirely (its files are
  # also named `test-*.sh`, which a `*.test.sh` glob cannot match either way).
  # An unregistered suite there runs in zero runners and reads as passing (#7718).
  #
  # UNIT ONLY, AND THAT IS DELIBERATE. There is no `-live` line here, unlike the
  # sibling linters above. This shard runs inside the required `test` context, so
  # a `-live` run_suite would make the guard merge-blocking — which is exactly the
  # promotion this PR declined to make (see the guard header, ADR-197 and #7716).
  # Worth recording for whoever does promote it: this single line IS a promotion
  # path, and it bypasses the #6049 auto-fabrication trap that makes the
  # required-checks.txt route four coupled steps, because it adds no new
  # content-scoped gate NAME. The live run is advisory in `lint-bot-statuses`.
  run_suite "scripts/lint-supabase-deprecated-endpoints-unit" bash tests/scripts/test-lint-supabase-deprecated-endpoints.sh
  run_suite "tests/scripts/supabase-logs-query" bash tests/scripts/test-supabase-logs-query.sh

  run_suite "scripts/lint-credential-path-literals" bash scripts/lint-credential-path-literals.test.sh
  # #7136: a `run:` step reading a variable declared only on ANOTHER step. Part B of this
  # suite EXECUTES the shipped release-failure email body under both deploy branches — the
  # alert path that had never once delivered, because `set -u` killed it before the curl.
  run_suite "scripts/lint-workflow-step-env-refs" bash scripts/lint-workflow-step-env-refs.test.sh
  run_suite "scripts/lint-workflow-step-env-refs-live" python3 scripts/lint-workflow-step-env-refs.py
  # #10331 PR3a, ADR-290. Same both-halves shape: the unit suite proves the shrink-only RULE (and
  # pins ruff.toml, the scope tuple and the floors); the live run proves the TREE equals its
  # baseline. The eslint-test-dirs live arm runs as a vitest file in `test-webplat` (it needs
  # apps/web-platform/node_modules, which this shard does not have). The live ruff run installs a
  # hash-pinned ruff on first use; under CI an unobtainable ruff is exit 2, never a skip.
  run_suite "tests/scripts/lint-ratchet" python3 -m unittest tests.scripts.test_lint_ratchet
  run_suite "scripts/lint-ratchet-ruff-live" python3 plugins/soleur/scripts/lint-ratchet.py ruff --check
  # ADR-170. Both halves are required: the unit suite proves the RULE is right (its fixtures are
  # the executable spec), the live scan proves the TREE is clean. Either alone is satisfiable by
  # a detector that has stopped detecting -- a broken linter and a clean repo emit identical
  # output, which is why the unit suite carries a verify-the-verifier case that re-introduces
  # the real defect into a tree copy.
  run_suite "scripts/lint-workflow-errexit-capture" bash scripts/lint-workflow-errexit-capture.test.sh
  run_suite "scripts/lint-workflow-errexit-capture-live" python3 scripts/lint-workflow-errexit-capture.py
  # #9612. Same both-halves shape as the pair above: `gh --jq` takes ONE jq expression and does not
  # forward jq CLI flags (--arg/--argjson/--argfile/--slurpfile/--rawfile), so `gh ... --arg` lands in
  # GH argv where it fails or silently misbehaves. The unit suite proves the rule on fixtures (and
  # carries the live-tree clean scan + planted-defect verify-the-verifier); the live scan proves the
  # tree.
  run_suite "scripts/lint-gh-argv-arg" bash scripts/lint-gh-argv-arg.test.sh
  run_suite "scripts/lint-gh-argv-arg-live" python3 scripts/lint-gh-argv-arg.py
  # #9659. Same both-halves shape: a bare/silent `VAR=$(gh issue|pr list|search)` dedupe
  # capture under `set -euo pipefail` aborts the step mid-alarm with no breadcrumb — the
  # class #9612 normalized kept re-growing past its enumeration. The unit suite proves the
  # classifier's buckets on fixtures (and carries the planted-defect verify-the-verifier);
  # the live scan proves every census site is wrapped, ||-handled, or `# dedupe:`-marked.
  run_suite "scripts/lint-gh-dedupe-shape" bash scripts/lint-gh-dedupe-shape.test.sh
  run_suite "scripts/lint-gh-dedupe-shape-live" python3 scripts/lint-gh-dedupe-shape.py
  # #7695 review: actionlint flags unparseable run: bodies, but lint-workflows.sh treats its rc=1 as
  # accepted (census tracked in #7042), so the class was green in CI. This one exits non-zero.
  run_suite "scripts/lint-workflow-run-body-syntax" python3 scripts/lint-workflow-run-body-syntax.py
  # ADR-191 (#7084). Same both-halves shape as the pair above, and for the same reason: after
  # this change the passing state of Guard 1 is "zero bun.lock found", which is byte-identical
  # to the output of a guard whose search is broken. The unit suites carry the anti-vacuity
  # floors and the must-PASS rows; the live scans prove the tree.
  #
  # Two guards rather than one: each one's floor has to be obviously matched to its own
  # enumeration (Guard 1 anchors on package-lock.json directories, Guard 2 on workflow files
  # AND matched install steps), and a single script hosting both would fail that name test for
  # half its job.
  run_suite "scripts/lint-dual-lockfile" bash scripts/lint-dual-lockfile.test.sh
  run_suite "scripts/lint-dual-lockfile-live" bash scripts/lint-dual-lockfile.sh
  run_suite "scripts/lint-workflow-install-sites" bash scripts/lint-workflow-install-sites.test.sh
  run_suite "scripts/lint-workflow-install-sites-live" bash scripts/lint-workflow-install-sites.sh
  # The wrapper the plan's `discoverability_test.command` contracts on. Registered
  # separately from the two guards it calls because what it can get wrong is its own:
  # reporting success while a guard beneath it reddened. preflight Check 10 matches on its
  # marker, so an unconditional marker would report a healthy invariant against any tree.
  run_suite "scripts/verify-lockfile-guards" bash scripts/verify-lockfile-guards.test.sh
  # The drain itself (#7084). Asserted from the committed lockfiles rather than from the
  # Dependabot API: this is deterministic, available at merge time, and needs no token the
  # workflow does not have. The alert COUNT is a lagging mirror of this same fact.
  run_suite "scripts/assert-dependabot-drain-live" python3 scripts/assert-dependabot-drain.py
  # ...and the guard's own guard (#1327). The live run above proves the tree is clean; it
  # cannot prove the assertion still has teeth. Both anti-vacuity floors there count ROWS,
  # so every CVE threshold in the table could be set to "0.0.0" and the live run still
  # exited 0. This suite mutates a sandbox copy and requires each mutation to RED with the
  # message that names its cause.
  run_suite "scripts/assert-dependabot-drain-unit" bash scripts/assert-dependabot-drain.test.sh
  # SIBLING gate (#7332): the same "captured a status nobody decided about" class, but in shell
  # SCRIPTS under `set -e` rather than Actions `run:` blocks. Separate anchor, separate
  # calibration -- the naive "a command-substitution assignment is a finding" rule found only
  # 2 of 17 sites for workflows and is the CORRECT rule here, which is why widening the sibling
  # would have meant each gate covering the other's blind spot badly.
  #
  # The live run carries a BASELINE of 203 unique finding keys (S1/S2 plus the S3/S4
  # sites the #8784 extension grandfathered). The gate blocks NEW occurrences only;
  # the baseline may shrink and must never grow. Burn-down is tracked in the learning
  # that ships with this gate. Registering it baseline-free would have meant either
  # a permanently red suite or a silently narrowed rule.
  # #8392 twin registration: the fixture suite pins the DETECTOR, the -live row runs
  # it over the repo. Registering only one makes a lint decoration.
  run_suite "scripts/lint-anthropic-content-position" bash scripts/lint-anthropic-content-position.test.sh
  run_suite "scripts/lint-anthropic-content-position-live" python3 scripts/lint-anthropic-content-position.py
  # lint-shell-capture-exit classes: S1 unprotected capture, S2 double-emit || echo
  # guard, S3 dead status read (`cmd` then `rc=$?` under set -e -- #8784),
  # S4 status-leaking `test && action` function tail.
  run_suite "scripts/lint-shell-capture-exit" bash scripts/lint-shell-capture-exit.test.sh
  run_suite "scripts/lint-shell-capture-exit-live" python3 scripts/lint-shell-capture-exit.py \
    --baseline scripts/lint-shell-capture-exit.baseline.txt
  # #7471, amended #7493: the published distribution manifest in jikig-ai/soleur-marketplace
  # is the only artifact in the delivery path no CI check here can reach DIRECTLY. Its SOURCE
  # is now reachable (Terraform owns the content; marketplace-manifest-guard validates it
  # pre-merge, and that repo now carries a PR-required ruleset), so the "no CI, no review, no
  # CODEOWNERS" framing this comment used to carry no longer holds.
  # scheduled-marketplace-drift.yml remains the only check on what is actually SERVED;
  # this suite is that guard's guard. Registered explicitly because
  # scripts/*.test.sh is NOT auto-globbed here — an unregistered gate never runs.
  run_suite "scripts/marketplace-drift-check" bash scripts/marketplace-drift-check.test.sh
  # #8160: the devin-docs-drift watcher's anchors fire on third-party doc text, so
  # a polarity inversion or a dead regex is invisible until the day the watch was
  # built for. This suite extracts the check step verbatim and drives both
  # directions — affirmative cloud claims MUST fire, negations MUST NOT.
  run_suite "scripts/devin-docs-drift-check" bash scripts/devin-docs-drift-check.test.sh
  # #7489: the legacy `soleur@soleur` marketplace entry carries client-side
  # `autoUpdate: true`, which cannot be revoked remotely — so the tracker's
  # closing condition is a claim about MACHINES, and the probe is how that claim
  # is made checkable rather than asserted. Guard 2's battery; registered
  # explicitly for the same reason as the suite above.
  run_suite "scripts/plugin-legacy-resolver-probe" bash scripts/plugin-legacy-resolver-probe.test.sh
  # #7490: the manifest suite above asserts the published POINTER is well-formed.
  # This one guards the assertion that following it actually DELIVERS the plugin --
  # complete, byte-correct at the delivered commit, and current. #7471 shipped 64
  # skill directories where 96 were expected with every metadata field reading
  # correct, which is the defect a manifest check structurally cannot see.
  run_suite "scripts/plugin-delivery-canary" bash scripts/plugin-delivery-canary.test.sh
  # Meta-guard over the two suites above: both end in an anti-vacuity floor, and
  # both originally enforced that floor by calling `fail` — the function whose
  # failure the floor exists to survive. This pins the fix by mutation (stub
  # `fail`, assert the floor still exits non-zero) rather than by inspection.
  # Registered explicitly: it lives under scripts/, which is not auto-globbed.
  run_suite "scripts/guard-vacuity-floor" bash scripts/guard-vacuity-floor.test.sh
  # #13469 / ADR-340: read-only GitHub org/repo snapshot, fail-closed diff, and Art. 32 org-hardening gate.
  run_suite "scripts/gh-org-transfer-snapshot" bash scripts/gh-org-transfer-snapshot.test.sh
  # Guard 4 (#7493): validates the manifest SOURCE that Terraform publishes, as opposed to the
  # sibling above which validates the PUBLISHED artifact. Neither subsumes the other — once the
  # drift workflow dispatches a reconcile, a bad SOURCE is republished daily while a
  # published-vs-source byte-diff reports in-sync, so the merge boundary is the only place that
  # loop can be broken.
  run_suite "scripts/marketplace-manifest-validate" bash scripts/marketplace-manifest-validate.test.sh
  # Guard 1 (#7493): the marketplace ruleset probe, driven against recorded ruleset-detail
  # fixtures. Its live mutations (flip enforcement, add a 4th bypass actor) cannot be performed
  # in CI, so fixtures are the only honest way to prove the probe reddens.
  run_suite "scripts/verify-marketplace-ruleset" bash scripts/verify-marketplace-ruleset.test.sh
  # #13445: the pull_request_target Actions event policies — the workflow<->canonical static guard
  # and the canonical<->live --check/--apply script, driven against a strict stubbed gh.
  run_suite "scripts/actions-event-policy" bash scripts/actions-event-policy.test.sh
  # #13457: the CLA pull_request_target startup_failure check run by the infra/github drift leg
  # (replaced the live --check probe), driven against an exact-argv fake gh, plus the
  # WATCHED-subset-of-canonical pin that fails the #13480 trigger migration until it updates this check.
  run_suite "scripts/cla-startup-failure-check" bash scripts/cla-startup-failure-check.test.sh
  # ADR-140: Layer A encryption-posture detector (the mechanical resolver behind
  # the "encryption at rest + in transit" design-time gate). TS-1..8,15..17 +
  # the MB-1..MB-12 mutation battery (fixture-isolated, not suite-pass-count).
  run_suite "scripts/lint-encryption-posture" bash scripts/lint-encryption-posture.test.sh
  # The DPA Schedule 4 TOM-4 RLS-posture gate (CLO ruling 2026-09-15, #8197).
  # Schedule 4 becomes Annex II to the Module 2/3 SCCs on execution, so every
  # table name and predicate in it is a contractual representation. The -live
  # line runs the 22 assertions over the real migration corpus so a schema
  # change that falsifies the instrument reds CI; the .test.sh line is the
  # MB-0..MB-12 mutation battery proving each assertion can actually fail.
  run_suite "scripts/check-tom4-rls-posture" bash scripts/check-tom4-rls-posture.test.sh
  run_suite "scripts/check-tom4-rls-posture-live" bash scripts/check-tom4-rls-posture.sh
  # Guard Contract completeness gate (plan/SKILL.md §2.12, deepen-plan §4.11).
  # TS-1..TS-10 fixtures + the MB-1..MB-4 mutation battery. The -live line runs
  # the sweep over the real plans/ tree so a non-compliant Guard Contract landing
  # in a plan reds CI, not just the fixtures.
  run_suite "scripts/lint-guard-contract" bash scripts/lint-guard-contract.test.sh
  run_suite "scripts/lint-guard-contract-live" python3 scripts/lint-guard-contract.py

  # #8764 — step-boundary error-identity census over server/inngest/functions/*.ts
  run_suite "scripts/lint-inngest-step-boundary-unit" bash scripts/lint-inngest-step-boundary.test.sh
  run_suite "scripts/lint-inngest-step-boundary-live" python3 scripts/lint-inngest-step-boundary.py
  # Window-derived closure assertions must DECLARE their assembly (per helper).
  # Enforces a declaration, not semantic completeness — no static checker can
  # prove a regex window equals its assembly. TS-1..TS-11 + MB-1..MB-2.
  run_suite "scripts/lint-window-closure-assertion" bash scripts/lint-window-closure-assertion.test.sh
  run_suite "scripts/lint-window-closure-assertion-live" python3 scripts/lint-window-closure-assertion.py \
    --allowlist scripts/lint-window-closure-assertion.allowlist.txt
  # rename-guard: allowlist->allowlist renames (the archive-kb shape) are exempt;
  # outside->allowlist still fails. TS-1..TS-6 + MB-1..MB-2.
  run_suite "scripts/rename-guard" bash scripts/rename-guard.test.sh
  # allowlist-diff: the .gitleaks.toml pathspec read must fail closed (exit 2) on a git failure (D7 remainder, #12494).
  run_suite "scripts/allowlist-diff" bash scripts/allowlist-diff.test.sh
  run_suite "scripts/extract-api-spend" bash scripts/extract-api-spend.test.sh
  run_suite "scripts/domain-model-drift" bash scripts/domain-model-drift.test.sh
  # #6602: exit-code harness for the expenses verify_by expiry gate. Registered
  # explicitly — this runner enumerates by hand and scripts/*.test.sh is NOT in
  # the auto-glob below, so an unregistered suite is an ORPHAN that never gates
  # (the #5417 class). The gate authorizes a fail-loud financial-accuracy alarm,
  # so its arms returning the right exit codes is load-bearing coverage.
  run_suite "scripts/expenses-verify-by-check" bash scripts/expenses-verify-by-check.test.sh
  run_suite "scripts/sentry-issue" bash scripts/sentry-issue.test.sh
  run_suite "scripts/sentry-issue-discover" bash scripts/sentry-issue-discover.test.sh
  run_suite "scripts/content-publisher" bash scripts/test-content-publisher.sh
  # Registered by #6734. scripts/*.test.sh is NOT covered by any glob here (only
  # scripts/lib/*.test.sh is), so each one must be named explicitly. The first four below
  # had silently never run in any CI job; scripts/lint-orphan-test-suites.sh now fails
  # when a scripts/*.test.sh is missing from this list.
  # NOTE: "scripts/content-publisher" above is the LEGACY test-content-publisher.sh suite;
  # the residue harness below is a different file (content-publisher.test.sh). Both run.
  run_suite "scripts/content-publisher-residue" bash scripts/content-publisher.test.sh
  run_suite "scripts/skill-freshness-aggregate" bash scripts/skill-freshness-aggregate.test.sh
  run_suite "scripts/compound-promote" bash scripts/compound-promote.test.sh
  run_suite "scripts/lint-trap-tempfile-ownership" bash scripts/lint-trap-tempfile-ownership.test.sh
  run_suite "scripts/lint-shell-trace-credential-refusal" bash scripts/lint-shell-trace-credential-refusal.test.sh
  run_suite "scripts/betterstack-ingest-parity" bash scripts/betterstack-ingest-parity.test.sh
  # The SUITE above proves the lint behaves; this runs the lint over the repo
  # so a NEW violating script reds the REQUIRED `test` context. The ci.yml step
  # is the same check in an advisory job -- a credential guard a PR can merge
  # past red is theatre, and promoting that whole job is a pre-existing
  # follow-up noted in ci.yml rather than a path to fork here.
  run_suite "scripts/lint-shell-trace-credential-refusal-repo" python3 scripts/lint-shell-trace-credential-refusal.py
  # The Cloudflare token-drift detector's Access-service-token arm. Registered explicitly
  # for the same reason as its neighbours — scripts/*.test.sh is NOT auto-globbed — and
  # the omission would be especially apt here: the defect this suite pins is a detector
  # that reported a clean bill of health for a family it never enumerated, and an
  # unregistered suite is the same failure one level up.
  run_suite "scripts/check-cloudflare-token-drift" bash scripts/check-cloudflare-token-drift.test.sh
  # #13587: the names-only absence check of the deploy-channel names in soleur/prd_terraform (stub doppler; Guard 2).
  # Registered explicitly (scripts/*.test.sh is NOT auto-globbed).
  run_suite "scripts/check-deploy-channel-absent-prd-terraform" bash scripts/check-deploy-channel-absent-prd-terraform.test.sh
  # #12666: the post-merge required-check bypass detector (merge-queue / direct-push
  # escape that merged past a red required `test` check). Registered explicitly —
  # scripts/*.test.sh is NOT auto-globbed (the #5417 orphan class), so this line is
  # the suite's only registration. The detector script itself is
  # scripts/merge-bypass-audit.sh; its scheduled workflow is
  # .github/workflows/merge-bypass-audit.yml.
  run_suite "scripts/merge-bypass-audit" bash scripts/merge-bypass-audit.test.sh
  # #9377: the web-host escrow-split contract (Guard 3 census: every web-class path selects
  # prd_workspaces_luks_web, web-1 keeps prd_workspaces_luks) plus its live-mode stub-doppler rows.
  # Registered explicitly: scripts/*.test.sh is NOT auto-globbed (the #5417 orphan class). The
  # generated suite-shard-legs.tsv / suite-durations.tsv are regenerated, never hand-merged; the
  # one hand edit sanctioned for an existing measured row is a one-row re-seat to its CI
  # merge_group median that the drift gate accepts (the test-scripts sharding runbook, #12780).
  run_suite "scripts/check-web-host-escrow-config" bash scripts/check-web-host-escrow-config.test.sh
  # #9377: the fail-closed escrow preflight every web-host birth route runs (env token wins, one named fallback
  # read, empty token fails before the checker, no token bytes in output, xtrace refused). Registered explicitly
  # for the same reason as its neighbour; the workflow census of the routes that must run it is a bun suite under
  # plugins/soleur/test/ (web-host-escrow-preflight-census.test.ts), picked up by that directory's run.
  run_suite "scripts/web-host-escrow-preflight" bash scripts/web-host-escrow-preflight.test.sh
  # #6789: arms for the contention instrumentation + advisory queue that this
  # runner itself now uses. Registered explicitly — scripts/*.test.sh is NOT in
  # the auto-glob below, so an unregistered suite is an ORPHAN that gates
  # nothing (the #5417 class). lint-orphan-test-suites.sh enforces this line.
  # #9340 / ADR-262 (2026-11-12 addendum): --pr-gated — the verdict is a property
  # of the closed TEST_CONTENTION_PATHS edge set; counted [skip] on the else arm.
  if _diff_touches --pr-gated "${TEST_CONTENTION_PATHS[@]}"; then
    run_suite "scripts/test-contention" bash scripts/test-contention.test.sh
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite "scripts/test-contention" "relevance" \
      "bash scripts/test-contention.test.sh"
  fi
  # #9763: the fast-tier budget ratchet — pins always-on committed weight to
  # <=10s per suite and <=300s total so the local tier cannot silently regrow.
  run_suite "scripts/test-all-fast-tier-budget" bash scripts/test-all-fast-tier-budget.test.sh
  # #11662: the corpus-wide committed-weight budget — every committed weight
  # <=600s or exempted in scripts/suite-weight-exemptions.tsv; unmeasured
  # registrations red. Registered explicitly: scripts/*.test.sh is NOT
  # auto-globbed (the #5417 orphan class).
  run_suite "scripts/test-all-corpus-weight-budget" bash scripts/test-all-corpus-weight-budget.test.sh
  # #11662: the always-on ledger — two-directional keys-parity against
  # scripts/always-on-justifications.tsv plus the non-live membership ceiling
  # (NON_LIVE_CAP), distinct from f1's pin-vs-list band.
  run_suite "scripts/always-on-ledger" bash scripts/always-on-ledger.test.sh
  # #9814: the local weight-drift detector — warns when a suite's local actual
  # exceeds its committed weight by >2x AND >10s (advisory lines, never a gate).
  run_suite "scripts/test-all-weight-drift" bash scripts/test-all-weight-drift.test.sh
  # Guard 1 for the #7869 runtime ceiling. Registered here rather than left to a
  # glob: nothing auto-discovers this directory, so an unregistered suite is
  # silently never gated — locally or in CI.
  run_suite "scripts/test-all-runtime-ceiling" bash scripts/test-all-runtime-ceiling.test.sh
  # #6789: arms for the tmpfs scratch reaper. It DELETES files, so every gate
  # (age/size/ownership/liveness/protected-path) is asserted in both directions.
  run_suite "scripts/tmpfs-guard" bash scripts/tmpfs-guard.test.sh
  # #7004: the tmp backlog purge + shared classifier. It MOVES operator files,
  # so every ladder rung (marker/schema/git/empty/prefix/protected/liveness)
  # is asserted in both directions under a sentinel base.
  run_suite "tests/scripts/tmp-purge" bash tests/scripts/test-tmp-purge.sh
  # #7004: the session allocator + Reaper 3 + quarantine drain. begin() exports
  # TMPDIR and holds an fd — every conjunct (dead/live owner, marker validity,
  # fail-closed bases/procfs, tmpfs-vs-disk disposal) is asserted both ways.
  run_suite "tests/scripts/scratch-session" bash tests/scripts/test-scratch-session.sh
  # #9677: the opt-in Docker builder-cache prune, the effective-space report (df delta + snapper
  # note) and the cleanup-merged wrapper that places both after the cleanup lock is released.
  # docker/findmnt/df/snapper are PATH shims; the argv the SUT sends is asserted.
  run_suite "tests/scripts/cleanup-merged-space" bash tests/scripts/test-cleanup-merged-space.sh
  # Agent sandbox allocator (soleur-sandbox.sh new|rm): disk-only base, owner marker,
  # refusals on unmarked/foreign paths are asserted in both directions.
  run_suite "tests/scripts/soleur-sandbox" bash tests/scripts/test-soleur-sandbox.sh
  # Direct-run residue canary: each measured leaker leaves 0 entries in a private TMPDIR
  # after rc 0 and SIGTERM; SIGKILL leaves a classifiable dead-owner root.
  run_suite "tests/scripts/scratch-residue" bash tests/scripts/test-scratch-residue.sh
  # #7537: the orphaned-PROCESS reaper. It SIGNALS processes, so every gate
  # (own-uid, unlinked cwd, unlinked fd/255, self-exclusion, mount/pid
  # namespace, age floor) is asserted in both directions here. Registered
  # explicitly for the same reason as its neighbours: scripts/*.test.sh is NOT
  # in the auto-glob below, so an unregistered suite is an ORPHAN that gates
  # nothing (the #5417 class). lint-orphan-test-suites.sh enforces this line.
  run_suite "scripts/orphan-process-reaper" bash scripts/orphan-process-reaper.test.sh
  # The mutation battery for the same detector. Both lines are needed for the
  # reason the legal-corpus pair below states: the behavioural suite proves the
  # detector can detect a planted orphan, and the battery is the only thing that
  # proves each of its GUARDS can be driven red. The preceding PR in this area
  # shipped nine guards that could not fail; measured here at ~90s for 36 rows.
  #
  # NOT registered as a live `report` run: that would be a second /proc walk per
  # launch, and a suite whose verdict depended on what else happened to be
  # running is cq-ac-must-not-depend-on-concurrent-sessions reproduced inside
  # the gate.
  # RELEVANCE-GATED (ADR-262, #9340), ~135 s: declines on pull_request runs when
  # the diff misses its declared edge set — the already-declared
  # AFFECTED_SCRIPTS_ORPHAN_PROCESS_REAPER_MUTATIONS_PATHS is consumed, never
  # duplicated by a second array.
  if _diff_touches --pr-gated "${AFFECTED_SCRIPTS_ORPHAN_PROCESS_REAPER_MUTATIONS_PATHS[@]}"; then
    run_suite "scripts/orphan-process-reaper-mutations" bash scripts/orphan-process-reaper-mutation.test.sh
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite "scripts/orphan-process-reaper-mutations" "relevance" \
      "bash scripts/orphan-process-reaper-mutation.test.sh"
  fi
  # The Incident-PIR hypothetical-paragraph strip's mutation battery (#7801). The
  # strip is a STATEFUL, ORDERED awk program, so a fixture suite alone cannot tell a
  # load-bearing rule from a decorative one — seven of its ten original fixtures pass on `main`.
  # Registered explicitly for the same reason as its neighbours: scripts/*.test.sh is
  # NOT auto-globbed, so an unregistered suite silently never gates.
  run_suite "scripts/ship-incident-pir-gate-mutations" bash scripts/ship-incident-pir-gate-mutation.test.sh
  # The two knowledge-base merge-driver batteries (#7935) are NOT registered here,
  # and that is the fix rather than an omission. They are named
  # `*-mutation.test.sh`, which is the convention every registered bash battery in
  # this repo already uses, so `SUITE_GLOBS`' `plugins/soleur/test/*.test.sh` entry
  # picks them up and `scripts/lint-orphan-test-suites.sh` (which walks `*.test.sh`)
  # can see them. An earlier revision named them `*.mutation.sh` and hand-registered
  # them with a comment explaining that nothing could auto-discover that spelling --
  # restating the hazard instead of deriving it away, and adding two more members to
  # the class #7942 tracks. Renaming closed it. Measured 17s + 6s.
  # The fstab ceiling applier. Every case drives a FIXTURE fstab through the
  # RAISE_TMPFS_FSTAB seam — the real /etc/fstab is never read or written, because a
  # test that touched it could leave the machine unbootable. Registered explicitly for
  # the same reason as its neighbours: scripts/*.test.sh is NOT auto-globbed, so an
  # unregistered suite is an ORPHAN that gates nothing.
  run_suite "scripts/raise-tmp-tmpfs-ceiling" bash scripts/raise-tmp-tmpfs-ceiling.test.sh
  # ADR-151 / #7012: arms for the rules-loader discoverability probe. The
  # NEGATIVE arms carry the weight — a probe that prints OK unconditionally is
  # indistinguishable from a working one. T6 additionally pins that preflight
  # Check 10 can still EXECUTE the plan's command, so a later "simplify it back
  # to a pipeline" edit fails here instead of silently un-verifying the probe.
  # Registered explicitly: scripts/*.test.sh is NOT auto-globbed by this runner.
  run_suite "scripts/rules-loader-stamp-probe" bash scripts/rules-loader-stamp-probe.test.sh
  run_suite "scripts/lint-orphan-test-suites" bash scripts/lint-orphan-test-suites.sh
  # Guard 1 (#7402). The LIVE line above points the linter at this working tree; the pair
  # below is its mutation battery, which builds a synthetic git repo and proves each of the
  # sixteen mutation rows reddens. Both are needed for the same reason the legal-corpus pair
  # below states: the unit suite proves the guard can detect a planted defect, the live line
  # is the only thing that ever points it at the real repo.
  #
  # The battery registers TWICE (#8864): as one ~10-minute atomic suite it was the
  # test-scripts shard's worst leg, so the `-a`/`-b` halves carry complementary `--rows`
  # ranges over its DECLARED_TOTAL mutation rows and the shard manifest places them on
  # different legs. The boundary lives in the FLAG ARGUMENT, never in the label — and the
  # union of the ranges tiling 1..DECLARED_TOTAL is asserted by
  # plugins/soleur/test/scripts-shard-totality.test.sh. A DECLARED_TOTAL bump in the battery
  # must land in the same commit as a re-split of these ranges.
  #
  # NOT added to the linter's own REQUIRED_RUNNERS list: that array holds RUNNERS (files that
  # dispatch other suites), and a `.test.sh` is not one. The `scripts/*.test.sh` walk — now the
  # whole-repo walk — is what keeps THIS line honest.
  #
  # PR-GATED (ADR-262). ONE `if` over both halves — they are the two row ranges of one battery and
  # share LINT_ORPHAN_BATTERY_PATHS — so the linter's derived gate count (one per call site) stays
  # equal to its RELEVANCE_ARRAYS rows. Two separate `if`s over one array would red that floor.
  # COUPLING: the --rows ranges below appear TWICE each (the run_suite line and the skip_suite re-run text);
  # a DECLARED_TOTAL bump in the battery needs all four edited together, and the shard-totality suites
  # pin both halves (plugins/soleur/test/scripts-shard-totality*.sh). The same bump must also re-pin the
  # VERBATIM anchors in plugins/soleur/test/scripts-shard-totality-mutations.sh — nine rows mutate these
  # exact run_suite lines and the battery's DECLARED_TOTAL line, and an edit here without that re-pin
  # leaves every one of them ANCHOR MISSING (measured on #7718: 9/42 rows red).
  if _diff_touches --pr-gated "${LINT_ORPHAN_BATTERY_PATHS[@]}"; then
    run_suite "scripts/lint-orphan-test-suites-mutations-a" bash scripts/lint-orphan-test-suites.test.sh --rows 1-18
    run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40
  else
    _relevance_declined=$((_relevance_declined + 2))
    skip_suite "scripts/lint-orphan-test-suites-mutations-a" "relevance" \
      "bash scripts/lint-orphan-test-suites.test.sh --rows 1-18"
    skip_suite "scripts/lint-orphan-test-suites-mutations-b" "relevance" \
      "bash scripts/lint-orphan-test-suites.test.sh --rows 19-40"
  fi
  # #9855 env-gate dormancy sentinel. The LIVE line points the census at this
  # working tree; the battery builds synthetic fixture repos and proves each
  # mutation row reddens — same live+unit pairing as the orphan lint above.
  # Registered unconditionally: seconds on a scratch tree, and the sentinel is
  # the durability half of the scheduled-integration-suites leg, so a PR that
  # adds a gated suite must meet it on every run, not only on diff-touch.
  run_suite "scripts/lint-integration-env-gates-live" bash scripts/lint-integration-env-gates.sh
  run_suite "scripts/lint-integration-env-gates-battery" bash scripts/lint-integration-env-gates.test.sh
  # #10399 feature-map coverage sentinel. The LIVE line checks the committed
  # tree (route coverage/staleness/completeness/contradiction); the battery
  # drives each Guard-Contract row on synthetic fixture repos. Same
  # live+battery pairing as the env-gates sentinel above — registered
  # unconditionally, seconds on a scratch tree.
  run_suite "scripts/lint-feature-map-coverage-live" bash scripts/lint-feature-map-coverage.sh
  run_suite "scripts/lint-feature-map-coverage-battery" bash scripts/lint-feature-map-coverage.test.sh
  # #7387 legal-corpus write-time gates. Each gate registers its unit suite AND a LIVE run
  # against the working tree: the unit suite proves the gate detects a planted defect in a
  # sandbox, the live line is the only thing that ever points it at the real corpus. The unit
  # lines are auto-enforced by lint-orphan-test-suites.sh; the live lines are enforced via its
  # REQUIRED_RUNNERS.
  #
  # check-tc-document-sha.sh is deliberately NOT registered here, and an earlier revision of
  # this block that did register it was wrong twice over. (a) It risks reintroducing #5780 if
  # a runner omits the step-scoped GITHUB_BASE_REF / MERGE_GROUP_BASE_SHA env (as `test-scripts`
  # historically did before #13779 wired `MERGE_GROUP_BASE_SHA` into `test-scripts` for
  # `scripts/pqc-public-claim-guard`), while `tc-document-sha-guard` already runs unconditionally
  # inside `guards-ruleset`. (b) Its stated
  # rationale -- catching a normaliser weakening that "silently re-bases every drift
  # measurement" -- was measured false: weakening collapse() leaves that script green, because
  # it only detects ASYMMETRIC damage between the two normalisers. The engine pin in
  # scripts/lib/legal-normalise.test.sh is the detector for that, and it is fixture-anchored so
  # it cannot red on a legal edit.
  run_suite "scripts/lint-legal-scope-block-placement-unit" bash scripts/lint-legal-scope-block-placement.test.sh
  run_suite "scripts/lint-art30-reverification-unit" bash scripts/lint-art30-reverification.test.sh
  run_suite "scripts/lint-legal-scope-block-placement-live" bash scripts/lint-legal-scope-block-placement.sh
  run_suite "scripts/lint-legal-mirror-drift-baseline-unit" bash scripts/lint-legal-mirror-drift-baseline.test.sh
  run_suite "scripts/lint-legal-mirror-drift-baseline-live" bash scripts/lint-legal-mirror-drift-baseline.sh
  run_suite "scripts/tenant-dpa-register-guard-unit" bash scripts/tenant-dpa-register-guard.test.sh
  run_suite "scripts/tenant-dpa-register-guard-live" bash scripts/tenant-dpa-register-guard.sh count-signed
  run_suite "scripts/customer-dpa-register-guard-unit" bash scripts/customer-dpa-register-guard.test.sh
  run_suite "scripts/customer-dpa-register-guard-live" bash scripts/customer-dpa-register-guard.sh assert-parity
  run_suite "scripts/lint-legal-registers-unit" bash scripts/lint-legal-registers.test.sh
  # DELIBERATELY LIVE-ONLY (#7786). probe-legal-corpus-truth.sh has no `*.test.sh`
  # sibling, so lint-orphan-test-suites.sh does not require one; the unit arm with a
  # mutation matrix is owned by the follow-up filed at #7892. Registered here
  # rather than deferred because until now the probe was referenced ONLY by its own
  # docstring and its wrapper's exec -- it guarded nothing. It is what stops the
  # corrected off-host-log and journald-retention claims silently returning after
  # merge, which no other gate in this file can see: the mirror, SHA and parity gates
  # all assert AGREEMENT between a document and its mirror, and a claim that is
  # consistently wrong on both sides passes every one of them.
  run_suite "scripts/probe-legal-corpus-truth-live" bash scripts/probe-legal-corpus-truth.sh
  # BLOCKING as of 2026-09-07 (#7787, PR #7881). Promoted from advisory after one merge cycle;
  # the comment it replaced said "PROMOTION: delete the --advisory flag on the next line", which
  # would have become a false instruction the moment the flag was gone.
  #
  # EVIDENCE FOR THE PROMOTION, measured rather than assumed:
  #   - zero `::warning::lint-legal-registers` across the last 8 `main` CI runs, read from the
  #     run logs, not inferred from their conclusions;
  #   - `bash scripts/lint-legal-registers.sh` exits 0 on the promoting tree, 7/7 assertions
  #     [reading forward: 11/11 as of #7909, which added block (f). The 7 is the measurement
  #     this promotion decision rested on and stays as written];
  #   - two substantive legal amendments (#7803, #7838) landed inside the advisory window with no
  #     finding, so the register-scoped token predicate needed neither widening nor narrowing
  #     before promotion -- which was a precondition, not a nice-to-have.
  #
  # THE ASYMMETRY IS DELIBERATELY RETAINED AND MUST NOT BE "SIMPLIFIED AWAY". Under --advisory a
  # FINDING was a warning, but an "I cannot decide" (rc=2) stayed a hard failure. Promotion
  # removes the first half only. The `--advisory` parse arm, its --help string and the three
  # rc=2 assertions in lint-legal-registers.test.sh all stay: they pin that asymmetry, which is
  # what keeps a broken corpus distinguishable from a clean one.
  #
  # WHAT PROMOTION CHANGES ABOUT BLAST RADIUS -- stated because "the flag only affects this
  # invocation" is true of argv passthrough and false of the gate's reach. This suite sits in the
  # `scripts` shard, which the required `test` context depends on for EVERY PR, and it scans a
  # fixed 5-file array (4 at promotion; #7909 added the CCLA register) plus the whole
  # audits/ tree -- never the diff. After promotion, drift on
  # main reds every open PR and the merge queue, not only PRs touching the registers.
  run_suite "scripts/lint-legal-registers-live" bash scripts/lint-legal-registers.sh
  run_suite "scripts/lint-subprocessors-parity-unit" bash scripts/lint-subprocessors-parity.test.sh
  run_suite "scripts/lint-subprocessors-parity-live" python3 scripts/lint-subprocessors-parity.py
  # WIRED HERE, NOT IN .github/ (#7717). check-pa-22.sh was written to guard the PA-22 register
  # entry and then ran in ZERO runners -- one of the five documented instances in
  # 2026-07-16-a-gate-that-proves-it-cannot-fail-open-shipped-its-own-proof-unwired.md. Wiring it
  # without driving it red would reproduce that learning rather than discharge it, so it was
  # mutation-tested at #7717, including by moving the TOMs row OUT of the PA-22 block: its
  # assertion (iv) uses an awk range whose terminator does not match the heading that actually
  # follows PA-22, so the range spans past Vendor Mapping and Cross-Cutting TOMs and a naive
  # inject-and-confirm passes. Art. 30 PA-31 §(g) and the 2026-07-31 DPIA memo cited
  # `git grep check-pa-22 .github/` as evidence it was unwired; that command still returns zero
  # and would have stayed literally true while its claim became false, so both were re-anchored
  # on a grep over THIS file.
  run_suite "scripts/check-pa-22-unit" bash scripts/check-pa-22.test.sh
  run_suite "scripts/check-pa-22-live" bash scripts/check-pa-22.sh
  # DECIDABILITY, not emptiness. `assert-empty` encoded a BUSINESS fact ("Jikigai has zero
  # tenants") as a passing test, so onboarding tenant #1 -- the day the guard finally matters --
  # would red the whole suite, and the under-pressure fix is to delete this line. `count-signed`
  # exits 0 on any readable register and 2 on one it cannot parse, which is the code property.
  run_suite "scripts/cron-artifact-age" bash scripts/cron-artifact-age.test.sh
  run_suite "scripts/watch-live-verify-pass" bash scripts/watch-live-verify-pass.test.sh
  run_suite "scripts/watch-registration-narrowing-9564" bash scripts/watch-registration-narrowing-9564.test.sh
  run_suite "scripts/review-reminder-liveness" bash scripts/review-reminder-liveness.test.sh
  run_suite "scripts/zot-restart-loop-alarm" bash scripts/zot-restart-loop-alarm.test.sh
  # Guard 2 (#7500): the sink-side credential scrub before PUBLIC publication. Registered
  # explicitly because `scripts/*.test.sh` is NOT in SUITE_GLOBS -- an unregistered suite here
  # never gates, silently and greenly.
  run_suite "scripts/zot-restart-loop-alarm-scrub" bash scripts/zot-restart-loop-alarm-scrub.test.sh
  run_suite "scripts/followthrough-exec-bit" bash scripts/followthrough-exec-bit.test.sh
  # #6757: enforce the ${VAR:?}/${VAR?} ban in follow-through probes. Two explicit run_suite
  # lines because scripts/*.test.sh is NOT auto-globbed here — an unregistered suite is an
  # ORPHAN that gates nothing (#5417/#6734 class; lint-orphan-test-suites.sh FAILs on it).
  # -live runs the guard over the REAL tree (the actual gate); the .test.sh is the mutation
  # proof (both RED directions) that the guard can catch the banned form.
  run_suite "scripts/followthrough-varq-ban-live" bash scripts/lint-followthrough-varq-ban.sh
  run_suite "scripts/followthrough-varq-ban" bash scripts/lint-followthrough-varq-ban.test.sh
  # #8875: the emitter-selection census — every tracked betterstack-query.sh reader must
  # select rows by SYSLOG_IDENTIFIER (or a sourced emitter def) or carry a reasoned allowlist
  # entry. Same two-line shape as varq-ban: -live runs the guard over the real tree, the
  # .test.sh is the mutation battery over fixture git trees.
  run_suite "scripts/betterstack-emitter-read-live" bash scripts/lint-betterstack-emitter-read.sh
  run_suite "scripts/betterstack-emitter-read" bash scripts/lint-betterstack-emitter-read.test.sh
  # #10390 (WS1): filing/dedupe/resolve harness for the Better Stack incident mirror — the
  # watched-channel half of the Oct-22 email-only alert gap. Registered EXPLICITLY
  # (scripts/*.test.sh is not in SUITE_GLOBS). Its exit code is the only gate proving the
  # mirror's dedupe keys on the incident-id body marker, never title (the #10918 class).
  run_suite "scripts/betterstack-incident-mirror" bash scripts/betterstack-incident-mirror.test.sh
  # The differential oracle over every executable reader of the directive (#7490). Four copies
  # of the fence predicate cannot share code (two are prose an agent pastes; one is a hook that
  # must not `source` a repo file), so they are held in agreement by a walker instead.
  run_suite "scripts/followthrough-predicate-parity" bash scripts/followthrough-predicate-parity.test.sh
  # #7506: the callback-URL closure guard EXECUTES its shipped workflow step body under
  # `bash -e` (the shell Actions uses for a `run:` block with no `shell:` key). Registered
  # explicitly for the same reason as the two lines above — scripts/*.test.sh is not globbed,
  # and this suite existing-but-unregistered would gate exactly nothing, which is the failure
  # mode the guard it protects had in production.
  run_suite "scripts/follow-through-closure-guard" bash scripts/follow-through-closure-guard.test.sh
  # Was an ORPHAN until #6698 — the suite existed and passed locally but was
  # registered in no runner, so it gated nothing (exactly the class the comment
  # above warns about). It covers the sweeper's path-traversal/symlink rejection
  # AND the closed-set reopen path.
  run_suite "scripts/sweep-followthroughs" bash scripts/sweep-followthroughs.test.sh
  # #15094/#15095: exit-code harnesses for the two LinkedIn follow-through detection probes
  # (0 = defect absent -> sweeper closes the tracker, 5 = defect present, 3 = cannot establish;
  # never 1, never a vacuous 0). Registered explicitly (scripts/followthroughs/*.test.sh is not
  # in SUITE_GLOBS) — their exit codes gate whether the sweeper auto-closes #15094/#15095, so a
  # vacuous PASS regression must redden CI here. The probes detect only; linkedin-community.sh
  # is deliberately untouched in this PR.
  run_suite "scripts/linkedin-escape-little-text-15094" bash scripts/followthroughs/linkedin-escape-little-text-15094.test.sh
  run_suite "scripts/linkedin-silent-2xx-fetch-filter-15095" bash scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.test.sh
  # #6462: exit-code harness for the zot soak's decision arms. Registered explicitly because
  # this runner enumerates suites by hand — an unregistered .test.sh is an ORPHAN that never
  # gates (the #5417 class). The soak authorizes an irreversible PAT revoke, so its arms
  # returning the right codes is not optional coverage.
  run_suite "scripts/zot-soak-6122-arms" bash scripts/followthroughs/zot-soak-6122.test.sh
  # #12738: exit-code harness for the inngest write-token revisit probe (notify-only; exits 2, 3 or
  # 5, never 0 or 1). Registered explicitly (orphan-suite class above).
  run_suite "scripts/inngest-write-token-revisit-12738" bash scripts/followthroughs/inngest-write-token-revisit-12738.test.sh
  # #13779 / #14965: Keyward v2 hybrid Ed25519+ML-DSA-65 2027-06-30 deadline probe (notify-only; always exits 5).
  run_suite "scripts/followthroughs/keyward-mldsa-trigger-14965" bash scripts/followthroughs/keyward-mldsa-trigger-14965.test.sh
  # #13198: exit-code and wording harness for the legacy Cloudflare account's final-charge reminder (notify-only;
  # exits 5, 78 under xtrace, never 0 or 1). Registered explicitly (orphan-suite class above).
  run_suite "scripts/legacy-cf-final-charge-13198" bash scripts/followthroughs/legacy-cf-final-charge-13198.test.sh
  # #14320: exit-code harness for the single-hop required-check probe (0/1/2/3, 78 under xtrace; a violation
  # outranks a read failure; DEADLINE_DAYS=14). Registered explicitly (orphan-suite class above).
  run_suite "scripts/required-check-single-hop-14320" bash scripts/followthroughs/required-check-single-hop-14320.test.sh
  # #13505: exit-code and wording harness for the CF_API_TOKEN_R2_SOLEUR expiry warning (notify-only; exits 5,
  # 78 under xtrace, never 0 or 1, no stderr). Registered explicitly (orphan-suite class above).
  run_suite "scripts/r2-soleur-token-expiry-13505" bash scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh
  # #12911: exit-code harness for the Sentry uptime billing re-read (its exit 0 closes #12911, so every failed
  # read must stay non-zero). Registered explicitly (orphan-suite class above).
  run_suite "scripts/sentry-uptime-billing-12911" bash scripts/followthroughs/sentry-uptime-billing-12911.test.sh
  # #13587: exit-code harness for the deploy-channel first-run log probe (0/2/3/5, 78 under xtrace; a fetch failure
  # is 3, never 5; location-only output, no stderr). Registered explicitly (orphan-suite class above).
  run_suite "scripts/deploy-channel-first-run-log-13587" bash scripts/followthroughs/deploy-channel-first-run-log-13587.test.sh
  # #14596: exit-code harness for the quiet-period probe of the WebSocket approval decide path (0/2/3, 78 under xtrace,
  # never 1). Its exit 0 lets that path be removed, so a false QUIET is the costly error. Registered explicitly
  # (orphan-suite class above).
  run_suite "scripts/approval-decide-ws-quiet-14596" bash scripts/followthroughs/approval-decide-ws-quiet-14596.test.sh
  # #14436, #14995: exit-code harness for the probe that closes its tracker once both injector monitors are routed to an alert and the
  # findings monitor's newest check-in is green (0/2/3/5, 78 under xtrace). A false PASS leaves a finding paging nobody. Registered explicitly (orphan-suite class above).
  run_suite "scripts/injector-watch-routing-14436" bash scripts/followthroughs/injector-watch-routing-14436.test.sh
  # #13706: exit-code harness for the live-verify runner-pin probe (0 on a pinned RESULT: PASS, else 2; never 1;
  # a strict gh stub refuses any argv the probe is not specified to send). Registered explicitly (orphan-suite class above).
  run_suite "scripts/live-verify-runner-pin-13706" bash scripts/followthroughs/live-verify-runner-pin-13706.test.sh
  # #12008: exit-code harness for the host kernel cadence probe (notify-only; exits 2, 3 or 5, never 0 or 1).
  # Registered explicitly (orphan-suite class above); an unknown row read as within-cadence would turn the
  # tracker's all-clear into a false assurance about host patching.
  run_suite "scripts/host-kernel-cadence-12008" bash scripts/followthroughs/host-kernel-cadence-12008.test.sh
  # #12008: declared-design check of the non-web firewalls (no inbound rule, every mapped server bound). Registered
  # explicitly (orphan-suite class above); it reads Terraform text only, so it never gates a host.
  run_suite "scripts/host-tcp-exposure" bash scripts/host-tcp-exposure.test.sh
  # #6616: exit-code harness for the host_name-mislabel follow-through's decision tree (identity,
  # liveness, TRANSIENT-not-PASS). Registered explicitly (orphan-suite class above) — its exit code
  # gates whether the sweeper auto-closes #6616, so a vacuous PASS regression must redden CI.
  run_suite "scripts/hostname-mislabel-web1-6616" bash scripts/followthroughs/hostname-mislabel-web1-6616.test.sh
  # #6475 (D-6): exit-code harness for the ci-deploy Sentry-POST-failure soak probe. Registered
  # explicitly (orphan-suite class above) — its exit code gates whether the sweeper auto-closes
  # #6475, and the probe's whole purpose is to be the fail-loud alarm, so a vacuous PASS (or a
  # false FAIL that pages a green codebase) must redden CI here.
  run_suite "scripts/ci-deploy-sentry-post-fail-6475" bash scripts/followthroughs/ci-deploy-sentry-post-fail-6475.test.sh
  # #12983: exit-code harness for the GA LB pool soak. Registered EXPLICITLY (scripts/followthroughs/*.test.sh
  # is not in SUITE_GLOBS). Pins that the probe makes no call on another Cloudflare account, or for a window that
  # opens before Load Balancing was bought or before the pool existed.
  run_suite "scripts/ga-lb-pool-soak-6027" bash scripts/followthroughs/ga-lb-pool-soak-6027.test.sh
  # #8651: exit-code harness for the web fresh-boot zot close probe. Registered EXPLICITLY
  # (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Its exit code decides whether the
  # sweeper closes issue 8651 as completed — the observed-evidence condition zot-soak-6122.sh's
  # WEB_BLOCKER arm requires — so every sweeper exit code is driven by a fixture.
  run_suite "scripts/web-fresh-boot-zot-8651" bash scripts/followthroughs/web-fresh-boot-zot-8651.test.sh
  run_suite "scripts/inngest-luks-field-8525" bash scripts/followthroughs/inngest-luks-field-8525.test.sh
  # #10585: exit-code harness for the standing first-deploy watchdog probe. Registered EXPLICITLY
  # (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Its exit code is the ONLY signal on
  # the standing tracker's boot→first-deploy obligation — a vacuous PASS, a reachable 0 (would
  # close the standing tracker), or a reachable 1 must redden CI.
  run_suite "scripts/web-first-deploy-10585" bash scripts/followthroughs/web-first-deploy-10585.test.sh
  # #11704: exit-code harness for the git-data replication-signal read (zero markers while sessions are live).
  # Registered EXPLICITLY (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Its exit code is the only
  # signal on the soak's replication evidence, so a vacuous MARKERS_PRESENT must redden CI.
  run_suite "scripts/git-data-replication-signal-11704" bash scripts/followthroughs/git-data-replication-signal.test.sh
  # #12787: verdict matrix and mutants for the Inngest CLI live-version probe. Notify-only: a reachable exit 0 would
  # close the live-flip tracker. Registered EXPLICITLY (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS).
  run_suite "scripts/followthroughs/inngest-cli-version-12787" bash scripts/followthroughs/inngest-cli-version-12787.test.sh
  # #10390 (WS3): exit-code harness for the generic post-deploy alert-channel soak — zero new
  # Better Stack incidents AND zero new ci/ issues in [deploy_ts, +Nh], TRANSIENT on read failure.
  # Registered EXPLICITLY (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Its exit code
  # decides whether a soak tracker closes, so a vacuous PASS must redden CI.
  run_suite "scripts/followthroughs/post-deploy-incident-soak" bash scripts/followthroughs/post-deploy-incident-soak.test.sh
  # Exit-code harness for the Discord blog-webhook fallback verification probe (closes #11532's
  # companion tracker). Registered EXPLICITLY (scripts/followthroughs/*.test.sh is not in
  # SUITE_GLOBS). Its exit code decides whether the sweeper closes the tracker, so a vacuous
  # PASS — before the first post-secret publish lands, or on an unmeasured Sentry read — must
  # redden CI.
  run_suite "scripts/followthroughs/discord-blog-webhook-fallback" bash scripts/followthroughs/discord-blog-webhook-fallback.test.sh
  # #10548: exit-code harness for the SDK Bash smoke promotion soak (5 greens over 3 days with full coverage). Registered EXPLICITLY
  # (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). A vacuous PASS (replay_only coverage, a held counter under an infra
  # error, 4 greens) would close the promotion tracker on a smoke that proved nothing, so it must redden CI.
  run_suite "scripts/followthroughs/sdk-bash-smoke-verdict-10548" bash scripts/followthroughs/sdk-bash-smoke-verdict-10548.test.sh
  # #11211: exit-code + row-class harness for the dispatch-recovery sweeper re-evaluation probe. Registered EXPLICITLY
  # (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). The probe is notify-only (never 0/1) and runs with a broad
  # Supabase token, so a stray exit 0/1, a body echo or a non-literal query must redden CI.
  run_suite "scripts/followthroughs/dispatch-recovery-sweeper-11211" bash scripts/followthroughs/dispatch-recovery-sweeper-11211.test.sh
  # #11265: exit-code + row-class harness for the LUKS keeper dark-probe (the dead-man conversion trigger). Registered
  # EXPLICITLY (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Notify-only (never 0/1): a quoting row counted
  # as a measurement, an indeterminate row counted as health, or a stray exit 0/1 must redden CI.
  run_suite "scripts/followthroughs/inngest-luks-keeper-dark-11265" bash scripts/followthroughs/inngest-luks-keeper-dark-11265.test.sh
  # #11602: exit-code harness for the host_metrics-trim measured-close probe (the issue's own GROUP BY
  # tags.collector acceptance read). Registered EXPLICITLY (scripts/followthroughs/*.test.sh is not in
  # SUITE_GLOBS). Its exit code decides whether the sweeper closes #11602, so a vacuous PASS — a
  # superset, a partial set, a zero-count collector, or a truncated read counted as the trim — must
  # redden CI.
  run_suite "scripts/followthroughs/inngest-hostmetrics-trim-11602" bash scripts/followthroughs/inngest-hostmetrics-trim-11602.test.sh
  # #7596: exit-code harness for the boot-trace-allowlist measured-close probe (generation floor +
  # _BOOT_ID anchor + the BOOT_STAGE second PASS arm + leg-attributed TRANSIENT reasons). Registered
  # EXPLICITLY (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Its exit code decides whether
  # the sweeper closes #7596, so a pre-floor or stale-generation row counted as delivered must
  # redden CI.
  run_suite "scripts/followthroughs/inngest-bs-token-restage-7596" bash scripts/followthroughs/inngest-bs-token-restage-7596.test.sh
  # #10552: exit-code + row-class harness for the compound-promote derived-diff probe. Registered EXPLICITLY
  # (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Its exit code decides whether the sweeper closes #10552,
  # so a PASS on a refusal that is not proof (or on a quiet week) must redden CI.
  run_suite "scripts/compound-promote-draft-edit-10552" bash scripts/followthroughs/compound-promote-draft-edit-10552.test.sh
  # #10119: exit-code + branch harness for the registry htpasswd-stdin delivery probe. Registered explicitly
  # (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Its exit code decides whether the sweeper closes
  # #10119 after the unattended registry host replace, so a vacuous PASS (old-host rows, forged tails, quoted
  # markers) must redden CI.
  run_suite "scripts/registry-htpasswd-stdin-10119" bash scripts/followthroughs/registry-htpasswd-stdin-10119.test.sh
  # #9826 (W3, epic #9601): exit-code harness for the image-CVE-scan dark-launch window probe. Registered
  # explicitly — scripts/followthroughs/*.test.sh is not in SUITE_GLOBS. A vacuous PASS would close the
  # tracker on an unmeasured window.
  run_suite "scripts/image-cve-scan-window-9826" bash scripts/followthroughs/image-cve-scan-window-9826.test.sh
  # #9776 (epic #9601): exit-code harness for the hosted must-ask lane soak probe (CPO4-R5 revert and tune
  # thresholds). Registered explicitly: scripts/followthroughs/*.test.sh is not in SUITE_GLOBS. A vacuous PASS
  # would let the soak window read clean on an unmeasured stream.
  run_suite "scripts/hosted-destroy-ask-window-9776" bash scripts/followthroughs/hosted-destroy-ask-window-9776.test.sh
  # #7432 (Item I of #9217): exit-code harness for the JOBS-pin soak probe. Registered explicitly:
  # scripts/followthroughs/*.test.sh is not in SUITE_GLOBS. A vacuous PASS would close #7432, and through it #7376.
  run_suite "scripts/jobs1-stopgap-7432" bash scripts/followthroughs/jobs1-stopgap-7432.test.sh
  # #9237: exit-code harness for the watchdog-arm soak probe. Registered
  # explicitly (orphan-suite class above). The probe is notify-only (never 0/1);
  # its arms drive whether the sweeper reports NOT YET / CANNOT ESTABLISH /
  # ACTION REQUIRED correctly — a vacuous or mis-routed verdict would either
  # stall the arm silently or cry wolf daily.
  run_suite "scripts/watchdog-arm-soak-9237" bash scripts/followthroughs/watchdog-arm-soak-9237.test.sh
  # #9686: exit-code harness for the watchdog-debounce post-merge soak probe. Registered
  # explicitly (orphan-suite class — scripts/followthroughs/*.test.sh is not in
  # SUITE_GLOBS). The probe is notify-only (never 0/1); its arms drive whether the
  # sweeper reports NOT YET / CANNOT ESTABLISH / ACTION REQUIRED correctly — a
  # vacuous PASS would close the soak tracker on an unmeasured window.
  run_suite "scripts/watchdog-debounce-soak-9686" bash scripts/followthroughs/watchdog-debounce-soak-9686.test.sh
  # #11362: exit-code harness for the arc-synthesis publish-window probe. Registered
  # EXPLICITLY (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). The probe is
  # notify-only (never 0/1); its arms drive whether the sweeper reports NOT YET /
  # CANNOT ESTABLISH / ACTION REQUIRED correctly — a vacuous or mis-routed verdict
  # would either sleep through the Nov 19–26 social window or cry wolf daily on the
  # tracker. The plan's 5-row mutation matrix is driven here, not manually.
  run_suite "scripts/followthroughs/parked-green-synthesis-11362" bash scripts/followthroughs/parked-green-synthesis-11362.test.sh
  # #8036 1c: exit-code harness for the host-side-GHCR-retirement follow-through. Registered
  # EXPLICITLY — `scripts/followthroughs/*.test.sh` is not in SUITE_GLOBS, so a new probe's
  # harness gates nothing until this line exists (the orphan-suite class). Its exit code decides
  # #8036's closure. Load-bearing arms: the grade is a CONJUNCTION, never the pure absence the
  # operator's criterion literally stated (a host that never deploys emits no relogin_failed
  # either); the `swept=` token is the version discriminator rather than `deploy_ghcr_auth=none`,
  # which a freshly provisioned PRE-1c host also reads; `na` fails closed; and a row from a
  # non-ci-deploy producer quoting this very tracker's body is field-isolated out.
  run_suite "scripts/ghcr-read-retired-8036" bash scripts/followthroughs/ghcr-read-retired-8036.test.sh
  # #8097: exit-code harness for the SEND_FAILED-alert readback follow-through. Registered
  # explicitly (orphan-suite class above). Its exit code is the closure of #8097 (0 closes; 3 =
  # instrument did not answer / web-1 dark; 5 = a named cause for a human; 1 is NEVER emitted
  # because to the sweeper 1 reopens a human-closed issue). Load-bearing arms: the alert check
  # runs FIRST and a paused alert never touches the warehouse; the positive control is web-1
  # SCOPED (an inngest-only source is channel_dark, never row_absent); incident matching is
  # anchored on the row's own dt; raw incident objects are projected before they reach stdout.
  run_suite "scripts/send-failed-alert-probe-8097" bash scripts/followthroughs/send-failed-alert-probe-8097.test.sh
  # #12180: verdict harness for the egress-gw probe-silence soak follow-through. Registered explicitly
  # (orphan-suite class above). Its exit code is the closure of the tracker (0 closes; 2 not yet; 3 =
  # an unanswered read; 5 = a named cause; 1 is NEVER emitted). Load-bearing arms: the 4 h window
  # boundary on non-collinear fixtures, a truncated incident list is unknown never pass, exact-name
  # incident matching, the canary-still-declared exit 5, and no response body or credential in output.
  run_suite "scripts/egress-gw-probe-silent-12180" bash scripts/followthroughs/egress-gw-probe-silent-12180.test.sh
  # #8076: fixture harness for the run-report-exit first-contact follow-through. Registered
  # explicitly (orphan-suite class above). Its load-bearing arm is ROW SHAPE: the live Better
  # Stack row nests the pino payload under `.message` of the decoded `raw`, and the probe's
  # first draft read the top level, so AC18b could never FAIL (#8074 review). Every fixture is
  # the live shape; the control and the graded absence go through ONE decoder.
  run_suite "scripts/run-report-exit-first-contact-8076" bash scripts/followthroughs/run-report-exit-first-contact-8076.test.sh
  # #6297: exit-code harness for the Anthropic admin-key follow-through. Registered explicitly
  # (orphan-suite class above). Its load-bearing arm is CONTAMINATION: GitHub webhook payloads
  # ship into the same Better Stack source from the same app container, so a substring-matching
  # probe could PASS on an echo of the PR/issue body that merely QUOTES the marker and auto-close
  # #6297 while the key is still unminted. The suite mutation-proves that guard, so a regression
  # to structural matching must redden CI rather than silently false-close a tracker.
  run_suite "scripts/anthropic-admin-key-6297" bash scripts/followthroughs/anthropic-admin-key-6297.test.sh
  # #8281: exit-code harness for the compound-promote outcome soak. Registered explicitly
  # (orphan-suite class above). Same CONTAMINATION arm as 6297 one entry up: the probe's first
  # revision `grep -c`'d the marker name over undecoded rows, so an echo of the PR's own body
  # would have auto-closed #8281 with the weekly path dark. The suite also pins the DARKNESS
  # arm (no SOLEUR_CLAUDE_COST control ⇒ FAIL, never a clean zero), the trigger==cron
  # requirement (a manual fire cannot close it), and the rc-3 forwarding — whose first revision
  # `exit 3`'d inside a `$(...)` and so exited a subshell; the suite's case 7 caught it.
  run_suite "scripts/compound-promote-outcome-8281" bash scripts/followthroughs/compound-promote-outcome-8281.test.sh
  # #8611: exit-code harness for the 72h streaming rollback trigger (double-billed paid Claude
  # calls). Each FAIL arm is driven by one field; the dark-channel arm (0 markers ⇒ FAIL) pins
  # "could not measure" apart from a clean zero.
  run_suite "scripts/anthropic-double-bill-8611" bash scripts/followthroughs/anthropic-double-bill-8611.test.sh
  # #9905: first-real-runs probe for the S4 credential conversions. The false-FAIL regression arm
  # (marker text echoed inside a step's run: source) and the per-step exercised proof are driven
  # through a stub gh that exits 64 on any request it does not expect.
  run_suite "scripts/bearer-curl-s4-first-runs-9905" bash scripts/followthroughs/bearer-curl-s4-first-runs-9905.test.sh
  # #13122: actor-gate verification probe for the post-fix weekly machinery drain. Registered
  # explicitly (orphan-suite class above). Its load-bearing arm is evidence shape: the Drain
  # step is continue-on-error, so run/job conclusions are meaningless; the suite drives exact
  # per-step logs through a strict gh stub and pins the emitted-vs-echoed actor-refusal line.
  run_suite "scripts/machinery-drain-actor-gate-13122" bash scripts/followthroughs/machinery-drain-actor-gate-13122.test.sh
  # #12878: retirement probe for the throwaway inngest cutover-flip canary. Registered explicitly (orphan-suite class
  # above). Its load-bearing arm is "an absence read from an empty or moved file is not an absence".
  run_suite "scripts/inngest-flip-canary-retired-12878" bash scripts/followthroughs/inngest-flip-canary-retired-12878.test.sh
  # #9995: the mu1 in-leg mint canary. Guard-1 matrix rows drive the real script against a
  # PATH-shim curl that records calls (argv NUL-delimited + the credential library's stdin
  # config) and answers from env — a 401/000/garbage-PEM arm must exit 1 with zero or named
  # requests, never print GITHUB_APP_MINT, and the JWT must ride the stdin config (ADR-280).
  run_suite "scripts/probe-github-app-mint" bash scripts/probe-github-app-mint.test.sh
  # #9995: the dev_scheduled credential-shape audit. Guard-2 matrix rows drive the real
  # script against a stub doppler (census + per-name gets) — a CR-corrupted token, an
  # empty/unreadable/wrongly-shaped census, and a mid-list FAIL must all be named and
  # nonzero; an unclassified name reports UNCLASSIFIED, never ok.
  run_suite "scripts/audit-dev-scheduled-shapes" bash scripts/audit-dev-scheduled-shapes.test.sh
  # #8151 AC-PM1: exit-code harness for the event-ship-merge merge-base verdict probe.
  # Registered explicitly (orphan-suite class above). Same CONTAMINATION arm as #6297/#8281:
  # every live Better Stack hit for the probe's marker strings has been a `"caller":"api"`
  # webhook receipt quoting an issue/PR body, so the probe decodes `.raw | .message` and drops
  # receipt-shaped rows before counting — an echo must never close the AC-PM1 tracker or fire
  # the defect alarm. The suite also pins FAIL-precedence over PASS, fault-to-TRANSIENT on each
  # of the three queries, and the missing-creds arm (TRANSIENT, never a spurious FAIL page).
  run_suite "scripts/ship-merge-mergebase-verdict-8151" bash scripts/followthroughs/ship-merge-mergebase-verdict-8151.test.sh
  # #8736: exit-code harness for the deploy-script-tests leg-duration soak probe (the
  # sharded structure's "under 10 min, measured over >=5 consecutive green runs" AC).
  # Registered explicitly (orphan-suite class above). Its exit code is the closure of
  # #8736 (0 closes; 1 = a qualifying leg breached the 600 s bound; 2 = NOT YET —
  # under-sampled, unclocked, or every run non-qualifying; 3 = gh failed). A run
  # qualifies ONLY when all six jobs (4 legs + fixed + done) are present, green, and
  # measured — a skipped leg is unmeasurable and fail-closed, never a green leg.
  run_suite "scripts/deploy-script-tests-legs-8736" bash scripts/followthroughs/deploy-script-tests-legs-8736.test.sh
  # #13796: post-merge AC11 soak probe for the luks-monitor-install split (p90 < 180 s per half, no kill).
  run_suite "scripts/luks-monitor-split-soak-13796" bash scripts/followthroughs/luks-monitor-split-soak-13796.test.sh
  # #9232: exit-code harness for the test-scripts leg-balance soak probe (the
  # "every leg ~within 2x of the mean suite-time total" AC). Registered explicitly
  # (orphan-suite class above). Its exit code is the closure of #9232 (0 closes;
  # 1 = a qualifying run carried a breaching leg; 2 = NOT YET — under-sampled or
  # every run non-qualifying; 3 = gh failed). A run qualifies ONLY when all N
  # light legs uploaded their timing artifact — a leg that died pre-upload is
  # unmeasurable and fail-closed, never a green leg.
  run_suite "scripts/ci-leg-balance-9232" bash scripts/followthroughs/ci-leg-balance-9232.test.sh
  # #9348: exit-code harness for the PR B hold-expiry probe (0 = merged; 5 = open at/after
  # 2026-10-15, forget >48 h old, or closed unmerged; 2 = NOT YET; 3 = gh failed). Registered
  # explicitly (orphan-suite class above): a false 0 would close the tracker on a live hold.
  run_suite "scripts/workspaces-plaintext-hold-9348" bash scripts/followthroughs/workspaces-plaintext-hold-9348.test.sh
  # #6931: exit-code harness for the web-2 live-LUKS soak-gated closure probe. Registered explicitly
  # (orphan-suite class above). Its exit 0 closes #6931, so the suite pins the arms that must NOT reach
  # it: a young marker, a red probe row since the marker (and that a FAIL row from BEFORE the marker is
  # history, not a red), a stale / non-LUKS / escrow-less latest row, an empty or unparseable answer, and
  # every unanswered read (NOT YET, never a verdict). The probe shares scripts/lib/web2-luks-rows.sh with
  # the daily verify leg; a structural arm pins that it carries no query or parse of its own. Four
  # mutants are replayed against the arms, each from a sandbox tree.
  run_suite "scripts/web2-luks-live-6931" bash scripts/followthroughs/web2-luks-live-6931.test.sh
  # Post-recut registry fill rate (#7341). Same failure family as the probes registered above, which
  # is why it is registered here: five separate fail-open defects, every one of which
  # produced a GREEN verdict. Two are worth pinning here. A 72h window straddling the recut fitted
  # one line through the old 100%-full volume and the new empty one, reporting a WIPE as a trend
  # (`PASS slope=-58.48pp/day`). And `boot_id=([0-9a-f-]+)` matched only a PREFIX of the token, so
  # two distinct boots compared equal and the scoping the whole check rests on was silently off.
  # Registration is explicit in this file, so an unregistered harness runs only when someone
  # invokes it by hand — which for a probe that auto-closes a tracker means the anti-vacuity floor
  # is decoration.
  run_suite "scripts/zot-fill-rate-probe" bash scripts/followthroughs/zot-fill-rate-probe.test.sh
  # #7556 upload-ceiling probe (tracker #7556). Explicit registration, because
  # scripts/followthroughs/*.test.sh is not in SUITE_GLOBS: an unregistered harness runs only when
  # someone invokes it by hand, and this probe's exit code auto-closes a P1 tracker. Its sample floor
  # counted a handler name that appears only on error lines, so a week of 44 real uploads read as 2
  # rows for six weeks; the harness replays the real query tool's contract (newest-N truncation,
  # OR-LIKE over double-encoded rows) so that class cannot return unseen.
  run_suite "scripts/zot-upload-ceiling-7556" bash scripts/followthroughs/zot-upload-ceiling-7556.test.sh
  # #7500 zot_last_err redaction delivery watch (tracker #7960). Registered at birth rather than
  # after lint-orphan-test-suites.sh catches it: this probe is the only followthrough whose SUBJECT
  # is replaced mid-window by design (ADR-096 — the registry host is cloud-init-only, so delivery
  # IS a host replace), and nothing exercised a mixed-boot window before this harness.
  #
  # The suite asserts a BRANCH MARKER per case, not just an exit code, and that is load-bearing:
  # the probe has six distinct `exit 2` sites, so an exit-code-only suite collapses most of its
  # cases onto one integer. Measured — removing both `boot_id=unknown` guards leaves the exit code
  # at 2 and is caught ONLY by the marker. Measured on the first revision, which was exit-code
  # only: deleting the no-boot_id guard, deleting the trusted-region cut (while the forge
  # succeeded), and replacing the probe invocation with the expected value all left it 6/0 green.
  run_suite "scripts/zot-last-err-redact-7500" bash scripts/followthroughs/zot-last-err-redact-7500.test.sh
  # #8386 registry-host at-rest posture probe. Registered at birth, beside its sibling on the same
  # stream: the probe decides unattended whether to post a PUBLIC comment saying the registry
  # volume is mounted unencrypted, and whether the evidence is complete enough to flip a security
  # ledger row. It has 9 `exit 2`, 8 `exit 3` and 10 `exit 5` sites, so an exit-code-only suite
  # would collapse most of its cases onto three integers — the suite therefore pins a branch
  # marker per case and DERIVES its distinct-marker floor from the shipped probe.
  run_suite "scripts/registry-luks-live-8386" bash scripts/followthroughs/registry-luks-live-8386.test.sh
  # #8037 cosign verify-live probe. Registered explicitly (scripts/followthroughs/ matches no
  # glob). Its exit code closes #8037 (0), alarms on a host whose LATEST verdict is still
  # cosign_absent (1), or asks a human on a new failure class / anon_config=unavailable (5). The
  # load-bearing arms are SYSLOG_IDENTIFIER field isolation, latest-verdict grading, and
  # zero-hosts-never-PASS.
  run_suite "scripts/cosign-verify-live-8037" bash scripts/followthroughs/cosign-verify-live-8037.test.sh
  # #9703 feeder for the inngest probe heartbeat. Pins the one property that matters: a beat reaches
  # Better Stack only on a fresh host_role=dedicated probe row with an unpaused heartbeat, and exit 0
  # means exactly {beat, fresh_heartbeat_paused}. M1-M7 mutation rows run inside the suite.
  run_suite "scripts/inngest-probe-heartbeat-feeder" bash scripts/inngest-probe-heartbeat-feeder.test.sh
  # #7761 cutover-flip rollout probe. Registered because lint-orphan-test-suites.sh caught it
  # unregistered: every assertion in it gated nothing, which for a probe that authorizes
  # closing a P1 security issue after a production host replace is the permanent silent no-op
  # its own header says it exists to retire. The suite pins the two properties that decide
  # whether the probe can be trusted: its query stub APPLIES the --grep the probe passes (a
  # stub that ignored it certified a probe whose grep matched none of the rows it counts), and
  # a post-boundary marker must carry the guard stamp only the post-fix script emits (without
  # it every observable is byte-identical to the pre-fix script, so a replace that delivered
  # nothing would report success).
  run_suite "scripts/inngest-cutover-flip-rollout-7761" bash scripts/followthroughs/inngest-cutover-flip-rollout-7761.test.sh
  # #7674 serving probe (#8015). This probe had NO suite at all while its exit code gated a P1
  # tracker AND, since probe_schema=8, decided whether a host counts as serving. Its fixtures are
  # double-encoded like the warehouse `raw` column: a harness whose seam sits above the decode
  # reproduces #7674's own 0/40-vs-40/40 measurement and passes while testing nothing.
  run_suite "scripts/inngest-host-not-serving-7674" bash scripts/followthroughs/inngest-host-not-serving-7674.test.sh

  # #13778 Inngest stunnel4 TLS 1.3 X25519MLKEM768 dual-endpoint follow-through probe (Guard 4; retires
  # completed #10136 soak probe inngest-tls-soak-10136). Exercises causal AP-027 boot anchoring, dual-host
  # ci-deploy pqc_inngest_kex_probe grading, CHECK-ISO-* self-mutation, and real betterstack-query.sh SQL.
  run_suite "scripts/inngest-stunnel-pqc-13778" bash scripts/followthroughs/inngest-stunnel-pqc-13778.test.sh
  # #11218 owner-ask probe for A5/A6 of the Inngest TLS arc (#10136). Notify-only (never exits 0 or 1): drives the 7-row
  # decision table through a gh shim and the REAL trusted-verdict and relayed-verdict libs (untrusted-author, fenced-anchor and
  # RELAYED-record rows included; the relayed-verdict lib has no suite of its own, this one drives it).
  run_suite "scripts/inngest-a5-a6-owner-ask-10136" bash scripts/followthroughs/inngest-a5-a6-owner-ask-10136.test.sh
  # CPX22 invoice reconciliation (#7437). An operator-confirmed probe reads a production ledger
  # verdict out of free text a human typed, so the suite pins the two properties that decide
  # whether it can be trusted: the verdict is anchored at line start (an unanchored grep closes
  # the issue on a comment ASKING about it), and FAIL is evaluated before PASS (checking PASS
  # first let a retraction lose to the string it was retracting — the harness failed on the
  # original order). It also pins the accept-shape against the peers' `$`-anchored form, which
  # would reject the figure this issue requires the operator to state.
  run_suite "scripts/cpx22-invoice-reconcile-7431" bash scripts/followthroughs/cpx22-invoice-reconcile-7431.test.sh
  # Per-probe exit-code harness for the #5733 strand probe. `scripts/followthroughs/` is covered
  # by NO glob here (SUITE_GLOBS carries `scripts/lib/*.test.sh`, never this directory), so an
  # unregistered harness runs in zero runners and reads as passing. Its assembly is the probe
  # PLUS scripts/lib/trusted-verdict.sh: the lib's own matrix (auto-registered by the
  # `scripts/lib/*.test.sh` glob) cannot see a probe that sources the lib and then ignores its
  # result, and this suite cannot see a defect inside the lib — both halves are load-bearing.
  # Its sharpest row is the #6617 regression: a verdict from an author with PRIVATE org
  # membership must be honoured, which the `authorAssociation` mechanism it replaced could not do.
  run_suite "scripts/concierge-strand-754ee124-5733" bash scripts/followthroughs/concierge-strand-754ee124-5733.test.sh
  # Dedicated inngest host zot-primary boot readback (#7462/#7228). Two properties decide whether
  # this probe can be trusted to auto-close two P1 trackers, and both are pinned: PASS requires
  # `bootstrap-done` and not merely `inngest_zot`, because the pull half succeeding while nothing
  # installs IS the #7228 incident; and every count is taken from the DECODED `.stage` field, so a
  # row whose message merely echoes a stage name cannot supply it. The suite also pins the jq
  # stream shape — without `-R` + `fromjson?` one malformed warehouse line aborts the whole parse
  # and a clean PASS window reports as `channel_dark`, i.e. "the host never booted".
  run_suite "scripts/inngest-zot-boot-7462" bash scripts/followthroughs/inngest-zot-boot-7462.test.sh
  # #8562 (ADR-257): exit-code harness for the provision-unit delivery probe. Registered
  # EXPLICITLY (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Pins the host-life anchor:
  # only a bootstrap-done carrying the NEWEST provision-unit-armed row's iid can PASS, so a late row
  # from a destroyed host never closes #8562; and exactly one `verdict=` line on stdout per case.
  run_suite "scripts/inngest-provision-unit-8562" bash scripts/followthroughs/inngest-provision-unit-8562.test.sh
  # Operator authorization for enrolling soleur-inngest as a zot client (#6500). This probe closes
  # the issue that GATES ADR-096 5.3b-i / 5.6 (#6500, CLOSED 2026-09-24), so the suite pins the two properties the #7437
  # sibling shipped wrong: the verdict is anchored at line start (an unanchored grep authorizes on
  # a comment ASKING about the criterion), and FAIL is evaluated before PASS (checking PASS first
  # lets a retraction lose to the string it retracts). Deliberately reads a HUMAN verdict rather
  # than telemetry — a green boot marker must not authorize a supply-chain retirement.
  run_suite "scripts/inngest-zot-client-authz-6500" bash scripts/followthroughs/inngest-zot-client-authz-6500.test.sh
  # (#8159 retired 2026-09-17 — issue closed; probe script + suite deleted per
  # the script's own RETIREMENT note.)
  # #8178's close criterion (git-data-boot-poll-8178.sh): PASS only on a post-merge git-data
  # dispatch whose boot poll ANSWERED — never on a boot_complete row, which was already true
  # before the fix. Pins the run anchor, the log-marker anchoring and the 2-vs-3 split.
  run_suite "scripts/git-data-boot-poll-8178" bash scripts/followthroughs/git-data-boot-poll-8178.test.sh
  # #8210's close criterion (git-data-reboot-evidence-landed-8210.sh). Since #8010 the probe is
  # four-state: it splits "the gate could not LOOK" (exit 3, rendered CANNOT ESTABLISH) out of
  # "the gate looked and the answer is no" (exit 2, NOT YET), keyed on the bracketed token of the
  # gate's verdict line. One arm per member of BOTH token sets, plus the never-0 invariant.
  run_suite "scripts/git-data-reboot-evidence-landed-8210" bash scripts/followthroughs/git-data-reboot-evidence-landed-8210.test.sh
  # #8211 (T2 build 2): offline harness for the read-only rehearsal evidence collector. Registered EXPLICITLY
  # (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). The collector prints the design's section 5 evidence block, so
  # a regression that prints a zero for a read that did not run, counts a log decoy, or puts a bearer on argv must redden CI.
  run_suite "scripts/git-data-rehearsal-evidence-8211" bash scripts/followthroughs/git-data-rehearsal-evidence.test.sh
  # #8450's close criterion (actions-queue-tail-8450.sh): PASS only on >=5
  # post-upgrade workflow_run runs with p95 deploy-arm wait < 15 min — never on
  # stale/empty/push-arm/queued-job samples, and never on an unmet precondition
  # (exit 0 would auto-close the issue). Explicit run_suite —
  # scripts/followthroughs/ is covered by no glob here.
  run_suite "scripts/actions-queue-tail-8450" bash scripts/followthroughs/actions-queue-tail-8450.test.sh
  # #9178 CWV field-RUM followthrough (cwv-field-rum-9178.sh): Sentry
  # transaction rows carry measurements.{lcp,fcp,cls,inp,ttfb}. Explicit
  # run_suite — scripts/followthroughs/ is covered by no glob here.
  run_suite "scripts/cwv-field-rum-9178" bash scripts/followthroughs/cwv-field-rum-9178.test.sh
  # #14416 W36 OpenRouter DPA transition notify-only follow-through probe + mutation suite (Ref #14404).
  run_suite "scripts/openrouter-dpa-transition-14416" bash scripts/followthroughs/openrouter-dpa-transition-14416.test.sh
  # #14417 W37 OpenRouter hosted UI field CWV wrapper + openrouter-14417-v1 profile + T47b auth suite (Ref #14404).
  run_suite "scripts/openrouter-cwv-field-rum-14417" bash scripts/followthroughs/openrouter-cwv-field-rum-14417.test.sh
  # #14247 Sentry organization events dataset migration pins. Both suites are explicit:
  # neither scripts/*.test.sh nor scripts/followthroughs/*.test.sh is auto-discovered here.
  run_suite "scripts/sentry-events-dataset-pins" bash scripts/sentry-events-dataset-pins.test.sh
  run_suite "scripts/dashboard-cold-tiers-8978" bash scripts/followthroughs/dashboard-cold-tiers-8978.test.sh
  # #8743: exit-code harness for the web-2 plugin-seed (fchmodat2) soak probe.
  # Registered explicitly — scripts/followthroughs/*.test.sh is not in SUITE_GLOBS,
  # and this probe's exit 0 auto-closes the tracker. The load-bearing arms are the
  # PASS conjunction (positive control + post-fix marker + zero post-marker
  # fchmodat2), the marker-anchored absence floor (pre-delivery rows are history,
  # not a verdict), and every transport fault mapping to NOT YET / CANNOT
  # ESTABLISH, never PASS.
  run_suite "scripts/web2-plugin-seed-8743" bash scripts/followthroughs/web2-plugin-seed-8743.test.sh
  # #8450 standing monitor core (scripts/actions-queue-health.sh): the verdict
  # logic behind scheduled-actions-queue-health.yml — live queue depth +
  # delivered-vs-entitled concurrency + median live queued age ->
  # HEALTHY/SATURATED/UNDER_ASSIGNED/UNKNOWN. Explicit run_suite —
  # scripts/*.test.sh is covered by no glob here.
  run_suite "scripts/actions-queue-health" bash scripts/actions-queue-health.test.sh
  # Inngest external-watchdog decision helpers (#6374/#6384/#6407). Registered here in #6407 —
  # these sourceable classifiers/gates were previously orphan suites (run only when invoked
  # manually), so a regression to the watchdog decision logic would have shipped with green CI.
  run_suite "scripts/inngest-liveness-classify" bash scripts/inngest-liveness-classify.test.sh
  run_suite "scripts/inngest-restart-age-gate" bash scripts/inngest-restart-age-gate.test.sh
  run_suite "scripts/inngest-restart-poll-classify" bash scripts/inngest-restart-poll-classify.test.sh
  run_suite "scripts/tunnel-connector-census" bash scripts/tunnel-connector-census.test.sh
  # #6512 Fix 2a: the seccomp-unenforced actionable-alert emitter (sourced by
  # apply-deploy-pipeline-fix.yml). Explicit run_suite — scripts/*.test.sh is not auto-globbed here.
  run_suite "scripts/seccomp-unenforced-alert" bash scripts/seccomp-unenforced-alert.test.sh
  run_suite "scripts/infra-config-red-alert" bash scripts/infra-config-red-alert.test.sh
  # #13331: rule-audit.sh writes to the issue tracker only under --apply; --dry-run never calls gh.
  run_suite "scripts/rule-audit" bash scripts/rule-audit.test.sh
  # Drift auto-close decision (called by apply-deploy-pipeline-fix.yml): an `infra-drift` issue
  # with a pending hcloud_server replacement, or an unreadable/incomplete plan, must stay open.
  run_suite "scripts/infra-drift-autoclose" bash scripts/infra-drift-autoclose.test.sh
  # Production version-drift alerter (#7091), sourced by scheduled-prod-version-drift.yml.
  # Explicit run_suite — scripts/*.test.sh is not auto-globbed here, and an unregistered
  # suite is the #5417 class: green CI over zero coverage.
  run_suite "scripts/prod-version-drift-check" bash scripts/prod-version-drift-check.test.sh
  # zot-mirror failure diagnosis (#7242 / ADR-166), sourced by reusable-release.yml AND by
  # .github/actions/cf-tunnel-registry-bridge/action.yml. Explicit run_suite — scripts/*.test.sh
  # is not auto-globbed here. Registration is also what gives this class BLOCKING enforcement:
  # `test-scripts` feeds the aggregate `test` job (ci.yml), which IS in the CI Required ruleset,
  # whereas the `lint-bot-statuses` job the other repo linters live in is advisory by design.
  run_suite "scripts/zot-mirror-diagnosis" bash scripts/zot-mirror-diagnosis.test.sh
  # (#8209, ADR-241) The tiered credential loader. It EXTRACTS the `run:` body out of
  # .github/actions/infra-credentials/action.yml with PyYAML and EXECUTES it under the
  # runner's own shell against a fail-closed `doppler` stub — a grep over that YAML pins
  # its spelling and can say nothing about what any arm DECIDES. Explicit run_suite:
  # .github/actions/**/*.test.sh is not in SUITE_GLOBS, so without this line the suite
  # runs in zero runners (the #5417 class: green CI over no coverage).
  run_suite "scripts/infra-credentials-loader" bash .github/actions/infra-credentials/infra-credentials.test.sh
  # #12867 J-a: the cf-tunnel-ssh-bridge generator, teardown and run-body suites. .github/actions/**
  # is not in SUITE_GLOBS, so these lines are their only registration.
  run_suite "actions/cf-tunnel-ssh-bridge/write-ssh-config" bash .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh
  run_suite "actions/cf-tunnel-ssh-bridge/teardown" bash .github/actions/cf-tunnel-ssh-bridge/teardown.test.sh
  run_suite "actions/cf-tunnel-ssh-bridge/bridge-run-bodies" bash .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh
  # APP_DOMAIN_BASE derivation, consumed by both D10 arms of registry-luks-recut and by
  # cf-tunnel-registry-bridge. It replaced a Doppler read of a secret that exists in no config
  # of the soleur project. Explicit run_suite — scripts/*.test.sh is not auto-globbed here.
  run_suite "scripts/derive-app-domain-base" bash scripts/derive-app-domain-base.test.sh
  # 2026-09-17: every no-SSH host read is gated on the doppler CLI, so a machine without the
  # binary makes an agent read "command not found" as "this session has no observability
  # access" and fall back to an hourly probe or to SSH. The suite's load-bearing case is the
  # unauthenticated/unknown split — a network fault must never route to a login flow. Explicit
  # run_suite — scripts/*.test.sh is not auto-globbed here.
  run_suite "scripts/ensure-doppler" bash scripts/ensure-doppler.test.sh
  # 2026-09-17: web-1 also emits SOLEUR_INNGEST_SERVER_PROBE with host_name=soleur-inngest-prd,
  # so a reader filtered on the marker (or on host_name) summarises the WRONG MACHINE while
  # looking correct. The load-bearing case is T2 — given only web-1 rows, stdout must be EMPTY.
  # Explicit run_suite — scripts/*.test.sh is not auto-globbed here.
  run_suite "scripts/inngest-host-state" bash scripts/inngest-host-state.test.sh
  # #7966: the rotation script had never completed a run (TARGETS exported after the check that
  # reads it). End-to-end against stub doppler/curl/docker; explicit, scripts/*.test.sh is not globbed.
  run_suite "scripts/rotate-supabase-db-credential" bash scripts/rotate-supabase-db-credential.test.sh
  # The Sentry token rotation chain (ro + iac profiles) runs by hand against a live credential;
  # end-to-end against stub gh/curl/doppler/agent-browser. Explicit, scripts/*.test.sh is not globbed.
  run_suite "scripts/rotate-sentry-actions-ro-token" bash scripts/rotate-sentry-actions-ro-token.test.sh
  # #7242: an alarm step that cannot run after an earlier failure cannot report the FIRE it
  # exists to report. Static gate over both alarm workflows — the condition is evaluated by
  # GitHub, so the YAML is the only artifact there is to test.
  run_suite "scripts/alarm-issue-filing-guard" bash scripts/alarm-issue-filing-guard.test.sh
  # #7521: the standing registry fill-rate leg lives in YAML (four steps after the Sentry check-in of
  # scheduled-zot-restart-loop.yml); this suite parses it and EXECUTES the probe and filing bodies, so
  # its Sentry isolation, ordering, classification, filing and close rules are pinned by a test.
  run_suite "scripts/zot-fill-rate-standing-wiring" bash scripts/zot-fill-rate-standing-wiring.test.sh
  # A workflow that writes to the issue tracker must hold `issues: write`. Registered beside the
  # alarm guard because they are the same class one layer apart: that one checks an alarm step CAN
  # RUN, this one checks it CAN WRITE. The dispatcher's refusal artifact satisfied the first and
  # failed the second, silently, behind `|| true`.
  run_suite "scripts/lint-workflow-issue-write-scope" bash scripts/lint-workflow-issue-write-scope.test.sh
  # THE -live ARM IS THE GATE. The suite above only proves the lint BEHAVES correctly against
  # synthesized fixtures in $TMP; it never points the lint at `.github/workflows`, so without this
  # line a workflow carrying the exact shipped defect merges green and the lint catches nothing.
  # Every peer workflow lint is registered as this same pair (see lint-workflow-step-env-refs and
  # lint-workflow-errexit-capture above) — this one was registered once, which made it decoration.
  run_suite "scripts/lint-workflow-issue-write-scope-live" python3 scripts/lint-workflow-issue-write-scope.py
  # A `uses: ./…` step resolves from the runner's WORKSPACE, so its job must have run
  # actions/checkout first. scheduled-marketplace-drift.yml's checkout-free drift-check job ended
  # in one under `continue-on-error: true`: the runner could not resolve the composite, the step
  # went green, and the Sentry monitor recorded zero check-ins for 37 days. Same class as the two
  # lints above, one layer earlier: that the alarm step can even be FOUND. Both halves are
  # required — the unit suite proves the RULE is right, the -live arm proves the TREE is clean.
  run_suite "scripts/lint-workflow-local-action-checkout" bash scripts/lint-workflow-local-action-checkout.test.sh
  run_suite "scripts/lint-workflow-local-action-checkout-live" python3 scripts/lint-workflow-local-action-checkout.py
  # A DANGLING committed symlink breaks the GitHub Actions runner's repository-archive
  # extraction, so it fails `Set up job` for EVERY `$/…` and `owner/repo/path@ref` reference to
  # this repo — measured on run 35360150848. The check lives in its own file rather than inline:
  # `--enumerate-commands` encodes argv with TAB/NEWLINE delimiters and rejects a multi-line
  # `bash -c` body, which is how the first revision of this registration broke
  # `battery-tag-authorship` (an empty root set, refusing to classify).
  run_suite "scripts/no-dangling-committed-symlinks" bash scripts/no-dangling-committed-symlinks.test.sh
  # #7242 / ADR-166: no operator-facing CI message may name a cause the job did not measure.
  # Registered HERE rather than in the lint-bot-statuses job on purpose -- that job is
  # advisory (absent from required-checks.txt and the ruleset), and this defect has already
  # survived two non-blocking corrections. The suite invokes the lint, so a regression above
  # the committed .highwater reds the required `test` context.
  run_suite "scripts/lint-diagnosis-claims" bash scripts/lint-diagnosis-claims.test.sh
  # Dogfood Grok measure/bootstrap (#6545/#6546). Explicit run_suite — scripts/dogfood/
  # is not in the auto-glob; orphan suites are the #5417 class (green CI, zero coverage).
  run_suite "scripts/dogfood/grok-gpu-bootstrap" bash scripts/dogfood/grok-gpu-bootstrap.test.sh
  run_suite "scripts/dogfood/grok-measure" bash scripts/dogfood/grok-measure.test.sh
  # ADR-350 (Wave 3B PR 1): Customer GitHub App manifest-conversion bootstrap tests.
  run_suite "scripts/bootstrap-customer-github-app" bash scripts/bootstrap-customer-github-app.test.sh
  # ADR-350 (#14428): Tier-B ops GitHub App visibility restriction & verification tests.
  run_suite "scripts/restrict-ops-github-app" bash scripts/restrict-ops-github-app.test.sh
  # ADR-350 (#14427): Tier-B ops GitHub App webhook-secret alignment parity tests.
  run_suite "scripts/ops-github-app-webhook-align" bash scripts/ops-github-app-webhook-align.test.sh
  # Stock preflight gate (#6453). Registered HERE because nothing auto-discovers
  # tests/scripts/ — the bash *.test.sh glob further down does NOT include it, and
  # infra-validation.yml dispatches only apps/web-platform/infra/*.test.sh (via the runner glob). Without this line
  # the gate that stands between a -replace and a stranded fleet ships with zero coverage.
  run_suite "tests/scripts/stock-preflight-gate" bash tests/scripts/test-stock-preflight-gate.sh
  # (#13890, keyward B-2 C5) The shared immutable-release publisher both B-2 publish jobs call
  # (keyward-host.yml `publish`, publish-git-data-assets.yml). Same reason: tests/scripts/ is
  # outside both auto-globs, so this line is its only registration.
  run_suite "tests/scripts/publish-pinned-release" bash tests/scripts/test-publish-pinned-release.sh

  # (#6977) The git-data birth route's gates. NOTHING else runs these:
  # lint-orphan-test-suites.sh's producer is `git ls-files '*.test.sh'`, which the
  # `test-<name>.sh` convention used under tests/scripts/ does not match (#7402 widened that
  # walk from scripts/*.test.sh to the whole repo, but the SUFFIX convention is the producer's
  # scope and tests/scripts/ is deliberately outside it), and
  # apps/web-platform/infra/run-registered-suites.sh DERIVES its list by globbing
  # `apps/web-platform/infra/**/*.test.sh` (presence is registration), so a
  # tests/scripts/ suite is structurally invisible to both. These three run_suite lines
  # are the ONLY registration — an unregistered gate suite is silent AND green, which is
  # the exact shape that let a fail-open rung ship in #3366.
  run_suite "tests/scripts/plan-gate-preamble" bash tests/scripts/test-plan-gate-preamble.sh
  run_suite "tests/scripts/git-data-host-birth-gate" bash tests/scripts/test-git-data-host-birth-gate.sh
  run_suite "tests/scripts/betterstack-read-classify" bash tests/scripts/test-betterstack-read-classify.sh
  run_suite "tests/scripts/git-data-boot-signal-poll" bash tests/scripts/test-git-data-boot-signal-poll.sh
  # (keyward B-2, #13890) The replace dispatch's keyward preconditions (Guard 3) and the post-replace enroll
  # readback; tests/scripts/ is outside both auto-globs, so these lines are their only registration.
  run_suite "tests/scripts/git-data-keyward-preconditions" bash tests/scripts/test-git-data-keyward-preconditions.sh
  run_suite "tests/scripts/keyward-enroll-readback" bash tests/scripts/test-keyward-enroll-readback.sh
  # (#14149, ADR-341 D-9(ii)) Break-glass full-apply mechanical refusal gate + wrapper + printed-text wiring;
  # tests/scripts/ is outside both auto-globs, so this line is its only registration.
  run_suite "tests/scripts/break-glass-git-data-refusal" bash tests/scripts/test-break-glass-git-data-refusal.sh
  # #8385 slice 2: the birth disclosure's caller, needs: edge and reusable-file pins; same reason.
  run_suite "tests/scripts/git-data-birth-disclosure-wiring" bash tests/scripts/test-git-data-birth-disclosure-wiring.sh
  # #12866 (ADR-327 step 2a): the bastion birth gate and its boot-verify decision; same
  # registration reason as the three above (tests/scripts/ is outside both auto-globs).
  run_suite "tests/scripts/bastion-host-birth-gate" bash tests/scripts/test-bastion-host-birth-gate.sh
  run_suite "tests/scripts/bastion-boot-verify" bash tests/scripts/test-bastion-boot-verify.sh
  # #12879 (ADR-327 step 2b): the bastion replace gate (its identity check runs on the saved read) and the
  # replace/create workflow wiring, executed step by step (CTO ruling Q-R4).
  run_suite "tests/scripts/bastion-host-replace-gate" bash tests/scripts/test-bastion-host-replace-gate.sh
  # #12867 J-a: DR-1, R10 and C2 (jump_holder_verdict, ci_key_rotation_gate) plus the repo apply-site sweeps.
  run_suite "tests/scripts/jump-holder-gate" bash tests/scripts/test-jump-holder-gate.sh
  run_suite "tests/scripts/bastion-host-replace-workflow" bash tests/scripts/test-bastion-host-replace-workflow.sh
  # #9340 / ADR-262 (2026-11-12 addendum): --pr-gated — closed
  # GIT_DATA_BIRTH_READINESS_GATE_PATHS edge set; counted [skip] on the else arm.
  if _diff_touches --pr-gated "${GIT_DATA_BIRTH_READINESS_GATE_PATHS[@]}"; then
    run_suite "tests/scripts/git-data-birth-readiness-gate" bash tests/scripts/test-git-data-birth-readiness-gate.sh
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite "tests/scripts/git-data-birth-readiness-gate" "relevance" \
      "bash tests/scripts/test-git-data-birth-readiness-gate.sh"
  fi
  # (#7025) The rung-2 evidence-capture decision function. Registered HERE for the same
  # reason as every line around it: nothing auto-discovers tests/scripts/. This script is
  # what decides whether the file that RELEASES the birth interlock gets written, so an
  # unregistered — and therefore silent AND green — suite would leave that decision unproven
  # on every PR.
  run_suite "tests/scripts/git-data-rung2-evidence-capture" bash tests/scripts/test-git-data-rung2-evidence-capture.sh
  # (#5274, Guard 3) The rung-2 plan-shape chokepoint: the payload phase and replace arm may
  # replace only the host, never the dirtied plaintext volume or the LUKS volume. Registered
  # here for the reason above: nothing auto-discovers tests/scripts/.
  run_suite "tests/scripts/git-data-rung2-plan-shape" bash tests/scripts/test-git-data-rung2-plan-shape.sh
  # (#9175) The inngest-provision rehearsal's plan-shape chokepoint (Phase A additive-only /
  # Phase B exactly-the-NIC-create) and its evidence-capture decision function (the verdict
  # that decides whether evidence attaches to #9175). Registered here for the same reason as
  # the rung2 entries above: nothing auto-discovers tests/scripts/ or scripts/followthroughs/.
  run_suite "tests/scripts/inngest-provision-plan-shape" bash tests/scripts/test-inngest-provision-plan-shape.sh
  run_suite "scripts/followthroughs/inngest-provision-rehearsal-capture" bash scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh
  # (#11181) The cf-lb-overlay dispatch's plan graders (record/overlay/teardown/GA
  # allow-sets fail closed). Registered HERE for the same reason as the rung2 and
  # inngest-provision entries above: nothing auto-discovers tests/scripts/.
  run_suite "tests/scripts/cf-lb-overlay-gate" bash tests/scripts/test-cf-lb-overlay-gate.sh
  # (Ref #14081, Vehicle 4 management failover prerequisite) RFC 8785 (JCS) command manifest,
  # management failover saved-plan/readback gates, and manual-only AP-024 workflow invariants.
  run_suite "tests/scripts/command-manifest" bash tests/scripts/test-command-manifest.sh
  run_suite "tests/scripts/web1-mgmt-failover-gate" bash tests/scripts/test-web1-mgmt-failover-gate.sh
  run_suite "tests/scripts/web1-mgmt-failover-workflow" bash tests/scripts/test-web1-mgmt-failover-workflow.sh
  # (Ref #14081, Vehicle 5 host-key automation & containment prerequisite) Post-R host-key chronology,
  # 29/11 authenticated pinned parity gates, and manual-only AP-024 workflow invariants.
  run_suite "tests/scripts/web1-hostkey-gate" bash tests/scripts/test-web1-hostkey-gate.sh
  run_suite "tests/scripts/web1-hostkey-workflow" bash tests/scripts/test-web1-hostkey-workflow.sh
  # (Ref #14081, Gate G2) Pre-replacement personal-data restore drill runbook & fail-closed offline evidence verifier.
  run_suite "tests/scripts/web1-g2-restore-evidence-gate" bash tests/scripts/test-web1-g2-restore-evidence-gate.sh
  # (Ref #14081, Vehicle 2 quiescence & replacement/observability prerequisite) Q1-Q4 quiescence,
  # B1-B5 boundaries, inventory/sinks, DSAR, Phase 2.2 observability, and manual-only AP-024 Q4 workflow.
  run_suite "tests/scripts/web1-quiesce-gate" bash tests/scripts/test-web1-quiesce-gate.sh
  run_suite "tests/scripts/web1-host-quiesce-workflow" bash tests/scripts/test-web1-host-quiesce-workflow.sh
  # (#12870, ADR-358) The unflushed count: its manual workflow and the script that reads the last result.
  run_suite "tests/scripts/web-worktree-flush-workflow" bash tests/scripts/test-web-worktree-flush-workflow.sh
  # (Ref #14081, CTO AC2 Layer 1) Lockfile-pinned hetznercloud/hcloud v1.63.0 loopback HCLOUD_ENDPOINT
  # wire-capture proof for hcloud_volume_attachment automount=false, automount=true mutant, and destroy detach-only.
  run_suite "tests/scripts/web1-ac2-wire-proof" bash tests/scripts/test-web1-ac2-wire-proof.sh
  # (Ref #14081, Gate G4 PR-2) Manual-only AP-024 web1-host-replace verification workflow + real-step suite.
  run_suite "tests/scripts/web1-host-replace-workflow" bash tests/scripts/test-web1-host-replace-workflow.sh
  # (Ref #14081, Gate G1 Layer 2) Disposable Hetzner LUKS rehearsal plan-shape/parity gate and AP-024 workflow suites.
  run_suite "tests/scripts/web1-luks-rehearsal-plan-shape" bash tests/scripts/test-web1-luks-rehearsal-plan-shape.sh
  run_suite "tests/scripts/web1-luks-rehearsal-workflow" bash tests/scripts/test-web1-luks-rehearsal-workflow.sh
  # (Ref #9844, #9859, #14941) Disposable Stage-0 bundled S2/S0 cpx32 conformance plan-shape/evidence gate and AP-024 workflow suites.
  run_suite "tests/scripts/stage0-cpx32-conformance-plan-shape" bash tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh
  run_suite "tests/scripts/stage0-cpx32-conformance-workflow" bash tests/scripts/test-stage0-cpx32-conformance-workflow.sh
  # (#13351, Guard 4) The serve-only pre-dispatch audit gate of cf-lb-overlay.yml and its workflow step body.
  # scripts/*.test.sh is not globbed, so this line is its only registration.
  run_suite "scripts/cf-lb-predispatch-audit-check" bash scripts/cf-lb-predispatch-audit-check.test.sh
  # (#12931, #9294) The deploy-channel narrow-load check (12) and the migration runbook's text
  # contract (its Phase 5 corrections). Both suites outlived the migration machinery.
  run_suite "tests/scripts/cf-account-migration-scope" bash tests/scripts/test-cf-account-migration-scope.sh
  run_suite "tests/scripts/cf-account-migration-runbook" bash tests/scripts/test-cf-account-migration-runbook.sh
  # (#13300 review, CTO ruling R1) The web-platform root declares no plan-time code: no data "http"/"external"
  # in the root or modules/**, no .tf.json. Moved out of the scope suite's deleted A9-plan-time-data check.
  run_suite "tests/scripts/web-platform-plan-time-data" bash tests/scripts/test-web-platform-plan-time-data.sh
  # (#12931 Phase 5 token slice, CTO ruling F11) The old-login token re-mint bootstrap suite (stub doppler
  # and curl, real approval hook; it finds bootstrap.sh in the spec directory by glob, before and after
  # archive-kb). `--mutants` runs its mutation section alone; the default run includes it.
  run_suite "tests/scripts/cf-old-login-token-remint-bootstrap" bash tests/scripts/test-cf-old-login-token-remint-bootstrap.sh
  # (#12931 Phase 5 token slice, CTO ruling D1) The committed dashboard browser bodies beside that
  # bootstrap (p5-mint.js, p5-revoke.js under a browser_run_code_unsafe emulation in stock node, and the
  # one-shot 127.0.0.1 sink p5-sink.py) plus their p5-browser.sha256 pin; found by glob like its sibling.
  run_suite "tests/scripts/cf-old-login-token-remint-browser" bash tests/scripts/test-cf-old-login-token-remint-browser.sh
  # (#13799 Phase 3, Guard 5) The keyward dedicated-account mint/revoke bodies (apps/keyward/bin/keyward-mint.js,
  # keyward-revoke.js, pinned by keyward-browser.sha256) under the same browser_run_code_unsafe emulation, plus the
  # hand-off to the archived p5-sink.py run in place. `--mutants` runs its mutation section alone.
  run_suite "tests/scripts/keyward-mint-browser" bash tests/scripts/test-keyward-mint-browser.sh
  # (#13157) The bastion Logs-source bootstrap suite (stub curl, doppler and gh that record argv; the real
  # approval hook and library): every stage, and no credential sentinel in any argv or output (hygiene S2).
  run_suite "tests/scripts/bastion-logs-bootstrap" bash tests/scripts/test-bastion-logs-bootstrap.sh
  # (#7226 / #5914, ADR-237) SSH host-key pinning guards. Registered HERE for the same
  # reason as the lines above: nothing auto-discovers tests/scripts/. Guard 1 (no unpinned
  # host-key option anywhere in the tree), its mutation harness, and the track.sh
  # webhook contract (the same-version redeploy that loads a rotated git-data pin).
  run_suite "tests/scripts/no-tofu-ssh" bash tests/scripts/test-no-tofu-ssh.sh
  run_suite "tests/scripts/no-tofu-ssh-mutation" bash tests/scripts/test-no-tofu-ssh-mutation.sh
  run_suite "tests/scripts/dispatch-web-redeploy" bash tests/scripts/test-dispatch-web-redeploy.sh
  # Supabase advisor RLS gate (#3366). Registered HERE for the same reason as the
  # line above: nothing auto-discovers tests/scripts/. This is the harness that
  # proves the gate cannot silently pass (a 401 must not parse to a clean 0);
  # without this line that proof runs nowhere and the gate's entire value claim
  # is unverified on every PR — the exact defect the gate exists to catch.
  run_suite "tests/scripts/supabase-advisor-scan" bash tests/scripts/test-supabase-advisor-scan.sh
  # EU residency allow-set parity (#6453 review). {nbg1,fsn1,hel1} is replicated across three
  # terraform validations + the stock gate's default; nothing pinned them together, and the
  # gate's own suite overrides the value to stay hermetic, so the shipped default was asserted
  # nowhere. Drift makes the gate advise a location terraform rejects.
  run_suite "tests/scripts/eu-location-allowset-parity" bash tests/scripts/test-eu-location-allowset-parity.sh
  # betterstack-query.sh hot+archive UNION (#6288). remote() alone is the ~40-minute hot
  # window, so a hot-only query answers `--since 24h` with 40 minutes — no error, just a
  # short answer. That silently starved every soak gate built on it (#6288's needs 2h of
  # span and could never PASS). Hermetic: stubs curl, asserts SQL shape, never live rows.
  run_suite "tests/scripts/betterstack-query-archive" bash tests/scripts/test-betterstack-query-archive.sh
  # #7569 — the ingest-refusal discriminator and its cause-annotation probe. tests/scripts/ is
  # NOT auto-globbed by this runner, so an unregistered suite gates nothing, silently and
  # greenly. Both are registered here in the same commit that adds them.
  run_suite "tests/scripts/betterstack-absence-classifier" bash tests/scripts/test-betterstack-absence-classifier.sh
  run_suite "tests/scripts/betterstack-ingest-probe" bash tests/scripts/test-betterstack-ingest-probe.sh
  # #9340 / ADR-262 (2026-11-12 addendum): --pr-gated — this is the UNIT suite for
  # the followthrough probe (stubbed, never live), so its verdict is a property of
  # the closed BETTERSTACK_ROUNDTRIP_LATENCY_PATHS edge set; counted [skip] below.
  if _diff_touches --pr-gated "${BETTERSTACK_ROUNDTRIP_LATENCY_PATHS[@]}"; then
    run_suite "tests/scripts/betterstack-roundtrip-latency" bash tests/scripts/test-betterstack-roundtrip-latency.sh
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite "tests/scripts/betterstack-roundtrip-latency" "relevance" \
      "bash tests/scripts/test-betterstack-roundtrip-latency.sh"
  fi
  run_suite "tests/scripts/rule-id-regex-parity" python3 -m unittest tests.scripts.test_rule_id_regex_parity
  run_suite "tests/scripts/rule-metrics-aggregate" bash tests/scripts/test-rule-metrics-aggregate.sh
  run_suite "scripts/rule-metrics-aggregate" bash scripts/rule-metrics-aggregate.test.sh
  # #8302 / ADR-229: the offline transition classifier and the SKILL.md byte ratchet;
  # #8325: the Sharp Edges turn-measurement script. scripts/lib/incidents-roots.test.sh
  # rides the scripts/lib/*.test.sh glob; these three do not sit under a globbed
  # directory, so they are registered here explicitly. This is the
  # ratchet SUITE's only registration: lint-orphan-test-suites.sh refuses double coverage,
  # so the ci.yml step that used to run it was removed. The ratchet LINT itself runs as a
  # step in the `rule-body-lint` member block of the required `guards-ruleset` job, which is the depth-0 base it needs.
  run_suite "scripts/classify-workflow-transitions" bash scripts/classify-workflow-transitions.test.sh
  run_suite "scripts/measure-plan-sharp-edges-turns" bash scripts/measure-plan-sharp-edges-turns.test.sh
  # #8377 / ADR-235 — the regen-if-stale gate in front of the now-untracked KB index.
  # `scripts/*.test.sh` is not covered by SUITE_GLOBS (which reaches plugins/, .claude/hooks/,
  # apps/ and scripts/lib/ but never the bare scripts/ directory), so this explicit line is
  # the suite's ONLY registration. Without it it runs nowhere and gates nothing.
  run_suite "scripts/ensure-kb-index" bash scripts/ensure-kb-index.test.sh
  # THE GENERATOR AGAINST THE REAL TREE. `generate-kb-index.sh --check` used to do two jobs:
  # assert the committed index was fresh (moot once untracked) AND execute the generator over
  # the real ~9,500-file knowledge-base/ in the required `test-scripts` context. #8377 retired
  # the flag as if it did one job, and every surviving caller is `--soft` (WARN + exit 0), so a
  # regression that only manifests on real corpus content -- a frontmatter shape, a filename,
  # a collation edge -- would have been green in CI and reached the operator as "no prior art"
  # (#8384 review). Writes to a scratch dir, never the tree: this runner's boundary check
  # treats any repo write as a FATAL. Measured 3 s. Positive floors, not `-s`: a generator that
  # emitted a header and nothing else would pass an emptiness check. It is a FILE, not an
  # inline `bash -c '...'`: `--enumerate-commands` encodes each registration as one TSV row and
  # refuses an argv element containing a NEWLINE, so a multi-line inline body reds
  # battery-tag-authorship.test.sh ("refusing to classify against an empty root set").
  run_suite "scripts/generate-kb-index-live" bash scripts/generate-kb-index-live.test.sh
  run_suite "scripts/lint-skill-body-budget" bash scripts/lint-skill-body-budget.test.sh
  run_suite "tests/scripts/weakness-miner" bash tests/scripts/test-weakness-miner.sh
  run_suite "tests/scripts/audit-ruleset-bypass" bash tests/scripts/test-audit-ruleset-bypass.sh
  run_suite "tests/scripts/audit-bot-codeql-coverage" bash tests/scripts/test-audit-bot-codeql-coverage.sh
  # #7226 / ADR-237 Guard 3 (bash site): the SSH host-key pin writer shared by the CI bridge and
  # git-data-cutover.yml. tests/scripts/ is not globbed, so this line is its only registration.
  run_suite "tests/scripts/write-known-hosts" bash tests/scripts/test-write-known-hosts.sh
  # #7226: the web-1 pin capture script (refuses under CI; stubbed keyscan). scripts/*.test.sh is
  # not globbed, so this line is its only registration.
  run_suite "scripts/capture-web-1-host-key" bash scripts/capture-web-1-host-key.test.sh
  # #9151: the web-2 twin (same hermetic stub harness; cattle-host re-key semantics).
  run_suite "scripts/capture-web-2-host-key" bash scripts/capture-web-2-host-key.test.sh
  # #12867 J-a: the bastion pin capture (refuses under CI; console read stubbed; synthesized keys).
  run_suite "scripts/capture-bastion-host-key" bash scripts/capture-bastion-host-key.test.sh
  # #9151: the no-SSH ci-deploy.sh parity read (fixture-driven; no network).
  run_suite "scripts/check-deploy-script-parity" bash scripts/check-deploy-script-parity.test.sh
  # #9239 Guard 1: the revision-bump gate's own fixture matrix (synthetic
  # origin/clone per arm — untouched/introduced/bumped/same/decreased/removed/
  # decoy-comment/lib-only-watched/BASE_REF override).
  run_suite "scripts/check-backstop-revision" bash scripts/check-backstop-revision.test.sh
  run_suite "tests/commands/sync-rule-prune" bash tests/commands/test-sync-rule-prune.sh
  run_suite "tests/commands/sync-domain-model" bash tests/commands/test-sync-domain-model.sh
  # tests/commands/ is registered by these explicit lines ONLY — there is no glob here, and
  # lint-orphan-test-suites.sh's whole-repo walk is keyed on the `*.test.sh` SUFFIX, which the
  # `test-<name>.sh` convention in this directory does not carry. That linter covers the
  # directory through a SEPARATE dedicated loop (#7442) rather than through its main walk; a
  # new suite added below without a run_suite line silently never gates.
  run_suite "tests/commands/sync-producer-reachability" bash tests/commands/test-sync-producer-reachability.sh
  run_suite "tests/scripts/kb-drift-walker" bash tests/scripts/test-kb-drift-walker.sh
  # Destroy-guard counters (apply-* workflow trio). Pre-existing gap from
  # #4420 closed in #4419 — without these in CI, a PR that mutates a filter
  # to gut its clauses passes review only through CODEOWNERS approval.
  run_suite "tests/scripts/destroy-guard-counter-github" bash tests/scripts/test-destroy-guard-counter.sh
  run_suite "tests/scripts/destroy-guard-counter-sentry" bash tests/scripts/test-destroy-guard-counter-sentry.sh
  run_suite "tests/scripts/destroy-guard-counter-web-platform" bash tests/scripts/test-destroy-guard-counter-web-platform.sh
  # Pre-apply entrypoint gate (#6767 / ADR-136). Registered HERE for the same
  # reason as the destroy-guard trio above: nothing auto-discovers tests/scripts/
  # (the bash *.test.sh glob further down covers only scripts/lib/*.test.sh etc.,
  # NOT tests/scripts/test-*.sh), so an unregistered suite is an ORPHAN that gates
  # nothing. This suite proves the fail-closed gate that stands between a
  # whole-list ruleset create and a clobbered live dashboard entrypoint.
  run_suite "tests/scripts/preapply-entrypoint-gate" bash tests/scripts/test-preapply-entrypoint-gate.sh
  # host image/apply coherence preflight (AC10b) — drives the standalone preflight
  # via its test seams (no docker/network/prod write). Registered here alongside
  # the destroy-guard trio: it is the host-agnostic coherence verifier the
  # host_creates HALT's pinned-image chain names (#6575).
  run_suite "tests/scripts/host-image-coherence-preflight" bash tests/scripts/test-host-image-coherence-preflight.sh
  # #6197: inngest-host-replace scoped-recreate destroy-guard (same sourced-gate shape the
  # web2-recreate gate used before #6575 deleted it).
  run_suite "tests/scripts/inngest-host-replace-gate" bash tests/scripts/test-inngest-host-replace-gate.sh
  run_suite "tests/scripts/inngest-host-dark-gate" bash tests/scripts/test-inngest-host-dark-gate.sh
  # #6894 — ADR-142 Guard 3: the per-address plan-shape gate on the inngest-host dispatch (which
  # also creates the additive LUKS volume). Same orphan trap as above: nothing globs tests/scripts/test-*.sh.
  run_suite "tests/scripts/inngest-host-shape-gate" bash tests/scripts/test-inngest-host-shape-gate.sh
  # registry-host-replace scoped-recreate destroy-guard (5-target; preserves the zot store volume).
  run_suite "tests/scripts/registry-host-replace-gate" bash tests/scripts/test-registry-host-replace-gate.sh
  # #7542: vector-redeliver scoped-delivery gate. Unlike the -replace arms above it permits a bare
  # ["create"] as well as ["delete","create"] (a delivery, not a replace), and its no-op outcome is
  # SUCCESS rather than a refusal — so "nothing to redeliver" cannot be reported for a lone delete.
  run_suite "tests/scripts/vector-redeliver-gate" bash tests/scripts/test-vector-redeliver-gate.sh
  # #7542 WIRING (not logic), and the same split as the D10 pair below. The suite above proves the
  # gate DECIDES correctly; it cannot prove the vector_redeliver job calls it, calls it on the
  # artifact the apply consumes, or is gated on its verdict at all. It also pins the one property
  # no unit test can see: the CF Tunnel bridge must precede the plan, because the plan bakes
  # TF_VAR_ci_ssh_private_key and `apply <savedplan>` accepts no variable input. Registered
  # explicitly — nothing auto-discovers tests/scripts/ (#3366).
  run_suite "tests/scripts/vector-redeliver-wiring" bash tests/scripts/test-vector-redeliver-wiring.sh
  # registry-region-migrate destroy-guard (#6288; permits the registry's OWN store-volume replace across regions, forbids all out-of-scope destroys).
  run_suite "tests/scripts/registry-region-migrate-gate" bash tests/scripts/test-registry-region-migrate-gate.sh
  # registry-luks-recut destroy-guard (#6929). The INVERSE of registry-host-replace: it REQUIRES
  # the store volume to be replaced alongside its attachment and the host, so cloud-init meets a
  # fresh RAW device and luksFormats it. A preserved volume is the footgun that darks the
  # registry. Its suite also asserts the two gates DISAGREE on the same fixtures.
  run_suite "tests/scripts/registry-luks-recut-gate" bash tests/scripts/test-registry-luks-recut-gate.sh
  # D10 pre-destroy authorization gate (#6929 / #7277) — authorizes a destroy only on a restore
  # CI has just executed into an empty registry. Leads with a positive control.
  run_suite "tests/scripts/registry-pull-path-health" bash tests/scripts/test-registry-pull-path-health.sh
  # #7555. tests/scripts/ is NOT auto-globbed by this runner (the *.test.sh glob cannot match a
  # test-* prefix), so an unregistered suite here would run in ZERO runners, green and invisible.
  run_suite "tests/scripts/registry-replace-preflight" bash tests/scripts/test-registry-replace-preflight.sh
  # #8279. The dispatcher's derivation helper (which merged change does this run deliver, and
  # where is its verdict tracked). Same registration reason as the line above: tests/scripts/
  # is not globbed, so this explicit line is the suite's ONLY runner.
  # (#8919) The main-push duplicate-skip proof script's mutation battery. tests/scripts/
  # is NOT auto-globbed — this line is the only registration.
  run_suite "tests/scripts/main-duplicate-skip" bash tests/scripts/test-main-duplicate-skip.sh
  run_suite "tests/scripts/registry-delivery-change" bash tests/scripts/test-registry-delivery-change.sh
  # Its mutation battery (~70 s, sandboxed copies, every row asserts it landed). Committed and
  # registered rather than left in a transcript, so its kills protect something tomorrow.
  run_suite "tests/scripts/registry-delivery-change-mutation-battery" bash tests/scripts/test-registry-delivery-change-mutation-battery.sh
  # MOVED to the scripts-heavy carve-out near the end of this file (#8006): at ~860 s the
  # registry-gate-mutation-battery is the single most expensive registration in the runner,
  # so the dedicated test-scripts-heavy matrix carries it. Its
  # RELEVANCE-GATED (ADR-181) `_diff_touches` arm and provenance comment moved with it.
  # Registered explicitly, next to its D10 sibling. Nothing auto-discovers tests/scripts/: this
  # file's *.test.sh globs cannot match the `test-*` prefix, and scripts/lint-orphan-test-suites.sh
  # walks the whole repo but only for the `*.test.sh` SUFFIX, which this file does not carry. An
  # unregistered suite here runs in ZERO runners and is silent and green (#3366).
  run_suite "tests/scripts/registry-restore-from-ghcr" bash tests/scripts/test-registry-restore-from-ghcr.sh
  # D10 WIRING (not logic). The suites above prove the gate's logic; none of them proves the
  # workflow USES it. That gap is exactly how the gate shipped reading a Doppler secret which
  # exists in no config of the soleur project, aborting at PREPARE before it could reach its own
  # destroy-guard. A `run:` body is not executable by any of them, so this asserts the wiring
  # statically over both arms plus the composite action the restore leg runs inside.
  # Deliberately a separate file: the mutation battery sandboxes the D10 suite into a tree with
  # no .github/, so a workflow-reading row appended there would fail its baseline and harness_die.
  # Registered explicitly for the same reason as its neighbours — nothing auto-discovers
  # tests/scripts/ (#3366).
  run_suite "tests/scripts/registry-d10-workflow-wiring" bash tests/scripts/test-registry-d10-workflow-wiring.sh
  # D11 post-apply liveness poller (#6929) — requires a heartbeat TRANSITION, since the monitor
  # reports the dead host's residual `up` for ~90s and exposes no last_ping_at.
  run_suite "tests/scripts/registry-heartbeat-poll" bash tests/scripts/test-registry-heartbeat-poll.sh
  # (#7278) The read-only zot disk-inventory lever's two suites. Registered HERE for the same
  # reason as every line around them — nothing auto-discovers tests/scripts/, this file's
  # *.test.sh globs cannot match the `test-*` prefix, and lint-orphan-test-suites.sh's whole-repo
  # walk is keyed on that same suffix, so an unregistered suite here runs in ZERO runners while
  # looking covered.
  #
  # The FIRST is the enumerator: dedup-by-digest arithmetic against hand-computed literals, index
  # recursion, the partial/unreadable/empty-catalog verdict taxonomy, verb and egress confinement
  # measured at the wire by a recording origin, and secret masking. The number this lever exists
  # to produce is only as trustworthy as that arithmetic, and no other gate reads it.
  #
  # The SECOND is the round-trip gate, and it is separate on purpose: the pass condition was
  # deliberately extracted OUT of workflow YAML, where no test can reach it. Its primary case is
  # that a marker present with a DIFFERENT run_id must NOT pass, plus an arm requiring the gate to
  # FAIL when fed an undecoded fixture (Better Stack's `raw` column is double-encoded JSON, so a
  # bare grep silently returns nothing — a probe that can never pass, and therefore never fail).
  #
  # The workflow/composite-shape half of this feature is NOT here: it lives in
  # apps/web-platform/infra/registry-zot-inventory-workflow-guard.test.sh, which this runner
  # already covers through the CI-registered infra runner.
  run_suite "tests/scripts/zot-inventory" bash tests/scripts/test-zot-inventory.sh
  run_suite "tests/scripts/zot-inventory-assert-marker" bash tests/scripts/test-zot-inventory-assert-marker.sh
  run_suite "tests/scripts/zot-disk-sample" bash tests/scripts/test-zot-disk-sample.sh
  # (#7440) The zot CONTAINER-LOG channel's readback probe. Registered HERE for the same reason as
  # its #7278 siblings above: nothing auto-discovers tests/scripts/.
  #
  # ONLY this fixture suite belongs in this file. The shipper's own suite is an INFRA suite and its
  # registration point is its path under `apps/web-platform/infra/`, which
  # apps/web-platform/infra/run-registered-suites.sh derives by glob — adding it here instead
  # would run it in ZERO runners (#3366), silent and green.
  #
  # The probe is INERT UNTIL DISPATCHED (the registry host is cloud-init-only, so merging applies
  # nothing), which makes every one of its arms a false-green candidate: a probe that can never PASS
  # is indistinguishable from one correctly reporting a not-yet. Its highest-value case is the
  # FALSE-GREEN — a window holding nothing but SOLEUR_ZOT_DISK heartbeat rows whose zot_last_err
  # echoes `zotregistry.dev` must NOT pass. That is not hypothetical: it is the state production is
  # in right now, where a bare grep for that string returns 53 rows over 6h and every one is an echo.
  run_suite "tests/scripts/zot-log-channel-probe" bash tests/scripts/test-zot-log-channel-probe.sh
  # git-data-host-replace scoped-recreate destroy-guard (#6242; 5-target, preserves BOTH data volumes + LUKS passphrase by omission).
  run_suite "tests/scripts/git-data-host-replace-gate" bash tests/scripts/test-git-data-host-replace-gate.sh
  run_suite "tests/scripts/git-data-wipe-wedge" bash tests/scripts/test-git-data-wipe-wedge.sh
  # git-data root-key create-gate arm (#8189, ADR-220, Guard 4), sourced by the replace and birth gates.
  run_suite "tests/scripts/git-data-root-key-arm" bash tests/scripts/test-git-data-root-key-arm.sh
  run_suite "tests/scripts/git-data-root-token-census" bash tests/scripts/test-git-data-root-token-census.sh
  run_suite "tests/scripts/infra-privileged-tier-census" bash tests/scripts/test-infra-privileged-tier-census.sh
  # #12158 (D2-2), #14331: the standing write relay — text pins of its contract, and its behaviour under strict
  # stubs (Tier-B state read, refusals before any write, stdin delivery to the environment secret).
  run_suite "tests/scripts/relay-inngest-write-token-12158" bash tests/scripts/test-relay-inngest-write-token-12158.sh
  # Sole-copy LUKS Guard 1 (#9927 item 10, ADR-282): registered HERE so a red Guard 1 blocks merge through the required `test` context
  # (test-scripts). Also covered by the infra runner glob (deploy-script-tests), hence its DOUBLE_COVERED_ACK entry in
  # scripts/lint-orphan-test-suites.sh; the G2f pin in plugins/soleur/test/terraform-target-parity.test.ts (test-bun leg) keeps this line from being dropped.
  run_suite "apps/web-platform/infra/inngest-luks-sole-copy" bash apps/web-platform/infra/inngest-luks-sole-copy.test.sh
  # G1 (#9294): the deploy-channel trio census and its expiring (file, name) baseline.
  run_suite "tests/scripts/trio-baseline-census" bash tests/scripts/test-trio-baseline-census.sh
  # #11294: the random_* id redaction filter that keeps a random_id's key bytes out of every public terraform log, issue and comment.
  run_suite "tests/scripts/tf-redact-random-ids" bash tests/scripts/test-tf-redact-random-ids.sh
  # #14331 Guard 1 (no value reaches the PR plan comment): the rows that need no Terraform, registered HERE so they
  # block merge through the required `test` context. The full suite, which needs Terraform, runs in infra-validation.yml
  # (deploy-script-tests), hence its DOUBLE_COVERED_ACK entry in scripts/lint-orphan-test-suites.sh.
  run_suite "apps/web-platform/infra/pr-stateless-plan-projection" bash apps/web-platform/infra/pr-stateless-plan.test.sh --projection-only
  # #10664 (ADR-241 D4): no doppler secrets-get read of the read/write Hetzner credential anywhere —
  # zero-tolerance since #9755 retired the op=backup allowlist entry (the Hetzner read-only-token no-fallback scan, scripts/lint-hcloud-token-readonly-no-fallback.sh, #10664, ADR-241 D4, driven
  # against synthetic fixtures and the real tree by this suite). Registered HERE because nothing
  # auto-discovers tests/scripts/.
  run_suite "tests/scripts/hcloud-token-readonly-no-fallback-scan" bash tests/scripts/test-hcloud-token-readonly-no-fallback-scan.sh
  # G1 PR-2 (#9294): the deploy Access token is forgotten from state (removed block), never destroyed.
  run_suite "tests/scripts/deploy-access-token-forget" bash tests/scripts/test-deploy-access-token-forget.sh
  # apply-github-infra.yml::apply soleur-infra token shape (#9360): the third consumer of the
  # mint composite gets the shape rows its two siblings carry. tests/scripts/ is not
  # auto-discovered, so this line IS the registration.
  run_suite "tests/scripts/apply-github-infra-mint-shape" bash tests/scripts/test-apply-github-infra-mint-shape.sh
  # workspaces-luks-cutover FIRST-PROVISION destroy-guard (#6604). Permits the +create of the
  # five #6593-authored workspaces_luks resources; ABORTs any touch of the live plaintext
  # /mnt/data volume/attachment or the web-1 server, any passphrase re-mint, any destroy/forget,
  # or anything out of scope. Registered HERE — nothing auto-discovers tests/scripts/.
  run_suite "tests/scripts/workspaces-luks-cutover-gate" bash tests/scripts/test-workspaces-luks-cutover-gate.sh
  run_suite "tests/scripts/workspaces-luks-recut-gate" bash tests/scripts/test-workspaces-luks-recut-gate.sh
  # web-host BIRTH gate (#6730) — the INVERSE of web2-retire-gate: requires exactly one
  # hcloud_server create, matching the dispatched host key, with zero destroys. It is the
  # only check on the one route granted the host_creates capability (a new dispatch job
  # inherits nothing from the per-PR apply's inline HALT), so every arm is load-bearing and
  # the suite mutation-proves each one. Registered HERE — nothing auto-discovers tests/scripts/.
  run_suite "tests/scripts/web-host-birth-gate" bash tests/scripts/test-web-host-birth-gate.sh
  # web-host REPLACE gate (#6969) — the SIBLING of the birth gate above and its opposite by
  # contract: exactly one delete+create of the dispatched host, both volume families and the
  # LUKS passphrase preserved by omission, plus positive requirements on the NIC, the volume
  # attachment and the fleet firewall re-attachment. Same "a new dispatch job inherits
  # nothing" reasoning, so the same mutation battery. Registered HERE for the same reason the
  # line above says — nothing auto-discovers tests/scripts/, and an unregistered suite is
  # silent AND green.
  run_suite "tests/scripts/web-host-replace-gate" bash tests/scripts/test-web-host-replace-gate.sh
  run_suite "tests/scripts/destroy-guard-regex-parity" bash tests/scripts/test-destroy-guard-regex-parity.sh
  run_suite "tests/scripts/destroy-guard-sentry-scope-guard" bash tests/scripts/test-destroy-guard-sentry-scope-guard.sh
  run_suite "tests/scripts/tenant-integration-gate-verdict" bash tests/scripts/test-tenant-integration-gate-verdict.sh
  # #7964 — the cross-ref dev-Supabase advisory mutex. Registered HERE for the
  # same reason: nothing under tests/scripts/ is auto-discovered, and an
  # unregistered mutex suite is silent AND green while the banners it pins
  # decide whether a contended run proceeds visibly or silently.
  run_suite "tests/scripts/dev-suite-mutex" bash tests/scripts/test-dev-suite-mutex.sh
  # The wiring gate is a separate suite for the same reason the D10 wiring
  # gate is separate: the unit suite stubs psql and cannot see YAML — only
  # this file asserts the workflow actually wires acquire/release/anchors.
  run_suite "tests/scripts/dev-suite-mutex-wiring" bash tests/scripts/test-dev-suite-mutex-wiring.sh
  # Same wiring-gate shape for the shared dev-Doppler boundary script
  # (#9947): three workflows consume it, and a consumer that drops the call
  # fails silently — dev writes would run unasserted.
  run_suite "tests/scripts/assert-dev-doppler-scope-wiring" bash tests/scripts/test-assert-dev-doppler-scope-wiring.sh
  # #8203 — the fail-closed verdict of the `vendor-pin-required` aggregator
  # (#5585 pattern instance #3). Registered HERE for the same reason: nothing
  # under tests/scripts/ is auto-discovered, and an unregistered verdict suite
  # is silent AND green while the allow-list it pins decides whether the #8181
  # NOTICE binding actually gates merges.
  run_suite "tests/scripts/vendor-pin-gate-verdict" bash tests/scripts/test-vendor-pin-gate-verdict.sh
  # #6589 — the Sentry full-root delete path. These three gate the contract that
  # makes `terraform destroy` reachable at all for infra/sentry/**: the absence of
  # address-scoping in the apply (the #6074/#4929 root cause), the fail-closed
  # aggregator verdict, and the squash-body emulation that decides whether a
  # pre-staged [ack-destroy] will actually reach the merge commit.
  run_suite "tests/scripts/sentry-destroy-counts" bash tests/scripts/test-sentry-destroy-counts.sh
  run_suite "tests/scripts/sentry-full-root-apply" bash tests/scripts/test-sentry-full-root-apply.sh
  run_suite "tests/scripts/sentry-destroy-gate-verdict" bash tests/scripts/test-sentry-destroy-gate-verdict.sh
  run_suite "tests/scripts/sentry-squash-ack-detect" bash tests/scripts/test-sentry-squash-ack-detect.sh
  # #12971 — the rundevoo.run destroy-guard set: full-root delete/forget
  # counting, the fail-closed aggregator verdict, the squash-body emulation,
  # and the whole-list DNS set-equality probe (the only mechanism that sees
  # out-of-band-added records; nothing under tests/scripts/ is auto-discovered).
  run_suite "tests/scripts/destroy-guard-counter-rundevoo" bash tests/scripts/test-destroy-guard-counter-rundevoo.sh
  run_suite "tests/scripts/rundevoo-destroy-gate-verdict" bash tests/scripts/test-rundevoo-destroy-gate-verdict.sh
  # #14320 — structural pins for the three single-job, step-gated required
  # checks (sentry/rundevoo/vendor-pin): exact guard, verdict env/run and
  # checkout pins, an executed verdict row, and a mutation self-test. Offline.
  run_suite "tests/scripts/single-job-required-gates" bash tests/scripts/test-single-job-required-gates.sh
  run_suite "tests/scripts/rundevoo-squash-ack-detect" bash tests/scripts/test-rundevoo-squash-ack-detect.sh
  run_suite "tests/scripts/rundevoo-dns-set-equality" bash tests/scripts/test-rundevoo-dns-set-equality.sh
  run_suite "tests/scripts/soleur-ai-dnssec-drift" bash tests/scripts/test-soleur-ai-dnssec-drift.sh
  run_suite "tests/scripts/sentry-create-gate" bash tests/scripts/test-sentry-create-gate.sh
  # #7650 Phase 2 — Guard A (create protection, now wired into BOTH workflow jobs)
  # and Guard B (the forget<->import bijection) for the sentry_alert adoption.
  # Registered HERE for the reason the neighbouring comments give and this suite
  # makes acute: nothing under tests/scripts/ is auto-discovered, and the guards
  # this suite covers are the only things standing between a one-character edit
  # and 27 live paging rules — including the GDPR Art. 33 breach alert — being
  # orphaned or duplicated. An unregistered suite here would read as green
  # forever while asserting nothing.
  run_suite "tests/scripts/sentry-alert-adoption-guards" bash tests/scripts/test-sentry-alert-adoption-guards.sh
  run_suite "tests/scripts/sentry-ac17-derived-counts" bash tests/scripts/test-sentry-ac17-derived-counts.sh
  # #7650 §2.9 — the live-fidelity probe. A fidelity probe compares a document to
  # itself for a living, and its degenerate implementation (return PASS) satisfies
  # every happy-path test anyone writes. This suite is one row per DRIFT CLASS the
  # probe's header claims to detect, so the claim is checked rather than asserted.
  # Hermetic: the live GET is replaced by SENTRY_FIXTURE_RULES throughout.
  # #9340 / ADR-262 (2026-11-12 addendum): --pr-gated — fixture-driven despite the
  # "live" in its name, so its verdict is a property of the closed
  # SENTRY_ALERT_LIVE_FIDELITY_PATHS edge set; counted [skip] below.
  if _diff_touches --pr-gated "${SENTRY_ALERT_LIVE_FIDELITY_PATHS[@]}"; then
    run_suite "tests/scripts/sentry-alert-live-fidelity" bash tests/scripts/test-sentry-alert-live-fidelity.sh
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite "tests/scripts/sentry-alert-live-fidelity" "relevance" \
      "bash tests/scripts/test-sentry-alert-live-fidelity.sh"
  fi
  # (#7843) The argv-bearer sweep's CONVERSION BATTERY (Guard 2). Registered HERE for the
  # reason every line around it is: nothing auto-discovers tests/scripts/, and the orphan
  # linter's producer is `*.test.sh`. Hermetic: a PATH-shim curl, synthesized tokens, no
  # network, no Doppler. Its rows are keyed off the Rule E baseline, so each probe
  # conversion flips the same rows from "argv bearer present (known)" to the full contract.
  run_suite "tests/scripts/argv-bearer-sweep" bash tests/scripts/test-argv-bearer-sweep.sh
  # #8050 — the PR-time reference gate and the `tf`/`reference` sides of the
  # projection module. The probe's reference is projected from the Terraform
  # plan; the committed copy the daily job reads is held equal to the plan by
  # this gate. G0 is the positive control; every mutation row asserts its own
  # literal, so "the gate always exits 1" cannot pass as coverage. Hermetic:
  # synthesized two-rule plan, no Terraform, no credentials.
  run_suite "tests/scripts/sentry-alert-reference-gate" bash tests/scripts/test-sentry-alert-reference-gate.sh
  # The drift workflow's VERDICT BRANCHING, extracted from the shipped YAML and
  # executed — never restated. Two of its three outcomes are silent when wrong: a
  # verdict that files nothing looks like a clean run, and a wrongly-closed issue
  # looks like a fixed one. Neither is visible in a green workflow list.
  run_suite "tests/scripts/sentry-alert-drift-workflow" bash tests/scripts/test-sentry-alert-drift-workflow.sh
  # Class D (live monitor with no .tf block) is the delete path's other half: the
  # full-root apply can only reclaim a monitor the config once declared. Its whole
  # value is the non-zero exit — registered here because nothing auto-discovers
  # tests/scripts/, and an unregistered suite would leave the gate's fail-closed
  # claim asserted nowhere.
  run_suite "tests/scripts/sentry-monitors-audit-class-d" bash tests/scripts/test-sentry-monitors-audit-class-d.sh
  # md->Slack-mrkdwn converter (scripts/md-to-mrkdwn.mjs). Runs under stock
  # ubuntu-latest node (no setup-node — same bare-`node` precedent as
  # secret-scan.yml). node --test ships in Node >=18.
  run_suite "scripts/md-to-mrkdwn" node --test scripts/md-to-mrkdwn.test.mjs
  # Gitleaks-allowlist parser harness (#7402). It shells out to `node` for the parser under
  # test, so it sits beside md-to-mrkdwn above under the same stock-node precedent rather than
  # in the bun shard. It ran in ZERO runners until now: `apps/web-platform/test/` is under no
  # glob in this file and appears in no workflow step, which is exactly the shape the widened
  # scripts/lint-orphan-test-suites.sh walk exists to surface. Measured 0.8 s, 18 assertions.
  run_suite "apps/web-platform/test/parse-gitleaks-allowlists" bash apps/web-platform/test/__synthesized__/parse-gitleaks-allowlists.test.sh
  # Board-status mapper (#7402). #7402's body claims board-status-sync.yml runs this suite;
  # that is REFUTED — the workflow runs scripts/board/set-board-status.sh, the SCRIPT, and
  # names the .test.sh nowhere. `scripts/board/` is covered by no glob here, so this explicit
  # line is the suite's only registration anywhere. Mocks `gh` on PATH; needs no token.
  run_suite "scripts/board/set-board-status" bash scripts/board/set-board-status.test.sh

  # EXPLICIT, because no glob in this file reaches it. The suite extracts the
  # `run:` bodies out of the two skill-security-scan workflows and EXECUTES them
  # under the shell GitHub Actions uses, so it is the only thing in the repo that
  # can tell "the gate blocked this input" from "the gate never looked" (#7629).
  run_suite "scripts/skill-security-scan-step-body" bash scripts/skill-security-scan-step-body.test.sh

  # EXPLICIT: scripts/followthroughs/ is covered by no glob here. (One further
  # companion from that directory, ccla-representative-icla-7922, is registered
  # in the `webplat` shard instead — it needs tsx, which this shard lacks.)
  # Drives the T5
  # skip-persistence probe against nine fixture samples through a fake `gh`,
  # with fixtures padded past the 64 KiB pipe buffer so the SIGPIPE race the
  # probe was losing matches to is actually reachable (#7574).
  run_suite "scripts/followthroughs/t5-skip-persistence-bound-7510" bash scripts/followthroughs/t5-skip-persistence-bound-7510.test.sh
  # The rehearsal skip monitor keeps its consecutive-TRANSIENT counter in a workflow artifact
  # (the Actions cache was evicted daily). This suite drives the fetch/seal/assert script with a
  # fake `gh` and parses the monitor workflow's wiring; explicit run_suite, scripts/*.test.sh is
  # covered by no glob here.
  run_suite "scripts/monitor-streak-state" bash scripts/monitor-streak-state.test.sh
  # #9168: the Supabase Postgres-hang restart classifier — the single verdict
  # chokepoint for scheduled-supabase-watchdog.yml (signature + corroboration +
  # sentinel-ledger restart gate). Explicit run_suite — scripts/*.test.sh is
  # covered by no glob here. Registered LAST in the block deliberately: the
  # positional (non-manifest) shard fallback keys leg membership on
  # registration ordinal, so an end-of-block insert is the only insertion that
  # shifts no existing suite's parity (scripts/test-all-affected.test.sh s1/s2
  # measured ran=0 when a mid-block insert flipped leg assignment).
  run_suite "scripts/supabase-watchdog-classify" bash scripts/supabase-watchdog-classify.test.sh
  # (#9307) the dropped-consumer ratchet behind the always-on demotions: every registered suite
  # that reads knowledge-base/ must be always-on or carry an edge covering the read. Registered
  # explicitly for the reason its neighbours state (no `scripts/*.test.sh` glob; it was a
  # never-run suite until the orphan census said so) and LAST in the block for the same
  # ordinal-parity reason as the watchdog classifier above. Its cost is one `--print-selection`
  # walk, so its edge set is declared in the declarations lib AND it is hedged always-on there (its read set is
  # the registration corpus itself; ADR-242 decision 19). The declared array stays for pre-push-ratchet-lane arm 21.
  run_suite "scripts/test-affected-kb-consumers" bash scripts/test-affected-kb-consumers.test.sh
  # #9323 soak probe's own contract suite (fake gh): exit-code semantics 0/1/2/3/78. EXPLICIT, because
  # scripts/followthroughs/ is covered by no glob here.
  run_suite "scripts/followthroughs/pr-battery-gate-saving-9323" bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh
  # ADR-262 Guard 1: the pull_request gate over the fifteen self-test mutation batteries. Explicit run_suite
  # (scripts/*.test.sh is covered by no glob here), classified ALWAYS_ON (it is a runner-SUT property
  # suite), and registered at the end of the block for the positional-shard reason stated just above.
  run_suite "scripts/test-all-pr-battery-gate" bash scripts/test-all-pr-battery-gate.test.sh
  # (#9307) the affected pre-pass derive and the selection-identity bench's compare logic. Explicit
  # run_suite (no glob covers scripts/*.test.sh), appended at the END of the block so no earlier
  # registration's ordinal moves (the positional shard fallback keys on it; abd29f4bcf). Its edge set is
  # declared in the declarations lib.
  run_suite "scripts/test-affected-derive" bash scripts/test-affected-derive.test.sh
  # #9400: the pre-push ratchet lane's own Guard Contract battery (member-table
  # parity, merged-tree dispatch, degrade/abort arms, scrub parity). Explicit
  # run_suite for the same no-`scripts/*.test.sh`-glob reason; registered LAST in
  # the block so no existing suite's positional-shard leg shifts. Declared edge
  # set (not always-on): the members the lane invokes plus its own pair.
  run_suite "scripts/pre-push-ratchet-lane" bash scripts/pre-push-ratchet-lane.test.sh
  # (#9307 PR-B) the committed read recorder's verdict function and live reader. Appended LAST in the
  # block for the same positional-shard reason; its manifest row comes from the shard regeneration.
  run_suite "scripts/audit-suite-reads" bash scripts/audit-suite-reads.test.sh
  # #9387: exit-code harness for the notify-only date probe (2 = NOT YET, 5 = ACTION REQUIRED, 3 = cannot
  # establish; never 0 or 1, which would close the tracker or read as FAIL). Explicit run_suite because
  # scripts/followthroughs/ matches no SUITE_GLOBS entry; appended LAST in the block so no earlier
  # registration's positional-shard ordinal moves. Its manifest rows come from the shard regeneration.
  run_suite "scripts/followthroughs/tty-ack-migration-9387" bash scripts/followthroughs/tty-ack-migration-9387.test.sh
  # #9727 (ADR-276 S1): the hosted-runner demand census (golden totals, the C1/C2/non-vacuity self-checks and
  # a gh-shim round trip over a committed fixture; offline). Explicit run_suite because scripts/*.test.sh is
  # covered by no glob here; appended LAST in the block so no earlier registration's positional-shard ordinal
  # moves. Its manifest rows come from the shard regeneration.
  run_suite "scripts/ci-demand-census" bash scripts/ci-demand-census.test.sh
  # #9727: the secret-scan smoke path gate. Extracts the smoke-relevance step body from secret-scan.yml and
  # EXECUTES it under the Actions shell (the smoke-tests `if:` is pinned by exact string equality, not evaluated),
  # so it is what separates "the gate skipped smoke correctly" from "the gate never looked". Same
  # explicit-registration and LAST-in-block reasons as above.
  run_suite "scripts/secret-scan-smoke-gate" bash scripts/secret-scan-smoke-gate.test.sh
  # The bench's own --self-test (#9823), run ONCE as a subprocess under a hostile environment (NO_PARAPHRASE=1,
  # an exported key, CURL_BIN, GIT_DIR, a quote-laden TMPDIR). Nothing ran that self-test in CI, so it sat red for 18 days
  # (2026-09-20 to 2026-10-08) and a caller's environment could change its verdict. Explicit run_suite
  # because scripts/*.test.sh is covered by no glob here; appended LAST in the block so no earlier
  # registration's positional-shard ordinal moves. Its manifest rows come from the shard regeneration.
  run_suite "scripts/learning-retrieval-bench" bash scripts/learning-retrieval-bench.test.sh
  # #9512 (ADR-276 S2): the push-dedupe proof. Extracts the proof step body from ci.yml and EXECUTES it under the
  # Actions shell against a gh shim, and pins the eight gated conditions, the `test` aggregator and the wrapper.
  # Same explicit-registration and LAST-in-block reasons as above.
  run_suite "scripts/ci-push-dedupe" bash scripts/ci-push-dedupe.test.sh
  # #9512: the push-dedupe soak probe's exit-code contract (a fake gh, an injected clock, and mutation rows over
  # copies of the probe). Same explicit-registration and LAST-in-block reasons as above.
  run_suite "scripts/followthroughs/ci-push-dedupe-soak-9512" bash scripts/followthroughs/ci-push-dedupe-soak-9512.test.sh
  # #9728 (ADR-276 S3): the draft-light proof. Extracts the draft-light step body, the four gated conditions and the
  # test aggregator's draft arm from ci.yml and EXECUTES them under the Actions shell; mutation rows over copies.
  # Same explicit-registration and LAST-in-block reasons as above.
  run_suite "scripts/ci-draft-light" bash scripts/ci-draft-light.test.sh
  # (#9812) the derive cache lib and the runner's recording/dispatch instrumentation. Explicit
  # run_suite for the same no-`scripts/*.test.sh`-glob reason; appended LAST in the block so no
  # earlier registration's positional-shard ordinal moves. Declared edge set, not always-on.
  run_suite "scripts/test-affected-derive-cache" bash scripts/test-affected-derive-cache.test.sh
  # #7530 (PR 10320): the clientIP-alert post-merge probe's exit-code contract (same stubs, plus the SQL the
  # probe sends compared against the committed betterstack-logs-alerts.tf text, and a no-address-in-output
  # assertion on every run). Same explicit-registration and LAST-in-block reasons as above.
  run_suite "scripts/followthroughs/registry-clientip-alert-7530" bash scripts/followthroughs/registry-clientip-alert-7530.test.sh
  # Code-quality follow-up watchers (code-quality-followups-watch.yml): notify-once, read-only apart from one issue
  # comment per tracker. Explicit registration (scripts/*.test.sh is not auto-globbed); appended LAST in the block.
  run_suite "scripts/watch-code-quality-reeval-9730" bash scripts/watch-code-quality-reeval-9730.test.sh
  run_suite "scripts/watch-lint-ratchet-reeval-10515" bash scripts/watch-lint-ratchet-reeval-10515.test.sh
  run_suite "scripts/watch-brand-hex-triggers-11177" bash scripts/watch-brand-hex-triggers-11177.test.sh
  run_suite "scripts/watch-shard-balance-11564" bash scripts/watch-shard-balance-11564.test.sh
  run_suite "scripts/watch-wallclock-p90-11774" bash scripts/watch-wallclock-p90-11774.test.sh
  # #12156 (ADR-276 amendment): the oracle-lane driver EXECUTED (fixture-diff battery over the real driver, the
  # surface/exclusion/extent mutation rows, output-grammar pins, the lock and fail-closed defaults, and the
  # manifest↔registration parity assertion). Same explicit-registration and LAST-in-block reasons as above.
  # Declared edge set, not always-on.
  run_suite "scripts/ci-oracle-lane" bash scripts/ci-oracle-lane.test.sh
  # #12089 review: the umbrella-aggregate parity lint — for each umbrella job
  # (guards-ruleset, guards-advisory in ci.yml; quality-guards, quality-advisory
  # in pr-quality-guards.yml; secret-guards in secret-scan.yml) asserts every
  # `- id:` member step appears in exactly one `member(...)` call in the
  # aggregate run block, every member `if:` carries `!cancelled()`, and an
  # `aggregate` step exists. Live lint (no .test.sh wrapper); appended LAST in
  # the block so no earlier registration's positional-shard ordinal moves.
  run_suite "scripts/lint-umbrella-aggregate" bash scripts/lint-umbrella-aggregate.sh
  # #10859 (PR3b, ADR-276 ruling (a) of 2026-11-06): the oracle-review-required driver EXECUTED (stub gh/git
  # battery over the real driver — bound-approval, author, stale-SHA, member-enumeration and fail-closed rows,
  # a mutation battery on the binding/latest-run/missing axes, and the cla-verify enumeration parity pin).
  # Same explicit-registration and LAST-in-block reasons as above. Declared edge set, not always-on.
  run_suite "scripts/ci-oracle-review" bash scripts/ci-oracle-review.test.sh
  # #12396: the parked-hold member step of secret-guards, EXECUTED under a stubbed gh (live label read, fail-closed rows,
  # the workflow run: block under the runner shell, mutation rows). Declared edge set, not always-on.
  run_suite "scripts/ci-parked-hold" bash scripts/ci-parked-hold.test.sh
  # #13123: the kb-archive member step of guards-ruleset, EXECUTED over synthesized repositories and compared with the real
  # hook (census parity, fail-closed and label arms, wiring pins, mutation rows). Declared edge set, not always-on.
  run_suite "scripts/ci-kb-archive-gate" bash scripts/ci-kb-archive-gate.test.sh
  # #12429: the credential-free pre-flag counts helper, EXECUTED against a stubbed fetch (key validation, jq -e parse,
  # fail-closed rows, mutants). Declared edge set, not always-on.
  run_suite "scripts/legal-acceptance-counts" bash scripts/legal-acceptance-counts.test.sh
  # #12269 (lever E): exit-code harness for the merge-queue max_entries_to_build soak probe —
  # both tf-value arms, the real 8-col wallclock tracker schema (seconds), the Report-refreshed
  # postdate check, and the churn signal. Registered EXPLICITLY (scripts/followthroughs/*.test.sh
  # is not in SUITE_GLOBS). Its exit code drives the sweeper's keep/revert verdict on #12269, so a
  # vacuous PASS must redden CI.
  run_suite "scripts/followthroughs/mq-lever-e-verdict-12269" bash scripts/followthroughs/mq-lever-e-verdict-12269.test.sh
  # #12587: exit-code + contamination harness for the placement_decision split soak probe.
  # Registered EXPLICITLY (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Its exit
  # code decides whether the sweeper closes #12587, so the two reverted-field arms the suite
  # mutation-proves — SYSLOG_IDENTIFIER isolation (the rotating container short ID under
  # untagged docker journald) and .message extraction (quotation/deprecation text, never the
  # pino payload) — must redden CI rather than reopen a never-firing verdict.
  run_suite "scripts/followthroughs/placement-decision-forward-9137" bash scripts/followthroughs/placement-decision-forward-9137.test.sh
  # #12348: the advisory-id/safe-status pairing lint (ADR-322). The unit suite (in-process matrix, CLI rows
  # against temp repos, mutants graded by their named killer) and the -live scan of every knowledge-base/
  # index entry. The -live row is always-on and the unit row is edge-selected on its read set
  # (its edge array is in scripts/lib/test-affected-paths.sh); their shard legs are manifest rows
  # in scripts/suite-shard-legs.tsv. The -live row runs under `python3 -I` like the CI member step.
  run_suite "scripts/lint-cve-safe-status" bash scripts/lint-cve-safe-status.test.sh
  # #12626: exit-code harness for the scheduled main-health-monitor mutation-leg confirmation probe
  # (>=2 post-merge soleur-ai[bot] workflow_dispatch runs, each carrying all three
  # test-webplat-mutations legs green). Registered EXPLICITLY
  # (scripts/followthroughs/*.test.sh is not in SUITE_GLOBS). Seated near the block tail: the G2-anchor
  # grammar admits no anchor after a `python3 -I` argv, so the -live line below must stay last.
  # Its exit code decides whether the sweeper closes the #12626 follow-through tracker, so a
  # vacuous PASS must redden CI.
  run_suite "scripts/followthroughs/main-health-monitor-mutations-12626" bash scripts/followthroughs/main-health-monitor-mutations-12626.test.sh
  # #9172: exit-code harness for the notify-only archive-kb-staged-rename-9136 probe (5 = ACTION
  # REQUIRED, 2 = NOT YET, 3 = CANNOT ESTABLISH, 78 = xtrace; never 0 or 1, which would close the
  # tracker or read as FAIL). Explicit because scripts/followthroughs/*.test.sh is not in SUITE_GLOBS;
  # seated just above the -live line, which must stay last. Its manifest rows come from the shard
  # regeneration.
  run_suite "scripts/followthroughs/archive-kb-staged-rename-9136" bash scripts/followthroughs/archive-kb-staged-rename-9136.test.sh
  # #13311 / ADR-337 Stage 3: 72h hosted KB semantic OOM soak grader (Better Stack + Sentry).
  run_suite "scripts/followthroughs/kb-semantic-oom-soak-13311" bash scripts/followthroughs/kb-semantic-oom-soak-13311.test.sh
  # #14844: the watch on Claude 5.6 after the swap (Better Stack + Sentry).
  run_suite "scripts/followthroughs/claude-5-6-watch-14844" bash scripts/followthroughs/claude-5-6-watch-14844.test.sh
  # #12668: the 24-hour status probe of the read-only shell token. EXPLICIT for the same reason.
  run_suite "scripts/followthroughs/readonly-shell-token-12668" bash scripts/followthroughs/readonly-shell-token-12668.test.sh
  # #13471 / #13473: exit-code harness for notify-only soleur-repo-owner-13473 probe ({2,3,5,78}; never 0/1).
  run_suite "scripts/followthroughs/soleur-repo-owner-13473" bash scripts/followthroughs/soleur-repo-owner-13473.test.sh
  # #13762 retro: Guard 2 battery for the workflow-consumer selector (the ratchet lane's workflow-consumers
  # member). Explicit (no scripts/*.test.sh glob); seated just above the -live line, which must stay last.
  run_suite "scripts/workflow-consumer-suites" bash scripts/workflow-consumer-suites.test.sh
  # #13882: post-merge 5-run merge_group fast-tier budget probe for debug-probe-residue.test.sh.
  run_suite "scripts/followthroughs/debug-probe-residue-budget-13882" bash scripts/followthroughs/debug-probe-residue-budget-13882.test.sh
  run_suite "scripts/followthroughs/soleur-ai-dnssec-12982" bash scripts/followthroughs/soleur-ai-dnssec-12982.test.sh
  # #14041: required-check latency decomposition instrument (epic #11556).
  run_suite "scripts/decompose-check-latency-14041" bash scripts/decompose-check-latency-14041.test.sh
  # #14404 Stage-2 PR C (W41 + W18): independent telemetry dead-man scripts and external-sink
  # quota monitor. Explicit run_suite — scripts/*.test.sh is not auto-globbed here; seated at
  # the block tail just above the final `python3 -I` line so downstream ordinals do not shift.
  run_suite "scripts/opencode-telemetry-deadman" bash scripts/opencode-telemetry-deadman.test.sh
  run_suite "scripts/opencode-telemetry-quota-monitor" bash scripts/opencode-telemetry-quota-monitor.test.sh
  run_suite "scripts/lint-cve-safe-status-live" python3 -I scripts/lint-cve-safe-status.py
  
fi

# Named bun-test entries — bun shard.
if want_bun; then
  run_suite "test/content-publisher" bun test test/content-publisher.test.ts
  run_suite "test/x-community" bun test test/x-community.test.ts
  run_suite "test/linkedin-community" bun test test/linkedin-community.test.ts
  run_suite "test/pre-merge-rebase" bun test test/pre-merge-rebase.test.ts
  # keyward Worker + Durable Object (#13620, ADR-341): Guard 1 and the in-memory DO runtime. Dependency-free
  # (no package lock), so the bun shard's toolchain is all it needs. Guard 3 (apps/keyward/infra/main.test.sh)
  # is registered in the scripts shard below as `--guard3-only`; its terraform half runs in infra-validation.yml.
  run_suite "apps/keyward/worker" bun test apps/keyward/worker/
  run_suite "apps/factory-orchestrator/worker" bun test apps/factory-orchestrator/worker/
  run_suite "apps/factory-runner" bun test apps/factory-runner/
  # keyward-host (#13762, ADR-341 slice B): the git-data host's Go client. go vet, go mod verify and go test
  # (canonical parity and the policy.js oracle need bun, hence this shard); build.test.sh (build.sh refusals,
  # one --check build, test.sh's tool gates) is its own registration. Both fail closed under CI without go;
  # ci.yml test-bun and main-health-monitor's bun leg run actions/setup-go.
  run_suite "apps/keyward/host" bash apps/keyward/host/test.sh
  run_suite "apps/keyward/host/build.test.sh" bash apps/keyward/host/build.test.sh
fi

# Vitest in apps/web-platform — webplat shard.
# VITEST_SHARD (e.g., "1/2") is forwarded to vitest --shard for matrix sharding
# in CI. When unset, vitest runs all files. The empty-string suppression via
# ${VAR:+...} keeps local invocation byte-identical.
#
# VITEST_SHARD is passed via env: to the inner bash so the inner shell expands
# it under its own quoting (single-quoted outer, double-quoted inner). This
# blocks shell-injection if a caller ever sets VITEST_SHARD to a value
# containing `;` or `$(…)`. The matrix literal in ci.yml is always `K/N`
# today, but the script is a public surface — defense in depth.
#
# Split into two suites (#7498) so the app-local half can be DECLINED on a diff
# that touches nothing in the app, while the repo-wide half still runs.
#
#   repo-wide  — subject is the repository (plugin scripts, workflow YAML, the
#                knowledge base). NEVER gated: these exist to catch drift in
#                exactly the diffs that touch no app file, so gating them would
#                decline them on the commits they guard.
#   unit +     — subject is the app. Gated on apps/web-platform/.
#   component
#
# 42 of the last 80 commits on origin/main (52%; 96/200 over 200) touch no
# apps/web-platform file, so the decline is the common case rather than an edge.
# The split is safe only because test/repo-wide-containment.test.ts proves no
# gated suite reads outside the app — without it a new repo-reading test would
# land in the gated project and be silently declined. That guard runs in the
# repo-wide project, so it is never gated by the thing it guards.
if want_webplat; then
  # --- Precondition: apps/web-platform deps present (#2398 arm of #8580) -----
  #
  # Every suite in this arm resolves a binary out of the app's install — the
  # vitest projects via `npm run test:ci`, and ccla-add plus its followthroughs
  # companion via `apps/web-platform/node_modules/.bin/tsx` (see the registration
  # comments below). With the app's node_modules absent, the arm does not fail
  # here — it fails DEEP, well inside the suite, as `vitest: not found` (#2398's
  # exact report), after the suite's own setup has already run. So the check
  # runs FIRST, at arm entry, and names the deterministic recovery.
  #
  # Three alternatives considered and rejected:
  #   * skip_suite — this runner is a gate; a declined webplat arm reports
  #     green-shaped output over coverage it never obtained (the ADR-181
  #     vacuity class). An unmet precondition is a REFUSAL, not a decline.
  #   * a sibling worktree's vitest — vitest.config.ts imports resolve
  #     against THIS checkout's tree, never the sibling's node_modules, so a
  #     borrowed binary still dies on config imports. Only an install in this
  #     worktree satisfies the arm.
  #   * a conditional registration — this file's run_suite sites are parsed
  #     STATICALLY for the shard-totality reference (see the markdown-lint
  #     registration comment in the scripts arm); gating one on install state
  #     counts it in the reference and assigns it to no leg.
  #
  # rc 2, the "this runner cannot run" class (missing prerequisite), not 4 —
  # 4 means "refused before anything ran", and under TEST_GROUP=all the
  # earlier groups HAVE already run by the time control reaches this block.
  # Exempt under --enumerate for the same reason the refusal guards above are:
  # an enumerate pass starts no suite and resolves no binary, and the
  # shard-totality guard enumerates on legs that install no node deps at all.
  # Exempt under SANDBOX_RECORD for the identical reason: the coverage-notice
  # suite's sandbox arms replace run_suite with a recorder, so no suite starts
  # and no binary resolves — refusing there would make every arm measure this
  # refusal instead of the gate under test (the CI test-scripts shard installs
  # no app deps, so the refusal would fire unconditionally).
  if (( _ENUMERATE == 0 )) && [[ -z "${SANDBOX_RECORD:-}" ]]; then
    # The arm's dependency set is vitest AND tsx (ccla-add + its followthroughs
    # companion exec tsx directly, per the comment above) — probing vitest alone
    # would let a partial install fail deep in exactly the way this guard exists
    # to prevent.
    _missing_webplat_bins=()
    for _b in vitest tsx; do
      [[ -x "apps/web-platform/node_modules/.bin/$_b" ]] || _missing_webplat_bins+=("$_b")
    done
    if (( ${#_missing_webplat_bins[@]} > 0 )); then
      echo "ERROR: refusing the webplat arm — apps/web-platform/node_modules is absent or incomplete." >&2
      echo "       Missing bin(s): ${_missing_webplat_bins[*]}. Every suite in this group resolves" >&2
      echo "       a binary from the app's install and would fail deep. Install the deps, then re-run:" >&2
      echo "           npm ci --ignore-scripts --prefix apps/web-platform" >&2
      exit 2
    fi
  fi

  # --- vitest `related` narrowing (#9815) -----------------------------------
  # On a local affected-shaped run whose diff carries no run-semantics file
  # (WEBPLAT_RELATED_META), the app-local projects narrow to `vitest related`
  # over the diff's changed files — the wrapper falls back to today's full
  # invocation on an empty list, a meta hit, or a zero-resolution. Every
  # conjunct is load-bearing: CI legs always run full (AC: CI unchanged);
  # FORCE_ALL means "run everything"; an undecidable diff narrows nothing;
  # a degraded-fallback run IS the full battery and must not narrow inside
  # itself. The computation avoids the gate-predicate literal on purpose:
  # this block sits inside the splice window, and the sibling guard slices
  # its UNGATED region on the first line containing that token — comments
  # count, so name it nowhere above the gate itself.
  _webplat_related=""
  if (( _ENUMERATE == 0 )) && [[ -z "${CI:-}" ]] \
     && [[ "${SOLEUR_TEST_FORCE_ALL:-}" != "1" ]] \
     && [[ "$_diff_detect_ok" == "1" && "$_diff_head_ok" == "1" ]] \
     && { (( _AFFECTED == 1 )) && [[ -z "$_aff_fallback" ]]; }; then
    if _meta="$(webplat_related_meta_hit "$_diff_names")"; then
      echo "[vitest-related] meta path in diff (${_meta}) — webplat vitest runs the FULL projects." >&2
    else
      _webplat_related="$(webplat_related_files "$_diff_names")"
    fi
  fi

  # `component` runs ALWAYS, alongside repo-wide. #7498 evaluated gating it and
  # declined on measurement: at ~80 s it is a ~39 s expected saving, "statistically
  # the same quantity this PR already declined for the union predicate", and taking
  # it "would import a new fail-open surface to buy back exactly what was refused".
  #
  # #7666 gated it anyway, reasoning that the containment guard covers `component`
  # at zero marginal cost once it exists for `unit`. That reversed an explicit,
  # measured decision by the issue author on the strength of an argument about
  # cost, not about the risk the decision was made on — so it is reverted here.
  # The invariant the guard asserts (0 of 240 `.test.tsx` escape the app) is kept:
  # it is true and worth keeping true, it is simply no longer load-bearing.
  run_suite "apps/web-platform [repo-wide+component]" env VITEST_SHARD="${VITEST_SHARD:-}" \
    WEBPLAT_RELATED="${_webplat_related:-}" bash apps/web-platform/scripts/vitest-related.sh bundle

  # #9340 / ADR-262 (2026-11-12 addendum): the `unit` arm is --pr-gated on
  # WEBPLAT_APP_PATHS; `repo-wide+component` above stays ungated as the containment
  # authority, and merge_group/scheduled runs still run the full battery.
  if _diff_touches --pr-gated "${WEBPLAT_APP_PATHS[@]}"; then
    run_suite "apps/web-platform [unit]" env VITEST_SHARD="${VITEST_SHARD:-}" \
      WEBPLAT_RELATED="${_webplat_related:-}" bash apps/web-platform/scripts/vitest-related.sh unit
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite "apps/web-platform [unit]" "relevance" \
      "bash apps/web-platform/scripts/vitest-related.sh unit"
  fi

  # THE SHARD MATTERS, and the PATH is what keeps the surfaces disjoint.
  #
  # This suite drives `ccla-add.sh`, which resolves the roster validator through
  # `apps/web-platform/node_modules/.bin/tsx`. `test-scripts` is documented as
  # "bash + python3 + bun" and runs no `npm ci`, so that binary is absent there
  # and EVERY invocation dies at the script's own operator-fault exit 2 —
  # measured, 23 of 33 assertions red on CI run 34117976566 while the suite
  # passed locally, because a developer checkout has node_modules. It therefore
  # runs in THIS shard, whose job runs `npm ci` in apps/web-platform.
  #
  # It lives in `apps/cla-evidence/test/` rather than beside the script in
  # `apps/cla-evidence/scripts/` for one specific reason: that directory is a
  # SUITE_GLOBS entry, and a file matching both the glob and this explicit
  # registration is double-covered. `lint-orphan-test-suites.sh` refuses that,
  # correctly — the covered set is a union, so deleting this line would leave the
  # glob still reporting coverage while the `continue` that excluded it meant
  # nothing ran. An ack was the other option and would have been false: every
  # entry in DOUBLE_COVERED_ACK has BOTH surfaces genuinely running the suite.
  run_suite "apps/cla-evidence/test/ccla-add.test.sh" bash apps/cla-evidence/test/ccla-add.test.sh
  # EXPLICIT, and in THIS shard rather than `scripts`: scripts/followthroughs/ matches no
  # SUITE_GLOBS entry, and this companion needs apps/web-platform/node_modules/.bin/tsx to
  # run `resolveCoverageMapNoticeEpoch` as the authority its per-fixture parity arm compares
  # the probe against. The `test-scripts` shard installs no npm dependencies, so registering
  # it there would make the only cross-implementation check in the pair fail on a missing
  # binary rather than on a disagreement.
  run_suite "scripts/followthroughs/ccla-representative-icla-7922" bash scripts/followthroughs/ccla-representative-icla-7922.test.sh
  # #10455: the notify-only home-census reminder probe. EXPLICIT because scripts/followthroughs/ matches no SUITE_GLOBS entry.
  run_suite "scripts/followthroughs/home-census-run-10455" bash scripts/followthroughs/home-census-run-10455.test.sh
  # #12626 — the three webplat mutation batteries move OFF the vitest-shard legs. VITEST_SHARD partitions vitest
  # only, so an unconditional registration ran each battery IN FULL on EVERY shard — the duplicated serial cost
  # that pushed the monitor and CI legs past their step ceilings (#12626). On a VITEST_SHARD leg each registration
  # declines through skip_suite — a decline is a verdict (ADR-181), counted in the denominator — with a reason
  # naming the dedicated `test-webplat-mutations` legs that carry the coverage (three approval rows legs plus
  # one leg for each unsplit battery in ci.yml and main-health-monitor.yml). VITEST_SHARD unset (a local run) still registers and runs all three.
  # #9776 / ADR-284: the hosted must-ask lane's mutation battery (90 anchor-asserted mutants, one targeted vitest file
  # each, on a COPY of the app tree). EXPLICIT, and in THIS shard: `apps/web-platform/test/*.test.sh` matches no
  # SUITE_GLOBS entry, and the battery needs apps/web-platform/node_modules/.bin/vitest, which the `test-scripts`
  # shard does not install. Its own control run reds the suite when the unedited copy is not green.
  if [[ -n "${VITEST_SHARD:-}" ]]; then
    skip_suite "apps/web-platform/test/destroy-ask-mutation" "test-webplat-mutations" \
      "bash apps/web-platform/test/destroy-ask-mutation.test.sh"
  else
    run_suite "apps/web-platform/test/destroy-ask-mutation" bash apps/web-platform/test/destroy-ask-mutation.test.sh
  fi
  # #4672 / ADR-309: the approval consume gate's Guard 1 mutation battery (anchor-asserted mutants of the SQL consume
  # predicate, the canonical hash, the gated flow, the wait loop, the flag read and the census, one targeted vitest file
  # each, on a COPY of the app tree). EXPLICIT, and in THIS shard, for the same reason as destroy-ask-mutation.
  if [[ -n "${VITEST_SHARD:-}" ]]; then
    skip_suite "apps/web-platform/test/approval-guard1-mutation" "test-webplat-mutations" \
      "bash apps/web-platform/test/approval-guard1-mutation.test.sh"
  else
    run_suite "apps/web-platform/test/approval-guard1-mutation" bash apps/web-platform/test/approval-guard1-mutation.test.sh
  fi
  # #10455: the home-census Guard 1/4 mutation battery (23 anchor-asserted mutants on a COPY of the app tree; the full
  # run is reviewer-only behind HOME_CENSUS_MUTATIONS=1, the always-on part is the baseline, vacuity, landing and
  # instrument control). EXPLICIT, and in THIS shard, for the same reason as destroy-ask-mutation.
  if [[ -n "${VITEST_SHARD:-}" ]]; then
    skip_suite "apps/web-platform/test/home-census-mutations" "test-webplat-mutations" \
      "bash apps/web-platform/test/home-census-mutations.test.sh"
  else
    run_suite "apps/web-platform/test/home-census-mutations" bash apps/web-platform/test/home-census-mutations.test.sh
  fi

  # #12906 PR-1b: the offline and real-kernel suite of the Agent SDK allow-cache re-measure script. EXPLICIT, and in THIS
  # shard, for the same reason as destroy-ask-mutation: it runs apps/web-platform/node_modules/.bin/tsx, which the
  # `test-scripts` legs do not install. VITEST_SHARD partitions vitest only, so it runs on the FIRST shard of whatever
  # matrix size is configured (`1/*`, never a literal `1/2`) and declines on the others.
  if [[ -z "${VITEST_SHARD:-}" || "${VITEST_SHARD}" == 1/* ]]; then
    run_suite "apps/web-platform/test/remeasure-sdk-sandbox-network-cache" bash apps/web-platform/test/remeasure-sdk-sandbox-network-cache.test.sh
  else
    skip_suite "apps/web-platform/test/remeasure-sdk-sandbox-network-cache" "test-webplat-first-shard" \
      "bash apps/web-platform/test/remeasure-sdk-sandbox-network-cache.test.sh"
  fi

  # #9815: the wrapper + eligibility suite for the `related` narrowing. EXPLICIT,
  # in THIS arm for the same reason as destroy-ask-mutation — it drives the
  # real `node_modules/.bin/vitest` inside a synthesized fixture project.
  run_suite "apps/web-platform/test/vitest-related" bash apps/web-platform/test/vitest-related.test.sh
fi

# plugins/soleur bun-test recursion + blog-link-validation — bun shard.
# Co-located because validate-blog-links.sh's link-check half reads _site/
# at the repo root, which plugins/soleur/test/marketing-content-drift.test.ts
# builds inside `bun test plugins/soleur/` (the drift-guard builds to
# mkdtemp, not _site). Suites run sequentially and the script self-builds
# when no site-dir is passed, so there is no live race today; co-location
# is defense against any future xargs-P attempt that would introduce one
# within a runner.
if want_bun; then
  run_suite "plugins/soleur" bun test plugins/soleur/
  run_suite "blog-link-validation" bash scripts/validate-blog-links.sh
  # frontmatter-strip three-way parity (#6794). The suite ALSO matches the
  # scripts-shard `scripts/lib/*.test.sh` glob below, but that shard has no bun,
  # so its strip.ts arm skip-gates there. Registering it here (bun guaranteed)
  # is what actually exercises strip.ts == strip.py == strip.sh in CI.
  run_suite "scripts/frontmatter-strip-parity" bash scripts/lib/frontmatter-strip.test.sh
fi

# Bash *.test.sh glob — scripts shard. (ci-deploy.test.sh runs in infra-validation.yml.)
# .claude/hooks/lib/*.test.sh added 2026-08-10 (#7409). Shell globs do NOT cross
# `/`, so the flat `.claude/hooks/*.test.sh` below never reached the `lib/`
# subdirectory: every suite there had NEVER gated CI. That is how the #5454
# vacuous-green class survived inside session-state.test.sh (34 KB, orphaned) —
# it relocates to plugins/soleur/test/ in this change, and this glob closes the
# hole for its remaining sibling, freeze-lock.test.sh (13 assertions, passing).
# Measured against every *.test.sh under any lib/ in the repo: after this line,
# zero orphans remain in that class. Do NOT check such coverage with Python
# `fnmatch` — its `*` DOES cross `/`, so it reports these files as already
# covered and falsifies the finding.
#
# .claude/hooks/*.test.sh added 2026-05-15 (#3799 prereq to #3789); covers the
# 8 hook tests that previously only the session-rules-loader entry pulled in.
if want_scripts; then
  # keyward custody audit (#13620): bash + jq over synthesized fixtures, no network.
  run_suite "apps/keyward/bin/keyward-custody-audit.test.sh" bash apps/keyward/bin/keyward-custody-audit.test.sh
  # keyward Guard 3 (#13620, ADR-341), scanner + mutation rows only (python3, no terraform): this is the run that
  # sees a worker-only PR on every PR. fmt/validate need terraform and run in infra-validation.yml's validate matrix.
  run_suite "apps/keyward/infra/main-guard3" bash apps/keyward/infra/main.test.sh --guard3-only
  run_suite "apps/factory-runner/host/host.test.sh" bash apps/factory-runner/host/host.test.sh
  run_suite "apps/factory-runner/node24" bash apps/factory-runner/test/node-runtime.test.sh
  run_suite "apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh" bash apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh
  # #7103 R3/R4/R5(b) + the R5(a) follow-up. These live in scripts/, which the glob below does
  # NOT cover (it reaches scripts/lib/*.test.sh, not scripts/*.test.sh), so each is registered
  # explicitly — an unregistered gate is the #3366 class, a suite whose whole claim is "this
  # cannot silently pass" running in zero runners.
  #
  # THE SHARD MATTERS. These were registered under want_bun, whose CI job (`test-bun`) installs
  # bun and node and nothing else. All four are bash, and two shell out to python3:
  # digest-oracle-guard.test.sh hard-exits 2 when `python3 -c 'import yaml'` fails, which
  # run_suite reports as a FAIL — a red required check for want of an interpreter its shard was
  # never documented to have. `test-scripts` is the job ci.yml describes as "bash + python3",
  # which is where the other 33 scripts/*.test.sh siblings already run.
  run_suite "scripts/betterstack-assert-absence" bash scripts/betterstack-assert-absence.test.sh
  # #12867 J-log: the read-only jump login log reader (bash + jq, no network under BJR_TEST).
  run_suite "scripts/bastion-jump-log-read" bash scripts/bastion-jump-log-read.test.sh
  # #12867 J-b2 (R13): push-to-main jump-drain PR keeper (stubbed gh under JDK_TEST, no network).
  run_suite "scripts/jump-drain-keeper" bash scripts/jump-drain-keeper.test.sh
  run_suite "scripts/digest-oracle-guard" bash scripts/digest-oracle-guard.test.sh
  # Sandbox-only: copies scripts/ and .github/ into a mktemp -d, mutates the copies, and asserts
  # the working tree is unchanged when it finishes.
  # RELEVANCE-GATED (ADR-181), ~189 s. The battery COPIES all of scripts/ and .github/ into its
  # sandbox but only DEPENDS on the paths the predicate names; gating on the copy set would match
  # nearly every diff and never decline. Referenced by name — see the registry gate above.
  if _diff_touches --pr-gated "${CF_TUNNEL_BATTERY_PATHS[@]}"; then
    run_suite "scripts/cf-tunnel-liveness-gate-mutations" bash scripts/cf-tunnel-liveness-gate-mutations.test.sh
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite "scripts/cf-tunnel-liveness-gate-mutations" "relevance" \
      "bash scripts/cf-tunnel-liveness-gate-mutations.test.sh"
  fi
  # Pins that this runner's OWN infra coverage claim matches whether it actually invoked the
  # infra runner. Registered here rather than under want_bun for the same reason as above.
  run_suite "scripts/test-all-infra-coverage-notice" bash scripts/test-all-infra-coverage-notice.test.sh
  # Guards this file's own webplat split (#7498). Registered next to its
  # sibling: both assert shape properties of test-all.sh that nothing else
  # would notice rotting.
  run_suite "scripts/test-all-webplat-gate" bash scripts/test-all-webplat-gate.test.sh
  # Pins this runner's THREE-CLASS result taxonomy (#7424): a signal-shaped exit renders as
  # [KILLED], stays out of the failure count, and exits 3. Registered here rather than under
  # want_bun for the same reason as its neighbours — it shells out to python3 to build its
  # sandbox, and `test-scripts` is the shard documented as "bash + python3".
  run_suite "scripts/test-all-killed-classification" bash scripts/test-all-killed-classification.test.sh
  # #8993 + #8940: the run-path parent-death watchdog and durable per-suite
  # failure output. Drives sandbox copies (python3 splice, same builder
  # discipline as killed-classification), sends real signals, and kills a
  # real parent — the behaviour under test IS process supervision, so the
  # fixtures are live processes, not mocked functions.
  run_suite "scripts/test-all-orphan-log-retention" bash scripts/test-all-orphan-log-retention.test.sh
  # The #7545 pre-launch capacity signal: the verdict, --capacity, the wait
  # heartbeat and re-sample, and the diff-justification report. Registered
  # EXPLICITLY beside its neighbours for the same reason they state — repo-root
  # `scripts/*.test.sh` is NOT in SUITE_GLOBS (which carries `scripts/lib/*.test.sh`
  # only), so an unregistered suite here runs in zero runners and stays green
  # forever. AC18 asserts this registration by its invoked PATH, not its label,
  # because the orphan linter derives coverage from the path.
  run_suite "scripts/test-all-capacity-signal" bash scripts/test-all-capacity-signal.test.sh
  # ADR-178/ADR-187 textual parity pin (#7429): the signal-shape classifier is inlined in three
  # runners, and this asserts the three copies still agree. Registered explicitly beside its
  # sibling above — scripts/*.test.sh is NOT auto-globbed here, and this suite arrived
  # unregistered, which the widened scripts/lint-orphan-test-suites.sh walk caught on its first
  # run against the branch. A parity pin nothing executes is three copies with no pin at all.
  # Measured 0.1 s, 32 assertions, bash-only.
  run_suite "scripts/suite-exit-class-parity" bash scripts/suite-exit-class-parity.test.sh
  run_suite "scripts/battery-tag-authorship" bash scripts/battery-tag-authorship.test.sh
  # #8231: `--enumerate` must not depend on a WORKING bun, only on the absence of a broken one.
  # Registered explicitly for the reason its neighbours state — repo-root `scripts/*.test.sh` is
  # NOT in SUITE_GLOBS, so an unregistered suite here runs in zero runners and stays green
  # forever. This one guards the producer for three consumers that fail closed on the enumerate
  # stream's record count, including `scripts/battery-tag-authorship` two lines above, which was
  # measured at exit 1 on a host whose only defect was an unpinned `mise` bun shim. bash-only.
  run_suite "scripts/test-all-enumerate-toolchain" bash scripts/test-all-enumerate-toolchain.test.sh
  # #8322: the affected gate's own mutation battery — flags, classification,
  # chokepoint declines, fallbacks, refusals. Runner-SUT suites are ALWAYS_ON in
  # the declarations lib (the runner is always its own SUT); registered
  # explicitly for the same reason as its neighbours — scripts/*.test.sh is not
  # auto-globbed.
  #
  # PR-GATED (ADR-262). Declared by dependency, not by its whole-scripts/ hardlink copy set.
  # ROWS-SPLIT (#11562 / lint-orphan #8864 shape): as one ~29-min atomic suite this battery
  # was a test-scripts shard worst leg, so it registers FOUR times — the -a/-b/-c/-d arms
  # below carrying complementary --rows ranges over its DECLARED_TOTAL gated row blocks.
  # ONE `if` over all four arms — they share TEST_ALL_AFFECTED_BATTERY_PATHS, so declines
  # stay identical per arm and the derived-gate-count floor holds. The boundary lives in
  # the FLAG ARGUMENT, never the label; the union tiling 1..DECLARED_TOTAL is asserted by
  # plugins/soleur/test/scripts-shard-totality.test.sh, and the ranges must pin to
  # distinct legs in the committed manifests. A DECLARED_TOTAL bump in the battery must
  # land in the same commit as a re-split of these ranges.
  if _diff_touches --pr-gated "${TEST_ALL_AFFECTED_BATTERY_PATHS[@]}"; then
    run_suite "scripts/test-all-affected-a" bash scripts/test-all-affected.test.sh --rows 1-13
    run_suite "scripts/test-all-affected-b" bash scripts/test-all-affected.test.sh --rows 14-32
    run_suite "scripts/test-all-affected-c" bash scripts/test-all-affected.test.sh --rows 33-35
    run_suite "scripts/test-all-affected-d" bash scripts/test-all-affected.test.sh --rows 36-38
  else
    _relevance_declined=$((_relevance_declined + 4))
    skip_suite "scripts/test-all-affected-a" "relevance" \
      "bash scripts/test-all-affected.test.sh --rows 1-13"
    skip_suite "scripts/test-all-affected-b" "relevance" \
      "bash scripts/test-all-affected.test.sh --rows 14-32"
    skip_suite "scripts/test-all-affected-c" "relevance" \
      "bash scripts/test-all-affected.test.sh --rows 33-35"
    skip_suite "scripts/test-all-affected-d" "relevance" \
      "bash scripts/test-all-affected.test.sh --rows 36-38"
  fi
  # TEST_GROUP=affected (#8621) — the compat alias of the --affected axis
  # (the #8591 heuristic it replaced was folded in). Registered explicitly beside
  # its neighbours for the reason they state: repo-root `scripts/*.test.sh` is
  # NOT in SUITE_GLOBS, so an unregistered suite runs in zero runners and stays
  # green forever. The suite drives sandbox copies against a fixture git repo,
  # so it never takes the real advisory lock.
  run_suite "scripts/test-all-group-affected" bash scripts/test-all-group-affected.test.sh
  # #8231: the parallel-scheduler guard + the shared-resource contention guard
  # + the benchmark harness. Explicit registrations for the reason the
  # runner-SUT family above states (repo-root `scripts/*.test.sh` is not
  # globbed). Each drives sandboxed copies of this runner — so the classifier
  # also gives them `lock:test-all`, and the lane table declares it.
  run_suite "scripts/test-all-parallel-scheduler" bash scripts/test-all-parallel-scheduler.test.sh
  run_suite "scripts/test-all-parallel-contention" bash scripts/test-all-parallel-contention.test.sh
  run_suite "scripts/test-all-parallel-benchmark" bash scripts/test-all-parallel-benchmark.test.sh
  run_suite "scripts/battery-ref-guard" bash scripts/battery-ref-guard.test.sh
  # W2 (#9601): the agent-security discoverability probe's own suite. Registered explicitly for the
  # reason its neighbours state (repo-root `scripts/*.test.sh` is not auto-globbed). It drives COPIES of
  # the plugin hooks through the probe's SLICE1_PLUGIN_ROOT seam and never writes the live hook.
  run_suite "scripts/verify-agent-security-slice1" bash scripts/verify-agent-security-slice1.test.sh
  # MOVED: scripts/battery-tag-authorship-mutations now registers under want_scripts_heavy
  # in the carve-out near the end of this file (#8006).
  # The patterns are declared ONCE, at the top of this file, and published by
  # `--print-suite-globs` so scripts/lint-orphan-test-suites.sh reads the same list this loop
  # expands. Nested loop rather than one flat `for f in ${SUITE_GLOBS[@]}`: the flat form
  # depends on unquoted word-splitting, so a pattern containing a space would expand into two
  # broken patterns silently. Iteration order is unchanged (pattern 1's matches, then 2's, …),
  # so TEST_TIMING_LOG rows and suite ordering are byte-identical to the inline list this
  # replaced.
  for _suite_glob in "${SUITE_GLOBS[@]}"; do
  for f in $_suite_glob; do
    [[ -f "$f" ]] || continue
    # RELEVANCE-GATED (ADR-181) — declined on 96% of recent commits, and the only suite this loop
    # registers whose cost justifies a predicate. The justification is the SKIP RATE, not a
    # wall-clock figure: see the measurement caveat in scripts/lib/test-relevance-paths.sh, where
    # three reps of an unchanged tree spanned 23-91 s under sibling load. A per-file `if` rather
    # than a lookup table: bash 3.2 has no associative arrays and one gated member does not earn a
    # mapping.
    #
    # The label is written LITERALLY, not as "$f". skip_suite's contract is "$1 = label (must
    # match the label the suite would have run under)" and this loop's label IS the path, so the
    # two agree byte-for-byte — TEST_TIMING_LOG rows and any anchored reader stay stable.
    #
    # An `if` block, never `[[ … ]] && continue`: _diff_touches's own header forbids the short
    # form because under `set -e` its exit status depends on the call site.
    #
    # `run_suite "$f" bash "$f"` below is left byte-for-byte unchanged, so the glob's discovery
    # surface is untouched and the suite is still registered exactly once, by the glob.
    if [[ "$f" == "plugins/soleur/test/c4-from-components.test.sh" ]]; then
      if ! _diff_touches --pr-gated "${C4_PRODUCER_PATHS[@]}"; then
        _relevance_declined=$((_relevance_declined + 1))
        skip_suite "plugins/soleur/test/c4-from-components.test.sh" "relevance" \
          "bash plugins/soleur/test/c4-from-components.test.sh"
        continue
      fi
    fi
    # #9340 / ADR-262 (2026-11-12 addendum): two more glob-registered admits, same
    # shape as c4 above — one `if` block each, --pr-gated inside the block, the
    # glob's `run_suite "$f" bash "$f"` line untouched so each suite is still
    # registered exactly once and one-array-one-call-site holds.
    if [[ "$f" == "plugins/soleur/test/monitor-pr-checks.test.sh" ]]; then
      if ! _diff_touches --pr-gated "${MONITOR_PR_CHECKS_PATHS[@]}"; then
        _relevance_declined=$((_relevance_declined + 1))
        skip_suite "plugins/soleur/test/monitor-pr-checks.test.sh" "relevance" \
          "bash plugins/soleur/test/monitor-pr-checks.test.sh"
        continue
      fi
    fi
    if [[ "$f" == "plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh" ]]; then
      if ! _diff_touches --pr-gated "${PLAYWRIGHT_MCP_REDACT_PROXY_PATHS[@]}"; then
        _relevance_declined=$((_relevance_declined + 1))
        skip_suite "plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh" "relevance" \
          "bash plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh"
        continue
      fi
    fi
    run_suite "$f" bash "$f"
  done
  done
fi

# --- Nested CI-registered runners (#7103 R5(a)) -----------------------------------------
# Until now this file only NAMED these two runners, in comments and echo strings, while
# executing neither. That is the defect: a runner mentioned in a NOTE is not a runner that
# ran, and "all tests pass" was read as evidence for suites this file never invoked (#6730,
# #6969). Each registration counts as ONE suite at the aggregate level; the nested runner
# reports its own per-suite counts inside that line.
#
# The infra RUNNER is registered, never its suites individually (re-derive via
# `bash apps/web-platform/infra/run-registered-suites.sh --list`; the count moves
# with the directory). run-registered-suites.sh derives its list by globbing
# `apps/web-platform/infra/**/*.test.sh` (presence is registration) and reports
# untracked stragglers; enumerating the suites here would fork that list and
# recreate the very drift the derivation prevents.
#
# Do not hand-edit that count: `--list` prints it, and scripts/lint-orphan-test-suites.sh reads
# the same command for its infra registration surface, so the number above is checkable in one
# second rather than trusted.
if want_infra; then
  # Relevance gate (2.2). The infra runner is the expensive one, so a docs-only run should
  # not pay for it. Reuses the preamble's `_infra_in_diff` verdict rather than re-deriving
  # it, so the notice up top and the gate down here can never disagree — including its
  # fail-SAFE arm, where an undeterminable diff sets 1 and the runner RUNS.
  #
  # Every skip is LOUD and carries the exact re-run command. A silent skip would reproduce,
  # one level up, the same "green that is not evidence" this phase exists to close.
  if [[ "${SOLEUR_INCIDENT_SKIP:-0}" == "1" ]]; then
    # Named incident bypass (2.3). The relevance gate fires on exactly the paths an infra
    # hotfix must touch, so without a documented lever this lands minutes on the incident
    # path. The alternative was leaving TEST_GROUP as an undocumented escape hatch — which
    # silently drops far more than the infra runner and says so nowhere.
    _infra_skip_reason="incident"
    skip_suite "apps/web-platform/infra/run-registered-suites.sh" "incident" \
      "bash apps/web-platform/infra/run-registered-suites.sh"
  # `_FULL_GATE` (#8322) is the third conjunct: an explicit --full means the
  # whole battery, and the infra runner is part of it — declining it on a
  # clean diff would make `--full` silently mean "almost everything".
  elif [[ "$TEST_GROUP" == "infra" || "$_infra_in_diff" == 1 || "$_FULL_GATE" == 1 ]]; then
    # Sampled against BOTH decline counters: a ceiling decline AND an
    # affected-mode not-affected decline (#8322) each return 0 from run_suite
    # without executing, and either must keep _infra_ran at 0.
    _infra_declined_before=$(( _ceiling_declined + _affected_declined ))
    run_suite "apps/web-platform/infra/run-registered-suites.sh" bash "apps/web-platform/infra/run-registered-suites.sh"
    # THE ONLY site that may set this. Every downstream coverage claim reads it, so it records
    # what happened rather than what was predicted.
    #
    # CONTROL REACHING THIS LINE IS NOT EVIDENCE THE RUNNER RAN (#7869). A ceiling-declined
    # suite returns 0 from run_suite WITHOUT starting, so the unconditional form recorded
    # coverage for a suite that never executed — and the epilogue then printed
    # "apps/web-platform/infra/ IS covered above" over nothing, which is precisely the
    # predicted-vs-happened confusion the comment above exists to prevent. The decline
    # counter is sampled either side of the call because it is the only signal that
    # distinguishes the two, run_suite returning 0 in both cases.
    if (( _ceiling_declined + _affected_declined == _infra_declined_before )); then
      _infra_ran=1
    fi
  else
    _infra_skip_reason="not_in_diff"
    skip_suite "apps/web-platform/infra/run-registered-suites.sh" "not_in_diff" \
      "bash apps/web-platform/infra/run-registered-suites.sh"
  fi
fi

# --- SCRIPTS-HEAVY: THE COST CARVE-OUT (#8006) ----------------------------------------------
#
# The four registrations carved out as cost-heaviest are gated by want_scripts_heavy, not want_scripts:
# ci.yml runs them on a dedicated `test-scripts-heavy` matrix, placed by
# scripts/suite-shard-legs-heavy.tsv (a leg may carry several),
# while the lighter scripts group fans out over the K-leg light matrix. TEST_GROUP=all still covers all
# four — want_scripts_heavy's `all` arm is what keeps the ship gate, the lefthook battery
# and main-health-monitor running them.
#
# The column-0 `if`/`fi` shape is load-bearing: scripts-shard-totality.test.sh's Guard 1b
# derives the heavy reference set from `^if want_scripts_heavy; then$` .. `^fi$` regions, so
# an inlined or indented gate leaves the reference EMPTY — and the guard reds, which is the
# intended fail-closed shape.
if want_scripts_heavy; then
  # The mutation battery for the registry-pull-path-health and registry-replace-preflight suites. Registered, not ad-hoc: its previous incarnations
  # lived in a session transcript, so their "15/15 caught" protected nothing the next day — and
  # when it was finally committed it found 15 of its mutations surviving, including a seam that
  # could replace the pass condition itself. It sandboxes its own copies of both SUTs, so it
  # neither mutates the worktree nor depends on suite ordering here (#7277).
  #
  # RELEVANCE-GATED (ADR-181). At ~860 s this is the single most expensive suite in the runner —
  # about 32% of a full local run — and it guards a script most PRs never touch. The predicate is
  # referenced BY NAME: no path literal may appear on a `run_suite` line, because
  # lint-orphan-test-suites.sh reads registration out of those lines and a `*.test.sh` literal
  # sitting there would be extracted as a registration, so an inline list would certify a
  # DIFFERENT suite than the one this gate executes. (Since #7402 the extraction is anchored on
  # the COMMAND — the token after `bash` — not on the whole line, which narrows but does not
  # remove the hazard: a path literal in command position is still read as a registration.)
  if _diff_touches --pr-gated "${REGISTRY_BATTERY_PATHS[@]}"; then
    run_suite "tests/scripts/registry-gate-mutation-battery" bash tests/scripts/test-registry-gate-mutation-battery.sh
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite "tests/scripts/registry-gate-mutation-battery" "relevance" \
      "bash tests/scripts/test-registry-gate-mutation-battery.sh"
  fi
  # Sits between its battery siblings by cost, not by theme: ~380 s measured on the CI leg,
  # which is what earns it a dedicated leg rather than a home in the light group.
  # PR-GATED (ADR-262), ~400 s. Its subject, scripts/battery-tag-authorship, stays ungated above.
  if _diff_touches --pr-gated "${TAG_AUTHORSHIP_BATTERY_PATHS[@]}"; then
    run_suite "scripts/battery-tag-authorship-mutations" bash scripts/battery-tag-authorship-mutations.test.sh
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite "scripts/battery-tag-authorship-mutations" "relevance" \
      "bash scripts/battery-tag-authorship-mutations.test.sh"
  fi
  # The guard-script fixture runner. Its own MIN_SUITES floor (11 as of #7429, which added the
  # signal-propagation guard as the 11th fixture suite) is what makes a silently empty run fail
  # rather than pass, so registering it here inherits that floor instead of re-implementing one.
  # The number is stated here for the reader; the runner is the authority — re-derive with
  # `grep '^MIN_SUITES=' .github/scripts/test/run-all.sh` rather than trusting this comment.
  #
  # THE FLOOR AND A DECLINE ARE DIFFERENT OUTCOMES. The floor still applies whenever the runner
  # runs, but it is not evaluated at all when the runner is DECLINED — nothing inside it executes.
  # What distinguishes "declined" from "ran and found nothing" is skip_suite's output, which names
  # the suite, the reason, and the exact re-run command. Reading the floor as coverage of a run
  # that never happened is the same green-that-is-not-evidence shape ADR-181 closes one level up.
  #
  # RELEVANCE-GATED (ADR-181) — declined on 56% of recent commits; #9340 admits it
  # to --pr-gated (ADR-262 2026-11-12 addendum) — the required
  # `guard-script-fixture-tests` home in pr-quality-guards.yml still runs this
  # runner on every PR, so a decline here can never merge an escape. `run_suite …
  # bash .github/scripts/test/run-all.sh` keeps its
  # command shape byte-for-byte because scripts/lint-orphan-test-suites.sh's REQUIRED_RUNNERS check
  # anchors on the COMMAND, not the label.
  if _diff_touches --pr-gated "${GITHUB_SCRIPTS_SUITE_PATHS[@]}"; then
    run_suite ".github/scripts/test/run-all.sh" bash .github/scripts/test/run-all.sh
  else
    _relevance_declined=$((_relevance_declined + 1))
    skip_suite ".github/scripts/test/run-all.sh" "relevance" \
      "bash .github/scripts/test/run-all.sh"
  fi
  # #12867 J-b: the read-only jump-flip preflight (bash + jq + python3 yaml; gh, Better Stack and the heartbeat
  # reader are stubs under JFP_TEST, so no network). Moved from the light group at #12867 PR 2 (#14495): ~509 s
  # on CI and ~830-1100 s locally, past the ratchet lane's 764 s branch bound, so the lane SKIPs it like every
  # heavy member and test-scripts-heavy runs it on every PR. Deliberately NOT relevance-gated: per-PR coverage
  # is unchanged by the move.
  run_suite "scripts/jump-flip-preflight" bash scripts/jump-flip-preflight.test.sh
fi

# --- A LEG THAT OWNS NOTHING IS A FAIL, NOT A PASS (#7902) ----------------------------------
#
# Placed after the last registration site so it sees the final ordinal count, and BEFORE the
# enumerate terminator so it covers the enumerate and executing paths alike.
#
# The validator above rejects only SYNTACTIC malformation. Any `k/N` with k greater than the
# registration count is well-formed, in range, and matches no ordinal — measured, `376/376`
# assigns 0 of 375 and the executing path then prints `=== 0/0 suites passed ===` and exits 0,
# so `needs.test-scripts.result` is `success` and the required `test` check is GREEN over ZERO
# coverage. That is exactly the outcome the validator's own comment claims is prevented
# ("Falling back to running NOTHING would be worse still"), reachable through the environment
# rather than through the matrix literal — and SCRIPTS_SHARD is a job-level `env:` inherited by
# every step and child in that job, which is why this PR also had to clear it in
# scripts/lint-orphan-test-suites.sh.
#
# Bounding N does not cover it: 376/376 is inside every bound. Only counting the assignment does.
if (( _SHARD_N > 0 && _shard_assigned == 0 )); then
  echo "ERROR: SCRIPTS_SHARD=${_SHARD_K}/${_SHARD_N} assigned 0 of ${_shard_ordinal} registrations." >&2
  echo "       A leg that owns nothing would report success having run nothing. Refusing." >&2
  echo "       k must be <= the registration count; N must not exceed it either." >&2
  exit 2
fi

# --- Enumerate mode terminates HERE, after the last registration site (#7902) --------------
#
# Every registration has now passed the chokepoint, so the leg's assigned label list is
# complete. Nothing below this point concerns enumeration: the epilogue, the repo-write
# boundary delta and the summary all describe a run that EXECUTED suites, and this one
# executed none.
#
# The EXIT trap is cleared first: its note reports "the boundary check did not run", which is
# true and meaningless on a path that started no suite, and would read as a warning about a
# clean enumerate pass.
if (( _ENUMERATE == 1 )); then
  echo "[shard] enumerate complete: ${_shard_assigned} registration(s) assigned of ${_shard_ordinal} walked (k/N=${_SHARD_K}/${_SHARD_N})" >&2
  # Disarm the #8761 watchdog: the walk finished inside the deadline. Guarded —
  # an exit through a guard above skips arming; wait reaps the watchdog
  # subshell (its own TERM trap already killed the tracked sleep grandchild).
  _enum_wd_disarm
  # The wholesale `trap - EXIT` also bypasses the two cleanups the chain
  # carries — run them explicitly so an enumerate pass does not leak a
  # soleur-inc-*/soleur-refguard.* tmpdir per invocation.
  _soleur_refguard_cleanup
  _soleur_inc_cleanup
  _soleur_scratch_cleanup || true
  trap - EXIT
  exit 0
fi

# #8231: drain the worker pool — reap every live suite, render every verdict in
# registration order, and account for anything submitted but never measured
# BEFORE the boundary end-sample, so the repo-write boundary covers the whole
# run in both modes. A no-op under serial mode and under --enumerate.
_pj_drain

_emit_bytes_probe "__run_boundary_end__"
tc_epilogue "${_TC_RUN_START_ENTRIES:-0}"

# --- REPO WRITE BOUNDARY (end) -----------------------------------------------------------
#
# Compared as a DELTA, so a tree that was already dirty at the start is fine; what is forbidden
# is this run CHANGING it. Reported before the summary block so the marker stays the last
# `=== ` line (#6750), and counted into `failed` so the exit code carries it: a run that
# corrupted the repository is not a pass, whatever the suites said.
# Counted into the BREAKDOWN line alongside `skipped`, per ADR-181's decision that a new outcome
# class of this runner is "a counted verdict, not an absence". REPORT still changes no exit code —
# ADR-181's `skipped` is the precedent for exactly that shape — but an outcome visible only as
# stderr prose above a several-thousand-line log reads as silence, which is the polarity that ADR
# already rejected once.
_repo_observations=0
_repo_unmeasured_dims=0
if [[ "$_repo_guard_ok" == 1 ]]; then
  if _repo_state_after="$(_repo_state)"; then
    # Classified per dimension rather than as one boolean. A sibling worktree's branch advancing
    # and this worktree's HEAD moving under it are not the same event, and collapsing them makes
    # the FATAL line cry wolf on the common case until nobody reads it.
    _repo_verdict="$(repo_boundary_classify "$_repo_state_before" "$_repo_state_after" || true)"

    # A dimension that failed to capture at BOTH boundaries produces no UNMEASURABLE (the manifests
    # agree) and no body delta — so the verdict is empty and, before this, the entire block
    # including NOT INSPECTED was skipped. Silence is this runner's "clean" signal, so that read as
    # a clean bill of health over a check that never looked. Narrowed coverage must speak even when
    # there is no delta to report.
    _repo_narrowed=""
    while IFS=$'\t' read -r _d _st; do
      [[ -n "$_d" ]] || continue
      [[ "$_st" == "measured" ]] || _repo_narrowed="$_repo_narrowed $_d"
    done <<<"$(repo_boundary_manifest "$_repo_state_after"; repo_boundary_manifest "$_repo_state_before")"
    if [[ -z "$_repo_verdict" && -n "$_repo_narrowed" ]]; then
      echo "" >&2
      echo "NOTE: no repo-write delta was detected, but this run did NOT measure every dimension." >&2
      echo "      A clean boundary is not evidence about the ones it could not read:" >&2
      repo_boundary_render_not_inspected "$_repo_state_before" "$_repo_state_after" >&2
      _repo_unmeasured_dims=$(printf '%s' "$_repo_narrowed" | wc -w | tr -d ' ')
    fi

    if [[ -n "$_repo_verdict" ]]; then
      _repo_fatal="$(printf '%s\n' "$_repo_verdict" | { grep '^FATAL' || true; })"
      _repo_report="$(printf '%s\n' "$_repo_verdict" | { grep '^REPORT' || true; })"
      _repo_unmeasurable="$(printf '%s\n' "$_repo_verdict" | { grep '^UNMEASURABLE' || true; })"

      if [[ -n "$_repo_fatal" ]]; then
        failed=$((failed + 1))
        echo "" >&2
        echo "[FATAL] A SUITE WROTE TO THE LIVE REPOSITORY. This runner is read-only here." >&2
        echo "        Last suite started: ${_repo_last_suite}" >&2
        echo "        (the boundary is sampled exactly TWICE — once at the first suite and once" >&2
        echo "         here — so this names where the run had REACHED, not which suite wrote. No" >&2
        echo "         per-suite snapshot is taken, so the run has no evidence about any other" >&2
        echo "         individual suite.)" >&2
        echo "" >&2
        echo "        WHAT CHANGED:" >&2
        printf '%s\n' "$_repo_fatal" | while IFS=$'\t' read -r _sev _dim _detail; do
          echo "          [$_dim] $_detail" >&2
          echo "                 next: $(repo_boundary_next_action "$_dim" "$_detail")" >&2
        done
        echo "" >&2
        _rb_head_before="$(printf '%s\n' "$_repo_state_before" | sed -n 's/^head\t//p')"
        _rb_head_after="$(printf '%s\n' "$_repo_state_after"  | sed -n 's/^head\t//p')"
        if [[ -n "$_rb_head_before" && "$_rb_head_before" != "$_rb_head_after" ]]; then
          echo "        HEAD before: ${_rb_head_before}" >&2
          echo "        HEAD after : ${_rb_head_after}" >&2
          echo "        (good-sha is the BEFORE value; bad-sha is the AFTER value.)" >&2
        fi
        # The recovery recipe is HEAD/worktree surgery — a config, refs, or shallow FATAL has no
        # good-sha/bad-sha and nothing to restore, so printing the steps there would send the
        # operator through irrelevant ref surgery. The per-dimension `next:` line above carries
        # each of those dimensions' own remedy.
        if printf '%s\n' "$_repo_fatal" | grep -cE >/dev/null '^FATAL[[:space:]]+(head|worktree)'; then
          echo "        Committed work survives; UNCOMMITTED work may not. Recover in this order:" >&2
          echo "          1. git push origin <good-sha>:refs/heads/<branch>   # durability BEFORE local surgery" >&2
          echo "          2. git update-ref refs/heads/<branch> <good-sha> <bad-sha>   # compare-and-swap" >&2
          echo "          3. restore the checkout, then remove the fixture's files" >&2
          echo "        A suite whose fixture cd fails, or whose git -C operand is empty, runs git in" >&2
          echo "        the caller CWD (#7553/#7652)." >&2
        fi
      fi

      if [[ -n "$_repo_report" ]]; then
        echo "" >&2
        echo "[REPORT] A SHARED store changed in a way a sibling worktree routinely produces." >&2
        echo "         The per-line details below say which store and which member. This class" >&2
        echo "         increments nothing and changes no exit code; it is printed, and counted in" >&2
        echo "         the breakdown, so it is not mistaken for silence." >&2
        printf '%s\n' "$_repo_report" | while IFS=$'\t' read -r _sev _dim _detail; do
          echo "           [$_dim] $_detail" >&2
        done
        _repo_observations=$(printf '%s\n' "$_repo_report" | grep -c '^REPORT' || true)
        # `Last suite started` is deliberately NOT repeated here. The whole premise of this class
        # is that a suite of THIS run probably was not the cause, so naming one would point the
        # reader at an innocent label — the precise AP-021 shape this boundary exists to refuse.
        #
        # And attribution points at the set this run MEASURED, not at the [contention] preamble.
        # That preamble counts processes running test-all.sh — not sibling worktrees doing ordinary
        # git work, which is the population that produces this class — and the runner refuses with
        # rc=4 when it is non-zero, so at this point in the run it reads 0 on essentially every
        # invocation. A number that is zero exactly when it would matter is not attribution.
        echo "         Attribution: the branches this run measured as checked out elsewhere are" >&2
        echo "         listed below; \`git worktree list\` shows the current set." >&2
        printf '%s\n' "$_repo_state_before" | sed -n 's/^wt\t/           checked out elsewhere: /p' >&2
      fi

      if [[ -n "$_repo_unmeasurable" ]]; then
        echo "" >&2
        echo "[UNMEASURABLE] A dimension was captured at one boundary and not the other, so its" >&2
        echo "               delta is meaningless. This is neither clean nor dirty: the run is" >&2
        echo "               simply not evidence about it. Each line below names its own cause;" >&2
        echo "               the common one is [worktree], where git status refreshes the index" >&2
        echo "               and fails under index.lock contention that parallel worktrees produce." >&2
        printf '%s\n' "$_repo_unmeasurable" | while IFS=$'\t' read -r _sev _dim _detail; do
          echo "               [$_dim] $_detail" >&2
        done
      fi

      # Rendered FROM THE MANIFEST carried inside the snapshot — never from a literal list here.
      # If the lib narrows, this narrows with it, which is what stops a full-width claim from
      # sitting on top of a partial check.
      echo "" >&2
      echo "        INSPECTED (this is the whole of what was measured):" >&2
      repo_boundary_render_inspected "$_repo_state_before" "$_repo_state_after" >&2
      echo "        NOT INSPECTED (a clean boundary is not evidence about these):" >&2
      repo_boundary_render_not_inspected "$_repo_state_before" "$_repo_state_after" >&2
      echo "" >&2
      echo "        SCOPE, stated so it is not over-read: this covers runs of THIS runner only." >&2
      echo "        A suite invoked directly (bash path/to/x.test.sh), lefthook's pre-commit" >&2
      echo "        hook, and every other entry point are NOT inspected here. The per-site" >&2
      echo "        guards inside the suites are the protection; this is defence in depth over" >&2
      echo "        gate runs, and a clean run here is not evidence about those other paths." >&2
    fi
  else
    echo "" >&2
    echo "NOTE: the repo-write boundary could not be re-read; this run is not evidence that" >&2
    echo "      no suite wrote to the repository." >&2
  fi
else
  echo "" >&2
  echo "NOTE: the repo-write boundary was not measured (git could not read HEAD at run start);" >&2
  echo "      this run is not evidence that no suite wrote to the repository." >&2
fi
# Ownership of the verdict passes from the EXIT trap to this block, whatever the outcome above —
# including the degraded arms, which have already said their piece.
_repo_boundary_reported=1

# BREAKDOWN FIRST, TERMINAL MARKER LAST. The ordering is load-bearing, not cosmetic.
# Both lines are `=== ...`-shaped, and the documented lesson from #6750 is to match
# the runner's LAST emitted line and never a per-stage line that merely looks
# summary-shaped. Emitting the breakdown last would make a summary-shaped line that
# is NOT the terminal marker the final one — reintroducing that exact ambiguity in
# the one scenario (a killed run) where identifying completion correctly matters
# most. Ordering it first keeps both contracts at zero cost: byte-identical clean
# output, and `=== N/M suites passed ===` stays the last `===` line on every arm.
#
# ADR-181 adds `skipped` to the same breakdown rather than appending it to the marker.
# An earlier revision of this change DID append `(F failed, S skipped)` to the marker, which
# orphaned every anchored poll of it; the separate-line shape #7424 established keeps the marker
# byte-identical, so no reader is orphaned at all. Declines are counted in `suites` and excluded
# from the numerator: with skips in the denominator but not in `failed`, the numerator would
# report a gated suite as PASSED — a green that is not evidence, produced by the very change
# that added the gate.
if (( killed > 0 || skipped > 0 || _ceiling_declined > 0 || _affected_declined > 0 || ${_pj_unaccounted:-0} > 0 || ${_repo_observations:-0} > 0 || ${_repo_unmeasured_dims:-0} > 0 )); then
  # `_repo_observations` is APPENDED, never interleaved: every existing field keeps its position
  # so anchored readers of this line stay valid. Shown only when non-zero — a field that is 0 on
  # essentially every run carries no information, whereas `skipped` is routinely non-zero.
  _repo_obs_field=""
  if [[ "${_repo_observations:-0}" -gt 0 ]]; then
    _repo_obs_field=", ${_repo_observations} repo observation(s) (REPORT — not a verdict, exit code unchanged)"
  fi
  if [[ "${_repo_unmeasured_dims:-0}" -gt 0 ]]; then
    _repo_obs_field="${_repo_obs_field}, ${_repo_unmeasured_dims} boundary dimension(s) NOT MEASURED (this run is not evidence about them)"
  fi
  _ceiling_field=""
  if (( _ceiling_declined > 0 )); then
    _ceiling_field=", ${_ceiling_declined} declined (runtime ceiling — coverage not obtained)"
  fi
  _aff_field=""
  if (( _affected_declined > 0 )); then
    # #8322: a different axis with a different lever (--full, not FORCE_ALL) and
    # a different claim (the diff does not reach them). Since the merge both
    # decline paths fold into `skipped` for the numerator — the ADR-181 rule
    # this line already applies three ways — while this counter keeps the
    # per-axis tally the field and the lever read.
    _aff_field=", ${_affected_declined} not-affected (selection — diff does not reach them)"
  fi
  # #8231: appended, never interleaved — same rule as _repo_obs_field.
  _unacct_field=""
  if (( ${_pj_unaccounted:-0} > 0 )); then
    _unacct_field=", ${_pj_unaccounted} unaccounted (dispatched, never measured — coverage unresolved)"
  fi
  echo "=== $suites suites: $((suites - failed - killed - skipped - _ceiling_declined - ${_pj_unaccounted:-0})) passed, $failed failed, $killed killed (unresolved — coverage not obtained), $skipped skipped (declined — not relevant to this diff)${_ceiling_field}${_aff_field}${_unacct_field}${_repo_obs_field} ==="
fi
# THE LEVER, PRINTED ONCE, ONLY WHEN IT CAN ACTUALLY HELP. SOLEUR_TEST_FORCE_ALL appeared exactly
# once in this runner -- inside _diff_touches's early return -- and was printed nowhere, while the
# infra runner advertises its own lever in two places. A decline is only safe while it stays
# actionable, so the recovery path belongs beside the count of declines.
#
# GATED ON RELEVANCE DECLINES, NOT ON `skipped`, and the wording says "relevance-gated" rather than
# "everything". Both were defects review caught, and they compound: `skipped` also counts the infra
# runner's incident/not_in_diff declines, which _diff_touches never sees, so the earlier form (a)
# claimed to recover a suite it cannot, and (b) still fired after the operator obeyed it -- printing
# the same advice verbatim on the next run, which is advice that does not terminate. Worst case was
# SOLEUR_INCIDENT_SKIP=1 on an incident path: the only decline is one the operator set deliberately,
# answered with an unrelated lever. The infra runner keeps advertising its own.
if (( _relevance_declined > 0 )); then
  if [[ -n "${CI:-}" && "${GITHUB_EVENT_NAME:-}" == "pull_request" ]]; then
    # ADR-262: on a pull_request run a decline of a self-test mutation battery is DELIBERATE, and the
    # SOLEUR_TEST_FORCE_ALL lever below cannot be set from a PR run without editing the workflow.
    echo "      These declines are deliberate: on a pull_request run a self-test mutation battery runs only when"
    echo "      the diff touches its subject paths (ADR-262). push, merge_group and workflow_dispatch run them all;"
    echo "      to force them on this PR dispatch ci.yml (workflow_dispatch) on its branch, or locally:"
    echo "        SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh"
  else
    echo "      To run every relevance-gated suite regardless of the diff:"
    echo "        SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh"
  fi
fi
if (( _affected_declined > 0 )); then
  # #8322 lever, printed beside the decline count it recovers. `--full` is the
  # one spelling that survives a future rename of the selection axis; the
  # not-affected declines above are exactly what it re-includes.
  echo "      To run the suites this diff did not reach:"
  echo "        bash scripts/test-all.sh --full"
fi
# An affected run's declines are scope verdicts, and the same honesty rule applies one
# level up: the RUN itself must not read as the battery it replaced. The denominator
# already carries them; this line names the mode so a reader (or a poll grepping the
# terminal marker) can tell scoped evidence from the ship gate without counting skips.
if (( ${_TG_AFFECTED_ALIAS:-0} == 1 )); then
  if (( ${_aff_ready:-0} == 1 )); then
    echo "NOTE: TEST_GROUP=affected is a deprecated alias of --affected (#8621) — the run"
    echo "      above IS the declared-edge affected selection. This is scoped evidence, not"
    echo "      the full battery. To run everything: bash scripts/test-all.sh --full"
  else
    echo "NOTE: TEST_GROUP=affected is a deprecated alias of --affected (#8621) — the run"
    echo "      above degraded to the full battery; the banner names the reason."
  fi
fi
echo "=== $((suites - failed - killed - skipped - _ceiling_declined - ${_pj_unaccounted:-0}))/$suites suites passed ==="

# Restatement of the PREAMBLE notice (#6730/#7014, re-pointed by #7103). Since the infra
# runner is now a REGISTERED nested suite, the thing worth restating inverted: it is no
# longer "the summary excludes infra" but "the summary includes it — unless it was skipped,
# in which case say so HERE too". A reader who `tail`s the log (the documented log-reading
# shape) must not have to infer which of those happened.
#
# Keyed on `_infra_ran`, which is set ONLY at the run_suite call site — an OBSERVED fact, not
# a predicted one. It previously keyed on `_infra_in_diff`, so the "IS covered above" line
# printed in the three CI shards where want_infra is false and the runner never executed, and
# the SOLEUR_INCIDENT_SKIP line attributed to the incident bypass any skip that happened for a
# different reason entirely (wrong TEST_GROUP, or a docs-only diff with the var incidentally
# set).
#
# Bare `$_infra_ran`, deliberately NOT `${_infra_ran:-0}`. The variable is set unconditionally
# at top level, so the default could only mask a future edit that removed that initialisation —
# and it would mask it by silently dropping every notice. Under `set -u` the bare form makes
# that edit fail loudly instead.
if [[ "$_infra_ran" == 1 ]]; then
  echo ""
  echo "NOTE (announced in the preamble): apps/web-platform/infra/ IS covered above, via the"
  echo "      nested apps/web-platform/infra/run-registered-suites.sh suite."
elif [[ "$_infra_skip_reason" == "incident" ]]; then
  echo ""
  echo "NOTE: apps/web-platform/infra/ was SKIPPED (SOLEUR_INCIDENT_SKIP=1)."
  echo "      Nothing above is evidence for it. Run the CI-registered suites:"
  echo "        bash apps/web-platform/infra/run-registered-suites.sh"
elif [[ "$_infra_skip_reason" == "group" && "$_infra_in_diff" == 1 ]]; then
  echo ""
  echo "NOTE: apps/web-platform/infra/ is NOT covered above — TEST_GROUP=$TEST_GROUP excludes"
  echo "      the infra runner, and your diff touches that directory. Run:"
  echo "        bash apps/web-platform/infra/run-registered-suites.sh"
elif [[ "$_infra_skip_reason" == "not_in_diff" ]]; then
  echo ""
  echo "NOTE: apps/web-platform/infra/ is NOT covered above (diff does not touch it)."
fi

if (( _ceiling_declined > 0 )); then
  echo ""
  echo "NOTE: this run crossed TC_RUNTIME_CEILING_S (${TC_RUNTIME_CEILING_S:-unset}s) and stopped"
  echo "      starting suites: declined_suites=${_ceiling_declined}. Nothing above is evidence"
  echo "      for them. This run exits 3 — UNRESOLVED, not green and not a failure."
fi

# wd-epilogue-emit-begin
# #9814: warn-only local-vs-committed weight drift — emitted in the post-marker
# NOTE region so `=== N/N suites passed ===` stays the last ===-shaped line.
# The glob, not two literals: absence in one manifest is not absence, and a
# future suite-durations-*.tsv joins the comparison instead of mis-reporting
# unmeasured. `|| true` — the report can never set the exit code.
if [[ -z "${CI:-}" && -n "${TEST_TIMING_LOG:-}" ]] \
   && [[ -r "${TEST_TIMING_LOG}" ]] \
   && declare -F weight_drift_report >/dev/null 2>&1; then
  _wdrift_scriptdir="$(dirname "${BASH_SOURCE[0]}")"
  weight_drift_report "${TEST_TIMING_LOG}" "$_wdrift_scriptdir"/suite-durations*.tsv || true
elif [[ -z "${CI:-}" && -s "${TEST_TIMING_LOG:-/dev/null}" ]] \
   && ! declare -F weight_drift_report >/dev/null 2>&1; then
  printf '[note] weight-drift: comparator lib absent — timing rows at %s unreported\n' \
    "${TEST_TIMING_LOG}" >&2
fi
# wd-epilogue-emit-end

if [[ "$failed" -gt 0 || "${_pj_unaccounted:-0}" -gt 0 ]]; then
  # UNACCOUNTED (#8231) rides the failed arm: a suite submitted but never
  # measured is a defect of the run's own accounting, which outranks a
  # terminated suite whose outcome at least named itself.
  exit 1
elif (( killed > 0 )); then
  exit 3
elif (( _ceiling_declined > 0 )); then
  # A curtailed run must NOT be able to exit 0. Declined suites are otherwise an
  # ordinary green state on this runner (a relevance decline exits 0), so
  # without this arm a run that stopped part-way would reach the summary with
  # zero failures and certify a battery it never ran.
  exit 3
elif [[ -n "${CI:-}" ]] && (( ${_ENUMERATE:-0} != 1 && ${_SHARD_N:-0} > 0 && ${_shard_assigned:-0} > 0 && ${_suites_started:-0} == 0 )); then
  # A LEG THAT STARTED NOTHING IS NOT GREEN (#15088). The guard above counts ASSIGNED suites, and a declined suite is
  # assigned. Reads `_SHARD_N`: SCRIPTS_SHARD is unset before the first suite. An unset event name is not a pull request.
  if [[ "${GITHUB_EVENT_NAME:-}" == "pull_request" ]] && (( ${_shard_relevance_declined:-0} == ${_shard_assigned:-0} )); then
    echo "NOTE: this leg started 0 of its ${_shard_assigned} suite(s): this pull request reaches none of them (ADR-262)."
    echo "      push, merge_group and workflow_dispatch run them all."
  else
    echo "ERROR: shard ${_SHARD_K:-?}/${_SHARD_N} owns ${_shard_assigned} suite(s) and started none (event=${GITHUB_EVENT_NAME:-unset}, declined on purpose: ${_shard_relevance_declined:-0})." >&2
    echo "       Nothing was tested. This run exits 3 — UNRESOLVED, not green." >&2
    exit 3
  fi
fi
