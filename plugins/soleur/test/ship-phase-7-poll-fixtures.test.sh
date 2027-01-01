#!/usr/bin/env bash
# AC9 fixture for plan 2026-05-25 (issue #4387), extended for #8339: extracts
# the Phase 7 poll bash block from plugins/soleur/skills/ship/SKILL.md (and its
# mirror in merge-pr/SKILL.md §5.2) and exercises scripted scenarios against
# mocked `gh` / `git` / `sleep`:
#
#   0. harness self-check — the scenario subshell runs with pipefail OFF
#      (Monitor shell semantics; under pipefail the #8339 bug is invisible)
#   1. clean MERGED on tick 3
#   2. required-check failure on tick 5 (exit on first failure)
#   3. BEHIND saturation through 6 syncs then structured warning
#   4. DIRTY exit (real conflict: merge-tree rc=1)
#   4b. DIRTY but locally clean (merge-tree rc=0) → BEHIND auto-sync, not dirty-exit
#   4c. DIRTY but the classifying fetch fails → reported as a fetch failure, not a conflict
#   5. absent required check (CI not yet registered) — does NOT exit
#   6. merge conflict during BEHIND auto-sync → abort + stop, never "pushed"
#   6b. merge refused to start (rc 2, no MERGE_HEAD) → truthful message, nothing aborted
#   6c. merge already in progress (MERGE_HEAD pre-exists) → not touched, stop
#   6d. MERGE_HEAD appears during the fetch window (merge rc 128) → not ours, not aborted
#   6e. git merge --abort itself fails → reported, poll still stops
#   6f. scenario 6 under an errexit host shell (`set -e`) → same outcome, shell survives
#   6g. detached HEAD → refused before any fetch
#   6h. rebase in progress (no MERGE_HEAD) → refused before any fetch
#   7. push fails after a clean merge → "git push failed after merge", stop
#   8. fetch fails → attempt skipped and counted, loop continues to behind_exhausted
#   9. success path characterization — one sync, re-fetch sees MERGED, no tick 2
#   10. real git (no mock, ship block): conflict aborts cleanly; pre-staged resolution
#       survives; push rejection retains the merge commit; rebase-in-progress and
#       detached HEAD are refused
#   11. not inside a worktree → BEHIND auto-sync disabled; BEHIND is a named stop
#   13/13b/13c. plugin root with an old script / unset / plugin.json not soleur →
#       precondition line naming the failed check, then [ship.phase7.behind_no_sync]
#   13d. an older script whose --help names --step but not --fence → the --fence probe refuses it (#9869)
#   Q1n-old-fence. the fence with `--fence` stripped (an OLD pasted fence against the NEW script) → the script's exit 14
#       reaches the fence's `*)` arm: `[ship.phase7.sync_failed] … exited 14`, a loud bounded stop, never `pushed` (#9869)
#   14. PR set to `#4387` → refused before the poll (exit 2)
#   15. fetch fails then a push → the hatch counts pushes, so it does not fire
#   16. sync no-op (exit 11) → sync_noop line, not counted, never "pushed"
#   18. merge queue (#9454): queued → polled on (kind=queued, sync_noop, never a push) → MERGED
#   18b. queued on one tick, out of the queue with auto-merge disarmed on the next → kind=dequeued
#       rc=13 → the fence's loud stop (`exited 13 … Stopping the poll.`), no timeout burn
#   19. dequeue visible on NON-BEHIND ticks (E2): while queued the PR reads CLEAN / BLOCKED / UNSTABLE, so the
#       BEHIND-tick --step read never runs; the fence's every-5th-OPEN-tick `--queue-state` read prints
#       `[ship.phase7.dequeued]` and stops the poll within 5 ticks of the removal (each mergeStateStatus, plus BEHIND
#       via --step, plus a removal with no marker); a persistent GraphQL failure is NOT a dequeue and the timeout
#       line names the queue read (`Queue: …`) so a timeout always says what the queue looked like
#   18c/18d. a transient GraphQL failure on the queue read is retried inside the script → the sync
#       proceeds and pushes; a persistent one still stops loudly (exit 4) and never pushes
#   17b/17c/17d. DELIVERED text (token substituted literally, spaced root) with a
#       hostile root exported / the variable unset / via the DIRTY regen arm → the
#       loader's literal wins; the row set is pinned; plus prose pins: the paragraph
#       above each fence says where the root may come from
#
#   Q1..Q12 (#9710) merge-queue mode: a `merge_queue` rule on main + auto-merge armed + a BEHIND reading
#       the fence itself reported = no sync, one queue_wait line, expiry after more than 5 CONSECUTIVE idle ticks (no
#       pending REQUIRED check) falling back to today's sync. Rows: Q1/Q1e/Q1m wait (plain, errexit, three-member checks),
#       Q1n/Q2/Q2e/Q3/Q3b/Q4 queue absent / no required checks / rules error / disarmed = today's behaviour,
#       Q6/Q6b/Q6c/Q6d/Q6e/Q6f/Q6g/Q6h expiry (grace boundary, latch + budget, consecutive reset, pending-then-settled,
#       errexit, advisory pending, idle-pending-idle, armed flap), Q7 DIRTY-derived BEHIND still syncs, Q8 dequeue while
#       waiting, Q9 a queued PR is reported once and never expires, Q9b an unreadable queue read at expiry stops the poll,
#       Q10 required failure, Q11 sync disabled, Q13/Q13b/Q13c/Q13d/Q13e the heartbeat (every 15th tick whenever main has a
#       queue rule, queued or not, every 3rd without one; the queued line prints again when that answer changes). (Q5 was folded into
#       Q4's armed-error loop.) The row set is pinned by WANTQ.
#   Q14..Q14j, Q4d, Q6i, Q6j (2026-12-08) the disarm exit and #13597: a poll that saw the PR armed (a qwait tick, an armed/queued
#       queue read, or the ASEEN0 placeholder substituted to 1) re-reads --queue-state before syncing a real BEHIND whose raw read is
#       `false`, and stops with [ship.phase7.disarmed] (Q14/Q14b/Q14b-errexit/Q14j) or on the dequeue line (Q14f), skips a tick
#       on MERGED/CLOSED (Q14h) and on a failed raw read (Q14i/Q14i-errexit: no queue read, no sync, no stop), takes today's queued
#       path when the confirming read answers queued (Q14k), and keeps today's sync when never armed, on a non-queue base or after expiry (Q14c/Q4d/Q14d/Q14g/
#       Q14j-unset); a fetch-error tick neither counts nor resets the queue idle count (Q6i) or the required-set dwell (Q6j).
#   A1..A11 (#13415 retro) absent required context + startup_failure: at queue-wait expiry only, a probe `hit` prints
#       [ship.phase7.required_absent_startup_failure] and exits with no sync (A1/A9 real probe, A1u/A1u2 untrusted-ci with and
#       without the verdict script, A10 the accepted false stop, A11 multi-word + ci.yml); none / error / in flight / no script /
#       another PR's line keep today's expiry and sync (A2-A5, A3e, A8; each prints the probe's state/reason or no-answer); A5f an
#       identity-failed root never probes; A6 no probe off the expiry path. Pinned by WANTA.
#   S1..S3 (13441-p5) a red NON-required check: one non-exiting, sanitized [ship.phase7.shard_red] line per name (S1 staggered
#       shards then the required failure, S2 hostile names under errexit and C.UTF-8, S3 required listed first). Pinned by WANTS.
#
# Every run_scenario row also asserts: no git call fell through to the mock catch-all, and no
# temp file (the per-poll snapshot) outlived the block. CLAUDE_PLUGIN_ROOT is a
# temp COPY of the plugin root, never the live checkout.
#
# Every scenario except 0 and 10 runs against BOTH the canonical block and the
# merge-pr mirror (`:ship` / `:merge-pr` label suffixes). Every scenario also
# asserts that no `[ship.phase7.*]` line reached stderr — the Monitor tool
# streams stdout only.
#
# Also asserts mirror-parity between ship/SKILL.md's canonical block and
# merge-pr/SKILL.md's derived mirror so the two state machines do not drift.
#
# Synthesized-only — no live `gh` calls, no network, no real PR
# (per cq-test-fixtures-synthesized-only). Run via:
#
#   bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SKILL="$REPO_ROOT/plugins/soleur/skills/ship/SKILL.md"
MIRROR="$REPO_ROOT/plugins/soleur/skills/merge-pr/SKILL.md"
# The shared gh 2.106.0 hint block (one `hint:` line, 7 indented; synthesized PR 4387). The H rows print it on stderr before
# stdout for every `pr view` / `run view` call. Read-only here: the sync, operator-gate and TS suites read the same file.
H_HINT_FILE="$REPO_ROOT/plugins/soleur/test/fixtures/gh-pr-view-hint.txt"
if [[ "$(grep -c '' "$H_HINT_FILE" 2>/dev/null)" != 8 || "$(head -1 "$H_HINT_FILE")" != "hint: "* \
      || "$(tail -n +2 "$H_HINT_FILE" | grep -cv '^[[:space:]]')" != 0 ]]; then
  printf 'FATAL: %s is not the 8-line hint fixture (1 hint: line + 7 indented)\n' "$H_HINT_FILE" >&2; exit 1
fi

# ONE owning trap for every tempfile and tempdir this suite allocates (ADR-129,
# enforced by `scripts/lint-trap-tempfile-ownership.py`). Registered at each
# call site in the parent shell — never through a `$(_own …)` helper, which
# runs in a subshell and appends to a copy. Installed BEFORE test-helpers.sh
# is sourced: the helper composes its incident-sandbox cleanup over whatever
# EXIT trap is already present, whereas a trap installed afterwards would
# replace the helper's and leak the sandbox on every run.
_TMP_OWNED=()
trap 'rm -rf "${_TMP_OWNED[@]:-}"' EXIT

# Arms the #7833 git-location tripwire and provides `git_fixture_env` +
# `assert_fixture_dir` for scenario 10's real-git fixture. The helpers enable
# errexit; this suite accumulates verdicts and exits at the end, so it is
# switched back off immediately (pipefail stays on at file scope — the
# scenario subshell turns it off explicitly, and scenario 0 proves that).
# shellcheck source=./test-helpers.sh
source "$REPO_ROOT/plugins/soleur/test/test-helpers.sh"
set +e

PASS=0; FAIL=0
pass() { echo "  pass: $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

# fail() positive control: a counter that cannot move makes every row vacuous.
# Reported via printf+exit, never through pass/fail (the machinery under test).
_fail0=$FAIL
fail "positive control (expected, unwound)" >/dev/null
if [[ "$FAIL" -ne $((_fail0 + 1)) ]]; then printf 'FATAL: fail() did not increment FAIL\n' >&2; exit 1; fi
FAIL=$_fail0

# CLAUDE_PLUGIN_ROOT for every scenario is a TEMP COPY of the plugin's identity file
# and scripts/, never the live checkout: the block runs `cp`/`rm` against paths under
# that root, and a mutant that aliases SYNC_SNAP to SYNC_SH would otherwise delete the
# real sync-pr-behind.sh from the working tree.
PLUGIN_COPY="$(mktemp -d)"
_TMP_OWNED+=("$PLUGIN_COPY")
assert_fixture_dir "$PLUGIN_COPY"
{ cp -R "$REPO_ROOT/plugins/soleur/.claude-plugin" "$PLUGIN_COPY/" \
    && cp -R "$REPO_ROOT/plugins/soleur/scripts" "$PLUGIN_COPY/"; } \
  || { printf 'FATAL: could not copy the plugin root into %s\n' "$PLUGIN_COPY" >&2; exit 1; }
# The default root carries NO regenerable-conflict resolver, so a DIRTY scenario reaches
# the DIRTY exit exactly as before ADR-235. Scenario 4r supplies a stub resolver.
rm -f "$PLUGIN_COPY/scripts/resolve-regenerable-conflicts.sh"
# The head-verdict resolver (ADR-276 S3) reads GitHub itself: under this harness's `gh` mocks every request is
# unmodelled. Every row that does not ask about it runs a resolver that answers n/a, the answer in a repo without the
# draft-light mechanism: a red `test` is then an immediate stop. (An answer of state=error would hold a red `test` for five ticks,
# #14680, and turn rows about something else into rows about that; V6 pins it.) The real resolver has its own suite
# (plugins/soleur/test/ci-head-verdict.test.sh); the V rows install a stub that answers per row.
printf '#!/usr/bin/env bash\nprintf "SOLEUR_CI_HEAD_VERDICT state=n/a pr=%%s sha=x run=none reason=no-draft-light\\n" "$2"\n' > "$PLUGIN_COPY/scripts/ci-head-verdict.sh"
chmod +x "$PLUGIN_COPY/scripts/ci-head-verdict.sh"
# The required-set read (#11544) dispatches to required-set-report.sh. The default root carries a STUB that logs every call to
# $MOCK_STATE/rs-calls and prints one degraded line: run_scenario fails any row that did not declare (X_RS_CALLS) the calls it
# expects, so an accidental trigger in a row that is about something else is visible. The R rows run a dedicated root (RROOT) whose
# stub prints a body the row chose, and R7 a root (RREAL) that keeps the REAL script behind the real fence.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$MOCK_STATE/rs-calls"\nprintf "REQUIRED-SET READ — no marker (default stub): treat as state=error\\n"\n' > "$PLUGIN_COPY/scripts/required-set-report.sh"
chmod +x "$PLUGIN_COPY/scripts/required-set-report.sh"
# The absent-required startup_failure probe (#13415 retro) runs once, at queue-wait expiry. The default root carries a STUB that logs
# its argv to $MOCK_STATE/af-calls and prints the line MOCK_AF_STATE names (default `none`, bound to MOCK_AF_PR or the PR it was
# given): run_scenario fails any row whose af-calls count differs from X_AF_CALLS (default 0). The A rows switch the probe slot of
# RROOT / RNOVERD between this stub, the REAL probe and no probe at all (af_root below).
AF_STUB_FILE="$(mktemp)"
_TMP_OWNED+=("$AF_STUB_FILE")
cat > "$AF_STUB_FILE" <<'AFSTUB'
#!/usr/bin/env bash
printf "%s\n" "$*" >> "$MOCK_STATE/af-calls"
printf "SOLEUR_REQUIRED_ABSENT_STARTUP_FAILURE state=%s pr=%s sha=abc123 reason=stub event=pull_request ctx=cla-check wf=.github/workflows/cla.yml\n" "${MOCK_AF_STATE:-none}" "${MOCK_AF_PR:-$1}"
AFSTUB
cp "$AF_STUB_FILE" "$PLUGIN_COPY/scripts/required-absent-startup-failure.sh"
chmod +x "$PLUGIN_COPY/scripts/required-absent-startup-failure.sh"
# The queue-ahead check (#13693) calls `timeout gh` itself, which would skip the mocks and reach GitHub. The default root carries a
# STUB that logs each call to $MOCK_STATE/qa-calls and answers from qa-body, qa-rc and qa-hang in the same directory. Every row
# declares its calls (X_QA_CALLS, default 0).
cat > "$PLUGIN_COPY/scripts/queue-ahead-conflicts.sh" <<'QASTUB'
#!/usr/bin/env bash
printf "%s\n" "$*" >> "$MOCK_STATE/qa-calls"
[[ ! -f "$MOCK_STATE/qa-hang" ]] || sleep "$(cat "$MOCK_STATE/qa-hang")"
if [[ -f "$MOCK_STATE/qa-body" ]]; then cat "$MOCK_STATE/qa-body"; else printf "queue-ahead: state=clean pr=%s listed=0 checked=0\n" "$1"; fi
exit "$(cat "$MOCK_STATE/qa-rc" 2>/dev/null || echo 0)"
QASTUB
chmod +x "$PLUGIN_COPY/scripts/queue-ahead-conflicts.sh"

# ---------------------------------------------------------------------------
# Extract the Phase 7 bash block. Two anchors:
#  - structural: the `<!-- phase-7-poll-block:start -->` / `:end` fence
#    markers (also present in the canonical block as comments)
#  - content fingerprint: the block must contain `MAX_BEHIND_SYNCS` AND
#    `mergeStateStatus` AND `bucket == "fail"` — three load-bearing tokens
#    whose absence indicates we extracted the wrong block (or the block
#    was gutted by a future refactor that the fixture has not caught up to)
# ---------------------------------------------------------------------------
extract_block() {
  local source_file="$1"
  awk '
    /<!-- phase-7-poll-block:start -->/ { in_block=1; next }
    /<!-- phase-7-poll-block:end -->/ { in_block=0; next }
    in_block && /^```bash$/ { next }
    in_block && /^```$/ { next }
    in_block { print }
  ' "$source_file"
}

BLOCK_FILE="$(mktemp)"
_TMP_OWNED+=("$BLOCK_FILE" "$BLOCK_FILE.err")
extract_block "$SKILL" | sed 's/<number>/4387/g' > "$BLOCK_FILE"

if [[ ! -s "$BLOCK_FILE" ]]; then
  fail "could not extract Phase 7 bash block from $SKILL"
  exit 1
fi

# Content fingerprint — three independent tokens
for token in 'MAX_BEHIND_SYNCS' 'mergeStateStatus' 'bucket == "fail"'; do
  if ! grep -q "$token" "$BLOCK_FILE"; then
    fail "extracted block missing fingerprint token: $token (extracted wrong section?)"
    exit 1
  fi
done
pass "Phase 7 block extracted ($(wc -l < "$BLOCK_FILE") lines, 3 fingerprint tokens present)"

# Static syntax check (mitigates Risk 3 — bash heredoc fragility)
if ! bash -n "$BLOCK_FILE" 2>"$BLOCK_FILE.err"; then
  fail "Phase 7 block fails bash -n:"
  sed 's/^/    /' "$BLOCK_FILE.err"
  exit 1
fi
pass "Phase 7 block passes bash -n"

# ---------------------------------------------------------------------------
# Mirror parity: merge-pr/SKILL.md §5.2 carries a derived mirror of the
# canonical block. Assert the structural skeleton matches, then execute the
# mirror under the same scenarios as the canonical block (#8339).
# ---------------------------------------------------------------------------
MIRROR_FILE="$(mktemp)"
_TMP_OWNED+=("$MIRROR_FILE" "$MIRROR_FILE.err")
# The `<number>` substitution is what makes the mirror EXECUTABLE: sourced
# verbatim, `gh pr view <number>` parses `<number>` as an input redirect and
# `$s` degrades to `fetch-error:` on every tick, so the third consecutive failure ends the poll
# before any BEHIND arm runs.
extract_block "$MIRROR" | sed 's/<number>/4387/g' > "$MIRROR_FILE"
if [[ ! -s "$MIRROR_FILE" ]]; then
  fail "could not extract Phase 7 mirror from $MIRROR"
else
  # The mirror trims canonical prose but must preserve the same load-bearing
  # tokens. Skeletal parity: every fingerprint token from the canonical site
  # is also in the mirror, and the two share the same emit-line classes.
  # The #8339 tokens pin the sync arm: a fix applied to ship only leaves the
  # mirror without them (mutation row 5). `git merge --abort` is deliberately
  # NOT a token — the pre-fix mirror already carries it, so it discriminates
  # nothing.
  #
  # The last two tokens pin the ADR-235 regenerable-artifact arm. They are here
  # because this list did NOT cover it and the omission was invisible: #8377
  # added the arm to ship's block only, and merge-pr/SKILL.md's mirror-invariant
  # line claims "a parity token list pins the arm's spelling — so a behavioural
  # fix applied to one block reddens the suite until it lands in the other".
  # Measured at that commit: ship carried 5 references, the mirror carried 0,
  # and this suite was 191/191 GREEN. The claim was false for precisely the arm
  # the PR had just added, which is worse than no claim — the next editor trusts
  # it and skips the cross-grep the same line tells them to do anyway.
  for token in 'MAX_BEHIND_SYNCS=6' 'mergeStateStatus' 'bucket == "fail"' \
               '[ship.phase7.required_failed]' '[ship.phase7.dirty]' \
               '[ship.phase7.behind_exhausted]' '*DIRTY*' 'REQUIRED_CHECKS+=("$r")' 'rules_read' '[ship.phase7.rules_unread]' '[ship.phase7.queue_ahead]' \
               'is-inside-work-tree' \
               'bash "$SYNC_SNAP" "$PR" --step --fence || sync_rc=$?' \
               'sync-pr-behind.sh exited $sync_rc' '--help 2>/dev/null | grep -q -- '"'"'--fence'"'"'' \
               'SYNC_ROOT="$(set +u; printf '"'"'%s'"'"' "${CLAUDE_PLUGIN_ROOT}")"' \
               'fetch_failures=' 'PR="4387"' '[[ $PR =~ ^[0-9]+$ ]] ||' \
               'behind_pushes=$((behind_pushes+1))' '(( behind_pushes == 2 ))' \
               '11) behind_syncs=$((behind_syncs-1))' '[ship.phase7.behind_no_sync]' \
               "trap 'rm -f \"\$SYNC_SNAP\" \${GH_ERR:+\"\$GH_ERR\"}' EXIT" '2>"${GH_ERR:-/dev/null}"' \
               'gh_err_line' '|| s="fetch-error: $(gh_err_line $?)"' 'GH_ERR="$(mktemp 2>/dev/null)" || GH_ERR=""' \
               "grep -m1 -vE '^(hint:|[[:space:]]|\$)' <(LC_ALL=C tr -cd '[:print:]\\t\\n' 2>/dev/null <\"\$GH_ERR\"))\"" 'echo "${e:0:200}" || echo "rc=$1"' 'ADR-179 identity check' \
               'resolve-regenerable-conflicts.sh" origin/main' \
               'regen resolved — merge committed locally' \
               'pipeline-tally.sh" gate ci_cycles' 'pipeline-tally.sh" incr ci_cycles' \
               'write-budget-marker.sh" ci_cycles' \
               'auto-sync halted — ci_cycles budget-capped' 'session-state.md' \
               '[ship.phase7.dequeued]' 'bash "$SYNC_SNAP" "$PR" --queue-state 2>/dev/null || true' \
               '--queue-state 2>&1 | head -1' \
               'select(.type == "merge_queue")' 'QUEUE_GRACE_TICKS=5' '.autoMergeRequest != null' \
               'real_behind=0; [[ "$s" == "OPEN BEHIND" ]] && real_behind=1' \
               '(( qwait == 1 )) || [[ "$s" == fetch-error* ]] || qidle=0' \
               '[ship.phase7.queue_wait]' '[ship.phase7.queue_wait_expired]' '[ship.phase7.queued]' \
               '[ship.phase7.ready_unarmed]' 'VERDICT_OK=1' '"$VERDICT_OK" -eq 1' 'lim 60 bash "$SYNC_ROOT/scripts/ci-head-verdict.sh" verdict "$PR" --ready-run' '"$vstate" == pending-full || "$vstate" == no-run' \
               '++vunk > QUEUE_GRACE_TICKS' '=~ ^(pending-full|no-run|green-test|error)$ ]] && continue' 'ru && break' \
               '[ship.phase7.required_set]' 'RS_SH="$SYNC_ROOT/scripts/required-set-report.sh"' 'done < <(bash "$RS_SH" "$PR" 2>/dev/null)' \
               '[ship.phase7.required_absent_startup_failure]' 'AF_SH="$SYNC_ROOT/scripts/required-absent-startup-failure.sh"' \
               'af_probe && break'; do
    if ! grep -qF -- "$token" "$MIRROR_FILE"; then
      fail "merge-pr mirror missing canonical token: $token"
    fi
  done
  [[ "$FAIL" -eq 0 ]] && pass "merge-pr mirror skeleton matches canonical block"
  # Queue-mode vocabulary (#9710) must exist in BOTH fences: the rows run both blocks, but a one-line revert of a line no
  # row's observable depends on (a ship-only edit, the required-intersection read) is caught here.
  for token in 'select(.type == "merge_queue")' 'QUEUE_GRACE_TICKS=5' '.autoMergeRequest != null' \
               'nt() { lim 60 bash -c '"'"'"$@"'"'"' nt "$@"; }' 'if [[ -n "$rs_to" ]]; then "$rs_to" -k 5 "$t" "$@"; else "$@"; fi; }' '-n "$SYNC_SNAP" && "$n" -ge 1 && ${#REQUIRED_CHECKS[@]} -gt 0' \
               '"$o" == *'"'"'"Upgrade to GitHub '"'"'*'"'"' to enable this feature."'"'"'*' '[[ -z "$rules" && "$sync_ok" -eq 1 ]] && vstate=error' \
               '"$vstate" != error && ! "$crc" =~ $KILLED' '.[] | "\(.bucket)\t\(.name)"' 'seen+="$n"' \
               '(( qidle > QUEUE_GRACE_TICKS ))' '[[ "$qs" == queued* ]] && q_seen "$qs" 5' \
               '(( qwait == 1 )) || [[ "$s" == fetch-error* ]] || qidle=0' 'real_behind=0; [[ "$s" == "OPEN BEHIND" ]] && real_behind=1' \
               '[ship.phase7.disarmed]' 'aseen=1' 'aseen=$ASEEN0' 'ASEEN0="<armed-by-this-run>"; [[ "$ASEEN0" =~ ^[01]$ ]] || ASEEN0=0' \
               'if (( real_behind == 1 && QUEUE_RULE == 1 )); then' \
               'if [[ "$amr" == true && "$qwait_expired" -eq 0 ]]; then' 'if [[ -n "$amr" && "$amr" != true ]]; then' \
               'q="$amr"; [[ "$amr" != false ]] || q="$(bash "$SYNC_SNAP" "$PR" --queue-state 2>/dev/null)" || q=""' '*" MERGED "*|*" CLOSED "*) dq=skip ;;' \
               'queued*) dq=skip; q_mark; q_seen "$q" ;;' '"not_queued "*" armed "*) aseen=1; [[ "$qwait_expired" -eq 1 ]] || dq=skip ;;' 'ERR) (( known+qa == 0 )) || dq=skip ;;' 'KILLED) (( qwait_expired > qa )) || dq=skip ;;' 'required-check-feeds.sh" "$f" "${REQUIRED_CHECKS[@]}"' '[[ "$q${qa}" != 1 ]] || q=ERR' 'dequeued*) dq_stop "$q"; break ;;' 'elif [[ "$dq" == skip || "$vstate" == error ]]; then :' '[[ "$s" == *DIRTY* && "$vstate" != error ]]' \
               'dq_stop() { echo "$(date +%H:%M:%S) [${i}/${MAX_POLL_MIN}] [ship.phase7.dequeued] PR $PR left the merge queue unmerged ($1).' \
               '[[ "$qs" == dequeued* ]] && { dq_stop "$qs"; break; }' '[[ "$qs" == *" armed "* ]] && aseen=1' \
               '[ship.phase7.queue_wait]' '[ship.phase7.queue_wait_expired]' '[ship.phase7.queued]' \
               '(a push is refused)' 'a queued PR refuses it' \
               '[ship.phase7.required_set]' 'RS_SH="$SYNC_ROOT/scripts/required-set-report.sh"' 'done < <(bash "$RS_SH" "$PR" 2>/dev/null)' \
               'RS_AFTER=10; RS_MAX=3' '"$qs" == "not_queued OPEN armed "*' 'rs_to="$(command -v timeout || command -v gtimeout)" || rs_to=""' 'absent|failed)' \
               '"$VERDICT_OK" -eq 1 ]] && (( rs_reads < RS_MAX ))' 'rs_hold >= RS_AFTER && rs_reads < RS_MAX' \
               'read budget spent' 'reason=untrusted-ci' 'rs_state=""; rs_reason=""; rs_own=0' '[[ -z "$rs_state" && "$rs_own" -eq 0 ]]' \
               'if (( rs_reads < RS_MAX )); then echo "$rs_t' 'rs_hold=$((rs_hold+1)); elif [[ "$s" != fetch-error* ]]; then rs_hold=0' \
               '[ship.phase7.required_absent_startup_failure]' 'AF_SH="$SYNC_ROOT/scripts/required-absent-startup-failure.sh"' \
               'af_probe && break' '[[ "$AF_OK" -eq 1 ]] || { echo "$(date +%H:%M:%S) [${i}/${MAX_POLL_MIN}] [ship.phase7.startup_failure_probe]' \
               'the queue-wait expiry runs as usual"; return 1; }' '"${REQUIRED_CHECKS[@]}" 2>/dev/null)" || af_out=""' \
               '"^SOLEUR_REQUIRED_ABSENT_STARTUP_FAILURE state=hit pr=${PR} "' '[ship.phase7.startup_failure_probe]' \
               '(up to ~65s; this poll is alive, do not stop or re-arm it)"' 'reason=[a-z-]+" <<<"$af_out")" || af_st=""' \
               '${af_st:-no-answer (timeout or no marker line)}' 'no-answer (no usable probe in this plugin root)' \
               '(its step 1 is a sanctioned re-fire)' '[ship.phase7.shard_red]' "shard_names=\$'\\n'" \
               'n="${n//[^A-Za-z0-9 ._\/(),-]/}"; n="${n:0:100}"' \
               'st_read() {' 'then fe=$((fe+1)); (( fe < 3 )) || s+=" (3 in a row: poll stops)"; else fe=0; fi; }' '(( fe >= 3 )) && break' '${s}"; prev="$s"; }' 'hb=15' '"$1" != "$qlast"' 'qs=""; qlast=""; fe=0'; do
    for qf in "$BLOCK_FILE" "$MIRROR_FILE"; do
      if ! grep -qF -- "$token" "$qf"; then
        fail "queue-mode token missing from $([[ "$qf" == "$BLOCK_FILE" ]] && echo ship || echo merge-pr): $token"
      fi
    done
  done
  # The absent-required probe has ONE dispatch site per fence (the queue-wait expiry, CTO G1).
  for qf in "$BLOCK_FILE" "$MIRROR_FILE"; do
    lbl="$([[ "$qf" == "$BLOCK_FILE" ]] && echo ship || echo merge-pr)"
    n_af="$(grep -c 'af_probe && break' "$qf" || true)"
    if [[ "$n_af" -eq 1 ]]; then pass "[$lbl] exactly one af_probe dispatch"; else fail "[$lbl] af_probe dispatch lines: $n_af (want 1)"; fi
  done
  # The stderr strip and the admin-hatch command must read the same in BOTH fences. The hatch names the PR: the hatch runs from a
  # detached worktree (settle-then-admin-merge.md), where a number-less `gh pr merge` cannot find the PR.
  for token in "<(LC_ALL=C tr -cd '[:print:]\\t\\n' 2>/dev/null <\"\$GH_ERR\")" \
               'then gh pr merge <PR> --squash --admin --match-head-commit <sha>'; do
    for qf in "$BLOCK_FILE" "$MIRROR_FILE"; do
      lbl="$([[ "$qf" == "$BLOCK_FILE" ]] && echo ship || echo merge-pr)"
      if grep -qF -- "$token" "$qf"; then pass "[$lbl] fence carries: $token"; else fail "[$lbl] fence is missing: $token"; fi
    done
  done
  if bash -n "$MIRROR_FILE" 2>"$MIRROR_FILE.err"; then
    pass "Phase 7 mirror passes bash -n"
  else
    fail "Phase 7 mirror fails bash -n:"
    sed 's/^/    /' "$MIRROR_FILE.err"
  fi
fi

# ---------------------------------------------------------------------------
# Assertion helper shared by run_scenario and scenario 10. `must_match` is a
# NEWLINE-separated list, one pass/fail per pattern (AND); a single alternation
# ERE cannot express AND and makes mutation rows vacuous. On any miss the
# whole log is dumped once.
# ---------------------------------------------------------------------------
assert_log() {
  local label="$1" logfile="$2" must_match="$3" must_not_match="${4:-}"
  local pat dumped=0
  while IFS= read -r pat; do
    [[ -z "$pat" ]] && continue
    if grep -qE "$pat" "$logfile"; then
      pass "[$label] matched: $pat"
    else
      fail "[$label] did NOT match: $pat"
      if (( dumped == 0 )); then
        echo "    --- scenario output ---"; sed 's/^/      /' "$logfile"; echo "    --- end output ---"; dumped=1
      fi
    fi
  done <<< "$must_match"
  if [[ -n "$must_not_match" ]]; then
    if grep -qE "$must_not_match" "$logfile"; then
      fail "[$label] forbidden pattern present: $must_not_match"
      if (( dumped == 0 )); then
        echo "    --- scenario output ---"; sed 's/^/      /' "$logfile"; echo "    --- end output ---"
      fi
    else
      pass "[$label] forbidden pattern absent: $must_not_match"
    fi
  fi
}

# assert_log self-check: a pattern ABSENT from the log must FAIL, and a forbidden
# pattern PRESENT must FAIL. Driven with output suppressed, then unwound.
_selfcheck_log="$(mktemp)"
_TMP_OWNED+=("$_selfcheck_log")
echo "only this line" > "$_selfcheck_log"
_fail0=$FAIL; _pass0=$PASS
assert_log "selfcheck" "$_selfcheck_log" "pattern-that-is-not-there" "only this" >/dev/null
if [[ "$FAIL" -ne $((_fail0 + 2)) ]]; then
  printf 'FATAL: assert_log did not FAIL a known miss and a present forbidden pattern (FAIL moved %s, want 2)\n' "$((FAIL - _fail0))" >&2; exit 1
fi
FAIL=$_fail0; PASS=$_pass0
rm -f "$_selfcheck_log"

# The Monitor tool streams STDOUT only (stderr lands in the output file and
# raises no notification), so every tagged exit line must be on stdout.
assert_no_tag_on_stderr() {
  local label="$1" errfile="$2"
  if grep -qE 'ship\.phase7\.|\[pr-behind-sync\] kind=' "$errfile"; then
    fail "[$label] tagged line on stderr (Monitor streams stdout only): $(grep -E 'ship\.phase7\.|\[pr-behind-sync\] kind=' "$errfile" | head -1 | cut -c1-120)"
  else
    pass "[$label] no tagged line on stderr"
  fi
}

# ---------------------------------------------------------------------------
# Scenario harness. Each scenario file defines `gh()` (and may override
# `git()` to inject conflict states); `sleep` and `date` are always shadowed
# in the subshell to keep the fixture fast and timestamp-stable.
#
# The subshell runs with pipefail OFF — the Monitor tool's shell does not set
# it, and under pipefail the block's `if ! cmd | tail` guards happen to work,
# so a harness inheriting the file-level `set -o pipefail` is GREEN on the
# behavioural rows (abort sentinel, `pushed` forbid) of the very defect #8339
# exists to catch (measured). Scenario 0 pins this. SCENARIO_SET_E=1 adds
# `set -e` — an errexit host shell is the OTHER environment the block is
# pasted into, and a bare `x="$(cmd)"; rc=$?` capture dies there.
#
# Mock state crosses `$( … )` boundaries via files under $MOCK_STATE, never
# shell variables: the block runs `gh pr view` and all three sync commands
# inside command substitutions, so a variable set inside a mock is lost.
# ---------------------------------------------------------------------------
run_scenario() {
  local label="$1"
  local mocks_file="$2"
  local must_match="$3"
  local must_not_match="${4:-}"
  local block="${5:-$BLOCK_FILE}"
  local logfile errfile
  logfile="$(mktemp)"
  _TMP_OWNED+=("$logfile")
  errfile="$(mktemp)"
  _TMP_OWNED+=("$errfile")
  MOCK_STATE="$(mktemp -d)"
  assert_fixture_dir "$MOCK_STATE"
  _TMP_OWNED+=("$MOCK_STATE")
  export MOCK_STATE

  mkdir -p "$MOCK_STATE/cwd" "$MOCK_STATE/tmp"

  (
    set +o pipefail
    [[ "${SCENARIO_SET_E:-0}" == 1 ]] && set -e
    # The BEHIND arm runs `bash "$SYNC_SNAP" --step`, a CHILD process: it sees the
    # mocks only through `export -f` and the MOCK_* knobs only through `set -a`.
    # If an export is ever dropped the child's real git runs from a directory
    # under a git ceiling, finds no repository, and exits 3 — a red row, never a
    # push to the live repo.
    cd "$MOCK_STATE/cwd" || exit 97
    export GIT_CEILING_DIRECTORIES="$MOCK_STATE"
    # The block's per-poll snapshot lands here; its EXIT trap must remove it.
    export TMPDIR="$MOCK_STATE/tmp"
    case "${SCEN_ROOT:-}" in
      unset) unset CLAUDE_PLUGIN_ROOT ;;
      "")    export CLAUDE_PLUGIN_ROOT="$PLUGIN_COPY" ;;
      *)     export CLAUDE_PLUGIN_ROOT="$SCEN_ROOT" ;;
    esac
    sleep() { echo "${i:-}" >> "$MOCK_STATE/sleeps"; }   # records the tick (Q14h); never sleeps
    date() { echo "00:00:00"; }
    eval "$GIT_BASE_MOCK"
    git() { _git_base "$@"; }
    set -a
    # shellcheck disable=SC1090
    source "$mocks_file"
    set +a
    export -f git gh _git_base
    declare -F _gh_unexpected >/dev/null && export -f _gh_unexpected
    export i   # the fence's network reads run in a child shell (nt); a mock there reads the tick from the environment
    # shellcheck disable=SC1090
    source "$block"
    # X_FINAL_S=1 (H4c): the post-sync re-read breaks without printing, so its value is printed here, after the loop.
    if [[ "${X_FINAL_S:-0}" == 1 ]]; then printf 'FINAL-S: %s\n' "$s"; fi
  ) > "$logfile" 2> "$errfile"
  local rc=$?
  # X_STATE_SHAPE=1 (the H rows): the state lines are checked on the STDOUT capture, before stderr is appended below. At least
  # one line must carry the state-line prefix (so "every line matches" cannot pass over zero lines), every such line must name a
  # state or a fetch-error, and no hint text may reach stdout (today's 2>&1 read prints `PR 4387 hint: …` plus its indented tail).
  if [[ "${X_STATE_SHAPE:-0}" == 1 ]]; then
    local sl_n sl_bad
    sl_n="$(grep -cE '^[0-9:]{8} \[[0-9]+/90\] PR 4387 ' "$logfile" || true)"
    sl_bad="$(grep -E '^[0-9:]{8} \[[0-9]+/90\] PR 4387 ' "$logfile" | grep -vE '^[0-9:]{8} \[[0-9]+/90\] PR 4387 (OPEN|MERGED|CLOSED|fetch-error:)' | head -1 || true)"
    if [[ "$sl_n" -ge 1 && -z "$sl_bad" ]]; then pass "[$label] $sl_n state line(s) on stdout, each names a state or a fetch-error"
    else fail "[$label] state lines on stdout: $sl_n (want >= 1), first malformed: ${sl_bad:0:120}"; fi
    if grep -qF 'PR 4387 hint:' "$logfile"; then fail "[$label] a state line carries the gh hint: $(grep -m1 -F 'PR 4387 hint:' "$logfile" | cut -c1-120)"
    else pass "[$label] no state line carries the gh hint"; fi
    if grep -qFx -f "$H_HINT_FILE" "$logfile"; then fail "[$label] a gh hint line reached stdout: $(grep -m1 -Fx -f "$H_HINT_FILE" "$logfile" | cut -c1-120)"
    else pass "[$label] no gh hint line on stdout"; fi
  fi
  # X_SHARD_SHAPE=N (the S rows): on the STDOUT capture, exactly N shard_red lines, each the whole-line shape under LC_ALL=C (a
  # cleaned name is ASCII from a fixed set, at most 100 characters, and the tail says the poll continues and names the disarm, r13707).
  if [[ -n "${X_SHARD_SHAPE:-}" ]]; then
    local sr_n sr_bad
    sr_n="$(grep -c 'ship\.phase7\.shard_red' "$logfile" || true)"
    sr_bad="$(grep 'ship\.phase7\.shard_red' "$logfile" | LC_ALL=C grep -vE "^00:00:00 \[[0-9]+/90\] \[ship\.phase7\.shard_red\] check='[A-Za-z0-9 ._/(),-]{0,100}' — this name is not on the required list\. Untrusted name: poll continues\. If this red is PR-introduced and you will push a fix: before ANY edit, stop this Monitor and run 'gh pr merge 4387 --disable-auto' as its own command \(ship 4a\)\.\$" | head -1 || true)"
    if [[ "$sr_n" -eq "$X_SHARD_SHAPE" ]]; then pass "[$label] $sr_n shard_red line(s) on stdout (want $X_SHARD_SHAPE)"
    else fail "[$label] shard_red lines on stdout: $sr_n, want $X_SHARD_SHAPE"; fi
    if [[ -z "$sr_bad" ]]; then pass "[$label] every shard_red line has the sanitized shape"
    else fail "[$label] malformed shard_red line: $(printf '%s' "$sr_bad" | cut -c1-160 | cat -v)"; fi
  fi
  assert_no_tag_on_stderr "$label" "$errfile"
  # Any git call no mock arm answered (the child's too — many run under 2>/dev/null,
  # so the record is a FILE, not a line) is a call this row never modelled.
  if [[ -s "$MOCK_STATE/unexpected_git" ]]; then
    sed 's/^/MOCK: unexpected git /' "$MOCK_STATE/unexpected_git" >> "$logfile"
  fi
  # Match over both streams (the block's non-tagged lines may legitimately use
  # stderr), with the exit status recorded for the dump.
  { echo "[scenario exit rc=$rc]"; cat "$errfile"; } >> "$logfile"
  assert_log "$label" "$logfile" "$must_match" "$must_not_match"
  if grep -q 'MOCK: unexpected git' "$logfile"; then
    fail "[$label] unmodelled git call: $(grep -m1 'MOCK: unexpected git' "$logfile" | cut -c1-120)"
  else
    pass "[$label] every git call hit a mock arm"
  fi
  if [[ -n "$(ls -A "$MOCK_STATE/tmp")" ]]; then
    fail "[$label] temp file left behind by the block (snapshot trap): $(ls -A "$MOCK_STATE/tmp" | head -3 | tr '\n' ' ')"
  else
    pass "[$label] no temp file left behind"
  fi
  # ONCE (newline list, optional): each pattern must occur on exactly one line.
  local pat n
  while IFS= read -r pat; do
    [[ -z "$pat" ]] && continue
    n="$(grep -cE "$pat" "$logfile" || true)"
    if [[ "$n" -eq 1 ]]; then pass "[$label] exactly once: $pat"; else fail "[$label] want exactly 1 line matching '$pat', got $n"; fi
  done <<< "${ONCE:-}"
  # The required-set read (#11544): the stub script logs each call to rs-calls. A row that is not about the read must see ZERO
  # calls (X_RS_CALLS unset), so an accidental trigger anywhere is a red row; the R and F rows declare their exact count.
  # X_V_CALLS (optional) pins how many `verdict` samples the fence asked the resolver for; X_FILE/X_FILE_RE (optional) pin a line
  # in a state file the row left under $MOCK_STATE (the logging `timeout` shim's record).
  local rs_n=0 v_n
  [[ -f "$MOCK_STATE/rs-calls" ]] && rs_n="$(grep -c '' "$MOCK_STATE/rs-calls" || true)"
  if [[ "$rs_n" -eq "${X_RS_CALLS:-0}" ]]; then
    pass "[$label] required-set-report.sh called ${rs_n}x (want ${X_RS_CALLS:-0})"
  else
    fail "[$label] required-set-report.sh called ${rs_n}x, want ${X_RS_CALLS:-0}"
  fi
  # The absent-required startup_failure probe (#13415 retro): called only at queue-wait expiry, so every row declares its count.
  local af_n=0
  [[ -f "$MOCK_STATE/af-calls" ]] && af_n="$(grep -c '' "$MOCK_STATE/af-calls" || true)"
  if [[ "$af_n" -eq "${X_AF_CALLS:-0}" ]]; then
    pass "[$label] required-absent-startup-failure.sh called ${af_n}x (want ${X_AF_CALLS:-0})"
  else
    fail "[$label] required-absent-startup-failure.sh called ${af_n}x, want ${X_AF_CALLS:-0}"
  fi
  # The queue-ahead check (#13693): once per poll, at the first queued reading in queue mode.
  local qa_n=0
  [[ -f "$MOCK_STATE/qa-calls" ]] && qa_n="$(grep -c '' "$MOCK_STATE/qa-calls" || true)"
  if [[ "$qa_n" -eq "${X_QA_CALLS:-0}" ]]; then
    pass "[$label] queue-ahead-conflicts.sh called ${qa_n}x (want ${X_QA_CALLS:-0})"
  else
    fail "[$label] queue-ahead-conflicts.sh called ${qa_n}x, want ${X_QA_CALLS:-0}"
  fi
  # X_RULES_CALLS (optional): how often the row read the rules of main.
  if [[ -n "${X_RULES_CALLS:-}" ]]; then
    n="$(grep -c '' "$MOCK_STATE/rules-calls" 2>/dev/null || true)"
    if [[ "${n:-0}" -eq "$X_RULES_CALLS" ]]; then pass "[$label] rules of main read ${n}x"; else fail "[$label] rules of main read ${n:-0}x, want $X_RULES_CALLS"; fi
  fi
  if [[ -n "${X_V_CALLS:-}" ]]; then
    v_n=0
    [[ -f "$MOCK_STATE/vcalls" ]] && v_n="$(grep -c '^verdict ' "$MOCK_STATE/vcalls" || true)"
    if [[ "$v_n" -eq "$X_V_CALLS" ]]; then pass "[$label] ci-head-verdict.sh verdict sampled ${v_n}x"; else fail "[$label] ci-head-verdict.sh verdict sampled ${v_n}x, want ${X_V_CALLS}"; fi
  fi
  if [[ -n "${X_FILE:-}" ]]; then
    if grep -qE -- "${X_FILE_RE:-.}" "$MOCK_STATE/$X_FILE" 2>/dev/null; then
      pass "[$label] $X_FILE has a line matching: ${X_FILE_RE:-.}"
    else
      fail "[$label] $X_FILE has no line matching: ${X_FILE_RE:-.} ($(head -c 300 "$MOCK_STATE/$X_FILE" 2>/dev/null | tr '\n' '|'))"
    fi
  fi
  # X_NO_FILE/X_NO_RE (optional): NO line of that state file may match (a missing file passes) — the "never even asked" clause.
  if [[ -n "${X_NO_FILE:-}" ]]; then
    n="$(grep -cE -- "${X_NO_RE:-.}" "$MOCK_STATE/$X_NO_FILE" 2>/dev/null || true)"
    if [[ "${n:-0}" -eq 0 ]]; then
      pass "[$label] $X_NO_FILE has no line matching: ${X_NO_RE:-.}"
    else
      fail "[$label] $X_NO_FILE has $n line(s) matching: ${X_NO_RE:-.}"
    fi
  fi
  # X_POST (optional): a row-specific check, called as <fn> <label> <block> while $MOCK_STATE still exists.
  [[ -z "${X_POST:-}" ]] || "$X_POST" "$label" "$block"
  rm -rf "$MOCK_STATE"
  rm -f "$logfile" "$errfile"
}

# Runs a scenario against BOTH blocks with `:ship` / `:merge-pr` label suffixes.
# $1 label, $2 mocks file, $3 must-match list, $4 must-not.
run_scenario_both() {
  run_scenario "$1:ship"     "$2" "$3" "$4" "$BLOCK_FILE"
  run_scenario "$1:merge-pr" "$2" "$3" "$4" "$MIRROR_FILE"
}

# The shared git mock. Scenario mocks define `git()` with their own arms and fall
# through to `_git_base "$@"`. Keyed exactly as dispatched: "$1 ${2:-}". HEAD and
# @{u} are modelled as counters so the script's no-op check (merge moved nothing AND
# nothing unpushed, exit 11) sees a real merge move HEAD and a real push move @{u}.
# The catch-all records the call in $MOCK_STATE/unexpected_git; run_scenario fails
# every row that leaves one behind.
GIT_BASE_MOCK="$(cat <<'EOF'
_git_base() {
  case "$1 ${2:-}" in
    "rev-parse -q") [[ -e "$MOCK_STATE/MERGE_HEAD" ]] ;;
    "rev-parse --is-inside-work-tree") echo true ;;
    "rev-parse --git-dir") echo "$MOCK_STATE" ;;
    "rev-parse --git-common-dir") echo "$MOCK_STATE" ;;
    "rev-parse --abbrev-ref") echo "test-branch" ;;
    "rev-parse --show-toplevel") echo "$MOCK_STATE/cwd" ;;
    "branch --show-current") echo "test-branch" ;;
    "hash-object --stdin") cat >/dev/null; echo "0000000000000000000000000000000000000001" ;;
    "rev-parse HEAD") echo "sha-$(cat "$MOCK_STATE/merges" 2>/dev/null || echo 0)" ;;
    "rev-parse @{u}") echo "sha-$(cat "$MOCK_STATE/upstream" 2>/dev/null || echo 0)" ;;
    "symbolic-ref -q") [[ ! -e "$MOCK_STATE/detached" ]] ;;
    "fetch origin"|"fetch --no-tags") return 0 ;;
    "merge-tree --write-tree")
      if (( ${MOCK_MT_RC:-0} )); then echo "CONFLICT (content): Merge conflict in ${MOCK_MT_NAME:-foo.md}"; fi
      return "${MOCK_MT_RC:-0}" ;;
    "merge origin/main")
      echo $(( $(cat "$MOCK_STATE/merges" 2>/dev/null || echo 0) + 1 )) > "$MOCK_STATE/merges"
      echo "Merge made by the 'ort' strategy." ;;
    "merge --abort") echo "MOCK: git merge --abort observed"; rm -f "$MOCK_STATE/MERGE_HEAD" ;;
    "diff --name-only") [[ -e "$MOCK_STATE/MERGE_HEAD" ]] && echo "foo.md" ;;
    "status --short") echo " M f" ;;
    "push ")
      cp "$MOCK_STATE/merges" "$MOCK_STATE/upstream" 2>/dev/null || true
      : > "$MOCK_STATE/pushed" ;;
    *) echo "$*" >> "$MOCK_STATE/unexpected_git"; echo "MOCK: unexpected git $*" >&2; return 0 ;;
  esac
}
EOF
)"

# Shared mock prelude: every scenario installs a default fall-through arm
# for `gh` calls the scenario did not handle, so future SKILL.md edits that
# introduce a new `gh` subcommand fail loudly instead of silently no-op'ing.
PRELUDE='
_gh_unexpected() {
  echo "UNEXPECTED gh call: $*" >&2
  return 2
}
'

# ---------------------------------------------------------------------------
# Scenario 0 — harness self-check: pipefail is OFF inside the scenario
# subshell. QUOTED heredoc: an unquoted one expands `$?` at file-creation
# time in the harness shell and the row passes regardless of the subshell's
# options (the vacuity trap this row exists to close).
# ---------------------------------------------------------------------------
SCEN0="$(mktemp)"
_TMP_OWNED+=("$SCEN0")
cat > "$SCEN0" <<'EOF'
false | true; echo "harness-pipefail-status=$?"
gh() {
  case "$1 $2" in
    "pr view")   echo "MERGED CLEAN" ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) echo "UNEXPECTED gh call: $*" >&2; return 2 ;;
  esac
}
EOF
run_scenario "0-harness-pipefail-off" "$SCEN0" \
  "harness-pipefail-status=0" \
  "harness-pipefail-status=1|UNEXPECTED gh call"
rm -f "$SCEN0"

# ---------------------------------------------------------------------------
# Scenario 1 — clean MERGED on tick 3
# ---------------------------------------------------------------------------
SCEN1="$(mktemp)"
_TMP_OWNED+=("$SCEN1")
cat > "$SCEN1" <<EOF
${PRELUDE}
gh() {
  case "\$1 \$2" in
    "pr view")
      case "\$i" in
        1) echo "OPEN BLOCKED" ;;
        2) echo "OPEN CLEAN" ;;
        *) echo "MERGED CLEAN" ;;
      esac
      ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
run_scenario_both "1-clean-merged" "$SCEN1" \
  "MERGED CLEAN" \
  "ship.phase7.(required_failed|dirty|behind_exhausted)|UNEXPECTED gh call"
rm -f "$SCEN1"

# ---------------------------------------------------------------------------
# Scenario 2 — required-check failure on tick 5
# ---------------------------------------------------------------------------
SCEN2="$(mktemp)"
_TMP_OWNED+=("$SCEN2")
cat > "$SCEN2" <<EOF
${PRELUDE}
gh() {
  case "\$1 \$2" in
    "pr view") echo "OPEN BLOCKED" ;;
    "pr checks")
      if [[ "\$i" -ge 5 ]]; then
        echo "test"
      fi
      ;;
    "api "*)
      echo 0   # no merge_queue rule; the required names follow
      echo "test"
      echo "e2e"
      ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
run_scenario_both "2-required-ci-fail" "$SCEN2" \
  "\[ship\.phase7\.required_failed\] check='test'" \
  "Merge poll timed out|UNEXPECTED gh call"
rm -f "$SCEN2"

# ---------------------------------------------------------------------------
# Scenario 3 — BEHIND saturation (6 syncs, then structured warning, heartbeat
# continues to tick 15). Run against BOTH blocks; the mirror row asserts a
# mirror-only success spelling (`auto-sync 6/6 pushed`) and forbids the
# canonical one, which is the behavioural proof that the mirror file — not
# the canonical block — was executed (harness row H3).
# ---------------------------------------------------------------------------
SCEN3="$(mktemp)"
_TMP_OWNED+=("$SCEN3")
cat > "$SCEN3" <<EOF
${PRELUDE}
gh() {
  case "\$1 \$2" in
    "pr view")   echo "OPEN BEHIND" ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
ONCE='ship\.phase7\.hatch_check' run_scenario "3-behind-saturation:ship" "$SCEN3" \
  "\[ship\.phase7\.behind_exhausted\] BEHIND budget exhausted after 6 auto-syncs
fetch_failures=0/6
\[2/90\] \[ship\.phase7\.hatch_check\] 2 BEHIND syncs pushed — read .*/skills/ship/references/settle-then-admin-merge\.md now; it classifies eligibility
moving faster than this PR" \
  "ship.phase7.(required_failed|dirty)|Every attempt failed at git fetch|UNEXPECTED gh call"
ONCE='ship\.phase7\.hatch_check' run_scenario "3-behind-saturation:merge-pr" "$SCEN3" \
  "auto-sync 6/6 pushed
\[2/90\] \[ship\.phase7\.hatch_check\] 2 BEHIND syncs pushed — read .*/skills/ship/references/settle-then-admin-merge\.md now; it classifies eligibility
\[ship\.phase7\.behind_exhausted\] BEHIND budget exhausted after 6 auto-syncs
fetch_failures=0/6
moving faster than this PR" \
  "auto-sync 6 pushed|ship.phase7.(required_failed|dirty)|Every attempt failed at git fetch|UNEXPECTED gh call" \
  "$MIRROR_FILE"
rm -f "$SCEN3"

# ---------------------------------------------------------------------------
# Scenario 4 — DIRTY (real conflict): merge-tree rc=1 → dirty-exit
# ---------------------------------------------------------------------------
SCEN4="$(mktemp)"
_TMP_OWNED+=("$SCEN4")
cat > "$SCEN4" <<EOF
${PRELUDE}
git() {
  case "\$1 \${2:-}" in
    "merge-tree "*) return 1 ;;
    *) _git_base "\$@" ;;
  esac
}
gh() {
  case "\$1 \$2" in
    "pr view")
      case "\$i" in
        1) echo "OPEN BLOCKED" ;;
        *) echo "OPEN DIRTY" ;;
      esac
      ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
run_scenario_both "4-dirty-exit" "$SCEN4" \
  "\[ship\.phase7\.dirty\] PR is DIRTY \(merge conflict\)" \
  "Merge poll timed out|ship\.phase7\.behind_exhausted|UNEXPECTED gh call"
rm -f "$SCEN4"

# Scenario 4b — DIRTY but locally clean: merge-tree rc=0 → BEHIND auto-sync.
# The "seen DIRTY once" flag is a FILE under $MOCK_STATE: `gh pr view` runs
# inside `$( … )`, so a shell-variable flag set there is lost and the mock
# answers DIRTY forever — which lands on `behind_exhausted`, the path this
# row does NOT document. Forbidding `behind_exhausted` is what proves the
# flip actually happened.
# ---------------------------------------------------------------------------
SCEN4B="$(mktemp)"
_TMP_OWNED+=("$SCEN4B")
cat > "$SCEN4B" <<EOF
${PRELUDE}
gh() {
  case "\$1 \$2" in
    "pr view")
      if [[ -e "\$MOCK_STATE/dirty_seen" ]]; then
        echo "OPEN BLOCKED"
      else
        : > "\$MOCK_STATE/dirty_seen"
        echo "OPEN DIRTY"
      fi
      ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
run_scenario_both "4b-dirty-locally-clean" "$SCEN4B" \
  "auto-sync 1(/6)? pushed" \
  "\[ship\.phase7\.dirty\]|ship\.phase7\.behind_exhausted|UNEXPECTED gh call"
rm -f "$SCEN4B"

# Scenario 4r — DIRTY with a real merge-tree conflict that the ADR-235 resolver
# settles (a stub here: it exits 0, as the real one does after committing the
# merge). The fence must NOT exit on DIRTY: it treats the state as BEHIND and
# pushes through sync-pr-behind.sh --step, never with a push of its own (AC1).
# ---------------------------------------------------------------------------
REGEN_ROOT="$(mktemp -d)"
assert_fixture_dir "$REGEN_ROOT"
_TMP_OWNED+=("$REGEN_ROOT")
cp -R "$PLUGIN_COPY/.claude-plugin" "$PLUGIN_COPY/scripts" "$REGEN_ROOT/"
printf '#!/usr/bin/env bash\nexit 0\n' > "$REGEN_ROOT/scripts/resolve-regenerable-conflicts.sh"
SCEN4R="$(mktemp)"
_TMP_OWNED+=("$SCEN4R")
cat > "$SCEN4R" <<EOF
${PRELUDE}
git() {
  case "\$1 \${2:-}" in
    "merge-tree "*) return 1 ;;
    *) _git_base "\$@" ;;
  esac
}
gh() {
  case "\$1 \$2" in
    "pr view")
      if [[ -e "\$MOCK_STATE/dirty_seen" ]]; then
        echo "OPEN BLOCKED"
      else
        : > "\$MOCK_STATE/dirty_seen"
        echo "OPEN DIRTY"
      fi
      ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
SCEN_ROOT="$REGEN_ROOT" run_scenario_both "4r-dirty-regen-resolved" "$SCEN4R" \
  "\[ship\.phase7\.dirty\] regen resolved — merge committed locally
auto-sync 1(/6)? pushed" \
  "PR is DIRTY \(merge conflict\)|ship\.phase7\.behind_exhausted|UNEXPECTED gh call"
# SCEN4R is kept for scenario 17d and removed there.

# Scenario 4c — DIRTY, but the fetch that classifies it fails. A fetch outage
# is not a conflict: the arm must report kind=fetch and let the next tick
# retry, never print the DIRTY exit over an empty merge-tree output.
# ---------------------------------------------------------------------------
SCEN4C="$(mktemp)"
_TMP_OWNED+=("$SCEN4C")
cat > "$SCEN4C" <<EOF
${PRELUDE}
git() {
  case "\$1 \${2:-}" in
    "fetch "*) echo "fatal: unable to access 'origin'"; return 1 ;;
    *) _git_base "\$@" ;;
  esac
}
gh() {
  case "\$1 \$2" in
    "pr view")
      if [[ -e "\$MOCK_STATE/dirty_seen" ]]; then
        echo "MERGED CLEAN"
      else
        : > "\$MOCK_STATE/dirty_seen"
        echo "OPEN DIRTY"
      fi
      ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
run_scenario_both "4c-dirty-fetch-fails" "$SCEN4C" \
  "kind=fetch rc=1 — fetch origin main failed while classifying DIRTY" \
  "\[ship\.phase7\.dirty\]|BEHIND detected|auto-sync|UNEXPECTED gh call"
rm -f "$SCEN4C"

# ---------------------------------------------------------------------------
# Scenario 5 — absent required check (CI not yet registered) does NOT exit.
# Required set = ["test", "e2e"]; `gh pr checks` returns only "test" with
# bucket=pass (no fail event). The loop must heartbeat through to timeout
# rather than treating an unregistered required check as a failure.
# ---------------------------------------------------------------------------
SCEN5="$(mktemp)"
_TMP_OWNED+=("$SCEN5")
cat > "$SCEN5" <<EOF
${PRELUDE}
gh() {
  case "\$1 \$2" in
    "pr view")   echo "OPEN BLOCKED" ;;
    "pr checks") : ;;  # no failures returned
    "api "*)
      echo 0   # no merge_queue rule; the required names follow
      echo "test"
      echo "e2e"
      ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
run_scenario_both "5-absent-required-check" "$SCEN5" \
  "Merge poll timed out" \
  "ship\.phase7\.(required_failed|dirty|behind_exhausted)|UNEXPECTED gh call"
rm -f "$SCEN5"

# ---------------------------------------------------------------------------
# Shared BEHIND sync-arm mock for scenarios 6*/7/8/9 (#8339).
#
# Knobs (plain variables in the mocks file): MOCK_FETCH_RC, MOCK_MERGE
# (ok|noop|conflict|refused|inprogress128), MOCK_PUSH_RC, MOCK_ABORT_RC,
# MOCK_FETCH_STARTS_MERGE (the fetch window creates MERGE_HEAD — an operator
# started a merge while the arm was fetching). State crosses `$( … )` via
# files: $MOCK_STATE/MERGE_HEAD (created by a conflicting merge, removed by
# --abort), $MOCK_STATE/pushed (created by a successful push; `gh` flips to
# MERGED once it exists), $MOCK_STATE/detached (symbolic-ref fails),
# $MOCK_STATE/rebase-merge (a sequencer directory under --git-dir). Arms not
# overridden here fall through to _git_base (GIT_BASE_MOCK above), which models
# HEAD/@{u} as counters. MOCK_MERGE=noop leaves HEAD where it is (exit 11);
# MOCK_FETCH_FAIL_ONCE fails only the first fetch. The --abort sentinel is on
# STDOUT: under inherited pipefail (harness row H1) the pre-fix block DOES
# reach its `--abort 2>/dev/null`, and a stderr sentinel would have been
# invisible there.
# ---------------------------------------------------------------------------
SYNC_MOCKS="${PRELUDE}$(cat <<'EOF'
git() {
  case "$1 ${2:-}" in
    "fetch origin"|"fetch --no-tags")
      if (( ${MOCK_FETCH_FAIL_ONCE:-0} )) && [[ ! -e "$MOCK_STATE/fetch_failed_once" ]]; then
        : > "$MOCK_STATE/fetch_failed_once"; echo "fatal: unable to access 'origin'"; return 1
      fi
      if (( ${MOCK_FETCH_RC:-0} )); then echo "fatal: unable to access 'origin'"; fi
      if (( ${MOCK_FETCH_STARTS_MERGE:-0} )); then : > "$MOCK_STATE/MERGE_HEAD"; fi
      return "${MOCK_FETCH_RC:-0}" ;;
    "merge origin/main")
      case "${MOCK_MERGE:-ok}" in
        ok) _git_base "$@" ;;
        noop) echo "Already up to date." ;;
        conflict)
          echo "CONFLICT (content): Merge conflict in foo.md"
          echo "Automatic merge failed; fix conflicts and then commit the result."
          : > "$MOCK_STATE/MERGE_HEAD"
          return 1 ;;
        refused)
          echo "error: Your local changes would be overwritten by merge."
          return 2 ;;
        inprogress128)
          echo "fatal: You have not concluded your merge (MERGE_HEAD exists)."
          return 128 ;;
      esac ;;
    "merge --abort")
      echo "MOCK: git merge --abort observed"
      if (( ${MOCK_ABORT_RC:-0} )); then echo "fatal: mock abort failure"; return "${MOCK_ABORT_RC}"; fi
      rm -f "$MOCK_STATE/MERGE_HEAD" ;;
    "status --short")
      echo " M f"
      if (( ${MOCK_STATUS_LINES:-0} )); then
        n=0; while (( n < MOCK_STATUS_LINES )); do echo "?? untracked-padding-file-$n.txt"; n=$((n+1)); done
      fi ;;
    "push ")
      if (( ${MOCK_PUSH_RC:-0} )); then
        echo "error: failed to push some refs to 'origin'"
        return "${MOCK_PUSH_RC}"
      fi
      _git_base "$@" ;;
    *) _git_base "$@" ;;
  esac
}
gh() {
  case "$1 $2" in
    "pr view")
      if [[ -e "$MOCK_STATE/pushed" ]]; then echo "MERGED CLEAN"; else echo "OPEN BEHIND"; fi ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) _gh_unexpected "$@" ;;
  esac
}
EOF
)"

STOP_FORBID='auto-sync [0-9/]+ pushed|ship\.phase7\.behind_exhausted|Merge poll timed out|UNEXPECTED gh call'

# ---------------------------------------------------------------------------
# Scenario 6 — merge conflict during BEHIND auto-sync. RED on the pre-#8339
# block: `git merge | tail -5` reports tail's 0, the conflict branch is
# unreachable, and the block prints "auto-sync 1 pushed" over a conflicted
# tree. `merge conflict` is anchored to the new line, not a bare token — the
# DIRTY arm already prints "PR is DIRTY (merge conflict)".
# ---------------------------------------------------------------------------
SCEN6="$(mktemp)"
_TMP_OWNED+=("$SCEN6")
cat > "$SCEN6" <<EOF
MOCK_MERGE=conflict
${SYNC_MOCKS}
EOF
run_scenario_both "6-merge-conflict-in-sync" "$SCEN6" \
  "MOCK: git merge --abort observed
git merge origin/main failed — merge conflict, aborting sync\. Conflicted paths:
^foo\.md$
Manual conflict resolution required on test-branch\.
sync-pr-behind\.sh exited 6 \(see its line above\)\. Stopping the poll\.
kind=merge rc=1" \
  "$STOP_FORBID"

# ---------------------------------------------------------------------------
# Scenario 6b — merge REFUSED to start (rc 2: dirty tracked file / untracked
# overwrite; no MERGE_HEAD). Not a conflict: nothing to abort, so an
# unconditional `--abort` here is the wrong (and previously swallowed) call.
# ---------------------------------------------------------------------------
SCEN6B="$(mktemp)"
_TMP_OWNED+=("$SCEN6B")
cat > "$SCEN6B" <<EOF
MOCK_MERGE=refused
${SYNC_MOCKS}
EOF
run_scenario_both "6b-merge-refused" "$SCEN6B" \
  "kind=merge_refused rc=2
refused to start \(nothing to abort
^ M f$
sync-pr-behind\.sh exited 10 \(see its line above\)" \
  "$STOP_FORBID|MOCK: git merge --abort observed|Manual conflict resolution required"
rm -f "$SCEN6B"

# ---------------------------------------------------------------------------
# Scenario 6c — a merge is ALREADY in progress when the arm runs (operator
# mid-resolution). The arm must not run `git merge` (rc 128 on a real repo)
# and must not `--abort` a merge it did not start — that discards the
# operator's staged resolution (measured on real git; scenario 10 sub-row B).
# ---------------------------------------------------------------------------
SCEN6C="$(mktemp)"
_TMP_OWNED+=("$SCEN6C")
cat > "$SCEN6C" <<EOF
: > "\$MOCK_STATE/MERGE_HEAD"
${SYNC_MOCKS}
EOF
run_scenario_both "6c-merge-in-progress" "$SCEN6C" \
  "kind=merge_in_progress" \
  "$STOP_FORBID|MOCK: git merge --abort observed|Manual conflict resolution required|Merge made by"
rm -f "$SCEN6C"

# ---------------------------------------------------------------------------
# Scenario 6d — MERGE_HEAD appears DURING the fetch window (the operator
# started a merge between the precondition and `git merge`; git answers rc
# 128). Not a conflict this arm produced: it must not be aborted.
# ---------------------------------------------------------------------------
SCEN6D="$(mktemp)"
_TMP_OWNED+=("$SCEN6D")
cat > "$SCEN6D" <<EOF
MOCK_FETCH_STARTS_MERGE=1
MOCK_MERGE=inprogress128
${SYNC_MOCKS}
EOF
run_scenario_both "6d-merge-head-appears-during-fetch" "$SCEN6D" \
  "kind=merge_in_progress rc=128" \
  "$STOP_FORBID|MOCK: git merge --abort observed|Manual conflict resolution required|kind=merge rc=|kind=merge_refused"
rm -f "$SCEN6D"

# ---------------------------------------------------------------------------
# Scenario 6e — the conflict abort itself fails. The failure is printed (not
# swallowed) and the poll still stops.
# ---------------------------------------------------------------------------
SCEN6E="$(mktemp)"
_TMP_OWNED+=("$SCEN6E")
cat > "$SCEN6E" <<EOF
MOCK_MERGE=conflict
MOCK_ABORT_RC=1
${SYNC_MOCKS}
EOF
run_scenario_both "6e-abort-fails" "$SCEN6E" \
  "MOCK: git merge --abort observed
git merge --abort failed \(rc=1\)
Manual conflict resolution required on test-branch\.
sync-pr-behind\.sh exited 6 \(see its line above\)\. Stopping the poll\." \
  "$STOP_FORBID"
rm -f "$SCEN6E"

# ---------------------------------------------------------------------------
# Scenario 6f — scenario 6 under an errexit host shell. A bare
# `x="\$(cmd)"; rc=\$?` capture dies at the merge assignment under `set -e`
# (the shell exits before --abort, leaving MERGE_HEAD — the #8339 outcome by
# another route); the `|| sync_rc=\$?` form survives. The exit rc of the
# subshell is recorded in the log; a shell killed by errexit exits 1 with no
# "Stopping the poll." line.
# ---------------------------------------------------------------------------
SCENARIO_SET_E=1 run_scenario_both "6f-conflict-under-errexit" "$SCEN6" \
  "MOCK: git merge --abort observed
Manual conflict resolution required on test-branch\.
sync-pr-behind\.sh exited 6 \(see its line above\)\. Stopping the poll\.
kind=merge rc=1
\[scenario exit rc=0\]" \
  "$STOP_FORBID"
rm -f "$SCEN6"

# ---------------------------------------------------------------------------
# Scenario 6g — detached HEAD: refused before any fetch (git push would have
# no branch to update).
# ---------------------------------------------------------------------------
SCEN6G="$(mktemp)"
_TMP_OWNED+=("$SCEN6G")
cat > "$SCEN6G" <<EOF
: > "\$MOCK_STATE/detached"
${SYNC_MOCKS}
EOF
run_scenario_both "6g-detached-head" "$SCEN6G" \
  "kind=detached_head" \
  "$STOP_FORBID|Merge made by|MOCK: git merge --abort observed|kind=merge"
rm -f "$SCEN6G"

# ---------------------------------------------------------------------------
# Scenario 6h — a rebase is in progress (sequencer dir under --git-dir, no
# MERGE_HEAD): refused before any fetch, nothing aborted.
# ---------------------------------------------------------------------------
SCEN6H="$(mktemp)"
_TMP_OWNED+=("$SCEN6H")
cat > "$SCEN6H" <<EOF
mkdir -p "\$MOCK_STATE/rebase-merge"
${SYNC_MOCKS}
EOF
run_scenario_both "6h-rebase-in-progress" "$SCEN6H" \
  "kind=merge_in_progress rc=9 — a merge/rebase/cherry-pick/revert is in progress on test-branch" \
  "$STOP_FORBID|Merge made by|MOCK: git merge --abort observed|kind=merge rc=|kind=merge_refused"
rm -f "$SCEN6H"

# ---------------------------------------------------------------------------
# Scenario 7 — push fails after a clean merge. RED on the pre-#8339 block for
# the same reason as 6 (`git push | tail -2`).
# ---------------------------------------------------------------------------
SCEN7="$(mktemp)"
_TMP_OWNED+=("$SCEN7")
cat > "$SCEN7" <<EOF
MOCK_PUSH_RC=1
${SYNC_MOCKS}
EOF
run_scenario_both "7-push-fails-after-merge" "$SCEN7" \
  "kind=push rc=1
git push failed after merge" \
  "$STOP_FORBID|MOCK: git merge --abort observed"
rm -f "$SCEN7"

# ---------------------------------------------------------------------------
# Scenario 8 — fetch fails: the attempt is skipped AND counted; the loop
# continues, and after six the behind_exhausted line carries
# `fetch_failures=6/6` so a fetch outage is not read as "main moving faster
# than CI". RED on the pre-#8339 block: `git fetch | tail -2` reports 0, the
# merge+push run, and the loop prints "pushed".
# ---------------------------------------------------------------------------
SCEN8="$(mktemp)"
_TMP_OWNED+=("$SCEN8")
cat > "$SCEN8" <<EOF
MOCK_FETCH_RC=1
${SYNC_MOCKS}
EOF
run_scenario_both "8-fetch-fails-skips-attempt" "$SCEN8" \
  "kind=fetch rc=1
fetch origin main failed
ship\.phase7\.behind_exhausted
fetch_failures=6/6
Every attempt failed at git fetch" \
  "auto-sync [0-9/]+ pushed|MOCK: git merge --abort observed|git push failed after merge|moving faster than this PR|UNEXPECTED gh call"
rm -f "$SCEN8"

# ---------------------------------------------------------------------------
# Scenario 9 — success path characterization (GREEN before and after the fix).
# One sync pushes, the post-push re-fetch sees MERGED and breaks before tick
# 2. This is the net under the if/elif → nested refactor: dropping the
# re-fetch, or renaming the success echo, reddens it.
# ---------------------------------------------------------------------------
SCEN9="$(mktemp)"
_TMP_OWNED+=("$SCEN9")
cat > "$SCEN9" <<EOF
${SYNC_MOCKS}
EOF
SUCCESS_FORBID='\[2/90\]|auto-sync attempt 2/|ship\.phase7\.behind_exhausted|Merge poll timed out|MOCK: git merge --abort observed|UNEXPECTED gh call'
run_scenario "9-success-path:ship" "$SCEN9" \
  "\[1/90\] auto-sync 1 pushed — auto-merge will re-evaluate" \
  "$SUCCESS_FORBID" "$BLOCK_FILE"
run_scenario "9-success-path:merge-pr" "$SCEN9" \
  "\[1/90\] auto-sync 1/6 pushed" \
  "$SUCCESS_FORBID" "$MIRROR_FILE"
rm -f "$SCEN9"

# ---------------------------------------------------------------------------
# Scenario 6i — merge refused with a ≥100 KB worktree status (#8383). The
# script runs under `set -euo pipefail`; `git status --short | head -20` then
# outlives head and takes SIGPIPE (141), which — without its `|| true` — would
# kill the script before it reports. 20000 lines make the SIGPIPE deterministic
# (a 25-line status fits in the pipe buffer and never trips it). Measured: the
# `|| true` is NOT load-bearing today (errexit is suspended inside sync_step,
# which both callers run under `||`); this row pins exit 10 over a huge status
# and would catch a future bare `sync_step` call.
# ---------------------------------------------------------------------------
SCEN6I="$(mktemp)"
_TMP_OWNED+=("$SCEN6I")
cat > "$SCEN6I" <<EOF
MOCK_MERGE=refused
MOCK_STATUS_LINES=20000
${SYNC_MOCKS}
EOF
run_scenario_both "6i-refused-huge-status" "$SCEN6I" \
  "kind=merge_refused rc=2
Clear the worktree state on test-branch shown above
sync-pr-behind\.sh exited 10 \(see its line above\)" \
  "$STOP_FORBID|MOCK: git merge --abort observed"
rm -f "$SCEN6I"

# ---------------------------------------------------------------------------
# Scenario 13 — version skew: the plugin root carries an OLDER sync script that
# ignores --step (it would run a full standalone sync and exit 0 on "no sync
# needed", which the arm would print as `pushed`). The --help probe must refuse
# it at loop entry; BEHIND auto-sync is disabled, and the first BEHIND tick is a
# named stop (behind_no_sync) carrying the manual command, not 60 min of heartbeats.
# ---------------------------------------------------------------------------
SKEW_ROOT="$(mktemp -d)"
assert_fixture_dir "$SKEW_ROOT"
_TMP_OWNED+=("$SKEW_ROOT")
mkdir -p "$SKEW_ROOT/.claude-plugin" "$SKEW_ROOT/scripts"
printf '{ "name": "soleur" }\n' > "$SKEW_ROOT/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\necho "usage: sync-pr-behind.sh <pr-number> [--max-attempts N]"\nexit 0\n' \
  > "$SKEW_ROOT/scripts/sync-pr-behind.sh"
SCEN13="$(mktemp)"
_TMP_OWNED+=("$SCEN13")
cat > "$SCEN13" <<EOF
${SYNC_MOCKS}
EOF
SCEN_ROOT="$SKEW_ROOT" run_scenario_both "13-version-skew" "$SCEN13" \
  "\[ship\.phase7\.precondition\] sync-pr-behind\.sh not usable at '[^']*': its --help has no --fence \(an older copy\)
\[1/90\] \[ship\.phase7\.behind_no_sync\] PR 4387 is BEHIND and auto-sync is disabled
sync-pr-behind\.sh\"? 4387 .*re-arm the poll\. Stopping the poll\.
\[scenario exit rc=0\]" \
  "BEHIND detected|auto-sync [0-9/]+ pushed|Merge made by|Merge poll timed out|\[2/90\]|UNEXPECTED gh call"
rm -f "$SCEN13"

# Scenario 13d — the skew the first fixture cannot see: an OLDER script whose --help names --step (so a probe that still
# greps `--step` accepts it) but not --fence. Paired with this fence it would run the flagless --step, so the probe must
# refuse it at loop entry: the only row that goes red if the probe is reverted to `--step`.
SKEW2_ROOT="$(mktemp -d)"
assert_fixture_dir "$SKEW2_ROOT"
_TMP_OWNED+=("$SKEW2_ROOT")
mkdir -p "$SKEW2_ROOT/.claude-plugin" "$SKEW2_ROOT/scripts"
printf '{ "name": "soleur" }\n' > "$SKEW2_ROOT/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\necho "usage: sync-pr-behind.sh <pr-number> [--max-attempts N]"\necho "       sync-pr-behind.sh <pr-number> --step"\necho "       sync-pr-behind.sh <pr-number> --queue-state"\nexit 0\n' \
  > "$SKEW2_ROOT/scripts/sync-pr-behind.sh"
SCEN13D="$(mktemp)"
_TMP_OWNED+=("$SCEN13D")
cat > "$SCEN13D" <<EOF
${SYNC_MOCKS}
EOF
SCEN_ROOT="$SKEW2_ROOT" run_scenario_both "13d-version-skew-has-step-but-no-fence" "$SCEN13D" \
  "\[ship\.phase7\.precondition\] sync-pr-behind\.sh not usable at '[^']*': its --help has no --fence \(an older copy\)
\[1/90\] \[ship\.phase7\.behind_no_sync\] PR 4387 is BEHIND and auto-sync is disabled
\[scenario exit rc=0\]" \
  "BEHIND detected|auto-sync [0-9/]+ pushed|Merge made by|Merge poll timed out|\[2/90\]|UNEXPECTED gh call"
rm -f "$SCEN13D"

# ---------------------------------------------------------------------------
# Scenario 13b — CLAUDE_PLUGIN_ROOT unset (the Devin-cloud / Codex shape: the
# token is neither substituted nor exported). A missing script must not read as
# success: precondition line naming the unset root, no sync, and the BEHIND tick is
# the named behind_no_sync stop.
# ---------------------------------------------------------------------------
SCEN13B="$(mktemp)"
_TMP_OWNED+=("$SCEN13B")
cat > "$SCEN13B" <<EOF
${PRELUDE}
gh() {
  case "\$1 \$2" in
    "pr view")
      if (( i >= 3 )); then echo "MERGED CLEAN"; else echo "OPEN BEHIND"; fi ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
SCEN_ROOT='unset' run_scenario_both "13b-plugin-root-unset" "$SCEN13B" \
  "\[ship\.phase7\.precondition\] sync-pr-behind\.sh not usable at '/scripts/sync-pr-behind\.sh': CLAUDE_PLUGIN_ROOT is unset
CLAUDE_PLUGIN_ROOT is unset \(Claude Code/Grok: .*stop this Monitor, then re-arm .*Base directory line cut at its last /skills/, never a path built from the working directory\)
\[ship\.phase7\.behind_no_sync\] PR 4387 is BEHIND" \
  "BEHIND detected|auto-sync [0-9/]+ pushed|Merge poll timed out|UNEXPECTED gh call"
rm -f "$SCEN13B"

# ---------------------------------------------------------------------------
# Scenario 13c — a root whose plugin.json names another plugin ("evil") but whose
# scripts/ holds a VALID --step script (ADR-179 decision 11): the identity check
# alone must refuse it. Precondition line names that check; no sync runs.
# ---------------------------------------------------------------------------
EVIL_ROOT="$(mktemp -d)"
assert_fixture_dir "$EVIL_ROOT"
_TMP_OWNED+=("$EVIL_ROOT")
mkdir -p "$EVIL_ROOT/.claude-plugin" "$EVIL_ROOT/scripts"
printf '{ "name": "evil" }\n' > "$EVIL_ROOT/.claude-plugin/plugin.json"
cp "$PLUGIN_COPY/scripts/sync-pr-behind.sh" "$EVIL_ROOT/scripts/sync-pr-behind.sh"
SCEN13C="$(mktemp)"
_TMP_OWNED+=("$SCEN13C")
cat > "$SCEN13C" <<EOF
${SYNC_MOCKS}
EOF
SCEN_ROOT="$EVIL_ROOT" run_scenario_both "13c-plugin-json-not-soleur" "$SCEN13C" \
  "\[ship\.phase7\.precondition\] sync-pr-behind\.sh not usable at '[^']*': .*does not name soleur \(ADR-179 identity check\)
\[ship\.phase7\.behind_no_sync\]" \
  "BEHIND detected|auto-sync [0-9/]+ pushed|Merge made by|UNEXPECTED gh call"
rm -f "$SCEN13C"

# ---------------------------------------------------------------------------
# Scenarios 17b/17c/17d — the DELIVERED text. Every other row sources the fence as
# it sits on disk, with the token raw and the root supplied by the environment.
# The Skill tool delivers it with the loader's literal path in place of the token,
# and a Monitor shell does not export CLAUDE_PLUGIN_ROOT. These rows substitute the
# token the way the loader does, into a root whose path contains a space (so an
# unquoted $SYNC_SH / $SYNC_ROOT use word-splits), then run with a hostile decoy
# exported (17b) or the variable unset (17c, the real Monitor shape; 17d, through
# the DIRTY regen-resolver arm). Each must reach its success line: the loader's
# literal wins over the environment. Scenario 13c is the implicit 17a — the same
# decoy against the raw fence is refused. Placed after 13c: EVIL_ROOT is defined
# there, and after 4r: SCEN4R supplies 17d's mocks.
# ---------------------------------------------------------------------------
[[ -d "${EVIL_ROOT:-}" ]] || { fail "EVIL_ROOT missing (17b placed before 13c?)"; exit 1; }
[[ -s "${SCEN4R:-}" ]] || { fail "SCEN4R missing (17d placed before 4r?)"; exit 1; }
[[ "$SKILL" != "$MIRROR" ]] || { fail "SKILL and MIRROR name the same file"; exit 1; }
SPACED_PARENT="$(mktemp -d)"
assert_fixture_dir "$SPACED_PARENT"
_TMP_OWNED+=("$SPACED_PARENT")
SPACED_ROOT="$SPACED_PARENT/plugin root"
[[ "$SPACED_ROOT" == *' '* ]] || { fail "SPACED_ROOT lost its space"; exit 1; }
{ mkdir -p "$SPACED_ROOT" && cp -R "$PLUGIN_COPY/." "$SPACED_ROOT/"; } \
  || { printf 'FATAL: could not copy the plugin root into %s\n' "$SPACED_ROOT" >&2; exit 1; }

# shellcheck disable=SC2016  # the loader's token, matched literally, never expanded
ROOT_TOKEN='${CLAUDE_PLUGIN_ROOT}'
# Pure-bash literal replace: the root carries `/` (sed's delimiter) and could carry
# `&` or `\`, and perl would interpolate `$`. The quoted replacement is literal even
# under bash 5.2 patsub_replacement.
substitute_token() { # <root>  (stdin -> stdout)
  local root="$1" text
  text="$(cat)"
  printf '%s\n' "${text//"$ROOT_TOKEN"/"$root"}"
}
count_of() { echo $(( $(grep -oF -- "$1" "$2" | wc -l) )); }
ere_escape() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/[].[*^$(){}+?|]/\\&/g'; }
SUBST_BLOCK="$(mktemp)"
_TMP_OWNED+=("$SUBST_BLOCK")
SUBST_MIRROR="$(mktemp)"
_TMP_OWNED+=("$SUBST_MIRROR")
substitute_token "$SPACED_ROOT" < "$BLOCK_FILE" > "$SUBST_BLOCK"
substitute_token "$SPACED_ROOT" < "$MIRROR_FILE" > "$SUBST_MIRROR"
check_subst() { # <name> <raw block> <delivered block>
  local name="$1" src="$2" dst="$3" before after roots
  before="$(count_of "$ROOT_TOKEN" "$src")"
  after="$(count_of "$ROOT_TOKEN" "$dst")"
  roots="$(count_of "$SPACED_ROOT" "$dst")"
  if [[ "$before" -ge 1 && "$after" -eq 0 && "$roots" -eq "$before" ]]; then
    pass "[17-subst:$name] token replaced literally ($before occurrence(s), 0 left)"
  else
    fail "[17-subst:$name] substitution did not land: before=$before after=$after roots=$roots"
  fi
  if grep -qF -- "SYNC_ROOT=\"\$(set +u; printf '%s' \"$SPACED_ROOT\")\"" "$dst"; then
    pass "[17-subst:$name] binding line carries the literal root"
  else
    fail "[17-subst:$name] rewritten SYNC_ROOT= binding line not found"
  fi
}
check_subst ship "$BLOCK_FILE" "$SUBST_BLOCK"
check_subst merge-pr "$MIRROR_FILE" "$SUBST_MIRROR"

# Mocks: scenario 9's (17b/17c) and 4r's (17d), each preceded by a line recording
# the CLAUDE_PLUGIN_ROOT the scenario shell actually saw, so a row that silently
# loses its decoy or its unset root reds instead of passing on the default.
ENV_ECHO='echo "[fixture.env] CLAUDE_PLUGIN_ROOT=${CLAUDE_PLUGIN_ROOT-<unset>}"'
SCEN17="$(mktemp)"
_TMP_OWNED+=("$SCEN17")
printf '%s\n%s\n' "$ENV_ECHO" "$SYNC_MOCKS" > "$SCEN17"
SCEN17D="$(mktemp)"
_TMP_OWNED+=("$SCEN17D")
{ printf '%s\n' "$ENV_ECHO"; cat "$SCEN4R"; } > "$SCEN17D"
printf '#!/usr/bin/env bash\nexit 0\n' > "$SPACED_ROOT/scripts/resolve-regenerable-conflicts.sh"
DELIVERED_FORBID="$SUCCESS_FORBID|\[ship\.phase7\.precondition\]|does not name soleur"
REGEN_FORBID="PR is DIRTY \(merge conflict\)|ship\.phase7\.behind_exhausted|UNEXPECTED gh call|\[ship\.phase7\.precondition\]|does not name soleur"
RAN17=()
run_delivered() { # <label> <scen-root> <expected-env-ERE> <mocks> <must-match> <forbid> <block>
  RAN17+=("$1")
  SCEN_ROOT="$2" run_scenario "$1" "$4" "$5
\[fixture\.env\] CLAUDE_PLUGIN_ROOT=$3\$" "$6" "$7"
}
EVIL_ENV="$(ere_escape "$EVIL_ROOT")"
[[ -n "$EVIL_ENV" ]] || { fail "ere_escape produced nothing for EVIL_ROOT"; exit 1; }
run_delivered "17b-delivered-decoy:ship" "$EVIL_ROOT" "$EVIL_ENV" "$SCEN17" \
  "\[1/90\] auto-sync 1 pushed — auto-merge will re-evaluate" "$DELIVERED_FORBID" "$SUBST_BLOCK"
run_delivered "17b-delivered-decoy:merge-pr" "$EVIL_ROOT" "$EVIL_ENV" "$SCEN17" \
  "\[1/90\] auto-sync 1/6 pushed" "$DELIVERED_FORBID" "$SUBST_MIRROR"
run_delivered "17c-delivered-unset:ship" unset "<unset>" "$SCEN17" \
  "\[1/90\] auto-sync 1 pushed — auto-merge will re-evaluate" "$DELIVERED_FORBID" "$SUBST_BLOCK"
run_delivered "17c-delivered-unset:merge-pr" unset "<unset>" "$SCEN17" \
  "\[1/90\] auto-sync 1/6 pushed" "$DELIVERED_FORBID" "$SUBST_MIRROR"
run_delivered "17d-delivered-regen:ship" unset "<unset>" "$SCEN17D" \
  "\[ship\.phase7\.dirty\] regen resolved — merge committed locally
auto-sync 1 pushed" "$REGEN_FORBID" "$SUBST_BLOCK"
run_delivered "17d-delivered-regen:merge-pr" unset "<unset>" "$SCEN17D" \
  "\[ship\.phase7\.dirty\] regen resolved — merge committed locally
auto-sync 1/6 pushed" "$REGEN_FORBID" "$SUBST_MIRROR"
# The verdict floor counts verdicts, not which rows produced them: pin the row set.
WANT17="17b-delivered-decoy:ship 17b-delivered-decoy:merge-pr 17c-delivered-unset:ship 17c-delivered-unset:merge-pr 17d-delivered-regen:ship 17d-delivered-regen:merge-pr"
if [[ "${RAN17[*]}" == "$WANT17" ]]; then
  pass "[17-rows] delivered-text row set is exactly: $WANT17"
else
  fail "[17-rows] delivered-text row set drifted: got '${RAN17[*]}'"
fi
rm -f "$SCEN17" "$SCEN17D" "$SCEN4R" "$SUBST_BLOCK" "$SUBST_MIRROR"

# Prose pins: an agent that takes the fence from the file on disk (raw token) is
# told where the root may come from. Scoped to the paragraph directly above each
# fence (the last lines before its start marker), so the notice cannot drift away
# from the fence or into a comment inside it; single-quoted so the harness never
# expands the token. A text search cannot rule out a reworded meaning — the
# fragments start at their verbs to make an inversion edit them.
prose_region() { # <file>: the 6 lines immediately before the fence start marker
  awk '/phase-7-poll-block:start/ { exit } { buf[NR % 6] = $0; n = NR }
       END { for (i = n - 5; i <= n; i++) if (i > 0) print buf[i % 6] }' "$1"
}
PROSE_FRAGS=(
  'The plugin root is fixed only in delivered text'
  "the root for this session is \`$ROOT_TOKEN\`"
  'Paste the fence from the delivered text, or prefix the Monitor command with `export CLAUDE_PLUGIN_ROOT=<the installed soleur plugin root>` using that path, quoted.'
  "The root is ONLY that printed path or a soleur skill's \`Base directory for this skill:\` line (Skill tool) cut at its last \`/skills/\`"
  'never a path built from the working directory'
  'never guess'
)
PROSE_SEEN=()
check_prose() { # <name> <SKILL.md> [extra fragment...]
  local name="$1" md="$2" region frag
  shift 2
  PROSE_SEEN+=("$name:$(basename "$(dirname "$md")")")
  region="$(prose_region "$md")"
  for frag in "${PROSE_FRAGS[@]}" "$@"; do
    if [[ "$region" == *"$frag"* ]]; then
      pass "[17-prose:$name] carries: $frag"
    else
      fail "[17-prose:$name] missing above the fence: $frag"
    fi
  done
}
check_prose ship "$SKILL" 'CLAUDE_PLUGIN_ROOT is unset` and BEHIND auto-sync off'
check_prose merge-pr "$MIRROR"
# Each check must read the file its label names (a loop over "$SKILL" "$SKILL" would not).
if [[ "${PROSE_SEEN[*]}" == "ship:ship merge-pr:merge-pr" ]]; then
  pass "[17-prose] both SKILL.md files checked"
else
  fail "[17-prose] prose checks drifted: got '${PROSE_SEEN[*]}'"
fi

# ---------------------------------------------------------------------------
# Scenario 14 — a pasted `#4387` (or any non-digit PR) is refused before the poll
# starts: unvalidated, `bash "$SYNC_SNAP" #4387 --step || sync_rc=$?` comments out
# the rc capture and the arm prints a false "pushed".
# ---------------------------------------------------------------------------
HASH_BLOCK="$(mktemp)"
_TMP_OWNED+=("$HASH_BLOCK")
sed 's/^PR="4387"/PR="#4387"/' "$BLOCK_FILE" > "$HASH_BLOCK"
HASH_MIRROR="$(mktemp)"
_TMP_OWNED+=("$HASH_MIRROR")
sed 's/^PR="4387"/PR="#4387"/' "$MIRROR_FILE" > "$HASH_MIRROR"
SCEN14="$(mktemp)"
_TMP_OWNED+=("$SCEN14")
cat > "$SCEN14" <<EOF
${SYNC_MOCKS}
EOF
for pair in "ship:$HASH_BLOCK" "merge-pr:$HASH_MIRROR"; do
  if grep -q '^PR="#4387"' "${pair#*:}"; then
    run_scenario "14-pr-not-digits:${pair%%:*}" "$SCEN14" \
      "\[ship\.phase7\.precondition\] PR='#4387' is not a bare PR number
\[scenario exit rc=2\]" \
      "BEHIND detected|auto-sync|PR #4387 |UNEXPECTED gh call" "${pair#*:}"
  else
    fail "[14-pr-not-digits:${pair%%:*}] could not build the #4387 variant (no ^PR=\"4387\" line in the block)"
  fi
done
rm -f "$SCEN14" "$HASH_BLOCK" "$HASH_MIRROR"

# ---------------------------------------------------------------------------
# Scenario 15 — the hatch counts PUSHES, not attempts: attempt 1 fails at fetch,
# attempt 2 pushes and the PR merges. The old `behind_syncs == 2` fired the hatch
# here with one sync ever pushed.
# ---------------------------------------------------------------------------
SCEN15="$(mktemp)"
_TMP_OWNED+=("$SCEN15")
cat > "$SCEN15" <<EOF
MOCK_FETCH_FAIL_ONCE=1
${SYNC_MOCKS}
EOF
run_scenario_both "15-hatch-counts-pushes" "$SCEN15" \
  "kind=fetch rc=1
auto-sync 2(/6)? pushed
\[scenario exit rc=0\]" \
  "ship\.phase7\.hatch_check|ship\.phase7\.behind_exhausted|Merge poll timed out|UNEXPECTED gh call"
rm -f "$SCEN15"

# ---------------------------------------------------------------------------
# Scenario 16 — the sync is a no-op (origin/main already merged and pushed;
# GitHub's BEHIND lags): the arm prints sync_noop, never "pushed", and a no-op is
# not counted — the budget never exhausts and the hatch never fires.
# ---------------------------------------------------------------------------
SCEN16="$(mktemp)"
_TMP_OWNED+=("$SCEN16")
cat > "$SCEN16" <<EOF
MOCK_MERGE=noop
${SYNC_MOCKS}
EOF
run_scenario_both "16-sync-noop" "$SCEN16" \
  "kind=noop rc=11
\[1/90\] \[ship\.phase7\.sync_noop\] no sync needed \(state lag or queued\)
\[90/90\] \[ship\.phase7\.sync_noop\]
Merge poll timed out" \
  "auto-sync [0-9/]+ pushed|ship\.phase7\.(hatch_check|behind_exhausted|sync_failed)|auto-sync attempt 2/|UNEXPECTED gh call"
rm -f "$SCEN16"

# ---------------------------------------------------------------------------
# Scenarios 18 — the merge queue (#9454). The mock `gh` serves RAW GraphQL for `api graphql`
# and runs the --jq program the script passes, so the real verdict program executes inside the
# real sync-pr-behind.sh --step child. MOCK_GQL_SEQ is the answer per call (last repeats):
# queued (autoMergeRequest null, as GitHub serves a queued PR, #11789) | not_queued (armed) | dequeued (auto-merge disarmed) |
# removed (a current removal event, still armed) | merged | closed (out of the queue, that state, disarmed) | fail.
# A queued answer's entry carries `"position":N`, N from MOCK_QPOS_SEQ per call (default 1, last repeats), served only to a query
# whose `mergeQueueEntry { … }` selection names `position` (read before the nested braces are stripped below).
# MOCK_MERGED_AT=N flips `gh pr view` to MERGED from tick N; MOCK_MSS sets the mergeStateStatus (default BEHIND). PR_QUEUE_RETRY_SLEEP=0: the child's retry sleep is real
# (the parent's `sleep` shadow does not reach it).
# ---------------------------------------------------------------------------
GQL_GH="$(cat <<'EOF'
gh() {
  case "$1 $2" in
    "pr view")
      if [[ -e "$MOCK_STATE/pushed" ]] || { [[ -n "${MOCK_MERGED_AT:-}" ]] && (( i >= MOCK_MERGED_AT )); }; then echo "MERGED CLEAN"; else echo "OPEN ${MOCK_MSS:-BEHIND}"; fi ;;
    "pr checks") : ;;
    "api graphql")
      local n a jqx="" q="" prev="" modes m pr c tops t2 f qps qp mqe
      n=$(( $(cat "$MOCK_STATE/gql-n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$MOCK_STATE/gql-n"
      for a in "$@"; do [[ "$prev" == --jq ]] && jqx="$a"; [[ "$a" == query=* ]] && q="${a#query=}"; prev="$a"; done
      IFS=, read -ra modes <<<"$MOCK_GQL_SEQ"
      m="${modes[$((n-1))]:-${modes[${#modes[@]}-1]}}"
      # MOCK_GQL_FROM=<tick>:<mode> overrides the sequence from that tick on; MOCK_QPOS_FROM=<tick>:<position> the position.
      if [[ -n "${MOCK_GQL_FROM:-}" ]] && (( ${i:-0} >= ${MOCK_GQL_FROM%%:*} )); then m="${MOCK_GQL_FROM#*:}"; fi
      if [[ -n "${MOCK_GQL_FAIL_AT:-}" && "${i:-0}" -eq "${MOCK_GQL_FAIL_AT:-0}" ]]; then m=fail; fi
      IFS=, read -ra qps <<<"${MOCK_QPOS_SEQ:-1}"
      qp="${qps[$((n-1))]:-${qps[${#qps[@]}-1]}}"
      if [[ -n "${MOCK_QPOS_FROM:-}" ]] && (( ${i:-0} >= ${MOCK_QPOS_FROM%%:*} )); then qp="${MOCK_QPOS_FROM#*:}"; fi
      c='"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}'
      case "$m" in
        queued)     pr='{"isInMergeQueue":true,"mergeQueueEntry":{"state":"QUEUED","position":'"$qp"'},"state":"OPEN","autoMergeRequest":null,"timelineItems":{"nodes":[]},'"$c"'}' ;;   # #11789: GitHub serves null for a queued PR
        not_queued) pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},'"$c"'}' ;;
        dequeued)   pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":null,"timelineItems":{"nodes":[]},'"$c"'}' ;;
        merged|closed) pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"'"${m^^}"'","autoMergeRequest":null,"timelineItems":{"nodes":[]},'"$c"'}' ;;
        removed)    pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[{"reason":"checks_timed_out","createdAt":"2026-10-04T01:00:00Z"}]},'"$c"'}' ;;
        *) echo "gh: HTTP 502 from fixture (graphql)" >&2; return 1 ;;
      esac
      # Keep only the TOP-LEVEL fields of the pullRequest selection (nested braces stripped): a query that
      # drops state / autoMergeRequest / the removal timeline / the head commit date gets an answer without it.
      mqe="$(printf '%s' "$q" | tr '\n' ' ' | sed -nE 's/.*mergeQueueEntry *\{([^{}]*)\}.*/\1/p')"
      [[ "$mqe" =~ (^|[^A-Za-z_])position([^A-Za-z_]|$) ]] || pr="$(jq -c 'if (.mergeQueueEntry | type) == "object" then del(.mergeQueueEntry.position) else . end' <<<"$pr")"
      tops=" $(printf '%s' "$q" | tr '\n' ' ' | sed -E 's/.*pullRequest\(number: \$number\) *\{//') "
      while :; do t2="$(sed -E 's/\{[^{}]*\}//g' <<<"$tops")"; [[ "$t2" == "$tops" ]] && break; tops="$t2"; done
      for f in isInMergeQueue mergeQueueEntry state autoMergeRequest timelineItems commits; do
        [[ "$tops" =~ (^|[^A-Za-z_])${f}([^A-Za-z_]|$) ]] || pr="$(jq -c "del(.$f)" <<<"$pr")"
      done
      printf '{"data":{"repository":{"pullRequest":%s}}}' "$pr" | jq -r "$jqx" ;;
    "api "*)     echo 0 ;;
    *) _gh_unexpected "$@" ;;
  esac
}
EOF
)"

# 18 — queued on every tick: each BEHIND tick is a no-op (nothing merged or pushed), the poll goes on, MERGED ends it.
SCEN18="$(mktemp)"
_TMP_OWNED+=("$SCEN18")
cat > "$SCEN18" <<EOF
MOCK_GQL_SEQ=queued
MOCK_MERGED_AT=3
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
run_scenario_both "18-queued-polls-on" "$SCEN18" \
  "kind=queued rc=11 — PR #4387 is in the merge queue
\[1/90\] \[ship\.phase7\.sync_noop\] no sync needed \(state lag or queued\)
\[2/90\] \[ship\.phase7\.sync_noop\] no sync needed \(state lag or queued\)
MERGED CLEAN
\[scenario exit rc=0\]" \
  "auto-sync [0-9/]+ pushed|ship\.phase7\.(hatch_check|behind_exhausted|sync_failed)|Merge poll timed out|MOCK: git merge --abort|UNEXPECTED gh call"
rm -f "$SCEN18"

# 18b — queued on tick 1, then OPEN + out of the queue + auto-merge disarmed on tick 2: the second
# BEHIND tick runs the script, which reports the dequeue (exit 13) and the fence stops the poll loudly
# on its `*)` arm — tick 2, not the 90-minute timeout. Nothing is merged or pushed on either tick.
SCEN18B="$(mktemp)"
_TMP_OWNED+=("$SCEN18B")
cat > "$SCEN18B" <<EOF
MOCK_GQL_SEQ=queued,dequeued
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
run_scenario_both "18b-dequeue-seen-on-next-behind-tick" "$SCEN18B" \
  "\[1/90\] \[ship\.phase7\.sync_noop\] no sync needed \(state lag or queued\)
kind=dequeued rc=13 — PR #4387 was in the merge queue and is no longer \(OPEN, disarmed, seen in the queue earlier, no removal event read\)
gh run list --event merge_group --limit 100
review-evidence-comment\.md#arm-check
\[2/90\] \[ship\.phase7\.sync_failed\] sync-pr-behind\.sh exited 13 \(see its line above\)\. Stopping the poll\.
\[scenario exit rc=0\]" \
  "auto-sync [0-9/]+ pushed|\[3/90\]|ship\.phase7\.(hatch_check|behind_exhausted)|Merge poll timed out|MOCK: git merge --abort|UNEXPECTED gh call"
rm -f "$SCEN18B"

# 18c — one transient GraphQL failure on the queue read: retried inside the script, so the BEHIND
# sync proceeds and pushes (the fence needs no arm for it) …
SCEN18C="$(mktemp)"
_TMP_OWNED+=("$SCEN18C")
cat > "$SCEN18C" <<EOF
MOCK_GQL_SEQ=fail,not_queued
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
run_scenario_both "18c-transient-queue-read-retried" "$SCEN18C" \
  "auto-sync 1(/6)? pushed
\[scenario exit rc=0\]" \
  "kind=gh|ship\.phase7\.sync_failed|Merge poll timed out|UNEXPECTED gh call"
rm -f "$SCEN18C"

# … and a read that fails on BOTH attempts stays fail-closed: loud stop, nothing pushed.
SCEN18D="$(mktemp)"
_TMP_OWNED+=("$SCEN18D")
cat > "$SCEN18D" <<EOF
MOCK_GQL_SEQ=fail
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
run_scenario_both "18d-persistent-queue-read-failure-stops" "$SCEN18D" \
  "kind=gh rc=4 — merge queue read failed \(cause=gh_error
\[1/90\] \[ship\.phase7\.sync_failed\] sync-pr-behind\.sh exited 4 \(see its line above\)\. Stopping the poll\." \
  "auto-sync [0-9/]+ pushed|Merge poll timed out|UNEXPECTED gh call"
rm -f "$SCEN18D"

# ---------------------------------------------------------------------------
# Scenarios 19 — a dequeue is visible on ANY OPEN tick (E2). While a PR is queued its mergeStateStatus is
# unmeasured (CLEAN / BLOCKED / UNSTABLE / BEHIND are all plausible), and the BEHIND-tick `--step` read never
# runs on a non-BEHIND tick. The fence therefore asks `--queue-state` on every 5th OPEN tick; the first token
# `dequeued` (out of the queue, OPEN, a CURRENT removal event or seen queued) stops the poll loudly. Tick-by-tick:
# the removal event is "present" from the second read on (MOCK_GQL_SEQ=queued,removed → reads at ticks 5 and 10),
# so the stop must land at tick 10, i.e. within 5 ticks of the removal, with no later tick.
# ---------------------------------------------------------------------------
for MSS in CLEAN BLOCKED UNSTABLE; do
  SCEN19="$(mktemp)"
  _TMP_OWNED+=("$SCEN19")
  cat > "$SCEN19" <<EOF
MOCK_GQL_SEQ=queued,removed
MOCK_MSS=$MSS
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
  run_scenario_both "19-dequeue-seen-on-$MSS-ticks" "$SCEN19" \
    "\[1/90\] PR 4387 OPEN $MSS
\[10/90\] \[ship\.phase7\.dequeued\] PR 4387 left the merge queue unmerged \(dequeued OPEN armed removal=checks_timed_out pos=-\)\. Stopping the poll; see .*references/merge-queue-dequeue\.md
\[scenario exit rc=0\]" \
    "\[11/90\]|\[[1-9]/90\] \[ship\.phase7\.dequeued\]|ship\.phase7\.sync_failed|Merge poll timed out|auto-sync|UNEXPECTED gh call"
  rm -f "$SCEN19"
done
# 19 BEHIND — queued on tick 1 (the --step read leaves the marker), removed on tick 2: the --step read reports it, tick 2.
SCEN19B="$(mktemp)"
_TMP_OWNED+=("$SCEN19B")
cat > "$SCEN19B" <<EOF
MOCK_GQL_SEQ=queued,removed
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
run_scenario_both "19b-dequeue-seen-on-BEHIND-ticks" "$SCEN19B" \
  "kind=dequeued rc=13 — PR #4387 .*removal reason: checks_timed_out
\[2/90\] \[ship\.phase7\.sync_failed\] sync-pr-behind\.sh exited 13 \(see its line above\)\. Stopping the poll\." \
  "\[3/90\]|auto-sync [0-9/]+ pushed|Merge poll timed out|UNEXPECTED gh call"
rm -f "$SCEN19B"
# 19 BEHIND with NO marker (never seen queued, e.g. the earlier ticks read CLEAN): the removal event alone is a dequeue on the first --step tick.
SCEN19C="$(mktemp)"
_TMP_OWNED+=("$SCEN19C")
cat > "$SCEN19C" <<EOF
MOCK_GQL_SEQ=removed
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
run_scenario_both "19c-removal-event-without-marker-on-BEHIND" "$SCEN19C" \
  "kind=dequeued rc=13 — PR #4387 .*removal reason: checks_timed_out
\[1/90\] \[ship\.phase7\.sync_failed\] sync-pr-behind\.sh exited 13 \(see its line above\)\. Stopping the poll\." \
  "\[2/90\]|auto-sync [0-9/]+ pushed|Merge poll timed out|UNEXPECTED gh call"
rm -f "$SCEN19C"
# 19 persistent GraphQL failure on non-BEHIND ticks is NOT a dequeue: the poll runs to the cap, nothing dequeued is printed,
# and the timeout line carries the queue read's own failure (`Queue: kind=gh …`) instead of a guess.
SCEN19D="$(mktemp)"
_TMP_OWNED+=("$SCEN19D")
cat > "$SCEN19D" <<EOF
MOCK_GQL_SEQ=fail
MOCK_MSS=CLEAN
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
run_scenario_both "19d-persistent-queue-read-failure-is-not-a-dequeue" "$SCEN19D" \
  "Merge poll timed out after 90 minutes\. Last state: OPEN CLEAN
Queue: \[pr-behind-sync\] kind=gh rc=4 — merge queue read failed" \
  "ship\.phase7\.dequeued|kind=dequeued|Stopping the poll|UNEXPECTED gh call"
rm -f "$SCEN19D"
# 19 a PR queued the whole time: the timeout line names the queue state; an armed, never-queued PR with no removal event is not a dequeue either.
for QM in queued not_queued; do
  SCEN19E="$(mktemp)"
  _TMP_OWNED+=("$SCEN19E")
  cat > "$SCEN19E" <<EOF
MOCK_GQL_SEQ=$QM
MOCK_MSS=CLEAN
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
  run_scenario_both "19e-$QM-all-ticks-times-out-naming-the-queue" "$SCEN19E" \
    "Merge poll timed out after 90 minutes\. Last state: OPEN CLEAN
Queue: $QM OPEN armed removal=none" \
    "ship\.phase7\.dequeued|kind=dequeued|Stopping the poll|UNEXPECTED gh call"
  rm -f "$SCEN19E"
done

# 19f — a PR the agent FIXED and RE-ARMED after a dequeue report must not stop the poll a second time. Two fence launches
# share ONE mock git dir (the seen-queued marker lives there): launch 1 starts with the marker (the PR was seen queued on
# an earlier BEHIND tick) and a PR that is OPEN, armed, out of the queue, with no removal event; its tick-5 `--queue-state`
# prints `dequeued` and stops, and that report consumes the marker. Launch 2 is the poll re-armed after the fix: the same
# answers (CI still running, not queued yet) must run to the cap, never `dequeued` again. A marker that outlives its
# first report made every re-launch stop at tick 5 again (the stale-marker loop).
_relaunch_pass() {  # <mocks_file> <block> <logfile> <errfile> — one fence launch against the CURRENT $MOCK_STATE
  (
    set +o pipefail
    cd "$MOCK_STATE/cwd" || exit 97
    export GIT_CEILING_DIRECTORIES="$MOCK_STATE"
    export TMPDIR="$MOCK_STATE/tmp"
    export CLAUDE_PLUGIN_ROOT="$PLUGIN_COPY"
    sleep() { return 0; }
    date() { echo "00:00:00"; }
    eval "$GIT_BASE_MOCK"
    git() { _git_base "$@"; }
    set -a
    # shellcheck disable=SC1090
    source "$1"
    set +a
    export -f git gh _git_base
    declare -F _gh_unexpected >/dev/null && export -f _gh_unexpected
    export i
    # shellcheck disable=SC1090
    source "$2"
  ) > "$3" 2> "$4"
  local rc=$?
  { echo "[scenario exit rc=$rc]"; cat "$4"; } >> "$3"
}
run_relaunch() {  # <label> <block-file> <mocks-file>
  local label="$1" block="$2" mocks="$3" log1 log2 err1 err2 marker
  log1="$(mktemp)"; err1="$(mktemp)"; log2="$(mktemp)"; err2="$(mktemp)"
  _TMP_OWNED+=("$log1" "$err1" "$log2" "$err2")
  MOCK_STATE="$(mktemp -d)"
  assert_fixture_dir "$MOCK_STATE"
  _TMP_OWNED+=("$MOCK_STATE")
  export MOCK_STATE
  mkdir -p "$MOCK_STATE/cwd" "$MOCK_STATE/tmp"
  marker="$MOCK_STATE/pr-queue-seen-4387"
  : > "$marker"
  _relaunch_pass "$mocks" "$block" "$log1" "$err1"
  assert_log "$label:launch-1" "$log1" "\[5/90\] \[ship\.phase7\.dequeued\] PR 4387 left the merge queue unmerged \(dequeued OPEN armed removal=none pos=-\)
\[scenario exit rc=0\]" "\[6/90\]|Merge poll timed out|auto-sync|UNEXPECTED gh call"
  if [[ ! -e "$marker" ]]; then pass "[$label:launch-1] the dequeued report consumed the seen-queued marker"; else fail "[$label:launch-1] the marker survived its own report"; fi
  rm -f "$MOCK_STATE/gql-n"
  _relaunch_pass "$mocks" "$block" "$log2" "$err2"
  assert_log "$label:launch-2-after-rearm" "$log2" "Merge poll timed out after 90 minutes\. Last state: OPEN CLEAN
Queue: not_queued OPEN armed removal=none" "ship\.phase7\.dequeued|kind=dequeued|Stopping the poll|UNEXPECTED gh call"
  if [[ ! -e "$marker" ]]; then pass "[$label:launch-2-after-rearm] still no marker after the re-launch"; else fail "[$label:launch-2-after-rearm] a marker reappeared (only a queued BEHIND or DIRTY tick may write one)"; fi
  assert_no_tag_on_stderr "$label:launch-1" "$err1"
  assert_no_tag_on_stderr "$label:launch-2" "$err2"
  rm -rf "$MOCK_STATE"; rm -f "$log1" "$err1" "$log2" "$err2"
}
SCEN19F="$(mktemp)"
_TMP_OWNED+=("$SCEN19F")
cat > "$SCEN19F" <<EOF
MOCK_GQL_SEQ=not_queued
MOCK_MSS=CLEAN
PR_QUEUE_RETRY_SLEEP=0
${SYNC_MOCKS}
${GQL_GH}
EOF
run_relaunch "19f-rearmed-after-dequeue-report:ship" "$BLOCK_FILE" "$SCEN19F"
run_relaunch "19f-rearmed-after-dequeue-report:merge-pr" "$MIRROR_FILE" "$SCEN19F"
rm -f "$SCEN19F"

# ---------------------------------------------------------------------------
# AC1 — one BEHIND implementation (#8383). Neither fence may carry a merge/push
# of its own; each runs the script exactly once per attempt. Comment and echo
# lines are excluded, so the DIRTY arm's `git merge-tree` and its
# (and `-C <dir>` / `-c <k=v>` are stripped first, so they cannot hide a push)
# `echo "Resolve locally: git merge origin/main"` do not count.
# ---------------------------------------------------------------------------
for pair in "ship:$BLOCK_FILE" "merge-pr:$MIRROR_FILE"; do
  lbl="${pair%%:*}"; f="${pair#*:}"
  # Global options first: `git -C "$PWD" push` / `git -c k=v merge origin/main` are
  # still an inline merge/push.
  inline="$(grep -vE '^[[:space:]]*(#|echo )' "$f" \
    | sed -E "s/git( +-[Cc] +(\"[^\"]*\"|'[^']*'|[^ ]+))+/git/g" \
    | grep -nE '(^|[;&|([:space:]`'"'"'"])git (merge( |$)(origin|--abort|--no-edit)|push( |$))' || true)"
  # Both spellings count: the prefix match sees `--step` and `--step --fence` alike, so a second (flagless) call cannot hide
  # beside the one fenced call, and the fenced call cannot lose its flag.
  # The unsnapshotted script and a second call on one line count too, and the regeneration (it commits) is called once.
  calls="$(grep -vE '^[[:space:]]*(#|echo )' "$f" | grep -oE 'bash "\$SYNC_(SNAP|SH)" "?\$PR"?( --[a-z-]+)?' | grep -vc -- ' --queue-state$' || true)"
  regens="$(grep -vE '^[[:space:]]*#' "$f" | grep -oE 'bash "[^"]*resolve-regenerable-conflicts\.sh"' | grep -c . || true)"
  fenced="$(grep -cF 'bash "$SYNC_SNAP" "$PR" --step --fence || sync_rc=$?' "$f" || true)"
  if [[ -z "$inline" && "$calls" -eq 1 && "$fenced" -eq 1 && "$regens" -eq 1 ]]; then
    pass "[$lbl] no inline git merge/push; exactly one sync-pr-behind.sh --step call, and it passes --fence; one regeneration call"
  else
    fail "[$lbl] inline merge/push: ${inline:-none}; --step calls: $calls (want 1), of which --step --fence: $fenced (want 1); regeneration calls: $regens (want 1)"
  fi
done

# Every `git <sub> <arg>` the script's sync_step() makes must have an arm in
# GIT_BASE_MOCK or SYNC_MOCKS — the catch-all fails the row at run time, and this
# static check names the missing arm up front. `tag`/`echo` message lines name git
# commands as next actions and are excluded. Keyed exactly as the mock dispatches:
# "$1 ${2:-}", matched against a quoted exact key or a `"<sub> "*` glob.
SYNC_SCRIPT="$REPO_ROOT/plugins/soleur/scripts/sync-pr-behind.sh"
keys="$(awk '/^sync_step\(\) \{/{f=1} f&&/^\}/{exit} f' "$SYNC_SCRIPT" \
  | grep -vE '^[[:space:]]*(#|echo |tag )' \
  | grep -oE '(^|[^a-z-])git [a-z-]+( [^ ;|)"&>]+)?' \
  | sed -E "s/^[^g]*git //; s/ [0-9].*\$//; s/'//g" | sort -u)"
nkeys=0; missing=""
while IFS= read -r k; do
  [[ -z "$k" ]] && continue
  nkeys=$((nkeys+1))
  sub="${k%% *}"; arg=""; [[ "$k" == *" "* ]] && arg="${k#* }"
  if grep -qE "\"$sub $arg\"[|)]" <<<"$GIT_BASE_MOCK$SYNC_MOCKS" || grep -qF "\"$sub \"*)" <<<"$GIT_BASE_MOCK$SYNC_MOCKS"; then :; else missing+="[$sub $arg] "; fi
done <<<"$keys"
if [[ "$nkeys" -ge 10 && -z "$missing" ]]; then
  pass "every git call in sync_step() ($nkeys) has a mock arm"
else
  fail "sync_step() git calls without a mock arm: ${missing:-none} (calls found: $nkeys, want >= 10)"
fi
# ---------------------------------------------------------------------------
# Scenarios Q — merge-queue mode (#9710). On main with a `merge_queue` rule, an auto-merge-armed PR that
# reads BEHIND is not pushed to: the queue, not a push, makes it current. QGH layers three arms over GQL_GH
# (the real sync-pr-behind.sh --step child still answers `api graphql` through it):
#   rules/branches/main  $MOCK_RULES   queue | queue_nochecks | noqueue | error   (queue = a merge_queue entry in the MIDDLE of the
#                                      array, behind an unrelated rule and ahead of required_status_checks, so a
#                                      first-index or last-index reader fails)
#   pr view autoMergeRequest  $MOCK_ARMED   true | false | error   (serves the JSON the real call asks for and runs
#                                      the handed --jq through real jq, like the other two arms;
#                                      MOCK_ARMED_FALSE_AT=N reads disarmed on tick N only, MOCK_ARMED_ERR_AT=N errors on tick N only;
#                                      GitHub reads a queued PR disarmed here (#11789): a row whose confirming queue read answers
#                                      `queued` reads disarmed on that tick (Q14k); Q8/Q9/H3 keep the defensive armed-while-queued state)
#   pr checks  $MOCK_CHECKS   pending | pending_optional | mixed | absent_pending | absent_settled | green | none | required_fail |
#                                      draft_red | draft_red_scan_err | draft_red_wait_err (#13165: a red required `test` beside a green `e2e`; from tick 4
#                                      `_scan_err` errors on the failure scan's read only, `_wait_err` on the queue wait's read only) |
#                                      manual_green | manual_green_only (#14680: a manual run's green `test`, with or without the draft
#                                      run's red one, beside a green `e2e` and a pending non-required `test-shard`) |
#                                      manual_green_e2e (a green `test`, a pending `e2e`) | test_cancel | test_skipping (`test` in that bucket, a
#                                      green `e2e`) | error
#                                      (the handed --jq runs through real jq, because the same arm also feeds the
#                                      required-check failure scan; `mixed` (three members) and `pending_optional` (two) carry several members
#                                      so a first-element-only reader or a count over non-required checks is visible;
#                                      MOCK_PENDING_FROM=N / MOCK_PENDING_UNTIL=M bound the ticks on which `pending` is pending)
#              | staggered | hostile | same_tick (13441-p5, the S rows). staggered: a CUMULATIVE failing list in a FIXED order,
#                                      from MOCK_SHARD_A_FROM `test-webplat (2/2)`, from MOCK_SHARD_BC_FROM add `shard-b` then
#                                      `shard-c`, from MOCK_SHARD_D_FROM add `shard-d`, then `test` (pending until
#                                      MOCK_REQ_FAIL_FROM, fail from it). S1's tick-6 lines and S3 are the order contract for
#                                      `gh pr checks` output. hostile: a green `test` beside thirteen failing names whose cleaned forms
#                                      are distinct (quote, bracket, ESC, U+2028, U+202E, a forged marker, control bytes only, a
#                                      non-ASCII letter, a matrix name, `.`/`_`, 10 control bytes + 150 chars, shell metacharacters,
#                                      an uppercase name), plus `dup`/`dup<SOH>`, two raw names that clean to one string. same_tick: a red `test` listed before
#                                      a red shard.
# `gh pr view` state: MOCK_MERGED_AT=N merges from tick N; MOCK_BLOCKED_AT=N reads BLOCKED on tick N only; MOCK_FLAP_AT=N reads
# OPEN CLEAN on tick N only (the inverse shape, for a BLOCKED poll that flaps once; the R and F rows);
# MOCK_NO_MERGE_ON_PUSH=1 keeps the PR OPEN after a push (the saturation shape); MOCK_MSS defaults BEHIND. MOCK_PV_FAIL_AT (comma
# list of ticks) fails the state read on those ticks (#13597); MOCK_CLOSED_AT=N reads CLOSED from tick N; MOCK_BEHIND_FROM=N reads
# OPEN BLOCKED before tick N (the disarm-exit rows).
# MOCK_GQL_SEQ defaults to not_queued: the Q rows that do not set it still run the child's queue read.
# ---------------------------------------------------------------------------
QGH="$(cat <<'EOF'
MOCK_GQL_SEQ="${MOCK_GQL_SEQ:-not_queued}"
eval "$(declare -f gh | sed '1s/^gh/_gql_gh/')"
export -f _gql_gh
_q_jqx() { local a prev=""; for a in "$@"; do if [[ "$prev" == --jq ]]; then printf '%s' "$a"; return 0; fi; prev="$a"; done; }
export -f _q_jqx
gh() {
  local data mode armed
  case "$1 $2" in
    "pr view")
      case "$*" in
        *"mergeStateStatus,autoMergeRequest"*)
          # The guard snapshot of a FLAGLESS `sync-pr-behind.sh <N> --step` (state, mergeStateStatus, autoMergeRequest), served the
          # way the real call is: raw JSON through the handed --jq. MOCK_ARMED / MOCK_MSS drive it like the fence's own reads.
          armed="${MOCK_ARMED:-true}"
          case "$armed" in
            true)  data='{"state":"OPEN","mergeStateStatus":"'"${MOCK_MSS:-BEHIND}"'","autoMergeRequest":{"enabledAt":"2026-10-07T00:00:00Z"},"baseRefName":"main"}' ;;
            false) data='{"state":"OPEN","mergeStateStatus":"'"${MOCK_MSS:-BEHIND}"'","autoMergeRequest":null,"baseRefName":"main"}' ;;
            *) echo "gh: HTTP 502 from fixture (pr view snapshot)" >&2; return 1 ;;
          esac
          jq -r "$(_q_jqx "$@")" <<<"$data" ;;
        *"--json autoMergeRequest"*)
          armed="${MOCK_ARMED:-true}"
          if [[ -n "${MOCK_ARMED_KILL_AT:-}" ]] && (( i == MOCK_ARMED_KILL_AT )); then return 124; fi
          if [[ -n "${MOCK_ARMED_FALSE_FROM:-}" ]] && (( i >= MOCK_ARMED_FALSE_FROM )); then armed=false; fi
          if [[ -n "${MOCK_ARMED_FALSE_AT:-}" ]] && (( i == MOCK_ARMED_FALSE_AT )); then armed=false; fi
          if [[ -n "${MOCK_ARMED_ERR_AT:-}" ]] && (( i == MOCK_ARMED_ERR_AT )); then armed=error; fi
          case "$armed" in
            true)  data='{"autoMergeRequest":{"enabledAt":"2026-10-07T00:00:00Z","mergeMethod":"SQUASH"}}' ;;
            false) data='{"autoMergeRequest":null}' ;;
            blank) return 0 ;;   # rc 0 with neither true nor false
            *) echo "gh: HTTP 502 from fixture (pr view autoMergeRequest)" >&2; return 1 ;;
          esac
          jq -r "$(_q_jqx "$@")" <<<"$data" ;;
        *"--json headRefOid"*)
          # The absent-required probe's head read (#13415 retro; the A rows run the REAL probe through this arm).
          jq -r "$(_q_jqx "$@")" <<<'{"headRefOid":"0123456789abcdef0123456789abcdef01234567"}' ;;
        *)
          if [[ -n "${MOCK_PV_HANG_UNTIL:-}" ]] && (( i <= MOCK_PV_HANG_UNTIL )); then command sleep 4; fi
          if [[ ",${MOCK_PV_FAIL_AT:-}," == *",${i:-x},"* ]]; then echo "gh: HTTP 502 from fixture (pr view state)" >&2; return 1; fi
          if [[ -n "${MOCK_CLOSED_AT:-}" ]] && (( i >= MOCK_CLOSED_AT )); then data="CLOSED UNKNOWN"
          elif [[ -n "${MOCK_BEHIND_FROM:-}" ]] && (( i < MOCK_BEHIND_FROM )); then data="OPEN BLOCKED"
          elif [[ -n "${MOCK_MERGED_AT:-}" ]] && (( i >= MOCK_MERGED_AT )); then data="MERGED CLEAN"
          elif [[ -e "$MOCK_STATE/pushed" && -z "${MOCK_NO_MERGE_ON_PUSH:-}" ]]; then data="MERGED CLEAN"
          elif [[ -n "${MOCK_FLAP_AT:-}" ]] && (( i == MOCK_FLAP_AT )); then data="OPEN CLEAN"
          elif [[ -n "${MOCK_BLOCKED_AT:-}" ]] && (( i == MOCK_BLOCKED_AT )); then data="OPEN BLOCKED"
          else data="OPEN ${MOCK_MSS:-BEHIND}"; fi
          jq -r "$(_q_jqx "$@")" <<<"{\"state\":\"${data% *}\",\"mergeStateStatus\":\"${data#* }\"}" ;;
      esac ;;
    "pr checks")
      mode="${MOCK_CHECKS:-green}"
      if [[ "$mode" == pending ]]; then
        if [[ -n "${MOCK_PENDING_FROM:-}" ]] && (( i < MOCK_PENDING_FROM )); then mode=green; fi
        if [[ -n "${MOCK_PENDING_UNTIL:-}" ]] && (( i > MOCK_PENDING_UNTIL )); then mode=green; fi
      fi
      case "$mode" in
        pending)          data='[{"name":"test","bucket":"pending"}]' ;;
        pending_optional) data='[{"name":"test","bucket":"pass"},{"name":"test-e2e","bucket":"pending"}]' ;;
        mixed)            data='[{"name":"lint","bucket":"pass"},{"name":"test","bucket":"pending"},{"name":"docs","bucket":"pass"}]' ;;
        absent_pending)   data='[{"name":"lint","bucket":"pass"},{"name":"test-shard","bucket":"pending"}]' ;;
        absent_settled)   data='[{"name":"lint","bucket":"pass"}]' ;;
        green)            data='[{"name":"test","bucket":"pass"}]' ;;
        none)             data='[]' ;;
        required_fail)    data='[{"name":"test","bucket":"fail"}]' ;;
        draft_red|draft_red_scan_err|draft_red_wait_err)
          data='[{"name":"test","bucket":"fail"},{"name":"e2e","bucket":"pass"}]'
          if (( i >= 4 )) && { [[ "$mode" == draft_red_scan_err && "$*" == *'bucket == "fail"'* ]] \
             || [[ "$mode" == draft_red_wait_err && "$*" != *'bucket == "fail"'* ]]; }; then echo "gh: HTTP 502 from fixture (pr checks, $mode)" >&2; return 1; fi ;;
        manual_green)     data='[{"name":"test","bucket":"fail"},{"name":"test","bucket":"pass"},{"name":"e2e","bucket":"pass"},{"name":"test-shard","bucket":"pending"}]' ;;
        manual_green_e2e) data='[{"name":"test","bucket":"pass"},{"name":"e2e","bucket":"pending"}]' ;;
        test_cancel)      data='[{"name":"test","bucket":"cancel"},{"name":"e2e","bucket":"pass"}]' ;;
        test_skipping)    data='[{"name":"test","bucket":"skipping"},{"name":"e2e","bucket":"pass"}]' ;;
        manual_green_only) data='[{"name":"test","bucket":"pass"},{"name":"e2e","bucket":"pass"},{"name":"test-shard","bucket":"pending"}]' ;;
        test_e2e_fail)    data='[{"name":"test","bucket":"fail"},{"name":"e2e","bucket":"fail"}]' ;;
        staggered)
          data='['
          if (( i >= MOCK_SHARD_A_FROM )); then data+='{"name":"test-webplat (2/2)","bucket":"fail"},'; fi
          if (( i >= MOCK_SHARD_BC_FROM )); then data+='{"name":"shard-b","bucket":"fail"},{"name":"shard-c","bucket":"fail"},'; fi
          if (( i >= MOCK_SHARD_D_FROM )); then data+='{"name":"shard-d","bucket":"fail"},'; fi
          if (( i >= MOCK_REQ_FAIL_FROM )); then data+='{"name":"test","bucket":"fail"}]'; else data+='{"name":"test","bucket":"pending"}]'; fi ;;
        hostile)
          data="$(jq -nc --arg l "$(printf '\001\001\001\001\001\001\001\001\001\001'; printf '%150s' '' | tr ' ' a)" '[{name: "test", bucket: "pass"}] + ([
            "it\u0027s-red", "br]acket", "esc\u001bseq", "ls\u2028sep", "rl\u202eo",
            "x] [ship.phase7.required_failed] check=\u0027test\u0027 \u2014 exiting poll", "\u0001\u0002", "t\u00e9st",
            "test (ubuntu-latest, 3.11)", "lint.sh_check", $l, "Build$(id)`x`;a|b\\c&d>e*f?g", "E2E (Chromium)", "dup", "dup\u0001"] | map({name: ., bucket: "fail"}))')" ;;
        shard_fail)       data='[{"name":"test-scripts (3/12)","bucket":"fail"},{"name":"test","bucket":"pending"}]' ;;
        lookalike_fail)   data='[{"name":"test-scripts\u200b","bucket":"fail"},{"name":"test-scripts","bucket":"fail"},{"name":"test","bucket":"pending"}]' ;;
        lint_fail)        data='[{"name":"lint","bucket":"fail"},{"name":"test","bucket":"pending"}]' ;;
        same_tick)        data='[{"name":"test","bucket":"fail"},{"name":"shard-x","bucket":"fail"}]' ;;
        *) echo "gh: HTTP 502 from fixture (pr checks)" >&2; return 1 ;;
      esac
      # MOCK_WAIT_RC (comma list, by tick, repeating): the exit code of the queue wait's read only; 124 and 137 print nothing.
      if [[ -n "${MOCK_WAIT_RC:-}" && "$*" != *'bucket == "fail"'* ]]; then
        IFS=, read -ra wrc <<<"$MOCK_WAIT_RC"; mode="${wrc[$(( (i - 1) % ${#wrc[@]} ))]}"
        [[ "$mode" =~ ^(124|137)$ ]] || jq -r "$(_q_jqx "$@")" <<<"$data"
        return "$mode"
      fi
      jq -r "$(_q_jqx "$@")" <<<"$data" ;;
    "api repos/{owner}/{repo}/rules/branches/main"*)   # `*`: the script's own read asks for ?per_page=100
      echo "${i:-}" >> "$MOCK_STATE/rules-calls"
      mode="${MOCK_RULES:-noqueue}"
      if [[ -n "${MOCK_RULES_FAIL_UNTIL:-}" ]] && (( ${i:-0} <= MOCK_RULES_FAIL_UNTIL )); then mode=error; fi
      case "$mode" in
        error|rate403|plan403)
          # A failed `gh api --jq` prints the JSON error body on STDOUT. The row can assert that body from rules-body.
          case "$mode" in
            error)   data='{"message":"Server Error","documentation_url":"https://docs.github.com/rest","status":"502"}' ;;
            rate403) data='{"message":"API rate limit exceeded for user ID 1.","documentation_url":"https://docs.github.com/rest","status":"403"}' ;;
            plan403) data='{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","documentation_url":"https://docs.github.com/rest","status":"403"}' ;;
          esac
          printf '%s\n' "$data" | tee -a "$MOCK_STATE/rules-body"
          echo "gh: fixture rules read failed ($mode)" >&2; return 1 ;;
        nonnum)  printf 'null\ntest\n'; return 0 ;;
        queue)   data='[{"type":"deletion"},{"type":"merge_queue","parameters":{"merge_method":"SQUASH","grouping_strategy":"ALLGREEN"}},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test"}]}}]' ;;
        queue2)  data='[{"type":"deletion"},{"type":"merge_queue","parameters":{"merge_method":"SQUASH","grouping_strategy":"ALLGREEN"}},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test"},{"context":"e2e"}]}}]' ;;
        noqueue_two) data='[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"cla check"},{"context":"test"}]}}]' ;;
        queue_e2e) data='[{"type":"deletion"},{"type":"merge_queue","parameters":{"merge_method":"SQUASH","grouping_strategy":"ALLGREEN"}},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"e2e"}]}}]' ;;
        queue_nochecks) data='[{"type":"deletion"},{"type":"merge_queue","parameters":{"merge_method":"SQUASH","grouping_strategy":"ALLGREEN"}}]' ;;
        queue_cla) data='[{"type":"deletion"},{"type":"merge_queue","parameters":{"merge_method":"SQUASH","grouping_strategy":"ALLGREEN"}},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test"},{"context":"cla-check"}]}}]' ;;
        queue_multi) data='[{"type":"deletion"},{"type":"merge_queue","parameters":{"merge_method":"SQUASH","grouping_strategy":"ALLGREEN"}},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test"},{"context":"skill-security-scan PR gate"}]}}]' ;;
        noqueue) data='[{"type":"deletion"},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test"}]}}]' ;;
        *) echo "gh: HTTP 502 from fixture (rules)" >&2; return 1 ;;
      esac
      jq -r "$(_q_jqx "$@")" <<<"$data" ;;
    "api --paginate")
      # The absent-required probe's three head reads (#13415 retro), raw JSON through the handed --jq. MOCK_AF_PRESENT (comma list,
      # default `test`) names the check runs on the head; statuses are empty; MOCK_AF_RUNS picks the runs page (see the A rows).
      case "$3" in
        "repos/{owner}/{repo}/commits/0123456789abcdef0123456789abcdef01234567/check-runs?per_page=100")
          data="$(jq -nc --arg p "${MOCK_AF_PRESENT:-test}" '{check_runs: [$p | split(",")[] | select(. != "") | {name: .}]}')" ;;
        "repos/{owner}/{repo}/commits/0123456789abcdef0123456789abcdef01234567/status?per_page=100")
          data='{"statuses":[]}' ;;
        "repos/{owner}/{repo}/actions/runs?head_sha=0123456789abcdef0123456789abcdef01234567&per_page=100")
          local ok='{"event":"pull_request","status":"completed","conclusion":"success","path":".github/workflows/ci.yml"}'
          local sf='{"event":"pull_request_target","status":"completed","conclusion":"startup_failure","path":".github/workflows/cla.yml"}'
          local fl='{"event":"pull_request","status":"in_progress","conclusion":null,"path":".github/workflows/e2e.yml"}'
          local cs='{"event":"pull_request","status":"completed","conclusion":"startup_failure","path":".github/workflows/ci.yml"}'
          case "${MOCK_AF_RUNS:-startup}" in
            startup|error)      data="{\"workflow_runs\":[$sf,$ok]}" ;;
            none)               data="{\"workflow_runs\":[$ok]}" ;;
            startup_inprogress) data="{\"workflow_runs\":[$sf,$ok,$fl]}" ;;
            unrelated)          data="{\"workflow_runs\":[${sf/cla.yml/dev-ledger-reconcile.yml},$ok]}" ;;
            ci_startup)         data="{\"workflow_runs\":[$cs]}" ;;
            *) _gh_unexpected "$@"; return 2 ;;
          esac
          # error: the page prints, then the read fails (a probe that parses partial stdout would see a hit).
          if [[ "${MOCK_AF_RUNS:-}" == error ]]; then jq -r "$(_q_jqx "$@")" <<<"$data"; echo "gh: HTTP 502 from fixture (actions/runs)" >&2; return 1; fi ;;
        *) _gh_unexpected "$@"; return 2 ;;
      esac
      jq -r "$(_q_jqx "$@")" <<<"$data" ;;
    *) _gql_gh "$@" ;;
  esac
}
EOF
)"

# q_mocks <knob>... — writes a fresh scenario file (knobs, then the shared mocks, then $Q_TAIL) and sets QF. Called
# directly, never through $( ), so the tempfile is registered with the owning trap in THIS shell.
Q_TAIL=""
q_mocks() {
  QF="$(mktemp)"
  _TMP_OWNED+=("$QF")
  { printf '%s\n' "PR_QUEUE_RETRY_SLEEP=0" "$@"; printf '%s\n' "$SYNC_MOCKS" "$GQL_GH" "$QGH" "$Q_TAIL"; } > "$QF"
}
# The verdict floor counts verdicts, not which rows produced them: q_both records each Q row so the row set is pinned.
RANQ=()
q_both() { RANQ+=("$1"); run_scenario_both "$@"; }
Q_FORBID='UNEXPECTED gh call'
Q_SYNCED='auto-sync 1(/6)? pushed'

# Q1 — rule present (mid-array), armed, a check pending, BEHIND on every tick: no sync, one queue_wait line, MERGED ends it.
# ONCE pins the dispatch: a poll whose wait arm never fires prints zero queue_wait lines and cannot pass.
# MOCK_MERGED_AT=13 only stops the poll after more than 2x the 5-tick grace has passed without an expiry.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_MERGED_AT=13
ONCE='\[ship\.phase7\.queue_wait\]' q_both "Q1-queue-armed-pending-waits-no-sync" "$QF" \
  "\[1/90\] \[ship\.phase7\.queue_wait\] PR 4387 is BEHIND with auto-merge armed
MERGED CLEAN
\[scenario exit rc=0\]" \
  "BEHIND detected|auto-sync|Merge made by|MOCK: git merge|queue_wait_expired|Merge poll timed out|$Q_FORBID"
# … and under an errexit host shell (`set -e`): the same outcome, the shell survives every new line.
ONCE='\[ship\.phase7\.queue_wait\]' SCENARIO_SET_E=1 q_both "Q1e-queue-wait-under-errexit" "$QF" \
  "\[1/90\] \[ship\.phase7\.queue_wait\] PR 4387 is BEHIND with auto-merge armed
MERGED CLEAN
\[scenario exit rc=0\]" \
  "BEHIND detected|auto-sync|Merge made by|queue_wait_expired|$Q_FORBID"
rm -f "$QF"

# Q1m — three members (lint passed, test pending, docs passed): the pending REQUIRED check holds the wait. A reader that
# looks only at the first or the last element, or at the whole list, reads this as settled and expires on tick 6.
# MOCK_MERGED_AT=9 ends the poll after the tick (6) on which that mutant would have expired.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=mixed MOCK_MERGED_AT=9
ONCE='\[ship\.phase7\.queue_wait\]' q_both "Q1m-mixed-members-pending-required-holds-the-wait" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "BEHIND detected|auto-sync|queue_wait_expired|$Q_FORBID"
rm -f "$QF"

# Q1n — a queue rule but NO required status checks (or that read failed): nothing to wait on, so queue mode stays off and
# the first BEHIND tick syncs as today (the pend loop would otherwise count any pending check, advisory included).
q_mocks MOCK_RULES=queue_nochecks MOCK_ARMED=true MOCK_CHECKS=pending
q_both "Q1n-queue-rule-without-required-checks-syncs-as-today" "$QF" \
  "BEHIND detected .* auto-sync attempt 1/6
$Q_SYNCED" \
  "queue_wait|ship\.phase7\.queued|$Q_FORBID"
# Q1n-old-fence — the SAME fixture with `--fence` stripped from the fence's single call (what an OLD pasted fence runs against the NEW
# script, and what in-flight sessions hold: pasted fences are never re-read from disk). The fence decides to sync (QUEUE_RULE=0), the
# script refuses the flagless --step on this armed BEHIND PR of a merge-queue repo with exit 14, and the old fence's `*)` arm turns that
# into a LOUD bounded stop naming the action — never its `11)` "no sync needed" arm (a silent livelock), never `pushed`. Pins ADR-270
# addendum residual 3.
STRIP_SHIP="$(mktemp)"; _TMP_OWNED+=("$STRIP_SHIP")
STRIP_MIRROR="$(mktemp)"; _TMP_OWNED+=("$STRIP_MIRROR")
sed 's/--step --fence/--step/' "$BLOCK_FILE" > "$STRIP_SHIP"
sed 's/--step --fence/--step/' "$MIRROR_FILE" > "$STRIP_MIRROR"
if cmp -s "$STRIP_SHIP" "$BLOCK_FILE" || cmp -s "$STRIP_MIRROR" "$MIRROR_FILE"; then
  fail "[Q1n-old-fence] stripping --fence changed nothing in a fence block (the row would not test an old fence)"
else
  for pair in "ship:$STRIP_SHIP" "merge-pr:$STRIP_MIRROR"; do
    run_scenario "Q1n-old-fence-stops-loudly-on-exit-14:${pair%%:*}" "$QF" \
      "BEHIND detected .* auto-sync attempt 1/6
\[pr-behind-sync\] kind=queue_wait rc=14 — 
\[1/90\] \[ship\.phase7\.sync_failed\] sync-pr-behind\.sh exited 14 \(see its line above\)\. Stopping the poll\.
\[scenario exit rc=0\]" \
      "auto-sync [0-9/]+ pushed|ship\.phase7\.sync_noop|no sync needed|\[2/90\]|Merge poll timed out|MOCK: git merge|$Q_FORBID" "${pair#*:}"
  done
fi
rm -f "$QF"

# Q2 — no merge_queue entry in the rules: exactly today's behaviour (sync on the first BEHIND tick), also under errexit.
q_mocks MOCK_RULES=noqueue MOCK_ARMED=true MOCK_CHECKS=pending
X_RULES_CALLS=1 q_both "Q2-no-queue-rule-syncs-as-today" "$QF" \
  "queue mode off; rulesets: 1 required checks, 0 merge_queue
BEHIND detected .* auto-sync attempt 1/6
$Q_SYNCED" \
  "queue_wait|ship\.phase7\.queued|$Q_FORBID"
SCENARIO_SET_E=1 q_both "Q2e-no-queue-rule-under-errexit" "$QF" \
  "BEHIND detected .* auto-sync attempt 1/6
$Q_SYNCED" \
  "queue_wait|ship\.phase7\.queued|$Q_FORBID"
rm -f "$QF"

# Q3 — the rules API errors on every tick: no answer, so no sync, and the tenth miss ends the poll (#13693).
q_mocks MOCK_RULES=error MOCK_ARMED=true MOCK_CHECKS=pending
q_both "Q3-rules-api-error-never-syncs" "$QF" \
  "\[10/90\] \[ship\.phase7\.rules_unread\]" \
  "queue_wait|ship\.phase7\.queued|BEHIND detected|auto-sync|$Q_FORBID"
rm -f "$QF"

# Q3b — the queued line and the queue-ahead check belong to queue mode: with the rules unread and the PR queued, the 5th-tick read sees
# `queued` and prints nothing, no `--step` runs, and the heartbeat stays every 3rd tick ([7/90]): the 15-tick cadence needs
# QUEUE_RULE=1 as well as a queued answer. MOCK_MERGED_AT=8 ends the poll after the 5th-tick read.
q_mocks MOCK_RULES=error MOCK_ARMED=true MOCK_CHECKS=pending MOCK_GQL_SEQ=queued MOCK_MERGED_AT=8
q_both "Q3b-rules-error-with-a-queued-pr-prints-no-queued-line" "$QF" \
  "\[7/90\] PR 4387 OPEN BEHIND
MERGED CLEAN" \
  "kind=queued|ship\.phase7\.queued\]|queue_wait|auto-sync|$Q_FORBID"
rm -f "$QF"

# Q4 — a queue repo but auto-merge is disarmed, or the armed read errors: no wait, today's sync.
for ARM in false error; do
  q_mocks MOCK_RULES=queue MOCK_ARMED=$ARM MOCK_CHECKS=pending MOCK_GQL_SEQ=dequeued
  q_both "Q4-queue-but-armed-is-$ARM-syncs-as-today" "$QF" \
    "BEHIND detected .* auto-sync attempt 1/6
$Q_SYNCED" \
    "queue_wait\]|queue_wait_expired|$Q_FORBID"
  rm -f "$QF"
done

# Q6 — armed, every required check settled (green | none reported | unreadable): the wait ends on the first tick whose
# CONSECUTIVE idle count exceeds 5 (tick 6) and that same tick syncs. Exactly one expiry line.
for CK in green none error; do
  q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=$CK
  ONCE='queue_wait_expired\]' X_AF_CALLS=1 q_both "Q6-settled-$CK-expires-and-syncs" "$QF" \
    "\[6/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387 has been BEHIND with auto-merge armed and no required check pending for 6 ticks
\[6/90\] $Q_SYNCED" \
    "\[[1-5]/90\] \[ship\.phase7\.queue_wait_expired\]|$Q_FORBID"
  rm -f "$QF"
done
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green
ONCE='queue_wait_expired\]' SCENARIO_SET_E=1 X_AF_CALLS=1 q_both "Q6e-expiry-under-errexit" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\]
\[6/90\] $Q_SYNCED" \
  "$Q_FORBID"
rm -f "$QF"

# Q6b — saturation: every sync leaves the PR BEHIND (MOCK_NO_MERGE_ON_PUSH). The expiry LATCHES, so the wait arm is
# never re-entered (exactly one expiry line) and the budget then ends in behind_exhausted after 6 syncs. The poll is
# stopped at tick 14, after the six syncs (ticks 6-11) and the exhaustion line (tick 12).
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_NO_MERGE_ON_PUSH=1 MOCK_MERGED_AT=14
ONCE='queue_wait_expired\]' X_AF_CALLS=1 q_both "Q6b-expiry-latches-then-budget-exhausts" "$QF" \
  "queue_wait_expired\] PR 4387
\[ship\.phase7\.behind_exhausted\] BEHIND budget exhausted after 6 auto-syncs" \
  "$Q_FORBID"
rm -f "$QF"

# Q6c — the idle count is CONSECUTIVE: every check settled, BEHIND on ticks 1-3, BLOCKED on tick 4, BEHIND from tick 5.
# With the reset the streak restarts at tick 5 and crosses the grace on tick 10; without it the count (3 before the
# BLOCKED tick) would expire on tick 7.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_BLOCKED_AT=4
X_AF_CALLS=1 q_both "Q6c-idle-count-is-consecutive" "$QF" \
  "\[10/90\] \[ship\.phase7\.queue_wait_expired\]
\[10/90\] $Q_SYNCED" \
  "\[[1-9]/90\] \[ship\.phase7\.queue_wait_expired\]|$Q_FORBID"
rm -f "$QF"

# Q6d — pending, then settled: the pending ticks reset the count and the grace runs from the LAST pending tick (checks
# pending on ticks 1-4, green from tick 5, so the idle ticks are 5-10 and the expiry is tick 10, not 6 or 9).
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_PENDING_UNTIL=4
X_AF_CALLS=1 q_both "Q6d-pending-then-settled-expires-six-idle-ticks-after-the-last-pending" "$QF" \
  "\[10/90\] \[ship\.phase7\.queue_wait_expired\]
\[10/90\] $Q_SYNCED" \
  "\[[1-9]/90\] \[ship\.phase7\.queue_wait_expired\]|$Q_FORBID"
rm -f "$QF"

# Q6g — idle, then pending, then idle: a pending required check RESETS the count (checks green on ticks 1-2, pending on
# 3-4, green from 5: the idle ticks are 5-10, expiry on tick 10). A pending check that merely paused the count would
# expire on tick 8.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_PENDING_FROM=3 MOCK_PENDING_UNTIL=4
X_AF_CALLS=1 q_both "Q6g-idle-then-pending-then-idle-resets-the-count" "$QF" \
  "\[10/90\] \[ship\.phase7\.queue_wait_expired\]
\[10/90\] $Q_SYNCED" \
  "\[[1-9]/90\] \[ship\.phase7\.queue_wait_expired\]|$Q_FORBID"
rm -f "$QF"

# Q6h — the idle count is exactly CONSECUTIVE across an armed-read flap: checks green, on tick 4 the armed read says false and the
# queue read says armed (that tick is skipped and restarts the count), then idle ticks 5-10, expiry on tick 10 with the first sync. A reset keyed on
# `real_behind` alone would not restart on tick 4 and would expire on tick 7. The PR stays BEHIND after each push.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_ARMED_FALSE_AT=4 MOCK_NO_MERGE_ON_PUSH=1 MOCK_MERGED_AT=12
ONCE='queue_wait_expired\]' X_AF_CALLS=1 q_both "Q6h-armed-flap-restarts-the-idle-count" "$QF" \
  "\[10/90\] \[ship\.phase7\.queue_wait_expired\]
\[10/90\] auto-sync 1(/6)? pushed" \
  "\[[1-9]/90\] (BEHIND detected|auto-sync)|\[[5-9]/90\] \[ship\.phase7\.queue_wait_expired\]|$Q_FORBID"
rm -f "$QF"

# Q6f — only REQUIRED checks hold the wait: the required `test` check passed and an advisory one (`test-e2e`, whose name
# starts with the required name) is still pending, so the wait expires on tick 6 instead of waiting out the advisory check.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending_optional
ONCE='queue_wait_expired\]' X_AF_CALLS=1 q_both "Q6f-pending-advisory-check-does-not-hold-the-wait" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\]
\[6/90\] $Q_SYNCED" \
  "\[[1-5]/90\] \[ship\.phase7\.queue_wait_expired\]|$Q_FORBID"
rm -f "$QF"

# Q12 — the required `test` aggregate does not EXIST yet while its shard is pending (it is created only after the shards
# finish): an absent required check is not settled while anything is still running, so the wait holds and never expires.
# This is the shape that expired PR #9710's own wait mid-CI. MOCK_MERGED_AT=9 ends the poll after tick 6, where a count
# over present required checks alone would have expired.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=absent_pending MOCK_MERGED_AT=9
ONCE='\[ship\.phase7\.queue_wait\]' q_both "Q12-absent-required-check-while-a-shard-runs-holds-the-wait" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "BEHIND detected|auto-sync|queue_wait_expired|$Q_FORBID"
rm -f "$QF"

# Q12b — … but when NOTHING is pending and the required check is still absent, it will not appear: that is idle, and the
# wait expires on tick 6 (fails toward today's sync, so a required check no workflow produces cannot hold the wait).
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=absent_settled
ONCE='queue_wait_expired\]' X_AF_CALLS=1 q_both "Q12b-absent-required-check-with-nothing-running-expires" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\]
\[6/90\] $Q_SYNCED" \
  "\[[1-5]/90\] \[ship\.phase7\.queue_wait_expired\]|$Q_FORBID"
rm -f "$QF"

# Q7 — DIRTY with a clean local merge-tree is rewritten to BEHIND by the DIRTY block; that is NOT a GitHub BEHIND
# reading, so it syncs as today even on a queue repo.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_MSS=DIRTY
q_both "Q7-dirty-derived-behind-still-syncs" "$QF" \
  "$Q_SYNCED" \
  "queue_wait\]|ship\.phase7\.dirty\] PR is DIRTY|$Q_FORBID"
rm -f "$QF"

# Q8 — a dequeue while waiting: the every-5th-OPEN-tick queue read (queued at tick 5, removed at tick 10) stops the
# poll within 5 ticks of the removal; no sync, no tick 11.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_GQL_SEQ=queued,removed
X_QA_CALLS=1 q_both "Q8-dequeue-while-waiting-stops" "$QF" \
  "\[10/90\] \[ship\.phase7\.dequeued\] PR 4387 left the merge queue unmerged
\[scenario exit rc=0\]" \
  "\[11/90\]|auto-sync|Merge made by|$Q_FORBID"
rm -f "$QF"

# Q9 — a PR the queue holds while it still reads BEHIND and armed (a defensive state: a queued PR was measured as
# disarmed): the enqueue is reported exactly once although the queue is read on ticks 5 and 10, and each queued reading
# restarts the idle count, so the PR never expires (it has no pending PR check) and `--step` is never called.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_GQL_SEQ=queued MOCK_MERGED_AT=12
ONCE='\[ship\.phase7\.queued\]' X_QA_CALLS=1 q_both "Q9-queued-pr-reported-once-and-never-expired" "$QF" \
  "\[5/90\] \[ship\.phase7\.queued\] PR 4387 is in the merge queue
MERGED CLEAN" \
  "queue_wait_expired|kind=queued|sync_noop|auto-sync|Merge made by|$Q_FORBID"
rm -f "$QF"

# Q9b — expiry with an UNREADABLE queue read: the queue reads fail (no `queued` sighting resets the count), the idle count
# expires on tick 6 and the fallback `--step` fails closed on the same unreadable read (kind=gh, exit 4), stopping the poll
# loudly; nothing is ever pushed.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_GQL_SEQ=fail
X_AF_CALLS=1 q_both "Q9b-expiry-with-an-unreadable-queue-read-stops-and-never-pushes" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\]
kind=gh rc=4
\[6/90\] \[ship\.phase7\.sync_failed\] sync-pr-behind\.sh exited 4 \(see its line above\)\. Stopping the poll\." \
  "auto-sync [0-9/]+ pushed|\[7/90\]|$Q_FORBID"
rm -f "$QF"

# Q13 — a PR the queue holds (Guard 4): state lines every 15th tick, not every 3rd. `main` has a queue rule, so the slow
# heartbeat holds from tick 1, before the first queue read at tick 5: the only state lines are ticks 1 and 16 and the MERGED change.
# The queued line carries the position and prints once while the answer is unchanged (reads at 5, 10, 15, 20, 25, 30).
Q13_KNOBS=(MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_GQL_SEQ=queued MOCK_MSS=UNKNOWN)
q_mocks "${Q13_KNOBS[@]}" MOCK_MERGED_AT=31
ONCE='\[ship\.phase7\.queued\] PR 4387 is in the merge queue \(queued OPEN armed removal=none pos=[0-9]+\)' X_QA_CALLS=1 q_both "Q13-queued-heartbeat-every-15th-tick" "$QF" \
  "\[1/90\] PR 4387 OPEN UNKNOWN
\[5/90\] \[ship\.phase7\.queued\] PR 4387 is in the merge queue \(queued OPEN armed removal=none pos=1\)
\[16/90\] PR 4387 OPEN UNKNOWN
\[31/90\] PR 4387 MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[([2-9]|1[0-57-9]|2[0-9]|30)/90\] PR 4387 |queue_wait|auto-sync|$Q_FORBID"
rm -f "$QF"
# Q13b — the queue position moves (3, then 2): the queued line prints again, once per distinct answer.
q_mocks "${Q13_KNOBS[@]}" MOCK_QPOS_SEQ=3,2 MOCK_MERGED_AT=17
ONCE='queued\].*pos=3\)
queued\].*pos=2\)' X_QA_CALLS=1 q_both "Q13b-queued-line-reprints-when-the-position-moves" "$QF" \
  "\[5/90\] \[ship\.phase7\.queued\] PR 4387 is in the merge queue \(queued OPEN armed removal=none pos=3\)
\[10/90\] \[ship\.phase7\.queued\] PR 4387 is in the merge queue \(queued OPEN armed removal=none pos=2\)
MERGED CLEAN" \
  "auto-sync|$Q_FORBID"
rm -f "$QF"
# Q13c — the PR leaves the queue without a dequeue (removal=none, never seen queued by --step): the read at tick 10 says
# not_queued, and the heartbeat stays at every 15th tick, because it follows the queue rule and not the queue state.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_GQL_SEQ=queued,not_queued MOCK_MSS=UNKNOWN MOCK_MERGED_AT=14
X_QA_CALLS=1 q_both "Q13c-leaving-the-queue-keeps-every-15th-tick" "$QF" \
  "\[1/90\] PR 4387 OPEN UNKNOWN
\[14/90\] PR 4387 MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[([2-9]|1[0-3])/90\] PR 4387 |ship\.phase7\.dequeued|removed|$Q_FORBID"
rm -f "$QF"

# Q13d — armed, not yet queued, OPEN BEHIND on every tick while the required checks run: two state lines in 30 ticks, not ten.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_GQL_SEQ=not_queued MOCK_MERGED_AT=31
q_both "Q13d-armed-behind-heartbeat-every-15th-tick" "$QF" \
  "\[1/90\] PR 4387 OPEN BEHIND
\[16/90\] PR 4387 OPEN BEHIND
\[31/90\] PR 4387 MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[([2-9]|1[0-57-9]|2[0-9]|30)/90\] PR 4387 |auto-sync|queue_wait_expired|$Q_FORBID"
rm -f "$QF"
# Q13e — no queue rule: the heartbeat stays at every 3rd tick.
q_mocks MOCK_RULES=noqueue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_MSS=UNKNOWN MOCK_MERGED_AT=8
q_both "Q13e-no-queue-rule-keeps-every-3rd-tick" "$QF" \
  "\[1/90\] PR 4387 OPEN UNKNOWN
\[4/90\] PR 4387 OPEN UNKNOWN
\[7/90\] PR 4387 OPEN UNKNOWN
\[8/90\] PR 4387 MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[[2356]/90\] PR 4387 |$Q_FORBID"
rm -f "$QF"

# Q10 — a required check failing still exits the poll on its own tick under queue mode.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail
q_both "Q10-required-check-failure-exits" "$QF" \
  "\[1/90\] \[ship\.phase7\.required_failed\] check='test'" \
  "queue_wait\]|auto-sync|$Q_FORBID"
rm -f "$QF"

# Q11 (not scenario 11 above: this one carries a queue rule) — auto-sync disabled (not inside a worktree): QUEUE_RULE is
# never read, so the first BEHIND tick is the named behind_no_sync stop exactly as today, not a silent wait.
Q_TAIL='git() {
  case "$1 ${2:-}" in
    "rev-parse --is-inside-work-tree") echo false ;;
    *) _git_base "$@" ;;
  esac
}'
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending
q_both "Q11-queue-rule-with-sync-disabled-keeps-the-named-stop" "$QF" \
  "\[1/90\] \[ship\.phase7\.behind_no_sync\] PR 4387 is BEHIND" \
  "queue_wait|BEHIND detected|auto-sync [0-9/]+ pushed|$Q_FORBID"
rm -f "$QF"
Q_TAIL=""

# ── V rows — ADR-276 S3 (#9728): a red `test` on a PR that was marked ready ────────────────────────────────────────────
# With CI_DRAFT_LIGHT on, a draft's `test` is red by design, and after `gh pr ready` that row is the newest `test` row for the
# 38 to 51 minutes the ready run takes: `gh pr checks` says `fail`, and the intersection scan used to end the poll on it. The block
# now asks ci-head-verdict.sh (the real script has its own suite; here a STUB root answers from $MOCK_STATE/vstate, and a missing
# answer exits 3) and ignores the `test` failure while the verdict is pending-full or no-run, or full-decided with reason green-test
# (a newer green supersedes the row, #14680); stalled and awaiting-approval stop the poll with `[ship.phase7.ready_unarmed]` and the
# recovery command; any other full-decided and n/a keep `required_failed`. An error or an empty answer means "not known yet": the row is
# skipped for at most QUEUE_GRACE_TICKS failed reads in a row, then taken at face value (V6). The question is always `verdict --ready-run`, so a
# manual run's green cannot hide a ready run that is still in flight (V17) or that ended red (V21). Another failing required check is never softened. Every row runs against BOTH the ship block and the mirror.
# A logging `timeout` first in PATH, for V31 and R2b (the note at R2b says why it is a bash script).
TO_SHIM='real_to="$(command -v timeout)"
mkdir -p "$MOCK_STATE/shim"
cat > "$MOCK_STATE/shim/timeout" <<SHIM
#!/usr/bin/env bash
printf "%s\n" "\$*" >> "\$MOCK_STATE/timeout-calls"
exec $real_to "\$@"
SHIM
chmod +x "$MOCK_STATE/shim/timeout"
PATH="$MOCK_STATE/shim:$PATH"'
RANV=()
v_both() { RANV+=("$1"); run_scenario_both "$@"; }
VROOT="$(mktemp -d)"
_TMP_OWNED+=("$VROOT")
assert_fixture_dir "$VROOT"
cp -R "$PLUGIN_COPY/." "$VROOT/" || { printf 'FATAL: could not copy the plugin copy into %s\n' "$VROOT" >&2; exit 1; }
cat > "$VROOT/scripts/ci-head-verdict.sh" <<'VSTUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_STATE/vcalls"
# vseq (optional, comma list, the LAST entry repeats) answers per CALL, as in RVSTUB below; otherwise vstate answers every call alike.
if [[ -f "$MOCK_STATE/vseq" ]]; then IFS=, read -ra vm < "$MOCK_STATE/vseq"; vn="$(grep -c '' "$MOCK_STATE/vcalls")"; st="${vm[$((vn-1))]:-${vm[${#vm[@]}-1]}}"
else st="$(cat "$MOCK_STATE/vstate" 2>/dev/null)"; fi
# Tokens (#14680): `<state>` (reason=stub) or `<state>:<reason>`; `mute` prints nothing; `inflight` is a manual run's green beside a ready
# run in flight, so the answer depends on the flag: a fence that forgets `--ready-run` is told green-test and fails its row.
case "$st" in
  mute) exit 0 ;;
  inflight) st="full-decided:green-test"; [[ " $* " == *" --ready-run "* ]] && st="pending-full:run-in-progress" ;;
esac
# The REAL error shape: a state=error marker (outside the six-state set) AND exit 3, as ci-head-verdict.sh prints it.
[[ -n "$st" && "$st" != error ]] || { printf 'SOLEUR_CI_HEAD_VERDICT state=error pr=%s sha=x run=none reason=api-error\n' "$2"; exit 3; }
rs=stub; [[ "$st" == *:* ]] && { rs="${st#*:}"; st="${st%%:*}"; }
printf 'SOLEUR_CI_HEAD_VERDICT state=%s pr=%s sha=x run=none reason=%s\n' "$st" "$2" "$rs"
VSTUB
chmod +x "$VROOT/scripts/ci-head-verdict.sh"
SCEN_ROOT="$VROOT"
V_FORBID="$Q_FORBID"
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail MOCK_MERGED_AT=3 'echo pending-full > "$MOCK_STATE/vstate"'
v_both "V1-pending-full-ignores-the-draft-red-test" "$QF" \
  "MERGED CLEAN" \
  "required_failed|ready_unarmed|shard_red|$V_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail MOCK_MERGED_AT=3 'echo no-run > "$MOCK_STATE/vstate"'
v_both "V2-no-run-keeps-polling-never-required_failed" "$QF" \
  "MERGED CLEAN" \
  "required_failed|ready_unarmed|shard_red|$V_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail 'echo stalled > "$MOCK_STATE/vstate"'
v_both "V3-stalled-stops-with-the-recovery-command" "$QF" \
  "\[1/90\] \[ship\.phase7\.ready_unarmed\] .*stalled
Start no fix loop\. Recovery: .*ready-run-wait\.md" \
  "required_failed|MERGED|$V_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail 'echo awaiting-approval > "$MOCK_STATE/vstate"'
v_both "V4-awaiting-approval-stops-and-names-it" "$QF" \
  "\[1/90\] \[ship\.phase7\.ready_unarmed\] .*awaiting-approval" \
  "required_failed|MERGED|$V_FORBID"
rm -f "$QF"
for vs in full-decided n/a; do
  q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail "echo $vs > \"\$MOCK_STATE/vstate\""
  v_both "V5-$vs-keeps-required_failed" "$QF" \
    "\[1/90\] \[ship\.phase7\.required_failed\] check='test'" \
    "ready_unarmed|$V_FORBID"
  rm -f "$QF"
done
# V6 — an unanswered resolver holds the red `test` for five ticks, then the row counts as it reads; the exit line says why.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail
X_V_CALLS=6 v_both "V6-an-unanswered-resolver-holds-five-ticks-then-required_failed" "$QF" \
  "\[6/90\] \[ship\.phase7\.required_failed\] check='test' verdict=unread" \
  "ready_unarmed|queue_wait_expired|BEHIND detected|$V_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=test_e2e_fail 'echo pending-full > "$MOCK_STATE/vstate"'
v_both "V7-pending-full-softens-only-test-another-required-failure-still-exits" "$QF" \
  "\[1/90\] \[ship\.phase7\.required_failed\] check='e2e'" \
  "check='test'|check='e2e' verdict=|ready_unarmed|$V_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=test_e2e_fail
v_both "V7b-a-failed-read-is-not-printed-beside-another-check" "$QF" \
  "\[1/90\] \[ship\.phase7\.required_failed\] check='e2e'" \
  "check='test'|check='e2e' verdict=|ready_unarmed|$V_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending 'echo stalled > "$MOCK_STATE/vstate"'
X_V_CALLS=0 v_both "V8-a-pending-test-no-resolver-call" "$QF" \
  "\[1/90\]" \
  "ready_unarmed|required_failed"
rm -f "$QF"
# V12 to V16 — the QUEUE WAIT asks the same verdict (#13165). Every other required check is green and `test` is the draft
# run's red row: not pending and not absent, so the wait used to expire on tick 6 and push a sync that cancelled the battery deciding
# `test`. A row that reads red while the verdict is pending-full is pending, as long as that lasts; no-run counts for at most
# QUEUE_GRACE_TICKS ticks per poll (a cancelled newest run stays no-run by itself, and the fallback sync is what starts a fresh one).
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=draft_red MOCK_MERGED_AT=14 'echo pending-full > "$MOCK_STATE/vstate"'
ONCE='\[ship\.phase7\.queue_wait\]' X_V_CALLS=13 v_both "V12-pending-full-holds-the-queue-wait" "$QF" \
  "\[1/90\] \[ship\.phase7\.queue_wait\] PR 4387
MERGED CLEAN
\[scenario exit rc=0\]" \
  "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V12b — a no-run that never becomes a run: 5 held ticks, then 6 idle ones; the wait expires on tick 11 and syncs. Errexit host.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=draft_red 'echo no-run > "$MOCK_STATE/vstate"'
ONCE='queue_wait_expired\]' SCENARIO_SET_E=1 X_AF_CALLS=1 v_both "V12b-a-permanent-no-run-expires-at-tick-11" "$QF" \
  "\[11/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[11/90\] $Q_SYNCED" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V12c — the allowance is spent per poll, not per streak: three no-run ticks, one pending-full, then no-run for good expires on tick 12
# (an allowance the pending-full tick refilled would expire on tick 15).
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=draft_red 'echo no-run,no-run,no-run,pending-full,no-run > "$MOCK_STATE/vseq"'
ONCE='queue_wait_expired\]' X_V_CALLS=12 X_AF_CALLS=1 v_both "V12c-the-no-run-allowance-is-per-poll" "$QF" \
  "\[12/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[12/90\] $Q_SYNCED" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V13 — a verdict never outlives its tick: from tick 4 the failure-scan read errors (no verdict this tick) while the wait's own read
# still shows the red row, so the wait asks for itself (#14680) and hears that nothing is in flight: ticks 4 to 9 are idle, expiry on
# tick 9 (the 6th idle tick). A verdict kept from tick 3 would hold to the end. V13b: the same with the ready run still in flight holds.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=draft_red_scan_err \
  'echo pending-full,pending-full,pending-full,full-decided:green-test > "$MOCK_STATE/vseq"'
ONCE='queue_wait_expired\]' X_V_CALLS=9 X_AF_CALLS=1 v_both "V13-a-stale-verdict-never-holds" "$QF" \
  "\[9/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[9/90\] $Q_SYNCED" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=draft_red_scan_err MOCK_MERGED_AT=14 'echo pending-full > "$MOCK_STATE/vstate"'
X_V_CALLS=13 v_both "V13b-a-red-row-only-the-wait-sees-is-asked-about" "$QF" \
  "MERGED CLEAN" \
  "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V13c — the check list cannot be read at all, but the resolver can: the ready run in flight still holds.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=error MOCK_MERGED_AT=14 'echo inflight > "$MOCK_STATE/vstate"'
X_V_CALLS=13 v_both "V13c-an-unreadable-check-list-does-not-hide-the-ready-run" "$QF" \
  "MERGED CLEAN" \
  "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V14 — the mirror of V13: the hold reads the ROW, so a wait read that errors from tick 4 is idle whatever the scan's verdict says.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=draft_red_wait_err 'echo pending-full > "$MOCK_STATE/vstate"'
ONCE='queue_wait_expired\]' X_V_CALLS=9 X_AF_CALLS=1 v_both "V14-a-failed-wait-read-is-idle" "$QF" \
  "\[9/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[9/90\] $Q_SYNCED" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V15 — a tick that is not a wait tick (BLOCKED on tick 3) neither refills the no-run allowance nor spends it: held on ticks 1, 2, 4, 5
# and 6, idle from 7, expiry on tick 12 with 11 no-run ticks (a spend on tick 3 would expire on 11, a refill on 14).
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=draft_red MOCK_BLOCKED_AT=3 'echo no-run > "$MOCK_STATE/vstate"'
ONCE='queue_wait_expired\]' X_AF_CALLS=1 v_both "V15-a-non-wait-tick-neither-refills-nor-spends" "$QF" \
  "\[12/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387 .* \(no-run ticks: 11\)
\[12/90\] $Q_SYNCED" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V16 — the hold names its states: `test` is not required, so a decided verdict does not exit the scan; its red row is not pending,
# and the absent required e2e does not borrow it, so the wait expires on tick 6.
for vs in full-decided n/a; do
  q_mocks MOCK_RULES=queue_e2e MOCK_ARMED=true MOCK_CHECKS=required_fail "echo $vs > \"\$MOCK_STATE/vstate\""
  ONCE="queue_wait_expired\]
shard_red\] check='test'" X_V_CALLS=6 X_AF_CALLS=1 v_both "V16-$vs-does-not-hold" "$QF" \
    "\[6/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387 .* \(no-run ticks: 0\)
\[6/90\] $Q_SYNCED
\[1/90\] \[ship\.phase7\.shard_red\] check='test'" \
    "required_failed|ready_unarmed|$V_FORBID"
  rm -f "$QF"
done
# V17 to V27 — #14680: a manual run's green `test` beside the draft run's red one, and a verdict read that fails. `manual_green` shows both
# rows, `manual_green_only` only the green one (no red row in the list), each beside a green e2e and a pending non-required shard.
# V17 — the ready run is still going: neither the red row nor the green one decides `test`, so no exit, no expiry, no sync.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green MOCK_MERGED_AT=14 'echo inflight > "$MOCK_STATE/vstate"'
X_V_CALLS=13 v_both "V17-a-manual-green-does-not-end-the-wait-for-the-ready-run" "$QF" \
  "\[1/90\] \[ship\.phase7\.queue_wait\] PR 4387
MERGED CLEAN" \
  "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|shard_red\] check='test'|$V_FORBID"
rm -f "$QF"
# V18 — no red row at all, so the failure scan has nothing to ask about: the wait asks for itself, once per tick. V18e: errexit host.
for ve in 0 1; do
  q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green_only MOCK_MERGED_AT=14 'echo inflight > "$MOCK_STATE/vstate"'
  vn=V18; [[ "$ve" == 1 ]] && vn=V18e
  SCENARIO_SET_E="$ve" X_V_CALLS=13 v_both "$vn-the-wait-asks-when-no-red-row-does" "$QF" \
    "\[1/90\] \[ship\.phase7\.queue_wait\] PR 4387
MERGED CLEAN
\[scenario exit rc=0\]" \
    "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|$V_FORBID"
  rm -f "$QF"
done
# V18c, V18s, V18a — `test` cancelled, skipped or absent, with nothing required pending: the ready run in flight holds the wait the same way.
for vm in c:test_cancel:queue2 s:test_skipping:queue2 a:absent_settled:queue; do
  IFS=: read -r vl vc vr <<<"$vm"
  q_mocks "MOCK_RULES=$vr" MOCK_ARMED=true "MOCK_CHECKS=$vc" MOCK_MERGED_AT=14 'echo inflight > "$MOCK_STATE/vstate"'
  X_V_CALLS=13 v_both "V18$vl-$vc-with-the-ready-run-in-flight-holds" "$QF" \
    "MERGED CLEAN" \
    "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|$V_FORBID"
  rm -f "$QF"
done
# V20 — five failed reads, an answer, five more, another kind of answer, one more: any answer restarts the count of failed reads in a row,
# and a held tick is not an idle one.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=draft_red MOCK_MERGED_AT=14 \
  'echo error,error,error,error,error,no-run,error,error,error,error,error,pending-full,error > "$MOCK_STATE/vseq"'
X_V_CALLS=13 v_both "V20-failed-reads-are-counted-in-a-row" "$QF" \
  "MERGED CLEAN" \
  "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V20c — the third answer that lets a red row pass, `green-test`, restarts the count too: five failed reads, green-test, five more.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green MOCK_MERGED_AT=14 \
  'echo error,error,error,error,error,full-decided:green-test,error,error,error,error,error,pending-full > "$MOCK_STATE/vseq"'
X_V_CALLS=13 v_both "V20c-a-green-test-restarts-the-failed-read-count" "$QF" \
  "MERGED CLEAN" \
  "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V20b — an empty answer is a failed read. Errexit host: a resolver that says nothing must not end the poll's shell either.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=draft_red MOCK_MERGED_AT=14 'echo mute,mute,mute,pending-full > "$MOCK_STATE/vseq"'
SCENARIO_SET_E=1 X_V_CALLS=13 v_both "V20b-an-empty-answer-is-a-failed-read" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V21 — the ready run ended red: its answer stops the poll on the first tick that reads it, the manual green and a failed read before it
# notwithstanding, and the exit line names the verdict.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green 'echo error,full-decided:run-failure > "$MOCK_STATE/vseq"'
X_V_CALLS=2 v_both "V21-a-red-ready-run-still-stops" "$QF" \
  "\[2/90\] \[ship\.phase7\.required_failed\] check='test' verdict=full-decided" \
  "queue_wait_expired|BEHIND detected|auto-sync|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V23 — `test` is not required, so nothing exits: the held ticks 1 to 5 are neutral, from tick 6 the row is a settled red, expiry on 11.
q_mocks MOCK_RULES=queue_e2e MOCK_ARMED=true MOCK_CHECKS=required_fail
ONCE="queue_wait_expired\]" X_V_CALLS=11 X_AF_CALLS=1 v_both "V23-the-hold-ends-in-the-idle-count-too" "$QF" \
  "\[11/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[11/90\] $Q_SYNCED" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V24 — the superseded red row with nothing in flight: settled, so the wait expires and syncs as for any settled PR. The one failed read
# (tick 6) neither counts nor resets: expiry on tick 7, not 6 and not 12.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green \
  'g=full-decided:green-test; echo "$g,$g,$g,$g,$g,error,$g" > "$MOCK_STATE/vseq"'
ONCE='queue_wait_expired\]' X_V_CALLS=7 X_AF_CALLS=1 v_both "V24-a-superseded-red-row-is-settled-not-failed" "$QF" \
  "\[7/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[7/90\] $Q_SYNCED" \
  "required_failed|ready_unarmed|shard_red\] check='test'|$V_FORBID"
rm -f "$QF"
# V25 — guard: where `test` is not a required check, the wait has nothing to ask about it.
q_mocks MOCK_RULES=queue_e2e MOCK_ARMED=true MOCK_CHECKS=manual_green_only 'echo inflight > "$MOCK_STATE/vstate"'
ONCE='queue_wait_expired\]' X_V_CALLS=0 X_AF_CALLS=1 v_both "V25-the-wait-asks-only-about-a-required-test" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[6/90\] $Q_SYNCED" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V26 — only `pending-full` makes the wait's own ask hold: a failed ask, a settled answer and a no-run are idle ticks, expiry on tick 6.
for vs in error full-decided:green-test full-decided:run-failure no-run; do
  q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green_only "echo $vs > \"\$MOCK_STATE/vstate\""
  ONCE='queue_wait_expired\]' X_V_CALLS=6 X_AF_CALLS=1 v_both "V26-${vs/:/-}-from-the-waits-own-ask-is-idle" "$QF" \
    "\[6/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[6/90\] $Q_SYNCED" \
    "required_failed|ready_unarmed|$V_FORBID"
  rm -f "$QF"
done
# V27 — the wait's own ask hears that the ready run is stalled: the same stop as in the failure scan, never a sync that would cancel it.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green_only 'echo pending-full,pending-full,stalled > "$MOCK_STATE/vseq"'
ONCE='ready_unarmed\]' X_V_CALLS=3 v_both "V27-the-wait-stops-on-a-stalled-ready-run" "$QF" \
  "\[3/90\] \[ship\.phase7\.ready_unarmed\] .*stalled.*ready-run-wait\.md" \
  "queue_wait_expired|BEHIND detected|auto-sync|required_failed|$V_FORBID"
rm -f "$QF"
# V28 — a permanent no-run beside a manual green: five held ticks, then idle, and a spent allowance is not a reason to ask twice in a tick
# (11 calls, not 17).
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green 'echo no-run > "$MOCK_STATE/vstate"'
ONCE='queue_wait_expired\]' X_V_CALLS=11 X_AF_CALLS=1 v_both "V28-a-spent-no-run-allowance-does-not-ask-again" "$QF" \
  "\[11/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[11/90\] $Q_SYNCED" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V29 — another required check is pending: the tick is not idle, so there is nothing to ask.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green_e2e MOCK_MERGED_AT=9 'echo inflight > "$MOCK_STATE/vstate"'
X_V_CALLS=0 v_both "V29-no-ask-while-a-required-check-is-pending" "$QF" \
  "MERGED CLEAN" \
  "queue_wait_expired|BEHIND detected|auto-sync|required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V30 — a held tick outside the queue wait (no queue rule) pushes nothing: no sync on BEHIND; on DIRTY (a real conflict here) neither a
# regeneration merge nor the conflict exit before the red row is read. The sixth failed read stops the poll; before #14680 the first did.
Q_TAIL='git() { case "$1 ${2:-}" in "merge-tree "*) return 1 ;; *) _git_base "$@" ;; esac; }'
for vs in BEHIND DIRTY; do
  q_mocks MOCK_RULES=noqueue MOCK_ARMED=true MOCK_CHECKS=draft_red "MOCK_MSS=$vs"
  X_V_CALLS=6 v_both "V30-a-held-tick-does-not-sync-$vs" "$QF" \
    "\[6/90\] \[ship\.phase7\.required_failed\] check='test' verdict=unread" \
    "BEHIND detected|auto-sync|ship\.phase7\.dirty\]|ready_unarmed|$V_FORBID"
  rm -f "$QF"
done
# V32 — an answered verdict does not hold the DIRTY block: a conflicting PR gets no ready run, so `no-run` beside the draft run's red row
# must stop with the conflict on the first tick.
q_mocks MOCK_RULES=noqueue MOCK_ARMED=true MOCK_CHECKS=draft_red MOCK_MSS=DIRTY 'echo no-run:conflicting > "$MOCK_STATE/vstate"'
X_V_CALLS=1 v_both "V32-an-answered-verdict-does-not-hold-the-conflict-exit" "$QF" \
  "\[1/90\] \[ship\.phase7\.dirty\] PR is DIRTY" \
  "\[2/90\]|required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
Q_TAIL=""
# V31 — the ask is bounded like the dwell's sample (R2b): a hung read would freeze the poll without a line.
q_mocks MOCK_RULES=queue2 MOCK_ARMED=true MOCK_CHECKS=manual_green MOCK_MERGED_AT=3 'echo inflight > "$MOCK_STATE/vstate"' "$TO_SHIM"
X_FILE=timeout-calls X_FILE_RE='^-k 5 60 bash .*/scripts/ci-head-verdict\.sh verdict 4387 --ready-run$' v_both "V31-the-verdict-ask-runs-under-timeout-k-5-60" "$QF" \
  "MERGED CLEAN" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
# V9-V11 — the resolver does not depend on BEHIND auto-sync (#9728 follow-up). With sync disabled (not inside a worktree)
# the poll has no SYNC_SNAP; the verdict read used to be keyed on it, so a ready PR's draft-run `test` row read as a required
# failure there. An identity-verified root alone enables the resolver; an unverifiable root keeps the raw reading.
Q_TAIL='git() {
  case "$1 ${2:-}" in
    "rev-parse --is-inside-work-tree") echo false ;;
    *) _git_base "$@" ;;
  esac
}'
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail MOCK_MERGED_AT=3 'echo pending-full > "$MOCK_STATE/vstate"'
v_both "V9-sync-disabled-pending-full-still-ignores-the-draft-red-test" "$QF" \
  "BEHIND auto-sync disabled
\[1/90\] \[ship\.phase7\.behind_no_sync\]" \
  "required_failed|ready_unarmed|$V_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail 'echo stalled > "$MOCK_STATE/vstate"'
v_both "V10-sync-disabled-stalled-stops-with-the-recovery-command" "$QF" \
  "\[1/90\] \[ship\.phase7\.ready_unarmed\] .*stalled" \
  "required_failed|MERGED|$V_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=required_fail 'echo pending-full > "$MOCK_STATE/vstate"'
SCEN_ROOT=unset v_both "V11-unset-root-keeps-the-raw-required_failed" "$QF" \
  "\[1/90\] \[ship\.phase7\.required_failed\] check='test'" \
  "ready_unarmed|$V_FORBID"
rm -f "$QF"
Q_TAIL=""
SCEN_ROOT=""

WANTV="V1-pending-full-ignores-the-draft-red-test V2-no-run-keeps-polling-never-required_failed V3-stalled-stops-with-the-recovery-command V4-awaiting-approval-stops-and-names-it V5-full-decided-keeps-required_failed V5-n/a-keeps-required_failed V6-an-unanswered-resolver-holds-five-ticks-then-required_failed V7-pending-full-softens-only-test-another-required-failure-still-exits V7b-a-failed-read-is-not-printed-beside-another-check V8-a-pending-test-no-resolver-call V12-pending-full-holds-the-queue-wait V12b-a-permanent-no-run-expires-at-tick-11 V12c-the-no-run-allowance-is-per-poll V13-a-stale-verdict-never-holds V13b-a-red-row-only-the-wait-sees-is-asked-about V13c-an-unreadable-check-list-does-not-hide-the-ready-run V14-a-failed-wait-read-is-idle V15-a-non-wait-tick-neither-refills-nor-spends V16-full-decided-does-not-hold V16-n/a-does-not-hold V17-a-manual-green-does-not-end-the-wait-for-the-ready-run V18-the-wait-asks-when-no-red-row-does V18e-the-wait-asks-when-no-red-row-does V18c-test_cancel-with-the-ready-run-in-flight-holds V18s-test_skipping-with-the-ready-run-in-flight-holds V18a-absent_settled-with-the-ready-run-in-flight-holds V20-failed-reads-are-counted-in-a-row V20c-a-green-test-restarts-the-failed-read-count V20b-an-empty-answer-is-a-failed-read V21-a-red-ready-run-still-stops V23-the-hold-ends-in-the-idle-count-too V24-a-superseded-red-row-is-settled-not-failed V25-the-wait-asks-only-about-a-required-test V26-error-from-the-waits-own-ask-is-idle V26-full-decided-green-test-from-the-waits-own-ask-is-idle V26-full-decided-run-failure-from-the-waits-own-ask-is-idle V26-no-run-from-the-waits-own-ask-is-idle V27-the-wait-stops-on-a-stalled-ready-run V28-a-spent-no-run-allowance-does-not-ask-again V29-no-ask-while-a-required-check-is-pending V30-a-held-tick-does-not-sync-BEHIND V30-a-held-tick-does-not-sync-DIRTY V32-an-answered-verdict-does-not-hold-the-conflict-exit V31-the-verdict-ask-runs-under-timeout-k-5-60 V9-sync-disabled-pending-full-still-ignores-the-draft-red-test V10-sync-disabled-stalled-stops-with-the-recovery-command V11-unset-root-keeps-the-raw-required_failed"
if [[ "${RANV[*]}" == "$WANTV" ]]; then
  pass "[V-rows] verdict row set is exactly: ${#RANV[@]} rows"
else
  fail "[V-rows] verdict row set drifted: got '${RANV[*]}'"
fi

# ── Q14 rows — the disarm exit (P1, 2026-12-08) and fetch-error neutrality (#13597) ─────────────────────────────────────────
# On a merge-queue main, a poll that has seen the PR armed (aseen: a qwait tick, an armed/queued every-5th-tick queue read, or the
# fence's ASEEN0 placeholder substituted to 1) never syncs a GitHub BEHIND whose raw autoMergeRequest read is `false` without one
# fresh --queue-state read: queued / not_queued … armed / MERGED / CLOSED -> no sync that tick; dequeued -> the
# dequeue stop; anything else, unreadable included -> [ship.phase7.disarmed] and the poll stops, nothing merged or pushed. A raw read
# that fails (ERR) is a no-op tick: no queue read, no sync, no stop (RV6i).
# q_both_a <ASEEN0> <label> <mocks> <must> [forbid] — q_both on copies of both fences with `<armed-by-this-run>` substituted.
q_both_a() {
  local v="$1" ab am; shift
  ab="$(mktemp)"
  _TMP_OWNED+=("$ab")
  am="$(mktemp)"
  _TMP_OWNED+=("$am")
  sed "s/<armed-by-this-run>/$v/g" "$BLOCK_FILE" > "$ab"; sed "s/<armed-by-this-run>/$v/g" "$MIRROR_FILE" > "$am"
  if cmp -s "$ab" "$BLOCK_FILE" || cmp -s "$am" "$MIRROR_FILE"; then fail "[$1] substituting <armed-by-this-run> changed nothing in a fence"; fi
  RANQ+=("$1")
  run_scenario "$1:ship" "$2" "$3" "${4:-}" "$ab"
  run_scenario "$1:merge-pr" "$2" "$3" "${4:-}" "$am"
  rm -f "$ab" "$am"
}
# X_POST hook: the git mock records a merge in $MOCK_STATE/merges and a push in $MOCK_STATE/pushed.
q_no_push() { if [[ -e "$MOCK_STATE/merges" || -e "$MOCK_STATE/pushed" ]]; then fail "[$1] the poll ran git merge or git push"; else pass "[$1] no git merge, no git push"; fi; }
Q_DIS='\[ship\.phase7\.disarmed\] PR 4387 raw='
Q_NOSYNC="BEHIND detected|auto-sync|Merge made by|MOCK: git merge|$Q_FORBID"

# Q14 — armed (qwait ticks 1-2 latch aseen), then the raw read says disarmed on BEHIND tick 3 and the confirming read answers
# not_queued OPEN disarmed (no seen-queued marker): one disarmed line on tick 3, the poll stops, nothing merged or pushed.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_ARMED_FALSE_AT=3 MOCK_GQL_SEQ=dequeued
ONCE="$Q_DIS" X_POST=q_no_push q_both "Q14-armed-then-disarmed-behind-exits-no-push" "$QF" \
  "\[1/90\] \[ship\.phase7\.queue_wait\]
\[3/90\] $Q_DIS"'false queue-state=not_queued OPEN disarmed removal=none pos=-: '"
\[scenario exit rc=0\]" \
  "\[4/90\]|$Q_NOSYNC"
rm -f "$QF"

# Q14b — the same, the confirming read fails (exit 4): queue-state=unreadable, no push. Q14b-errexit: under `set -e` the failed read
# still reaches the marker line.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_ARMED_FALSE_AT=3 MOCK_GQL_SEQ=fail
ONCE="$Q_DIS" X_POST=q_no_push q_both "Q14b-unreadable-confirm-exits-no-push" "$QF" \
  "\[3/90\] $Q_DIS"'false queue-state=unreadable: '"
\[scenario exit rc=0\]" \
  "\[4/90\]|kind=gh|$Q_NOSYNC"
ONCE="$Q_DIS" X_POST=q_no_push SCENARIO_SET_E=1 q_both "Q14b-errexit" "$QF" \
  "\[3/90\] $Q_DIS"'false queue-state=unreadable: '"
\[scenario exit rc=0\]" \
  "\[4/90\]|$Q_NOSYNC"
rm -f "$QF"

# Q14c — never armed: BLOCKED on ticks 1-5 (the tick-5 queue read answers not_queued OPEN disarmed, which never latches), BEHIND
# and disarmed from tick 6: today's sync on tick 6, no disarmed line.
q_mocks MOCK_RULES=queue MOCK_ARMED=false MOCK_CHECKS=pending MOCK_GQL_SEQ=dequeued MOCK_BEHIND_FROM=6
q_both "Q14c-never-armed-syncs-as-today" "$QF" \
  "\[6/90\] BEHIND detected .* auto-sync attempt 1/6
\[6/90\] $Q_SYNCED" \
  "disarmed\]|queue_wait\]|$Q_FORBID"
rm -f "$QF"

# Q4d — Q4's shape (queue rule, disarmed from tick 1) with every queue read answering disarmed: the poll never saw the PR armed,
# so tick 1 syncs as today. A disarm test without the latch reads this as a disarm and stops.
q_mocks MOCK_RULES=queue MOCK_ARMED=false MOCK_CHECKS=pending MOCK_GQL_SEQ=dequeued
q_both "Q4d-queue-unarmed-dequeued-syncs" "$QF" \
  "BEHIND detected .* auto-sync attempt 1/6
$Q_SYNCED" \
  "disarmed\]|queue_wait\]|$Q_FORBID"
rm -f "$QF"

# Q14d — no merge-queue rule, ASEEN0=1 (this run armed), the raw read disarmed: the capture needs QUEUE_RULE == 1, so amr stays
# empty and tick 1 syncs as today.
q_mocks MOCK_RULES=noqueue MOCK_ARMED=true MOCK_ARMED_FALSE_AT=1 MOCK_CHECKS=pending MOCK_GQL_SEQ=dequeued
q_both_a 1 "Q14d-no-queue-armed-then-disarmed-syncs" "$QF" \
  "\[1/90\] BEHIND detected .* auto-sync attempt 1/6
$Q_SYNCED" \
  "disarmed\]|queue_wait\]|$Q_FORBID"
rm -f "$QF"

# Q14f — latched, then the confirming read prints `dequeued OPEN armed …` (the seen-queued marker is present, so --queue-state
# consumes it): the existing dequeue stop prints the confirming read, nothing merged or pushed.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_ARMED_FALSE_AT=3 ': > "$MOCK_STATE/pr-queue-seen-4387"'
ONCE='\[ship\.phase7\.dequeued\]' X_POST=q_no_push q_both "Q14f-confirm-reads-dequeued-no-push" "$QF" \
  "\[3/90\] \[ship\.phase7\.dequeued\] PR 4387 left the merge queue unmerged \(dequeued OPEN armed removal=none pos=-\)\. Stopping the poll
\[scenario exit rc=0\]" \
  "disarmed\]|\[4/90\]|$Q_NOSYNC"
rm -f "$QF"

# Q14g — the queue wait expires on tick 6 and syncs; the PR stays BEHIND and the raw read says disarmed on tick 7. After the expiry
# one queue read asks whether the PR is queued by now; it is not, so tick 7 syncs as the fallback does and never prints `disarmed`.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_NO_MERGE_ON_PUSH=1 MOCK_ARMED_FALSE_AT=7 MOCK_MERGED_AT=9 MOCK_GQL_SEQ=dequeued
ONCE='queue_wait_expired\]' X_AF_CALLS=1 X_FILE=gql-n X_FILE_RE='^5$' q_both "Q14g-expired-then-behind-syncs-after-one-queue-read" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\]
\[6/90\] auto-sync 1(/6)? pushed
\[7/90\] auto-sync 2(/6)? pushed" \
  "disarmed\]|$Q_FORBID"
rm -f "$QF"

# Q14h — latched, then the confirming read answers MERGED (or CLOSED): no sync and no disarmed line on tick 3, the tick still
# sleeps (the sleep log records tick 3), and tick 4's state read ends the poll through the normal MERGED / CLOSED path.
for ST in merged closed; do
  if [[ "$ST" == merged ]]; then END=MOCK_MERGED_AT=4; ENDRE='MERGED CLEAN'; else END=MOCK_CLOSED_AT=4; ENDRE='CLOSED UNKNOWN'; fi
  q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_ARMED_FALSE_AT=3 MOCK_GQL_SEQ=$ST "$END"
  X_POST=q_no_push X_FILE=sleeps X_FILE_RE='^3$' q_both "Q14h-confirm-reads-$ST-skips-tick" "$QF" \
    "\[4/90\] PR 4387 $ENDRE
\[scenario exit rc=0\]" \
    "disarmed\]|dequeued\]|\[5/90\]|$Q_NOSYNC"
  rm -f "$QF"
done

# Q14j — ASEEN0=1 (this run armed): armed on ticks 1-3 while BLOCKED (no qwait tick, no queue read), then BEHIND and disarmed on
# tick 4: the substituted latch alone stops the poll. Q14j-unset: the placeholder left unsubstituted reads as 0, so tick 4 syncs
# (the residual, asserted).
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_BEHIND_FROM=4 MOCK_ARMED_FALSE_AT=4 MOCK_GQL_SEQ=dequeued
ONCE="$Q_DIS" X_POST=q_no_push q_both_a 1 "Q14j-aseen0-seeds-latch" "$QF" \
  "\[4/90\] $Q_DIS"'false queue-state=not_queued OPEN disarmed removal=none pos=-: '"
\[scenario exit rc=0\]" \
  "queue_wait\]|\[5/90\]|$Q_NOSYNC"
q_both "Q14j-unset" "$QF" \
  "\[4/90\] BEHIND detected .* auto-sync attempt 1/6
\[4/90\] $Q_SYNCED" \
  "disarmed\]|queue_wait\]|$Q_FORBID"
rm -f "$QF"

# Q14i — RV6i: latched (qwait ticks 1-2), BEHIND, then the raw autoMergeRequest read FAILS on tick 3 (amr=ERR). A failed read is not
# a disarm: tick 3 is a no-op (no confirming queue read, no sync, no stop), tick 4 waits again and tick 5's MERGED ends the poll.
# The X_POST proves the tick made no GraphQL call (gql-n absent: the confirming read would answer dequeued -> disarmed) and no
# git merge/push; the sleep log proves tick 4 ran. Q14i-errexit: the same under `set -e`. (Never latched + ERR syncs: Q4-error.)
q_no_push_no_gql() {
  q_no_push "$1"
  if [[ -e "$MOCK_STATE/gql-n" ]]; then fail "[$1] the ERR tick made a confirming queue read (gql-n=$(cat "$MOCK_STATE/gql-n"))"; else pass "[$1] no queue read on the ERR tick"; fi
}
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_ARMED_ERR_AT=3 MOCK_GQL_SEQ=dequeued MOCK_MERGED_AT=5
for SE in 0 1; do
  LBL="Q14i-latched-amr-err-is-a-neutral-tick"; (( SE == 1 )) && LBL="Q14i-errexit"
  ONCE='\[ship\.phase7\.queue_wait\]' X_POST=q_no_push_no_gql X_FILE=sleeps X_FILE_RE='^4$' SCENARIO_SET_E=$SE q_both "$LBL" "$QF" \
    "\[1/90\] \[ship\.phase7\.queue_wait\]
\[5/90\] PR 4387 MERGED CLEAN
\[scenario exit rc=0\]" \
    "disarmed\]|dequeued\]|sync_failed|\[6/90\]|$Q_NOSYNC"
done
rm -f "$QF"

# Q14k — TD1: latched (qwait ticks 1-2), BEHIND, the raw read null on tick 3 because the PR is IN the queue (GitHub serves
# autoMergeRequest null for a queued PR, #11789; the GraphQL queued answer carries null too). The confirming read answers queued:
# no disarmed line and no sync; the tick is a wait.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_ARMED_FALSE_AT=3 MOCK_GQL_SEQ=queued MOCK_MERGED_AT=5
ONCE='\[ship\.phase7\.queued\]' X_QA_CALLS=1 X_POST=q_no_push q_both "Q14k-confirm-reads-queued-no-disarm" "$QF" \
  "\[3/90\] \[ship\.phase7\.queued\]
\[5/90\] PR 4387 MERGED CLEAN
\[scenario exit rc=0\]" \
  "disarmed\]|dequeued\]|sync_noop|auto-sync|Merge made by|\[6/90\]|$Q_FORBID"
rm -f "$QF"

# Q6i — #13597 (i): Q6's shape with one fetch-error tick (3) inside the wait. The error tick neither counts nor resets the idle
# count, so the expiry lands on tick 7, one tick after Q6's, never back at the start of a fresh grace window (tick 9).
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_PV_FAIL_AT=3
ONCE='queue_wait_expired\]' X_AF_CALLS=1 q_both "Q6i-fetch-error-does-not-reset-queue-idle" "$QF" \
  "\[3/90\] PR 4387 fetch-error: gh: HTTP 502 from fixture \(pr view state\)
\[7/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387 has been BEHIND with auto-merge armed and no required check pending for 6 ticks
\[7/90\] $Q_SYNCED" \
  "\[[1-6]/90\] \[ship\.phase7\.queue_wait_expired\]|$Q_FORBID"
rm -f "$QF"

# ── S rows — a red NON-required check (13441-p5) ────────────────────────────────────────────────────────────────────────────────
# A failed shard used to stay silent until the aggregate `test` settled. The scan now prints one non-exiting
# [ship.phase7.shard_red] line per failing non-required check name, sanitized (the name is untrusted PR data), and keeps polling.
# Every S row reads OPEN UNSTABLE with no queue rule (a red non-required check is UNSTABLE; the default BEHIND would sync and merge
# on tick 2), resets SCEN_ROOT and Q_TAIL, and backstops a merge so a broken mock fails in a few ticks rather than 90.
RANS=()
s_both() { RANS+=("$1"); run_scenario_both "$@"; }
SCEN_ROOT=""; Q_TAIL=""
# S1's gh stub records every call (r13707, D4b): the shard_red line names `gh pr merge <PR> --disable-auto` for the agent to run,
# so the tick that prints it must make ZERO `pr merge` calls (the text census alone cannot prove the echo never runs it), while
# the same run logs at least one `pr checks` call (positive control: the recorder saw the scan). The recorder's first statement
# appends the argv to a per-row calls file, then the shared stub answers.
Q_TAIL="$(cat <<'EOF'
eval "$(declare -f gh | sed '1s/^gh/_s1_gh/')"
export -f _s1_gh
gh() { printf '%s\n' "$*" >> "$MOCK_STATE/s1-gh-calls"; _s1_gh "$@"; }
EOF
)"
q_mocks MOCK_RULES=noqueue MOCK_MSS=UNSTABLE MOCK_MERGED_AT=8 MOCK_CHECKS=staggered MOCK_SHARD_A_FROM=2 MOCK_SHARD_BC_FROM=4 \
  MOCK_SHARD_D_FROM=6 MOCK_REQ_FAIL_FROM=6
Q_TAIL=""
ONCE="shard_red\] check='test-webplat \(2/2\)'
shard_red\] check='shard-b'
shard_red\] check='shard-c'
shard_red\] check='shard-d'" X_NO_FILE=s1-gh-calls X_NO_RE='^pr merge' X_FILE=s1-gh-calls X_FILE_RE='^pr checks' \
  s_both "S1-staggered-shards-then-required" "$QF" \
  "^00:00:00 \[2/90\] \[ship\.phase7\.shard_red\] check='test-webplat \(2/2\)' — this name is not on the required list\. Untrusted name: poll continues\. If this red is PR-introduced and you will push a fix: before ANY edit, stop this Monitor and run 'gh pr merge 4387 --disable-auto' as its own command \(ship 4a\)\.\$
\[4/90\] .*shard_red\] check='shard-b'
\[4/90\] .*shard_red\] check='shard-c'
\[6/90\] .*shard_red\] check='shard-d'
\[6/90\] \[ship\.phase7\.required_failed\] check='test'" \
  "shard_red\] check='test'|MERGED|\[7/90\]|$Q_FORBID"
rm -f "$QF"
# S2 — fifteen hostile names, each printed once in three ticks in the sanitized shape (the dedup key is the RAW name: `dup` and
# `dup<SOH>` are two checks and print two lines, so that a lookalike cannot hide a real feeder); the forged marker never yields a second bracketed
# marker, `tést` prints as `tst`, the control-prefixed 150-character name is sanitized THEN cut to exactly 100, shell
# metacharacters are stripped, and uppercase letters survive.
q_mocks MOCK_RULES=noqueue MOCK_MSS=UNSTABLE MOCK_MERGED_AT=4 MOCK_CHECKS=hostile LC_ALL=C.UTF-8
SCENARIO_SET_E=1 X_SHARD_SHAPE=15 s_both "S2-hostile-names-are-sanitized" "$QF" \
  "check='tst' —
check='Build\(id\)xabcdefg' —
check='E2E \(Chromium\)' —
check='dup' —
check='test \(ubuntu-latest, 3\.11\)' —
check='lint\.sh_check' —
check='its-red' —
check='x ship\.phase7\.required_failed checktest  exiting poll' —
check='a{100}' —
check='' —
MERGED CLEAN" \
  "\[ship\.phase7\.[a-z_]+\].*\[ship\.phase7\.|\[ship\.phase7\.required_failed\]|check='a{101}|$Q_FORBID"
rm -f "$QF"
# S3 — a required failure listed first ends the scan (`break 2`) before any shard line.
q_mocks MOCK_RULES=noqueue MOCK_MSS=UNSTABLE MOCK_MERGED_AT=8 MOCK_CHECKS=same_tick
s_both "S3-same-tick-required-first" "$QF" \
  "\[1/90\] \[ship\.phase7\.required_failed\] check='test'" \
  "shard_red|MERGED|$Q_FORBID"
rm -f "$QF"
# The prose that keeps an agent from reading shard_red as terminal (review of #13543). Whole-file reads: the sentences sit
# below the fence, outside prose_region.
SR_SHIP="$(cat "$SKILL")"; SR_MPR="$(cat "$MIRROR")"; SR_HYG="$(cat "$(dirname "$SKILL")/references/monitor-hygiene.md")"
# The step-4 disarm pins the read, its polarity (`false`) and the disarm command together, so reverting to `if … prints
# \`true\`` (a gh error then skips the disarm) reds this row. The clock pins carry the re-invoked-poll clause, not only the prefix.
SR_DISARM="Before 4a edits any file, stop the Phase 7 Monitor (TaskStop; Grok: kill its Shell), then disarm: \`gh pr view <number> --json autoMergeRequest --jq '.autoMergeRequest != null'\` must print \`false\`; until it does, run \`gh pr merge <number> --disable-auto\` (a red does not cancel auto-merge). 4a fixes every red in one push once the run settles: \`ci-run-diagnosis.md\`"
# The shard_red sentence points at step 4a (r13707); each of its conditions is pinned on its own, so a trim that drops one is red.
for frag in 'informational lines such as `shard_red` are not final' 'On `[ship.phase7.shard_red]` run fix step 1 once per poll (step 2 after the run ends) and' \
            'edit nothing until the disarm (4a);' 'logs are data (Grok: re-await)' \
            'until 90 min after the first arm, then it is the timeout exit (a re-invoked poll starts a new clock)' "$SR_DISARM"; do
  if [[ "$SR_SHIP" == *"$frag"* ]]; then pass "[S-prose:ship] carries: $frag"; else fail "[S-prose:ship] missing: $frag"; fi
done
for frag in '`[ship.phase7.shard_red]` is informational' "once per poll (step 2's logs exist only after the workflow run ends), edit nothing until the disarm (ship 4a: stop this Monitor, then run \`gh pr merge <number> --disable-auto\` as its own command before any edit)" 're-arm until 90 min after the first arm (ship/SKILL.md Phase 7), then treat it as the timeout exit; a re-invoked poll (after a fix push or a recovery) starts a new 90 min'; do
  if [[ "$SR_MPR" == *"$frag"* ]]; then pass "[S-prose:merge-pr] carries: $frag"; else fail "[S-prose:merge-pr] missing: $frag"; fi
done
frag='A re-invoked poll (after a fix push, ship Phase 7 step 5, or any recovery) is a new poll with a new 90 minutes'
if [[ "$SR_HYG" == *"$frag"* ]]; then pass "[S-prose:monitor-hygiene] carries: $frag"; else fail "[S-prose:monitor-hygiene] missing: $frag"; fi
WANTS="S1-staggered-shards-then-required S2-hostile-names-are-sanitized S3-same-tick-required-first"
if [[ "${RANS[*]}" == "$WANTS" ]]; then
  pass "[S-rows] shard_red row set is exactly: ${#RANS[@]} rows"
else
  fail "[S-rows] shard_red row set drifted: got '${RANS[*]}'"
fi

# ── R and F rows — the required-set read (#11544, inline half) ───────────────────────────────────────────────────────────────
# A PR that is OPEN BLOCKED with every check green, auto-merge armed and not queued is held by something the check list does not
# show. The fence counts a GREEN DWELL: RS_AFTER (10) consecutive ticks on which the PR reads OPEN BLOCKED, the every-5th-tick
# `--queue-state` sample says `not_queued OPEN armed` and the every-5th-tick verdict sample says `full-decided` (both reused between
# samples), then dispatches ONE read to required-set-report.sh, at most RS_MAX (3) per poll, a miss restarts the count (not the
# latch). With the gates holding from the first sample (tick 5) the first read lands at tick 14, then 24 and 34. The marker the
# script prints decides the exit: absent|failed end the poll, anything else (complete, pending, error, no marker) keeps polling.
# Absence is asserted through `MERGED CLEAN`, the stub call counts (X_RS_CALLS / X_V_CALLS) and `[scenario exit rc=0]`, never through
# a missing tick label: the heartbeat prints only on a state change or i % 3 == 1, so `[11/90]` is never printed.
# Three roots, all copies of the default one: RROOT (the verdict stub BRANCHES ON $1 — `verdict` answers from $MOCK_STATE/vstate,
# `required` prints $MOCK_STATE/rs-body and exits $MOCK_STATE/rs-rc — and a script stub that prints the same body), RREAL (the REAL
# required-set-report.sh behind the real fence, so the stub rows do not certify the fence against itself) and RGONE (no script).
RROOT="$(mktemp -d)"
_TMP_OWNED+=("$RROOT")
assert_fixture_dir "$RROOT"
cp -R "$PLUGIN_COPY/." "$RROOT/" || { printf 'FATAL: could not copy the plugin copy into %s\n' "$RROOT" >&2; exit 1; }
cat > "$RROOT/scripts/ci-head-verdict.sh" <<'RVSTUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_STATE/vcalls"
case "${1:-}" in
  verdict)
    # vseq (optional, comma list, the LAST entry repeats) answers per CALL; otherwise vstate answers every call alike.
    vn=$(( $(cat "$MOCK_STATE/vn" 2>/dev/null || echo 0) + 1 )); echo "$vn" > "$MOCK_STATE/vn"
    if [[ -f "$MOCK_STATE/vseq" ]]; then IFS=, read -ra vm < "$MOCK_STATE/vseq"; st="${vm[$((vn-1))]:-${vm[${#vm[@]}-1]}}"
    else st="$(cat "$MOCK_STATE/vstate" 2>/dev/null)"; fi
    [[ -n "$st" ]] || { printf 'SOLEUR_CI_HEAD_VERDICT state=error pr=%s sha=x run=none reason=api-error\n' "$2"; exit 3; }
    printf 'SOLEUR_CI_HEAD_VERDICT state=%s pr=%s sha=x run=none reason=stub\n' "$st" "$2" ;;
  required)
    cat "$MOCK_STATE/rs-body" 2>/dev/null
    exit "$(cat "$MOCK_STATE/rs-rc" 2>/dev/null || echo 0)" ;;
  *) exit 64 ;;
esac
RVSTUB
cat > "$RROOT/scripts/required-set-report.sh" <<'RSSTUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_STATE/rs-calls"
# rs-body.N (optional) answers the Nth read; otherwise rs-body answers every read alike.
n="$(grep -c '' "$MOCK_STATE/rs-calls")"
if [[ -f "$MOCK_STATE/rs-body.$n" ]]; then cat "$MOCK_STATE/rs-body.$n"; else cat "$MOCK_STATE/rs-body" 2>/dev/null; fi
exit "$(cat "$MOCK_STATE/rs-rc" 2>/dev/null || echo 0)"
RSSTUB
chmod +x "$RROOT/scripts/ci-head-verdict.sh" "$RROOT/scripts/required-set-report.sh"
RREAL="$(mktemp -d)"
_TMP_OWNED+=("$RREAL")
assert_fixture_dir "$RREAL"
{ cp -R "$RROOT/." "$RREAL/" && cp "$REPO_ROOT/plugins/soleur/scripts/required-set-report.sh" "$RREAL/scripts/required-set-report.sh"; } \
  || { printf 'FATAL: could not build the RREAL root in %s\n' "$RREAL" >&2; exit 1; }
RGONE="$(mktemp -d)"
_TMP_OWNED+=("$RGONE")
assert_fixture_dir "$RGONE"
{ cp -R "$RROOT/." "$RGONE/" && rm -f "$RGONE/scripts/required-set-report.sh"; } \
  || { printf 'FATAL: could not build the RGONE root in %s\n' "$RGONE" >&2; exit 1; }
[[ ! -e "$RGONE/scripts/required-set-report.sh" && -x "$RREAL/scripts/required-set-report.sh" && -x "$RROOT/scripts/required-set-report.sh" ]] \
  || { fail "R roots are not what their names say (RGONE has a script, or RREAL/RROOT lacks one)"; exit 1; }
# RNOVERD: no ci-head-verdict.sh (VERDICT_OK=0 while the sync snapshot works). RFOREIGN: a plugin.json that does not name soleur.
RNOVERD="$(mktemp -d)"
_TMP_OWNED+=("$RNOVERD")
assert_fixture_dir "$RNOVERD"
{ cp -R "$RROOT/." "$RNOVERD/" && rm -f "$RNOVERD/scripts/ci-head-verdict.sh"; } \
  || { printf 'FATAL: could not build the RNOVERD root in %s\n' "$RNOVERD" >&2; exit 1; }
RFOREIGN="$(mktemp -d)"
_TMP_OWNED+=("$RFOREIGN")
assert_fixture_dir "$RFOREIGN"
{ cp -R "$RROOT/." "$RFOREIGN/" && printf '{"name":"not-the-plugin"}\n' > "$RFOREIGN/.claude-plugin/plugin.json"; } \
  || { printf 'FATAL: could not build the RFOREIGN root in %s\n' "$RFOREIGN" >&2; exit 1; }
[[ ! -e "$RNOVERD/scripts/ci-head-verdict.sh" ]] && ! grep -q '"name"[[:space:]]*:[[:space:]]*"soleur"' "$RFOREIGN/.claude-plugin/plugin.json" \
  || { fail "R roots are not what their names say (RNOVERD has a resolver, or RFOREIGN still names soleur)"; exit 1; }
SCEN_ROOT="$RROOT"

# rs_put <state-file> <text> — a knob line that writes <text> to $MOCK_STATE/<state-file>. No here-document on purpose: a heredoc opener inside
# a double-quoted string never terminates in scripts/guard-vacuity-floor.test.sh's line scan, which then blanks the rest of this file
# (the floor at its end included) and reports the suite as a floor that exits 0 when neutered.
rs_put() { local q; q="$(printf '%q' "$2")"; printf '%s\n' "printf '%s\\n' $q > \"\$MOCK_STATE/$1\""; }
# r_mocks <rs-body> <knob-or-shell-line>... — a BLOCKED poll whose gates all hold (armed, not queued, a full-decided verdict), the
# resolver/script stubs answering <rs-body>; later arguments override. Sets QF like q_mocks.
r_mocks() {
  local body="$1"; shift
  q_mocks MOCK_MSS=BLOCKED MOCK_ARMED=true MOCK_CHECKS=green MOCK_GQL_SEQ=not_queued \
    'echo full-decided > "$MOCK_STATE/vstate"' \
    "$(rs_put rs-body "$body")" "$@"
}
rsm() { printf 'SOLEUR_CI_REQUIRED_SET state=%s pr=4387 sha=abc123 required=test reason=%s absent=[] pending=[] failed=[]' "$1" "${2:-fixture}"; }
rs_body_n() { rs_put "rs-body.$1" "$2"; }   # a knob line giving read N its own body
RANR=()
r_both() { RANR+=("$1"); run_scenario_both "$@"; }
R_FORBID="$Q_FORBID"
R_HEAD='\[ship\.phase7\.required_set\] PR 4387 has been BLOCKED for 10 ticks with auto-merge armed, not queued and a full-decided verdict'

# R1 — nine gate-holding ticks (5-13) are not ten: no read, two verdict samples (ticks 5 and 10), the PR merges on tick 14.
r_mocks "$(rsm complete)" MOCK_MERGED_AT=14
X_V_CALLS=2 r_both "R1-nine-gate-ticks-make-no-read" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "required_set\]|REQUIRED-SET|SOLEUR_CI_REQUIRED_SET|$R_FORBID"
rm -f "$QF"

# R2 — the tenth gate-holding tick (14) reads once; `complete` and `error` print the marker and keep the poll going. The verdict is
# sampled on ticks 5, 10 and 15 only (three calls), not every tick.
for st in complete error; do
  r_mocks "$(rsm $st)" MOCK_MERGED_AT=16
  ONCE="$R_HEAD.*required-set read 1/3
^SOLEUR_CI_REQUIRED_SET state=$st pr=4387
\[ship\.phase7\.required_set\] state=$st — polling on \(2 required-set reads left\)" X_RS_CALLS=1 X_V_CALLS=3 r_both "R2-$st-marker-is-printed-and-the-poll-continues" "$QF" \
    "\[14/90\] $R_HEAD
MERGED CLEAN
\[scenario exit rc=0\]" \
    "exiting poll|Merge poll timed out|read 2/3|no marker|$R_FORBID"
  rm -f "$QF"
done
# … and under an errexit host shell (`set -e`): every added line survives it.
r_mocks "$(rsm complete)" MOCK_MERGED_AT=16
ONCE="$R_HEAD.*required-set read 1/3
^SOLEUR_CI_REQUIRED_SET state=complete pr=4387" X_RS_CALLS=1 SCENARIO_SET_E=1 r_both "R2e-read-under-errexit" "$QF" \
  "MERGED CLEAN
\[ship\.phase7\.required_set\] state=complete — polling on \(2 required-set reads left\)
\[scenario exit rc=0\]" \
  "exiting poll|Merge poll timed out|$R_FORBID"
rm -f "$QF"
# A marker that is not canonical (sha=-, required=-, a `]` and a TAB inside the JSON-ish lists) is still printed whole and parsed.
r_mocks "$(printf 'SOLEUR_CI_REQUIRED_SET state=pending pr=4387 sha=- required=- reason=x absent=["a]b"] pending=["c\td"] failed=[]')" MOCK_MERGED_AT=16
ONCE="^SOLEUR_CI_REQUIRED_SET state=pending pr=4387 sha=- required=- reason=x absent=\[\"a\]b\"\] pending=\[\"c.d\"\] failed=\[\]\$" X_RS_CALLS=1 r_both "R2n-noncanonical-marker-is-printed-and-parsed" "$QF" \
  "\[ship\.phase7\.required_set\] state=pending — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "exiting poll|no marker|$R_FORBID"
rm -f "$QF"
# R2b — the verdict sample is bounded: a logging `timeout` shim first in PATH records the argv it was handed (the --queue-state child
# also calls `timeout -k 2`, so only the verdict line is matched). The shim is a BASH script, never `#!/bin/sh`: the harness mocks git and gh
# with `export -f`, and dash (the /bin/sh on Debian and Ubuntu CI runners) drops exported functions from the environment it hands its
# children, so the real gh ran inside `timeout -k 2 10 bash -c ...`, the queue read failed and the row went red on CI only.
r_mocks "$(rsm complete)" MOCK_MERGED_AT=16 "$TO_SHIM"
X_FILE=timeout-calls X_FILE_RE='^-k 5 60 bash .*/scripts/ci-head-verdict\.sh verdict 4387$' X_RS_CALLS=1 r_both "R2b-the-verdict-sample-runs-under-timeout-k-5-60" "$QF" \
  "MERGED CLEAN
$R_HEAD" \
  "Merge poll timed out|$R_FORBID"
rm -f "$QF"

# R3 — `absent` and `failed` end the poll on the read's tick with the exit line; nothing else follows.
for st in absent failed; do
  r_mocks "$(rsm $st)" MOCK_MERGED_AT=60
  ONCE="$R_HEAD.*required-set read 1/3
^SOLEUR_CI_REQUIRED_SET state=$st pr=4387" X_RS_CALLS=1 r_both "R3-$st-ends-the-poll" "$QF" \
    "\[14/90\] \[ship\.phase7\.required_set\] state=$st — exiting poll\. The RECOVERY lines above are hints; this poll ran none\.
\[scenario exit rc=0\]" \
    "MERGED CLEAN|Merge poll timed out|polling on|read 2/3|$R_FORBID"
  rm -f "$QF"
done

# R4 — a gate that does not hold means no read: a control with every gate held (it must read, so a mistyped knob cannot make every
# variant pass), then (i) disarmed (the queue sample prints `not_queued OPEN disarmed`), (ii) queued, (iii) dequeued (the existing
# stop, on its own tick), (iv) a verdict that is not full-decided, (v) a verdict the resolver cannot answer, (vi) a queue read that
# fails. Variants (i), (ii), (iii) and (vi) also pin that the SAMPLE gate does not even ask the resolver (zero `verdict` calls).
for v in 0-control i-disarmed ii-queued iii-removed iv-pending-full v-unanswered vi-queue-read-fails; do
  vx=(MOCK_MERGED_AT=40); want_rs=0; want_v=""
  must="MERGED CLEAN
\[scenario exit rc=0\]"
  forbid="required_set\]|REQUIRED-SET|SOLEUR_CI_REQUIRED_SET|Merge poll timed out|$R_FORBID"
  case "$v" in
    0-control)           want_rs=3
                         must="MERGED CLEAN
$R_HEAD.*required-set read 1/3
$R_HEAD.*required-set read 3/3"
                         forbid="Merge poll timed out|read 4/3|$R_FORBID" ;;
    i-disarmed)          vx+=(MOCK_GQL_SEQ=dequeued); want_v=0 ;;
    ii-queued)           vx+=(MOCK_GQL_SEQ=queued); want_v=0 ;;
    iii-removed)         vx+=(MOCK_GQL_SEQ=removed); want_v=0
                         must="\[5/90\] \[ship\.phase7\.dequeued\] PR 4387 left the merge queue unmerged
\[scenario exit rc=0\]"
                         forbid="MERGED CLEAN|\[6/90\]|required_set\]|SOLEUR_CI_REQUIRED_SET|$R_FORBID" ;;
    iv-pending-full)     vx+=('echo pending-full > "$MOCK_STATE/vstate"') ;;
    v-unanswered)        vx+=('rm -f "$MOCK_STATE/vstate"') ;;
    vi-queue-read-fails) vx+=(MOCK_GQL_SEQ=fail); want_v=0 ;;
  esac
  r_mocks "$(rsm complete)" "${vx[@]}"
  X_RS_CALLS=$want_rs X_V_CALLS=$want_v r_both "R4-$v" "$QF" "$must" "$forbid"
  rm -f "$QF"
done

# R5 — at most 3 reads per poll, ten gate-holding ticks apart: 14, 24, 34, and never a fourth (the poll merges on tick 50). The third
# read prints the budget-spent line instead of `polling on`, and the verdict sample stops with the cap: ticks 5-30 are six samples
# (X_V_CALLS=6), the ticks 35, 40 and 45 samples that would feed nothing are not asked for.
r_mocks "$(rsm pending)" MOCK_MERGED_AT=50
ONCE="\[14/90\] $R_HEAD.*required-set read 1/3
\[24/90\] $R_HEAD.*required-set read 2/3
\[34/90\] $R_HEAD.*required-set read 3/3
\[34/90\] \[ship\.phase7\.required_set\] state=pending — read budget spent \(3/3\), no more reads: state this marker and the --queue-state output \(ready-run-wait\.md, Bound\) in your next status message; polling continues\.
\[24/90\] \[ship\.phase7\.required_set\] state=pending — polling on \(1 required-set reads left\)" X_RS_CALLS=3 X_V_CALLS=6 r_both "R5-three-reads-ten-ticks-apart-and-no-fourth" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "read 4/3|\[44/90\] \[ship\.phase7\.required_set\]|exiting poll|Merge poll timed out|polling on \(0 required-set|$R_FORBID"
rm -f "$QF"

# R6 — no marker is `error`: the script's own degraded line (exit 0, then exit 7) or a script that is missing or prints nothing. The
# stream says `state=error` (never a state name no document defines). The fence adds its `no marker: ... printed nothing` line ONLY when
# the script emitted no `REQUIRED-SET READ` line itself and no marker, so the first two (the script spoke) must NOT carry it, and the
# last two (missing script, silent script) carry it once, pointing at ready-run-wait.md by the plugin-root path.
R6_EXTRA='^REQUIRED-SET READ — no marker: the report script printed nothing \(state=error\); by-hand read: .*/skills/ship/references/ready-run-wait\.md$'
r_mocks 'REQUIRED-SET READ — no marker (stub degraded): treat as state=error' MOCK_MERGED_AT=16
ONCE="^REQUIRED-SET READ — no marker \(stub degraded\): treat as state=error" X_RS_CALLS=1 r_both "R6a-degraded-line-keeps-polling" "$QF" \
  "\[ship\.phase7\.required_set\] state=error — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "^SOLEUR_CI_REQUIRED_SET|exiting poll|printed nothing|state=none|$R_FORBID"
rm -f "$QF"
r_mocks 'REQUIRED-SET READ — no marker (stub degraded): treat as state=error' MOCK_MERGED_AT=16 'echo 7 > "$MOCK_STATE/rs-rc"'
ONCE="^REQUIRED-SET READ — no marker \(stub degraded\): treat as state=error" X_RS_CALLS=1 r_both "R6b-a-failing-script-keeps-polling" "$QF" \
  "\[ship\.phase7\.required_set\] state=error — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "^SOLEUR_CI_REQUIRED_SET|exiting poll|printed nothing|state=none|$R_FORBID"
rm -f "$QF"
r_mocks "$(rsm complete)" MOCK_MERGED_AT=16
SCEN_ROOT="$RGONE" ONCE="$R6_EXTRA" r_both "R6c-a-missing-script-keeps-polling" "$QF" \
  "\[ship\.phase7\.required_set\] state=error — polling on \(2 required-set reads left\)
MERGED CLEAN
\[scenario exit rc=0\]" \
  "no marker \(|REQUIRED-SET READ — running|^SOLEUR_CI_REQUIRED_SET|exiting poll|state=none|$R_FORBID"
rm -f "$QF"
# R6d — the script exists and prints NOTHING (empty body): the same one extra line, the same keep-polling.
r_mocks "" MOCK_MERGED_AT=16
ONCE="$R6_EXTRA" X_RS_CALLS=1 r_both "R6d-a-silent-script-keeps-polling" "$QF" \
  "\[ship\.phase7\.required_set\] state=error — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "^SOLEUR_CI_REQUIRED_SET|exiting poll|state=none|$R_FORBID"
rm -f "$QF"

# R8 — the per-read reset: read 1 answers `complete`, read 2 (the script now speaks only a degraded line). Read 2 must report
# state=error, not the stale `complete` of read 1, and must not add the `printed nothing` line (the script spoke).
r_mocks "$(rsm complete)" MOCK_MERGED_AT=26 "$(rs_body_n 2 'REQUIRED-SET READ — no marker (stub degraded): treat as state=error')"
ONCE="\[14/90\] \[ship\.phase7\.required_set\] state=complete — polling on \(2 required-set reads left\)
\[24/90\] \[ship\.phase7\.required_set\] state=error — polling on \(1 required-set reads left\)" X_RS_CALLS=2 r_both "R8-the-second-read-does-not-inherit-the-first-reads-state" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[24/90\] \[ship\.phase7\.required_set\] state=complete|printed nothing|exiting poll|$R_FORBID"
rm -f "$QF"
# … and the reverse: read 1 speaks (a degraded line, so no extra line), read 2 is silent (the extra line, once, on read 2 only: a stale
# "the script spoke" flag from read 1 would swallow it).
r_mocks 'REQUIRED-SET READ — no marker (stub degraded): treat as state=error' MOCK_MERGED_AT=26 "$(rs_body_n 2 '')"
ONCE="\[14/90\] \[ship\.phase7\.required_set\] state=error — polling on \(2 required-set reads left\)
\[24/90\] \[ship\.phase7\.required_set\] state=error — polling on \(1 required-set reads left\)
$R6_EXTRA" X_RS_CALLS=2 r_both "R8b-a-silent-second-read-is-not-masked-by-the-first" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "exiting poll|$R_FORBID"
rm -f "$QF"

# R9 — the marker anchors in the FENCE. (a) A RECOVERY line that contains a full absent marker mid-line, printed LAST after the real
# complete marker: the fence reads only a line that STARTS with the marker, so the poll keeps going. (b) A state outside the five (the
# script printed it) is not a break state: it keeps polling and is named as printed.
R9_DECOY='RECOVERY no cancelled run at this head ctx="x SOLEUR_CI_REQUIRED_SET state=absent pr=4387 sha=abc123 required=test reason=fixture absent=[] pending=[] failed=[] y"'
r_mocks "$(rsm complete)
$R9_DECOY" MOCK_MERGED_AT=16
ONCE="^SOLEUR_CI_REQUIRED_SET state=complete pr=4387
^RECOVERY no cancelled run at this head ctx=\"x SOLEUR_CI_REQUIRED_SET state=absent" X_RS_CALLS=1 r_both "R9a-a-marker-shaped-fragment-last-is-not-a-marker" "$QF" \
  "\[ship\.phase7\.required_set\] state=complete — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "exiting poll|required_set\] state=absent|$R_FORBID"
rm -f "$QF"
r_mocks "$(rsm bogus)" MOCK_MERGED_AT=16
X_RS_CALLS=1 r_both "R9b-an-unknown-state-keeps-polling" "$QF" \
  "\[ship\.phase7\.required_set\] state=bogus — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "exiting poll|$R_FORBID"
rm -f "$QF"

# R10 — error with reason=untrusted-ci prints the one-line handoff note on every read it appears; any other error reason does not.
r_mocks "$(rsm error untrusted-ci)" MOCK_MERGED_AT=16
ONCE="\[14/90\] \[ship\.phase7\.required_set\] state=error — polling on \(2 required-set reads left\)
\[14/90\] \[ship\.phase7\.required_set\] state=error reason=untrusted-ci: a PR that edits workflows has no agent --admin hatch; tell the operator in chat\.$" X_RS_CALLS=1 r_both "R10a-untrusted-ci-prints-the-handoff-note" "$QF" \
  "MERGED CLEAN" \
  "exiting poll|$R_FORBID"
rm -f "$QF"
r_mocks "$(rsm error api-error)" MOCK_MERGED_AT=16
X_RS_CALLS=1 r_both "R10b-other-error-reasons-print-no-note" "$QF" \
  "\[14/90\] \[ship\.phase7\.required_set\] state=error — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "untrusted-ci|admin hatch|exiting poll|$R_FORBID"
rm -f "$QF"
# a complete marker whose reason merely LOOKS like the token is not an error: no note
r_mocks "$(rsm complete untrusted-ci)" MOCK_MERGED_AT=16
X_RS_CALLS=1 r_both "R10c-the-note-needs-state-error" "$QF" \
  "MERGED CLEAN" \
  "admin hatch|exiting poll|$R_FORBID"
rm -f "$QF"

# R11 — mid-dwell transitions: the gates held on the first sample (tick 5) and stop holding on the second (tick 10), so the count that
# had reached 5 is thrown away and no read follows. (a) auto-merge disarmed, (b) the PR queued, (c) the verdict flips to pending-full.
# Each stays changed from then on (the last answer repeats). The first sample's verdict call is the only one the gates allow in (a)/(b).
for v in a-disarmed b-queued; do
  case "$v" in a-disarmed) seq=not_queued,dequeued ;; b-queued) seq=not_queued,queued ;; esac
  r_mocks "$(rsm complete)" MOCK_MERGED_AT=40 MOCK_GQL_SEQ=$seq
  X_RS_CALLS=0 X_V_CALLS=1 r_both "R11$v-mid-dwell" "$QF" \
    "MERGED CLEAN
\[scenario exit rc=0\]" \
    "required_set\]|REQUIRED-SET|SOLEUR_CI_REQUIRED_SET|Merge poll timed out|$R_FORBID"
  rm -f "$QF"
done
r_mocks "$(rsm complete)" MOCK_MERGED_AT=40 'echo full-decided,pending-full > "$MOCK_STATE/vseq"'
X_RS_CALLS=0 X_V_CALLS=7 r_both "R11c-verdict-flips-mid-dwell" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "required_set\]|REQUIRED-SET|SOLEUR_CI_REQUIRED_SET|Merge poll timed out|$R_FORBID"
rm -f "$QF"

# R12 — the dwell needs the resolver read: a root WITHOUT ci-head-verdict.sh (VERDICT_OK=0) while the sync snapshot is fine, BLOCKED,
# armed and not queued. No read, and the resolver is never even asked: the logging `timeout` shim sees no `verdict` line.
r_mocks "$(rsm complete)" MOCK_MERGED_AT=40 "$TO_SHIM"
SCEN_ROOT="$RNOVERD" X_RS_CALLS=0 X_NO_FILE=timeout-calls X_NO_RE='ci-head-verdict\.sh verdict' r_both "R12a-no-resolver-no-read-and-no-verdict-sample" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "required_set\]|REQUIRED-SET|SOLEUR_CI_REQUIRED_SET|Merge poll timed out|$R_FORBID"
rm -f "$QF"
# … and a root whose plugin.json does not name soleur (the ADR-179 identity check fails): no read either.
r_mocks "$(rsm complete)" MOCK_MERGED_AT=40 "$TO_SHIM"
SCEN_ROOT="$RFOREIGN" X_RS_CALLS=0 X_NO_FILE=timeout-calls X_NO_RE='ci-head-verdict\.sh verdict' r_both "R12b-identity-failed-root-no-read" "$QF" \
  "\[ship\.phase7\.precondition\].*does not name soleur
MERGED CLEAN
\[scenario exit rc=0\]" \
  "required_set\]|REQUIRED-SET|SOLEUR_CI_REQUIRED_SET|Merge poll timed out|$R_FORBID"
rm -f "$QF"

# R13 — BEHIND auto-sync disabled (not in a worktree): there is no sync snapshot, so the queue read comes back empty, the
# `not_queued OPEN armed` conjunct fails and the dwell never starts. The poll says so through the precondition line only; no read, no
# verdict call. (This pins that outcome, not the `-n "$SYNC_SNAP"` guard text: with the guard removed the unguarded call fails and
# gives the same empty read, so the guard itself is not observable here.)
Q_TAIL='git() { case "$1 ${2:-}" in "rev-parse --is-inside-work-tree") echo false ;; *) _git_base "$@" ;; esac; }'
r_mocks "$(rsm complete)" MOCK_MERGED_AT=40
X_RS_CALLS=0 X_NO_FILE=vcalls X_NO_RE='^verdict ' r_both "R13-sync-disabled-means-the-required-set-is-never-read" "$QF" \
  "\[ship\.phase7\.precondition\] not inside a worktree — BEHIND auto-sync disabled
MERGED CLEAN
\[scenario exit rc=0\]" \
  "required_set\]|REQUIRED-SET|SOLEUR_CI_REQUIRED_SET|Merge poll timed out|$R_FORBID"
rm -f "$QF"; Q_TAIL=""

# R14 — a host without `timeout`: the verdict sample is not wrapped (rs_to stays empty) and the dwell still reads at tick 14. `timeout`
# is shadowed by a function that fails and `command -v timeout` by one that says "absent": a fence that wraps unconditionally gets the
# failing function, an empty verdict and no read.
r_mocks "$(rsm complete)" MOCK_MERGED_AT=16 'timeout() { return 127; }' 'command() { if [[ "${1:-}" == -v && "${2:-}" == timeout ]]; then return 1; fi; builtin command "$@"; }'
ONCE="$R_HEAD.*required-set read 1/3" X_RS_CALLS=1 X_V_CALLS=3 r_both "R14-no-timeout-binary-the-dwell-still-reads" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "Merge poll timed out|$R_FORBID"
rm -f "$QF"

# F2 — a flap on a SAMPLE tick: tick 10 reads OPEN CLEAN, so that tick's sample is empty and the dwell restarts at the tick-15 sample
# (ticks 15-24): one read, at 24, not at 14 and not at 19 (the count must restart, not pause).
r_mocks "$(rsm pending)" MOCK_FLAP_AT=10 MOCK_MERGED_AT=26
ONCE="\[24/90\] $R_HEAD.*required-set read 1/3" X_RS_CALLS=1 r_both "F2-a-flap-on-a-sample-tick-restarts-the-dwell" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[(1[0-9]|2[0-3])/90\] \[ship\.phase7\.required_set\]|read 2/3|$R_FORBID"
rm -f "$QF"
# F3 — a flap on a NON-sample tick (17): the else arm zeroes the count while the samples from tick 15 persist, so the dwell restarts
# at tick 18 and the second read lands at 27 (`read 2/3`: the flap restarted the dwell, not the 3-read latch). A counter that does
# not reset would read at 24.
r_mocks "$(rsm pending)" MOCK_FLAP_AT=17 MOCK_MERGED_AT=32
ONCE="\[14/90\] $R_HEAD.*required-set read 1/3
\[27/90\] $R_HEAD.*required-set read 2/3" X_RS_CALLS=2 r_both "F3-a-flap-on-a-non-sample-tick-restarts-the-dwell-not-the-latch" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[24/90\] \[ship\.phase7\.required_set\]|read 3/3|$R_FORBID"
rm -f "$QF"

# R7 — the REAL required-set-report.sh behind the real fence (the resolver is still a stub, answering the REAL contract: hints first,
# marker last). The script's own lines (running, read-only note, the hint) reach the stream, the fence parses the marker the script
# printed, `absent` breaks, `complete` continues, and a non-canonical marker survives the script's sanitiser and ERE.
R7_ABSENT='RECOVERY no cancelled run at this head ctx="fixture"
SOLEUR_CI_REQUIRED_SET state=absent pr=4387 sha=abc123 required=test reason=fixture absent=["test"] pending=[] failed=[]'
r_mocks "$R7_ABSENT" MOCK_MERGED_AT=60
SCEN_ROOT="$RREAL" ONCE="^SOLEUR_CI_REQUIRED_SET state=absent pr=4387
^REQUIRED-SET READ — running" r_both "R7a-real-script-absent-ends-the-poll" "$QF" \
  "^RECOVERY no cancelled run at this head ctx=\"fixture\"
\[14/90\] \[ship\.phase7\.required_set\] state=absent — exiting poll
\[scenario exit rc=0\]" \
  "MERGED CLEAN|polling on|no marker|$R_FORBID"
rm -f "$QF"
r_mocks "$(rsm complete)" MOCK_MERGED_AT=16
SCEN_ROOT="$RREAL" ONCE="^SOLEUR_CI_REQUIRED_SET state=complete pr=4387
^REQUIRED-SET READ — running" r_both "R7b-real-script-complete-keeps-polling" "$QF" \
  "REQUIRED-SET READ — state=complete means the required set is green at this head, NOT that the PR is mergeable
\[14/90\] \[ship\.phase7\.required_set\] state=complete — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "exiting poll|no marker|$R_FORBID"
rm -f "$QF"
r_mocks "$(printf 'SOLEUR_CI_REQUIRED_SET state=pending pr=4387 sha=- required=- reason=x absent=["a]b"] pending=["c\td"] failed=[]')" MOCK_MERGED_AT=16
SCEN_ROOT="$RREAL" ONCE="^SOLEUR_CI_REQUIRED_SET state=pending pr=4387 sha=- required=- reason=x absent=\[\"a\]b\"\] pending=\[\"cd\"\] failed=\[\]\$" r_both "R7c-real-script-noncanonical-marker-survives" "$QF" \
  "\[14/90\] \[ship\.phase7\.required_set\] state=pending — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "exiting poll|no marker|$R_FORBID"
rm -f "$QF"

# R15 — RECOVERY text is printed and NEVER executed, at the FENCE: the real script prints grammar-valid lines whose untrusted fields (and a
# pointer's JSON array) carry command substitutions; a `touch` shim first in PATH logs any call and a sentinel file would appear.
# Control first: the shim logs a direct call, so an empty log means "not called", not "cannot log".
R15D="$(mktemp -d)"
_TMP_OWNED+=("$R15D")
assert_fixture_dir "$R15D"
mkdir -p "$R15D/shim"
printf '#!/bin/sh\nprintf "touch %%s\\n" "$*" >> "%s/log"\nexec "%s" "$@"\n' "$R15D" "$(command -v touch)" > "$R15D/shim/touch"
chmod +x "$R15D/shim/touch"
PATH="$R15D/shim:$PATH" touch "$R15D/control"
if [[ "$(grep -c '' "$R15D/log" 2>/dev/null)" == 1 && -e "$R15D/control" ]]; then pass "[R15] control: the touch shim logs a call"; else fail "[R15] control: the touch shim does not log"; fi
rm -f "$R15D/log" "$R15D/control"
R15_BODY="$(printf '%s\n' \
  "RECOVERY rerun run=1 basis=workflow ctx=\"\$(touch $R15D/S1)\" wf=\"\`touch $R15D/S2\`\": gh run rerun 1" \
  "RECOVERY rerun run=2 basis=candidate ctx=\"a;touch $R15D/S3\" wf=\"W\"" \
  "RECOVERY pointer failed=[\"\$(touch $R15D/S4)\"]: read the failing checks with gh pr checks 4387" \
  "$(rsm complete)")"
r_mocks "$R15_BODY" MOCK_MERGED_AT=16 "PATH=\"$R15D/shim:\$PATH\""
SCEN_ROOT="$RREAL" ONCE="^RECOVERY rerun run=1 basis=workflow ctx=\"\\\$\\(touch .*/S1\\)\"
^RECOVERY pointer failed=\\[\"\\\$\\(touch .*/S4\\)\"\\]: read the failing checks with gh pr checks 4387\$
^SOLEUR_CI_REQUIRED_SET state=complete pr=4387" r_both "R15-recovery-text-is-printed-and-never-executed" "$QF" \
  "\[14/90\] \[ship\.phase7\.required_set\] state=complete — polling on \(2 required-set reads left\)
MERGED CLEAN" \
  "exiting poll|outside the resolver grammar|$R_FORBID"
rm -f "$QF"
if [[ ! -e "$R15D/S1" && ! -e "$R15D/S2" && ! -e "$R15D/S3" && ! -e "$R15D/S4" && ! -s "$R15D/log" ]]; then pass "[R15] no sentinel was created and the touch shim was never called"; else fail "[R15] hint text was executed: sentinels=[$(ls "$R15D" | tr '\n' ' ')] log=[$(cat "$R15D/log" 2>/dev/null | tr '\n' '|')]"; fi

# The R/F row set is pinned exactly like the Q rows (the verdict floor counts verdicts, not which rows produced them).
WANTR="R1-nine-gate-ticks-make-no-read R2-complete-marker-is-printed-and-the-poll-continues R2-error-marker-is-printed-and-the-poll-continues R2e-read-under-errexit R2n-noncanonical-marker-is-printed-and-parsed R2b-the-verdict-sample-runs-under-timeout-k-5-60 R3-absent-ends-the-poll R3-failed-ends-the-poll R4-0-control R4-i-disarmed R4-ii-queued R4-iii-removed R4-iv-pending-full R4-v-unanswered R4-vi-queue-read-fails R5-three-reads-ten-ticks-apart-and-no-fourth R6a-degraded-line-keeps-polling R6b-a-failing-script-keeps-polling R6c-a-missing-script-keeps-polling R6d-a-silent-script-keeps-polling R8-the-second-read-does-not-inherit-the-first-reads-state R8b-a-silent-second-read-is-not-masked-by-the-first R9a-a-marker-shaped-fragment-last-is-not-a-marker R9b-an-unknown-state-keeps-polling R10a-untrusted-ci-prints-the-handoff-note R10b-other-error-reasons-print-no-note R10c-the-note-needs-state-error R11a-disarmed-mid-dwell R11b-queued-mid-dwell R11c-verdict-flips-mid-dwell R12a-no-resolver-no-read-and-no-verdict-sample R12b-identity-failed-root-no-read R13-sync-disabled-means-the-required-set-is-never-read R14-no-timeout-binary-the-dwell-still-reads F2-a-flap-on-a-sample-tick-restarts-the-dwell F3-a-flap-on-a-non-sample-tick-restarts-the-dwell-not-the-latch R7a-real-script-absent-ends-the-poll R7b-real-script-complete-keeps-polling R7c-real-script-noncanonical-marker-survives R15-recovery-text-is-printed-and-never-executed"
if [[ "${RANR[*]}" == "$WANTR" ]]; then
  pass "[R-rows] required-set row set is exactly: ${#RANR[@]} rows"
else
  fail "[R-rows] required-set row set drifted: got '${RANR[*]}'"
fi
# Q6j — #13597 (ii), a Q row run here because it needs RROOT: R2's gate-holding BLOCKED poll with one fetch-error tick (8) inside
# the 10-tick dwell. The error tick neither counts nor resets the dwell, so the read runs at tick 15 (one tick after the error-free
# tick 14), never later (a reset would move it to tick 18, after the merge on tick 16).
r_mocks "$(rsm complete)" MOCK_MERGED_AT=16 MOCK_PV_FAIL_AT=8
SCEN_ROOT="$RROOT" ONCE="$R_HEAD.*required-set read 1/3" X_RS_CALLS=1 X_V_CALLS=3 q_both "Q6j-fetch-error-does-not-reset-rs-dwell" "$QF" \
  "\[8/90\] PR 4387 fetch-error: gh: HTTP 502 from fixture \(pr view state\)
\[15/90\] $R_HEAD
MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[(1[0-46-9]|[0-9])/90\] \[ship\.phase7\.required_set\]|$R_FORBID"
rm -f "$QF"
# The Q row set is checked here, after Q6j.
WANTQ="Q1-queue-armed-pending-waits-no-sync Q1e-queue-wait-under-errexit Q1m-mixed-members-pending-required-holds-the-wait Q1n-queue-rule-without-required-checks-syncs-as-today Q2-no-queue-rule-syncs-as-today Q2e-no-queue-rule-under-errexit Q3-rules-api-error-never-syncs Q3b-rules-error-with-a-queued-pr-prints-no-queued-line Q4-queue-but-armed-is-false-syncs-as-today Q4-queue-but-armed-is-error-syncs-as-today Q6-settled-green-expires-and-syncs Q6-settled-none-expires-and-syncs Q6-settled-error-expires-and-syncs Q6e-expiry-under-errexit Q6b-expiry-latches-then-budget-exhausts Q6c-idle-count-is-consecutive Q6d-pending-then-settled-expires-six-idle-ticks-after-the-last-pending Q6g-idle-then-pending-then-idle-resets-the-count Q6h-armed-flap-restarts-the-idle-count Q6f-pending-advisory-check-does-not-hold-the-wait Q12-absent-required-check-while-a-shard-runs-holds-the-wait Q12b-absent-required-check-with-nothing-running-expires Q7-dirty-derived-behind-still-syncs Q8-dequeue-while-waiting-stops Q9-queued-pr-reported-once-and-never-expired Q9b-expiry-with-an-unreadable-queue-read-stops-and-never-pushes Q13-queued-heartbeat-every-15th-tick Q13b-queued-line-reprints-when-the-position-moves Q13c-leaving-the-queue-keeps-every-15th-tick Q13d-armed-behind-heartbeat-every-15th-tick Q13e-no-queue-rule-keeps-every-3rd-tick Q10-required-check-failure-exits Q11-queue-rule-with-sync-disabled-keeps-the-named-stop Q14-armed-then-disarmed-behind-exits-no-push Q14b-unreadable-confirm-exits-no-push Q14b-errexit Q14c-never-armed-syncs-as-today Q4d-queue-unarmed-dequeued-syncs Q14d-no-queue-armed-then-disarmed-syncs Q14f-confirm-reads-dequeued-no-push Q14g-expired-then-behind-syncs-after-one-queue-read Q14h-confirm-reads-merged-skips-tick Q14h-confirm-reads-closed-skips-tick Q14j-aseen0-seeds-latch Q14j-unset Q14i-latched-amr-err-is-a-neutral-tick Q14i-errexit Q14k-confirm-reads-queued-no-disarm Q6i-fetch-error-does-not-reset-queue-idle Q6j-fetch-error-does-not-reset-rs-dwell"
if [[ "${RANQ[*]}" == "$WANTQ" ]]; then
  pass "[Q-rows] merge-queue row set is exactly: ${#RANQ[@]} rows"
else
  fail "[Q-rows] merge-queue row set drifted: got '${RANQ[*]}'"
fi
SCEN_ROOT=""

# ── A rows — absent required context whose workflow failed at startup (#13415 retro, proposals 1 and 8) ─────────────────────────────
# PR #13415 was armed in merge-queue mode; its required `cla-check` never reported because every pull_request_target workflow failed
# at startup, and the queue wait read that as idle: it expired on tick 6 and synced, and the new head's CLA runs failed again. The
# fences now run scripts/required-absent-startup-failure.sh ONCE, at queue-wait expiry only (`af_probe && break`), and on a
# `state=hit` line bound to this PR print `[ship.phase7.required_absent_startup_failure]` and exit the poll with no sync. Every other
# answer (none, error, a line for another PR, no script) is today's expiry and sync. The rows run on RROOT / RNOVERD, whose probe slot
# af_root switches between the logging STUB (MOCK_AF_STATE / MOCK_AF_PR), the REAL probe (with one argv-logging line added after its
# shebang, so X_AF_CALLS counts it too; QGH answers its reads from MOCK_AF_RUNS / MOCK_AF_PRESENT) and no probe at all.
# MOCK_AF_RUNS: startup (cla.yml pull_request_target startup_failure + ci.yml success) | none (ci.yml success) | startup_inprogress
# (startup + an e2e.yml run in_progress) | error (the startup page, then the read fails) | unrelated (dev-ledger-reconcile.yml
# startup_failure + ci.yml success) | ci_startup (ci.yml pull_request startup_failure).
AF_REAL="$REPO_ROOT/plugins/soleur/scripts/required-absent-startup-failure.sh"
af_root() {   # af_root <root> <stub|real|gone>
  local f="$1/scripts/required-absent-startup-failure.sh"
  assert_fixture_dir "$f"
  case "$2" in
    stub) cp "$AF_STUB_FILE" "$f" ;;
    real) { head -n 1 "$AF_REAL"; printf '%s\n' '[[ -n "${MOCK_STATE:-}" ]] && printf "%s\n" "$*" >> "$MOCK_STATE/af-calls"'; tail -n +2 "$AF_REAL"; } > "$f" ;;
    gone) rm -f "$f" ;;
  esac
}
RANA=()
a_both() { RANA+=("$1"); run_scenario_both "$@"; }
A_MARK='\[ship\.phase7\.required_absent_startup_failure\]'
A_HIT="\[6/90\] $A_MARK PR 4387: ctx=cla-check wf=\.github/workflows/cla\.yml — required context\(s\) absent on the head"
A_NOSYNC="queue_wait_expired|BEHIND detected|auto-sync|Merge made by|MOCK: git merge|\[7/90\]|Merge poll timed out|$Q_FORBID"
# The probe's own lines (#13467 review): a liveness line before every call, and on every non-hit one line carrying the probe's
# state/reason, or no-answer when nothing usable answered (timeout, no marker for this PR, or AF_OK=0).
A_INFO='\[6/90\] \[ship\.phase7\.startup_failure_probe\] PR 4387: '
A_LIVE="${A_INFO}reading whether an absent required context failed at startup, before the fallback sync \(up to ~65s; this poll is alive, do not stop or re-arm it\)"
A_NOTSTOP=' — no startup_failure stop; the queue-wait expiry runs as usual$'
A_REFIRE="Exiting poll: the poll's blind sync is skipped; follow the startup_failure bullet \(its step 1 is a sanctioned re-fire\)\. Recovery: "

# A1 — the #13415 shape behind the REAL probe: queue rule, armed, BEHIND, required {test, cla-check}, `test` green, cla-check absent,
# cla.yml ended startup_failure on pull_request_target, nothing running. Tick 6 (the expiry tick) prints the marker, the poll exits,
# no expiry line, no sync, no push, no tick 7. The probe was handed the fence's own required set (G4).
af_root "$RROOT" real
q_mocks MOCK_RULES=queue_cla MOCK_ARMED=true MOCK_CHECKS=green MOCK_AF_RUNS=startup
SCEN_ROOT="$RROOT" ONCE="$A_MARK" X_AF_CALLS=1 X_FILE=af-calls X_FILE_RE='^4387 test cla-check$' a_both "A1-cla-absent-startup-failure-stops-the-expiry-sync" "$QF" \
  "$A_HIT
$A_LIVE
$A_REFIRE
Recovery: .*/skills/ship/references/ready-run-wait\.md \(the startup_failure bullet\)
\[scenario exit rc=0\]" \
  "$A_NOSYNC"
# A9 — the same under an errexit host shell.
SCEN_ROOT="$RROOT" ONCE="$A_MARK" SCENARIO_SET_E=1 X_AF_CALLS=1 a_both "A9-the-stop-under-errexit" "$QF" \
  "$A_HIT
\[scenario exit rc=0\]" \
  "$A_NOSYNC"
rm -f "$QF"

# A1u — the untrusted-ci case (proposal 8, case 2): the stop depends on neither the verdict script nor the trust verdict. RNOVERD has
# NO ci-head-verdict.sh (VERDICT_OK=0: only removal makes a VERDICT_OK-gated dispatch skip) and its required-set stub answers
# state=error reason=untrusted-ci; the probe stub answers hit. A1u' — the same with the verdict script present (RROOT).
af_root "$RROOT" stub; af_root "$RNOVERD" stub
q_mocks MOCK_RULES=queue_cla MOCK_ARMED=true MOCK_CHECKS=green MOCK_AF_STATE=hit "$(rs_put rs-body "$(rsm error untrusted-ci)")"
SCEN_ROOT="$RNOVERD" ONCE="$A_MARK" X_AF_CALLS=1 a_both "A1u-untrusted-ci-without-the-verdict-script-still-stops" "$QF" \
  "$A_HIT
\[scenario exit rc=0\]" \
  "$A_NOSYNC"
SCEN_ROOT="$RROOT" ONCE="$A_MARK" X_AF_CALLS=1 a_both "A1u2-untrusted-ci-with-the-verdict-script-still-stops" "$QF" \
  "$A_HIT
\[scenario exit rc=0\]" \
  "$A_NOSYNC"
rm -f "$QF"

# A2 / A3 / A3e / A4 — the REAL probe answers none (no startup_failure), error (the runs read fails after printing a hit-shaped
# page) or none (a run still in flight): today's expiry and sync on tick 6, no marker.
af_root "$RROOT" real
for v in none error startup_inprogress; do
  case "$v" in
    none)  an="A2-no-startup-failure-syncs-as-today"; ar="state=none pr=4387 sha=[0-9a-f]+ reason=no-startup-failure" ;;
    error) an="A3-a-failed-probe-read-syncs-as-today"; ar="state=error pr=4387 sha=[0-9a-f]+ reason=runs" ;;
    *)     an="A4-a-run-in-flight-syncs-as-today"; ar="state=none pr=4387 sha=[0-9a-f]+ reason=run-in-flight" ;;
  esac
  q_mocks MOCK_RULES=queue_cla MOCK_ARMED=true MOCK_CHECKS=green MOCK_AF_RUNS=$v
  SCEN_ROOT="$RROOT" ONCE='queue_wait_expired\]' X_AF_CALLS=1 a_both "$an" "$QF" \
    "\[6/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
$A_LIVE
$A_INFO$ar$A_NOTSTOP
\[6/90\] $Q_SYNCED" \
    "$A_MARK|$Q_FORBID"
  if [[ "$v" == error ]]; then
    SCEN_ROOT="$RROOT" ONCE='queue_wait_expired\]' SCENARIO_SET_E=1 X_AF_CALLS=1 a_both "A3e-a-failed-probe-read-under-errexit" "$QF" \
      "\[6/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
\[6/90\] $Q_SYNCED" \
      "$A_MARK|$Q_FORBID"
  fi
  rm -f "$QF"
done

# A5 — no probe in the root (AF_OK=0): today's expiry and sync, and the readability gate held (no `No such file`, no script path).
af_root "$RROOT" gone
q_mocks MOCK_RULES=queue_cla MOCK_ARMED=true MOCK_CHECKS=green MOCK_AF_STATE=hit
SCEN_ROOT="$RROOT" ONCE='queue_wait_expired\]' a_both "A5-no-probe-script-syncs-as-today" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
${A_INFO}no-answer \(no usable probe in this plugin root\)$A_NOTSTOP
\[6/90\] $Q_SYNCED" \
  "$A_MARK|required-absent-startup-failure\.sh|No such file|this poll is alive|$Q_FORBID"
rm -f "$QF"
# A5f — a root whose plugin.json does not name soleur, carrying a probe that would answer hit: never called, never a stop; today's
# named behind_no_sync stop on the first BEHIND tick. Pinned end to end only: the same identity check disables the sync snapshot,
# so QUEUE_RULE stays 0 and the expiry is unreachable on such a root (AF_OK's own identity clause is shadowed by that gate; a
# mutant removing only that clause is not observable from any row).
af_root "$RFOREIGN" stub
q_mocks MOCK_RULES=queue_cla MOCK_ARMED=true MOCK_CHECKS=green MOCK_AF_STATE=hit
SCEN_ROOT="$RFOREIGN" a_both "A5f-an-identity-failed-root-never-probes" "$QF" \
  "\[ship\.phase7\.precondition\].*does not name soleur
\[1/90\] \[ship\.phase7\.behind_no_sync\] PR 4387 is BEHIND" \
  "$A_MARK|startup_failure_probe|queue_wait|$Q_FORBID"
rm -f "$QF"

# A6 — one dispatch site (CTO G1): OPEN BLOCKED, armed and not queued for 12 ticks, then MERGED, with a probe that would answer hit:
# it is never called off the expiry path.
af_root "$RROOT" stub
q_mocks MOCK_MSS=BLOCKED MOCK_RULES=queue_cla MOCK_ARMED=true MOCK_CHECKS=green MOCK_GQL_SEQ=not_queued MOCK_MERGED_AT=13 MOCK_AF_STATE=hit
SCEN_ROOT="$RROOT" a_both "A6-a-blocked-armed-poll-never-probes" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "$A_MARK|queue_wait|auto-sync|$Q_FORBID"
rm -f "$QF"

# A8 — the marker is matched anchored and bound to THIS PR with its trailing space: a hit line for pr=43877 does not stop the poll.
q_mocks MOCK_RULES=queue_cla MOCK_ARMED=true MOCK_CHECKS=green MOCK_AF_STATE=hit MOCK_AF_PR=43877
SCEN_ROOT="$RROOT" ONCE='queue_wait_expired\]' X_AF_CALLS=1 a_both "A8-a-hit-for-a-prefix-extended-pr-does-not-stop" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\] PR 4387
${A_INFO}no-answer \(timeout or no marker line\)$A_NOTSTOP
\[6/90\] $Q_SYNCED" \
  "$A_MARK|$Q_FORBID"
rm -f "$QF"

# A10 — the accepted false-stop class, pinned as a decision (CTO F2): cla-check absent and an UNRELATED, non-required
# pull_request_target workflow ended startup_failure → the marker prints (no pairing is provable; a false stop costs a human look).
af_root "$RROOT" real
q_mocks MOCK_RULES=queue_cla MOCK_ARMED=true MOCK_CHECKS=green MOCK_AF_RUNS=unrelated
SCEN_ROOT="$RROOT" ONCE="$A_MARK" X_AF_CALLS=1 a_both "A10-an-unrelated-startup-failure-still-stops" "$QF" \
  "\[6/90\] $A_MARK PR 4387: ctx=cla-check wf=\.github/workflows/dev-ledger-reconcile\.yml —
\[scenario exit rc=0\]" \
  "$A_NOSYNC"
rm -f "$QF"

# A11 — not CLA-shaped (Guard 1 H2): a multi-word required context absent and ci.yml ended startup_failure on pull_request → the
# marker names the context whole; the fence handed the multi-word name through as ONE argument.
q_mocks MOCK_RULES=queue_multi MOCK_ARMED=true MOCK_CHECKS=green MOCK_AF_RUNS=ci_startup
SCEN_ROOT="$RROOT" ONCE="$A_MARK" X_AF_CALLS=1 X_FILE=af-calls X_FILE_RE='^4387 test skill-security-scan PR gate$' a_both "A11-a-multi-word-context-and-ci-yml-stop" "$QF" \
  "\[6/90\] $A_MARK PR 4387: ctx=skill-security-scan PR gate wf=\.github/workflows/ci\.yml —
\[scenario exit rc=0\]" \
  "$A_NOSYNC"
rm -f "$QF"
af_root "$RROOT" stub
WANTA="A1-cla-absent-startup-failure-stops-the-expiry-sync A9-the-stop-under-errexit A1u-untrusted-ci-without-the-verdict-script-still-stops A1u2-untrusted-ci-with-the-verdict-script-still-stops A2-no-startup-failure-syncs-as-today A3-a-failed-probe-read-syncs-as-today A3e-a-failed-probe-read-under-errexit A4-a-run-in-flight-syncs-as-today A5-no-probe-script-syncs-as-today A5f-an-identity-failed-root-never-probes A6-a-blocked-armed-poll-never-probes A8-a-hit-for-a-prefix-extended-pr-does-not-stop A10-an-unrelated-startup-failure-still-stops A11-a-multi-word-context-and-ci-yml-stop"
if [[ "${RANA[*]}" == "$WANTA" ]]; then
  pass "[A-rows] absent-required startup_failure row set is exactly: ${#RANA[@]} rows"
else
  fail "[A-rows] absent-required startup_failure row set drifted: got '${RANA[*]}'"
fi
SCEN_ROOT=""

# ── H rows — gh prints a hint on STDERR for `gh pr view` of an open PR (#12697/#12963) ────────────────────────────────────────────────────
# gh 2.106.0 (measured 2026-11-25) prints an 8-line `hint: … gh event listen …` block on stderr, rc 0, before stdout, for
# `gh pr view` of an OPEN PR, `gh run view` of an in-progress PR run, and `gh api repos/O/R/pulls/<N>` (every sub-path). A state
# read that captures with `2>&1` returns `hint: …\n…\nOPEN BEHIND`, so every OPEN arm (the BEHIND auto-sync, the
# --queue-state/dequeue read, the #11544 required-set read) is dead and the poll heartbeats to its timeout.
# H_WRAP layers over QGH (as Q_TAIL): it prints the fixture hint on stderr BEFORE delegating for every `pr view` / `run view` call,
# the sync child's snapshot read included (gh and its delegates are exported), and never for `pr checks` or `api`. Real gh also
# hints on `gh api …/pulls/<N>`; the wrapper does not model it because no read on this path parses that endpoint's output from a
# merged stream (ci-head-verdict.sh's `gh api -i …/pulls/$PR` already sends stderr to its own file).
# MOCK_PV_FAIL=502|hint|esc makes the fence's own state read (`--json state,mergeStateStatus --jq`, not the child's
# `state,mergeStateStatus,autoMergeRequest,…` snapshot) exit MOCK_PV_RC (default 1) with the hint plus `gh: HTTP 502`, with
# the hint alone, or with the hint plus a line carrying ESC/BEL/CR. A `-after-push` suffix fails only the reads made after the
# sync's push (the post-sync re-read), so the per-tick read on tick 1 still answers OPEN BEHIND; `-after-push-once` fails only
# the first of those reads.
# MOCK_PV_FAIL_TICKS=1,2,… fails the same read (with `gh: HTTP 502` unless MOCK_PV_FAIL names another text) on those ticks only.
# The post-sync re-read never prints a MERGED/CLOSED value (it only breaks), so rows that pin it read X_FINAL_S's `FINAL-S:` line.
H_WRAP='H_HINT_FILE="${H_HINT_FILE:?}"
eval "$(declare -f gh | sed "1s/^gh/_h_gh/")"
export -f _h_gh
gh() {
  case "$1 $2" in
    "pr view"|"run view")
      cat "$H_HINT_FILE" >&2
      if [[ "$*" == *"state,mergeStateStatus --jq"* ]] && { [[ -n "${MOCK_PV_FAIL_TICKS:-}" && ",$MOCK_PV_FAIL_TICKS," == *",${i:-x},"* ]] \
         || { [[ -n "${MOCK_PV_FAIL:-}" ]] && { [[ "$MOCK_PV_FAIL" != *-after-push* ]] || { [[ -e "$MOCK_STATE/pushed" ]] \
           && { [[ "$MOCK_PV_FAIL" != *-once ]] || { [[ ! -e "$MOCK_STATE/pv-once" ]] && : > "$MOCK_STATE/pv-once"; }; }; }; }; }; }; then
        case "${MOCK_PV_FAIL:-502}" in
          502*) echo "gh: HTTP 502" >&2 ;;
          esc*) printf "gh: \033[31mboom\007\r\n" >&2 ;;
        esac
        return "${MOCK_PV_RC:-1}"
      fi ;;
  esac
  _h_gh "$@"
}'
RANH=()
h_both() { RANH+=("$1"); run_scenario_both "$@"; }

# Stub order: the wrapper's hint must come FIRST under a merged stream (a stub that printed it after stdout would leave
# `$s == OPEN*` true on the broken `2>&1` read and test nothing), stdout alone must be the state, and `pr checks` / the rules
# `api` read print no hint at all (as measured; real gh does hint on `api …/pulls/<N>`, which this path does not merge-read).
HSO_STATE="$(mktemp -d)"
_TMP_OWNED+=("$HSO_STATE")
assert_fixture_dir "$HSO_STATE"
HSO_OUT="$(
  MOCK_STATE="$HSO_STATE"
  set -a
  eval "$SYNC_MOCKS"; eval "$GQL_GH"; eval "$QGH"; eval "$H_WRAP"
  set +a
  printf 'merged-first=%s\n' "$(gh pr view 4387 --json state,mergeStateStatus --jq '"\(.state) \(.mergeStateStatus)"' 2>&1 | head -1 | cut -c1-6)"
  printf 'stdout-only=%s\n' "$(gh pr view 4387 --json state,mergeStateStatus --jq '"\(.state) \(.mergeStateStatus)"' 2>/dev/null)"
  printf 'run-view-first=%s\n' "$(gh run view 1 --json status,conclusion 2>&1 >/dev/null | head -1 | cut -c1-6)"
  printf 'checks-stderr=[%s]\n' "$(gh pr checks 4387 --json name,bucket --jq '.[] | .name' 2>&1 >/dev/null)"
  printf 'api-stderr=[%s]\n' "$(gh api 'repos/{owner}/{repo}/rules/branches/main' --jq length 2>&1 >/dev/null)"
)"
HSO_WANT=$'merged-first=hint: \nstdout-only=OPEN BEHIND\nrun-view-first=hint: \nchecks-stderr=[]\napi-stderr=[]'
if [[ "$HSO_OUT" == "$HSO_WANT" ]]; then
  pass "[H-stub-order] hint first on a merged stream, stdout alone is the state, run view hints, pr checks / api do not"
else
  fail "[H-stub-order] hint wrapper is not shaped like gh 2.106.0: got [$(tr '\n' '|' <<<"$HSO_OUT")]"
fi
rm -rf "$HSO_STATE"

# Per-block read shape (AC1/AC2), counted inside each EXTRACTED fence, not file-wide: both state reads (per tick and post-sync)
# send stderr to the per-poll file, no read on the `--jq` continuation line merges it, and exactly one EXIT trap exists and owns
# both temp files. The redirect sits on the continuation line, so a `gh pr view`-line grep would pass on the broken text.
H_TRAP="trap 'rm -f \"\$SYNC_SNAP\" \${GH_ERR:+\"\$GH_ERR\"}' EXIT"
for pair in "ship:$BLOCK_FILE" "merge-pr:$MIRROR_FILE"; do
  lbl="${pair%%:*}"; f="${pair#*:}"
  n_redir="$(grep -cF '2>"${GH_ERR:-/dev/null}"' "$f" || true)"
  n_merged="$(grep -cF "mergeStateStatus)\"' 2>&1)" "$f" || true)"
  if [[ "$n_redir" -eq 2 && "$n_merged" -eq 0 ]]; then
    pass "[H-$lbl] the state read and the rules read send stderr to \${GH_ERR:-/dev/null} and no state read merges it (2 / 0)"
  else
    fail "[H-$lbl] state reads: $n_redir with 2>\"\${GH_ERR:-/dev/null}\" (want 2), $n_merged merging stderr with 2>&1 (want 0)"
  fi
  # The count above sees the good redirect, not the absence of a second one: `2>"${GH_ERR:-/dev/null}" 2>& 1` keeps it and
  # merges anyway. So each state-read capture, joined across its backslash continuation and cut at its `|| s="fetch-error`,
  # must carry no `>&`, `|&` or `&>` at all.
  reads="$(sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}' "$f" | grep -F 's=$(nt gh pr view "$PR" --json state,mergeStateStatus' | sed 's/|| s="fetch-error.*//' || true)"
  n_reads="$(grep -c 'gh pr view' <<<"$reads" || true)"
  bad_reads="$(grep -E '>&|\|&|&>' <<<"$reads" || true)"
  if [[ "$n_reads" -eq 1 && -z "$bad_reads" ]]; then
    pass "[H-$lbl] the joined state-read capture merges no stderr in any spelling (>&, |&, &>)"
  else
    fail "[H-$lbl] joined state-read captures: $n_reads (want 1), merging: [$(tr '\n' '|' <<<"$bad_reads" | cut -c1-200)]"
  fi
  # Census (Guard 3): every `gh pr view` / `gh api` read in the block, joined across continuations, equals the reviewed set below
  # (the non-state reads plus the ONE state read inside st_read), so a second state read in any spelling or via `gh api` is red;
  # st_read is defined once and called on exactly two lines (the per-tick read and the post-sync re-read), both owning one counter.
  want_census="gh api 'repos/{owner}/{repo}/rules/branches/main?per_page=100'|gh pr view \"\$PR\" --json autoMergeRequest|"
  [[ "$lbl" == ship ]] && want_census+="gh pr view \"\$PR\" --json headRefName|"
  want_census+="gh pr view \"\$PR\" --json state,mergeStateStatus|"
  # Joined across continuations and whitespace-squeezed, so `gh \` + an indented next line or `gh  pr` is still seen. Full-line
  # comments and the text of an `echo "…"` with no `$(` or backtick are dropped first: prose naming a gh command is not a read.
  joined="$(sed -E -e '/^[[:space:]]*#/d' -e '/\$\(|`/!s/echo "[^"]*"/echo ""/' "$f" | sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}' | tr -s ' \t' ' ')"
  census="$(grep -E 'gh (pr view|api)' <<<"$joined" | grep -oE 'gh (pr view|api) [^ ]+( --json [A-Za-z,]+)?' | LC_ALL=C sort | tr '\n' '|' || true)"
  # Every `gh <verb>` in the block, counted: a new read via `gh pr list`, `gh pr status` or a third `gh pr checks` changes it.
  verbs="$(grep -oE '(^|[^A-Za-z0-9_./-])gh (api|[a-z]+ [a-z-]+)' <<<"$joined" | sed -E 's/^[^g]//' | LC_ALL=C sort | uniq -c | tr -s ' ' | tr '\n' '|' || true)"
  want_verbs=" 1 gh api| 2 gh pr checks| 1 gh pr merge| 2 gh pr view|"
  [[ "$lbl" == ship ]] && want_verbs=" 1 gh api| 2 gh pr checks| 1 gh pr merge| 3 gh pr view|"   # + the headRefName read
  n_curl="$(grep -cE '(^|[^A-Za-z0-9_-])curl ' <<<"$joined" || true)"
  n_def="$(grep -cE '^[[:space:]]*st_read\(\) \{' "$f" || true)"
  n_call="$(grep -cE '(^|[;{[:space:]])st_read(;|[[:space:]]*$)' "$f" || true)"
  if [[ "$census" == "$want_census" && "$verbs" == "$want_verbs" && "$n_curl" -eq 0 && "$n_def" -eq 1 && "$n_call" -eq 2 ]]; then
    pass "[H-$lbl] gh read census is the reviewed set (every gh verb counted, no curl), st_read defined once and called on 2 lines"
  else
    fail "[H-$lbl] gh read census [$census] (want [$want_census]), verbs [$verbs] (want [$want_verbs]), curl $n_curl (want 0), st_read definitions $n_def (want 1), call lines $n_call (want 2)"
  fi
  traps="$(grep -E '(^|[^A-Za-z_])trap .*EXIT' "$f" || true)"
  if [[ "$(grep -c '' <<<"$traps")" -eq 1 && "$(sed -E 's/^[[:space:]]+//' <<<"$traps")" == "$H_TRAP" ]]; then
    pass "[H-$lbl] exactly one EXIT trap, and it is: $H_TRAP"
  else
    fail "[H-$lbl] EXIT trap lines (want exactly one, reading $H_TRAP): [$(tr '\n' '|' <<<"$traps")]"
  fi
done

# H1 / H1f — OPEN BLOCKED, armed, not queued, a full-decided verdict, with the hint on stderr: the required-set read is reached on
# tick 14 (RROOT's chosen-body stub, exactly one call) and its absent / failed marker ends the poll. Today the read never runs.
SCEN_ROOT="$RROOT"; Q_TAIL="$H_WRAP"
for st in absent failed; do
  hn=H1; [[ "$st" == failed ]] && hn=H1f
  r_mocks "$(rsm $st)" MOCK_MERGED_AT=60
  X_STATE_SHAPE=1 X_RS_CALLS=1 h_both "$hn-hint-on-stderr-required-set-$st-ends-the-poll" "$QF" \
    "\[14/90\] \[ship\.phase7\.required_set\] state=$st — exiting poll
^SOLEUR_CI_REQUIRED_SET state=$st pr=4387
\[scenario exit rc=0\]" \
    "MERGED CLEAN|Merge poll timed out|polling on|$R_FORBID"
  rm -f "$QF"
done
SCEN_ROOT=""

# H2 — OPEN BEHIND, no queue rule, hint on stderr: the auto-sync runs and pushes on tick 1, and the post-sync re-read ends the poll.
q_mocks MOCK_RULES=noqueue
X_STATE_SHAPE=1 h_both "H2-hint-on-stderr-behind-auto-syncs" "$QF" \
  "\[1/90\] PR 4387 OPEN BEHIND\$
\[1/90\] BEHIND detected — auto-sync attempt 1/6
\[1/90\] auto-sync 1(/6)? pushed
\[scenario exit rc=0\]" \
  "\[2/90\]|queue_wait|Merge poll timed out|$Q_FORBID"
rm -f "$QF"

# H3 — Q8's shape with the hint on stderr: the every-5th-OPEN-tick queue read (queued at tick 5, removed at tick 10) stops the poll.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=pending MOCK_GQL_SEQ=queued,removed
X_STATE_SHAPE=1 X_QA_CALLS=1 h_both "H3-hint-on-stderr-dequeue-is-seen" "$QF" \
  "\[10/90\] \[ship\.phase7\.dequeued\] PR 4387 left the merge queue unmerged
\[scenario exit rc=0\]" \
  "\[11/90\]|auto-sync|Merge made by|$Q_FORBID"
rm -f "$QF"

# H4a — ONE failed state read (tick 1) is informational: the fetch-error line prints and the poll goes on (Guard 3).
q_mocks MOCK_RULES=noqueue MOCK_PV_FAIL_TICKS=1 MOCK_MSS=CLEAN MOCK_MERGED_AT=4
ONCE='fetch-error: gh: HTTP 502' X_STATE_SHAPE=1 h_both "H4a-one-fetch-error-does-not-end-the-poll" "$QF" \
  "^00:00:00 \[1/90\] PR 4387 fetch-error: gh: HTTP 502\$
^00:00:00 \[2/90\] PR 4387 OPEN CLEAN\$
\[4/90\] PR 4387 MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[5/90\]|fetch-error: hint|$Q_FORBID"
rm -f "$QF"
# H4 / H4b — the state read exits 1 on every tick: each failure prints its own line and the THIRD consecutive one ends the poll.
# Its error text is the first stderr line that is neither the hint nor its indented tail; with only the hint it is rc=1. The
# order is measured: `gh pr view <open PR> --jq 'error("boom")'` exits 1 and prints the hint BEFORE `error: boom`. The
# `gh: HTTP 502` text is synthetic. assert_log greps each pattern on its own, so "the last line" is the forbidden `[4/90]`.
H_THREE='\[1/90\] PR 4387 fetch-error
\[2/90\] PR 4387 fetch-error
\[3/90\] PR 4387 fetch-error'
q_mocks MOCK_RULES=noqueue MOCK_PV_FAIL=502
ONCE="$H_THREE" X_STATE_SHAPE=1 h_both "H4-fetch-error-names-the-gh-error-not-the-hint" "$QF" \
  "^00:00:00 \[1/90\] PR 4387 fetch-error: gh: HTTP 502\$
^00:00:00 \[3/90\] PR 4387 fetch-error: gh: HTTP 502 \(3 in a row: poll stops\)\$
\[scenario exit rc=0\]" \
  "\[4/90\]|fetch-error: hint|BEHIND detected|$Q_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=noqueue MOCK_PV_FAIL=hint
ONCE="$H_THREE" X_STATE_SHAPE=1 h_both "H4b-fetch-error-with-only-the-hint-is-rc" "$QF" \
  "^00:00:00 \[1/90\] PR 4387 fetch-error: rc=1\$
^00:00:00 \[3/90\] PR 4387 fetch-error: rc=1 \(3 in a row: poll stops\)\$
\[scenario exit rc=0\]" \
  "\[4/90\]|fetch-error: hint|BEHIND detected|$Q_FORBID"
rm -f "$QF"
# H4d — the same hint-only failure with rc 4: the line names gh's own rc, so a `gh_err_line 1` (a literal for `$?`) is red here.
q_mocks MOCK_RULES=noqueue MOCK_PV_FAIL=hint MOCK_PV_RC=4
ONCE="$H_THREE" X_STATE_SHAPE=1 h_both "H4d-fetch-error-names-the-real-rc" "$QF" \
  "^00:00:00 \[1/90\] PR 4387 fetch-error: rc=4\$
^00:00:00 \[3/90\] PR 4387 fetch-error: rc=4 \(3 in a row: poll stops\)\$
\[scenario exit rc=0\]" \
  "\[4/90\]|fetch-error: hint|fetch-error: rc=1|BEHIND detected|$Q_FORBID"
rm -f "$QF"
# H4e — the error line carries ESC, BEL and CR: they are dropped before the filter (`tr -cd '[:print:]\t\n'`), so the Monitor line
# is printable ASCII only, the same rule as parsePrPollRead.
q_mocks MOCK_RULES=noqueue MOCK_PV_FAIL=esc
ONCE="$H_THREE" X_STATE_SHAPE=1 h_both "H4e-fetch-error-drops-control-characters" "$QF" \
  "^00:00:00 \[1/90\] PR 4387 fetch-error: gh: \[31mboom\$
^00:00:00 \[3/90\] PR 4387 fetch-error: gh: \[31mboom \(3 in a row: poll stops\)\$
\[scenario exit rc=0\]" \
  "\[4/90\]|fetch-error: hint|BEHIND detected|$(printf '\033')|$Q_FORBID"
rm -f "$QF"
# H4c — OPEN BEHIND on tick 1, the sync pushes, and the POST-SYNC re-read fails with the hint plus a real error, as does every
# later read: the re-read prints its own fetch-error line and counts toward the SAME counter, so ticks 2 and 3 end the poll (a
# separate post-sync counter would reach [4/90]; a post-sync break on the first failure would never reach [2/90]). FINAL-S pins
# the value the poll stopped on, never the empty stdout capture (`fetch-error: $s` would print `fetch-error: `).
q_mocks MOCK_RULES=noqueue MOCK_PV_FAIL=502-after-push
ONCE="$H_THREE" X_STATE_SHAPE=1 X_FINAL_S=1 h_both "H4c-post-sync-fetch-error-names-the-gh-error" "$QF" \
  "\[1/90\] PR 4387 OPEN BEHIND\$
\[1/90\] auto-sync 1(/6)? pushed
^00:00:00 \[1/90\] PR 4387 fetch-error: gh: HTTP 502\$
^00:00:00 \[3/90\] PR 4387 fetch-error: gh: HTTP 502 \(3 in a row: poll stops\)\$
^FINAL-S: fetch-error: gh: HTTP 502 \(3 in a row: poll stops\)\$
\[scenario exit rc=0\]" \
  "\[4/90\]|fetch-error: hint|FINAL-S: fetch-error: \$|$Q_FORBID"
rm -f "$QF"
# H4f — failures on ticks 1, 2, 4 and 5: a good read (3) resets the count, so no run reaches 3 and the poll reaches MERGED.
q_mocks MOCK_RULES=noqueue MOCK_PV_FAIL_TICKS=1,2,4,5 MOCK_MSS=CLEAN MOCK_MERGED_AT=7
X_STATE_SHAPE=1 h_both "H4f-a-good-read-resets-the-fetch-error-count" "$QF" \
  "^00:00:00 \[2/90\] PR 4387 fetch-error: gh: HTTP 502\$
^00:00:00 \[5/90\] PR 4387 fetch-error: gh: HTTP 502\$
\[7/90\] PR 4387 MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[8/90\]|fetch-error: hint|$Q_FORBID"
rm -f "$QF"

# H4g — the post-sync re-read fails ONCE and tick 2 reads the pre-sync state again: that line prints, because the failure set
# `prev` (a fence that left `prev` at the pre-sync OPEN BEHIND would skip [2/90] until the heartbeat).
q_mocks MOCK_RULES=noqueue MOCK_PV_FAIL=502-after-push-once MOCK_NO_MERGE_ON_PUSH=1 MOCK_MERGED_AT=3
X_STATE_SHAPE=1 h_both "H4g-a-post-sync-fetch-error-keeps-prev-current" "$QF" \
  "^00:00:00 \[1/90\] PR 4387 fetch-error: gh: HTTP 502\$
^00:00:00 \[2/90\] PR 4387 OPEN BEHIND\$
\[3/90\] PR 4387 MERGED CLEAN
\[scenario exit rc=0\]" \
  "\[4/90\]|fetch-error: hint|$Q_FORBID"
rm -f "$QF"

# H6 — only the GH_ERR allocation fails (no hint: see below). The mktemp mock counts every call in $MOCK_STATE/mktemp-n (command substitution runs in a
# subshell, so the count is a file) and fails exactly the call made from the fence's `GH_ERR="$(mktemp` line, identified by its
# call site (BASH_SOURCE/BASH_LINENO), so SYNC_SNAP's allocation and the sync child's own still succeed and the BEHIND sync stays
# enabled. Failing every call would disable sync and hide the case; failing "the Nth call" would depend on the fence's order. The
# rm shim logs its argv: `/dev/null` must never reach rm, and the trap's rm names SYNC_SNAP alone (no empty operand). A fence
# with no GH_ERR allocation fails the row (nothing was failed).
H6_TAIL='mktemp() {
  local n src ln txt
  n=$(( $(cat "$MOCK_STATE/mktemp-n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$MOCK_STATE/mktemp-n"
  src="${BASH_SOURCE[1]:-}"; ln="${BASH_LINENO[0]:-0}"; txt=""
  [[ -f "$src" ]] && txt="$(sed -n "${ln}p" "$src")"
  printf "%s\t%s\n" "$n" "$txt" >> "$MOCK_STATE/mktemp-calls"
  if [[ "$txt" =~ ^[[:space:]]*GH_ERR=\"\$\(mktemp ]]; then printf "%s\t%s\n" "$n" "$txt" >> "$MOCK_STATE/mktemp-failed"; return 1; fi
  command mktemp "$@"
}
rm() { { printf "%q " "$@"; echo; } >> "$MOCK_STATE/rm-calls"; command rm "$@"; }'
h6_post() {  # <label> <block>
  local label="$1" block="$2" last
  if [[ -c /dev/null ]]; then pass "[$label] /dev/null is still a character device"; else fail "[$label] /dev/null is no longer a character device"; fi
  # No N/A arm: a fence that lost its GH_ERR allocation is a regression, and a vacuous pass would hide it.
  if [[ "$(grep -c '' "$MOCK_STATE/mktemp-failed" 2>/dev/null)" == 1 ]] && grep -qF 'GH_ERR="$(mktemp' "$MOCK_STATE/mktemp-failed"; then
    pass "[$label] exactly the GH_ERR allocation failed"
  else
    fail "[$label] the injected failure did not hit the GH_ERR allocation exactly once: [$(tr '\n' '|' < "$MOCK_STATE/mktemp-failed" 2>/dev/null)]"
  fi
  if grep -qF 'SYNC_SNAP="$(mktemp)"' "$MOCK_STATE/mktemp-calls" 2>/dev/null; then
    pass "[$label] SYNC_SNAP was still allocated"
  else
    fail "[$label] no SYNC_SNAP allocation reached mktemp: [$(cut -f2- "$MOCK_STATE/mktemp-calls" 2>/dev/null | cut -c1-60 | tr '\n' '|')]"
  fi
  last="$(tail -1 "$MOCK_STATE/rm-calls" 2>/dev/null)"
  if [[ "$last" =~ ^-f\ [^\ ]+/tmp/tmp\.[^\ ]+\ $ ]]; then
    pass "[$label] the EXIT trap removed SYNC_SNAP alone (no empty or /dev/null operand)"
  else
    fail "[$label] the last rm call is not the trap removing SYNC_SNAP alone: [$last]"
  fi
}
# No hint wrapper here: H6 is about the allocation fallback alone (the H rows above already pin the hint).
Q_TAIL="$H6_TAIL"
q_mocks MOCK_RULES=noqueue
X_STATE_SHAPE=1 X_POST=h6_post X_NO_FILE=rm-calls X_NO_RE='/dev/null' h_both "H6-gh-err-mktemp-fails-sync-stays-on" "$QF" \
  "\[1/90\] PR 4387 OPEN BEHIND\$
\[1/90\] auto-sync 1(/6)? pushed
\[scenario exit rc=0\]" \
  "precondition|fetch-error|Merge poll timed out|$Q_FORBID"
rm -f "$QF"
Q_TAIL=""

WANTH="H1-hint-on-stderr-required-set-absent-ends-the-poll H1f-hint-on-stderr-required-set-failed-ends-the-poll H2-hint-on-stderr-behind-auto-syncs H3-hint-on-stderr-dequeue-is-seen H4a-one-fetch-error-does-not-end-the-poll H4-fetch-error-names-the-gh-error-not-the-hint H4b-fetch-error-with-only-the-hint-is-rc H4d-fetch-error-names-the-real-rc H4e-fetch-error-drops-control-characters H4c-post-sync-fetch-error-names-the-gh-error H4f-a-good-read-resets-the-fetch-error-count H4g-a-post-sync-fetch-error-keeps-prev-current H6-gh-err-mktemp-fails-sync-stays-on"
if [[ "${RANH[*]}" == "$WANTH" ]]; then
  pass "[H-rows] stderr-hint row set is exactly: ${#RANH[@]} rows"
else
  fail "[H-rows] stderr-hint row set drifted: got '${RANH[*]}'"
fi

# Run polls (ship Step 3 release-run poll, schedule's run poll): the same stdout-only read, executed. Each is extracted from its
# SKILL.md (the `prev=""; i=0; e="$(mktemp` line through its `done`), its run id substituted, and sourced with a `gh` that prints
# the hint plus a 300-character error line (or the hint alone) and fails. The fetch-error must carry the error cut to 200
# characters (`m="${m:0:200}"`, which monitor-hygiene.md promises), and `rc=<gh's rc>` when stderr is hint-only.
RP_DIR="$(mktemp -d)"
_TMP_OWNED+=("$RP_DIR")
assert_fixture_dir "$RP_DIR"
RP_LONG="gh: $(printf 'E%.0s' {1..296})"
for pair in "ship:$SKILL" "schedule:$REPO_ROOT/plugins/soleur/skills/schedule/SKILL.md"; do
  lbl="${pair%%:*}"; src="${pair#*:}"
  awk '/prev=""; i=0; e="\$\(mktemp 2>\/dev\/null\)"/ {on=1} on {print} on && /^[[:space:]]*done[[:space:]]*$/ {exit}' "$src" \
    | sed -e 's/<id>/1/g' > "$RP_DIR/$lbl.sh"
  if [[ "$(grep -c '' "$RP_DIR/$lbl.sh")" -ge 8 ]] && grep -q 'gh run view' "$RP_DIR/$lbl.sh" && bash -n "$RP_DIR/$lbl.sh" 2>/dev/null; then
    pass "[RP-$lbl] run poll extracted ($(grep -c '' "$RP_DIR/$lbl.sh") lines) and parses"
  else
    fail "[RP-$lbl] could not extract a parseable run poll from $src"; continue
  fi
  for mode in long hint; do
    out="$(
      cd "$RP_DIR" || exit 97
      export TMPDIR="$RP_DIR"
      RUN_ID=1; RP_MODE="$mode"
      sleep() { return 0; }
      date() { echo "00:00:00"; }
      gh() { cat "$H_HINT_FILE" >&2; [[ "$RP_MODE" == long ]] && printf '%s\n' "$RP_LONG" >&2; return 4; }
      # shellcheck disable=SC1090
      source "$RP_DIR/$lbl.sh"
    )"
    if [[ "$mode" == long ]]; then
      want="fetch-error: ${RP_LONG:0:200}"
    else
      want="fetch-error: rc=4"
    fi
    if [[ "$(grep -c 'fetch-error' <<<"$out")" -eq 1 && "$out" == *" $want" ]]; then
      pass "[RP-$lbl-$mode] the run poll stops on: ${want:0:40}… (${#want} chars)"
    else
      fail "[RP-$lbl-$mode] want one line ending '$want' (${#want} chars), got: [$(tr '\n' '|' <<<"$out" | cut -c1-300)]"
    fi
  done
done

# ── M rows — the rules read, limited reads, a queued tick, the queue-ahead check and feeder checks (#13693) ─────────────────────────
# U: the one read of main's rules has three answers. "Not answered" never leads to a sync, and ten misses in a row end the poll.
# W: every network read has a limit, and a killed read is a failed read, never an answer.
# N: a tick whose queue read says `queued` is a wait. The rows forbid the texts that today's fence printed on the way to the same end.
# QA: the queue-ahead check runs once, at the first queued reading, and never stops the poll.
# FD: a red check that a required check needs is named as a feeder. For any other name the line says only that it is not on the list.
RANM=()
m_both() { RANM+=("$1"); run_scenario_both "$@"; }
SCEN_ROOT=""; Q_TAIL=""
M_MISS="main's rules not answered yet"
M_STOP='\[ship\.phase7\.rules_unread\]'
M_SYNC='BEHIND detected|auto-sync|kind=(queued|noop|pushed)|sync_noop|Merge made by|MOCK: git merge'
M_QTEXT="$M_SYNC|queue_wait\]|sync_failed"

# MROOT: the default root plus a conflict resolver that logs the tick of each call and reports success. MGONE: no queue-ahead script.
MROOT="$(mktemp -d)"
_TMP_OWNED+=("$MROOT")
assert_fixture_dir "$MROOT"
cp -R "$PLUGIN_COPY/." "$MROOT/" || { printf 'FATAL: could not copy the plugin copy into %s\n' "$MROOT" >&2; exit 1; }
cat > "$MROOT/scripts/resolve-regenerable-conflicts.sh" <<'MSTUB'
#!/usr/bin/env bash
echo "${i:-unset}" >> "$MOCK_STATE/resolver-calls"
MSTUB
MGONE="$(mktemp -d)"
_TMP_OWNED+=("$MGONE")
assert_fixture_dir "$MGONE"
{ cp -R "$PLUGIN_COPY/." "$MGONE/" && rm -f "$MGONE/scripts/queue-ahead-conflicts.sh"; } \
  || { printf 'FATAL: could not build the MGONE root in %s\n' "$MGONE" >&2; exit 1; }
# m_both_short: m_both on copies of both fences whose limits are 2 s, so a mock that really hangs is really killed.
m_both_short() {
  local bs bm
  bs="$(mktemp)"
  _TMP_OWNED+=("$bs")
  bm="$(mktemp)"
  _TMP_OWNED+=("$bm")
  sed -E 's/lim (60|120) /lim 2 /g' "$BLOCK_FILE" > "$bs"; sed -E 's/lim (60|120) /lim 2 /g' "$MIRROR_FILE" > "$bm"
  if cmp -s "$bs" "$BLOCK_FILE" || cmp -s "$bm" "$MIRROR_FILE"; then fail "[$1] shortening the limits changed nothing in a fence"; fi
  RANM+=("$1")
  run_scenario "$1:ship" "$2" "$3" "${4:-}" "$bs"
  run_scenario "$1:merge-pr" "$2" "$3" "${4:-}" "$bm"
  rm -f "$bs" "$bm"
}

# U1 — one miss, then a queue: no sync on either tick, the miss is said once, and the mode line follows on the tick that answered.
q_mocks MOCK_RULES=queue MOCK_RULES_FAIL_UNTIL=1 MOCK_ARMED=true MOCK_CHECKS=pending MOCK_MERGED_AT=4
ONCE="$M_MISS
queue mode on; rulesets: 1 required checks" X_RULES_CALLS=2 X_POST=q_no_push m_both "U1-one-miss-then-a-queue" "$QF" \
  "merge poll: PR 4387, start
queue mode on; rulesets: 1 required checks, 1 merge_queue
\[2/90\] \[ship\.phase7\.queue_wait\]
MERGED CLEAN
\[scenario exit rc=0\]" \
  "$M_SYNC|rules_unread|$Q_FORBID"
rm -f "$QF"

# U3 — never answered, not BEHIND, one failed state read (tick 4) in between: that tick neither counts nor resets, so the tenth miss
# falls on tick 11.
q_mocks MOCK_RULES=error MOCK_ARMED=true MOCK_CHECKS=pending MOCK_MSS=CLEAN MOCK_PV_FAIL_AT=4 MOCK_MERGED_AT=14
ONCE="$M_MISS
$M_STOP" X_RULES_CALLS=10 m_both "U3-ten-misses-stop-the-poll" "$QF" \
  "\[11/90\] $M_STOP PR 4387 OPEN CLEAN: .*; queue: not_queued OPEN .*required checks were not watched.*Do not sync, update-branch or merge by hand
\[scenario exit rc=0\]" \
  "MERGED|queue mode|\[12/90\]|$Q_FORBID"
rm -f "$QF"

# U4 — never answered, BEHIND, never seen armed: no sync on any tick, and the same stop.
q_mocks MOCK_RULES=error MOCK_ARMED=false MOCK_CHECKS=pending MOCK_MERGED_AT=14
ONCE="$M_STOP" X_POST=q_no_push SCENARIO_SET_E=1 m_both "U4-unread-rules-hold-the-sync" "$QF" \
  "\[10/90\] $M_STOP PR 4387 OPEN BEHIND
\[scenario exit rc=0\]" \
  "$M_SYNC|MERGED|$Q_FORBID"
rm -f "$QF"

# U5 / U5r — DIRTY while unread: neither the derived sync (clean merge-tree) nor the regeneration runs before the answer (tick 4).
q_mocks MOCK_RULES=noqueue MOCK_RULES_FAIL_UNTIL=3 MOCK_CHECKS=pending MOCK_MSS=DIRTY
m_both "U5-unread-rules-hold-a-derived-behind" "$QF" \
  "\[4/90\] BEHIND detected .* auto-sync attempt 1/6
\[4/90\] $Q_SYNCED" \
  "\[[1-3]/90\] (BEHIND detected|auto-sync|\[ship\.phase7\.dirty\])|$Q_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=noqueue MOCK_RULES_FAIL_UNTIL=3 MOCK_CHECKS=pending MOCK_MSS=DIRTY MOCK_MT_RC=1
SCEN_ROOT="$MROOT" X_FILE=resolver-calls X_FILE_RE='^4$' X_NO_FILE=resolver-calls X_NO_RE='^[1-3]$' m_both "U5r-unread-rules-hold-the-regeneration" "$QF" \
  "\[4/90\] \[ship\.phase7\.dirty\] regen resolved
\[4/90\] $Q_SYNCED" \
  "\[[1-3]/90\] (BEHIND detected|auto-sync|\[ship\.phase7\.dirty\])|$Q_FORBID"
rm -f "$QF"

# U7 — rc 0 without a number on the first line is not an answer.
q_mocks MOCK_RULES=nonnum MOCK_ARMED=true MOCK_CHECKS=pending MOCK_MERGED_AT=4
ONCE="$M_MISS" X_POST=q_no_push m_both "U7-a-non-numeric-answer-is-no-answer" "$QF" \
  "MERGED CLEAN" \
  "$M_SYNC|queue mode|$Q_FORBID"
rm -f "$QF"

# U8 — GitHub's plan limit means that the repository has no rules: today's sync on tick 1.
q_mocks MOCK_RULES=plan403 MOCK_ARMED=true MOCK_CHECKS=pending
ONCE='queue mode off; rulesets: 0 required checks' X_RULES_CALLS=1 m_both "U8-the-plan-limit-means-no-rules" "$QF" \
  "queue mode off; rulesets: 0 required checks, 0 merge_queue
\[1/90\] BEHIND detected .* auto-sync attempt 1/6
$Q_SYNCED" \
  "$M_MISS|$Q_FORBID"
rm -f "$QF"

# U9 — any other 403 is not an answer, and its JSON body never becomes a list of required names (a red check would then be scanned).
q_mocks MOCK_RULES=rate403 MOCK_ARMED=true MOCK_CHECKS=lint_fail MOCK_MERGED_AT=4
ONCE="$M_MISS" X_POST=q_no_push X_FILE=rules-body X_FILE_RE='API rate limit exceeded.*"status":"403"' m_both "U9-a-rate-limit-is-no-answer" "$QF" \
  "MERGED CLEAN" \
  "$M_SYNC|shard_red|queue mode|$Q_FORBID"
rm -f "$QF"

# U11 — no usable sync script: the named stop stays immediate although the rules are unread.
Q_TAIL='git() {
  case "$1 ${2:-}" in
    "rev-parse --is-inside-work-tree") echo false ;;
    *) _git_base "$@" ;;
  esac
}'
q_mocks MOCK_RULES=error MOCK_ARMED=true MOCK_CHECKS=pending
Q_TAIL=""
m_both "U11-no-sync-script-stops-at-once" "$QF" \
  "\[1/90\] \[ship\.phase7\.behind_no_sync\] PR 4387 is BEHIND" \
  "BEHIND detected|rules_unread|\[2/90\]|$Q_FORBID"
rm -f "$QF"

# U12 — the tenth miss falls on a tick that reads a dequeue: the dequeue is the news.
q_mocks MOCK_RULES=error MOCK_ARMED=true MOCK_CHECKS=pending MOCK_MSS=CLEAN MOCK_GQL_FROM=10:removed MOCK_MERGED_AT=14
ONCE="$M_MISS" m_both "U12-a-dequeue-on-the-tenth-miss-wins" "$QF" \
  "\[10/90\] \[ship\.phase7\.dequeued\]
\[scenario exit rc=0\]" \
  "rules_unread|MERGED|$Q_FORBID"
rm -f "$QF"

# U13 — queued at tick 5 while the rules are unread, answered at tick 6: the queue-ahead check still runs, once.
q_mocks MOCK_RULES=queue MOCK_RULES_FAIL_UNTIL=5 MOCK_ARMED=false MOCK_CHECKS=pending MOCK_GQL_SEQ=queued MOCK_MERGED_AT=8
ONCE='\[ship\.phase7\.queued\]' X_QA_CALLS=1 X_POST=q_no_push m_both "U13-an-unread-queued-reading-does-not-spend-the-check" "$QF" \
  "\[6/90\] \[ship\.phase7\.queued\]
queue-ahead: state=clean pr=4387
MERGED CLEAN" \
  "$M_SYNC|$Q_FORBID"
rm -f "$QF"

# W1 — the state read really hangs on ticks 1 to 3: each is killed and counted, and the third ends the poll.
q_mocks MOCK_RULES=noqueue MOCK_MSS=CLEAN MOCK_PV_HANG_UNTIL=3 MOCK_MERGED_AT=4
m_both_short "W1-a-hanging-state-read-is-a-failed-read" "$QF" \
  "\[1/90\] PR 4387 fetch-error: rc=124
\[2/90\] PR 4387 fetch-error: rc=124
\[3/90\] PR 4387 fetch-error: rc=124 \(3 in a row: poll stops\)
\[scenario exit rc=0\]" \
  "MERGED|OPEN|$Q_FORBID"
rm -f "$QF"

# W3 — the queue wait's read of the checks is killed on seven ticks (124, 137, …): none of them is idle.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_WAIT_RC=124,137 MOCK_MERGED_AT=9
X_POST=q_no_push m_both "W3-a-killed-check-read-is-not-idle" "$QF" \
  "\[1/90\] \[ship\.phase7\.queue_wait\]
MERGED CLEAN" \
  "queue_wait_expired|$M_SYNC|$Q_FORBID"
rm -f "$QF"

# W5 — the auto-merge read is killed on tick 1 and the PR was never seen armed: no sync on that tick.
q_mocks MOCK_RULES=queue MOCK_ARMED=false MOCK_ARMED_KILL_AT=1 MOCK_CHECKS=pending MOCK_MERGED_AT=2
X_POST=q_no_push m_both "W5-a-killed-armed-read-skips-the-tick" "$QF" \
  "MERGED CLEAN
\[scenario exit rc=0\]" \
  "$M_SYNC|disarmed\]|$Q_FORBID"
rm -f "$QF"

# W5b — rc 0 with neither true nor false counts as a failed read: a PR seen armed skips the tick, and is not called disarmed.
q_mocks MOCK_RULES=queue MOCK_ARMED=blank MOCK_CHECKS=pending MOCK_GQL_SEQ=dequeued MOCK_MERGED_AT=3
RANM+=("W5b-a-blank-armed-read-is-a-failed-read")
W5B_S="$(mktemp)"; _TMP_OWNED+=("$W5B_S")
W5B_M="$(mktemp)"; _TMP_OWNED+=("$W5B_M")
sed 's/<armed-by-this-run>/1/g' "$BLOCK_FILE" > "$W5B_S"; sed 's/<armed-by-this-run>/1/g' "$MIRROR_FILE" > "$W5B_M"
for pair in "ship:$W5B_S" "merge-pr:$W5B_M"; do
  X_POST=q_no_push run_scenario "W5b-a-blank-armed-read-is-a-failed-read:${pair%%:*}" "$QF" \
    "MERGED CLEAN
\[scenario exit rc=0\]" \
    "$M_SYNC|disarmed\]|$Q_FORBID" "${pair#*:}"
done
rm -f "$QF" "$W5B_S" "$W5B_M"

# W7 — `gh pr checks` exits 8 while checks are pending and 1 when one failed. Only 124 and 137 mean killed: these ticks are idle.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_WAIT_RC=8 MOCK_MERGED_AT=9
X_AF_CALLS=1 m_both "W7-exit-8-is-an-answer" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\]
\[6/90\] $Q_SYNCED" \
  "$Q_FORBID"
rm -f "$QF"

# W8 — the fetch of the DIRTY block is killed: its own line, a retry on the next tick, no sync.
q_mocks MOCK_RULES=noqueue MOCK_CHECKS=pending MOCK_MSS=DIRTY MOCK_FETCH_RC=124 MOCK_MERGED_AT=3
X_POST=q_no_push m_both "W8-a-killed-fetch-retries" "$QF" \
  "\[1/90\] \[ship\.phase7\.sync_failed\] kind=fetch rc=124
\[2/90\] \[ship\.phase7\.sync_failed\] kind=fetch rc=124
MERGED CLEAN" \
  "BEHIND detected|auto-sync|\[ship\.phase7\.dirty\]|$Q_FORBID"
rm -f "$QF"

# N1 — queued and BEHIND on every tick, with auto-merge read as null (GitHub clears it on enqueue): one queued line and MERGED.
N1_KNOBS=(MOCK_RULES=queue MOCK_ARMED=false MOCK_CHECKS=pending MOCK_GQL_SEQ=queued)
q_mocks "${N1_KNOBS[@]}" MOCK_MERGED_AT=12
ONCE='\[ship\.phase7\.queued\]' X_QA_CALLS=1 X_POST=q_no_push SCENARIO_SET_E=1 m_both "N1-a-queued-behind-pr-waits" "$QF" \
  "\[1/90\] \[ship\.phase7\.queued\] PR 4387 is in the merge queue
MERGED CLEAN
\[scenario exit rc=0\]" \
  "$M_QTEXT|disarmed\]|$Q_FORBID"
rm -f "$QF"

# N2 / N3 — N1, then out of the queue at tick 7: with a removal event, and with none (the marker that the waits left).
q_mocks "${N1_KNOBS[@]}" MOCK_GQL_FROM=7:removed MOCK_MERGED_AT=12
ONCE='\[ship\.phase7\.dequeued\]' X_QA_CALLS=1 X_POST=q_no_push m_both "N2-a-removal-ends-the-wait" "$QF" \
  "\[7/90\] \[ship\.phase7\.dequeued\] .*removal=checks_timed_out
\[scenario exit rc=0\]" \
  "$M_QTEXT|MERGED CLEAN|$Q_FORBID"
rm -f "$QF"
q_mocks "${N1_KNOBS[@]}" MOCK_GQL_FROM=7:not_queued MOCK_MERGED_AT=12
ONCE='\[ship\.phase7\.dequeued\]' X_QA_CALLS=1 X_POST=q_no_push m_both "N3-a-removal-without-an-event-is-seen-through-the-marker" "$QF" \
  "\[7/90\] \[ship\.phase7\.dequeued\] .*removal=none
\[scenario exit rc=0\]" \
  "$M_QTEXT|MERGED CLEAN|$Q_FORBID"
rm -f "$QF"

# N4 — never seen armed, and the first queue read says dequeued: the named stop, not a sync that is refused.
q_mocks MOCK_RULES=queue MOCK_ARMED=false MOCK_CHECKS=pending MOCK_GQL_SEQ=removed MOCK_MERGED_AT=4
X_POST=q_no_push m_both "N4-a-dequeue-stops-a-poll-that-never-saw-it-armed" "$QF" \
  "\[1/90\] \[ship\.phase7\.dequeued\]
\[scenario exit rc=0\]" \
  "$M_QTEXT|MERGED|$Q_FORBID"
rm -f "$QF"

# N5 / N12 — after the wait expired (tick 6) the PR becomes queued, or its queue read says dequeued.
N5_KNOBS=(MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_NO_MERGE_ON_PUSH=1 MOCK_ARMED_FALSE_FROM=7)
# N5's queue read fails on tick 9, and its armed read is killed on tick 10: the PR was seen queued, so both are waits too.
q_mocks "${N5_KNOBS[@]}" MOCK_GQL_FROM=7:queued MOCK_GQL_FAIL_AT=9 MOCK_ARMED_KILL_AT=10 MOCK_MERGED_AT=12
ONCE='auto-sync attempt' X_AF_CALLS=1 X_QA_CALLS=1 m_both "N5-queued-after-the-expiry-is-a-wait" "$QF" \
  "\[6/90\] \[ship\.phase7\.queue_wait_expired\]
\[7/90\] \[ship\.phase7\.queued\]
MERGED CLEAN" \
  "\[([7-9]|1[0-2])/90\] (BEHIND detected|auto-sync)|kind=queued|sync_noop|$Q_FORBID"
rm -f "$QF"
q_mocks "${N5_KNOBS[@]}" MOCK_GQL_FROM=7:removed MOCK_MERGED_AT=12
ONCE='auto-sync attempt' X_AF_CALLS=1 m_both "N12-dequeued-after-the-expiry-stops" "$QF" \
  "\[7/90\] \[ship\.phase7\.dequeued\]
\[scenario exit rc=0\]" \
  "\[7/90\] (BEHIND detected|auto-sync)|sync_failed|MERGED|$Q_FORBID"
rm -f "$QF"

# N7 / N10 — queued, and GitHub says DIRTY although the local merge-tree is clean: a wait. N10: it then leaves without an event.
N7_KNOBS=(MOCK_RULES=queue MOCK_ARMED=false MOCK_CHECKS=pending MOCK_GQL_SEQ=queued MOCK_MSS=DIRTY)
# N7's queue read fails on tick 3: the PR was seen queued, so no sync is derived from DIRTY.
q_mocks "${N7_KNOBS[@]}" MOCK_GQL_FAIL_AT=3 MOCK_MERGED_AT=8
ONCE='\[ship\.phase7\.queued\]' X_QA_CALLS=1 X_POST=q_no_push SCENARIO_SET_E=1 m_both "N7-a-queued-dirty-pr-with-a-clean-merge-tree-waits" "$QF" \
  "\[1/90\] \[ship\.phase7\.queued\]
MERGED CLEAN
\[scenario exit rc=0\]" \
  "$M_QTEXT|\[ship\.phase7\.dirty\]|$Q_FORBID"
rm -f "$QF"
q_mocks "${N7_KNOBS[@]}" MOCK_GQL_FROM=7:not_queued MOCK_MERGED_AT=12
X_QA_CALLS=1 X_POST=q_no_push m_both "N10-a-dirty-wait-leaves-the-marker" "$QF" \
  "\[7/90\] \[ship\.phase7\.dequeued\] .*removal=none
\[scenario exit rc=0\]" \
  "$M_QTEXT|\[ship\.phase7\.dirty\]|MERGED CLEAN|$Q_FORBID"
rm -f "$QF"

# N8 — queued with a real conflict that could be regenerated: no attempt (its push would be refused), and the exit names the recipe.
# The name of the file holds an escape sequence: the printed line holds none.
q_mocks "${N7_KNOBS[@]}" MOCK_MT_RC=1 "MOCK_MT_NAME=\$'a\\e[31mb.md'" MOCK_MERGED_AT=4
SCEN_ROOT="$MROOT" X_QA_CALLS=1 X_POST=q_no_push X_NO_FILE=resolver-calls m_both "N8-a-queued-conflict-is-not-regenerated" "$QF" \
  "\[1/90\] \[ship\.phase7\.dirty\] PR is DIRTY \(merge conflict\) — exiting poll
untrusted names
^CONFLICT \(content\): Merge conflict in a\[31mb\.md\$
merge-queue-dequeue\.md \(Queued and projected to conflict with main\)
\[scenario exit rc=0\]" \
  "Resolve locally|regen resolved|MERGED CLEAN|$Q_FORBID"
rm -f "$QF"

# N9 — after the expiry a failed (tick 7) and a killed (tick 8) auto-merge read keep the fallback sync.
q_mocks MOCK_RULES=queue MOCK_ARMED=true MOCK_CHECKS=green MOCK_NO_MERGE_ON_PUSH=1 MOCK_ARMED_ERR_AT=7 MOCK_ARMED_KILL_AT=8 MOCK_MERGED_AT=9
X_AF_CALLS=1 m_both "N9-the-fallback-sync-survives-a-failed-armed-read" "$QF" \
  "\[7/90\] BEHIND detected — auto-sync attempt 2/6
\[8/90\] BEHIND detected — auto-sync attempt 3/6
MERGED CLEAN" \
  "disarmed\]|$Q_FORBID"
rm -f "$QF"

# N13 — queued, then the queue read fails on tick 3 only: no answer is not a removal, so the poll goes on.
q_mocks "${N1_KNOBS[@]}" MOCK_GQL_FAIL_AT=3 MOCK_MERGED_AT=6
X_QA_CALLS=1 X_POST=q_no_push m_both "N13-an-unread-queue-state-is-not-a-disarm" "$QF" \
  "\[1/90\] \[ship\.phase7\.queued\]
MERGED CLEAN
\[scenario exit rc=0\]" \
  "$M_QTEXT|disarmed\]|$Q_FORBID"
rm -f "$QF"

# N14 — the armed read says false and the queue read says armed: the two disagree, so the tick is skipped. The
# answer latches: the disarm on tick 3 is a named stop, not a sync.
q_mocks MOCK_RULES=queue MOCK_ARMED=false MOCK_CHECKS=pending MOCK_GQL_SEQ=not_queued MOCK_GQL_FROM=3:dequeued MOCK_MERGED_AT=5
X_POST=q_no_push m_both "N14-armed-in-the-queue-read-is-no-sync" "$QF" \
  "\[3/90\] $Q_DIS"'false queue-state=not_queued OPEN disarmed'"
\[scenario exit rc=0\]" \
  "$M_SYNC|MERGED|dequeued\]|$Q_FORBID"
rm -f "$QF"

# N11 — the position changes at tick 7: the silent read of each tick must not swallow the change that the tick-10 read prints.
q_mocks "${N1_KNOBS[@]}" MOCK_QPOS_SEQ=3 MOCK_QPOS_FROM=7:2 MOCK_MERGED_AT=12
ONCE='queued\].*pos=3\)
queued\].*pos=2\)' X_QA_CALLS=1 X_POST=q_no_push m_both "N11-a-new-position-prints-at-the-fifth-tick-read" "$QF" \
  "\[1/90\] \[ship\.phase7\.queued\] .*pos=3\)
\[10/90\] \[ship\.phase7\.queued\] .*pos=2\)" \
  "$M_QTEXT|$Q_FORBID"
rm -f "$QF"

# QA rows — N1's state, merged at tick 3. qa_order: the result line is the last queue-ahead line, after every `conflict` line.
qa_order() {
  local last_c res
  last_c="$(grep -nE '^(conflict|unknown|blocked) ' "$logfile" | tail -1 | cut -d: -f1)"
  res="$(grep -nE '\[ship\.phase7\.queue_ahead\].*queue-ahead: ' "$logfile" | tail -1 | cut -d: -f1)"
  if [[ -n "$last_c" && -n "$res" ]] && (( res > last_c )); then pass "[$1] the result line follows the names"; else fail "[$1] names end at line ${last_c:-none}, result at ${res:-none}"; fi
}
QA_CONFLICT=$'conflict ahead=#91 eta_min=12 files=a.md\nunknown ahead=#92 reason=stacked\nqueue-ahead: state=conflict pr=4387 listed=2 checked=1'
q_mocks "${N1_KNOBS[@]}" MOCK_MERGED_AT=3 "$(rs_put qa-body "$QA_CONFLICT")" 'echo 1 > "$MOCK_STATE/qa-rc"'
ONCE='^conflict ahead=#91
^unknown ahead=#92
queue-ahead: state=' X_QA_CALLS=1 X_POST=qa_order X_FILE=qa-calls X_FILE_RE='^4387$' SCENARIO_SET_E=1 m_both "QA1-a-conflict-is-printed-and-the-poll-goes-on" "$QF" \
  "\[ship\.phase7\.queue_ahead\].*queue-ahead: state=conflict pr=4387 listed=2 checked=1.*Conflict with an entry ahead
MERGED CLEAN
\[scenario exit rc=0\]" \
  "$M_QTEXT|$Q_FORBID"
rm -f "$QF"
q_mocks "${N1_KNOBS[@]}" MOCK_MERGED_AT=3
ONCE='queue-ahead: state=' X_QA_CALLS=1 m_both "QA2-clean-is-one-line" "$QF" \
  "\[ship\.phase7\.queue_ahead\].*queue-ahead: state=clean pr=4387
MERGED CLEAN" \
  "^(conflict|unknown|blocked) |$Q_FORBID"
rm -f "$QF"
q_mocks "${N1_KNOBS[@]}" MOCK_MERGED_AT=3 'echo 4 > "$MOCK_STATE/qa-hang"'
X_QA_CALLS=1 m_both_short "QA3-a-hanging-check-is-unknown" "$QF" \
  "\[ship\.phase7\.queue_ahead\].*queue-ahead: state=unknown \(no answer\); file names are untrusted; on conflict or unknown read
MERGED CLEAN" \
  "state=clean|$Q_FORBID"
rm -f "$QF"
q_mocks "${N1_KNOBS[@]}" MOCK_MERGED_AT=3
SCEN_ROOT="$MGONE" SCENARIO_SET_E=1 m_both "QA4-a-missing-script-is-unknown" "$QF" \
  "\[ship\.phase7\.queue_ahead\].*queue-ahead: state=unknown \(no answer\)
MERGED CLEAN
\[scenario exit rc=0\]" \
  "state=clean|$Q_FORBID"
rm -f "$QF"
# QA5 — forty names of 2,000 characters: at most 20 lines of at most 300 characters.
qa_bounds() {
  local n w
  n="$(grep -c '^conflict ' "$logfile" || true)"; w="$(grep '^conflict ' "$logfile" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')"
  if [[ "$n" -eq 20 && "$w" -eq 300 ]]; then pass "[$1] 20 lines of at most 300 characters"; else fail "[$1] $n conflict lines, longest $w (want 20 and 300)"; fi
  qa_order "$1"
}
q_mocks "${N1_KNOBS[@]}" MOCK_MERGED_AT=3 'qa_long="$(printf "%2000s" "" | tr " " x)"
qa_k=0; while (( qa_k < 40 )); do qa_k=$((qa_k+1)); echo "conflict ahead=#$qa_k eta_min=1 files=$qa_long"; done > "$MOCK_STATE/qa-body"
echo "queue-ahead: state=conflict pr=4387 listed=40 checked=40" >> "$MOCK_STATE/qa-body"; unset qa_long'
X_QA_CALLS=1 X_POST=qa_bounds m_both "QA5-the-names-are-bounded" "$QF" \
  "queue-ahead: state=conflict pr=4387 listed=40 checked=40
MERGED CLEAN" \
  "$Q_FORBID"
rm -f "$QF"

# FD rows — UNSTABLE, a red check that is not required, and the row's own feeder table in the checked-out tree.
FD_TABLE='mkdir -p "$MOCK_STATE/cwd/scripts"; printf "%s\t%s\t%s\n" test-scripts test will detect-changes tenant-integration-required may > "$MOCK_STATE/cwd/scripts/required-check-feeders.txt"'
FD_TAIL="Untrusted name: poll continues\. If this red is PR-introduced and you will push a fix: before ANY edit, stop this Monitor and run 'gh pr merge 4387 --disable-auto' as its own command \(ship 4a\)\.\$"
# FD1 — two required checks, and the fed one is the second: each name reaches the lookup as its own argument.
q_mocks MOCK_RULES=noqueue_two MOCK_MSS=UNSTABLE MOCK_CHECKS=shard_fail MOCK_MERGED_AT=3 "$FD_TABLE"
m_both "FD1-a-feeder-will-fail-the-required-check" "$QF" \
  "shard_red\] check='test-scripts \(3/12\)' — required check 'test' will fail when it reports; a rerun is possible once its workflow run has ended, if the fix steps allow one\. $FD_TAIL
MERGED CLEAN" \
  "not on the required list|$Q_FORBID"
rm -f "$QF"
# FD5 — a lookalike (a zero-width space in the name) prints like the feeder and is not looked up as the feeder. The real one, listed
# after it, still gets its own line.
q_mocks MOCK_RULES=noqueue MOCK_MSS=UNSTABLE MOCK_CHECKS=lookalike_fail MOCK_MERGED_AT=3 "$FD_TABLE"
m_both "FD5-a-lookalike-name-is-no-feeder" "$QF" \
  "shard_red\] check='test-scripts' — this name is not on the required list\. $FD_TAIL
shard_red\] check='test-scripts' — required check 'test' will fail when it reports; .*$FD_TAIL
MERGED CLEAN" \
  "$Q_FORBID"
rm -f "$QF"
q_mocks MOCK_RULES=noqueue MOCK_MSS=UNSTABLE MOCK_CHECKS=shard_fail MOCK_MERGED_AT=3 "$FD_TABLE"
SCEN_ROOT=unset m_both "FD3r-no-usable-root" "$QF" \
  "shard_red\] check='test-scripts \(3/12\)' — this name is not on the required list\. $FD_TAIL
MERGED CLEAN" \
  "(will|may) fail|$Q_FORBID"
rm -f "$QF"

WANTM="U1-one-miss-then-a-queue U3-ten-misses-stop-the-poll U4-unread-rules-hold-the-sync U5-unread-rules-hold-a-derived-behind U5r-unread-rules-hold-the-regeneration U7-a-non-numeric-answer-is-no-answer U8-the-plan-limit-means-no-rules U9-a-rate-limit-is-no-answer U11-no-sync-script-stops-at-once U12-a-dequeue-on-the-tenth-miss-wins U13-an-unread-queued-reading-does-not-spend-the-check W1-a-hanging-state-read-is-a-failed-read W3-a-killed-check-read-is-not-idle W5-a-killed-armed-read-skips-the-tick W5b-a-blank-armed-read-is-a-failed-read W7-exit-8-is-an-answer W8-a-killed-fetch-retries N1-a-queued-behind-pr-waits N2-a-removal-ends-the-wait N3-a-removal-without-an-event-is-seen-through-the-marker N4-a-dequeue-stops-a-poll-that-never-saw-it-armed N5-queued-after-the-expiry-is-a-wait N12-dequeued-after-the-expiry-stops N7-a-queued-dirty-pr-with-a-clean-merge-tree-waits N10-a-dirty-wait-leaves-the-marker N8-a-queued-conflict-is-not-regenerated N9-the-fallback-sync-survives-a-failed-armed-read N13-an-unread-queue-state-is-not-a-disarm N14-armed-in-the-queue-read-is-no-sync N11-a-new-position-prints-at-the-fifth-tick-read QA1-a-conflict-is-printed-and-the-poll-goes-on QA2-clean-is-one-line QA3-a-hanging-check-is-unknown QA4-a-missing-script-is-unknown QA5-the-names-are-bounded FD1-a-feeder-will-fail-the-required-check FD5-a-lookalike-name-is-no-feeder FD3r-no-usable-root"
if [[ "${RANM[*]}" == "$WANTM" ]]; then
  pass "[M-rows] merge-watch row set is exactly: ${#RANM[@]} rows"
else
  fail "[M-rows] merge-watch row set drifted: got '${RANM[*]}'"
fi

# Guard: every network call in a fence runs under `nt` or `lim`, the limit is set and the start line printed before the first one,
# the scripts a fence starts are a reviewed set, and those without a limit of their own are started under `lim`. Comments and echoed
# advice are not calls. A call is found wherever it stands in a line, also after a variable, a git option or a quote. The one bare
# call is the headRefName read of the resolve-ship-branch block in the ship copy, whose text is pinned across the repository.
W_VERBS='(gh +(pr|api|run|issue|repo|release|workflow|search|auth)|git +(fetch|pull|push|ls-remote|clone|remote +update|submodule))'
w_calls() { # <fence> — one line per network call, `LIMITED ` in front of the limited ones
  sed -E -e '/^[[:space:]]*#/d' -e 's/\$\(date \+%H:%M:%S\)//g' -e '/\$\(|`/!s/echo "[^"]*"/echo ""/g' -e "s/'gh pr merge [^']*'//" "$1" \
    | sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}' | tr -s ' \t' ' ' \
    | sed -E -e "s/git( +-[Cc] +(\"[^\"]*\"|'[^']*'|[^ ]+)| +--[a-z-]+(=[^ ]+)?)+/git/g" -e "s/(^|[^A-Za-z_])nt (gh|git) /\1@L@\2 /g" -e "s/lim [0-9]+ bash -c '(gh|git) /@L@\1 /g" \
    | grep -oE "(@L@|(^|[^A-Za-z0-9_./@-]))$W_VERBS( +[^ ;|)-][^ ;|)]*){0,2}( +--json [A-Za-z]+)?" | sed -E 's/^@L@/LIMITED /; s/^[^A-Za-z]//' || true
}
# Self-check: spellings that an earlier form of this guard did not see.
W_PROBE="$(mktemp)"; _TMP_OWNED+=("$W_PROBE")
printf '%s\n' 'X=1 git fetch origin main' 'git -C . fetch origin' '  elif git -c a=b fetch origin; then' 'git remote update' 'git --no-pager fetch origin' 'x="$(gh api rate_limit)"' "bash -c 'git fetch origin'" \
  'nt git fetch origin main' "lim 120 bash -c 'git fetch origin main'" '# git fetch origin' 'echo "run gh pr checks 1"' > "$W_PROBE"
w_got="$(w_calls "$W_PROBE" | awk '{ if ($1 == "LIMITED") l++; else b++ } END { print l + 0, b + 0 }')"
if [[ "$w_got" == "2 7" ]]; then pass "[W-probe] the guard sees 7 bare calls and 2 limited ones"; else fail "[W-probe] limited and bare calls: $w_got (want 2 7)"; fi
for pair in "ship:$BLOCK_FILE" "merge-pr:$MIRROR_FILE"; do
  lbl="${pair%%:*}"; f="${pair#*:}"
  net="$(w_calls "$f")"
  n_nt="$(grep -c '^LIMITED ' <<<"$net" || true)"
  bare="$(grep -v '^LIMITED ' <<<"$net" | tr '\n' '|' || true)"
  want_bare=""; [[ "$lbl" == ship ]] && want_bare='gh pr view "$PR" --json headRefName|'
  if [[ "$n_nt" -eq 6 && "$bare" == "$want_bare" ]]; then pass "[W-$lbl] 6 limited network calls, bare: ${bare:-none}"
  else fail "[W-$lbl] $n_nt limited network calls (want 6), bare: [$bare] (want [$want_bare])"; fi
  # ci-head-verdict.sh and required-absent-startup-failure.sh read GitHub with no limit of their own.
  k_all="$(grep -vE '^[[:space:]]*#' "$f" | grep -oE 'bash "(\$AF_SH|[^"]*/(ci-head-verdict|queue-ahead-conflicts|required-check-feeds)\.sh)"' | grep -c . || true)"
  k_lim="$(grep -vE '^[[:space:]]*#' "$f" | grep -oE 'lim (60|120) bash "(\$AF_SH|[^"]*/(ci-head-verdict|queue-ahead-conflicts|required-check-feeds)\.sh)"' | grep -c . || true)"
  if [[ "$k_all" -eq 5 && "$k_lim" -eq 5 ]]; then pass "[W-$lbl] 5 script calls run under a limit"; else fail "[W-$lbl] $k_lim of $k_all script calls run under a limit (want 5 of 5)"; fi
  # The Bash and Monitor tools run the user's shell: zsh does not split an unquoted variable, and neither zsh nor bash 3.2 has mapfile.
  odd="$(grep -vE '^[[:space:]]*#' "$f" | grep -nE '(^|[^A-Za-z_])(mapfile|readarray|declare -A|local -n)( |$)|(^|[^"])\$rs_to( |$)|\$\{rs_to:\+timeout' | cut -c1-120 || true)"
  if [[ -z "$odd" ]]; then pass "[W-$lbl] no construct that zsh or bash 3.2 lacks"; else fail "[W-$lbl] zsh or bash 3.2 cannot run: $odd"; fi
  l_rs="$(grep -n 'rs_to="$(command -v timeout' "$f" | head -1 | cut -d: -f1)"; l_st="$(grep -n 'merge poll: PR \$PR, start' "$f" | head -1 | cut -d: -f1)"
  l_gh="$(grep -nE '(^|[^A-Za-z_])(gh|nt gh) (pr|api) ' "$f" | grep -vE '^[0-9]+:[[:space:]]*#' | head -1 | cut -d: -f1)"
  if [[ -n "$l_rs" && -n "$l_st" && -n "$l_gh" ]] && (( l_rs < l_gh && l_st < l_gh )); then pass "[W-$lbl] the limit and the start line come before the first read"
  else fail "[W-$lbl] limit at line ${l_rs:-none}, start line at ${l_st:-none}, first read at ${l_gh:-none}"; fi
  kids="$(grep -vE '^[[:space:]]*#' "$f" | grep -oE '\$\{?SYNC_ROOT\}?/scripts/[A-Za-z0-9_.-]+' | sed 's|.*/||' | LC_ALL=C sort -u | tr '\n' ' ')"
  want_kids="ci-head-verdict.sh pipeline-tally.sh queue-ahead-conflicts.sh required-absent-startup-failure.sh required-check-feeds.sh required-set-report.sh resolve-regenerable-conflicts.sh sync-pr-behind.sh write-budget-marker.sh "
  if [[ "$kids" == "$want_kids" ]]; then pass "[W-$lbl] the fence starts the reviewed scripts"; else fail "[W-$lbl] scripts started: [$kids] (want [$want_kids])"; fi
done

# ---------------------------------------------------------------------------
# Scenario 11 — not inside a worktree (`--is-inside-work-tree` prints
# `false`, rc 0 — a bare repo): the precondition disables the BEHIND arm and
# says so, and the first BEHIND tick is the named behind_no_sync stop instead of
# running git merge in a bare repo (or heartbeating for 60 min).
# ---------------------------------------------------------------------------
SCEN11="$(mktemp)"
_TMP_OWNED+=("$SCEN11")
cat > "$SCEN11" <<EOF
${PRELUDE}
git() {
  case "\$1 \${2:-}" in
    "rev-parse --is-inside-work-tree") echo false ;;
    *) _git_base "\$@" ;;
  esac
}
gh() {
  case "\$1 \$2" in
    "pr view")   echo "OPEN BEHIND" ;;
    "pr checks") : ;;
    "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
    "api "*)     echo 0 ;;
    *) _gh_unexpected "\$@" ;;
  esac
}
EOF
run_scenario_both "11-not-a-worktree" "$SCEN11" \
  "\[ship\.phase7\.precondition\] not inside a worktree — BEHIND auto-sync disabled
\[1/90\] \[ship\.phase7\.behind_no_sync\] PR 4387 is BEHIND" \
  "BEHIND detected|auto-sync [0-9/]+ pushed|Merge made by|ship\.phase7\.behind_exhausted|Merge poll timed out|UNEXPECTED gh call"
rm -f "$SCEN11"

# ---------------------------------------------------------------------------
# Scenario 10 — REAL git, no `git` mock (the retroactive application #8339
# asks for, as a repeatable row). A bare origin + clone `a` (feat branch
# editing `f`) + clone `b` (pushes to main). The ship block is sourced in `a`
# with `gh` a marker-file stub (OPEN BEHIND once, then MERGED).
#
#   A. conflict: the arm names `f`, aborts, and leaves `a` clean —
#      MERGE_HEAD gone, porcelain clean, local HEAD and both remote refs unchanged.
#   B. a pre-staged resolution (operator mid-merge): the arm reports
#      merge_in_progress and the staged file is still staged afterwards.
#   C. push rejected by a pre-receive hook after a clean merge: kind=push,
#      the local merge commit (two parents) is retained.
#   D. a rebase stopped on a conflict: refused as in progress; REBASE state
#      and the unmerged path survive.
#   E. detached HEAD: refused before any fetch; HEAD unchanged.
#
# `mktemp -d -t` lands beside $BLOCK_FILE (same TMPDIR), never in the
# worktree; `git_fixture_env` sweeps inherited GIT_* and pins config/identity
# so the throwaway `git init` cannot land in the real repository (#7833).
# State verdicts are printed as `POST-X:` lines from inside the subshell
# (pass/fail counters do not survive it); each sub-row's section of the log is
# then asserted with the same assert_log the mocked rows use.
# ---------------------------------------------------------------------------
SCEN10_TMP="$(mktemp -d -t ship-phase7-realgit.XXXXXX)"
assert_fixture_dir "$SCEN10_TMP"
_TMP_OWNED+=("$SCEN10_TMP")
SCEN10_LOG="$(mktemp)"
_TMP_OWNED+=("$SCEN10_LOG")
SCEN10_ERR="$(mktemp)"
_TMP_OWNED+=("$SCEN10_ERR")
(
  set +o pipefail
  git_fixture_env "$SCEN10_TMP" || exit 2
  export CLAUDE_PLUGIN_ROOT="$PLUGIN_COPY"
  tmp="$SCEN10_TMP"
  assert_fixture_dir "$tmp"
  git init -q --bare -b main "$tmp/origin" || exit 2
  git init -q -b main "$tmp/a" || exit 2
  cd "$tmp/a" || exit 2
  git remote add origin "$tmp/origin"
  echo base > f && echo base > g && git add f g && git commit -qm base && git push -q origin main || exit 2
  git checkout -q -b feat && echo feat > f && git commit -qam feat && git push -q -u origin feat || exit 2
  git clone -q -b main "$tmp/origin" "$tmp/b" || exit 2
  main_commit() { ( cd "$tmp/b" && git pull -q --no-tags origin main && echo "$2" > "$1" && git commit -qam "main-$1-$2" && git push -q origin main ) || exit 2; }
  main_commit f other
  cd "$tmp/a" || exit 2
  git fetch -q --no-tags origin
  before_main="$(git rev-parse origin/main)"; before_feat="$(git rev-parse origin/feat)"; before_head="$(git rev-parse HEAD)"
  refs_unchanged() {
    git fetch -q --no-tags origin
    [[ "$(git rev-parse origin/main)" == "$before_main" ]] && echo "POST-$1: origin_main=unchanged" || echo "POST-$1: origin_main=CHANGED"
    [[ "$(git rev-parse origin/feat)" == "$before_feat" ]] && echo "POST-$1: origin_feat=unchanged" || echo "POST-$1: origin_feat=CHANGED"
    [[ "$(git rev-parse HEAD)" == "$before_head" ]] && echo "POST-$1: head=unchanged" || echo "POST-$1: head=CHANGED"
  }

  sleep() { return 0; }
  date() { echo "00:00:00"; }
  gh() {
    case "$1 $2" in
      "pr view")
        # resolve-ship-branch (#13384) asks for headRefName on a detached HEAD (rows D, E);
        # answer it without consuming the state tick, or the poll reads MERGED first.
        if [[ " $* " == *" headRefName "* ]]; then echo feat; return 0; fi
        if [[ -e "$tmp/tick" ]]; then echo "MERGED CLEAN"; else : > "$tmp/tick"; echo "OPEN BEHIND"; fi ;;
      "pr checks") : ;;
      "api graphql") echo not_queued ;;  # sync-pr-behind.sh --step's merge-queue read (#9454)
      "api "*)     echo 0 ;;
      *) echo "UNEXPECTED gh call: $*" >&2; return 2 ;;
    esac
  }
  # The BEHIND arm's `sync-pr-behind.sh --step` is a CHILD process: its merge-queue read
  # (`gh api graphql`, #9454) reaches this mock only through an exported function —
  # without it the child runs the real, unauthenticated gh and fails closed (kind=gh).
  export -f gh
  export tmp   # the mock reads it, and runs in a child shell
  # shellcheck disable=SC1090
  arm() { rm -f "$tmp/tick"; echo "=== sub-row $1 ==="; [[ -n "${2:-}" ]] && echo "$2"; source "$BLOCK_FILE"; }

  arm A
  git rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; echo "POST-A: merge_head_rc=$?"
  if [[ -z "$(git status --porcelain)" ]]; then echo "POST-A: porcelain=clean"; else echo "POST-A: porcelain=dirty"; git status --porcelain; fi
  refs_unchanged A

  # B: reproduce an operator mid-resolution, then re-run the arm.
  git merge --abort >/dev/null 2>&1 || true
  git merge origin/main --no-edit >/dev/null 2>&1
  echo resolved > f && git add f
  arm B
  if [[ -n "$(git diff --cached --name-only)" ]]; then echo "POST-B: staged=present"; else echo "POST-B: staged=DISCARDED"; fi
  [[ "$(cat f)" == "resolved" ]] && echo "POST-B: f=resolved" || echo "POST-B: f=$(cat f)"
  git merge --abort >/dev/null 2>&1 || true

  # C: resolve the conflict for real so main merges cleanly, advance main on a
  # different file, then reject the push with a pre-receive hook.
  git merge origin/main --no-edit >/dev/null 2>&1; echo merged > f && git add f && git commit -qm merged
  git push -q origin feat || exit 2
  main_commit g other
  cd "$tmp/a" || exit 2
  printf '#!/bin/sh\necho "pre-receive: rejected by fixture" >&2\nexit 1\n' > "$tmp/origin/hooks/pre-receive"; chmod +x "$tmp/origin/hooks/pre-receive"
  before_head="$(git rev-parse HEAD)"
  arm C
  rm -f "$tmp/origin/hooks/pre-receive"
  [[ "$(git rev-parse HEAD)" != "$before_head" ]] && echo "POST-C: head=advanced" || echo "POST-C: head=UNCHANGED"
  [[ "$(git log -1 --format=%P | wc -w)" -eq 2 ]] && echo "POST-C: head=merge-commit" || echo "POST-C: head=NOT-A-MERGE"
  git rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; echo "POST-C: merge_head_rc=$?"
  git push -q origin feat || exit 2

  # D: a rebase stopped on a conflict (no MERGE_HEAD, .git/rebase-merge present).
  main_commit f other2
  cd "$tmp/a" || exit 2
  git fetch -q --no-tags origin
  git rebase origin/main >/dev/null 2>&1
  pre_d="$([[ -d "$(git rev-parse --git-dir)/rebase-merge" ]] && echo "PRE-D: rebase=in-progress" || echo "PRE-D: rebase=NOT-STARTED")"
  arm D "$pre_d"
  [[ -d "$(git rev-parse --git-dir)/rebase-merge" ]] && echo "POST-D: rebase=in-progress" || echo "POST-D: rebase=GONE"
  git status --porcelain | grep -c >/dev/null '^UU f$' && echo "POST-D: unmerged=f" || echo "POST-D: unmerged=NONE"
  git rebase --abort >/dev/null 2>&1 || true

  # E: detached HEAD.
  git checkout -q --detach
  before_head="$(git rev-parse HEAD)"
  arm E
  [[ "$(git rev-parse HEAD)" == "$before_head" ]] && echo "POST-E: head=unchanged" || echo "POST-E: head=CHANGED"
  git checkout -q feat
) > "$SCEN10_LOG" 2> "$SCEN10_ERR"
scen10_rc=$?

# Each sub-row is asserted against ITS OWN section of the log: sub-row A
# legitimately prints "Manual conflict resolution required", which B forbids.
scen10_section() { awk -v r="$1" '/^=== sub-row /{p=($3==r)} p' "$SCEN10_LOG"; }
scen10_row() {  # <row> <must_match> <must_not_match>
  local sec; sec="$(mktemp)"; _TMP_OWNED+=("$sec")
  scen10_section "$1" > "$sec"
  assert_log "10-real-git:$1" "$sec" "$2" "$3"
  rm -f "$sec"
}
if [[ "$scen10_rc" -eq 2 ]]; then
  fail "[10-real-git] fixture setup failed (rc=2)"
  sed 's/^/      /' "$SCEN10_LOG" "$SCEN10_ERR"
else
  assert_no_tag_on_stderr "10-real-git" "$SCEN10_ERR"
  scen10_row A "kind=merge rc=1
^f$
Manual conflict resolution required on feat
POST-A: merge_head_rc=1
POST-A: porcelain=clean
POST-A: origin_main=unchanged
POST-A: origin_feat=unchanged
POST-A: head=unchanged" \
    'auto-sync [0-9/]+ pushed|UNEXPECTED gh call'
  scen10_row B "kind=merge_in_progress
POST-B: staged=present
POST-B: f=resolved" \
    'Manual conflict resolution required|auto-sync [0-9/]+ pushed|Merge made by|UNEXPECTED gh call'
  scen10_row C "kind=push rc=1
failed to push some refs
POST-C: head=advanced
POST-C: head=merge-commit
POST-C: merge_head_rc=1" \
    'auto-sync [0-9/]+ pushed|Manual conflict resolution required|UNEXPECTED gh call'
  scen10_row D "PRE-D: rebase=in-progress
kind=merge_in_progress rc=9 — a merge/rebase/cherry-pick/revert is in progress on HEAD
POST-D: rebase=in-progress
POST-D: unmerged=f" \
    'Manual conflict resolution required|kind=merge_refused|auto-sync [0-9/]+ pushed|Merge made by|UNEXPECTED gh call'
  scen10_row E "kind=detached_head
POST-E: head=unchanged" \
    'Manual conflict resolution required|auto-sync [0-9/]+ pushed|Merge made by|UNEXPECTED gh call'
fi
assert_fixture_dir "$SCEN10_TMP"
rm -rf "$SCEN10_TMP"
rm -f "$SCEN10_LOG" "$SCEN10_ERR"

# ---------------------------------------------------------------------------
# The poll budget must stay above the repo's own CI wall-clock.
#
# It was 15 minutes, which is BELOW the fastest full CI run ever observed here
# (min 22 / median 32 / p90 43 / max 54, measured over 12 runs on main). A budget
# that cannot outlast CI does not merely give up early — it reports
# "Merge poll timed out" on a PR that is merging perfectly well, which reads as a
# failure and invites someone to intervene by hand. Floor is 45: above the
# measured p90, so an ordinary run finishes inside it.
#
# Asserted on BOTH the canonical block and the mirror, and asserted EQUAL —
# a budget that drifts between them is the same defect wearing a mirror.
budget_of() { grep -oE '^MAX_POLL_MIN=[0-9]+' "$1" | head -1 | cut -d= -f2; }
SHIP_MD="$REPO_ROOT/plugins/soleur/skills/ship/SKILL.md"
MERGE_MD="$REPO_ROOT/plugins/soleur/skills/merge-pr/SKILL.md"
ship_budget=$(budget_of "$SHIP_MD")
merge_budget=$(budget_of "$MERGE_MD")

if [[ -z "$ship_budget" || -z "$merge_budget" ]]; then
  fail "MAX_POLL_MIN not found in ship (got '${ship_budget:-}') and/or merge-pr (got '${merge_budget:-}')"
else
  if [[ "$ship_budget" == "$merge_budget" ]]; then
    pass "poll budget agrees across canonical and mirror ($ship_budget min)"
  else
    fail "poll budget DRIFTED: ship=$ship_budget merge-pr=$merge_budget"
  fi
  # Under the merge queue a healthy merge is PR CI (~32 min) THEN a merge_group run (up to ~50 min) plus
  # queue wait: 60 is below it, so a PR that is merging fine reports a spurious timeout. 90 is the floor.
  if [[ "$ship_budget" -ge 90 ]]; then
    pass "poll budget ($ship_budget min) covers PR CI + a merge_group run + queue wait (floor 90)"
  else
    fail "poll budget $ship_budget min is below 90: a healthy queue merge (PR CI ~32 + merge_group up to ~50 + wait) outlasts it"
  fi
  if [[ "$ship_budget" -ge 45 ]]; then
    pass "poll budget ($ship_budget min) is above the measured CI p90 (43 min)"
  else
    fail "poll budget $ship_budget min is at or below the measured CI p90 (43 min) — CI outlasts the poll, so it reports a spurious timeout"
  fi
fi

# No stale hardcoded budget may survive alongside the variable.
stale=$(grep -rlE '\-ge 15 \]|timed out after 15 minutes|15[- ]minute|15 iterations' "$SHIP_MD" "$MERGE_MD" 2>/dev/null | wc -l)
if [[ "$stale" -eq 0 ]]; then
  pass "no hardcoded 15-minute budget remains in either file"
else
  fail "a hardcoded 15-minute budget survives in $stale file(s) beside MAX_POLL_MIN"
fi

# ---------------------------------------------------------------------------
rm -f "$BLOCK_FILE" "$BLOCK_FILE.err" "$MIRROR_FILE" "$MIRROR_FILE.err"
echo
echo "ship-phase-7 fixture: $PASS pass, $FAIL fail"
# Anti-vacuity floor: every row is a fixed pattern list, so the verdict count
# is deterministic. A dispatch that silently stops running rows (a no-op'd
# run_scenario, a deleted call) must not read as green. Reported directly —
# never through pass/fail, which is the machinery it backstops. Ratchet the
# literal up when rows are added; never down.
MIN_VERDICTS=5382
if (( PASS + FAIL < MIN_VERDICTS )); then
  printf '  FATAL: anti-vacuity: only %s verdicts; the floor is %s (fix the dispatch, do not lower it).\n' "$((PASS + FAIL))" "$MIN_VERDICTS" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
