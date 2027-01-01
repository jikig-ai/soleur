#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2015  # `A && B || C` is the row idiom; the anchors live in the embedded table and are LITERAL text, never expanded
# Guard 1 of the #4672 plan (durable, action-bound approval requests), mutation half (plan "Guard Contract", Guard 1
# mutation matrix and "Harness rows"; ADR-309): anchor-asserted textual mutants of the approval consume gate, of the
# gated branch of `createCanUseTool`, of the execution-grant side channel and of the decide boundary, applied to a COPY of
# the app tree, each judged by ONE targeted vitest file (never the full battery). The mutant table is embedded below
# (MUTANT TABLE); it follows test/destroy-ask-mutation.test.sh.
#
# PROPERTY. A slice-1 tool call is allowed only if it consumes, exactly once, an approved and unexpired request whose hash
# equals the (keyed) hash of the full input about to run, in the same conversation, decided by a workspace Owner who is
# still an Owner and requested by a member who still is one; the executed action is the approved one (the execution grant
# pins the pushed commit and the workspace). For each edit of the gate's chokepoints and narrowing predicates, the designed
# test turns RED on the case that is meant to catch it, and is GREEN on the unedited copy first.
#
# JUDGE (review round, test-design P2-6/P2-7; round 2, FD-5). Every row names the EXACT failing test(s) that must kill it:
# `kill` is a list of substrings of the full test name (describe path + title) and EVERY entry must be among the failed
# tests of the single targeted file, which vitest reports in a JSON file (never a substring of the whole log, which a crash,
# a describe title or the "N failed" summary line could satisfy). The control run proves each named test exists and is green
# before any mutant runs. Attribution is by EXACT COUNT: a named substring must match as many FAILED tests as it matches
# control-PASSED tests (a title shared by several it.each cases is credited only when all of its cases fail, so one case
# going quiet reads MISATTRIBUTED, not KILLED). A must-kill row with an empty `kill` list is MISATTRIBUTED (any failing test
# would credit it). The blast radius is bounded: failed/total above the row's bound (default 0.5; `blast=` on a row whose
# designed detector is legitimately spread over most of the file) is UNRESOLVED, because a crash that fails the whole file
# is not a kill by its named test. Verdicts, from the JSON report only:
#     KILLED        the named test(s) failed (exit 1), all cases of each named title, inside the blast bound
#     SURVIVED      nothing failed (exit 0)
#     MISATTRIBUTED something failed but not (all of) the named test(s), or the row names none: a finding
#     BROKEN        the suite did not collect (syntax error / unresolved import): killed by the parser, not by the row
#     UNRESOLVED    anything else: no report, a timeout, a signal, a non-zero exit with no failed test, failed tests with
#                   exit 0. A crash is never a kill (exit 3).
#
# ASSEMBLY. copy -> content-anchored edit (exact occurrence count, never a line number) -> landing proof (cmp differs from
# the pristine copy; a recursive diff names that file and no other) -> one vitest file -> verdict read from the JSON report.
# Every mutant is restored from the pristine copy with cp, never with git, and the restore is proved. The working tree is
# never edited: its tracked-file status is compared before and after. `--check-anchors` applies every edit to the pristine
# copy only (no test run) and reports each anchor mismatch at once, for repairing a stale table in seconds.
#
# Plan harness rows. (a) The real-SDK probe (scripts/dev-probe-approval-gate.ts) needs a model, Doppler and the network, so
#   it cannot run inside this battery. HONEST SCOPE: the probe's SEMANTIC behaviour (that a gated tool really reaches
#   canUseTool under the production options and that a deny stops the handler) is measured ONLY by the manual real-SDK run
#   recorded in knowledge-base/project/specs/archive/20261029-164429-feat-hitl-approval-queue/phase-0-measurements.md. What this battery can do is
#   pin that the probe's own verdict logic still exists in executable code: `probe-static` strips comments and string-
#   adjacent noise first (an anchor that survives only inside a comment does not count; row P7 proves it), then requires ten
#   anchors (the BYPASS verdict, the honoured-deny requirement, the failing exit code, the handlerRan / invoked / behaviour /
#   tier recorders, the Reject approver). It is a text pin, not a behavioural test, and an equivalent rewrite of the probe
#   will need these anchors updated. The probe is outside this PR; extracting its verdict function for a canned-input test
#   is the follow-up that would make it behavioural. (b) The must-PASS case that is not the canonical (same arguments,
#   different key order, must hash equal and consume) is a test in test/approval/gate-flow.test.ts ("harness row b") and in
#   test/approval/canonical.test.ts; the control run proves it is present and green, and C1 proves it can go RED.
#   The generic harness rows: a mutant whose anchor is missing FAILS the harness (never skips); the judge is driven with a
#   canned green, canned reds, a canned parse error, a canned timeout and a missing report; a no-op edit reads as "not
#   landed"; the control (unedited) runs first and a red or short control voids the battery (printf + exit 1, ADR-193).
#
# EQUIVALENT SURVIVORS (each must SURVIVE; the reason is printed on every run):
#   G1-R4  the `default:` arm of the verdict switch in gate-flow.ts (since round 2 an exhaustiveness `never` check plus a
#          fail-closed deny) is unreachable. Input shapes surveyed: the wait returns decided|timeout|aborted; `decided`
#          carries only approved|rejected|expired|consumed (waitForDecision filters null and "pending"); timeout and
#          aborted have their own arms or are handled before the switch (`selection === null || "aborted" || aborted()`);
#          a string from a stubbed `hold` is not a real source (hold is holdForUser around the wait, typed WaitSelection
#          | null by the cast); a hold that returns an unknown string is the only way in and no production hold does.
#          The arm is the runtime backstop for the untyped `hold` seam.
#   G1-W6  the post-race abort check in waiters.ts is redundant. Input shapes surveyed: abort before the loop (checked at
#          the top), abort during a read (the next top-of-loop check), abort during the sleep (the `aborted` racer resolves,
#          the post-race check is skipped, the next iteration returns aborted before any read), abort after the wake
#          (same). Every path ends with the same `aborted` result and the same read count. (Round 2 added `lastReadError` to
#          the result; the two returns still carry the same fields.)
#   G1-GD24 the `COMMIT_SHA_RE` check on the sha `readWorkspaceBranchSha` returns, in gate.ts, is defence in depth (ADR-309 9b:
#          the gate runs no git). Input shapes surveyed: a loose branch, a packed-only branch (each returned only after
#          `HEX40.test`), a missing branch (undefined, refused one line above), a 64-hex body (the reader throws not_hex40
#          first), a garbage body (the reader throws first). None reaches the check with a non-sha.
#   G1-ISO7b the `cwd` of a hardened git child placed AFTER the `execOpts` spread in git-auth.ts is defence in depth: a hardened
#          call that carries a caller `cwd` is refused before the token is minted, so `execOpts` holds no `cwd` to override
#          (surveyed: none, relative, absolute, empty-string; all but the first throw first).
# RESIDUAL GAPS (NOT equivalent: real behaviour the test suite does not see; each must SURVIVE and is reported, so a
# future fix that kills one turns the battery red until the row is moved to the must-kill table):
#   G1-DB3  a tool builder that assembles the RPC name at run time (`decide_${"approval"}`) is not seen by the sentinel's
#           name grep; only the import-graph conjuncts and review stand between that and a self-decide. Input shapes
#           surveyed: a template literal with an interpolated fragment (this row), string concatenation (`"decide_" +
#           "approval"`), an array join, a computed property on an object of names, a name read from a constant in another
#           module. The grep sees none of them; a builder that reaches the RPC at all must import a client, which the
#           import-graph conjuncts (no decide module, no hub value import) do not stop either. Closing it needs a
#           data-flow check, not a grep; the property is held by the absence of any decide import and by review.
#   G1-F5   `=== true` -> `!== false` on the flag read lets a non-boolean truthy/undefined flag value turn the flow on.
#           Input shapes surveyed: `getRuntimeFlag` is typed `Promise<boolean>` (a lookup into the per-flag snapshot, lib/feature-flags/server.ts;
#           the snapshot values are not re-checked at run time), the gate's seam is typed `Promise<boolean>`, tests inject booleans and a rejected promise (both pinned), and a
#           mutated seam returning `undefined` / `"yes"` / `1` is not constructible from the typed seam. The dev impact is
#           nil; the fail-closed contract for an odd value is unpinned and a typed-seam change would be the trigger.
#
# NOT A ROW (ADR-309 9b, honest): `O_NONBLOCK` on the `open` in `readSmallRegularFile` (server/approval/workspace-head.ts). Removing it
#   makes the SYNCHRONOUS open of a planted FIFO block the vitest worker, and a test timeout cannot interrupt a blocked syscall, so the
#   mutant would hang until the harness timeout (UNRESOLVED), never fail a test. The FIFO tests in workspace-head.test.ts and
#   git-isolated-push-dir.test.ts hold the property in the unmutated tree; the git children are protected by their own timeouts.
#   (The creator never opens an object file, so its FIFO tests are ordinary rows: G1-ISO33 and G1-ISO34.)
#
# NOT JUDGED HERE (ADR-309 9b): test/push-branch-isolated-real-git.test.ts and test/approved-push-store-real-git.test.ts. Each runs real git over real transports and is judged by its
#   own self-controls (each vector is shown effective under the 9a form before it is shown inert under the isolated one, plus a
#   positive TLS control), not by mutation rows; the battery has no row and no control floor for it.
#
# NOT COVERED OFFLINE (honest gaps, not rows): mutations whose only detector is the database-gated behavioural suite
#   (test/server/approval-request.tenant-isolation.test.ts, runs in tenant-integration.yml against a DEV database) and the
#   real-SDK probe itself; for example dropping `OR v_closed` from decide_approval's pending path leaves the offline
#   tokenized assertions that do not name it green. The SQL rows below are the tokenized backstop, not the behaviour.
#   Round 2 pinned offline (tokenized, test/approval/migration-180-approval-request.test.ts, not rows here because the
#   migration file is not edited by this battery): consume's `IF v_id IS NOT NULL ... 'consumed', true` and the single
#   `'consumed', false` failure return (N1/N2), get_approval_status reading the row's own status (N3), and both inbox-settle
#   branches scoped by `workspace_id = p_workspace_id` (N4/N5), and both `WHERE id = p_id` row reads, get_approval_status and
#   the consume reason lookup (N6/N7; rows G1-N6/G1-N7 mutate the real SQL). The reason lookup's CASE order is pinned (G1-3g).
#
# ROW GROUPS (round 2 added sections 11-14): 11 the production gate-deps factory gate.ts (grants identity, consume, readStatus,
#   flag default, viewer role, repo, pushed branch, recipient; test/approval/gate-deps.test.ts builds the REAL factory); 12 sticky
#   enforcement for every tool, grants-required builders (an AST pin), push grant without a commit, grant-refused and
#   key-unavailable ops, the not_approved mapping and the consume-reject settle frame; 13 requestedByUserId / expiresAt payload
#   wiring (test/approval/gate-flow-payload.test.ts); 14 the Art. 17 erasure emitters' literal null first argument.
#   15 (ADR-309 flip item 9b, rows G1-ISO*, G1-WH*, G1-GD22/GD23/GD29/GD30 and the rewritten G1-X9/HD*): the git child that carries the
#   token reads no config, hook, ref, index or redirect file of the workspace. Chokepoints, each with rows: the creator
#   (server/git-isolated-push-dir.ts, test/git-isolated-push-dir.test.ts), the env builder (server/git-hardened-env.ts), the one
#   hardened spawn site (server/git-auth.ts), the second spawn site, the hardened `rev-parse` commit check (server/push-branch.ts,
#   test/push-branch-hardened.test.ts) and the gate's no-git ref reader (server/approval/workspace-head.ts).
#   Since #14597 the creator serves the knowledge-base sync only, and the commit check runs in the approved push's private copy.
#   16 (#14597, rows G1-APS*, G1-APE*, G1-APR*): an approved push reads only a private, complete copy of what the approved commit
#   refers to; an end event stops it until its git child starts; nothing it copied stays behind. Chokepoints: the copy
#   (server/approved-push-copy.ts), the store (server/approved-push-store.ts), the run registry (server/approved-push-runs.ts), the
#   order of the steps (server/push-branch.ts) and the removers (server/approved-push-reaper.ts, server/workspace.ts, infra/ci-deploy.sh).
#   17 (#12668, rows G1-PB*, G1-IC*; G1-GD29/GD30 moved to gate-flow.ts): an approved push sends the commit of the local branch the
#   call names, never the workspace HEAD; a branch that gives no commit is refused once, before a card, in words the agent can act
#   on; and the push tool is not offered when GitHub no longer names the installation for the repository.
#   18 (#14893 Phase 3, rows G3-*: Guard 3 of the merge-only approval plan, numbered as there): a merge runs only with an approval of
#   that pull request, head and base, a clean state read just before it, and GitHub rules that force a pull request. Row 11 (a GitHub
#   write without a disposition) is held by the self-tests of test/census-github-writes.test.ts.
#
# Usage: bash apps/web-platform/test/approval-guard1-mutation.test.sh [--rows A-B | --only <ERE over mutant ids> | --list | --check-anchors]
# Exit: 0 all verdicts as designed; 1 a finding; 2 setup failure; 3 inconclusive (a mutant could not be judged).
# Time: one targeted vitest file per mutant (~3-12 s each, ~21 min measured for the full table; rows arms are ~9-12 min in CI); the budget below is a WARN, never a verdict.
#
# --rows A-B is the authoritative CI arm contract (#13318): an inclusive ordinal range over the mutant table,
# mutually exclusive with the debug modes because those modes never emit an authoritative full-coverage verdict.
# Unflagged remains the full battery. The shared parser refuses malformed, repeated, unknown and out-of-bounds
# rows usage with exit 2; in_range below is called once per table row in table order and rows_gate_floor reconciles
# the declared space at EOF.
set -uo pipefail

WALL_BUDGET_S=3000
APP="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="$(cd "$APP/../.." && pwd)"
DECLARED_TOTAL=609
ROWS_UNIT=rows
# shellcheck source=scripts/lib/rows-range.sh
source "$REPO/scripts/lib/rows-range.sh"

ROWS_ARGV=()
DEBUG_ARGV=()
while [ $# -gt 0 ]; do
  case "$1" in
    --rows)
      if [ $# -ge 2 ]; then ROWS_ARGV+=(--rows "$2"); shift 2; else ROWS_ARGV+=(--rows); shift; fi
      ;;
    *) DEBUG_ARGV+=("$1"); shift ;;
  esac
done
# Reseat argv twice at top level: first exactly the rows pair for the shared parser,
# then the pre-scanned legacy debug argv. rows_parse_args sees no legacy arguments,
# while the legacy parser sees no rows pair it would misread as unknown.
set -- "${ROWS_ARGV[@]}"
rows_parse_args "$@"
if [ "$_seen_rows_flag" = 1 ]; then WALL_BUDGET_S=1100; fi
set -- "${DEBUG_ARGV[@]}"

ONLY=""
LIST=0
CHECK_ANCHORS=0
while [ $# -gt 0 ]; do
  case "$1" in
    --only)
      if [ $# -lt 2 ]; then printf 'ERROR: --only requires an ERE value\n' >&2; exit 2; fi
      ONLY="$2"; shift 2
      ;;
    --list) LIST=1; shift ;;
    --check-anchors) CHECK_ANCHORS=1; shift ;;
    *) printf 'unknown argument: %s\n' "$1" >&2; exit 2 ;;
  esac
done
if [ "$_seen_rows_flag" = 1 ] && { [ -n "$ONLY" ] || [ "$LIST" = 1 ] || [ "$CHECK_ANCHORS" = 1 ]; }; then
  printf 'ERROR: --rows is mutually exclusive with --only, --list and --check-anchors (a debug-filtered arm is not authoritative coverage)\n' >&2
  exit 2
fi
ROWS_FLOOR_REACHED=0
rows_floor_guard() {
  if [ "$_seen_rows_flag" = 1 ] && [ "$ROWS_FLOOR_REACHED" != 1 ]; then
    printf '[FATAL] authoritative rows arm exited before rows_gate_floor completed — the arm cannot prove its declared coverage\n' >&2
    return 2
  fi
  return 0
}
rows_prefloor_exit_trap() {
  rc=$?
  rows_floor_guard || rc=2
  exit "$rc"
}
if [ "$_seen_rows_flag" = 1 ]; then
  trap rows_prefloor_exit_trap EXIT
fi

for t in python3 jq tar cmp diff timeout realpath; do
  command -v "$t" >/dev/null 2>&1 || { printf 'HALT: required tool missing: %s (a skipped mutation battery reads as a pass)\n' "$t"; exit 2; }
done
VITEST="$APP/node_modules/.bin/vitest"
[ -x "$VITEST" ] || { printf 'HALT: %s is missing; run npm ci in apps/web-platform first\n' "$VITEST"; exit 2; }

# Keep the sandbox inside the registered checkout: the orphan reaper only
# traverses unregistered immediate children of .worktrees, and the same mount
# preserves cp -al hardlinks.
SB="$(mktemp -d "$REPO/.approval-g1-mut.XXXXXXXX")" || exit 2
# Canonical assert_fixture_dir — byte-identical copy (fixture-scan.py requires the verbatim body).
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
assert_fixture_dir "$SB"
# shellcheck disable=SC2329 # invoked indirectly by the EXIT trap
cleanup() {
  rc=$?
  assert_fixture_dir "$SB"
  rm -rf "$SB"
  rows_floor_guard || rc=2
  exit "$rc"
}
trap cleanup EXIT

# ---------------------------------------------------------------------------------------------------------------------
# MUTANT TABLE (python; dumped to JSON). edit = E(anchor, replace, count=<exact occurrences>, nth=<replace only the nth>)
# M(id, file, edits, test_file, kill=[exact failing test-name substrings], equivalent=<reason>|None, residual=<reason>|None)
#   kill attribution is EXACT-COUNT by substring: a new test whose title EXTENDS an existing detector (": X" -> ": X after Y")
#   raises that row's control count and turns its kill MISATTRIBUTED. Re-grep every detector when adding a title (#12597).
# ---------------------------------------------------------------------------------------------------------------------
MUTANTS="$SB/mutants.json"
python3 - "$MUTANTS" <<'PYTBL'
import json, sys

def E(a, r, count=1, nth=None):
    return {"anchor": a, "replace": r, "count": count, "nth": nth}

TABLE = []
def M(id, file, edits, test, kill=None, equivalent=None, residual=None, blast=None):
    # blast = the largest failed/total fraction the row may legitimately cause (default 0.5, see the judge): a crash that
    # fails a whole file is never a kill, and a row whose designed detector is spread over most of the file says so here.
    TABLE.append({"id": id, "file": file, "edits": edits if isinstance(edits, list) else [edits],
                  "test": test, "kill": kill or [], "equivalent": equivalent, "residual": residual, "blast": blast})

GF = "server/approval/gate-flow.ts"
CANON = "server/approval/canonical.ts"
HK = "server/approval/hash-key.ts"  # #11637 PR-3b1 (F81): the pepper read and the HKDF derivation moved out of canonical.ts
SVC = "server/approval/service.ts"
WAIT = "server/approval/waiters.ts"
TOOLS = "server/approval/tools.ts"
GRANTS = "server/approval/grants.ts"
DECIDE = "server/approval/decide.ts"
REATT = "server/approval/reattach.ts"
FLAG = "server/approval/flag.ts"
SQL = "supabase/migrations/180_approval_request.sql"
PC = "server/permission-callback.ts"
WSH = "server/ws-handler.ts"
GHT = "server/github-tools.ts"
PUSH = "server/push-branch.ts"
PROBE = "scripts/dev-probe-approval-gate.ts"
GD = "server/approval/gate.ts"
KBS = "server/kb-share-tools.ts"
WSET = "server/workspace-settings-tools.ts"
ACC = "server/account-delete.ts"
CCP = "server/cc-github-push.ts"
CCD = "server/cc-dispatcher.ts"
WREF = "server/workflow-ref.ts"  # #14595
GRETRY = "server/github-retry.ts"
GAPI = "server/github-api.ts"
TRIG = "server/trigger-workflow.ts"
VMODEL = "server/approval/view-model.ts"
RENDER_TS = "server/approval/render.ts"
GAUTH = "server/git-auth.ts"
HENV = "server/git-hardened-env.ts"
ISOD = "server/git-isolated-push-dir.ts"
ISOL = "server/git-isolated-local.ts"  # the token-free isolated runner the commit check moved onto (#12600)
DISP = "server/git-isolated-dispose.ts"  # disposeIsolated, extracted from push-branch.ts (#12718)
WH = "server/approval/workspace-head.ts"
GHARD = "server/inngest/functions/_git-hardening.ts"
RPB = "server/resolve-protected-branches.ts"
VAK = "server/credential-broker/vend-audit-keys.ts"
ENVP = "server/git-env-paths.ts"  # the agent-writable roots, shared by both creators of a server-owned git directory (#14597)
PCOPY = "server/approved-push-copy.ts"  # #14597: the approved push's private store
PSTORE = "server/approved-push-store.ts"
PRUNS = "server/approved-push-runs.ts"
PREAP = "server/approved-push-reaper.ts"
SREG = "server/agent-session-registry.ts"
WSP = "server/workspace.ts"
INDEX = "server/index.ts"
CIDEP = "infra/ci-deploy.sh"
WMEM = "server/workspace-membership.ts"
CCGP = "server/cc-github-push.ts"
WRERR = "server/workspace-reap-error.ts"

T_GF = "test/approval/gate-flow.test.ts"
T_RES = "test/approval/gate-flow-resolver-snapshot.test.ts"
T_CAN = "test/approval/canonical.test.ts"
T_HK = "test/approval/hash-key.test.ts"
T_WAIT = "test/approval/waiters.test.ts"
T_SVC = "test/approval/service.test.ts"
T_MIG = "test/approval/migration-180-approval-request.test.ts"
T_TC = "test/approval/tools-census.test.ts"
T_RC = "test/approval/runner-census.test.ts"
T_FLAG = "test/approval/flag.test.ts"
T_DB = "test/approval/decide-boundary.test.ts"
T_REND = "test/approval/render.test.ts"
T_GRANTS = "test/approval/grants.test.ts"
T_WS = "test/server/ws-handler-approval.test.ts"
T_BA = "test/build-allowed-tools-census.test.ts"
T_CLOSED = "test/approval/migration-180-decide-closed.test.ts"
T_DENYP = "test/approval/gate-flow-grant-deny-paths.test.ts"
T_PUSHG = "test/github-tools-push-grant.test.ts"
T_PINNED = "test/push-branch-pinned.test.ts"
T_EXG = "test/approval/execution-grant-handlers.test.ts"
T_GD = "test/approval/gate-deps.test.ts"
T_SINK = "test/approval/approval-ops-real-sink.test.ts"
T_OPSINK = "test/approval/ops-sink.test.ts"
T_PAY = "test/approval/gate-flow-payload.test.ts"
T_BGR = "test/approval/builder-grants-required.test.ts"
T_PCGB = "test/approval/permission-callback-gated-branch.test.ts"
T_AD = "test/account-delete.test.ts"
T_CCP = "test/cc-github-push.test.ts"
T_RF = "test/cc-dispatcher-real-factory.test.ts"
T_HARD = "test/push-branch-hardened.test.ts"
T_GAH = "test/git-auth-hardened-env.test.ts"
T_CFC = "test/approval/cc-approval-fail-closed.test.ts"
T_GAU = "test/git-auth-hardened.test.ts"
T_ISO = "test/git-isolated-push-dir.test.ts"
T_WH = "test/approval/workspace-head.test.ts"
T_CSC = "test/server/inngest/cron-safe-commit.test.ts"
T_LPO = "test/approval/legacy-push-owner-fallback.test.ts"
T_SLOT = "test/approval/session-slot-reservation.test.ts"
T_CANV = "test/approval/canonical-vend.test.ts"
T_VAUD = "test/credential-broker/vend-audit.test.ts"
T_VDEC = "test/credential-broker/vend-decision.test.ts"
T_WREF = "test/workflow-ref.test.ts"
T_WG = "test/github-tools-workflow-grant.test.ts"
T_TW = "test/trigger-workflow.test.ts"
T_GAR = "test/github-api-retry.test.ts"
T_LAND = "test/approval/landing-page.test.tsx"
T_REATT = "test/approval/reattach-redaction.test.ts"
T_PCOPY = "test/approved-push-copy.test.ts"
T_PSTORE = "test/approved-push-store.test.ts"
T_PRUNS = "test/approved-push-runs.test.ts"
T_PREAP = "test/approved-push-reaper.test.ts"
T_CKPT = "test/cc-dispatcher-checkpoint-on-disconnect.test.ts"
T_MEMB = "test/abort-workspace-member-sessions.test.ts"
T_INDEX = "test/server-index-boot-pin-line.test.ts"
T_WTA = "test/workspace-tenant-artifacts-reap.test.ts"
T_PREM = "test/approved-push-remove.test.ts"
T_PSITES = "test/census-git-push-sites.test.ts"
T_MRPC = "test/server/member-rpc-caller-override-wrapper.test.ts"
T_TOWN = "test/server/transfer-ownership-wrapper.test.ts"
T_CIPAR = "test/ci-deploy-marker-literal-parity.test.ts"
STATIC = "static:probe"

# Test-name fragments reused by several rows.
K_CONS = "the single atomic UPDATE has EXACTLY the expected conjunct set and SET clause, no OR, no bare true"
K_REASON = "the reason lookup reports the principal-change codes after expiry and before the bind mismatches"
K_DECIDE_CLEAN = "is tokenized-clean: Owner check before the row lock with one error for missing and non-owner, expiry above the decided blocks, closed on the pending path only"
K_REVOKE = "revokes an approved row through the deny decision and records who and when"
K_MACHINE = "encodes exactly the TypeScript status machine"
KEYUNAV = ["the hash key is a fail-closed dependency an unset pepper denies with the unavailable text, reports its OWN approval-key-unavailable op with the code, and creates nothing"]
K_CAPS = "caps pending requests (5 per conversation AP429, 20 per workspace AP430) only for a new request, before the INSERT"

# ---- 1. SQL consume predicate and decide_approval (tokenized offline backstop; S1-S10 representatives) ----------------
CONS = ("  UPDATE public.approval_request\n     SET status = 'consumed', consumed_at = now()\n   WHERE id = p_id\n     AND status = 'approved'\n"
        "     AND expires_at > now()\n     AND action_sha256 = p_hash\n     AND conversation_id = p_conversation\n"
        "     AND public.is_workspace_owner(workspace_id, decided_by)\n     AND public.is_workspace_member(workspace_id, requested_by_user_id)\n"
        "  RETURNING id INTO v_id;")
def cons(f):
    out = f(CONS)
    assert out != CONS
    return E(CONS, out)
def drop(line):
    return lambda s: s.replace(line, "")

M("G1-1a-sql-drop-hash-conjunct", SQL, cons(drop("     AND action_sha256 = p_hash\n")), T_MIG, [K_CONS])
M("G1-1b-sql-drop-conversation-conjunct", SQL, cons(drop("     AND conversation_id = p_conversation\n")), T_MIG, [K_CONS])
M("G1-2a-sql-consume-accepts-expired", SQL, cons(drop("     AND expires_at > now()\n")), T_MIG, [K_CONS])
M("G1-3a-sql-consume-not-single-use", SQL, cons(lambda s: s.replace("SET status = 'consumed', consumed_at = now()", "SET consumed_at = now()")), T_MIG, [K_CONS])
M("G1-3b-sql-consume-without-approved-conjunct", SQL, cons(drop("     AND status = 'approved'\n")), T_MIG, [K_CONS])
M("G1-3e-sql-consume-without-decider-owner-recheck", SQL, cons(drop("     AND public.is_workspace_owner(workspace_id, decided_by)\n")), T_MIG, [K_CONS])
M("G1-3f-sql-consume-without-requester-member-recheck", SQL, cons(drop("     AND public.is_workspace_member(workspace_id, requested_by_user_id)\n")), T_MIG, [K_CONS])
M("G1-S1-sql-hash-or-true", SQL, cons(lambda s: s.replace("AND action_sha256 = p_hash", "AND (action_sha256 = p_hash OR true)")), T_MIG, [K_CONS])
M("G1-S2-sql-status-or-pending", SQL, cons(lambda s: s.replace("     AND status = 'approved'\n", "     AND status = 'approved' OR status = 'pending'\n")), T_MIG, [K_CONS])
M("G1-S3-sql-expiry-window-widened", SQL, cons(lambda s: s.replace("expires_at > now()", "expires_at > now() - interval '1000 years'")), T_MIG, [K_CONS])
M("G1-S4-sql-hash-conjunct-commented-out", SQL, cons(lambda s: s.replace("     AND action_sha256 = p_hash\n", "     AND true -- action_sha256 = p_hash\n")), T_MIG, [K_CONS])
M("G1-S4b-sql-conversation-conjunct-block-commented", SQL, cons(lambda s: s.replace("     AND conversation_id = p_conversation\n", "     AND true /* conversation_id = p_conversation */\n")), T_MIG, [K_CONS])
M("G1-S10-sql-where-id-or-true", SQL, cons(lambda s: s.replace("WHERE id = p_id", "WHERE (id = p_id OR true)")), T_MIG, [K_CONS])
M("G1-3g-sql-reason-drops-decider-arm", SQL, E("    WHEN NOT COALESCE(public.is_workspace_owner(v_row.workspace_id, v_row.decided_by), false) THEN 'decider_not_owner'\n", ""), T_MIG, [K_REASON])
M("G1-N6-sql-status-read-widened", SQL, E("SELECT * INTO v_row FROM public.approval_request WHERE id = p_id;\n  IF NOT FOUND THEN\n    RETURN NULL;", "SELECT * INTO v_row FROM public.approval_request WHERE (id = p_id OR true);\n  IF NOT FOUND THEN\n    RETURN NULL;"), T_MIG, ["get_approval_status reports the row's own status, never a literal"])
M("G1-N7-sql-consume-reason-lookup-widened", SQL, E("SELECT * INTO v_row FROM public.approval_request WHERE id = p_id;\n  v_reason := CASE", "SELECT * INTO v_row FROM public.approval_request WHERE (id = p_id OR true);\n  v_reason := CASE"), T_MIG, ["consume releases ONLY on the matched UPDATE (IF v_id IS NOT NULL ... 'consumed', true) and every other path ends in 'consumed', false"])
M("G1-2b-sql-decide-accepts-overdue", SQL, E("  IF v_row.status IN ('pending', 'approved') AND v_row.expires_at <= now() THEN", "  IF FALSE THEN"), T_MIG, [K_DECIDE_CLEAN])
M("G1-2c-sql-create-keeps-overdue-live-row", SQL, E("       AND status IN ('pending', 'approved')\n       AND expires_at <= now()\n    RETURNING id, workspace_id", "       AND status IN ('pending', 'approved')\n    RETURNING id, workspace_id"), T_MIG, ["expires an overdue live row for the same action before inserting"])
M("G1-3c-sql-hash-column-not-write-once", SQL, E("     OR NEW.action_sha256 IS DISTINCT FROM OLD.action_sha256\n", ""), T_MIG, ["makes the identity, decision and revoke columns write-once"])
M("G1-3d-sql-status-machine-reopens-consumed", SQL, E("       ('approved', 'consumed'),\n", "       ('approved', 'consumed'),\n       ('consumed', 'approved'),\n"), T_MIG, [K_MACHINE])
M("G1-4-sql-decide-without-owner-check", SQL, E("  v_ok := FOUND AND COALESCE(public.is_workspace_owner(v_ws, auth.uid()), false);", "  v_ok := FOUND;"), T_MIG, [K_DECIDE_CLEAN])
M("G1-4b-sql-decide-owner-polarity-inverted", SQL, E("  v_ok := FOUND AND COALESCE(public.is_workspace_owner(v_ws, auth.uid()), false);", "  v_ok := FOUND AND NOT COALESCE(public.is_workspace_owner(v_ws, auth.uid()), false);"), T_MIG, [K_DECIDE_CLEAN])
K_CLOSED = "reads the archived state of the request's own conversation and refuses a missing or archived one before any pending write"
M("G1-9-sql-decide-ignores-archived-conversation", SQL, E("  SELECT (c.archived_at IS NOT NULL) INTO v_closed", "  SELECT false INTO v_closed"), T_CLOSED, [K_CLOSED], blast=0.6)
M("G1-9b-sql-decide-closed-flag-never-refuses", SQL, E("  IF NOT FOUND OR v_closed THEN", "  IF NOT FOUND THEN"), T_CLOSED, [K_CLOSED])
# Revoke (CTO ruling 2): the approved -> rejected edge in the trigger, the decide deny branch, and the TypeScript machine.
M("G1-RV1-sql-trigger-drops-the-revoke-edge", SQL, E("       ('approved', 'expired'),\n       ('approved', 'rejected')\n", "       ('approved', 'expired')\n"), T_MIG, [K_MACHINE])
M("G1-RV2-sql-decide-deny-no-longer-revokes", SQL, E("       SET status = 'rejected', revoked_at = now(), revoked_by = auth.uid()\n", "       SET status = 'approved', revoked_at = now(), revoked_by = auth.uid()\n"), T_MIG, [K_REVOKE])
M("G1-RV3-ts-machine-drops-the-revoke-edge", SVC, E('  ["approved", "rejected"],\n', ""), T_SVC, ["allows exactly pending->approved|rejected|expired, approved->consumed|expired and the Owner revoke approved->rejected"])
M("G1-RV4-decide-outcome-revoked-unknown", DECIDE, E('"conflict", "revoked", "expired"', '"conflict", "expired"'), T_SVC, ["maps every outcome and keeps the not-authorised error distinct"])
# #11637 PR-3a: migration 198 replaced decide_approval, create_approval_request and the guard, and added
# create_vend_approval_request; the live functions are 198's. Each row mutates 198 and is killed by the 198 shape test,
# which holds 198's bodies equal to 180's plus the reviewed edits (198-body-edits.ts) and pins the CHECK and grants.
# Guards 1-2 of the PR-3a plan (CTO F27). The SQL behaviour itself is proven live in
# test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts (rls-authz-fuzz.yml), which no battery can run.
M198 = "supabase/migrations/198_approval_request_vend_surfaces.sql"
T_198 = "test/supabase-migrations/198-approval-request-vend-surfaces.test.ts"
K198_DECIDE = "body: decide_approval"
K198_CREATE = "body: create_approval_request"
K198_VEND = "body: create_vend_approval_request"
K198_GUARD = "body: approval_request_guard"
K198_CHECK = "exactly one vend shown-hash CHECK, with the IS NOT NULL conjunct"
M("G198-4-decide-without-owner-check", M198, E("  v_ok := FOUND AND COALESCE(public.is_workspace_owner(v_ws, auth.uid()), false);", "  v_ok := FOUND;"), T_198, [K198_DECIDE])
M("G198-4b-decide-owner-polarity-inverted", M198, E("  v_ok := FOUND AND COALESCE(public.is_workspace_owner(v_ws, auth.uid()), false);", "  v_ok := FOUND AND NOT COALESCE(public.is_workspace_owner(v_ws, auth.uid()), false);"), T_198, [K198_DECIDE])
M("G198-2b-decide-accepts-overdue", M198, E("  IF v_row.status IN ('pending', 'approved') AND v_row.expires_at <= now() THEN", "  IF FALSE THEN"), T_198, [K198_DECIDE])
M("G198-9b-decide-closed-flag-never-refuses", M198, E("  IF NOT FOUND OR v_closed THEN", "  IF NOT FOUND THEN"), T_198, [K198_DECIDE])
M("G198-RV2-decide-deny-no-longer-revokes", M198, E("       SET status = 'rejected', revoked_at = now(), revoked_by = auth.uid()\n", "       SET status = 'approved', revoked_at = now(), revoked_by = auth.uid()\n"), T_198, [K198_DECIDE])
M("G198-CAP1-tool-call-conversation-cap-dropped", M198, E("AND tool_name <> 'mcp__soleur_platform__credential_vend') >= 5 THEN", "AND tool_name <> 'mcp__soleur_platform__credential_vend') >= 500 THEN"), T_198, [K198_CREATE])
M("G198-CAP2-tool-call-workspace-cap-dropped", M198, E("AND tool_name <> 'mcp__soleur_platform__credential_vend') >= 20 THEN", "AND tool_name <> 'mcp__soleur_platform__credential_vend') >= 2000 THEN"), T_198, [K198_CREATE])
M("G198-CAP3-vend-conversation-cap-dropped", M198, E("AND tool_name = 'mcp__soleur_platform__credential_vend') >= 5 THEN", "AND tool_name = 'mcp__soleur_platform__credential_vend') >= 500 THEN"), T_198, [K198_VEND])
M("G198-CAP4-caps-not-per-class", M198, E("           AND tool_name <> 'mcp__soleur_platform__credential_vend') >= 5 THEN", "           AND true) >= 5 THEN"), T_198, [K198_CREATE])
M("G198-N1-notify-window-slides-again", M198, E("       AND x.notify_sent_at > now() - interval '10 minutes'", "       AND x.created_at > now() - interval '10 minutes'", count=2, nth=1), T_198, [K198_CREATE])
M("G198-N2-notify-sent-at-not-write-once", M198, E("     OR NEW.notify_sent_at IS DISTINCT FROM OLD.notify_sent_at THEN", "     THEN"), T_198, [K198_GUARD])
M("G198-ST1-deny-window-from-decided-at", M198, E("       AND COALESCE(revoked_at, decided_at) > now() - interval '3600 seconds';", "       AND COALESCE(decided_at, revoked_at) > now() - interval '3600 seconds';", count=2, nth=1), T_198, [K198_VEND])
M("G198-ST2-deny-stickiness-dropped", M198, E("    IF v_denied_at IS NOT NULL THEN\n      RAISE EXCEPTION 'approval: this action was denied recently' USING ERRCODE = 'AP431',", "    IF false THEN\n      RAISE EXCEPTION 'approval: this action was denied recently' USING ERRCODE = 'AP431',", count=2, nth=1), T_198, [K198_VEND])
# CTO F55: the re-check after the INSERT (a deny that committed while the INSERT waited); CTO F57: the lift instant and the
# previous status the caller reads.
M("G198-ST3-deny-recheck-after-insert-dropped", M198, E("    IF v_denied_at IS NOT NULL THEN\n      RAISE EXCEPTION 'approval: this action was denied recently' USING ERRCODE = 'AP431',", "    IF false THEN\n      RAISE EXCEPTION 'approval: this action was denied recently' USING ERRCODE = 'AP431',", count=2, nth=2), T_198, [K198_VEND, "create_vend_approval_request re-checks the deny block AFTER its INSERT"])
M("G198-ST4-lift-hint-not-utc", M198, E("HINT = to_char((v_denied_at + interval '3600 seconds') AT TIME ZONE 'UTC',", "HINT = to_char((v_denied_at + interval '3600 seconds'),", count=2, nth=1), T_198, [K198_VEND])
M("G198-PS1-previous-status-dropped", M198, E("'previous_status', v_prev);", "'previous_status', NULL);"), T_198, [K198_VEND, "create_vend_approval_request re-checks the deny block AFTER its INSERT, and returns previous_status"])
M("G198-TTL-vend-ttl-widened", M198, E("     'pending', now() + interval '3600 seconds'", "     'pending', now() + interval '86400 seconds'"), T_198, [K198_VEND])
# Guard 1 (vend approve requires the shown hash)
M("G198-G1-1-vend-check-dropped", M198, E("""ALTER TABLE public.approval_request
  ADD CONSTRAINT approval_request_vend_shown_hash_check
  CHECK (tool_name <> 'mcp__soleur_platform__credential_vend'
         OR status NOT IN ('approved', 'consumed')
         OR (shown_action_sha256 IS NOT NULL AND shown_action_sha256 = action_sha256))
  NOT VALID;
""", ""), T_198, [K198_CHECK])
M("G198-G1-6-vend-check-not-null-conjunct-dropped", M198, E("         OR (shown_action_sha256 IS NOT NULL AND shown_action_sha256 = action_sha256))\n  NOT VALID;", "         OR (shown_action_sha256 = action_sha256))\n  NOT VALID;"), T_198, [K198_CHECK])
M("G198-G1-2-decide-skips-hash-comparison", M198, E("     AND (p_shown_action_sha256 IS NULL OR p_shown_action_sha256 <> v_row.action_sha256) THEN", "     AND false THEN"), T_198, [K198_DECIDE])
M("G198-G1-2b-decide-accepts-missing-hash", M198, E("     AND (p_shown_action_sha256 IS NULL OR p_shown_action_sha256 <> v_row.action_sha256) THEN", "     AND (p_shown_action_sha256 <> v_row.action_sha256) THEN"), T_198, [K198_DECIDE])
M("G198-G1-4c-shown-hash-in-identity-list", M198, E("     OR NEW.notify_sent_at IS DISTINCT FROM OLD.notify_sent_at THEN", "     OR NEW.notify_sent_at IS DISTINCT FROM OLD.notify_sent_at\n     OR NEW.shown_action_sha256 IS DISTINCT FROM OLD.shown_action_sha256 THEN"), T_198, [K198_GUARD])
M("G198-G1-7-guard-lets-non-vend-set-shown-hash", M198, E("          OR NEW.tool_name <> 'mcp__soleur_platform__credential_vend') THEN", "          ) THEN"), T_198, [K198_GUARD])
# Guard 2 (vend rows are created only by the vend RPC)
M("G198-G2-1-create-accepts-vend", M198, E("""  IF p_tool_name = 'mcp__soleur_platform__credential_vend' THEN
    RAISE EXCEPTION 'approval: credential vend requests are created by create_vend_approval_request' USING ERRCODE = '22023';
  END IF;
""", ""), T_198, [K198_CREATE])
M("G198-G2-2-vend-rpc-granted-to-authenticated", M198, E("GRANT EXECUTE ON FUNCTION public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)\n  TO service_role;", "GRANT EXECUTE ON FUNCTION public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)\n  TO service_role, authenticated;"), T_198, ["create_vend_approval_request: definer, search_path pinned to public, pg_temp, service_role only, no tool-name argument (CTO F56)"])
# CTO F56: the vend RPC takes no tool name and writes the vend name itself; the mutant writes another class's name.
M("G198-G2-3-vend-rpc-inserts-another-name", M198, E("(p_workspace_id, p_requested_by, p_conversation_id, 'mcp__soleur_platform__credential_vend', p_action_sha256, p_canonical_action,", "(p_workspace_id, p_requested_by, p_conversation_id, 'mcp__soleur_platform__send_email', p_action_sha256, p_canonical_action,"), T_198, [K198_VEND, "no tool-name argument (CTO F56)"])
# #11534 (task 8.1 of #11637): migration 199 replaced anonymise_approval_request so it returns the DISTINCT rows it touched.
# Each row mutates 199 and is killed by the 199 shape test, which holds 199's body equal to 180's plus the reviewed edits
# (199-body-edits.ts). Anchored on the condition with the effect (learning 2026-12-07). The behaviour (return 4 / 1 / 0,
# and the unchanged erasure) is proven live by rls-fuzz F1-F3 in approval-request-vend-surfaces.integration.test.ts,
# which no battery can run.
M199 = "supabase/migrations/199_approval_request_anonymise_count.sql"
T_199 = "test/supabase-migrations/199-approval-request-anonymise-count.test.ts"
K199_BODY = "applying the edit list to 180's body gives 199's body byte-for-byte"
M("G199-1-count-adds-deleted-rows-twice", M199, E("    RETURN affected - v_overlap + deleted;\n", "    RETURN affected + deleted;\n"), T_199, [K199_BODY, "subtracted only inside the memberless branch"])
M("G199-2-overlap-filter-dropped", M199, E("  SELECT count(*), count(*) FILTER (WHERE workspace_id = p_user_id)\n", "  SELECT count(*), count(*)\n"), T_199, [K199_BODY])
M("G199-3-overlap-subtracted-outside-the-memberless-branch", M199, E("  END IF;\n\n  RETURN affected;\n", "  END IF;\n\n  RETURN affected - v_overlap;\n"), T_199, [K199_BODY])
M("G199-4-scrub-update-matches-nothing", M199, E("     WHERE requested_by_user_id = p_user_id\n        OR decided_by = p_user_id\n        OR revoked_by = p_user_id\n    RETURNING workspace_id\n", "     WHERE false\n    RETURNING workspace_id\n"), T_199, [K199_BODY])
M("G199-5-memberless-delete-removed", M199, E("    DELETE FROM public.approval_request WHERE workspace_id = p_user_id;\n", ""), T_199, [K199_BODY, "keeps the substrings verify/180 checks on every release"])
# verify/199's ordered LIKE is the live-catalog pin of the fix; dropping it leaves only the NOT LIKE, which 180's body also
# fails but a body with neither form (a zero return) passes. Killed by the 199 test's verify block, anchored on the pattern.
V199 = "supabase/verify/199_approval_request_anonymise_count.sql"
M("G199-6-verify-ordered-like-removed", V199, E("prosrc LIKE '%count(*) FILTER (WHERE workspace_id = p_user_id)%INTO affected, v_overlap%IF NOT EXISTS%RETURN affected - v_overlap + deleted;%END IF;%RETURN affected;%'\n                         AND prosrc NOT LIKE", "prosrc NOT LIKE"), T_199, ["two rows: presence through to_regprocedure, and the fix in the live prosrc"])
# AC-A16 (#11534): the one approval RPC adapter. Both mutants keep the type and the call shape; the unit test sees them.
RPCC = "server/approval/rpc-client.ts"
T_RPCC = "test/approval/rpc-client.test.ts"
M("G1-RPC1-adapter-detaches-rpc-from-its-client", RPCC, E("  return { rpc: (fn, args) => client.rpc(fn, args) };", "  const { rpc } = client;\n  return { rpc: (fn, args) => rpc(fn, args) };"), T_RPCC, ["calls rpc as a method of the client"])
M("G1-RPC2-adapter-drops-the-arguments", RPCC, E("  return { rpc: (fn, args) => client.rpc(fn, args) };", "  return { rpc: (fn, _args) => client.rpc(fn) };"), T_RPCC, ["forwards the name and the arguments exactly"])
# Pending caps (CTO ruling 4)
M("G1-CAP1-sql-conversation-cap-dropped", SQL, E("""    IF (SELECT count(*) FROM public.approval_request
         WHERE conversation_id = p_conversation_id AND status = 'pending' AND expires_at > now()) >= 5 THEN
      RAISE EXCEPTION 'approval: too many pending requests' USING ERRCODE = 'AP429';
    END IF;
""", ""), T_MIG, [K_CAPS])
M("G1-CAP2-sql-workspace-cap-dropped", SQL, E("""    IF (SELECT count(*) FROM public.approval_request
         WHERE workspace_id = p_workspace_id AND status = 'pending' AND expires_at > now()) >= 20 THEN
      RAISE EXCEPTION 'approval: too many pending requests' USING ERRCODE = 'AP430';
    END IF;
""", ""), T_MIG, [K_CAPS])
M("G1-CAP3-service-cap-code-not-mapped", SVC, E('if (code === "AP429" || code === "AP430" || code === "AP432") throw new ApprovalCapReachedError("create_approval_request", code);\n', ""), T_SVC, ["maps the pending-cap SQLSTATEs to a typed ApprovalCapReachedError (AP429 conversation, AP430 workspace, AP432 requester)"])
M("G1-CAP4-gate-cap-reached-allows", GF, E('a.logDecision(a.toolName, "deny", "too many pending approval requests");\n        return deny(APPROVAL_TOO_MANY_PENDING_DENY);', 'a.logDecision(a.toolName, "deny", "too many pending approval requests");\n        return a.allow(snapshot);'), T_GF, ["pending caps AP429 -> static too-many-pending deny", "pending caps AP430 -> static too-many-pending deny", "pending caps AP432 -> static too-many-pending deny"])
# #12657 (#11534 Guard 1): the session slot is reserved before `submit` and given back exactly once (PC3-PC6 are the callback half).
M("G1-CAP5-full-session-slot-ignored", GF, E("if (!a.reserveSlot()) {", "if (!a.reserveSlot() && false) {"), T_SLOT, ["resumed in one tick: one submits and the other is refused before submit"])
M("G1-CAP6-role-read-unbounded", GF, E("const read = await boundedByAbort(() => a.approval.viewerRole(), signal, a.approval.readDeadlineMs ?? GATE_READ_DEADLINE_MS);", "const read = { kind: \"ok\", value: await a.approval.viewerRole() } as Bounded<\"owner\" | \"member\">;"), T_SLOT, ["a role read that never settles: the card goes out read-only and the timeout is reported", "an abort during the role read denies, reports no role failure and frees the slot", "the role read before the card is bounded the default deadline is 5 s"])
M("G1-CAP7-first-cap-check-ignores-reservations", PC, E("        if (openGates() >= MAX_PENDING_GATES) {\n          log.warn(", "        if (pendingGates >= MAX_PENDING_GATES) {\n          log.warn("), T_SLOT, ["four held and one parked in submit: a gated call outside the approval flow is refused with no card"])

# ---- 2. Canonical object and keyed hash (the hashed bytes are the executed bytes) ----------------------------------------
M("G1-C1-canonicalize-without-sorting", CANON, E("for (const k of Object.keys(value as object).sort())", "for (const k of Object.keys(value as object))"), T_CAN, ["sorts keys recursively and is stable across key order"])
M("G1-C2-hash-drops-tool-name", CANON, E("    tool_name: input.toolName,\n", ""), T_CAN, ["hashes a real canonicalised action to the externally computed HMAC, and NOT to the unkeyed sha256"])
M("G1-C3-hash-drops-conversation", CANON, E("    conversation_id: input.conversationId,\n", ""), T_CAN, ["binds the tool name, the workspace and the conversation into the hash"])
M("G1-C4-hash-drops-workspace", CANON, E("    workspace_id: input.workspaceId,\n", ""), T_CAN, ["binds the tool name, the workspace and the conversation into the hash"])
M("G1-C5-strings-are-trimmed", CANON, E('    case "string":\n    case "boolean":\n      return value;', '    case "string":\n      return value.trim();\n    case "boolean":\n      return value;'), T_CAN, ["does not trim: surrounding whitespace is part of the action and of the hash"])
M("G1-C6-default-not-applied", CANON, E('force: z.boolean().default(false)', 'force: z.boolean().optional()'), T_CAN, ["github_push_branch treats a zod default and its omission as the same action", "handlerArgsKey (execution-grant key a tool handler can recompute) applies the same zod defaults as the gate"])
M("G1-C7-server-derived-optional", CANON, E('if (!parsedServer.success) throw new ApprovalCanonicalError("invalid_server_derived");', 'if (!parsedServer.success) server = {};\n    else'), T_CAN, ["refuses to canonicalize without every server-derived field"])
M("G1-C8-hash-accepts-non-uuid-binding", CANON, E("if (!isUuid(input.workspaceId) || !isUuid(input.conversationId)) {", "if (false) {"), T_CAN, ["rejects ids that are not UUID-shaped"])
M("G1-C9-non-finite-number-hashed", CANON, E('if (!Number.isFinite(value)) throw new ApprovalCanonicalError("not_canonical");\n      return value;', "return value;"), T_CAN, ["rejects values that have no canonical form instead of coercing them"])
M("G1-C10-reply-recipient-unbound", CANON, E("server: z.object({ recipient: nonEmpty }),", "server: null,"), T_CAN, ["email_reply binds the server-derived recipient that is absent from the model input"])
M("G1-C11-pushed-commit-unbound", CANON, E("pushed commits.\n    server: z.object({ repo: nonEmpty, headSha: sha }),", "pushed commits.\n    server: z.object({ repo: nonEmpty }),"), T_CAN, ["github_push_branch is versioned and carries every input and server-derived field"])
M("G1-C12-reply-to-field-stripped", CANON, E("      replyTo: z.string().max(SEND.replyTo).optional(),\n", ""), T_CAN, ["email_send is versioned and carries every input and server-derived field"])
M("G1-C13-hash-ignores-action-tool-mismatch", CANON, E("if (input.toolName !== input.action.tool || !isHashableAction(input.action)) {", "if (!isHashableAction(input.action)) {"), T_CAN, ["rejects a tool name that is not the action's tool"])
M("G1-C14-canonical-cap-dropped", CANON, E("replyTo: z.string().max(SEND.replyTo).optional(),", "replyTo: z.string().optional(),"), T_CAN, ["cap + 1 is refused as invalid_input"])
# Keyed hash (CTO ruling 5): the fail-closed key dependency. #11637 PR-3b1 (F76, F81): the pepper read, the HKDF derivation and the
# env-default hmacActionText live in hash-key.ts; canonical.ts keeps the HMAC construction (hmacActionTextWithKey) under an injected key.
M("G1-K1-unset-pepper-falls-back-to-unkeyed-hash", HK, [
    E('import { hkdfSync } from "node:crypto";', 'import { createHash, hkdfSync } from "node:crypto";'),
    E('  return hmacActionTextWithKey(text, deriveApprovalHashKey(pepper));',
      '  if (!(pepper ?? process.env.SENTRY_USERID_PEPPER)) return createHash("sha256").update(text, "utf8").digest("hex");\n  return hmacActionTextWithKey(text, deriveApprovalHashKey(pepper));')],
  T_CAN, ["FAILS CLOSED when the pepper is unset or empty: key_unavailable, never an unkeyed hash"])
M("G1-K2-key-unavailable-not-raised", HK, E('if (!pepper) throw new ApprovalCanonicalError("key_unavailable");', 'if (!pepper) pepper = "unset";'), T_CAN, ["FAILS CLOSED when the pepper is unset or empty: key_unavailable, never an unkeyed hash"])
M("G1-K3-hash-is-the-unkeyed-sha256", CANON, [
    E('import { createHmac } from "node:crypto";', 'import { createHash, createHmac } from "node:crypto";'),
    E('  return createHmac("sha256", key).update(text, "utf8").digest("hex");', '  void createHmac;\n  return createHash("sha256").update(text, "utf8").digest("hex");')],
  T_CAN, ["hashes a real canonicalised action to the externally computed HMAC, and NOT to the unkeyed sha256"])
M("G1-K4-key-domain-separation-changed", HK, E('const HASH_KEY_INFO = "soleur:approval-request:action-sha256:v1";', 'const HASH_KEY_INFO = "soleur:approval-request:action-sha256:v2";'), T_CAN, ["derives the key by HKDF-SHA256 from the pepper (known answer)"])
M("G1-K5-gate-key-failure-is-not-a-deny", GF, E('      a.logDecision(a.toolName, "deny", "approval bind failed");\n      return deny(APPROVAL_UNAVAILABLE_DENY);\n    }\n    if (aborted()) return denyAborted();', '      a.logDecision(a.toolName, "deny", "approval bind failed");\n      return a.allow(snapshot);\n    }\n    if (aborted()) return denyAborted();'), T_GF, KEYUNAV)
# PR-3b1: the pepper is tiled to 32 bytes, so the injected-key length check (G1-K9) does not fail every hash first; the KAT is the detector.
M("G1-K6-hkdf-derivation-skipped-pepper-used-as-the-key", HK, E('return Buffer.from(hkdfSync("sha256", Buffer.from(pepper, "utf8"), Buffer.alloc(0), HASH_KEY_INFO, 32));', 'void hkdfSync;\n  return Buffer.alloc(32, Buffer.from(pepper, "utf8"));'), T_CAN, ["derives the key by HKDF-SHA256 from the pepper (known answer)"])
M("G1-K7-hkdf-unset-pepper-derives-an-empty-key", HK, E('if (!pepper) throw new ApprovalCanonicalError("key_unavailable");', 'if (!pepper) return Buffer.alloc(0);'), T_CAN, ["FAILS CLOSED when the pepper is unset or empty: key_unavailable, never an unkeyed hash"])
M("G1-K8-key-unavailable-reported-under-the-shared-gate-failure-op", GF, E('reportApprovalOp("keyUnavailable", null, { ...op, extra: { code } });', 'reportApprovalOp("gateFailed", null, { ...op, extra: { code } });'), T_GF, KEYUNAV)
# #11637 PR-3b1 (F76): the injected key must be exactly 32 bytes; a short or long key is key_unavailable, never a hash.
M("G1-K9-injected-key-length-unchecked", CANON, E('if (!Buffer.isBuffer(key) || key.length !== ACTION_HASH_KEY_BYTES || key.every((b) => b === 0)) throw new ApprovalCanonicalError("key_unavailable");', 'if (!Buffer.isBuffer(key) || key.every((b) => b === 0)) throw new ApprovalCanonicalError("key_unavailable");'), T_HK, ["-byte non-zero key throws key_unavailable (length check)"])
# Review of #13848 (CTO R4): an all-zero 32-byte key is no derived key; it is key_unavailable, never a hash.
M("G1-K10-injected-all-zero-key-accepted", CANON, E('if (!Buffer.isBuffer(key) || key.length !== ACTION_HASH_KEY_BYTES || key.every((b) => b === 0)) throw new ApprovalCanonicalError("key_unavailable");', 'if (!Buffer.isBuffer(key) || key.length !== ACTION_HASH_KEY_BYTES) throw new ApprovalCanonicalError("key_unavailable");'), T_HK, ["an all-zero 32-byte key throws key_unavailable; one non-zero byte hashes"])
# #11637 PR-3a task 5.3 (plan item 9, AC-A13): the vend builder's refusals (canonical-vend.test.ts), the audit validator's
# outcome rule and hash anchors (vend-audit.test.ts) and the closed RPC-code list (vend-decision.test.ts). Each refusal row in
# those files sits beside a must-pass control. CTO F52 replaced the generic REST path and query validators with the
# VEND_REST_ENDPOINTS allowlist: their rows (G1-CV5..CV9, G1-CV15) are retired with the code, and G1-CV16..CV22 guard the table.
K_PUSHOPT = ["a push option with a space throws", "a push option with a non-ASCII letter throws", "a push option with a DEL byte throws"]
M("G1-CV1-push-option-not-printable", CANON, E("push_options: z.array(printable(256)).max(16),", "push_options: z.array(z.string().max(256)).max(16),"), T_CANV, K_PUSHOPT)
M("G1-CV2-owner-cap-raised-to-40", CANON, E("(?:[a-z0-9-]{0,38})", "(?:[a-z0-9-]{0,39})"), T_CANV, ["an owner of 40 characters throws in both kinds (GitHub's maximum is 39)"])
M("G1-CV3-owner-half-accepts-uppercase", CANON, E("/^[a-z0-9](?:[a-z0-9-]{0,38})\\/", "/^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,38})\\/"), T_CANV, ["an uppercase letter in the owner half throws in both kinds", 'a repository "Example-Org/example-repo" throws in both kinds'])
M("G1-CV4-name-half-accepts-uppercase", CANON, E("[a-z0-9._-]{1,100}$/", "[a-zA-Z0-9._-]{1,100}$/"), T_CANV, ["an uppercase letter in the name half throws in both kinds"])
# CTO F52: the vend REST allowlist (canonical.ts VEND_REST_ENDPOINTS). Each widening is killed by a must-refuse row of
# canonical-vend.test.ts that sits beside the "rest: must-pass endpoint" rows.
M("G1-CV16-rest-endpoint-table-widened", CANON, E('  { method: "POST", path: "/repos/{repo}/pulls" },', '  { method: "POST", path: "/repos/{repo}/pulls" },\n  { method: "POST", path: "/repos/{repo}/issues" },'), T_CANV, ["rest: a path that is the issues collection throws"])
M("G1-CV17-rest-path-prefix-match", CANON, E('new RegExp(`^${parts.join("")}$`)', 'new RegExp(`^${parts.join("")}`)'), T_CANV, ["rest: a path that is a trailing slash throws", "rest: a path that is a trailing slash after comments throws"])
M("G1-CV18-rest-accepts-put", CANON, E("e.method === method", '(e.method === method || method === "PUT")'), T_CANV, ["rest: the method PUT throws"])
M("G1-CV19-rest-accepts-a-non-empty-query", CANON, E('query: z.literal(""),', "query: z.string(),"), T_CANV, ["rest: the non-empty query "])
M("G1-CV20-rest-accepts-the-uploads-host", CANON, E('host: z.literal("api.github.com"),', 'host: z.enum(["api.github.com", "uploads.github.com"]),'), T_CANV, ["rest: the uploads host throws", "uploads.github.com: git-push false, rest false"])
M("G1-CV21-rest-issue-number-accepts-zero", CANON, E('"[1-9][0-9]{0,9}"', '"[0-9]{1,10}"'), T_CANV, ["rest: a path that is issue 0 throws", "rest: a path that is an issue number with a leading zero throws"])
M("G1-CV22-rest-path-not-bound-to-the-repository", CANON, E("escapeRegExp(repository)", '"[a-z0-9-]+/[a-z0-9._-]+"'), T_CANV, ["rest: a path that is another repository throws", "rest: a path that is a repository that starts the same throws", "rest: a path that is the pulls of a sibling repository throws"])
M("G1-CV23-rest-repository-not-escaped", CANON, E('p === "{repo}" ? escapeRegExp(repository) :', 'p === "{repo}" ? repository :'), T_CANV, ["rest: a path that is a dotted repository with the dot swapped throws"])
# #13872, #13946 (T16): the body rules of a REST write. Each mutant ACCEPTS what the rule refuses, so a kill shows that the rule
# holds, not that the code threw; CV26 and VRB1 need two edits for that.
M("G1-CV24-rest-body-not-tied-to-its-hash", CANON, E('  if (bodyDigest("sha256").update(f.body, "utf8").digest("hex") !== f.body_sha256) return false;\n', ""), T_CANV, ["a valid body under another body's fingerprint throws", "one changed character throws"])
M("G1-CV25-rest-body-cap-counts-characters", CANON, E('Buffer.byteLength(f.body, "utf8") > VEND_REST_BODY_CAP_BYTES', "f.body.length > VEND_REST_BODY_CAP_BYTES"), T_CANV, ["the cap is 65,536 bytes, not characters; over it nothing is parsed"])
M("G1-CV26-rest-body-optional", CANON, [E("      body: z.string(),\n    })\n    .refine(isVendRestWrite),", "      body: z.string().optional(),\n    })\n    .refine((f) => f.body === undefined || isVendRestWrite(f)),")], T_CANV, ["a body field is required on rest and throws on git-push (#13872)"])
VRB = "server/approval/vend-rest-body.ts"
T_VRB = "test/approval/vend-rest-body.test.ts"
M("G1-VRB1-unknown-member-accepted", VRB, [E("Object.hasOwn(members, name) && members[name].ok(sent[name])", "!Object.hasOwn(members, name) || members[name].ok(sent[name])"), E("names.map((name) => [members[name].as", "names.filter((name) => Object.hasOwn(members, name)).map((name) => [members[name].as")], T_VRB, ["an unknown member is refused", "a pull request member is refused"])
M("G1-VRB2-duplicate-member-accepted", VRB, E("countMembers(text) !== names.length || ", ""), T_VRB, ["the same spelling is refused", "an escaped spelling is refused"])
M("G1-VRB3-unstorable-text-accepted", VRB, E(" || !isStorable(sent)", ""), T_VRB, ["a U+0000 escape is refused", "a lone surrogate escape is refused"])
M("G1-CV10-hashable-skips-the-own-text-comparison", CANON, E("return parsed.success && canonicalJson(parsed.data) === canonicalJson(action);", "return parsed.success;"), T_CANV, ["an action the builder would refuse is not hashable (Q2)", "an action whose v or tool is inherited, not its own, is not hashable"])
M("G1-CV11-audit-outcome-rule-open", VAK, E('outcome: (v) => (v === "vended" || v === "refused" ? v : undefined),', "outcome: (v) => v,"), T_VAUD, ["outcome keeps only vended and refused; any other value is dropped"])
M("G1-CV12-audit-hash-start-unanchored", VAK, E("const HASH = /^(?:", "const HASH = /(?:"), T_VAUD, ["action_sha256 with a prefix character is dropped", "action_sha256 with 13 hex is dropped"])
M("G1-CV13-audit-hash-end-unanchored", VAK, E("{12})$/;", "{12})/;"), T_VAUD, ["action_sha256 with a suffix character is dropped", "action_sha256 with 13 hex is dropped"])
M("G1-CV14-rpc-code-swapped-same-length", VAK, E('"57014", "57P01", "57P03",', '"57014", "57P01", "57P04",'), T_VDEC, ["the reason, consume-subreason and RPC-code sets are closed"])
# #11637 PR-3a review (CTO F54, F57, F60): the vend create's read-back, its REST body size and its deadline.
VCR = "server/credential-broker/vend-create.ts"
T_VCR = "test/credential-broker/vend-create.test.ts"
K_VCR_BACK = "a returned row of another conversation or class is create-mismatch (CTO R4); one filed for another requester is binding-invalid (CTO F54)"
M("G1-VC1-create-readback-skips-class", VCR, E(" || out.approval.tool_name !== CREDENTIAL_VEND_TOOL) {", ") {"), T_VCR, [K_VCR_BACK])
M("G1-VC2-create-readback-skips-requester", VCR, E("    if (out.approval.requested_by_user_id !== b.requesterUserId) {", "    if (false) {"), T_VCR, [K_VCR_BACK])
M("G1-VC3-rest-body-size-optional", VCR, E('  if (r.kind === "rest" && r.bodyBytes === undefined) return { outcome: { ok: false, reason: "invalid-action" } };\n', ""), T_VCR, ["a REST request without its body size is invalid-action (CTO F57)"])
M("G1-VC5-create-readback-skips-conversation", VCR, E(" || out.approval.conversation_id !== b.conversationId", ""), T_VCR, [K_VCR_BACK])
M("G1-VC4-create-deadline-unbounded", VCR, E("      VEND_CREATE_DEADLINE_MS,\n", "      VEND_CREATE_DEADLINE_MS * 1000,\n"), T_VCR, ["is approval-unavailable/create-timeout (CTO F60)"])
# #13618 (note 2): a used approval stays remembered (migration 214). The byte-for-byte test kills every other edit of the SQL.
M214 = "supabase/migrations/214_approval_request_vend_used_before.sql"
V214 = "supabase/verify/214_approval_request_vend_used_before.sql"
T_214 = "test/supabase-migrations/214-approval-request-vend-used-before.test.ts"
M("G214-1-used-before-always-false", M214, E("'used_before', v_used);", "'used_before', false);"), T_214, ["applying the edit list to 198's function gives 214's byte-for-byte"])
M("G214-2-verify-checks-nothing", V214, E("$frag$ IN prosrc) > 0", "$frag$ IN prosrc) >= 0"), T_214, ["one row: the live function's body holds the fragment in one piece"])
M("G1-VC6-used-before-ignored", VCR, E('out.usedBefore ?? out.previousStatus === "consumed"', 'out.previousStatus === "consumed"'), T_VCR, ["the newer field decides (mig 214)"])
M("G1-VC7-no-fallback-to-previous-status", VCR, E('out.usedBefore ?? out.previousStatus === "consumed"', "out.usedBefore ?? false"), T_VCR, ["previous_status consumed: afterUsedApproval true (CTO F57)"])
M("G1-SV1-used-before-type-unchecked", SVC, E(' ||\n    (data.used_before !== undefined && typeof data.used_before !== "boolean")', ""), T_SVC, ["a used_before that is not a boolean"])

# ---- 3. The gated flow: allow() input, snapshot, card source, binding ------------------------------------------------------
GRANT_PUT = "putGrant(a.approval.grants, a.toolName, snapshot, { workspaceId: a.approval.workspaceId, headSha: derived?.headSha as string | undefined });"
M("G1-8a-allow-live-input-on-reproposal", GF, E("return allowWithGrant(submitted.approvalId);", "return (" + GRANT_PUT.rstrip(";") + ", a.allow(a.toolInput));"), T_GF, ["the re-proposal release also hands allow() the snapshot, never the live object"])
M("G1-8b-allow-live-input-on-live-wait", GF, E("return allowWithGrant(approvalId);", "return (" + GRANT_PUT.rstrip(";") + ", a.allow(a.toolInput));"), T_GF, ["the allowed input is a deep clone of what was hashed, never the live object (mutation row 8)"])
M("G1-8c-snapshot-is-an-alias", GF, E("snapshot = structuredClone(a.toolInput);", "snapshot = a.toolInput;"), T_GF, ["the allowed input is a deep clone of what was hashed, never the live object (mutation row 8)"])
M("G1-8d-unbound-input-not-denied", GF, E("if (!isCoveredByCanonical(snapshot, action.fields)) {", "if (false) {"), T_GF, ["an input with a field the canonical action does not cover is denied (unbound input), nothing is requested"])
M("G1-8e-resolver-gets-the-live-input", GF, E("derived = await a.approval.resolveServerDerived(a.toolName, snapshot, signal);", "derived = await a.approval.resolveServerDerived(a.toolName, a.toolInput, signal);"), T_RES, ["resolveServerDerived receives the snapshot, not the live input", "the resolver's argument is also detached from the live object for a nested mutation"], blast=1.0)  # the file IS the detector: 3 tests, all about this argument
M("G1-6-card-built-from-tool-input", GF, E("view: renderApprovalView(action),", "view: renderApprovalView({ ...action, fields: snapshot as never }),"), T_GF, ["the card frame is built from the canonical object and carries no option strings"])
M("G1-1c-consume-binds-a-different-hash", GF, E("const c = await a.approval.consume({ id: approvalId, hash, conversationId: a.conversationId });", 'const c = await a.approval.consume({ id: approvalId, hash: "0".repeat(64), conversationId: a.conversationId });'), T_GF, ["approve in window -> exactly one consume with the independently computed hash -> allow"])
M("G1-5a-allow-on-wait-timeout", GF, E('a.logDecision(a.toolName, "deny", "approval wait ended undecided");\n          return deny(forTool(APPROVAL_PENDING_DENY));', 'a.logDecision(a.toolName, "deny", "approval wait ended undecided");\n          return a.allow(snapshot);'), T_GF, ["timeout denies with the 'saved, do not retry now' text, leaves the row pending and mirrors one op with the approval id"])
M("G1-5b-allow-on-abort", GF, E('if (selection === null || selection === "aborted" || aborted()) return denyAborted();', 'if (selection === null || selection === "aborted" || aborted()) return a.allow(snapshot);'), T_GF, ["abort during the wait denies, leaves the row pending, and an approval that arrives afterwards is never honoured"])
M("G1-5c-allow-when-the-wait-throws", GF, E('if (selection === null || selection === "aborted" || aborted()) return denyAborted();', 'if (selection === null) return a.allow(snapshot);\n      if (selection === "aborted" || aborted()) return denyAborted();'), T_GF, ["abort during the wait denies, leaves the row pending, and an approval that arrives afterwards is never honoured"])
M("G1-5d-no-abort-check-after-consume", GF, E('          if (wasAborted) {\n            reportApprovalOp("consumedAborted", null, { ...ctx, extra: { path: "live" } });\n            return denyAborted(true);\n          }\n', ""), T_GF, ["a session that dies while the consume is in flight is a deny (the approval is spent for nothing)"])
M("G1-5e-allow-on-unexpected-throw", GF, E('a.logDecision(a.toolName, "deny", "approval flow failed");\n    return deny(APPROVAL_UNAVAILABLE_DENY);', 'a.logDecision(a.toolName, "deny", "approval flow failed");\n    return a.allow(a.toolInput);'), T_GF, ["a fault anywhere else in the flow (here: the decision logger, after the consume) denies and reports, never allows"])
M("G1-5f-allow-when-consume-throws", GF, E('} catch (err) {\n            consumed = false;\n            reason = "rpc_error";\n            consumeError = err;\n          }', '} catch (err) {\n            consumed = true;\n            reason = "rpc_error";\n            consumeError = err;\n          }'), T_GF, ["a consume that rejects at the dependency boundary (not just inside the service) is a deny"])
M("G1-5g-truthy-consume-is-an-allow", GF, E("consumed = c.consumed === true;", "consumed = Boolean(c.consumed);"), T_GF, ["only a boolean true from consume is an allow (a truthy string is not)"])
M("G1-5h-no-abort-check-before-submit", GF, E("    if (aborted()) return denyAborted();\n\n    // 3. Create-or-find", "\n    // 3. Create-or-find"), T_GF, ["an abort that lands while the server-derived fields resolve creates no request"])
M("G1-5i-no-abort-check-at-entry", GF, E("    if (aborted()) return denyAborted();\n\n    // 1. The fields", "\n    // 1. The fields"), T_GF, ["an already-aborted call performs no database read and cannot allow"])
M("G1-R1-allow-on-owner-rejection", GF, E('a.logDecision(a.toolName, "deny", "approval rejected by the owner");\n          return deny(APPROVAL_REJECTED_DENY);', 'a.logDecision(a.toolName, "deny", "approval rejected by the owner");\n          return a.allow(snapshot);'), T_GF, ["a rejected request denies with the static text and never consumes"])
M("G1-R2-allow-on-expired", GF, E('a.logDecision(a.toolName, "deny", "approval expired");\n          return deny(APPROVAL_EXPIRED_DENY);', 'a.logDecision(a.toolName, "deny", "approval expired");\n          return a.allow(snapshot);'), T_GF, ["a request that expires while the agent waits denies with the expiry text and never consumes"])
M("G1-R3-allow-on-already-consumed", GF, E('a.logDecision(a.toolName, "deny", "approval already consumed");\n          return deny(forTool(APPROVAL_CONSUME_REJECTED_DENY));', 'a.logDecision(a.toolName, "deny", "approval already consumed");\n          return a.allow(snapshot);'), T_GF, ["a request that another identical call already consumed denies and never consumes again"])
M("G1-R4-allow-on-unknown-outcome", GF, E('a.logDecision(a.toolName, "deny", "approval outcome unknown");\n          return deny(APPROVAL_UNAVAILABLE_DENY);', 'a.logDecision(a.toolName, "deny", "approval outcome unknown");\n          return a.allow(snapshot);'), T_GF, equivalent="the default arm of the verdict switch is unreachable: the wait returns only decided|timeout|aborted, waitForDecision never returns 'pending' or null as decided, every decided status it can return has its own arm, and aborted/null are handled before the switch; the arm is defence in depth and no input shape reaches it")
M("G1-R5-allow-on-rejected-reproposal-consume", GF, E('a.logDecision(a.toolName, "deny", "approval consume rejected");\n        return deny(forTool(consumeRejectedDeny(shown)));', 'a.logDecision(a.toolName, "deny", "approval consume rejected");\n        return a.allow(snapshot);'), T_GF, ["a late approval whose consume is rejected on re-proposal denies and reports the rejection"])
M("G1-R6-allow-on-not-waitable", GF, E('a.logDecision(a.toolName, "deny", "approval request not waitable");\n        return deny(APPROVAL_UNAVAILABLE_DENY);', 'a.logDecision(a.toolName, "deny", "approval request not waitable");\n        return a.allow(snapshot);'), T_GF, ["a request that is neither pending nor approved is not waitable: deny"])
M("G1-R7-allow-when-request-not-created", GF, E('a.logDecision(a.toolName, "deny", "approval request not created");\n      return deny(APPROVAL_UNAVAILABLE_DENY);', 'a.logDecision(a.toolName, "deny", "approval request not created");\n      return a.allow(snapshot);'), T_GF, ["the request cannot be created: deny, approval-create-failed, no card, no hold, static text only"])
M("G1-R8-allow-when-bind-fails", GF, E('a.logDecision(a.toolName, "deny", "approval bind failed");\n      return deny(APPROVAL_UNAVAILABLE_DENY);\n    }\n\n    // 2.', 'a.logDecision(a.toolName, "deny", "approval bind failed");\n      return a.allow(snapshot);\n    }\n\n    // 2.'), T_GF, ["server-derived fields that cannot be resolved: deny, approval-bind-failed, nothing requested"])
M("G1-R9-card-viewer-falls-back-to-owner", GF, E('"owner" | "member" = "member"; // read-only card is the safe default', '"owner" | "member" = "owner"; // read-only card is the safe default'), T_GF, ["a viewer-role read failure is reported once and the card falls back to the read-only member view"])
# Principal re-check text mapping (CTO ruling 3)
M("G1-PR1-decider-not-owner-has-no-own-text", GF, E('    case "decider_not_owner":\n    case "requester_not_member":\n      return APPROVAL_PRINCIPAL_CHANGED_DENY;\n', '    case "requester_not_member":\n      return APPROVAL_PRINCIPAL_CHANGED_DENY;\n'), T_GF, ["consume reasons map to their own static text decider_not_owner", "a live consume rejected because the decider is no longer an Owner denies with the principal-changed text"])
M("G1-PR2-requester-not-member-has-no-own-text", GF, E('    case "decider_not_owner":\n    case "requester_not_member":\n      return APPROVAL_PRINCIPAL_CHANGED_DENY;\n', '    case "decider_not_owner":\n      return APPROVAL_PRINCIPAL_CHANGED_DENY;\n'), T_GF, ["consume reasons map to their own static text requester_not_member"])
# Execution grants (CTO ruling 1)
M("G1-X1-grant-write-dropped-before-allow", GF, E("      putGrant(a.approval.grants, a.toolName, snapshot, binding);\n", ""), T_GF, ["the grant is written BEFORE allow(): if writing it fails the call is a deny, never an allow without a grant", "live approved path: the grant carries the approved headSha and workspace, keyed by the handler args, and is in place when allow() runs", "released (re-proposal) path: the same grant is written"])
M("G1-X2-enforcing-never-set", GF, E("  a.approval.grants.enforcing = true;\n", ""), T_GF, ["the flag turning on marks the session enforcing; a flag-off call leaves it untouched"])
M("G1-X3-grant-drops-the-approved-commit", GF, E("workspaceId: a.approval.workspaceId, headSha };", "workspaceId: a.approval.workspaceId, headSha: undefined };"), T_GF, ["live approved path: the grant carries the approved headSha and workspace, keyed by the handler args, and is in place when allow() runs"])
M("G1-X5-grant-written-on-a-reproposal-consume-rejection", GF, E('a.logDecision(a.toolName, "deny", "approval consume rejected");\n        return deny(forTool(consumeRejectedDeny(shown)));', 'a.logDecision(a.toolName, "deny", "approval consume rejected");\n        putGrant(a.approval.grants, a.toolName, snapshot, { workspaceId: a.approval.workspaceId });\n        return deny(forTool(consumeRejectedDeny(shown)));'), T_DENYP, ["a deny writes no execution grant (every deny path of the gate) re-proposal consume rejected (submit answers consume_rejected): deny, no allow(), no grant, session enforcing"])
M("G1-X5b-grant-written-on-a-live-consume-rejection", GF, E('a.logDecision(a.toolName, "deny", "approval consume rejected");\n            return deny(forTool(consumeRejectedDeny(shown)));', 'a.logDecision(a.toolName, "deny", "approval consume rejected");\n            putGrant(a.approval.grants, a.toolName, snapshot, { workspaceId: a.approval.workspaceId });\n            return deny(forTool(consumeRejectedDeny(shown)));'), T_GF, ["a consume rejection, a cap and an aborted call never write a grant"])
M("G1-X5c-grant-written-on-an-owner-rejection", GF, E('a.logDecision(a.toolName, "deny", "approval rejected by the owner");\n          return deny(APPROVAL_REJECTED_DENY);', 'a.logDecision(a.toolName, "deny", "approval rejected by the owner");\n          putGrant(a.approval.grants, a.toolName, snapshot, { workspaceId: a.approval.workspaceId });\n          return deny(APPROVAL_REJECTED_DENY);'), T_DENYP, ["Owner rejected while the agent waited: deny, no allow(), no grant, session enforcing"])
M("G1-X5d-grant-written-on-a-wait-timeout", GF, E('a.logDecision(a.toolName, "deny", "approval wait ended undecided");\n          return deny(forTool(APPROVAL_PENDING_DENY));', 'a.logDecision(a.toolName, "deny", "approval wait ended undecided");\n          putGrant(a.approval.grants, a.toolName, snapshot, { workspaceId: a.approval.workspaceId });\n          return deny(forTool(APPROVAL_PENDING_DENY));'), T_DENYP, ["nobody decided before the wait deadline: deny, no allow(), no grant, session enforcing"])
M("G1-X6-push-handler-ignores-the-grant-commit", GHT, E('commitSha: grant.kind === "granted" ? grant.binding.headSha : undefined,', "commitSha: undefined,"), T_PUSHG, ["a grant pins the approved commit: pushBranch gets commitSha = the approved headSha"])
M("G1-X7-push-handler-runs-without-a-grant", GHT, E('if (grant.kind === "refuse") return grantRefusalResponse("grant_missing");', 'if (false) return grantRefusalResponse("grant_missing");'), T_PUSHG, ["enforcing and no grant: refuses with the grant-missing text and pushes nothing"])
M("G1-X8-push-ignores-the-pinned-commit", PUSH, E('`${sha}:refs/heads/${branch}`', '`HEAD:refs/heads/${branch}`'), T_PINNED, ["approve at A, HEAD moves to B: the remote branch ends at A, not B", "without a pin the named local branch is pushed, never HEAD: HEAD on main at B, feat-x at A"])
M("G1-X9-push-pinned-commit-not-verified", PUSH, E('await runWorkspaceLocalGit(["cat-file", "-e", `${commitSha}^{commit}`], inWorkspace);', "void 0;"), T_PINNED, ["a sha that is absent from the repository throws and the remote branch is not created"])
M("G1-X10-check-grant-does-not-refuse-when-enforcing", GRANTS, E('if (!grants.enforcing) return { kind: "legacy" };', 'return { kind: "legacy" };'), T_GRANTS, ["checkGrant enforcing and no grant: refuse (the sticky flag fails closed)"])
M("G1-X11-grant-is-not-one-shot", GRANTS, E("    if (!e) return null;\n    this.entries.delete(id);\n", "    if (!e) return null;\n"), T_GRANTS, ["ExecutionGrants take is one-shot"])
M("G1-X12-grant-never-expires", GRANTS, E("return e.expiresAt > this.now() ? e.binding : null;", "return e.binding;"), T_GRANTS, ["ExecutionGrants a grant expires after 120 s and the expired read still consumes it"])
M("G1-X13-grant-map-unbounded", GRANTS, E("while (this.entries.size > GRANT_MAX_ENTRIES) {", "while (false) {"), T_GRANTS, ["ExecutionGrants the map is capped at 64 entries and the oldest is dropped"])
M("G1-X14-kb-share-ignores-a-changed-workspace", "server/kb-share-tools.ts", E('if (grant.kind === "granted" && grant.binding.workspaceId !== workspaceId) {', "if (false) {"), T_EXG, ["kb_share_create the active workspace changed after approval: refused with workspace_changed, createShare never called"])
M("G1-X15-autonomous-ignores-a-changed-workspace", "server/workspace-settings-tools.ts", E("if (current !== grant.binding.workspaceId) {", "if (false) {"), T_EXG, ["workspace_set_autonomous approved on W1 but the active workspace is W2: refused with workspace_changed, setBashAutonomous never called"])

# ---- 4. Flag-off fail-closed ------------------------------------------------------------------------------------------------
M("G1-F1-flag-read-error-turns-flow-on", GF, E("} catch {\n    enabled = false;\n  }", "} catch {\n    enabled = true;\n  }"), T_GF, ["a disabled and a throwing flag read behave identically"])
M("G1-F2-flag-off-still-runs-the-flow", GF, E("if (!enabled) {", "if (false) {"), T_GF, ["a disabled and a throwing flag read behave identically"])
M("G1-F3-flag-module-fails-open", FLAG, E("    return false;\n  }\n}", "    return true;\n  }\n}"), T_FLAG, ["isApprovalQueueEnabled fails closed when the flag read throws"])
M("G1-F4-flag-wrong-name", FLAG, E('getRuntimeFlag("approval-queue"', 'getRuntimeFlag("merge-tool"'), T_FLAG, ["isApprovalQueueEnabled reads the approval-queue flag with the workspace as the segment identity"])
M("G1-F5-flag-truthy-is-on", GF, E("enabled = (await a.approval.isEnabled()) === true;", "enabled = (await a.approval.isEnabled()) !== false;"), T_GF, residual="the flag client returns booleans; a non-boolean flag value turning the flow on is unpinned (the throwing and false reads are pinned by F1/F2)")
M("G1-F6-reattach-reads-flag-without-workspace", REATT, E("isApprovalQueueEnabled({ userId: a.userId, workspaceId: w })", "isApprovalQueueEnabled({ userId: a.userId, workspaceId: null as never })"), T_WS, ["reattach re-send attach site: resume_stream a workspace-scoped cohort: the card is re-sent for the cohort's workspace and the flag was read WITH a workspace"])

# ---- 5. The permission-callback gated branch ---------------------------------------------------------------------------------
# PC1/PC2 sit on the chokepoint every createCanUseTool-driven gate test passes through, so gate-flow.test.ts goes red wholesale (a crash-shaped signal, not an
# attribution). Their detector is the small permission-callback-gated-branch.test.ts: exactly ONE of its three tests goes red on either edit.
M("G1-PC1-gated-branch-never-calls-the-gate", PC, E("if (deps.approval && isApprovalRequiredTool(toolName)) {", "if (false && deps.approval && isApprovalRequiredTool(toolName)) {"), T_PCGB, ["the gated branch of createCanUseTool an approval-required tool with the flag on is handed to the approval gate and returns the gate's verdict"])
M("G1-PC2-gate-verdict-discarded", PC, E("if (approvalVerdict !== null) return approvalVerdict;", ""), T_PCGB, ["the gated branch of createCanUseTool an approval-required tool with the flag on is handed to the approval gate and returns the gate's verdict"])
# PC3-PC6 (#12657, #11534 Guard 1): one call's reserved slot, from `reserveSlot` to the held card or the `finally`.
M("G1-PC3-slot-not-reserved", PC, E("                reservedGates += 1;\n                reserved = true;\n                return true;", "                return true;"), T_SLOT, ["resumed in one tick: one submits and the other is refused before submit"])
M("G1-PC4-slot-leaked-on-early-exit", PC, E("          } finally {\n            releaseSlot();\n          }\n          if (approvalVerdict", "          } finally {\n          }\n          if (approvalVerdict"), T_SLOT, ["every early exit gives its slot back exactly once and allows nothing it should not"])
M("G1-PC5-hold-keeps-the-reservation", PC, E("                releaseSlot();\n                return holdForUser(", "                return holdForUser("), T_SLOT, ["five cards opened one after another are all held, a sixth is refused, and the status is written once each way"], blast=0.9)  # 18 to 19 of 25 measured: every case that holds three or more cards; = that fraction + 0.05 margin, rounded up
M("G1-PC6-slot-released-twice", PC, E("            reserved = false;\n            reservedGates -= 1;", "            reservedGates -= 1;"), T_SLOT, ["after one of five is answered a sixth is held and a seventh is refused"])

# ---- 5b. The legacy runner's Owner check (#12597) -------------------------------------------------------------------------------
# On the legacy runner, an approval-required tool the approval flow gave no verdict for reaches the in-memory card only for a
# session user whose bounded role read returned `owner`, and an Approve is honoured only if a second read after the answer is
# still `owner`. Detector: test/approval/legacy-push-owner-fallback.test.ts (per-tool cases over APPROVAL_REQUIRED_TOOLS, exempt
# cases over APPROVAL_EXEMPT_TOOLS, one cap-race case). LO1/LO8 skip the role read for seven tools, so all ten per-tool cases
# fail for them: their blast is measured (see each row).
M("G1-LO1-owner-check-narrowed-to-push", PC, E("if (isApprovalRequiredTool(toolName)) {\n          let role", "if (toolName === \"mcp__soleur_platform__github_push_branch\") {\n          let role"), T_LPO, ["mcp__soleur_platform__email_send: a member gets the static deny", "mcp__soleur_platform__workspace_set_autonomous: a member gets the static deny"], blast=0.82)  # 106/138 measured (seven tools x 15 cases + the cap race (its email_send skips the read)); = measured fraction + 0.05 margin (one more tool), rounded up
M("G1-LO2-unavailable-role-passes", PC, E("if (role !== \"owner\") {", "if (role === \"member\") {"), T_LPO, [": the role read fails: static deny", ": no approval dependency"])
M("G1-LO3-member-role-passes", PC, E("if (role !== \"owner\") {", "if (role === \"unavailable\") {"), T_LPO, [": a member gets the static deny"])
M("G1-LO4-role-read-failure-allows", PC, E("} catch (err) {\n            // An abort is not a failed read; the caller handles it.", "} catch (err) {\n            return \"owner\";\n            // An abort is not a failed read; the caller handles it."), T_LPO, [": the role read fails"])  # the shared read: kills both the issue-time and the answer-time failure cases
M("G1-LO5-role-read-deadline-removed", PC, E("    const timer = setTimeout(() => {\n      cleanup();\n      reject(Object.assign(new Error(\"viewer role read timed out\"), { code: \"role_read_timeout\" }));\n    }, ms);", "    const timer = undefined as unknown as ReturnType<typeof setTimeout>;"), T_LPO, [": a role read that never settles ends at the deadline"])
M("G1-LO6-abort-checked-after-the-role-deny", PC, E("          // Stop pressed (or the session ended) while the role was read: no card, no notification, no status write.\n          if (options.signal?.aborted === true || ctx.controllerSignal.aborted) {\n            return gateExpiredDeny(\"platform\", toolName, \"aborted\", PLATFORM_GATE_EXPIRED_MESSAGE, {\n              delivered: false,\n              stage: \"owner-role-read\",\n            });\n          }\n          if (role !== \"owner\") {\n            log.warn(\n              {\n                sec: true,\n                tool: toolName,\n                tier,\n                decision: \"platform-gate-push-owner-required\",\n                role,\n                conversationId: ctx.conversationId,\n                repo: `${ctx.repoOwner}/${ctx.repoName}`,\n              },\n              \"Platform tool gate refused: only the workspace Owner may approve an approval-required action when the approval flow gives no verdict\",\n            );\n            logPermissionDecision(\"canUseTool-platform-gated\", toolName, \"deny\", `owner required (${role})`);\n            return { behavior: \"deny\" as const, message: APPROVAL_UNAVAILABLE_DENY };\n          }\n", "          if (role !== \"owner\") {\n            log.warn(\n              {\n                sec: true,\n                tool: toolName,\n                tier,\n                decision: \"platform-gate-push-owner-required\",\n                role,\n                conversationId: ctx.conversationId,\n                repo: `${ctx.repoOwner}/${ctx.repoName}`,\n              },\n              \"Platform tool gate refused: only the workspace Owner may approve an approval-required action when the approval flow gives no verdict\",\n            );\n            logPermissionDecision(\"canUseTool-platform-gated\", toolName, \"deny\", `owner required (${role})`);\n            return { behavior: \"deny\" as const, message: APPROVAL_UNAVAILABLE_DENY };\n          }\n          // Stop pressed (or the session ended) while the role was read: no card, no notification, no status write.\n          if (options.signal?.aborted === true || ctx.controllerSignal.aborted) {\n            return gateExpiredDeny(\"platform\", toolName, \"aborted\", PLATFORM_GATE_EXPIRED_MESSAGE, {\n              delivered: false,\n              stage: \"owner-role-read\",\n            });\n          }\n"), T_LPO, [": Stop pressed while the role is read: denied", ": the session ends while the role is read: denied"])
M("G1-LO7-cap-not-rechecked-after-the-role-read", PC, E("            return { behavior: \"deny\" as const, message: APPROVAL_UNAVAILABLE_DENY };\n          }\n          // The role read is an await, so a call that passed the cap check above may find the cap full when it resumes (CTO\n          // F10). Nothing is awaited from here to holdForUser's increment, so this re-check is exact; keep it that way.\n          if (openGates() >= MAX_PENDING_GATES) {\n            log.warn(\n              {\n                sec: true,\n                tool: toolName,\n                tier,\n                decision: \"platform-gate-too-many-pending\",\n                stage: \"after-role-read\",\n                held: pendingGates,\n                reserved: reservedGates,\n                conversationId: ctx.conversationId,\n                repo: `${ctx.repoOwner}/${ctx.repoName}`,\n              },\n              \"Platform tool gate refused: too many approvals are already waiting\",\n            );\n            logPermissionDecision(\"canUseTool-platform-gated\", toolName, \"deny\", \"too many pending approvals\");\n            return { behavior: \"deny\" as const, message: APPROVAL_SESSION_FULL_DENY };\n          }\n", "            return { behavior: \"deny\" as const, message: APPROVAL_UNAVAILABLE_DENY };\n          }\n"), T_LPO, ["racing for the last pending slot"])
M("G1-LO8-owner-check-matches-first-tool-only", PC, E("if (isApprovalRequiredTool(toolName)) {\n          let role", "if (toolName === \"mcp__soleur_platform__email_send\") {\n          let role"), T_LPO, ["mcp__soleur_platform__github_push_branch: a member gets the static deny", "mcp__soleur_platform__workspace_set_autonomous: a member gets the static deny"], blast=0.82)  # 105/138 measured (seven tools x 15 cases); = measured fraction + 0.05 margin (one more tool), rounded up
M("G1-LO9-owner-check-widened-to-every-gated-tool", PC, E("if (isApprovalRequiredTool(toolName)) {\n          let role", "if (true) {\n          let role"), T_LPO, [": a member still gets the card and no role is read"])
M("G1-LO10-role-not-reread-after-approve", PC, E("        // #12597 (CTO S1): the Owner may have been demoted while the card waited. Read the role again before the Approve is\n        // honoured, with the same deadline and the same fail-closed outcomes (a Reject performs nothing, so it skips this).\n        // Keyed on the tool, not on `ownerCheckedDeps` alone, so losing the issue-time assignment fails closed.\n        if (isApprovalRequiredTool(toolName)) {\n          if (!ownerCheckedDeps) {\n            // Unreachable today (the check before the card sets it for every approval-required tool): a wiring defect.\n            reportApprovalOp(\"gateFailed\", null, {\n              toolName,\n              conversationId: ctx.conversationId,\n              userId: ctx.userId,\n              extra: { stage: \"owner-deps-absent-on-answer\" },\n            });\n          }\n          const answerRole = ownerCheckedDeps ? await readOwnerRole(ownerCheckedDeps, \"denied-on-answer\") : \"unavailable\";\n          if (options.signal?.aborted === true || ctx.controllerSignal.aborted) {\n            return gateExpiredDeny(\"platform\", toolName, \"aborted\", PLATFORM_GATE_EXPIRED_MESSAGE, {\n              delivered: toolGateDelivered,\n              stage: \"owner-role-answer\",\n            });\n          }\n          if (answerRole !== \"owner\") {\n            log.warn(\n              {\n                sec: true,\n                tool: toolName,\n                tier,\n                decision: \"platform-gate-push-owner-required\",\n                role: answerRole,\n                stage: \"on-answer\",\n                conversationId: ctx.conversationId,\n                repo: `${ctx.repoOwner}/${ctx.repoName}`,\n              },\n              \"Platform tool gate refused: the approver's Owner role could not be confirmed after the Approve, so it is not honoured\",\n            );\n            logPermissionDecision(\"canUseTool-platform-gated\", toolName, \"deny\", `owner required on answer (${answerRole})`);\n            return { behavior: \"deny\" as const, message: APPROVAL_UNAVAILABLE_DENY };\n          }\n        }\n\n", ""), T_LPO, [": the Owner is demoted while the card waits"])
M("G1-LO11-answer-time-unavailable-role-passes", PC, E("if (answerRole !== \"owner\") {", "if (answerRole === \"member\") {"), T_LPO, [": the role read fails after Approve"])
M("G1-LO12-answer-time-abort-not-checked", PC, E("          if (options.signal?.aborted === true || ctx.controllerSignal.aborted) {\n            return gateExpiredDeny(\"platform\", toolName, \"aborted\", PLATFORM_GATE_EXPIRED_MESSAGE, {\n              delivered: toolGateDelivered,\n              stage: \"owner-role-answer\",\n            });\n          }\n", ""), T_LPO, [": Stop pressed while the role is read after Approve"])
M("G1-LO13-answer-time-failure-reported-as-issue-time", PC, E("readOwnerRole(ownerCheckedDeps, \"denied-on-answer\")", "readOwnerRole(ownerCheckedDeps, \"denied-no-card\")"), T_LPO, [": the role read fails after Approve"])
M("G1-LO14-role-read-ignores-the-abort-signals", PC, E("return await readRoleBounded(() => approvalDeps.viewerRole(), [options.signal, ctx.controllerSignal]);", "return await readRoleBounded(() => approvalDeps.viewerRole(), []);"), T_LPO, [": Stop pressed while a role read hangs"])
M("G1-LO15-answer-time-session-end-not-checked", PC, E("          if (options.signal?.aborted === true || ctx.controllerSignal.aborted) {\n            return gateExpiredDeny(\"platform\", toolName, \"aborted\", PLATFORM_GATE_EXPIRED_MESSAGE, {\n              delivered: toolGateDelivered,", "          if (options.signal?.aborted === true) {\n            return gateExpiredDeny(\"platform\", toolName, \"aborted\", PLATFORM_GATE_EXPIRED_MESSAGE, {\n              delivered: toolGateDelivered,"), T_LPO, [": the session ends while the role is read after Approve"])

# ---- 6. Service wrappers (consume contract, re-proposal consume: matrix row 11) ------------------------------------------------
M("G1-11a-approved-row-not-consumed-on-create", SVC, E('if (r.approval.status === "approved") {', 'if (false && r.approval.status === "approved") {'), T_SVC, ["an approved live row is consumed immediately, with no card and no wait"])
M("G1-11b-approved-row-returned-to-the-wait-loop", SVC, [E('if (r.approval.status === "approved") {', 'if (false && r.approval.status === "approved") {'), E('if (r.approval.status === "pending") {', 'if (r.approval.status === "pending" || r.approval.status === "approved") {')], T_GF, ["row 11: a live row that is already approved is consumed at once, with no card and no wait"])
M("G1-1d-consume-rpc-drops-conversation", SVC, E("p_conversation: p.conversationId }", "p_conversation: p.id }"), T_SVC, ["passes id, hash and conversation and reports consumed once"])
M("G1-1e-consume-rpc-drops-hash", SVC, E("p_hash: p.hash,", "p_hash: p.id,"), T_SVC, ["passes id, hash and conversation and reports consumed once"])
M("G1-5j-allow-when-consume-rpc-errors", SVC, E('if (res.error) return { consumed: false, reason: "rpc_error", ...(res.error.code ? { code: res.error.code } : {}) };', "if (res.error) return { consumed: true };"), T_SVC, ["fails closed: an rpc error, a null payload or an unknown shape is a rejection, never a consume"])
M("G1-5k-allow-when-consume-rpc-throws", SVC, E('} catch (e) {\n    return { consumed: false, reason: "rpc_error", ...(e instanceof Error && e.name ? { code: e.name } : {}) };\n  }', '} catch (e) {\n    return { consumed: true };\n  }'), T_GF, ["a consume that throws, or answers with anything but boolean true, is a deny"])
M("G1-5l-truthy-rpc-payload-consumes", SVC, E("if (isObj(d) && d.consumed === true) return { consumed: true };", "if (isObj(d) && d.consumed) return { consumed: true };"), T_SVC, ["fails closed: an rpc error, a null payload or an unknown shape is a rejection, never a consume"])
M("G1-1f-malformed-hash-reaches-the-database", SVC, E('if (!APPROVAL_SHA256_HEX_RE.test(p.hash)) return { consumed: false, reason: "bad_request" };', ""), T_SVC, ["refuses to call the rpc with a hash that is not 64 lowercase hex (never consume on a malformed bind)"])

# ---- 7. The wait loop -----------------------------------------------------------------------------------------------------------
M("G1-W1-transient-read-error-decides-approved", WAIT, E("          readErrors += 1;\n          lastReadError = err;\n        }", '          return { kind: "decided", status: "approved" };\n        }'), T_WAIT, ["waitForDecision a transient read error continues until the deadline and never allows"])
M("G1-W2-abort-not-checked-first", WAIT, E('      if (deps.signal.aborted) return { kind: "aborted", readErrors, lastReadError };\n\n      if (reads < MAX_POLL_READS)', "      if (reads < MAX_POLL_READS)"), T_WAIT, ["waitForDecision checks the signal first: an already aborted signal does not read at all"])
M("G1-W3-timeout-reads-as-approved", WAIT, E('if (remaining <= 0 || reads >= MAX_POLL_READS) return { kind: "timeout", readErrors, lastReadError };', 'if (remaining <= 0 || reads >= MAX_POLL_READS) return { kind: "decided", status: "approved" };'), T_WAIT, ["waitForDecision times out undecided after the deadline and leaves the verdict to the caller (row stays pending)"])
M("G1-W4-wake-is-a-verdict", WAIT, E('if (r === "woken") wake = undefined;', 'if (r === "woken") return { kind: "decided", status: "approved" };'), T_WAIT, ["waitForDecision an in-memory wake on this host short-circuits the sleep and is confirmed by one database read"])
M("G1-W5-pending-read-counts-as-decided", WAIT, E('if (s && s !== "pending") return { kind: "decided", status: s, readErrors, lastReadError };', 'if (s) return { kind: "decided", status: s as never, readErrors, lastReadError };'), T_WAIT, ["waitForDecision times out undecided after the deadline and leaves the verdict to the caller (row stays pending)", "waitForDecision the wake is a hint only: a woken 'approved' with a database row still pending is not an allow"])
M("G1-W6-abort-during-sleep-not-honoured", WAIT, E('if (r === "aborted" || deps.signal.aborted) return { kind: "aborted", readErrors, lastReadError };', 'if (false) return { kind: "aborted", readErrors, lastReadError };'), T_WAIT, equivalent="the next loop iteration begins with the signal check before any read, so dropping the post-race abort check only adds one no-op iteration; surveyed abort points: before the loop, during a read, during the sleep, after the wake; each ends in the same aborted result with no extra read")

# ---- 8. Tool set and census (matrix row 7; Guard 2 rows) --------------------------------------------------------------------------
# G1-7a is anchored on the closing line of `APPROVAL_TOOL_CALL_TOOLS` (the eight tool-call names; #11637 split the credential
# vend name out into `APPROVAL_REQUIRED_TOOLS = [...APPROVAL_TOOL_CALL_TOOLS, CREDENTIAL_VEND_TOOL]`, a one-line spread).
M("G1-7a-slice1-tool-removed-from-required-set", TOOLS, E("  `${P}workspace_set_autonomous`,\n", ""), T_TC, ["slice-1 tool set is exactly the nine tools of the spec (fully qualified names)"])
M("G1-7b-nothing-is-approval-required", TOOLS, E("return REQUIRED.has(toolName);", "return false;"), T_TC, ["slice-1 tool set is exactly the nine tools of the spec (fully qualified names)"], blast=0.6)  # 19/37 = 0.514 measured (#11637: the nine-name set test plus the CC_MCP_ALLOWLIST loop over nine names, each a real detector of this row), plus margin
# #11637 Guard 1 row 1: the credential vend name re-tiered from `blocked` to `gated` reds the backstop arm (b) of the vend
# describe on both runners (the default-deny arm (a) stays green: the vend is still not registered).
M("G1-7g-vend-retiered-to-gated-reaches-the-gate", "server/tool-tiers.ts", E('"mcp__soleur_platform__credential_vend": "blocked",', '"mcp__soleur_platform__credential_vend": "gated",'), T_CFC, ["vend injected into platformToolNames: denied as blocked", "every one is gated except the vend, blocked"])
M("G1-7c-gated-tool-listed-in-allowed-tools", "server/tool-tiers.ts", E('return getToolTier(fqn) === "auto-approve";', 'return getToolTier(fqn) !== "blocked";'), T_BA, ["unit census every hand-listed gated entry is absent even when handed to the filter explicitly", "unit census the booted universe is exactly the registered tools; each is in the table; auto-approve ones are pre-approved and gated ones are not"])
M("G1-7d-runner-loses-the-approval-wiring", "server/agent-runner.ts", E("approval: createApprovalGateDeps({", "approvalOff: createApprovalGateDeps({"), T_RC, ["runner registration census the legacy runner wires the approval dependency into its canUseTool deps"])
M("G1-7e-runner-grants-not-shared-with-a-builder", "server/agent-runner.ts", E("buildWorkspaceSettingsTools({\n      userId,\n      grants: approvalGrants,\n", "buildWorkspaceSettingsTools({\n      userId,\n"), T_RC, ["runner registration census the legacy runner creates ONE per-session ExecutionGrants and hands the same object to the gate and the three grant-reading builders (ADR-309 ExecutionGrants)"])
M("G1-12a-census-vacuity-check-removed", TOOLS, E("if (gated.length === 0 || required.length === 0) {", "if (false) {"), T_TC, ["Guard 2 census: every gated tool is required or exempt-with-a-reason row 2: an empty census is reported as vacuous"])
M("G1-12b-census-vacuity-needs-both-empty", TOOLS, E("if (gated.length === 0 || required.length === 0) {", "if (gated.length === 0 && required.length === 0) {"), T_TC, ["Guard 2 census: every gated tool is required or exempt-with-a-reason row 2b: a census with gated tools but no required tool, or required tools but no gated tool, is vacuous"])
M("G2-1-unclassified-gated-tool-not-reported", TOOLS, E("unclassified: gated.filter((t) => !req.has(t) && !Object.hasOwn(exempt, t)),", "unclassified: [],"), T_TC, ["Guard 2 census: every gated tool is required or exempt-with-a-reason row 1: a new gated tool added to the map without classification is reported"])
M("G2-4-blank-exempt-reason-accepted", TOOLS, E("exempt[t].trim().length === 0", "exempt[t].length === 0"), T_TC, ["Guard 2 census: every gated tool is required or exempt-with-a-reason row 4: an exempt tool with an empty or blank reason is reported"])

# ---- 9. Decide boundary: the agent cannot approve its own request; WS decision pass-through; reattach attach sites ----------------------
M("G1-D1-decision-enum-widened", DECIDE, E('export const APPROVAL_DECISIONS = ["approve", "deny"] as const;', 'export const APPROVAL_DECISIONS = ["approve", "deny", "approve_all"] as const;'), T_SVC, ["decideApproval (user-JWT client only; the actor is auth.uid() inside the rpc, never a parameter) rejects an unknown decision before calling the database (no 'approve all', no free text)"])
M("G1-D2a-service-reexports-decide-by-name", SVC, E("export const APPROVAL_STATUSES =", 'export { decideApproval } from "./decide";\nexport const APPROVAL_STATUSES ='), T_DB, ["canUseTool, the gate flow and the service wrappers cannot reach decide.ts"])
M("G1-D2b-service-star-reexports-decide", SVC, E("export const APPROVAL_STATUSES =", 'export * from "./decide";\nexport const APPROVAL_STATUSES ='), T_DB, ["canUseTool, the gate flow and the service wrappers cannot reach decide.ts"])
M("G1-D2c-stray-decide-rpc-name-single-quoted-in-a-gate-module", TOOLS, E('const P = "mcp__soleur_platform__";', 'const P = "mcp__soleur_platform__";\nexport const STRAY = \'decide_approval\';'), T_DB, ["the decide_approval RPC name appears, in code and in any quote style, in exactly one source module"])
M("G1-D2d-stray-decide-rpc-call-in-a-tool-builder", GHT, E('import { reportApprovalOp } from "./approval/ops";', 'import { reportApprovalOp } from "./approval/ops";\nexport const STRAY_RPC = (c: { rpc: (n: string) => unknown }) => c.rpc("decide_approval");'), T_DB, ["the decide_approval RPC name appears, in code and in any quote style, in exactly one source module"])
M("G1-D2e-tool-builder-imports-handleMessage-from-the-hub", "server/kb-share-tools.ts", E('import { tool } from "@anthropic-ai/claude-agent-sdk";', 'import { tool } from "@anthropic-ai/claude-agent-sdk";\nimport { handleMessage } from "./ws-handler";\nexport const STRAY_HUB = handleMessage;'), T_DB, ["the hub (ws-handler) is not a back door no gate-side, approval or MCP-builder module value-imports ws-handler at all"])
M("G1-D2f-gate-module-imports-handleMessage-by-alias", TOOLS, E('const P = "mcp__soleur_platform__";', 'import { handleMessage as hm } from "../ws-handler";\nexport const STRAY_HUB = hm;\nconst P = "mcp__soleur_platform__";'), T_DB, ["the hub (ws-handler) is not a back door nothing outside tests imports handleMessage (the entry that mints a tenant client and routes approval_decide)"])
M("G1-D2g-gate-module-imports-decide-directly", TOOLS, E('const P = "mcp__soleur_platform__";', 'import { decideApproval } from "./decide";\nexport const STRAY_DECIDE = decideApproval;\nconst P = "mcp__soleur_platform__";'), T_DB, ["the decide path is unreachable from anything the agent can reach canUseTool, the gate flow and the service wrappers cannot reach decide.ts"])
M("G1-DB3-template-built-rpc-name-in-a-tool-builder", GHT, E('import { reportApprovalOp } from "./approval/ops";', 'import { reportApprovalOp } from "./approval/ops";\nexport const STRAY_RPC = (c: { rpc: (n: string) => unknown }) => c.rpc(`decide_${"approval"}`);'), T_DB, residual="a run-time assembled RPC name is invisible to the name grep (the import-graph conjuncts still hold because the builder imports no decide module)")
M("G1-D3-review-answer-can-resolve-an-approval", WSH, E('if (typeof msg.gateId === "string" && hasApprovalWaiter(msg.gateId)) {', "if (false) {"), T_WS, ["cross-kind resolution bypass: a review gate and an approval can never resolve each other review_gate_response carrying an approval's id does not wake the waiter, does not decide, and is refused"])
M("G1-D4-reattach-skips-hash-verification", REATT, E("}) === approval.action_sha256;", "}) !== '';"), T_WS, ["a row whose stored action does not hash to the bound value is never rendered (the card cannot disagree with the hash)"])
M("G1-D5-card-truncates-the-body", "server/approval/render.ts", E('row("BODY", str(f.body), "block"),', 'row("BODY", str(f.body).slice(0, 40), "block"),', count=2), T_REND, ["a 100 KB body is rendered in full (no ellipsis, no +N more)"])
M("G1-WS1-ws-decision-hard-coded-to-approve", WSH, E("          id: msg.approvalId,\n          decision: msg.decision,\n", '          id: msg.approvalId,\n          decision: "approve",\n'), T_WS, ["a DENY decision sends p_decision 'deny' to the RPC, reports the rejected row and wakes the waiter with 'rejected'"])
M("G1-WS2-ws-decision-hard-coded-to-deny", WSH, E("          id: msg.approvalId,\n          decision: msg.decision,\n", '          id: msg.approvalId,\n          decision: "deny",\n'), T_WS, ["approval_decide decides through the tenant client of the SOCKET user, with no actor parameter, and reports the outcome"])
M("G1-WS3-ws-wakes-the-waiter-on-pending", WSH, E('if (row.status !== "pending") wakeApprovalWaiter(row.id, row.status);', "wakeApprovalWaiter(row.id, row.status);"), T_WS, ["approval_decide a closed conversation (still pending) does not wake the waiter"])
M("G1-RA1-reattach-call-deleted-at-resume_stream", WSH, E("    reattachApprovals(userId, verifiedConvId, attachWorkspace);\n", ""), T_WS, ["reattach re-send attach site: resume_stream flag on: the live card is re-sent"])
M("G1-RA2-reattach-call-deleted-at-context_path", WSH, E("              reattachApprovals(userId, row.id, attachWorkspace);\n", ""), T_WS, ["reattach re-send attach site: start_session with resumeByContextPath (context_path) flag on: the live card is re-sent"])
M("G1-RA3-reattach-call-deleted-at-resume_session", WSH, E("        reattachApprovals(userId, msg.conversationId, { workspaceId: resumeWorkspaceId });\n", ""), T_WS, ["reattach re-send attach site: resume_session flag on: the live card is re-sent"])

# ---- 10. Harness row (a): the real-SDK probe assertions (static checker over COMMENT-STRIPPED source) ---------------------------------
M("P1-probe-no-invoked-assertion", PROBE, E('} else if (!r.invoked) verdict = "BYPASS";', "} else if (false) verdict = \"BYPASS\";"), STATIC, ["probe: a case where canUseTool was never invoked is the BYPASS verdict"])
M("P2-probe-deny-not-required-to-be-honoured", PROBE, E('verdict = denyHonoured && r.tier === "gated" ? "ok" : "FAIL";', 'verdict = r.tier === "gated" ? "ok" : "FAIL";'), STATIC, ["probe: ok requires the deny to be honoured and the tier gated"])
M("P3-probe-bypass-does-not-fail-the-run", PROBE, E('if (verdict === "BYPASS" || verdict === "FAIL" || verdict === "CANARY-NOT-BYPASSING") failed = true;', 'if (verdict === "FAIL" || verdict === "CANARY-NOT-BYPASSING") failed = true;'), STATIC, ["probe: a BYPASS, FAIL or non-bypassing canary fails the run"])
M("P4-probe-exit-code-ignores-failure", PROBE, E("process.exit(failed ? 1 : cantRun ? 3 : diagnostic ? 4 : 0);", "process.exit(cantRun ? 3 : diagnostic ? 4 : 0);"), STATIC, ["probe: the exit code is 1 when a case failed"])
M("P5-probe-never-records-that-the-stub-ran", PROBE, E("if (s.name === c.tool) handlerRan = true;", "void 0;"), STATIC, ["probe: the stub body records that it ran (handlerRan)"])
M("P6-probe-invoked-hard-coded", PROBE, E("return { attempted, invoked: seen.includes(target), tier,", "return { attempted, invoked: true, tier,"), STATIC, ["probe: invoked comes from the names production canUseTool saw"])
M("P7-probe-anchor-survives-only-in-a-comment", PROBE, E('} else if (!r.invoked) verdict = "BYPASS";', '} else if (false) verdict = "BYPASS"; /* } else if (!r.invoked) verdict = "BYPASS"; */'), STATIC, ["probe: a case where canUseTool was never invoked is the BYPASS verdict"])
M("P8-probe-behaviour-hard-coded-to-deny", PROBE, E("behaviors.push(String(r?.behavior));", 'behaviors.push("deny");'), STATIC, ["probe: the decision recorded is the one production canUseTool returned"])
M("P9-probe-approver-says-approve", PROBE, E('return "Reject"; },', 'return "Approve"; },'), STATIC, ["probe: the probe approver answers Reject, so a bypass would be the only way the stub runs"])
M("P10-probe-tier-hard-coded-gated", PROBE, E("if (toolName === target) tier = getToolTier(toolName);", 'if (toolName === target) tier = "gated";'), STATIC, ["probe: the tier is read from the production tier map"])
M("P11-probe-never-records-the-tool-call", PROBE, E("      seen.push(toolName);\n", ""), STATIC, ["probe: invoked comes from the names production canUseTool saw"])

# ---- 11. The production gate-deps factory (gate.ts): the "injected seam" class (round-2 FD-1) ------------------------------------
K_GD_GRANTS = ["createApprovalGateDeps: the grants object exposes the SAME ExecutionGrants object it was given",
               "createApprovalGateDeps: the grants object a gate run through the factory's deps turns THAT object enforcing"]
M("G1-GD1-factory-builds-a-private-grants-object", GD, [E('import type { ExecutionGrants } from "./grants";', 'import { ExecutionGrants } from "./grants";'), E("    grants: args.grants,", "    grants: new ExecutionGrants(),")], T_GD, K_GD_GRANTS + ["composed: factory deps -> gate -> the real kb_share_create handler, over one shared grants object approved in W1 but the active workspace moved to W2"])
M("G1-GD2-factory-consume-always-releases", GD, E("    consume: (p) => consumeApproval(svc(), p),", "    consume: async () => ({ consumed: true }),"), T_GD, ["createApprovalGateDeps: RPC forwarding consume forwards consume_approval with the id, the hash and the conversation"])
M("G1-GD3-factory-readstatus-always-approved", GD, E("      return row ? row.status : null;", '      return row ? "approved" : null;'), T_GD, ["readStatus forwards get_approval_status with the id and returns the row's own status"])
M("G1-GD4-factory-flag-defaults-on", GD, E("isEnabled: args.isEnabled ?? (() => isApprovalQueueEnabled({ userId: args.userId, workspaceId: args.workspaceId })),", "isEnabled: args.isEnabled ?? (async () => true),"), T_GD, ["the default isEnabled reads the REAL approval-queue flag with the user and the workspace", "the default is OFF when the flag is off or unreadable (never on by default)"])
M("G1-GD5-factory-flag-read-without-the-workspace", GD, E("isApprovalQueueEnabled({ userId: args.userId, workspaceId: args.workspaceId })", "isApprovalQueueEnabled({ userId: args.userId, workspaceId: args.userId })"), T_GD, ["the default isEnabled reads the REAL approval-queue flag with the user and the workspace"])
M("G1-GD6-factory-workspace-id-is-not-the-sessions", GD, E("    workspaceId: args.workspaceId,\n    grants: args.grants,", "    workspaceId: args.userId,\n    grants: args.grants,"), T_GD, ["exposes the SAME ExecutionGrants object it was given"])
M("G1-GD7-factory-viewer-always-owner", GD, E('return data === true ? "owner" : "member";', 'return "owner";'), T_GD, ["is 'member' for false, null and any non-true answer"])
M("G1-GD8-factory-viewer-read-error-ignored", GD, E('if (error) throw readFailed("viewer role", (error as { code?: unknown }).code);', ""), T_GD, ["a read error is thrown (the gate reports it and shows the read-only card); it is never an owner"])
M("G1-GD9-factory-viewer-asks-about-another-user", GD, E("p_user_id: args.userId }", "p_user_id: args.workspaceId }"), T_GD, ["is 'owner' only for a clean `true`, asked of is_workspace_owner for THIS workspace and user"])
M("G1-GD10-factory-require-repo-deleted", GD, E('if (!args.repoSlug) throw new Error("no connected repository to bind");', ""), T_GD, ["push / PR / trigger with NO connected repository throw (nothing to bind)"])
M("G1-GD11-factory-pr-repo-constant", GD, E('checkPullRequestBranches(snapshot, args.pullRequestBase);\n          return { repo: requireRepo() };', 'checkPullRequestBranches(snapshot, args.pullRequestBase);\n          return { repo: "example/constant" };'), T_GD, ["PR: the connected repository only"])
M("G1-GD12-factory-push-head-is-a-constant", GD, E("headSha: await headSha(args.workspacePath, pushableBranch(snapshot.branch)) }", 'headSha: "0".repeat(40) }'), T_GD, ["push: the connected repository and the commit of the NAMED branch, read in the workspace path"])
M("G1-GD13-factory-push-head-read-from-the-wrong-path", GD, E("await headSha(args.workspacePath,", 'await headSha(".",'), T_GD, ["push: the connected repository and the commit of the NAMED branch, read in the workspace path"])
M("G1-GD14-factory-push-repo-is-a-constant", GD, E("return { repo: requireRepo(), headSha:", 'return { repo: "example/constant", headSha:'), T_GD, ["push: the connected repository and the commit of the NAMED branch, read in the workspace path"])
M("G1-GD15-factory-reply-recipient-is-a-constant", GD, E("return { recipient: sender };", 'return { recipient: "constant@example.test" };'), T_GD, ["email_reply: the STORED sender of the owner-scoped inbound item"])
M("G1-GD16-factory-reply-reads-another-row", GD, E('.select("id, sender").eq("id", messageId)', '.select("id, sender").eq("id", args.userId)'), T_GD, ["email_reply: the STORED sender of the owner-scoped inbound item"])
M("G1-GD17-factory-reply-empty-sender-accepted", GD, E('typeof sender !== "string" || sender.length === 0', 'typeof sender !== "string"'), T_GD, ["email_reply: no message id, a read error, or an empty / non-string sender throws"])
M("G1-GD18-factory-reply-read-error-ignored", GD, E("          if (error) throw readFailed(\"reply target\", (error as { code?: unknown }).code);\n", ""), T_GD, ["email_reply: no message id, a read error, or an empty / non-string sender throws", "email_reply: a read error (with or without a row) and a failed tenant client are server faults, never invalid input"])
M("G1-GD19-factory-pushes-again-on-a-re-ask", GD, E("if (!created || !notify) return;", "if (!notify) return;"), T_GD, ["pushes only for a NEW request the database said to notify about"])
M("G1-GD20-factory-undelivered-push-is-silent", GD, E('if (!delivered) throw new Error("approval notification not delivered");', ""), T_GD, ["a dispatch that reaches nobody throws, so the gate reports approval-notify-failed"])
M("G1-GD21-factory-service-client-not-memoised", GD, E("(service ??= (args.serviceClient", "(service = (args.serviceClient"), T_GD, ["the service client is created once and reused across calls"])
M("G1-GD22-factory-head-read-in-the-process-cwd", WH, E("    const ws = kernelRealpathSync(workspacePath);", '    const ws = kernelRealpathSync(".");'), T_GD, ["push binds the branch of THE WORKSPACE PATH (not the process cwd's repository), as a bare commit sha"])
M("G1-GD23-factory-head-body-not-newline-stripped", WH, E("    loose = stripOneNewline(readSmallRegularFile(refPath, REF_MAX_BYTES));", "    loose = readSmallRegularFile(refPath, REF_MAX_BYTES);"), T_GD, ["push binds the branch of THE WORKSPACE PATH (not the process cwd's repository), as a bare commit sha"])
M("G1-GD25-factory-default-tenant-client-is-built-for-the-workspace", GD, E("getFreshTenantClient(args.userId)", "getFreshTenantClient(args.workspaceId)"), T_GD, ["the default tenant client is getFreshTenantClient(userId): the USER id, never the workspace id"])
M("G1-GD26-factory-default-service-client-is-not-createServiceClient", GD, E("toApprovalRpcClient(createServiceClient())", "toApprovalRpcClient({ rpc: async () => ({ data: null, error: null }) })"), T_GD, ["the default service client is createServiceClient (service role), never the tenant client"])
M("G1-GD27-factory-default-notifier-gets-the-user-not-the-workspace", GD, E("(args.notifyRequested ?? notifyApprovalRequested)(approvalId, args.workspaceId, expiresAt)", "(args.notifyRequested ?? notifyApprovalRequested)(approvalId, args.userId, expiresAt)"), T_GD, ["the default notifier forwards a newly created request to the real notify path with the approval id, the workspace id and the expiry"])
M("G1-GD28-factory-default-notifier-is-not-the-real-notify-path", GD, E("args.notifyRequested ?? notifyApprovalRequested", "args.notifyRequested ?? (async () => true)"), T_GD, ["the default notifier forwards a newly created request to the real notify path with the approval id, the workspace id and the expiry"])
M("G1-GD24-factory-head-shape-unchecked", GD, E('if (!COMMIT_SHA_RE.test(sha)) throw new PushBranchRefError("not_hex40");', ""), T_GD, equivalent="`readWorkspaceBranchSha` returns a value only after `HEX40.test` passed on it (classifyBody, classifyHeadBody and packedRefSha each return the matched 40-hex string and throw for everything else, a 64-hex id included), and `COMMIT_SHA_RE` admits exactly that shape plus 64-hex, so the gate-side check can never reject what the reader returned; surveyed input shapes: a loose branch, a packed-only branch, a missing branch (undefined, refused above), a 64-hex body (the reader throws not_hex40 first), a garbage body (the reader throws first). No input reaches the shape check with a non-sha. Defence in depth for a future change of the reader.")
M("G1-GD29-factory-head-read-failure-not-reported", GF, E('else reportApprovalOp("headReadFailed", null, { ...op, tags: { reason }, extra: { reason } });', "else void 0;"), T_GF, ["is a failed read: the unavailable text and exactly one error with the reason, never a second bind-failed event"])
M("G1-GD30-factory-head-read-failure-hands-the-error-to-the-reporter", GF, E('reportApprovalOp("headReadFailed", null,', 'reportApprovalOp("headReadFailed", err,'), T_GF, ["is a failed read: the unavailable text and exactly one error with the reason, never a second bind-failed event"])

# ---- 12. Sticky enforcement, grants refused / key unavailable ops, push without a commit, consume-reject frames (round-2 Q3/Q5/Q6/Q8) --
K_STICKY = [": flag on, then off, on ONE ExecutionGrants object -> terminal unavailable deny, no review card, no request"]
M("G1-ST1-flag-off-after-enforcing-falls-back-to-the-legacy-card", GF, E("    if (a.approval.grants.enforcing) {\n      a.logDecision", "    if (false) {\n      a.logDecision"), T_GF, K_STICKY, blast=0.3)
M("G1-ST2-flag-off-after-enforcing-allows", GF, E('a.logDecision(a.toolName, "deny", "approval flow unavailable after it ran in this session");\n      return deny(APPROVAL_UNAVAILABLE_DENY);', 'a.logDecision(a.toolName, "deny", "approval flow unavailable after it ran in this session");\n      return a.allow(a.toolInput);'), T_GF, K_STICKY, blast=0.3)
M("G1-ST3-flag-off-always-denies-even-before-the-flow-ran", GF, E("    if (a.approval.grants.enforcing) {\n      a.logDecision", "    if (true) {\n      a.logDecision"), T_GF, ["a session the flow NEVER ran in still falls back to the legacy gate when the flag is off"], blast=0.3)
M("G1-ST4-grants-required-grants-optional-github", GHT, E("\n  grants: ExecutionGrants;", "\n  grants?: ExecutionGrants;"), T_BGR, ["'buildGithubTools': the options interface 'BuildGithubToolsOpts' has a non-optional"])
M("G1-ST5-grants-required-grants-optional-kb-share", KBS, E("\n  grants: ExecutionGrants;", "\n  grants?: ExecutionGrants;"), T_BGR, ["'buildKbShareTools': the options interface 'BuildKbShareToolsOpts' has a non-optional"])
M("G1-ST6-grants-required-grants-optional-settings", WSET, E("\n  grants: ExecutionGrants;", "\n  grants?: ExecutionGrants;"), T_BGR, ["'buildWorkspaceSettingsTools': the options interface 'BuildWorkspaceSettingsToolsOpts' has a non-optional"])
M("G1-ST7-grants-required-builder-takes-another-type", GHT, E("export function buildGithubTools(opts: BuildGithubToolsOpts)", "export function buildGithubTools(opts: Partial<BuildGithubToolsOpts>)"), T_BGR, ["'buildGithubTools' takes its options as 'BuildGithubToolsOpts'"])
M("G1-PG1-push-grant-without-a-commit-pushes-head", GHT, E('if (grant.kind === "granted" && !grant.binding.headSha) {', "if (false) {"), T_PUSHG, ["a grant that carries no headSha REFUSES (never pushes HEAD) and is reported as commit_mismatch"])
M("G1-PG2-push-grant-without-a-commit-refuses-unreported", GHT, E('reportGrantRefused(toolName, "commit_mismatch");', ""), T_SINK, ["commit_mismatch: a push grant that carries no headSha refuses (never pushes HEAD)"])
M("G1-PG3-approved-commit-unavailable-refuses-unreported", GHT, E('reportGrantRefused(toolName, "commit_unavailable");', ""), T_SINK, ["commit_unavailable: the approved commit cannot be pushed"])
# ---- 12b. cc strict push handler (#11636): `requireGrant` makes a `legacy` (no gate-written grant) outcome a refusal -----------
K_RG = ["buildGithubPushBranchTool (requireGrant: true, the cc registration) enforcing false + no grant => refused as grant_missing, reported, and pushBranch is NOT called"]
M("G1-RG1-cc-push-handler-runs-without-a-gate-grant", GHT, E('if (grant.kind === "legacy" && requireGrant) {', "if (false) {"), T_PUSHG, K_RG)
M("G1-RG2-cc-push-handler-strict-refusal-unreported", GHT, E('reportGrantRefused(toolName, "grant_missing");', ""), T_PUSHG, K_RG)
M("G1-RG3-grants-required-require-grant-optional", GHT, E("\n  requireGrant: false;\n", "\n  requireGrant?: false;\n"), T_BGR, ["the cc push builder takes a REQUIRED `requireGrant` that selects its form (a forgotten wiring does not compile)"])
# ---- 12c. cc push registration (#11636): the dispatcher's wired-set assertion, the registrar's own gates, the hardened push -------
K_WS1 = ["the dispatcher's wired-set assertion rejects a foreign toolName (not grant-wired): the Query is built on the dark path, nothing is published, and it is reported"]
M("G1-CCR1-wired-set-assertion-call-dropped", CCD, E("        assertCcApprovalSetWired(pushRegistration.tools, pushRegistration.toolNames);\n", ""), T_RF, K_WS1)
M("G1-CCR2-registrar-flag-off-still-registers", CCP, E("  const verdict = ccPushPreconditionVerdict({ ...cheapChecks, flag: flagCheck });\n", "  const verdict = ccPushPreconditionVerdict({ ...cheapChecks, flag: true });\n"), T_CCP, ["'flag off' -> 'flag-off'; lookup and builder not called"])
M("G1-CCR3-registrar-support-persona-registers", CCP, E('  if (args.persona === "support") return done("support-persona");\n', ""), T_CCP, ["-> 'support-persona'; lookup and builder not called"])
M("G1-CCR4-platform-tool-names-drop-the-registrar-result", CCD, E("            ...approvalToolNames,\n", ""), T_RF, ["all preconditions true: the tool is registered ONCE"])
M("G1-CCR5-warm-turn-mirror-ignores-the-published-registered-set", CCD, E("          ...getCcRegisteredApprovalTools(userId, conversationId),\n", ""), T_RF, ["after a REGISTERED cold build the push tool_use does not mirror as an unregistered platform tool"])
M("G1-CCR6-push-success-result-drops-the-approved-commit", GHT, E('? { ...pushed, commit: grant.binding.headSha } : pushed;', '? pushed : pushed;'), T_PUSHG, ["a gate-written grant with a valid commit pushes exactly the approved commit with the CLOSED-OVER values"])
M("G1-CCR7-push-failure-after-consume-omits-the-spent-approval-line", GHT, E("if (requireGrant && result.isError) {", "if (false) {"), T_PUSHG, ["pushBranch failing AFTER the grant was taken: isError 'Error pushing branch: ...', the grant is spent, a retry is refused as grant_missing"])
M("G1-HD1-hardened-push-skips-the-isolated-dir-check", GAUTH, E("    assertIsolatedPushDir(hardened);\n", ""), T_GAH, ["hardened: a stray true, an unbranded object, a relative or unsafe path and a missing option are refused BEFORE a token is minted"])
M("G1-HD2-hardened-push-inherits-the-server-env", GAUTH, E("buildIsolatedGitEnv(hardened, extra)", "({ ...process.env, ...extra })"), T_GAH, ["hardened: no process.env canary, no proxy var and no GIT_SSH_COMMAND reaches the child; GIT_DIR is the isolated directory"])
M("G1-HD3-hardened-push-drops-the-hardening-args", GAUTH, E("...(owned ? HARDENED_GIT_ARGS : []), ", ""), T_GAH, ["hardened argv: credential reset, the shared hardening args, the proxy and extra-header resets, then the command"])
M("G1-HD4-strict-builder-does-not-ask-for-the-approved-push", GHT, E("...(opts.requireGrant ? { approved: approvedContext(opts) } : {}),", "...{},"), T_PUSHG, ["the approved form is cc-only: the strict builder sets it, buildGithubTools and requireGrant false leave the key ABSENT"])
# ---- 12d. fix round 1 (#11636): the published-set seam, the single outcome event, the hardened env and .git checks ----------
K_PUB = ["the wired-set assertion also guards the PUBLISHED sets immediately before the one createSdkMcpServer; each is written in exactly two places; the one-server key set is pinned"]
M("G1-CCR8-published-set-assertion-dropped", CCD, E("    assertCcApprovalSetWired(approvalTools, approvalToolNames);\n", ""), T_TC, K_PUB)
M("G1-CCR9-second-writer-of-the-published-set", CCD, E("    assertCcApprovalSetWired(approvalTools, approvalToolNames);\n", "    approvalTools = [...approvalTools];\n    assertCcApprovalSetWired(approvalTools, approvalToolNames);\n"), T_TC, K_PUB)
M("G1-CCR10-one-server-key-pin-dropped", CCD, E('    if (!Object.keys(c4McpServers).every((key) => key === "soleur_platform")) {\n      throw new Error("cc dispatcher: unexpected MCP server key beside soleur_platform");\n    }\n', ""), T_TC, K_PUB)
M("G1-CCR11-addendum-after-the-assignments-and-catch-resets-dropped", CCD, [
    E("          const addendum = ccPushPromptAddendum(\n            pushRegistration.defaultBranch as string,\n            hasPullRequestTool(pushRegistration.toolNames),\n            hasMergeTool(pushRegistration.toolNames),\n          );\n", ""),
    E("          pushPromptAddendum = addendum;", "          pushPromptAddendum = ccPushPromptAddendum(pushRegistration.defaultBranch as string);"),
    E("        approvalTools = [];\n        approvalToolNames = [];\n        pushPromptAddendum = undefined;\n", ""),
  ], T_RF, ["the prompt addendum THROWS (a null defaultBranch) after a valid wired result: nothing is published"])
M("G1-CCR12-wired-set-assertion-accepts-a-duplicate-name", CCP, E("  if (new Set(toolNames).size !== toolNames.length) {", "  if (false) {"), T_CCP, ["rejects the same wired name registered twice (one-to-one by position, but a duplicate) with a static message that echoes no name"])
M("G1-CCR13-failure-reasons-emit-a-second-info-event", CCP, E('new Set(["registered"]);', 'new Set(["registered", "flag-error"]);'), T_CCP, ["only the registered case emits the outcome event; each failure is reported ONCE, by its own op-tagged mirror (no second info event)"])
M("G1-CCR14-segment-guard-accepts-the-current-directory", RPB, E("/^(?!\\.{1,2}$)[A-Za-z0-9._-]+$/", "/^[A-Za-z0-9._-]+$/"), T_CCP, ["'an owner of one dot' -> 'no-repo-or-installation'; lookup and builder not called"])
M("G1-CCR15-addendum-gains-an-exception-sentence", CCP, E('"Never set force.\\n" +', '"Never set force. Exception: a branch named release/* is fine.\\n" +'), T_CCP, ["the full text is pinned (an added exception or sentence is a failure, not a pass)"])
M("G1-CCR16-spent-approval-line-claims-nothing-was-pushed", GHT, E("The branch may or may not have been pushed: tell the user the push failed and why, and ask them to check the remote branch before you ask for a new approval.", "Tell the user that nothing was pushed and why before you try again."), T_PUSHG, ["the approval-spent line never claims 'nothing was pushed': a timeout or killed child can fail a push the remote already accepted"])
M("G1-HD5-hardened-env-drops-the-protocol-clamp", HENV, E("  env.GIT_ALLOW_PROTOCOL = HARDENED_ALLOW_PROTOCOL;\n", ""), T_GAU, ["hardened: with the production clamp (GIT_ALLOW_PROTOCOL=https) a local-path push is refused, not performed"])
M("G1-HD7-hardened-args-drop-the-follow-tags-reset", HENV, E('  "-c",\n  "push.followTags=false",\n', ""), T_GAH, ["hardened argv: credential reset, the shared hardening args, the proxy and extra-header resets, then the command"])
M("G1-HD8-isolated-dir-allows-an-alternates-chain-file", ISOD, E('        if (name === "info" && (e.name === "alternates" || e.name === "http-alternates")) {\n          if (e.name === "http-alternates") throw new IsolatedPushDirRefusal("object_store_redirect");\n          let st;\n          try {\n            st = lstatSync(join(objects, name, e.name));\n          } catch (err) {\n            if (isEnoent(err)) return;\n            throw err;\n          }\n          if (!isInertSandboxAlternatesAnchor(st)) {\n            throw new IsolatedPushDirRefusal("object_store_redirect");\n          }\n        }\n', ""), T_ISO, ["objects/info/alternates present (git follows the chain)", "objects/info/http-alternates present (git follows the chain)"])
M("G1-HD9-isolated-dir-follows-object-store-entry-symlinks", ISOD, E('        if (kind === "other") throw new IsolatedPushDirRefusal("object_store_redirect");\n', ""), T_ISO, ["a symlinked pack file", "a symlinked loose OBJECT inside a fan-out directory"])
M("G1-HD10-isolated-dir-accepts-a-symlinked-git-dir", ISOD, E('  if (wrapFs(() => kernelRealpathSync(gitDir)) !== gitDir) throw new IsolatedPushDirRefusal("git_dir_not_plain");\n', ""), T_ISO, ["a symlinked .git to a complete copy"])
M("G1-HD11-approved-preparation-has-no-deadline", PUSH, E("      current.startPreparation();\n", ""), T_HARD, ["the deadline of the preparation covers the check"])
M("G1-HD12-hardened-isolation-guard-runs-after-the-token-mint", GAUTH, [E('  if (hardened !== undefined) {\n    assertIsolatedPushDir(hardened);\n    if (execOpts.cwd !== undefined) throw new Error("hardened git invocation takes no cwd of its own");\n  }\n', ""), E("  if (!TOKEN_FORMAT_RE.test(token)) {\n    // Log-warn only", '  if (hardened !== undefined) {\n    assertIsolatedPushDir(hardened);\n    if (execOpts.cwd !== undefined) throw new Error("hardened git invocation takes no cwd of its own");\n  }\n  if (!TOKEN_FORMAT_RE.test(token)) {\n    // Log-warn only')], T_GAH, ["hardened: runs with cwd = the isolated directory, placed after the option spread (a caller cwd is refused, never overridden)", "hardened: a stray true, an unbranded object, a relative or unsafe path and a missing option are refused BEFORE a token is minted"])
M("G1-HD13-shared-hardening-args-lose-the-hooks-path", GHARD, E('"core.hooksPath=/dev/null"', '"core.sparseCheckout=false"'), T_CSC, ["R-8c: `-c core.attributesFile=/dev/null`, `core.fsmonitor=false` and `core.hooksPath=/dev/null` each hold on their own"])  # the isolated push reads no hooks directory at all (9b), so the shared constant is defence in depth for the cc push and LIVE for the Inngest handler steps; the Inngest consumer test is the detector that still measures it
M("G1-HD14-hardened-env-allowlist-gains-a-server-secret", HENV, E('  "SSL_CERT_DIR",\n];', '  "SSL_CERT_DIR",\n  "ANTHROPIC_API_KEY",\n];'), T_GAH, ["hardened: the child env is EXACTLY the allowlist (those that are set) + the shared hardening env + the pins + the askpass wiring"])
M("G1-HD16-isolated-dir-walk-skips-the-loose-fan-out-directories", ISOD, E('    if (kind === "dir" && (e.name === "pack" || e.name === "info" || FAN_OUT.test(e.name))) subdirs.push(e.name);\n', '    if (kind === "dir" && (e.name === "pack" || e.name === "info")) subdirs.push(e.name);\n'), T_ISO, ["a symlinked loose OBJECT inside a fan-out directory"])
# ---- 12e. ADR-309 flip item 9b: the isolated GIT_DIR push and the no-git workspace HEAD reader (Guard 1 of the 9b plan: the git child that carries the token reads no config, hook, ref, index or redirect file from the workspace) ----
M("G1-ISO1-env-git-dir-is-not-the-isolated-directory", HENV, E("  env.GIT_DIR = dir.gitDir;\n", '  env.GIT_DIR = dir.alternateObjectDirectory.replace(/\\/objects$/, "");\n'), T_GAH, ["hardened: no process.env canary, no proxy var and no GIT_SSH_COMMAND reaches the child; GIT_DIR is the isolated directory"])
M("G1-ISO2-creator-copies-the-workspace-config", ISOD, E('writeFileSync(join(dir, "config"), ISOLATED_CONFIG, { mode: 0o600 });', 'writeFileSync(join(dir, "config"), readSmallRegularFile(join(objects, "..", "config"), SHALLOW_MAX_BYTES), { mode: 0o600 });'), T_ISO, ["writes exactly HEAD, config and empty object/ref directories, with the workspace objects as the only alternate"])
M("G1-ISO3-hardened-commit-check-runs-with-the-server-env", ISOL, E("            env,\n", "            env: process.env,\n"), T_GAH, ["the child runs in the isolated directory with its environment, never the server's, and is always bounded"])
M("G1-ISO6-askpass-script-written-outside-the-isolated-directory", GAUTH, E("(owned ? writeAskpassScriptTo(owned.gitDir) : writeAskpassScript());", "writeAskpassScript();"), T_GAH, ["hardened: the askpass script lives INSIDE the isolated directory (not $HOME) and is gone after the call"])
M("G1-ISO7-hardened-child-cwd-not-set", GAUTH, E("      ...(owned ? { cwd: owned.gitDir } : {}),\n", ""), T_GAH, ["hardened: runs with cwd = the isolated directory, placed after the option spread (a caller cwd is refused, never overridden)"])
M("G1-ISO7b-hardened-child-cwd-before-the-option-spread", GAUTH, E("      ...execOpts,\n      // Hardened: the isolated directory, AFTER the spread so nothing the caller passed can place the child elsewhere.\n      ...(owned ? { cwd: owned.gitDir } : {}),\n", "      ...(owned ? { cwd: owned.gitDir } : {}),\n      ...execOpts,\n"), T_GAH, equivalent="the spread order only matters if `execOpts.cwd` can be set on a hardened call, and `gitWithInstallationAuth` refuses any caller cwd before the token is minted (`execOpts.cwd !== undefined` throws), so `execOpts` carries no cwd to override; surveyed input shapes: no cwd, a relative cwd, an absolute cwd, an empty-string cwd (all but the first throw first). The placement after the spread is defence in depth for a future relaxation of the refusal.")
M("G1-ISO8-child-keeps-the-server-home", HENV, E("  env.HOME = dir.gitDir;\n", ""), T_GAH, ["hardened: the child env is EXACTLY the allowlist (those that are set) + the shared hardening env + the pins + the askpass wiring"])
M("G1-ISO9-child-loses-the-alternate-object-directory", HENV, E("  if (dir.alternate !== undefined) env.GIT_ALTERNATE_OBJECT_DIRECTORIES = dir.alternate;\n", ""), T_GAH, ["hardened: the child env is EXACTLY the allowlist (those that are set) + the shared hardening env + the pins + the askpass wiring"])
M("G1-ISO10-creator-places-the-directory-under-tmpdir", ISOD, E("const pushRoot = join(home, SOLEUR_PUSH_ROOT);", "const pushRoot = join(process.env.TMPDIR ?? home, SOLEUR_PUSH_ROOT);"), T_ISO, ["placement: under $HOME/.soleur-push, never under the workspace, TMPDIR (= os.tmpdir() here), the session tmp root or the workspaces root"])
M("G1-ISO11-creator-allows-a-home-under-a-forbidden-root", ISOD, E('  if (underAny(home, roots)) throw new IsolatedPushDirRefusal("setup_failed");\n', ""), T_ISO, ["a HOME under the workspace, TMPDIR, the session tmp root, WORKSPACES_ROOT or WORKTREE_ROOT refuses as setup_failed and creates nothing"])
M("G1-ISO12-creator-accepts-a-symlinked-push-root", ISOD, E('    if (realpathSync(pushRoot) !== pushRoot) throw new IsolatedPushDirRefusal("setup_failed");\n', ""), T_ISO, ["a pre-existing .soleur-push that is a symlink elsewhere refuses as setup_failed and writes nothing through it"])
M("G1-ISO13-creator-accepts-a-non-hex-shallow-line", ISOD, E('  for (const l of lines) if (!HEX40.test(l)) throw new IsolatedPushDirRefusal("shallow_invalid");\n', ""), T_ISO, ["an oversized shallow (over 64 KiB), a non-hex line, a short hex line, an uppercase line and a symlinked shallow"])
M("G1-ISO14-creator-accepts-an-alternate-path-that-splits-the-list", ISOD, E('  if (!isSafeGitPath(objects)) throw new IsolatedPushDirRefusal("alternate_path_unsafe");\n', ""), T_ISO, ["a workspace path containing ':' (it would split GIT_ALTERNATE_OBJECT_DIRECTORIES)"])
M("G1-ISO15-creator-skips-the-env-path-check", ISOD, E("  assertEnvPathsSafe(roots);\n", ""), T_ISO, ["under any agent-writable root is refused as env_path_unsafe", "a PATH entry that is a SYMLINK resolving into a root is refused"])
M("G1-ISO16-safe-path-rule-admits-the-list-separator", HENV, E(r'!/[:"\\\n\0]/.test(p)', r'!/["\\\n\0]/.test(p)'), T_ISO, ["a workspace path containing ':' (it would split GIT_ALTERNATE_OBJECT_DIRECTORIES)"])  # the it.each case 'refuses a path containing ":"' fails too; a double quote in a kill name does not survive the harness TSV hop
M("G1-ISO17-isolated-dir-brand-not-checked", HENV, E("    (v as Record<symbol, unknown>)[ISOLATED_PUSH_DIR_BRAND] !== true ||\n", ""), T_GAH, ["hardened: a stray true, an unbranded object, a relative or unsafe path and a missing option are refused BEFORE a token is minted"])
M("G1-ISO18-object-store-walk-unbounded", ISOD, E('        if (--budget < 0) throw new IsolatedPushDirRefusal("object_store_too_large");\n', ""), T_ISO, ["an object-store walk above the entry cap is refused as object_store_too_large (not tamper), and a store just under it passes"])
M("G1-ISO19-dispose-does-not-remove", ISOD, E("      rmSync(created, { recursive: true, force: true });\n", ""), T_ISO, ["dispose() removes the directory, is idempotent, and tolerates it already being gone"])
M("G1-ISO20-creator-failure-leaves-the-directory", ISOD, E("        rmSync(dir, { recursive: true, force: true });\n", ""), T_ISO, ["an injected write failure at EVERY write step maps to setup_failed, leaves no directory and leaks no path"])
M("G1-ISO21-approved-refusal-not-reported", PUSH, E("  const facts = { reason, ...(stage ? { stage } : {}) };\n  reportSilentFallback(null, {", "  const facts = { reason, ...(stage ? { stage } : {}) };\n  void ({"), T_HARD, [".git is a file"])
M("G1-ISO22-env-path-unsafe-reads-as-commit-unavailable", PUSH, E("  env_path_unsafe: SERVER_PROBLEM_TEXT,\n", "  env_path_unsafe: undefined,\n"), T_HARD, ["nothing pushed env_path_unsafe"])
M("G1-ISO23-push-timeout-reads-as-nothing-landed", PUSH, E('new Error(failureClass === "timeout" ? PUSH_TIMED_OUT_TEXT : `Git push failed: ${text}`)', 'new Error(`Git push failed: ${text}`)'), T_HARD, ["a timeout says the push MAY have landed (never reads as 'nothing landed') and is reported as class timeout"])
M("G1-ISO24-failed-push-after-consume-not-reported", PUSH, E("  if (!reported) reportPushFailed(failureClass, cause);\n", ""), T_HARD, ["is reported with the closed enum only", "a timeout says the push MAY have landed (never reads as 'nothing landed') and is reported as class timeout"])
M("G1-ISO25-approved-push-accepts-a-non-sha-commit", PUSH, E("if (commitSha === undefined || !HEX40.test(commitSha)) throw", "if (commitSha === undefined) throw"), T_HARD, ["a commit id that is a 64-hex (sha256-shaped) id is refused as sha_invalid before a run exists", "a commit id that is uppercase hex is refused as sha_invalid before a run exists", "a commit id that is too short is refused as sha_invalid before a run exists", "a commit id that is not hex is refused as sha_invalid before a run exists"])
M("G1-ISO26-brand-check-accepts-a-forged-handle-for-the-workspace-git-dir", HENV, E('    !isSafeGitPath(v.alternateObjectDirectory) ||\n    !hasIsolatedShape(v.gitDir, v.alternateObjectDirectory)\n', '    !isSafeGitPath(v.alternateObjectDirectory)\n'), T_GAH, ["hardened: a stray true, an unbranded object, a relative or unsafe path and a missing option are refused BEFORE a token is minted"])
M("G1-ISO27-extra-env-overrides-a-pinned-key", HENV, E('  env.HOME = dir.gitDir;\n  return env as NodeJS.ProcessEnv;', '  env.HOME = dir.gitDir;\n  Object.assign(env, extra);\n  return env as NodeJS.ProcessEnv;'), T_GAH, ["buildIsolatedGitEnv: the allowlisted passthrough keys come from the server environment, not from extra, and the pins always win"])
M("G1-ISO28-env-check-covers-only-the-workspace", ENVP, E("return !candidates.some((c) => underAny(c, roots));", "return !candidates.some((c) => underAny(c, roots.slice(0, 1)));"), T_ISO, ["under any agent-writable root is refused as env_path_unsafe"])
M("G1-ISO29-root-check-does-not-resolve-symlinks", ENVP, E('  const resolved = resolveIfExists(path);\n  return roots.some((root) => isUnder(resolved, root) || isUnder(path, root));', '  return roots.some((root) => isUnder(path, root));'), T_ISO, ["a PATH entry that is a SYMLINK resolving into a root is refused (the resolved path is what the child runs)"])
M("G1-ISO30-root-list-drops-the-session-tmp-root", ENVP, E('    AGENT_SESSION_TMP_ROOT,\n    process.env.WORKSPACES_ROOT || WORKSPACES_ROOT_DEFAULT,\n', '    process.env.WORKSPACES_ROOT || WORKSPACES_ROOT_DEFAULT,\n'), T_ISO, ["a HOME under the workspace, TMPDIR, the session tmp root, WORKSPACES_ROOT or WORKTREE_ROOT refuses as setup_failed and creates nothing", "the mirrored root list contains every sandbox tenant deny root (a ONE-WAY subset check against workspaceTenantDenyRoots)"])
M("G1-ISO31-root-list-drops-the-worktree-root", ENVP, E('    process.env.WORKTREE_ROOT || WORKTREE_ROOT_DEFAULT,\n  ];', '  ];'), T_ISO, ["a HOME under the workspace, TMPDIR, the session tmp root, WORKSPACES_ROOT or WORKTREE_ROOT refuses as setup_failed and creates nothing", "the mirrored root list contains every sandbox tenant deny root (a ONE-WAY subset check against workspaceTenantDenyRoots)"])
M("G1-ISO32-config-parses-the-pack-reverse-index", ISOD, E('  "\\treadReverseIndex = false",\n', ""), T_ISO, ["writes exactly HEAD, config and empty object/ref directories, with the workspace objects as the only alternate", "a garbage pack .rev in the alternate is not parsed (readReverseIndex off); the same git with it on prints the corruption (control)"])
M("G1-ISO33-walk-treats-a-fifo-as-an-object", ISOD, E('  return st.isFile() ? "file" : st.isDirectory() ? "dir" : "other";\n', '  return st.isFile() || st.isFIFO() ? "file" : st.isDirectory() ? "dir" : "other";\n'), T_ISO, ["a FIFO at the approved commit's loose-object path is refused (object_store_redirect), never opened", "a FIFO named pack-<40hex>.idx is refused (object_store_redirect)"])
M("G1-ISO34-walk-treats-a-socket-as-an-object", ISOD, E('  return st.isFile() ? "file" : st.isDirectory() ? "dir" : "other";\n', '  return st.isFile() || st.isSocket() ? "file" : st.isDirectory() ? "dir" : "other";\n'), T_ISO, ["a FIFO as the objects/info entry and a unix socket under objects/pack are refused"])
M("G1-ISO35-over-cap-store-reads-as-tamper", ISOD, E('        if (--budget < 0) throw new IsolatedPushDirRefusal("object_store_too_large");', '        if (--budget < 0) throw new IsolatedPushDirRefusal("object_store_redirect");'), T_ISO, ["an object-store walk above the entry cap is refused as object_store_too_large (not tamper), and a store just under it passes"])
M("G1-ISO36-too-large-store-reads-as-commit-unavailable", PUSH, E("  object_store_too_large: `", "  object_store_too_large: undefined && `"), T_HARD, ["nothing pushed object_store_too_large"])
M("G1-ISO38-object-copy-blocks-the-event-loop", PCOPY, E("    await new Promise<void>((r) => setImmediate(r));\n", ""), T_PCOPY, ["it yields to the event loop between slices"])
M("G1-ISO39-an-ended-run-leaves-its-children-running", PSTORE, E('        for (const c of children) c.process.kill("SIGKILL");\n        resolve("aborted");', '        resolve("aborted");'), T_PSTORE, ["both hang: the deadline kills them, names the stage, and waits at most 2 s for a child that never exits", "an end event kills both and wins over the failure it causes"])
M("G1-ISO40-any-commit-check-failure-reads-as-commit-absent", PSTORE, E("if (r.ending.ok || r.ending.code === 1) throw", "if (true) throw"), T_PSTORE, ["a commit check that breaks is not `absent`"])
M("G1-ISO41-exit-status-one-is-not-commit-absent", PSTORE, E("if (r.ending.ok || r.ending.code === 1) throw", "if (r.ending.ok) throw"), T_PSTORE, ["the approved sha: malformed, absent, a tag object, and a check that cannot run"])
M("G1-ISO42-a-github-403-does-not-classify-as-auth", PUSH, E('|returned error: 40[13]|Invalid username or token|Permission to .+ denied/i.test(', '|Invalid username or token/i.test('), T_HARD, ["the REAL GitHub 403 (no contents:write) classifies as auth, not other"])
M("G1-ISO43-a-connect-timeout-classifies-as-timeout", PUSH, E('|| e?.code === "ETIMEDOUT") return "timeout";', '|| e?.code === "ETIMEDOUT" || /timed out/i.test(stderr)) return "timeout";'), T_HARD, ["a connect timeout (nothing landed) is NOT class timeout and does not say the push MAY HAVE been pushed"])
M("G1-ISO44-agent-chosen-names-are-matched-by-the-classifier", PUSH, E('  for (const line of redactAgentNames(stderr, names).split(/\\r?\\n/)) {\n', '  for (const line of stderr.split(/\\r?\\n/)) {\n'), T_HARD, ["a branch named non-fast-forward echoed by the host cannot forge the class (agent-chosen names are not matched)"])
M("G1-ISO45-refusal-reason-is-not-a-searchable-tag", PUSH, E("    tags: facts,\n", ""), T_HARD, ["the commit is not in the store"])
M("G1-ISO46-dispose-failure-reported-by-class-name", DISP, E('  const cls = typeof code === "string" && /^E[A-Z]+$/.test(code) ? code : "unknown";', '  const cls = (err as Error | undefined)?.name ?? "unknown";'), T_HARD, ["a removal that fails (EBUSY) changes neither result nor place, and is reported by code"])
M("G1-ISO47-push-failure-report-has-no-own-message", PUSH, E('    message: failureClass === "shutdown" ? PUSH_CUT_OFF_MESSAGE : PUSH_FAILED_MESSAGE,\n', ""), T_HARD, ["the REAL GitHub 403 (no contents:write) classifies as auth, not other"])
M("G1-ISO48-push-timeout-text-does-not-warn-the-branch-may-exist", PUSH, E('MAY HAVE been pushed to the remote. Ask the user to check the remote branch before asking for a new approval.', 'MAY have landed.'), T_HARD, ["a timeout says the push MAY have landed (never reads as 'nothing landed') and is reported as class timeout"])
M("G1-ISO49-infrastructure-error-text-is-static-no-cause", PUSH, E('"The push could not be prepared because of a problem on the server. Ask the user', '"The push could not be prepared. Ask the user'), T_HARD, ["nothing pushed setup_failed", "nothing pushed env_path_unsafe"])
M("G1-ISO50-missing-workspace-root-reads-as-tamper", ISOD, E('const ws = wrapFs(() => realpathSync(workspacePath), "setup_failed");', 'const ws = wrapFs(() => realpathSync(workspacePath));'), T_ISO, ["a missing .git is git_dir_not_plain; a missing workspace root is the server's own state (setup_failed)"])
M("G1-ISO51-nonexistent-home-reads-as-tamper", ISOD, E('const home = wrapFs(() => realpathSync(homeEnv), "setup_failed");', 'const home = wrapFs(() => realpathSync(homeEnv));'), T_ISO, ["HOME unset, relative (even when it exists relative to the cwd) or nonexistent refuses as setup_failed"])
M("G1-ISO52-unreadable-shallow-reads-as-tamper", ISOD, E('      if (err.code === "IO") throw new IsolatedPushDirRefusal("setup_failed");\n', ""), T_ISO, ["(skipped as uid 0) an unreadable .git/shallow (EACCES) says nothing about its content: setup_failed"])
M("G1-ISO53-creator-accepts-a-relative-workspace-path", ISOD, E('if (typeof workspacePath !== "string" || !isAbsolute(workspacePath)) throw new IsolatedPushDirRefusal("git_dir_not_plain");', 'if (typeof workspacePath !== "string") throw new IsolatedPushDirRefusal("git_dir_not_plain");'), T_ISO, ["a relative workspace path is refused even when it EXISTS relative to the current directory"])
M("G1-ISO54-creator-accepts-a-relative-home", ISOD, E('if (!homeEnv || !isAbsolute(homeEnv)) throw new IsolatedPushDirRefusal("setup_failed");', 'if (!homeEnv) throw new IsolatedPushDirRefusal("setup_failed");'), T_ISO, ["HOME unset, relative (even when it exists relative to the cwd) or nonexistent refuses as setup_failed"])
M("G1-ISO55-env-allowlist-drops-a-forwarded-key", HENV, E('export const HARDENED_ENV_ALLOWLIST: readonly string[] = [\n  "PATH",\n', 'export const HARDENED_ENV_ALLOWLIST: readonly string[] = [\n'), T_GAH, ["the allowlist is EXACTLY the forwarded set (dropping or adding any key is a red test)"])
M("G1-ISO56-creator-accepts-an-unsafe-isolated-directory-path", ISOD, E('    if (!isSafeGitPath(dir)) throw new IsolatedPushDirRefusal("setup_failed");\n', ""), T_ISO, ["a HOME whose real path contains ':' or a double quote refuses as setup_failed (the directory would be an unsafe GIT_DIR)"])
M("G1-ISO57-env-leaf-imports-fs", HENV, E('import { basename, dirname, isAbsolute, join, normalize, sep } from "node:path";\n', 'import { basename, dirname, isAbsolute, join, normalize, sep } from "node:path";\nimport { readFileSync } from "node:fs";\n'), T_GAH, ["git-hardened-env.ts is a leaf: it imports only node:path and two import-free constant modules, never the creator or fs"])
M("G1-ISO58-timeout-class-is-read-from-the-error-message", PUSH, E('|| e?.code === "ETIMEDOUT") return "timeout";', '|| e?.code === "ETIMEDOUT" || /timeout exceeded/i.test(String((err as Error | undefined)?.message))) return "timeout";'), T_HARD, ["stderr text that says 'timeout exceeded' cannot forge class timeout"])
M("G1-ISO59-branch-redaction-is-a-blind-substring-removal", PUSH, E('    out = out.replace(new RegExp(token, "g"), " ");', '    out = out.split(names.branch).join("");'), T_HARD, ["a one-letter branch (a) does not eat letters", "a one-letter branch (e) does not eat letters", "a one-letter branch (o) does not eat letters"])
M("G1-ISO60-slug-removal-joins-its-neighbours", PUSH, E('  if (names.slug) out = out.split(names.slug).join(" ");', '  if (names.slug) out = out.split(names.slug).join("");'), T_HARD, ["removing the slug cannot JOIN its neighbours into a class word"])
M("G1-ISO61-branch-redaction-misses-the-refs-heads-spelling", PUSH, E('(?:refs/heads/)?${escapeRegExp', '${escapeRegExp'), T_HARD, ["the ref spelled refs/heads/<branch> in a host echo"])
M("G1-ISO62-branch-redaction-has-no-left-boundary", PUSH, E('(?<![A-Za-z0-9_./-])(?:refs/heads/)?', '(?:refs/heads/)?'), T_HARD, ["a one-letter branch against the 'remote:' line prefix"])
M("G1-ISO63-extra-env-keys-are-not-restricted", HENV, E('    if (!EXTRA_ENV_KEYS.has(key)) throw new Error("hardened git invocation: environment key is not allowed");\n', ""), T_GAH, ["buildIsolatedGitEnv: extra carrying GIT_EXEC_PATH is refused", "buildIsolatedGitEnv: extra carrying PATH is refused", "buildIsolatedGitEnv: extra carrying LD_PRELOAD is refused", "buildIsolatedGitEnv: extra carrying GIT_CONFIG_COUNT is refused"], blast=0.9)
M("G1-ISO64-extra-env-keys-gain-git-exec-path", HENV, E('  "GIT_SSL_CAINFO",\n]);', '  "GIT_SSL_CAINFO",\n  "GIT_EXEC_PATH",\n]);'), T_GAH, ["buildIsolatedGitEnv: extra carrying GIT_EXEC_PATH is refused"])
M("G1-ISO65-extra-env-keys-gain-path", HENV, E('  "GIT_SSL_CAINFO",\n]);', '  "GIT_SSL_CAINFO",\n  "PATH",\n]);'), T_GAH, ["buildIsolatedGitEnv: extra carrying PATH is refused"])
M("G1-ISO66-extra-env-keys-drop-the-installation-token", HENV, E('  "GIT_INSTALLATION_TOKEN",\n  "GIT_USERNAME",\n', '  "GIT_USERNAME",\n'), T_GAH, ["buildIsolatedGitEnv: the production authEnv and the test-only GIT_SSL_CAINFO seam are accepted and land in the child env"], blast=0.9)
M("G1-ISO67-vanished-entry-reads-as-an-error", ISOD, E('    if (isEnoent(err)) return "gone";\n', ""), T_ISO, ["a FIFO entry that vanishes before its lstat is skipped"])
M("G1-ISO68-vanished-directory-reads-as-tamper", ISOD, E('      if (mayBeGone && isEnoent(err)) return;\n', ""), T_ISO, ["a fan-out directory that vanishes before its scan is skipped", "the pack and info directories are scanned the same way"])
M("G1-ISO69-vanished-objects-directory-is-skipped-too", ISOD, E('      if (mayBeGone && isEnoent(err)) return;\n', '      if (isEnoent(err)) return;\n'), T_ISO, ["every other errno on that scan stays an infrastructure refusal"])
M("G1-ISO70-any-scan-error-reads-as-gone", ISOD, E('      if (mayBeGone && isEnoent(err)) return;\n', '      if (mayBeGone) return;\n'), T_ISO, ["every other errno on that scan stays an infrastructure refusal"])
M("G1-ISO71-root-list-drops-the-resolved-form", ENVP, E('    out.add(resolveIfExists(trimmed));\n', ""), T_ISO, ["a root that is itself a symlink: HOME, PATH and SSL_CERT_*", "the same holds for a symlinked WORKTREE_ROOT and a symlinked TMPDIR"])
M("G1-ISO72-root-check-drops-the-as-written-path", ENVP, E('roots.some((root) => isUnder(resolved, root) || isUnder(path, root))', 'roots.some((root) => isUnder(resolved, root))'), T_ISO, ["a PATH entry INSIDE a root that is a symlink pointing OUTSIDE it is refused"])
M("G1-ISO73-commit-check-accepts-any-printed-sha", PSTORE, E("if (r.ending.ok && r.stdout.trim() === sha) return;", "if (r.ending.ok) return;"), T_PSTORE, ["a sha that resolves to another commit is commit_absent"])
M("G1-ISO74-synchronous-check-throw-reads-as-commit-absent", ISOL, E('      } catch {\n        resolve(fail());\n      }', '      } catch {\n        resolve({ code: 1, stdout: Buffer.alloc(0), stderr: "", timedOut: false });\n      }'), T_GAH, ["a child that cannot be started is code -1, never an exit code of git, and does not reject"])
M("G1-ISO75-commit-check-import-outside-the-try", ISOL, E('  try {\n    // Throws (before anything runs) on a handle that is not a creator-made isolated directory.\n    const env = buildIsolatedGitEnv(isolated);\n    const { execFile } = await import("node:child_process");\n', '  const { execFile } = await import("node:child_process");\n  try {\n    // Throws (before anything runs) on a handle that is not a creator-made isolated directory.\n    const env = buildIsolatedGitEnv(isolated);\n'), T_GAH, ["the lazy import of child_process is inside the try, so its rejection is a result too"])
M("G1-ISO76-too-large-store-shares-the-generic-text", PUSH, E("  object_store_too_large: `", "  object_store_too_large: SERVER_PROBLEM_TEXT || `"), T_HARD, ["nothing pushed object_store_too_large"])
M("G1-ISO77-leaf-gains-a-side-effect-import", HENV, E('import { GIT_HARDENING_ARGS, GIT_HARDENING_ENV } from "./inngest/functions/_git-hardening";\n', 'import { GIT_HARDENING_ARGS, GIT_HARDENING_ENV } from "./inngest/functions/_git-hardening";\nimport "./logger";\n'), T_GAH, ["git-hardened-env.ts is a leaf"])
M("G1-ISO78-isolated-runner-child-unbounded", ISOL, E("            timeout: opts.timeoutMs ?? ISOLATED_LOCAL_TIMEOUT_MS,\n", ""), T_GAH, ["the child runs in the isolated directory with its environment, never the server's, and is always bounded"])
M("G1-ISO79-isolated-runner-kill-not-classified-as-timeout", ISOL, E('            if (e.killed === true || e.signal === "SIGTERM") return resolve({ ...fail(true), stderr: errText });\n', ""), T_GAH, ["a killed child is a timeout with code -1, and git's own exit code is passed on"])
M("G1-WH13-packed-refs-bound-is-64-kib", WH, E('const PACKED_REFS_MAX_BYTES = 1024 * 1024;', 'const PACKED_REFS_MAX_BYTES = 64 * 1024;'), T_WH, ["a ~500 KiB packed-refs file"])
M("G1-WH14-packed-ref-sha-is-not-hex-checked", WH, E('    if (HEX40.test(sha)) return sha;\n    throw new WorkspaceHeadUnreadable("ref_invalid");\n', '    return sha;\n'), T_WH, ["a packed-refs entry whose first 40 characters are not lowercase hex"])
M("G1-WH15-reader-gains-a-side-effect-import", WH, E('import { join, sep } from "node:path";\n', 'import { join, sep } from "node:path";\nimport "./canonical";\n'), T_WH, ["imports only node:fs, node:path and the realpath leaf"])
M("G1-WH11-packed-refs-cap-is-8-mib", WH, E('const PACKED_REFS_MAX_BYTES = 1024 * 1024;', 'const PACKED_REFS_MAX_BYTES = 8 * 1024 * 1024;'), T_WH, ["a packed-refs file over 1 MiB is not read (ref_unresolvable)"])
M("G1-WH12-loose-ref-containment-ignores-the-separator", WH, E('    if (!realRef.startsWith(gitDir + sep)) throw new WorkspaceHeadUnreadable("ref_invalid");\n', '    if (!realRef.startsWith(gitDir)) throw new WorkspaceHeadUnreadable("ref_invalid");\n'), T_WH, ["a symlinked refs/heads directory leading to a SIBLING whose name merely starts with .git (the .git2 directory) is refused (containment needs the separator)"])
M("G1-WH1-head-reader-accepts-a-symlinked-git-dir", WH, E("    if (kernelRealpathSync(gitDir) !== gitDir || !statSync(gitDir).isDirectory()) {", "    if (!statSync(gitDir).isDirectory()) {"), T_WH, ["a SYMLINKED .git to a complete repository (both sides of a later containment compare would resolve to the other repo)"])
M("G1-WH2-head-reader-accepts-a-loose-ref-outside-the-git-dir", WH, E('    if (!realRef.startsWith(gitDir + sep)) throw new WorkspaceHeadUnreadable("ref_invalid");\n', ""), T_WH, ["a symlinked refs/heads directory (a complete copy holding the same ref)"])
M("G1-WH3-head-reader-shows-a-sha256-id", WH, E('  if (HEX64.test(body)) throw new WorkspaceHeadUnreadable("not_hex40");\n', ""), T_WH, ["a 64-hex (sha256-shaped) id is never displayed"])
M("G1-WH4-head-reader-follows-a-final-symlink", WH, E("constants.O_RDONLY | constants.O_NONBLOCK | constants.O_NOFOLLOW", "constants.O_RDONLY | constants.O_NONBLOCK"), T_WH, ["a symlinked HEAD", "refuses a symlink final component, a directory, an oversized file and a FIFO (without hanging)"])  # a symlinked loose ref FILE is also caught by the realpath containment check (WH2), so it is not named here
M("G1-WH5-head-reader-ignores-reftable", WH, E('  if (existsSync(join(gitDir, "reftable"))) throw new WorkspaceHeadUnreadable("reftable");\n', ""), T_WH, ["a reftable repository"])
M("G1-WH6-head-reader-has-no-size-cap", WH, E('    if (st.size > maxBytes) throw new SmallFileError("TOO_LARGE");\n', ""), T_WH, ["an oversized HEAD (over 4 KiB) is head_unreadable"])
M("G1-WH7-head-reader-reads-a-non-regular-file", WH, E('    if (!st.isFile()) throw new SmallFileError("NOT_REGULAR");\n', ""), T_WH, ["refuses a symlink final component, a directory, an oversized file and a FIFO (without hanging)"])
M("G1-WH8-head-reader-takes-any-packed-line", WH, E("    if (line.slice(sp + 1) !== name) continue;\n", ""), T_WH, ["a packed-only branch among several packed refs returns the sha of THE NAMED ref, not of the first line"])
M("G1-WH9-head-reader-follows-a-symref-chain-silently", WH, E('  if (body.startsWith("ref:")) throw new WorkspaceHeadUnreadable("symref_chain");\n', ""), T_WH, ["a loose ref that is itself a symref (deeper than the one hop HEAD took)"])
M("G1-WH10-head-reader-trusts-any-ref-name", WH, E('  if (!isSafeRefName(name)) throw new WorkspaceHeadUnreadable("ref_invalid");\n', ""), T_WH, [f"a HEAD naming a bad ref ({c}) is refused as ref_invalid" for c in ["traversal", "dot component", "empty component", "not under refs/", "a .lock suffix", "a backslash", "a trailing CR"]])
M("G1-GR1-checkgrant-refusal-not-reported", GRANTS, E('reportGrantRefused(tool, threw ? "grant_error" : "grant_missing", threw ? cause : null);', "void 0;"), T_SINK, ["grant_missing: an enforcing session, no grant", "grant_error: args that cannot be keyed"])
M("G1-GR2-keying-failure-reported-as-missing", GRANTS, E('threw ? "grant_error" : "grant_missing"', '"grant_missing"'), T_SINK, ["grant_error: args that cannot be keyed"])
M("G1-GR3-grant-refused-op-drops-the-reason", GRANTS, E('reportApprovalOp("grantRefused", cause, { toolName: tool, workspaceId, extra: { reason, ...detail } });', 'reportApprovalOp("grantRefused", cause, { toolName: tool, workspaceId, extra: { ...detail } });'), T_SINK, ["grant_missing: an enforcing session, no grant"])
M("G1-GR4-kb-share-workspace-change-not-reported", KBS, E('reportGrantRefused(toolName, "workspace_changed");', "", count=2, nth=1), T_SINK, ["workspace_changed: approved in W1, active workspace W2"])
M("G1-GR5-settings-workspace-change-not-reported", WSET, E('reportGrantRefused(toolName, "workspace_changed");', "", count=2, nth=1), T_SINK, ["workspace_changed: approved in W1, active workspace W2"])
M("G1-GR6-refusal-code-differs-between-tools", GRANTS, E('workspace_changed: { error: WORKSPACE_CHANGED_MESSAGE, code: "workspace_changed", status: 409 }', 'workspace_changed: { error: WORKSPACE_CHANGED_MESSAGE, code: "workspace-changed", status: 409 }'), T_EXG, ["kb_share_create the active workspace changed after approval: refused with workspace_changed, createShare never called", "workspace_set_autonomous approved on W1 but the active workspace is W2: refused with workspace_changed, setBashAutonomous never called"])
M("G1-GR7-workspace-changed-text-is-the-generic-grant-missing-text", GRANTS, E('"The active workspace changed after the approval was granted, so the action was NOT performed.', '"The approval for this action could not be applied to this call, so the action was NOT performed.'), T_GRANTS, ["the terminal refusal texts say what actually happened (one per cause, never the generic grant-missing text) the texts themselves"])
M("G1-GR8-commit-unavailable-text-is-the-generic-grant-missing-text", GRANTS, E('"The commit the Owner approved is not available in the workspace, so the push was NOT performed,', '"The approval for this action could not be applied to this call, so the push was NOT performed,'), T_GRANTS, ["the terminal refusal texts say what actually happened (one per cause, never the generic grant-missing text) the texts themselves"])
M("G1-GR9-commit-unavailable-reason-answers-grant-missing", GRANTS, E("commit_unavailable: { error: APPROVED_COMMIT_UNAVAILABLE_MESSAGE,", "commit_unavailable: { error: GRANT_MISSING_MESSAGE,"), T_GRANTS, ["each refusal reason answers with its own text, code and status"])
M("G1-BGR1-content-census-loses-a-grant-reading-builder", KBS, E('import { checkGrant, grantRefusalResponse, reportGrantRefused, type ExecutionGrants } from "./approval/grants";', 'import { grantRefusalResponse, reportGrantRefused, type ExecutionGrants } from "./approval/grants";'), T_BGR, ["grant-reading builders and the three known ones among them"])
M("G1-7f-runner-hands-a-builder-a-different-grants-object", "server/agent-runner.ts", E("buildWorkspaceSettingsTools({\n      userId,\n      grants: approvalGrants,", "buildWorkspaceSettingsTools({\n      userId,\n      grants: approvalGrantsB,"), T_RC, ["runner registration census the legacy runner creates ONE per-session ExecutionGrants and hands the same object to the gate and the three grant-reading builders (ADR-309 ExecutionGrants)"])
M("G1-KU1-error-level-ops-downgraded-to-warn", "server/approval/ops.ts", E('if (def.level === "error") reportSilentFallback(null, options);', 'if (false) reportSilentFallback(null, options);'), T_SINK, ["the gate denies with the unavailable text and reaches Sentry as its own error event (literal-null path, code in extra)"])
M("G1-KU1b-error-level-ops-hand-the-error-to-the-helper", "server/approval/ops.ts", E('if (def.level === "error") reportSilentFallback(null, options);', 'if (def.level === "error") reportSilentFallback(err, options);'), T_OPSINK, [": captureMessage with feature/op tags, the static message, error level and the approval id", ": the pino mirror line carries feature/op and no err object (nothing for the pino integration to capture)"], blast=0.45)  # 15/37 measured: every error-level op case of two it.each tests
M("G1-KU2-reattach-key-unavailable-not-reported", REATT, E('reportApprovalOp("keyUnavailable", null, {', 'reportApprovalOp("reattachFailed", null, {'), T_SINK, ["reattach reports the same op, tagged with the approval id, and shows no card"])
M("G1-KU3-flag-read-failure-latches-after-the-first-report", FLAG, E("last === undefined || now - last >= FLAG_READ_FAILURE_REPORT_TTL_MS", "last === undefined"), T_SINK, ["reports once per window, stays quiet inside it, and reports again after the TTL"])
M("G1-NA1-not-approved-has-no-own-deny-text", GF, E('    case "not_approved":\n      // The consume lost to a revoke: the Owner denied it, so the honest text is the denial, not "arguments changed".\n      return APPROVAL_REJECTED_DENY;\n', ""), T_GF, ["consume reasons map to their own static text not_approved"])
M("G1-NA2-not-approved-card-keeps-claiming-approved", GF, E('    case "not_approved":\n      return "rejected";\n', ""), T_GF, ["live path, reason not_approved -> approval_status rejected with agentWaiting=false"])
M("G1-CF1-live-consume-reject-sends-no-settle-frame", GF, E("            emitStatus(approvalId, consumeRejectedCardStatus(shown), false, consumeRejectedIsUnusable(shown));\n", ""), T_GF, ["live path, reason "], blast=0.3)
M("G1-CF2-live-consume-reject-says-the-agent-still-waits", GF, E("emitStatus(approvalId, consumeRejectedCardStatus(shown), false, consumeRejectedIsUnusable(shown));", "emitStatus(approvalId, consumeRejectedCardStatus(shown), true, consumeRejectedIsUnusable(shown));"), T_GF, ["live path, reason "], blast=0.3)
M("G1-CF3-reproposal-consume-reject-sends-no-settle-frame", GF, E("        emitStatus(submitted.approvalId, consumeRejectedCardStatus(shown), false, consumeRejectedIsUnusable(shown));\n", ""), T_GF, ["re-proposal path (consume rejected inside submit) emits the same settle frame"])
M("G1-CF4-expired-reject-card-keeps-claiming-approved", GF, E('    case "expired":\n      return "expired";\n    case "not_approved":', '    case "not_approved":'), T_GF, ["live path, reason expired -> approval_status expired with agentWaiting=false"])
# Round 3: not_approved is told apart from expired by ONE best-effort read; an unusable approval is flagged on the status frame.
M("G1-NA3-not-approved-expired-row-reported-as-denied", GF, E('return read.kind === "ok" && read.value === "expired" ? "expired" : reason;', "return reason;"), T_GF, ["a row that expired meanwhile maps to the expired deny text and the expired card status, not 'Owner denied'"])
M("G1-NA4-not-approved-read-failure-changes-the-deny", GF, E('      failed(err);\n      return reason;\n    }\n  };', '      failed(err);\n      return "rpc_error";\n    }\n  };'), T_GF, ["a failed or empty read keeps the safe default (the denial), and the deny stays static"])
M("G1-UN1-unusable-flag-never-sent", GF, E("        ...(unusable ? { unusable: true } : {}),\n", ""), T_GF, ["leaves the row approved but flags the status frame unusable", "the re-proposal path flags an unusable approval the same way"])
M("G1-UN2-requester-not-member-not-flagged-unusable", GF, E('return reason === "decider_not_owner" || reason === "requester_not_member";', 'return reason === "decider_not_owner";'), T_GF, ["reason requester_not_member leaves the row approved but flags the status frame unusable"])

# ---- 13. Payload wiring of the gate flow (round-2 FD-6) -------------------------------------------------------------------------
K_PAY_SUBMIT = ["gate-flow payload wiring the submitted request carries the REQUESTING user"]
M("G1-PL1-requester-is-the-conversation", GF, E("requestedByUserId: a.userId,", "requestedByUserId: a.conversationId,"), T_PAY, K_PAY_SUBMIT)
M("G1-PL2-submit-binds-the-user-as-the-conversation", GF, E("        conversationId: a.conversationId,\n        requestedByUserId: a.userId,", "        conversationId: a.userId,\n        requestedByUserId: a.userId,"), T_PAY, K_PAY_SUBMIT)
M("G1-PL3-submit-carries-an-empty-canonical-action", GF, E("        canonicalAction: action,\n", "        canonicalAction: { ...action, fields: {} },\n"), T_PAY, K_PAY_SUBMIT)
M("G1-PL4-card-expiry-is-blank", GF, E("            expiresAt: submitted.approval.expires_at,\n            requestCount", '            expiresAt: "",\n            requestCount'), T_PAY, ["the approval_request card carries the row's own expires_at"])
M("G1-PL5-card-request-count-is-constant", GF, E("            requestCount: submitted.requestCount,\n            viewerRole,", "            requestCount: 1,\n            viewerRole,"), T_PAY, ["the approval_request card carries the row's own expires_at, the request count"])
M("G1-PL6-dispatch-gets-the-cards-expiry", GF, E("                expiresAt: submitted.expiresAt,\n", "                expiresAt: submitted.approval.expires_at,\n"), T_PAY, ["the onRequested dispatch gets the approval id, the created and notify verdicts and the DATABASE's expiresAt (not the card's)"])

# ---- 14. Art. 17 erasure emitters: a literal null first argument (round-2 Q2) ---------------------------------------------------
M("G1-ER1-erasure-rpc-error-hands-the-error-to-the-helper", ACC, E('reportSilentFallback(null, {\n        feature: "account-delete",\n        op: "anonymise-approval-request",', 'reportSilentFallback(anonApprovalErr, {\n        feature: "account-delete",\n        op: "anonymise-approval-request",'), T_AD, ["anonymise_approval_request failure aborts cascade BEFORE auth-delete"])
M("G1-ER2-erasure-throw-hands-the-error-to-the-helper", ACC, E('reportSilentFallback(null, {\n      feature: "account-delete",\n      op: "anonymise-approval-request",', 'reportSilentFallback(err, {\n      feature: "account-delete",\n      op: "anonymise-approval-request",'), T_AD, ["anonymise_approval_request throwing aborts cascade BEFORE auth-delete"])

# ---- 15. A workflow start is bound to the commit its branch or tag points to (#14595) -------------------------------------------
K_WGATE = "workflow trigger: the repository and the commit the named branch or tag points to"
K_WDEF = "workflow trigger: the default resolver gets this session's installation, repository, name and signal"
WR_CALL = "workflowRefSha({ installationId: args.installationId, owner, repo, ref: snapshot.ref, signal })"
M("G1-WR1-gate-binds-the-repository-only", GD, E("return { repo: slug, headSha: refCommit };", "return { repo: slug };"), T_GD, [K_WGATE, K_WDEF])
M("G1-WR2-workflow-spec-drops-the-commit", CANON, E("a run's commit).\n    server: z.object({ repo: nonEmpty, headSha: sha }),", "a run's commit).\n    server: z.object({ repo: nonEmpty }),"), T_CAN, ["a workflow start without a full commit id cannot be built, and the commit is part of the hash"])
M("G1-WR3-resolver-failure-binds-the-repository-only", GD, [E("const refCommit = await " + WR_CALL + ";", "const refCommit = await " + WR_CALL + ".catch(() => undefined);"), E("return { repo: slug, headSha: refCommit };", "return refCommit ? { repo: slug, headSha: refCommit } : { repo: slug };")], T_GD, ["workflow trigger: a name that does not resolve is rethrown as it is"])
M("G1-WR4-shared-name-the-branch-wins", WREF, E('if (branch && tag) throw new WorkflowRefError({ code: "ref_ambiguous" });', ""), T_WREF, ["a branch and a tag share the name, even at the same commit"])
M("G1-WR5-node-name-not-compared", WREF, E("return node && `${node.prefix}${node.name}` === qualified ? node : null;", "return node;"), T_WREF, ["another spelling of the branch does not count", "another tag does not count"])
M("G1-WR6-annotated-tag-gives-the-tag-object", WREF, E('if (tag && target?.__typename === "Tag") target = target.target;', 'if (tag && target?.__typename === "Tag") return target.oid as string;'), T_WREF, ["an annotated tag gives the commit, not the tag object"])
M("G1-WR7-answer-with-errors-is-used", WREF, E("if (answer?.errors !== undefined || answer?.data?.repository === null) {", "if (answer?.data?.repository === null) {"), T_WREF, ["errors, even beside data is a failed read"])
M("G1-WR8-null-repository-reads-as-not-found", WREF, E("if (answer?.errors !== undefined || answer?.data?.repository === null) {", 'if (answer?.errors === undefined && answer?.data?.repository === null) throw new WorkflowRefError({ code: "ref_not_found" });\n  if (answer?.errors !== undefined) {'), T_WREF, ["a null repository is a failed read"])
M("G1-WR9-full-paths-and-commits-are-accepted-as-names", WREF, E(" || NOT_A_SHORT_NAME_RE.test(ref)", ""), T_WREF, ["refused without asking GitHub a full refs/ path", "refused without asking GitHub a heads/ path", "refused without asking GitHub a tags/ path", "refused without asking GitHub a commit in capitals"])
M("G1-WR10-no-race-with-the-deadline", GRETRY, E("await Promise.race([read(joined.signal), ended])", "await (ended.catch(() => {}), read(joined.signal))"), T_WREF, ["a transport that never settles and ignores its signal ends at the deadline"])
M("G1-WR11-handler-ignores-a-missing-grant", GHT, E('if (grant.kind === "refuse") return grantRefusalResponse("grant_missing", WORKFLOW_GRANT_MISSING_MESSAGE);', ""), T_WG, ["refused before the start no grant for this call"])
M("G1-WR12-commit-comparison-is-always-true", GHT, E('if (current !== approvedCommit) return refuse("ref_moved", { code: "moved" });', ""), T_WG, ["the name points to another commit", "the second call reads again and refuses when the name moved"])
M("G1-WR13-failed-second-read-starts-the-run", GHT, E('return refuse("ref_unverified", { code, ...(stage ? { stage } : {}), ...(status === undefined ? {} : { status }) });', "current = approvedCommit;"), T_WG, ["the second read failed (github_timeout)", "the second read failed (github_failed)"])
M("G1-WR14-start-is-sent-before-the-second-read-ends", GHT, [E("  let charged = false;\n  try {\n    if (approvedCommit) {", "  let charged = false;\n  const early = triggerWorkflow({ installationId, owner, repo, approvedCommit, workspaceId, workflowId: args.workflow_id, ref: args.ref, inputs: args.inputs });\n  try {\n    if (approvedCommit) {"), E("const outcome = await triggerWorkflow({\n      installationId, owner, repo, approvedCommit, workspaceId,\n      workflowId: args.workflow_id, ref: args.ref, inputs: args.inputs,\n    });", "const outcome = await early;")], T_WG, ["sends the start only after the second read has finished"])
M("G1-WR15-session-not-checked-before-the-start", GHT, E("if (signal.aborted) return sessionEnded();", ""), T_WG, ["during the second read: nothing is started and the approval is reported as spent", "without an approval the text does not mention one"])
M("G1-WR16-note-always-says-same", TRIG, E("note: NOTE[outcome]", "note: NOTE.same"), T_TW, ["different: said in the result and one error op with no commit in it"])
M("G1-WR17-transport-ignores-retry-false", GAPI, E("opts?.retry === false ? 0 : MAX_RETRIES", "MAX_RETRIES"), T_GAR, ["retry: false sends a 5xx once and keeps GitHubApiError with its status", "retry: false sends a network error once"])
M("G1-WR18-start-is-sent-with-retries", TRIG, E('{ retry: false, scrub: true, redirect: "manual" }', '{ scrub: true, redirect: "manual" }'), T_TW, ["HTTP 500: sent once, and the run may exist", "HTTP 502: sent once, and the run may exist"])
M("G1-WR19-old-pending-request-keeps-its-card", VMODEL, E('if (row.status === "pending" && isSupersededWorkflowAction(action)) return { kind: "unverifiable", cause: "superseded" };', ""), T_LAND, ["pending: the fixed text, no Approve button, and no fault report"])
M("G1-WR20-old-request-is-sent-again-on-reconnect", REATT, E("if (isSupersededWorkflowAction(action)) continue;", ""), T_REATT, ["pending: no card is sent again and nothing is reported", "approved: no card is sent again and nothing is reported"])
M("G1-WR21-card-drops-the-commit", RENDER_TS, E('        isSupersededWorkflowAction(action) ? row("COMMIT", "Not recorded") : row("COMMIT", str(f.headSha), "code"),\n', ""), T_REND, ["shows the full commit in code style and says what is checked and what is not"])
M("G1-WR22-resolver-gets-another-installation", GD, E(WR_CALL, WR_CALL.replace("args.installationId", "1")), T_GD, [K_WDEF])
M("G1-WR23-resolver-gets-another-repository", GD, E(WR_CALL, WR_CALL.replace("owner, repo,", 'owner, repo: "constant",')), T_GD, [K_WDEF])
M("G1-WR24-resolver-gets-another-name", GD, E(WR_CALL, WR_CALL.replace("snapshot.ref", '"main"')), T_GD, [K_WDEF])
M("G1-WR25-resolver-gets-no-signal", GD, E(WR_CALL, WR_CALL.replace(", signal }", " }")), T_GD, [K_WDEF])
M("G1-WR26-github-failure-reads-as-a-wrong-name", GF, E("const refused = WORKFLOW_REF_DENY[err.code];", 'const refused = WORKFLOW_REF_DENY[err.code === "github_failed" ? "ref_not_found" : err.code];'), T_GF, ["{ code: 'github_failed', stage: 'http', status: 502 } is a server fault that says the user can ask again"])

# ---- 16. #14597: an approved cc push reads only a private, complete copy (APS), ends with its session (APE), leaves nothing behind (APR) ----
K_IMPORT1 = "the two import children the first"
K_HANDLE = ["a well-formed handle passes; every other shape refuses"]
K_BOOT = ["the boot callback calls logGitDataHostKeyPinAtStartup exactly once"]
M("G1-APS1-directory-opens-through-a-link", PCOPY, E("const OPEN_DIR = constants.O_RDONLY | constants.O_DIRECTORY | constants.O_NOFOLLOW;", "const OPEN_DIR = constants.O_RDONLY | constants.O_DIRECTORY;"), T_PCOPY, ["a link in place of objects/aa is object_store_redirect", "a directory replaced by a link between the listing and the open is refused"])
M("G1-APS2-file-opens-through-a-link", PCOPY, E("const OPEN_FILE = constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK;", "const OPEN_FILE = constants.O_RDONLY | constants.O_NONBLOCK;"), T_PCOPY, ["a link in place of a loose object is object_store_redirect", "a link in place of a pack is object_store_redirect"])
M("G1-APS3-child-opens-by-joined-path", PCOPY, E('hold(childOf(gitFd, "objects"), ', 'hold(join(workspacePath, ".git", "objects"), '), T_PCOPY, ["`.git` replaced just before objects is opened: the copy still comes from the original"])
M("G1-APS4-any-file-type-is-copied", PCOPY, E('      if (!st.isFile()) throw new ApprovedPushRefusal("object_store_redirect");\n', ""), T_PCOPY, ["a pipe at an object path does not block and is object_store_redirect", "a directory at an object path is object_store_redirect"])
M("G1-APS5-any-name-is-copied", PCOPY, E("if (!accept.test(entry) || copied.has(key)) continue;", "if (copied.has(key)) continue;"), T_PCOPY, ["nothing but object names is copied"])
M("G1-APS6-sealed-environment-names-another-store", HENV, E("return gitDirEnv({ gitDir: store.gitDir, passthrough: SEALED_ENV_ALLOWLIST }, extra);", "return gitDirEnv({ gitDir: store.gitDir, alternate: store.gitDir, passthrough: SEALED_ENV_ALLOWLIST }, extra);"), T_GAH, ["the environment: the store is GIT_DIR and HOME, no alternate, no TMPDIR, no server variable, https only"])
M("G1-APS7-store-sealed-without-an-import", PSTORE, E("  await importCommit(git, { stage, push }, commitSha, {", "  void ((..._a: unknown[]) => {})(git, { stage, push }, commitSha, {"), T_PSTORE, ["the order of commands, and the sealed result"])
M("G1-APS8-pack-exit-code-ignored", PSTORE, E("  if (failed === undefined) return;\n", "  if (failed === undefined || failed.index === 0) return;\n"), T_PSTORE, [K_IMPORT1 + " fails, the second succeeds", K_IMPORT1 + " cannot start"])
M("G1-APS9-index-exit-code-ignored", PSTORE, E("  if (failed === undefined) return;\n", "  if (failed === undefined || failed.index === 1) return;\n"), T_PSTORE, ["the two import children the second is killed", "the two import children the second cannot start"])
M("G1-APS10-completeness-check-skipped", PSTORE, E("  await assertComplete(git, push, commitSha);\n", ""), T_PSTORE, ["the completeness check: a failure is object_closure_incomplete, and nothing is sealed"])
M("G1-APS11-shallow-not-reduced", PSTORE, E("  if (store.shallow) await reduceShallow(git, push, store.shallow);\n", ""), T_PSTORE, ["shallow: both directories get it, and the private one keeps only its own commits"])
M("G1-APS12-handle-with-an-alternate-accepted", HENV, E('    "alternateObjectDirectory" in v ||\n', ""), T_GAH, K_HANDLE)
M("G1-APS13-stage-directory-accepted-as-a-store", HENV, E('!isRunSubdirectory(v.gitDir, ["push.git"])', '!isRunSubdirectory(v.gitDir, ["push.git", "stage.git"])'), T_GAH, K_HANDLE)
M("G1-APS14-token-minted-before-the-handle-check", GAUTH, E("    assertSealedPushStore(sealed.store);\n", '    await generateInstallationToken("customer", installationId);\n    assertSealedPushStore(sealed.store);\n'), T_GAH, ["a bad handle, a present but undefined key, both forms, a cwd or a signal of the caller refuse before the mint"])
M("G1-APS15-byte-limit-lifted", PCOPY, E("      if (bytes + st.size > opts.maxBytes) {", "      if (false) {"), T_PCOPY, ["the byte limit and the entry limit are object_store_too_large"])
M("G1-APS16-reserve-ignores-the-other-copy", PSTORE, E("freeBytes(root) - promisedApprovedPushBytes()", "freeBytes(root) - run.promisedBytes"), T_PSTORE, ["free space: what another running copy still has to import counts"])
M("G1-APS17-incomplete-and-import-texts-swapped", PUSH, [E("  object_closure_incomplete:\n", "  object_import_failed:\n"), E('  object_import_failed:\n    "The server could', '  object_closure_incomplete:\n    "The server could')], T_HARD, ["nothing pushed object_closure_incomplete", "nothing pushed object_import_failed"])
M("G1-APS18a-nothing-removed-after-a-failed-preparation", PUSH, E("        await removeApprovedPushRunDir(run);\n", "        if (run.pushStarted) await removeApprovedPushRunDir(run);\n"), T_HARD, ["the commit is not in the store"])
M("G1-APS18b-nothing-removed-after-the-push", PUSH, E("        await removeApprovedPushRunDir(run);\n", "        if (!run.pushStarted) await removeApprovedPushRunDir(run);\n"), T_HARD, ["it exists while the push runs, and is gone after a failed push whose text is path-stripped"])
M("G1-APS19-repository-not-checked-again", PUSH, E("      await assertRepoStillConnected(current, approved.checkRepo);\n", ""), T_HARD, ["changed: refused at once, no token", "unverifiable twice: refused with the closed cause, no token"])
M("G1-APS20-push-names-head", PUSH, E("`${store.commitSha}:refs/heads/${branch}`", "`HEAD:refs/heads/${branch}`"), T_HARD, ["the push names the commit of the handle, not the one that was asked for"])
M("G1-APS21-store-placed-under-home", HENV, E("  const root = process.env.WORKTREE_ROOT || WORKTREE_ROOT_DEFAULT;\n", "  const root = process.env.HOME || WORKTREE_ROOT_DEFAULT;\n"), T_GAH, ["the root is under the worktree root, never under HOME; a relative root and `/` refuse"])
M("G1-APS22-registry-in-a-module-variable", PRUNS, E("(g[RUNS_KEY] ??= {", "({"), T_PRUNS, ["the registry is shared by two copies of the module (the server and the Next bundle)"])
M("G1-APS23-second-pack-listing-removed", PCOPY, E('    opts.beforeOpen?.("objects/pack again");\n    await copyDir("pack", PACK_NAME);\n', '    opts.beforeOpen?.("objects/pack again");\n'), T_PCOPY, ["a repack between the loose pass and the end: the new pack is copied by the second listing"])
M("G1-APS24-approved-push-uses-the-previous-form", PUSH, E("sealed: { store, signal: current.signal, onStart: () => current.markPushStarted() }", 'hardened: (await import("./git-isolated-push-dir")).createIsolatedPushDir(workspacePath)'), T_HARD, ["pushes the handle's commit from the private store with the run's signal, and reads the connection before the token"])
M("G1-APS25-unverifiable-repository-still-pushes", "server/approved-github-call.ts", E('  if (check.verdict === "current") return;\n', '  if (check.verdict !== "changed") return;\n'), T_HARD, ["unverifiable twice: refused with the closed cause, no token"])
M("G1-APS26a-early-failure-says-may-or-may-not", GHT, E("${notStarted ? notStartedEnding(notStarted.ownNextStep) : PUSH_FAILED_APPROVAL_SPENT}", "${PUSH_FAILED_APPROVAL_SPENT}"), T_PUSHG, ["a failure before the push started: its own text, then 'nothing was pushed', never 'may or may not'"])
M("G1-APS26b-started-is-set-before-the-mint", GAUTH, [E("    sealed?.onStart();\n", ""), E("  const sealedScriptPath = sealed ?", "  sealed?.onStart();\n  const sealedScriptPath = sealed ?")], T_GAH, ["`started` is set after the mint and before the child, with nothing in between"])
M("G1-APS26c-end-event-during-the-mint-ignored", GAUTH, E("await mintForSealedPush(installationId, sealed.signal, scope)", "await mintForSealedPush(installationId, new AbortController().signal, scope)"), T_GAH, ["an end during the token request stops the call at once, also when the request does not listen"])
M("G1-APS27a-one-workspace-takes-both-places", PRUNS, E("(r.workspaceId === this.workspaceId || r.userId === this.userId)", "r.userId === this.userId"), T_PRUNS, ["one workspace takes one place, and its second run does not block the one behind it"])
M("G1-APS27b-one-user-takes-both-places", PRUNS, E("(r.workspaceId === this.workspaceId || r.userId === this.userId)", "r.workspaceId === this.workspaceId"), T_PRUNS, ["one requesting user takes one place across workspaces"])
M("G1-APS28-place-lost-when-the-removal-throws", PUSH, [E("        await removeApprovedPushRunDir(run);\n", "        await removeApprovedPushRunDir(run);\n        run.finish();\n"), E("      } finally {\n        run.finish();\n      }", "      }")], T_HARD, ["a removal that fails (EBUSY) changes neither result nor place, and is reported by code"])
M("G1-APS29-child-memory-limit-dropped", PSTORE, E("PRLIMIT_BIN, `--data=${this.dataBytes}`, \"git\", ", "PRLIMIT_BIN, \"git\", "), T_PSTORE, ["argv, limits and environment of the children"])
M("G1-APS30-object-limit-lifted", PSTORE, E('  if (copied.objects > limits.maxObjects) throw new ApprovedPushRefusal("object_store_too_large", "objects");\n', ""), T_PSTORE, ["the private store limits objects"])
M("G1-APS31-second-run-replaces-the-first", PRUNS, E("  state.runs.set(run.id, run);\n", "  state.runs.set([run.userId, run.conversationId, run.workspaceId].join(), run);\n"), T_PRUNS, ["two runs with the same user, conversation and workspace are two entries, and one event ends both"])
M("G1-APS32-process-place-held-until-the-end", PRUNS, E("    if (!this.hasProcessPlace) return;\n    this.hasProcessPlace = false;\n", "    if (!this.hasProcessPlace) return;\n"), T_PRUNS, ["two places in the process; the third run waits and gets the first one that is given back"])
M("G1-APS33-shutdown-line-after-the-session-drain", INDEX, [E("    beginApprovedPushShutdown();\n", ""), E("    const approvedPushesGone = finishApprovedPushShutdown();\n", "    beginApprovedPushShutdown();\n    const approvedPushesGone = finishApprovedPushShutdown();\n")], T_INDEX, K_BOOT, blast=1.0)  # the file holds one test
M("G1-APE1-stop-does-not-end-the-push", WSH, E('      endApprovedPushRuns({ userId, conversationId: msg.conversationId }, { endedBy: "stop" });\n', ""), T_WS, ["abort_turn ends the runs of this user and conversation, both of them, and no other"])
M("G1-APE2-session-end-does-not-end-the-push", CCD, E('  if (reason !== "disconnected") {\n    endApprovedPushRuns(', "  if (false) {\n    endApprovedPushRuns("), T_CKPT, ["ended as session_end with the close reason, every run of that conversation and no other"])
M("G1-APE3-lost-connection-ends-the-push", CCD, E('  if (reason !== "disconnected") {\n    endApprovedPushRuns(', "  if (true) {\n    endApprovedPushRuns("), T_CKPT, ["a lost connection does not end it"])
M("G1-APE4-account-erasure-does-not-end-the-push", SREG, E('  endApprovedPushRuns({ userId }, { endedBy: "account_erased" });\n', ""), T_PRUNS, ["account erasure ends every run of the user, through the session registry"])
M("G1-APE5-member-removal-does-not-end-the-push", SREG, E('  endApprovedPushRuns({ userId, workspaceId }, { endedBy: "member_change" });\n', ""), T_MEMB, ["member removed: matched on user AND workspace, also when the user's connection is bound elsewhere"])
M("G1-APE6-repository-disconnect-does-not-end-the-push", SREG, E("  endApprovedPushRuns({ workspaceId }, { endedBy });\n", ""), T_PRUNS, ["a repository disconnect ends every run of the workspace, whoever asked for it"])
M("G1-APE7-lease-loss-does-not-end-the-push", CCD, E("          endApprovedPushRuns(\n            { userId: args.userId, conversationId: args.conversationId, workspaceId: activeWorkspaceId },\n", "          ((..._a: unknown[]) => {})(\n            { userId: args.userId, conversationId: args.conversationId, workspaceId: activeWorkspaceId },\n"), T_RF, ["a lost write lease ends an approved push of this conversation that has not started; the Query being built does not (#14597)"])
M("G1-APE8-push-starts-after-sigterm", INDEX, E("    beginApprovedPushShutdown();\n", ""), T_INDEX, K_BOOT, blast=1.0)  # the file holds one test
M("G1-APE9-member-event-ends-another-members-push", SREG, E('  endApprovedPushRuns({ userId, workspaceId }, { endedBy: "member_change" });\n', '  endApprovedPushRuns({ workspaceId }, { endedBy: "member_change" });\n'), T_MEMB, ["member removed: matched on user AND workspace, also when the user's connection is bound elsewhere"])
M("G1-APR1-reaper-ignores-the-age", PREAP, E("        if ((await lstat(path)).mtimeMs >= oldest) continue;\n", ""), T_PREAP, ["every stale entry goes (two of them), one that is 29 minutes old and one that is not ours stay; a removal is no event"])
M("G1-APR2-reaper-takes-a-held-directory", PREAP, E("if (runId !== undefined && isApprovedPushRunLive(runId)) {", "if (false) {"), T_PREAP, ["a directory whose run is registered stays however old it is, is counted, and raises the event without an id"])
M("G1-APR3-reaper-follows-a-link", PREAP, E("        await removeTree(path);\n", '        await removeTree(await (await import("node:fs/promises")).realpath(path));\n'), T_PREAP, ["a link is removed as a link: a run entry, a link inside a run, and the root itself"])
M("G1-APR4-reaper-stops-after-the-first-entry", PREAP, E("        removed++;\n", "        removed++;\n        break;\n"), T_PREAP, ["every stale entry goes (two of them), one that is 29 minutes old and one that is not ours stay; a removal is no event"])
M("G1-APR5-erasure-takes-another-workspaces-copy", WSP, E("if (parseApprovedPushRunName(name)?.workspaceId !== id) continue;", "if (parseApprovedPushRunName(name) === undefined) continue;"), T_WTA, ["removes every `run-<id>-*` of this workspace, also one that was set aside; leaves another workspace's and a lookalike"])
M("G1-APR6-erasure-leaves-the-private-copies", WSP, E("  if (opts.tenantArtifacts) {\n    try {\n      if (await waitForApprovedPushRuns(", "  if (false) {\n    try {\n      if (await waitForApprovedPushRuns("), T_WTA, ["removes every `run-<id>-*` of this workspace, also one that was set aside; leaves another workspace's and a lookalike"])
M("G1-APR7-erasure-does-not-end-the-run-first", WSP, E('  if (opts.tenantArtifacts) endApprovedPushRuns({ workspaceId: id }, { endedBy: "workspace_erased" });\n', ""), T_WTA, ["ends a preparing run and waits for a started one before its directory goes; another workspace's run goes on"])
M("G1-APR8-run-starts-while-its-workspace-is-erased", PRUNS, E('  if (isWorkspaceBeingReaped(m.workspaceId)) throw new ApprovedPushEndedError({ endedBy: "workspace_erased" }, "queue");\n', ""), T_PRUNS, ["no run starts for a workspace that is being erased"])
M("G1-APR9-host-reap-keeps-the-private-copies", CIDEP, E(".dsar-export-*|.soleur-push) ;;", ".dsar-export-*) ;;", count=2, nth=2), T_CIPAR, ["no drift"])
# The review of #14597 (PR #14725). At the end of the table, so the ordinals before them did not move.
M("G1-APS34-workspace-store-comes-back-as-an-alternate", PSTORE, E("  await removeTree(stage, run.signal);\n", '  await removeTree(stage, run.signal);\n  writeFileSync(join(push, "objects", "info", "alternates"), `${workspacePath}/.git/objects\\n`);\n'), T_PSTORE, ["push.git names no other object store: no alternates file of either kind"])
M("G1-APS35-process-place-kept-after-the-seal", PSTORE, E("  run.releaseProcessPlace();\n", "  run.promise(0);\n"), T_HARD, ["the place is given back when the store is sealed: two pushes in the token request do not hold up a third"])
M("G1-APS36-server-paths-not-checked", PSTORE, E('  if (!envPathsAreSafe(agentWritableRoots(workspacePath))) throw new ApprovedPushRefusal("env_path_unsafe");\n', ""), T_PSTORE, ["a PATH entry inside a tenant root is env_path_unsafe, before anything is written"])
M("G1-APS37-git-directory-opens-by-joined-path", PCOPY, E('hold(childOf(wsFd, ".git"), ', 'hold(join(workspacePath, ".git"), '), T_PCOPY, ["the workspace directory replaced just before `.git` is opened: the copy still comes from the original"])
M("G1-APS38-second-caller-of-the-push", CCGP, E('import type { ConnectedRepoCheck } from "./connected-repo-revalidate";\n', 'import type { ConnectedRepoCheck } from "./connected-repo-revalidate";\nimport { pushBranch } from "./push-branch";\nexport const pushFromWorkspace = (o: Parameters<typeof pushBranch>[0]) => pushBranch(o);\n'), T_PSITES, ["pushBranch has one caller, the push tool: no other production file imports, re-exports or calls it"])
M("G1-APS39-second-maker-of-a-sealed-store", WRERR, E('import type { ReapRootLabel } from "./workspace-resolver";\n', 'import type { ReapRootLabel } from "./workspace-resolver";\nimport { SEALED_PUSH_STORE_BRAND } from "./git-hardened-env";\nexport const unchecked = (gitDir: string, commitSha: string) => ({ gitDir, commitSha, [SEALED_PUSH_STORE_BRAND]: true });\n'), T_PSTORE, ["the sealed brand is attached in one place of server/"])
M("G1-APS40-full-disk-reads-as-a-server-problem", PSTORE, E("  opts.checkSpace();\n  await assertComplete(", "  await assertComplete("), T_PSTORE, ["a failed import on a disk that filled up meanwhile is disk_reserve, before any diagnosis"])
M("G1-APS41-children-outlive-the-server-when-memory-runs-out", PSTORE, E('this.spawn(CHOOM_BIN, ["-n", "1000", "--", PRLIMIT_BIN, ', "this.spawn(PRLIMIT_BIN, ["), T_PSTORE, ["argv, limits and environment of the children"])
M("G1-APS42-tiny-files-never-reach-a-checkpoint", PCOPY, E("      charge(BLOCK_BYTES);", "     "), T_PCOPY, ["many tiny files reach the checkpoint too: each counts as the blocks it takes, but not towards the byte limit"])
M("G1-APS43-first-import-child-left-waiting", PSTORE, E('    index.process.kill("SIGKILL"); // nobody', "    // nobody"), T_PSTORE, ["when the second child cannot even be created, the first one is killed"])
M("G1-APS44-preparation-deadline-runs-into-the-token-request", PUSH, E("      current.stopPreparation();\n", ""), T_HARD, ["the deadline of the preparation ends with the check: a slow token request is not cut off by it"])
M("G1-APS45-shutdown-takes-the-place-of-the-first-cause", PUSH, E("current.ended ? endedOutcome(current.ended) : {", "{"), T_HARD, ["a push that was ended before the shutdown keeps its first cause"])
M("G1-APS46-unusable-git-directory-reads-as-commit-unavailable", PUSH, E("  object_store_redirect: UNUSABLE_GIT_DIR_TEXT,\n", "  object_store_redirect: undefined,\n"), T_HARD, [".git/objects is a link to a complete copy"])
M("G1-APS47-dispatcher-does-not-read-the-connection", CCD, E("            checkConnectedRepo({ userId: args.userId, workspaceId: activeWorkspaceId, owner, repo, installationId }),\n", '            Promise.resolve({ verdict: "current" as const }),\n'), T_RF, ["the registrar receives the gate's identity and the SAME installation the tool is closed over"])
M("G1-APS48-end-event-carries-the-workspace-id", GHT, E('          toolName,\n          extra: { path: "handler", ended_by: endedBy,', '          toolName,\n          workspaceId: opts.workspaceId,\n          extra: { path: "handler", ended_by: endedBy,'), T_PUSHG, ["a stop ended the push: a text that says so, and exactly one consumedAborted event without any id"])
M("G1-APS49-run-directory-removed-in-the-server-process", PSTORE, E("  if (dir !== undefined) await removeTree(dir);\n", "  if (dir !== undefined) rmSync(dir, { recursive: true, force: true });\n"), T_PREM, ["no module of the approved push removes a tree in the server process"])
M("G1-APS50-github-refusal-reads-as-try-again", PUSH, E("  http_403: NO_ACCESS_TEXT,\n", "  http_403: GITHUB_UNREACHABLE_TEXT,\n"), T_HARD, ["the token request fails (http_403)"])
M("G1-APS51-refused-input-is-not-reported", PUSH, E('      reportRefusal("input_invalid");\n', ""), T_HARD, ["is refused before a run exists, as 'not started'"])
M("G1-APS52-process-exits-before-the-directories-are-gone", INDEX, E("    await approvedPushesGone;\n", "    void approvedPushesGone;\n"), T_INDEX, K_BOOT, blast=1.0)
M("G1-APE10-role-change-does-not-end-the-push", WMEM, E("    abortAllWorkspaceMemberSessions(args.workspaceId, args.targetUserId);\n", ""), T_MRPC, ["a role change ends the member's sessions and preparing pushes in this workspace; a refused one ends nothing"])
M("G1-APE11-removal-of-a-member-does-not-end-the-push", WMEM, E("    abortAllWorkspaceMemberSessions(args.workspaceId, args.inviteeUserId);\n", ""), T_MRPC, ["a removal ends the removed member's sessions and preparing pushes in this workspace; a refused one ends nothing"])
M("G1-APE12-ownership-transfer-does-not-end-the-push", WMEM, E("    abortAllWorkspaceMemberSessions(args.workspaceId, args.callerUserId);\n", ""), T_TOWN, ["a transfer ends the former owner's sessions and preparing pushes in this workspace; a refused one ends nothing"])
M("G1-APR10-erasure-skips-a-copy-set-aside-twice", HENV, E("(?:\\\\.orphaned-\\\\d{10,16})*$`", "(?:\\\\.orphaned-\\\\d{10,16})?$`"), T_WTA, ["removes every `run-<id>-*` of this workspace, also one "])
M("G1-APS53-removal-of-the-first-directory-ignores-the-end-of-the-run", PSTORE, E("  await removeTree(stage, run.signal);\n", "  await removeTree(stage);\n"), T_PSTORE, ["the removal of stage.git takes the run's signal, the one of the run directory does not"])
M("G1-APR11-shutdown-removes-under-a-running-push", PREAP, E("  await within(Promise.all(runs.map((r) => r.settled)));\n", ""), T_PREAP, ["waits for a run that is ending, and removes the directory of one that does not settle in time"])

# #14893 phase 1, Guard 4 row 4: a push that leaves the receive-pack arm before the refusals run. Rows 1-3 and 5 are ordinary tests there.
CLS = "server/credential-broker/classify.ts"
T_VCLS = "test/credential-broker/classify.test.ts"
M("G1-PR1-push-leaves-before-the-ref-refusals", CLS, E("      const refusal = pushRefusal(parsed.request, defaultBranch);\n", '      if (parsed.request.updates.length > 0) return { outcome: "write", class: "git-push", repository, push: parsed.request };\n      const refusal = pushRefusal(parsed.request, defaultBranch);\n'), T_VCLS, ["the default branch is default-branch", "main, when it is not the default branch is default-branch", "a delete of refs/heads/feature is delete", "refs/tags/v1 is ref-outside-heads", "two feature branches is too-many-updates", "a push of refs/heads/feature with the default branch unknown is default-branch-unknown"])
# ---- 17. #12668: a push binds the branch it names (Guard 4 of the read-only shell token plan), its refusals, and the installation check behind the push offer ----
K_G4_WT = "Guard 4: a branch committed in a linked worktree binds ITS commit, not the root's HEAD"
K_G4_MISSING = "Guard 4: a missing branch is branch_not_found and never falls back to a readable HEAD"
K_G4_NAMES = "Guard 4: local main, master and .x refs exist, and naming one is still branch_name_invalid"
WH_IMPORT = 'import { readWorkspaceBranchSha, WorkspaceHeadUnreadable } from "./workspace-head";'
PB_CHECKS = "    validateBranchFormat(branch);\n    rejectProtectedBranch(branch);\n"
M("G1-PB1-push-binds-head-instead-of-the-branch", GD, E(WH_IMPORT, 'import { readWorkspaceHeadRef, WorkspaceHeadUnreadable } from "./workspace-head";\nconst readWorkspaceBranchSha = (p: string, _branch: string): string | undefined => readWorkspaceHeadRef(p).sha;'), T_GD, [K_G4_WT])
M("G1-PB2-missing-branch-falls-back-to-head", GD, [E(WH_IMPORT, 'import { readWorkspaceBranchSha, readWorkspaceHeadRef, WorkspaceHeadUnreadable } from "./workspace-head";'), E('if (sha === undefined) throw new PushBranchRefError("branch_not_found");', "if (sha === undefined) sha = readWorkspaceHeadRef(workspacePath).sha;")], T_GD, [K_G4_MISSING])
M("G1-PB3-branch-reader-follows-a-symlinked-ref-inside-git", WH, E("readSmallRegularFile(refPath, REF_MAX_BYTES)", "readSmallRegularFile(existsSync(refPath) ? kernelRealpathSync(refPath) : refPath, REF_MAX_BYTES)"), T_WH, ["a branch file that is a symlink to ANOTHER REF INSIDE .git is refused (ref_invalid), never followed"])
M("G1-PB4-branch-reader-skips-packed-refs", WH, E("  return packedRefSha(packed, name);", "  return undefined;"), T_WH, ["(#12668): the tip of a named local branch, whatever HEAD is a packed-only branch resolves from packed-refs"])
M("G1-PB5-push-branch-name-unchecked", GD, E(PB_CHECKS, ""), T_GD, [K_G4_NAMES])
M("G1-PB6-push-branch-protected-names-allowed", GD, E(PB_CHECKS, "    validateBranchFormat(branch);\n"), T_GD, [K_G4_NAMES, "push: main is branch_name_invalid", "push: master is branch_name_invalid"])
M("G1-PB7-push-branch-format-unchecked", GD, E(PB_CHECKS, "    rejectProtectedBranch(branch);\n"), T_GD, [K_G4_NAMES, "push: a traversal is branch_name_invalid"])
M("G1-PB8-unreadable-packed-refs-reads-as-not-found", WH, E('    if (err instanceof SmallFileError && err.code === "ENOENT") return undefined;\n    throw new WorkspaceHeadUnreadable("ref_unresolvable");\n', "    return undefined;\n"), T_WH, ["a branch the reader cannot rule out is a refusal, not 'not found': packed-refs too large, a symlink or a FIFO"])
M("G1-PB9-empty-directory-hides-a-packed-branch", WH, E(' && code !== "IS_DIRECTORY"', ""), T_WH, ["a packed branch behind an empty directory git left at its loose path still resolves"])
M("G1-PB10-correctable-push-refusal-reported-as-an-error", GF, E('if (correctable) reportApprovalOp("invalidInput",', 'if (correctable) reportApprovalOp("headReadFailed",'), T_GF, ["is the agent's to correct: its own text and exactly one warning with the reason"])
M("G1-PB11-correctable-push-refusal-tells-the-agent-to-give-up", GF, E("return deny(correctable ?? APPROVAL_UNAVAILABLE_DENY);", "return deny(APPROVAL_UNAVAILABLE_DENY);"), T_GF, ["is the agent's to correct: its own text and exactly one warning with the reason"])
M("G1-IC1-refused-shell-mint-ignored-by-the-registrar", CCP, E("  if (args.shellMintRefused === true && hasInstallation) {", "  if (false) {"), T_CCP, ["not-found (also a renamed repository): not registered", "a different installation: not registered", "indeterminate: not registered", "the production default is findRepoInstallation"])
M("G1-IC2-another-installation-accepted", CCP, E('    if (found.installationId !== expected) return "other_installation";\n', ""), T_CCP, ["a different installation: not registered"])
M("G1-IC3-unanswered-installation-check-is-lasting", CCP, E('isUnanswered(problem) ? "precondition-error" : "installation-unauthorized"', '"installation-unauthorized"'), T_CCP, ["indeterminate: not registered", "is bounded: a check that never settles is aborted and transient"])
M("G1-IC4-installation-check-ends-before-a-404-is-settled", CCP, E("CC_PUSH_INSTALLATION_CHECK_TIMEOUT_MS = 8_000;", "CC_PUSH_INSTALLATION_CHECK_TIMEOUT_MS = 3_000;"), T_CCP, ["is bounded: a check that never settles is aborted and transient"])
M("G1-IC5-installation-check-runs-in-every-session", CCP, E("  if (args.shellMintRefused === true && hasInstallation) {", "  if (hasInstallation) {"), T_CCP, ["no refused mint (the default): the check never runs and the tool registers"])

# ---- 18. #14893 Phase 3: no merge without an approval of that state (Guard 3 of the merge-only approval plan) ----
GMS = "server/github-merge-state.ts"
GM = "server/github-merge.ts"
FAKE_GH = "test/helpers/fake-merge-github.ts"
T_GMS = "test/github-merge-state.test.ts"
T_GM = "test/github-merge.test.ts"
K_G3_CALL = "is one call, with the approved commit, the method and the server's own text"
SEND = "    const sent = await send(run, number, method, approved);\n"
M("G3-1-merge-without-the-approved-commit", GM, E("{ sha: approved.headSha, merge_method: method,", "{ merge_method: method,"), T_GM, [K_G3_CALL])
M("G3-2-no-second-look-before-the-call", GM, E("      await recheckMerge(", "      if (false) await recheckMerge("), T_GM, ["the pull request changed since the approval: the approval is spent", "a check fails now since the approval: the approval is spent", "a queue was switched on since the approval: the approval is spent"])
M("G3-3a-unstable-accepted", GMS, E('    else add(state === "UNSTABLE", "checks_unclear");\n', ""), T_GMS, ["GitHub's merge state UNSTABLE {} is refused as checks_unclear"])
M("G3-3b-unknown-accepted", GMS, [E('if (p.mergeStateStatus === "UNKNOWN" || last.oid !== headSha)', "if (last.oid !== headSha)"), E('new Set(["CLEAN",', 'new Set(["CLEAN", "UNKNOWN",')], T_GMS, ["UNKNOWN twice is refused, and not asked a third time"])
M("G3-3c-blocked-accepted", GMS, E('  add(state === "BLOCKED" && out.length === 0, "blocked_other");\n', ""), T_GMS, ["GitHub's merge state BLOCKED {} is refused as blocked_other"])
M("G3-3d-a-word-nobody-knows-accepted", GMS, E("else if (!KNOWN_STATES.has(p.mergeStateStatus))", "else if (false)"), T_GMS, ["SOMETHING_NEW {} is refused as state_not_recognised"])
M("G3-4-an-answer-with-errors-is-read-as-no-queue", GMS, E("    if (answer.errors !== undefined) throw this.graphqlError(answer.errors);\n", ""), T_GMS, ["an answer with an error beside an empty queue is not 'no queue'"])
M("G3-5a-second-call-after-a-refusal", GM, E(SEND, "    let sent = await send(run, number, method, approved);\n    if (sent.outcome === \"refused\") sent = await send(run, number, method, approved);\n"), T_GM, ["GitHub's answer to the merge 405 is final", "GitHub's answer to the merge 409 is final"])
M("G3-5b-second-call-without-a-clear-answer", GM, E(SEND, "    let sent = await send(run, number, method, approved);\n    if (sent.outcome === \"unclear\") sent = await send(run, number, method, approved);\n"), T_GM, ["a lost connection: asked once, read again after the wait", "a 502: asked once, read again after the wait"])
M("G3-6-the-broker-lets-a-merge-through", CANON, E("export const VEND_REST_ENDPOINTS = [\n", 'export const VEND_REST_ENDPOINTS = [\n  { method: "PUT", path: "/repos/{repo}/pulls/{n}/merge" },\n'), T_CANV, ["VEND_REST_ENDPOINTS is exactly the two POST templates"])
M("G3-7-the-fake-always-says-clean", FAKE_GH, E("const mergeStateStatus = w.statesBefore.shift() ?? w.pull.mergeStateStatus;", 'const mergeStateStatus = "CLEAN";'), T_GMS, ["GitHub's merge state BLOCKED {} is refused as blocked_other", "UNKNOWN is asked once more after a wait, and the second answer counts"])
M("G3-8-an-unready-pull-request-goes-on-to-the-request", GF, E("        return deny(mergeRefusalText(err));\n", "        derived = { repo: err.subject.repo };\n"), T_GF, ["a merge that is not offered (#14893) a pull request that is not ready: the whole answer, and no event"])
M("G3-9-second-member-ignored", GMS, E("  if (members > 1) throw", "  if (false) throw"), T_GMS, ["two members: refused before GitHub is asked", "a second member joined: refused"])
M("G3-10a-missing-pull-request-rule-accepted", GMS, E('[!types.has("pull_request") && reviews === undefined, "rules_no_pull_request"],', '[false, "rules_no_pull_request"],'), T_GMS, ["a missing pull_request rule is refused as rules_no_pull_request"])
M("G3-10b-unread-bypass-read-as-none", GMS, [E("async (id) => {\n      const set = await this.get(", 'async (id) => {\n      const set: { current_user_can_bypass: string } = await this.get('), E('z.object({ current_user_can_bypass: z.string() }), "rules_unreadable");', 'z.object({ current_user_can_bypass: z.string() }), "rules_unreadable").catch(() => ({ current_user_can_bypass: "never" }));')], T_GMS, ["a failed read of one ruleset: refused", "GitHub does not say whether the App may skip a ruleset: refused as unread"])
M("G3-12-the-app-may-bypass", GMS, E('[appMayBypass, "rules_bypass"],', '[false, "rules_bypass"],'), T_GMS, ["the App may skip a ruleset (always): refused", "the App on the bypass list of the classic protection: refused"])
M("G3-13a-force-push-accepted", GMS, E('[!types.has("non_fast_forward") && ', "[false && "), T_GMS, ["a missing non_fast_forward rule is refused as rules_force_push"])
M("G3-13b-deletion-accepted", GMS, E('[!types.has("deletion") && ', "[false && "), T_GMS, ["a missing deletion rule is refused as rules_deletion"])
M("G3-13c-auto-merge-accepted", GMS, E('[r.autoMergeAllowed, "auto_merge_allowed"],', '[false, "auto_merge_allowed"],'), T_GMS, ["'Allow auto-merge' is refused"])
M("G3-14-merge-tool-without-the-broker", CCP, E("let mergeTool = args.brokerAdmitted === true;", "let mergeTool = true;"), T_CCP, ["not registered when the broker did not admit the session", "not registered when nobody says whether it did"])
M("G3-15-no-approval-line-in-the-commit", GM, E("approved this merge.\\n\\nSoleur-Approval: ${approvalId}`", "approved this merge.`"), T_GM, [K_G3_CALL, "the commit text takes the number and the approval's id only"])
M("G3-16-no-checks-never-accepted", GMS, E('checksOf(r, runs).state === "none" && early,', 'checksOf(r, runs).state === "none",'), T_GMS, ["must pass: no check run at all, and the last change long enough ago"])
M("G3-17-workflows-that-did-not-run-read-as-no-tests", GMS, E('(await reader.hasWorkflows(headSha, baseSha)) ? "workflows_none_ran" : "no_tests"', '"no_tests"'), T_GMS, ["no run, but the version has a workflow file", "no run, but the default branch has a workflow file"])
M("G3-18-title-left-to-github", GM, E("...mergeCommitText(number, approved.approvalId) }", "commit_message: mergeCommitText(number, approved.approvalId).commit_message }"), T_GM, [K_G3_CALL])
M("G3-19a-moved-base-accepted", GMS, E('      if (r.pullRequest.baseRef!.target.oid !== approved.baseSha) throw new MergeChangedError("base_moved");\n', ""), T_GMS, ["the second look the default branch moved: refused"])
M("G3-19b-another-repository-accepted", GMS, E('    if (r.databaseId !== approved.repoId) throw reader.fail("repository_changed");\n', ""), T_GMS, ["the second look another repository has the name now: refused"])
M("G3-20-queue-not-looked-at-when-clean", GMS, E("if (r.mergeQueue !== null) found", 'if (r.mergeQueue !== null && p.mergeStateStatus !== "CLEAN") found'), T_GMS, ["a merge queue is refused although the merge state is CLEAN", "the second look a queue was switched on: refused"])
M("G3-21-forbidden-classic-protection-read-as-none", GMS, E('err.cause === "http_404"', '(err.cause === "http_404" || err.cause === "http_403")'), T_GMS, ["403 on the classic protection is not 'none': refused"])
M("G3-9b-second-member-at-the-end-ignored", GMS, E("const [r] = await Promise.all([readPull(), oneMember()]);", "const [r] = await Promise.all([readPull()]);"), T_GMS, ["the pull request is read first and read again last a second member: no card"])
M("G3-9c-members-never-counted", CCP, E("countMembers: () => countWorkspaceMembers(args.workspaceId),", "countMembers: async () => 1,"), T_CCP, ["registered beside the other two when the broker admitted the session, with the same repository, base, grants and connection check"])
M("G3-12b-only-the-first-ruleset-is-asked", GMS, E("[...new Set(rules.map((x) => x.ruleset_id))]", "[...new Set(rules.map((x) => x.ruleset_id))].slice(0, 1)"), T_GMS, ["the App may skip the second of two rulesets (an organisation's): refused"])
M("G3-14b-a-refused-broker-gets-the-merge-tool", CCD, E('brokerAdmitted: brokerPosture.kind === "admitted",', 'brokerAdmitted: brokerPosture.kind !== "off",'), T_RF, ["a broker that refused the session: no tool, no word of it, and the gate can bind no merge"])
M("G3-14c-the-gate-gets-no-base-for-a-merge", CCD, E("mergeBase: hasMergeTool(approvalToolNames) ? heldLineDefaultBranch : null,", "mergeBase: null,"), T_RF, ["an admitted broker: registered, not pre-allowed, bound to the looked-up base, in every section of the prompt"])
M("G3-19c-no-last-read", GMS, E("const [r] = await Promise.all([readPull(), oneMember()]);", "const [r] = await Promise.all([first, oneMember()]);"), T_GMS, ["the pull request is read first and read again last another version: no card", "the pull request is read first and read again last a queue: no card"])
M("G3-19d-a-change-while-reading-accepted", GMS, E('  if (details && !same) throw reader.fail("changed_while_read");\n', ""), T_GMS, ["the pull request is read first and read again last another version: no card"])
M("G3-22-fewer-passed-checks-accepted", GMS, E("now.state === then.state && now.passed >= then.passed &&", "now.state === then.state &&"), T_GMS, ["the second look the card said 2 of 2 passed; one of them is gone"])
M("G3-23-another-version-merged-read-as-ours", GMS, E("return pull.merged && pull.head?.sha === a.headSha;", "return pull.merged;"), T_GM, ["merged meanwhile, but at another version: that was not this merge"])
M("G3-24-the-card-of-a-stopped-merge-waits", GF, E('...(stopped ? { mergeResult: { result: "stopped", at: new Date().toISOString() } } : {}),', ""), T_GF, ["a merge that is stopped once its approval is used: the card is told, on both paths, and another tool's card is not"])

json.dump(TABLE, open(sys.argv[1], "w"))
PYTBL
rc=$?
[ "$rc" = 0 ] && [ -s "$MUTANTS" ] || { printf 'HALT: mutant table could not be built (rc=%s)\n' "$rc"; exit 2; }

if [ "$LIST" = 1 ]; then jq -r '.[] | "\(.id)\t\(.test)\t\(if .equivalent then "equivalent" elif .residual then "residual" else "must-kill" end)"' "$MUTANTS"; exit 0; fi

# ---------------------------------------------------------------------------------------------------------------------
# Edit driver (python): applies every edit of one mutant to <root>: exact occurrence count, optional nth occurrence.
# ---------------------------------------------------------------------------------------------------------------------
APPLY_PY="$SB/apply.py"
cat > "$APPLY_PY" <<'PY'
import json, sys
mutants, idx, root = sys.argv[1], sys.argv[2], sys.argv[3]
table = json.load(open(mutants))
targets = range(len(table)) if idx == "all" else [int(idx)]
bad = 0
for i in targets:
    m = table[i]
    path = root + "/" + m["file"]
    try:
        s = open(path, encoding="utf-8").read()
    except OSError as e:
        print("MISSING FILE for %s: %s" % (m["id"], m["file"])); bad += 1; continue
    ok = True
    for e in m["edits"]:
        n = s.count(e["anchor"])
        if n != e["count"]:
            print("ANCHOR MISMATCH for %s: found %d, expected %d (anchor starts %r)" % (m["id"], n, e["count"], e["anchor"][:70])); ok = False; bad += 1; break
        nth = e.get("nth")
        if nth is None:
            s = s.replace(e["anchor"], e["replace"])
        else:
            parts = s.split(e["anchor"])
            out = parts[0]
            for k, p in enumerate(parts[1:], start=1):
                out += (e["replace"] if k == nth else e["anchor"]) + p
            s = out
    if ok and idx != "all":
        open(path, "w", encoding="utf-8").write(s)
sys.exit(3 if bad else 0)
PY

# --check-anchors: every edit against the PRISTINE app tree (read-only), no test run.
if [ "$CHECK_ANCHORS" = 1 ]; then
  python3 "$APPLY_PY" "$MUTANTS" all "$APP"
  rc=$?
  if [ "$rc" = 0 ]; then printf 'anchors: all %s rows apply\n' "$(jq 'length' "$MUTANTS")"; exit 0; fi
  printf 'anchors: STALE (rc=%s)\n' "$rc"; exit 1
fi

START=$(date +%s)
CHECKED=0 PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf '[ok]   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '[FAIL] %s\n' "$1"; }
check() { # check <label> <command...>: CHECKED moves at the call site, never in ok/bad
  local label="$1"; shift
  CHECKED=$((CHECKED + 1))
  if "$@"; then ok "$label"; else bad "$label"; fi
}

# Instrument self-test: drive both helpers once and require every observable to have moved.
p0=$PASS f0=$FAIL
ok "instrument self-test (pass path)" >/dev/null
bad "instrument self-test (fail path, expected)" >/dev/null
if [ $((PASS - p0)) -ne 1 ] || [ $((FAIL - f0)) -ne 1 ]; then printf 'HALT: the pass/fail helpers did not both move\n'; exit 1; fi
PASS=$p0 FAIL=$f0

PRISTINE="$SB/.pristine"
APPCOPY="$SB/apps/web-platform"
mkdir -p "$PRISTINE" "$APPCOPY" || exit 2
# vitest.config.ts and its global setup reach ../../../plugins/soleur/test/lib/*; the buildAllowedTools judge also
# enumerates plugin skill/agent/command frontmatter. Copy exactly those narrow trees: copying is deliberate because a
# plugin symlink would make plugins/../knowledge-base and root markdown realpath-reachable from the sandbox.
mkdir -p "$SB/plugins/soleur/test" && cp -a "$REPO/plugins/soleur/test/lib" "$SB/plugins/soleur/test/lib" || exit 2
for plugin_part in skills agents commands; do
  cp -a "$REPO/plugins/soleur/$plugin_part" "$SB/plugins/soleur/$plugin_part" || exit 2
done
# Deliberately no live knowledge-base symlink. This sandbox is path hygiene, not OS confinement: absolute host paths
# remain reachable to the test process, so the mechanical import/access census is the proof that no mutation judge
# consumes allowlisted checkout markdown. Suites that exercise knowledge-base behavior synthesize their own fixture
# repositories; if a future judge genuinely needs live KB input, its control run must fail here until re-proved.
if [ -e "$SB/knowledge-base" ] || [ -L "$SB/knowledge-base" ]; then
  printf 'HALT: live knowledge-base reached the mutation sandbox; markdown-only applicability proof is void\n'
  exit 2
fi

# Tracked-file status of the WHOLE app tree before and after: the battery must leave no mutated source behind.
git_status() { git -C "$APP" status --porcelain -- . 2>/dev/null | sort; }
STATUS_BEFORE="$(git_status)"
assert_fixture_dir "$SB"

tar -C "$APP" --exclude=./node_modules --exclude=./.next --exclude=./e2e --exclude=./public --exclude=./docs -cf - . | tar -C "$APPCOPY" -xf -
rc=$?; [ "$rc" = 0 ] || { printf 'HALT: could not copy the app tree (rc=%s)\n' "$rc"; exit 2; }
# A full byte copy of node_modules is the expensive portable fallback, but a symlink would be a realpath portal back to
# the checkout. The sandbox is created beside the checkout so GNU cp can hardlink the read-only dependency tree cheaply;
# cache directories are then dropped so vitest recreates them in the sandbox namespace. If hardlinks are unavailable the
# harness falls back to a real byte copy; it never silently reintroduces the portal.
cp_err="$(mktemp "$SB/cp-node-modules.XXXXXX")" || exit 2
if cp -al "$APP/node_modules" "$APPCOPY/node_modules" 2>"$cp_err"; then
  rm -f "$cp_err" || exit 2
else
  hardlink_err="$(tr '\n' ' ' < "$cp_err" | cut -c1-300)"
  rm -rf -- "$APPCOPY/node_modules" || { printf 'HALT: partial hardlink node_modules copy could not be removed before byte-copy fallback\n'; exit 2; }
  if cp -a "$APP/node_modules" "$APPCOPY/node_modules" 2>"$cp_err"; then
    printf 'WARN: hardlink node_modules copy unavailable; using a byte copy instead (hardlink cp stderr: [%s])\n' "$hardlink_err"
    rm -f "$cp_err" || exit 2
  else
    printf 'HALT: could not copy node_modules into the mutation sandbox; hardlink cp stderr: [%s]; byte cp stderr: [%s]\n' "$hardlink_err" "$(tr '\n' ' ' < "$cp_err" | cut -c1-300)"
    exit 2
  fi
fi
rm -rf -- "$APPCOPY/node_modules/.vite" "$APPCOPY/node_modules/.cache" || { printf 'HALT: could not drop dependency cache directories in the mutation sandbox\n'; exit 2; }
sandbox_real="$(realpath "$SB")" || exit 2
symlink_escape=""
while IFS= read -r -d '' sandbox_link; do
  link_target="$(realpath "$sandbox_link" 2>/dev/null)" || { symlink_escape="$sandbox_link (unresolved)"; break; }
  case "$link_target" in
    "$sandbox_real"|"$sandbox_real"/*) ;;
    *) symlink_escape="$sandbox_link -> $link_target"; break ;;
  esac
done < <(find "$SB" -type l -print0)
if [ -n "$symlink_escape" ]; then
  printf 'HALT: mutation sandbox symlink escapes its root: %s\n' "$symlink_escape"
  exit 2
fi
# Repeat after population, not only before it: a later copy/link must fail control immediately.
if [ -e "$SB/knowledge-base" ] || [ -L "$SB/knowledge-base" ]; then
  printf 'HALT: live knowledge-base reached the mutation sandbox; markdown-only applicability proof is void\n'
  exit 2
fi
for root_md in "$SB"/*.md; do
  if [ -e "$root_md" ] || [ -L "$root_md" ]; then
    printf 'HALT: root-level markdown reached the mutation sandbox; markdown-only applicability proof is void\n'
    exit 2
  fi
done
# Pristine copies of every file any mutant edits.
while IFS= read -r f; do
  [ "$f" = "null" ] && continue
  mkdir -p "$PRISTINE/$(dirname "$f")" && cp "$APP/$f" "$PRISTINE/$f" || { printf 'HALT: cannot snapshot %s\n' "$f"; exit 2; }
done < <(jq -r '.[].file' "$MUTANTS" | sort -u)

# ---------------------------------------------------------------------------------------------------------------------
# Judge (python), driven by the vitest JSON report. Prints "<VERDICT>\t<detail>".
# ---------------------------------------------------------------------------------------------------------------------
JUDGE_PY="$SB/judge.py"
cat > "$JUDGE_PY" <<'PY'
import json, os, re, sys
report, rc, kills = sys.argv[1], int(sys.argv[2]), json.loads(sys.argv[3])
names_path, blast = sys.argv[4], float(sys.argv[5])
# The control run's PASSED full names: attribution is by EXACT COUNT against them (see below).
ctrl = open(names_path, encoding="utf-8").read().split("\n") if os.path.isfile(names_path) else []
PARSE = re.compile(r"SyntaxError|Transform failed|Failed to parse|Unexpected token|Cannot find module|Failed to resolve import|is not defined|Expected|ParseError", re.I)
def out(v, d=""):
    print("%s\t%s" % (v, d)); sys.exit(0)
if rc in (124, 137, 143) or rc > 128:
    out("UNRESOLVED", "timeout or signal (rc=%d)" % rc)
if not os.path.isfile(report) or os.path.getsize(report) == 0:
    out("UNRESOLVED", "no report (rc=%d)" % rc)
try:
    d = json.load(open(report, encoding="utf-8"))
except ValueError:
    out("UNRESOLVED", "unreadable report")
suites = d.get("testResults") or []
if not suites:
    out("UNRESOLVED", "report has no test file")
dead = [s for s in suites if s.get("status") == "failed" and not s.get("assertionResults")]
if dead:
    msg = " ".join(str(s.get("message", "")) for s in dead)
    out("BROKEN" if PARSE.search(msg) else "UNRESOLVED", "suite did not run: " + msg.strip().replace("\n", " ")[:120])
if int(d.get("numTotalTests", 0)) == 0:
    out("UNRESOLVED", "no tests ran")
failed = [a.get("fullName", "") for s in suites for a in s.get("assertionResults", []) if a.get("status") == "failed"]
if not failed:
    out("SURVIVED" if rc == 0 else "UNRESOLVED", "no failed test" if rc == 0 else "non-zero exit (rc=%d) with no failed test" % rc)
if rc == 0:
    out("UNRESOLVED", "failed tests with exit 0")
total = int(d.get("numTotalTests", 0))
shown = "; ".join(n[:90] for n in failed[:12])
# A row with no named detector cannot be attributed: any failing test would credit it (review FD-5).
if not kills:
    out("MISATTRIBUTED", "the row names no detector test; %d failed: %s" % (len(failed), shown))
# EXACT-COUNT attribution. Every named substring must match the SAME NUMBER of failed tests as it matches control-passed
# tests: a title shared by several it.each cases is credited only when ALL of its cases fail, so a future narrower
# regression in one case cannot read KILLED, and a substring that is a prefix of an unrelated test does not widen it.
for k in kills:
    n_ctrl = sum(1 for n in ctrl if k in n)
    n_fail = sum(1 for n in failed if k in n)
    if n_ctrl == 0:
        out("UNRESOLVED", "named detector [%s] matches no control-passed test" % k[:90])
    if n_fail != n_ctrl:
        out("MISATTRIBUTED", "[%s] matches %d control-passed test(s) but %d failed; failed: %s" % (k[:80], n_ctrl, n_fail, shown))
# Blast radius: a crash or a global breakage that fails (nearly) the whole file is not a kill by its named test.
if total and len(failed) / total > blast:
    out("UNRESOLVED", "blast radius %d/%d failed exceeds the row's bound %.2f (a crash that fails the file is not a kill)" % (len(failed), total, blast))
out("KILLED", "%d/%d failed; named tests failed: %s" % (len(failed), total, "; ".join(k[:60] for k in kills)))
PY
judge() { # judge <report.json> <rc> <kills-json> <control-passed-names-file> [blast-bound] -> "<VERDICT>\t<detail>"
  python3 "$JUDGE_PY" "$1" "$2" "$3" "$4" "${5:-0.5}"
}
verdict_of() { printf '%s' "${1%%$'\t'*}"; }

# Control reader (python): <report> -> "<passed> <failed> <suite-failures>" and the passed full names, one per line, in <names>.
CTRL_PY="$SB/ctrl.py"
cat > "$CTRL_PY" <<'PY'
import json, sys
report, names = sys.argv[1], sys.argv[2]
try:
    d = json.load(open(report, encoding="utf-8"))
except (OSError, ValueError):
    print("? ? ?"); sys.exit(0)
suites = d.get("testResults") or []
passed = [a.get("fullName", "") for s in suites for a in s.get("assertionResults", []) if a.get("status") == "passed"]
failed = [a for s in suites for a in s.get("assertionResults", []) if a.get("status") == "failed"]
dead = [s for s in suites if s.get("status") == "failed" and not s.get("assertionResults")]
open(names, "w", encoding="utf-8").write("\n".join(passed))
print("%d %d %d" % (len(passed), len(failed), len(dead)))
PY

run_test() { # run_test <testfile> <log> -> exit status in $RUN_RC; JSON report at <log>.json
  rm -f "$2.json"
  ( cd "$APPCOPY" && timeout -k 5 240 "$VITEST" run "$1" --reporter=default --reporter=json --outputFile.json="$2.json" ) > "$2" 2>&1
  RUN_RC=$?
}

# ---------------------------------------------------------------------------------------------------------------------
# Static checker for the real-SDK probe (harness row a). Strips comments FIRST, then requires every anchor. Emits the same
# JSON shape as vitest so the judge is shared: one "assertion" per anchor, failed when the anchor is absent from the code.
# It runs against a COPY of the probe. A TEXT PIN, not a behavioural test (see the header).
# ---------------------------------------------------------------------------------------------------------------------
PROBE_PY="$SB/probe_static.py"
cat > "$PROBE_PY" <<'PY'
import json, re, sys

def strip_comments(s):
    out, i, n = [], 0, len(s)
    while i < n:
        c, d = s[i], s[i + 1] if i + 1 < n else ""
        if c == "/" and d == "/":
            while i < n and s[i] != "\n": i += 1
        elif c == "/" and d == "*":
            i += 2
            while i < n and not (s[i] == "*" and i + 1 < n and s[i + 1] == "/"):
                if s[i] == "\n": out.append("\n")
                i += 1
            i += 2
        elif c in "\"'`":
            q = c; out.append(c); i += 1
            while i < n and s[i] != q:
                if s[i] == "\\" and i + 1 < n: out.append(s[i]); i += 1
                out.append(s[i]); i += 1
            out.append(q); i += 1
        else:
            out.append(c); i += 1
    return "".join(out)

NEED = [
    ("probe: a case where canUseTool was never invoked is the BYPASS verdict", r'\} else if \(!r\.invoked\) verdict = "BYPASS";'),
    ("probe: ok requires the deny to be honoured and the tier gated", r'verdict = denyHonoured && r\.tier === "gated" \? "ok" : "FAIL";'),
    ("probe: denyHonoured is invoked, handler not run, every decision deny", r'const denyHonoured = r\.invoked && !r\.handlerRan && r\.behaviors\.length > 0 && r\.behaviors\.every\(\(b\) => b === "deny"\);'),
    ("probe: a BYPASS, FAIL or non-bypassing canary fails the run", r'if \(verdict === "BYPASS" \|\| verdict === "FAIL" \|\| verdict === "CANARY-NOT-BYPASSING"\) failed = true;'),
    ("probe: the exit code is 1 when a case failed", r'process\.exit\(failed \? 1 :'),
    ("probe: the stub body records that it ran (handlerRan)", r'if \(s\.name === c\.tool\) handlerRan = true;'),
    ("probe: invoked comes from the names production canUseTool saw", r'seen\.push\(toolName\);[\s\S]*invoked: seen\.includes\(target\)'),
    ("probe: the decision recorded is the one production canUseTool returned", r'behaviors\.push\(String\(r\?\.behavior\)\);'),
    ("probe: the tier is read from the production tier map", r'if \(toolName === target\) tier = getToolTier\(toolName\);'),
    ("probe: the probe approver answers Reject, so a bypass would be the only way the stub runs", r'abortableReviewGate: async \(\) => \{ gateCalls \+= 1; return "Reject"; \},'),
]
src = open(sys.argv[1], encoding="utf-8").read()
code = strip_comments(src)
results = []
for name, rx in NEED:
    results.append({"fullName": name, "status": "passed" if re.search(rx, code) else "failed"})
nfail = sum(1 for r in results if r["status"] == "failed")
json.dump({"numTotalTests": len(results), "numFailedTests": nfail, "numPassedTests": len(results) - nfail,
           "testResults": [{"name": sys.argv[1], "status": "failed" if nfail else "passed", "assertionResults": results}]},
          open(sys.argv[2], "w"))
for r in results:
    if r["status"] == "failed": print("MISSING " + r["fullName"])
sys.exit(1 if nfail else 0)
PY
probe_static() { # probe_static <probe.ts> <log> -> RUN_RC, JSON at <log>.json
  rm -f "$2.json"
  python3 "$PROBE_PY" "$1" "$2.json" > "$2" 2>&1
  RUN_RC=$?
}

# --- Harness row (b-judge): the judge itself, driven with canned reports.
CAN="$SB/canned"; mkdir -p "$CAN"
jq -n '{numTotalTests:3,testResults:[{status:"passed",assertionResults:[{fullName:"a one",status:"passed"},{fullName:"a two",status:"passed"},{fullName:"a three",status:"passed"}]}]}' > "$CAN/green.json"
jq -n '{numTotalTests:3,testResults:[{status:"failed",assertionResults:[{fullName:"a one",status:"failed"},{fullName:"a two",status:"passed"},{fullName:"a three",status:"passed"}]}]}' > "$CAN/red-designed.json"
jq -n '{numTotalTests:3,testResults:[{status:"failed",assertionResults:[{fullName:"a one",status:"passed"},{fullName:"a two",status:"failed"},{fullName:"a three",status:"passed"}]}]}' > "$CAN/red-other.json"
jq -n '{numTotalTests:0,testResults:[{status:"failed",message:"Error: Transform failed with 1 error: SyntaxError: Unexpected token",assertionResults:[]}]}' > "$CAN/parse.json"
jq -n '{numTotalTests:0,testResults:[{status:"failed",message:"Error: Test timed out in a hook",assertionResults:[]}]}' > "$CAN/dead.json"
printf 'not json' > "$CAN/garbage.json"
printf 'a one\na two\na three' > "$CAN/names.txt"
# Three it.each cases that share a title, plus an unrelated test.
printf 't case 1\nt case 2\nt case 3\nother' > "$CAN/names-shared.txt"
jq -n '{numTotalTests:4,testResults:[{status:"failed",assertionResults:[{fullName:"t case 1",status:"failed"},{fullName:"t case 2",status:"passed"},{fullName:"t case 3",status:"passed"},{fullName:"other",status:"passed"}]}]}' > "$CAN/shared-one.json"
jq -n '{numTotalTests:4,testResults:[{status:"failed",assertionResults:[{fullName:"t case 1",status:"failed"},{fullName:"t case 2",status:"failed"},{fullName:"t case 3",status:"failed"},{fullName:"other",status:"passed"}]}]}' > "$CAN/shared-all.json"
jq -n '{numTotalTests:4,testResults:[{status:"failed",assertionResults:[{fullName:"t case 1",status:"failed"},{fullName:"t case 2",status:"failed"},{fullName:"t case 3",status:"failed"},{fullName:"other",status:"failed"}]}]}' > "$CAN/crash-all.json"
check "judge: canned green reads SURVIVED" test "$(verdict_of "$(judge "$CAN/green.json" 0 '["a one"]' "$CAN/names.txt")")" = SURVIVED
check "judge: a failure of the NAMED test reads KILLED" test "$(verdict_of "$(judge "$CAN/red-designed.json" 1 '["a one"]' "$CAN/names.txt")")" = KILLED
check "judge: a failure of a DIFFERENT test reads MISATTRIBUTED, never KILLED (a describe-title substring cannot credit the row)" test "$(verdict_of "$(judge "$CAN/red-other.json" 1 '["a one"]' "$CAN/names.txt")")" = MISATTRIBUTED
check "judge: a parse error reads BROKEN, never KILLED" test "$(verdict_of "$(judge "$CAN/parse.json" 1 '["a one"]' "$CAN/names.txt")")" = BROKEN
check "judge: a suite that died without a parse error reads UNRESOLVED" test "$(verdict_of "$(judge "$CAN/dead.json" 1 '["a one"]' "$CAN/names.txt")")" = UNRESOLVED
check "judge: a verdict-less non-zero exit (no report) reads UNRESOLVED, never KILLED" test "$(verdict_of "$(judge "$CAN/missing.json" 1 '["a one"]' "$CAN/names.txt")")" = UNRESOLVED
check "judge: an unreadable report reads UNRESOLVED" test "$(verdict_of "$(judge "$CAN/garbage.json" 1 '["a one"]' "$CAN/names.txt")")" = UNRESOLVED
check "judge: a timeout (rc 124) reads UNRESOLVED even when the report shows a red" test "$(verdict_of "$(judge "$CAN/red-designed.json" 124 '["a one"]' "$CAN/names.txt")")" = UNRESOLVED
check "judge: a red report with exit 0 reads UNRESOLVED" test "$(verdict_of "$(judge "$CAN/red-designed.json" 0 '["a one"]' "$CAN/names.txt")")" = UNRESOLVED
check "judge: a green report with a non-zero exit reads UNRESOLVED (a crash after the tests is not a survivor)" test "$(verdict_of "$(judge "$CAN/green.json" 1 '["a one"]' "$CAN/names.txt")")" = UNRESOLVED
check "judge: every named test must fail (one of two missing is MISATTRIBUTED)" test "$(verdict_of "$(judge "$CAN/red-designed.json" 1 '["a one","a three"]' "$CAN/names.txt")")" = MISATTRIBUTED
check "judge: a shared title is credited only when ALL its cases fail (one of three failing is MISATTRIBUTED, never KILLED)" test "$(verdict_of "$(judge "$CAN/shared-one.json" 1 '["t case"]' "$CAN/names-shared.txt" 0.9)")" = MISATTRIBUTED
check "judge: all cases of a shared title failing reads KILLED when the row declares the blast radius it needs" test "$(verdict_of "$(judge "$CAN/shared-all.json" 1 '["t case"]' "$CAN/names-shared.txt" 0.9)")" = KILLED
check "judge: the same failures beyond the default blast bound read UNRESOLVED, never KILLED" test "$(verdict_of "$(judge "$CAN/shared-all.json" 1 '["t case"]' "$CAN/names-shared.txt")")" = UNRESOLVED
check "judge: a crash that fails the whole file reads UNRESOLVED even when it fails the named test" test "$(verdict_of "$(judge "$CAN/crash-all.json" 1 '["t case"]' "$CAN/names-shared.txt" 0.9)")" = UNRESOLVED
check "judge: a must-kill row that names no detector never reads KILLED (any failing test would credit it)" test "$(verdict_of "$(judge "$CAN/red-designed.json" 1 '[]' "$CAN/names.txt")")" = MISATTRIBUTED
check "judge: a named detector that is not a control-passed test reads UNRESOLVED" test "$(verdict_of "$(judge "$CAN/red-designed.json" 1 '["no such test"]' "$CAN/names.txt")")" = UNRESOLVED

# --- Harness row (probe-comment): an anchor that survives only inside a comment does not satisfy the static checker.
printf '%s\n' '// } else if (!r.invoked) verdict = "BYPASS";' 'const x = 1; /* process.exit(failed ? 1 : 0) */' > "$CAN/commented.ts"
python3 "$PROBE_PY" "$CAN/commented.ts" "$CAN/commented.json" > "$CAN/commented.log" 2>&1
check "harness row (probe-comment): anchors that exist only in comments are reported MISSING by the static probe checker" grep -q 'MISSING probe: a case where canUseTool was never invoked is the BYPASS verdict' "$CAN/commented.log"

assert_fixture_dir "$SB"
# The floor is the row count (git holds how it grew). The verdict classes are pinned too (below, full run only).
MIN_MUTANTS=609
TOTAL="$(jq 'length' "$MUTANTS")"
if [ "$TOTAL" -lt "$MIN_MUTANTS" ]; then printf 'HALT: mutant table has %s rows, floor %s: a truncated table is vacuous\n' "$TOTAL" "$MIN_MUTANTS"; exit 1; fi
if [ "$TOTAL" != "$DECLARED_TOTAL" ]; then printf 'HALT: mutant table has %s rows but DECLARED_TOTAL is %s — rows arms cannot tile an unaccounted table\n' "$TOTAL" "$DECLARED_TOTAL" >&2; exit 2; fi
if [ "$(jq -r '.[].id' "$MUTANTS" | sort | uniq -d | wc -l)" != 0 ]; then printf 'HALT: mutant table row ids are not unique — exact arm membership would be ambiguous\n' >&2; exit 2; fi

# Explicit survivor-class census. The table rows carry the reasons; these ids are the census a range
# intersects. A reclassified or newly surviving row without a deliberate edit here is a harness failure,
# never a silent change in one arm's expected verdicts.
EQUIVALENT_IDS=(
  G1-R4-allow-on-unknown-outcome
  G1-W6-abort-during-sleep-not-honoured
  G1-GD24-factory-head-shape-unchecked
  G1-ISO7b-hardened-child-cwd-before-the-option-spread
)
RESIDUAL_IDS=(
  G1-F5-flag-truthy-is-on
  G1-DB3-template-built-rpc-name-in-a-tool-builder
)
actual_eq_ids="$(jq -r '.[] | select(.equivalent != null) | .id' "$MUTANTS" | sort | tr '\n' ' ')"
actual_resid_ids="$(jq -r '.[] | select(.residual != null) | .id' "$MUTANTS" | sort | tr '\n' ' ')"
expected_eq_ids="$(printf '%s\n' "${EQUIVALENT_IDS[@]}" | sort | tr '\n' ' ')"
expected_resid_ids="$(printf '%s\n' "${RESIDUAL_IDS[@]}" | sort | tr '\n' ' ')"
if [ "$actual_eq_ids" != "$expected_eq_ids" ] || [ "$actual_resid_ids" != "$expected_resid_ids" ]; then
  printf 'HALT: survivor-class census drifted (equivalent table=[%s] census=[%s]; residual table=[%s] census=[%s])\n'     "$actual_eq_ids" "$expected_eq_ids" "$actual_resid_ids" "$expected_resid_ids" >&2
  exit 2
fi
MUST_KILL_ROWS=$((DECLARED_TOTAL - ${#EQUIVALENT_IDS[@]} - ${#RESIDUAL_IDS[@]}))
if [ "$MUST_KILL_ROWS" != 603 ]; then printf 'HALT: must-kill census is %s, expected 603\n' "$MUST_KILL_ROWS" >&2; exit 2; fi
declare -A IS_EQUIVALENT_ROW=() IS_RESIDUAL_ROW=()
for class_id in "${EQUIVALENT_IDS[@]}"; do IS_EQUIVALENT_ROW["$class_id"]=1; done
for class_id in "${RESIDUAL_IDS[@]}"; do IS_RESIDUAL_ROW["$class_id"]=1; done

# --- Harness row (a-anchor): a missing anchor must fail the apply step.
BOGUS="$SB/bogus.json"
jq -n '[{id:"bogus",file:"server/approval/gate-flow.ts",edits:[{anchor:"@@no such anchor@@",replace:"x",count:1,nth:null}],test:"x",kill:[],equivalent:null,residual:null}]' > "$BOGUS"
python3 "$APPLY_PY" "$BOGUS" 0 "$APPCOPY" > /dev/null 2>&1
rc=$?
check "harness row (a-anchor): a mutant whose anchor is missing fails the apply step (rc 3, never a skip)" test "$rc" = 3

# --- Control: the unedited copy, on every distinct test file, must be GREEN with a literal floor of tests, and every test
# name a row relies on must be among the PASSED tests (so a typo or a renamed test is a harness failure, not a silent no-op).
declare -A FLOOR=(
  ["test/approval/gate-flow.test.ts"]=134  # 129 until #12597 (a disabled and a throwing flag read over all eight tools), 133 at #11534 PR 1, +1 from its review (read errors before a decision)
  ["test/approval/legacy-push-owner-fallback.test.ts"]=138  # #12597: 1 precondition + 15 per-tool cases x 8 tools + 16 exempt-tool cases + 1 cap race (review added the 3 answer-time cases, then the hung-read abort and the answer-time session end)
  ["test/approval/session-slot-reservation.test.ts"]=25  # #12657 (#11534 Guard 1): rows G1-CAP5..CAP7, G1-PC3..PC6
  ["test/approval/gate-flow-resolver-snapshot.test.ts"]=3
  ["test/approval/canonical.test.ts"]=86
  ["test/approval/hash-key.test.ts"]=34  # #11637 PR-3b1: rows G1-K9 (the injected key's 32-byte check) and G1-K10 (the all-zero key)
  ["test/approval/waiters.test.ts"]=24
  ["test/approval/service.test.ts"]=44
  ["test/approval/migration-180-approval-request.test.ts"]=92
  ["test/approval/tools-census.test.ts"]=37  # #11637: the nine-name set, the vend tier and the vend sweep self-test
  ["test/approval/cc-approval-fail-closed.test.ts"]=47  # #11637: the vend describe (2 arms x 2 runners x 2 queue states, a must-pass and the floor)
  ["test/approval/runner-census.test.ts"]=17
  ["test/approval/flag.test.ts"]=5
  ["test/approval/decide-boundary.test.ts"]=52
  ["test/approval/render.test.ts"]=44
  ["test/approval/grants.test.ts"]=13
  ["test/approval/migration-180-decide-closed.test.ts"]=9
  ["test/approval/gate-flow-grant-deny-paths.test.ts"]=9
  ["test/approval/execution-grant-handlers.test.ts"]=10
  ["test/server/ws-handler-approval.test.ts"]=75
  ["test/build-allowed-tools-census.test.ts"]=47
  ["test/github-tools-push-grant.test.ts"]=26
  ["test/push-branch-pinned.test.ts"]=7
  ["test/approval/gate-deps.test.ts"]=60
  ["test/approval/approval-ops-real-sink.test.ts"]=13
  ["test/approval/ops-sink.test.ts"]=39
  ["test/approval/gate-flow-payload.test.ts"]=4
  ["test/approval/builder-grants-required.test.ts"]=14
  ["test/account-delete.test.ts"]=55
  ["test/approval/permission-callback-gated-branch.test.ts"]=3
  ["test/cc-dispatcher-real-factory.test.ts"]=190
  ["test/cc-github-push.test.ts"]=70  # #12668: rows G1-IC1..IC5
  ["test/push-branch-hardened.test.ts"]=133
  ["test/git-auth-hardened-env.test.ts"]=66
  ["test/git-auth-hardened.test.ts"]=10
  ["test/git-isolated-push-dir.test.ts"]=59
  ["test/approved-push-copy.test.ts"]=26  # #14597: rows G1-APS1..5, 15, 23, 37, 42 and ISO38
  ["test/approved-push-store.test.ts"]=51  # #14597: rows G1-APS7..11, 16, 29, 30, 34, 36, 39..41, 43, 53 and ISO39..41, ISO73
  ["test/approved-push-runs.test.ts"]=23  # #14597: rows G1-APS22, 27a, 27b, 31, 32, APE4, APE6, APR8
  ["test/approved-push-reaper.test.ts"]=15  # #14597: rows G1-APR1..4, 11
  ["test/cc-dispatcher-checkpoint-on-disconnect.test.ts"]=12  # #14597: rows G1-APE2, APE3
  ["test/abort-workspace-member-sessions.test.ts"]=14  # #14597: rows G1-APE5, APE9
  ["test/server-index-boot-pin-line.test.ts"]=1  # #14597: rows G1-APS33, 52, APE8 (one test drives the whole boot and shutdown)
  ["test/workspace-tenant-artifacts-reap.test.ts"]=11  # #14597: rows G1-APR5..7, APR10
  ["test/ci-deploy-marker-literal-parity.test.ts"]=8  # #14597: row G1-APR9
  ["test/approved-push-remove.test.ts"]=20  # #14597: row G1-APS49
  ["test/census-git-push-sites.test.ts"]=12  # #14597: row G1-APS38
  ["test/server/member-rpc-caller-override-wrapper.test.ts"]=8  # #14597: rows G1-APE10, APE11
  ["test/server/transfer-ownership-wrapper.test.ts"]=7  # #14597: row G1-APE12
  ["test/approval/workspace-head.test.ts"]=53  # #12668: rows G1-PB3, PB4, PB8, PB9 (54 tests, one skipped as uid 0)
  ["test/server/inngest/cron-safe-commit.test.ts"]=96
  ["test/approval/rpc-client.test.ts"]=5  # #11534: rows G1-RPC1..2 (AC-A16 adapter); +2 H13 fresh-object and prototype tests
  ["test/supabase-migrations/199-approval-request-anonymise-count.test.ts"]=16  # #11534: rows G199-1..6 (16 shape tests: review dropped the tautological unlisted-change test, added the base-body premise and the rollback-doc pointer tests)
  ["test/supabase-migrations/198-approval-request-vend-surfaces.test.ts"]=18  # #11637 PR-3a: 3 replaced-body rows + 15 shape tests (review: the F55/F57 re-check row)
  ["test/supabase-migrations/214-approval-request-vend-used-before.test.ts"]=17  # #13618: rows G214-1, G214-2
  ["test/approval/vend-rest-body.test.ts"]=64  # #13946 T16: rows G1-VRB1..VRB3
  ["test/approval/canonical-vend.test.ts"]=140  # CTO F52: rows G1-CV1..CV4, CV10, CV16..CV22 (the REST allowlist replaced the generic path and query rows; was 145)
  ["test/credential-broker/vend-audit.test.ts"]=40  # #11637 PR-3a task 5.3: rows G1-CV11..CV13 (CTO F57: 2 fewer reasons, 2 fewer it.each cases; was 42)
  ["test/credential-broker/classify.test.ts"]=561  # #14893 phase 1: row G1-PR1 and the review of PR #14940; #14894 added 19
  ["test/credential-broker/vend-decision.test.ts"]=105  # #11637 PR-3a task 5.3: row G1-CV14
  ["test/workflow-ref.test.ts"]=38  # #14595: rows G1-WR4..WR10
  ["test/github-tools-workflow-grant.test.ts"]=35  # #14595: rows G1-WR11..WR15
  ["test/trigger-workflow.test.ts"]=37  # #14595: rows G1-WR16, WR18
  ["test/github-api-retry.test.ts"]=33  # #14595: row G1-WR17
  ["test/approval/landing-page.test.tsx"]=50  # #14595: row G1-WR19
  ["test/approval/reattach-redaction.test.ts"]=49  # #14595: row G1-WR20
  ["test/github-merge-state.test.ts"]=130  # #14893 Phase 3: the reads of the rows G3-*
  ["test/github-merge.test.ts"]=52  # #14893 Phase 3: the call of the rows G3-*
  ["test/credential-broker/vend-create.test.ts"]=24  # #11637 PR-3a review: rows G1-VC1..VC5 (26 by the test-design seat's count; floor below it)
)
for tf in $(jq -r '.[].test' "$MUTANTS" | sort -u); do
  if [ "$tf" = "static:probe" ]; then
    # Control for the static checker: the pristine probe passes it, and it has all ten anchors to check.
    probe_static "$APPCOPY/scripts/dev-probe-approval-gate.ts" "$SB/control.probe.log"
    CHECKED=$((CHECKED + 1))
    if [ "$RUN_RC" != 0 ]; then printf 'HALT: the CONTROL probe checker is not green (the probe lost an assertion, or an anchor now lives only in a comment):\n'; cat "$SB/control.probe.log"; exit 1; fi
    cp "$SB/control.probe.log.json" "$SB/control.probe.json"
    python3 "$CTRL_PY" "$SB/control.probe.log.json" "$SB/names.probe" > /dev/null
    ok "control: the real-SDK probe carries its 10 verdict anchors in code (comments stripped)"
    continue
  fi
  floor="${FLOOR[$tf]:-}"
  [ -n "$floor" ] || { printf 'HALT: no control floor for test file %s\n' "$tf"; exit 1; }
  base="$(basename "$tf")"
  run_test "$tf" "$SB/control.$base.log"
  read -r passed failed dead < <(python3 "$CTRL_PY" "$SB/control.$base.log.json" "$SB/names.$base")
  if [ "$RUN_RC" != 0 ] || [ "$failed" != 0 ] || [ "$dead" != 0 ] || [ "$passed" = "?" ] || [ "$passed" -lt "$floor" ]; then
    printf 'HALT: the CONTROL run of %s is not green with at least %s tests (rc=%s, passed=%s, failed=%s, dead suites=%s): the battery is void\n' "$tf" "$floor" "$RUN_RC" "$passed" "$failed" "$dead"
    tail -30 "$SB/control.$base.log"
    exit 1
  fi
  CHECKED=$((CHECKED + 1))
  ok "control: $tf is green ($passed tests)"
done

# Every `kill` entry of every row must be a PASSED test of its file's control run.
while IFS=$'\t' read -r rid rtf rkill; do
  [ -n "$rkill" ] || continue
  if [ "$rtf" = "static:probe" ]; then names="$SB/names.probe"; else names="$SB/names.$(basename "$rtf")"; fi
  CHECKED=$((CHECKED + 1))
  if python3 - "$names" "$rkill" <<'PYK'
import base64, json, sys
names = open(sys.argv[1], encoding="utf-8").read().split("\n")
sys.exit(0 if all(any(k in n for n in names) for k in json.loads(base64.b64decode(sys.argv[2]).decode("utf-8"))) else 1)
PYK
  then ok "control: $rid: every named detector test exists and is green"; else bad "control: $rid: a named detector test is not among the passed tests of $rtf (renamed or deleted?)"; fi
# The kill list travels base64-encoded: `@tsv` doubles every backslash, so a test name holding a `"` (JSON `\"`) would reach
# json.loads as `\\"` and end the string early. base64 has no character @tsv rewrites.
done < <(jq -r '.[] | select((.kill | length) > 0) | [.id, .test, (.kill | tojson | @base64)] | @tsv' "$MUTANTS")

# Presence of the plan's must-PASS case (harness row b): the control is only meaningful if it is there.
CHECKED=$((CHECKED + 1))
if grep -q 'harness row b' "$APPCOPY/test/approval/gate-flow.test.ts"; then
  ok "harness row (b): the must-PASS non-canonical case (same arguments, different key order) is present in gate-flow.test.ts and the file is green in the control"
else
  bad "harness row (b): the must-PASS non-canonical case is missing from gate-flow.test.ts"
fi

# --- Mutants.
# Range expectations are ordinal intersections with the explicit survivor census above. They are exact,
# not floors: a partial arm must reproduce precisely the must-kill/equivalent/residual membership of the
# rows it dispatched. The unconditional assertion base is captured after every control so the post-loop
# check is unconditional-base + one assertion per dispatched mutant + the two post-loop harness checks.
RANGE_SELECTED_EXPECT=0 RANGE_EQUIV_EXPECT=0 RANGE_RESID_EXPECT=0
RANGE_EQUIV_IDS_EXPECTED=()
RANGE_RESID_IDS_EXPECTED=()
while IFS=$'\t' read -r row_ord row_id; do
  if [ "$ROWS_HI" = 0 ] || { [ "$row_ord" -ge "$ROWS_LO" ] && [ "$row_ord" -le "$ROWS_HI" ]; }; then
    RANGE_SELECTED_EXPECT=$((RANGE_SELECTED_EXPECT + 1))
    if [ "${IS_EQUIVALENT_ROW[$row_id]:-}" = 1 ]; then RANGE_EQUIV_EXPECT=$((RANGE_EQUIV_EXPECT + 1)); RANGE_EQUIV_IDS_EXPECTED+=("$row_id"); fi
    if [ "${IS_RESIDUAL_ROW[$row_id]:-}" = 1 ]; then RANGE_RESID_EXPECT=$((RANGE_RESID_EXPECT + 1)); RANGE_RESID_IDS_EXPECTED+=("$row_id"); fi
  fi
done < <(jq -r 'to_entries[] | [.key + 1, .value.id] | @tsv' "$MUTANTS")
RANGE_MUST_KILL_EXPECT=$((RANGE_SELECTED_EXPECT - RANGE_EQUIV_EXPECT - RANGE_RESID_EXPECT))
if [ "$ROWS_HI" = 0 ]; then EXPECTED_ROWS=$DECLARED_TOTAL; else EXPECTED_ROWS=$((ROWS_HI - ROWS_LO + 1)); fi
if [ "$RANGE_SELECTED_EXPECT" != "$EXPECTED_ROWS" ]; then printf 'HALT: parsed rows bounds expect %s rows but ordinal intersection found %s\n' "$EXPECTED_ROWS" "$RANGE_SELECTED_EXPECT" >&2; exit 2; fi
CHECKS_BEFORE_MUTANTS=$CHECKED
MIN_UNCONDITIONAL_CHECKS=693
if [ "$CHECKS_BEFORE_MUTANTS" -lt "$MIN_UNCONDITIONAL_CHECKS" ]; then
  printf '[FATAL] unconditional assertion base: only %s checks ran before the mutant loop, floor %s: the control base is vacuous\n' "$CHECKS_BEFORE_MUTANTS" "$MIN_UNCONDITIONAL_CHECKS" >&2
  exit 1
fi

KILLED=0 SURVIVED_EQ=0 SURVIVED_RES=0 UNRESOLVED=0 SELECTED=0
SURVIVED_EQ_IDS=()
SURVIVED_RES_IDS=()
for ((i = 0; i < TOTAL; i++)); do
  id="$(jq -r ".[$i].id" "$MUTANTS")"
  in_range "$((i + 1))" || continue
  if [ -n "$ONLY" ] && ! [[ "$id" =~ $ONLY ]]; then continue; fi
  SELECTED=$((SELECTED + 1))
  file="$(jq -r ".[$i].file" "$MUTANTS")"
  tf="$(jq -r ".[$i].test" "$MUTANTS")"
  kills="$(jq -c ".[$i].kill" "$MUTANTS")"
  equiv="$(jq -r ".[$i].equivalent // empty" "$MUTANTS")"
  resid="$(jq -r ".[$i].residual // empty" "$MUTANTS")"
  blast="$(jq -r ".[$i].blast // 0.5" "$MUTANTS")"

  python3 "$APPLY_PY" "$MUTANTS" "$i" "$APPCOPY" > "$SB/apply.log" 2>&1
  arc=$?
  if [ "$arc" != 0 ]; then CHECKED=$((CHECKED + 1)); bad "$id: the edit did not apply (rc=$arc): $(cat "$SB/apply.log")"; cp "$PRISTINE/$file" "$APPCOPY/$file"; continue; fi

  # Landing proof: the edited file differs from the pristine copy, and it is the ONLY file that differs from the tree.
  if cmp -s "$APPCOPY/$file" "$PRISTINE/$file"; then CHECKED=$((CHECKED + 1)); bad "$id: the mutation did NOT land (file identical to pristine)"; continue; fi
  differing="$(diff -rq "$APP/$(dirname "$file")" "$APPCOPY/$(dirname "$file")" 2>/dev/null | grep -c 'differ')"
  if [ "$differing" != 1 ]; then CHECKED=$((CHECKED + 1)); bad "$id: expected exactly one differing file in $(dirname "$file"), found $differing"; cp "$PRISTINE/$file" "$APPCOPY/$file"; continue; fi

  if [ "$tf" = "static:probe" ]; then
    probe_static "$APPCOPY/$file" "$SB/mut.$i.log"
  else
    run_test "$tf" "$SB/mut.$i.log"
  fi
  if [ "$tf" = "static:probe" ]; then cnames="$SB/names.probe"; else cnames="$SB/names.$(basename "$tf")"; fi
  res="$(judge "$SB/mut.$i.log.json" "$RUN_RC" "$kills" "$cnames" "$blast")"
  verdict="$(verdict_of "$res")"; detail="${res#*$'\t'}"
  cp "$PRISTINE/$file" "$APPCOPY/$file"
  if ! cmp -s "$APPCOPY/$file" "$PRISTINE/$file"; then printf 'HALT: restore of %s failed\n' "$file"; exit 2; fi

  CHECKED=$((CHECKED + 1))
  if [ -n "$equiv" ]; then
    if [ "$verdict" = SURVIVED ]; then ok "$id: equivalent, survives as documented ($equiv)"; SURVIVED_EQ=$((SURVIVED_EQ + 1)); SURVIVED_EQ_IDS+=("$id"); else bad "$id: listed equivalent but the verdict is $verdict ($detail)"; fi
    [ "$verdict" = UNRESOLVED ] && UNRESOLVED=$((UNRESOLVED + 1))
    continue
  fi
  if [ -n "$resid" ]; then
    if [ "$verdict" = SURVIVED ]; then ok "$id: RESIDUAL GAP, survives and is reported ($resid)"; SURVIVED_RES=$((SURVIVED_RES + 1)); SURVIVED_RES_IDS+=("$id"); else bad "$id: listed as a residual gap but the verdict is $verdict ($detail): move the row to the must-kill table"; fi
    [ "$verdict" = UNRESOLVED ] && UNRESOLVED=$((UNRESOLVED + 1))
    continue
  fi
  case "$verdict" in
    KILLED)       ok "$id: killed [$detail]"; KILLED=$((KILLED + 1)) ;;
    SURVIVED)     bad "$id: SURVIVED: the tests do not exercise this property (fix the tests, not the guard)" ;;
    MISATTRIBUTED) bad "$id: MISATTRIBUTED: killed, but not by its designed detector ($detail)" ;;
    BROKEN)       bad "$id: BROKEN: the mutant does not parse or collect, so it was killed by the parser, not by its row ($detail)" ;;
    *)            UNRESOLVED=$((UNRESOLVED + 1)); bad "$id: UNRESOLVED: no readable verdict ($detail)" ;;
  esac
done

# --- Harness row (c): a no-op edit reads as "not landed".
NOOP="$SB/noop.json"
jq -n '[{id:"noop",file:"server/approval/gate-flow.ts",edits:[{anchor:"export const APPROVAL_PENDING_DENY",replace:"export const APPROVAL_PENDING_DENY",count:1,nth:null}],test:"x",kill:[],equivalent:null,residual:null}]' > "$NOOP"
python3 "$APPLY_PY" "$NOOP" 0 "$APPCOPY" > /dev/null 2>&1
check "harness row (c): a no-op edit reads as not landed" cmp -s "$APPCOPY/server/approval/gate-flow.ts" "$PRISTINE/server/approval/gate-flow.ts"

# --- The working tree was never edited.
STATUS_AFTER="$(git_status)"
check "the app tree's tracked-file status is unchanged by the battery (no mutated source left behind)" test "$STATUS_BEFORE" = "$STATUS_AFTER"

ELAPSED=$(( $(date +%s) - START ))
[ "$ELAPSED" -le "$WALL_BUDGET_S" ] || printf '[WARN] wall time %ss exceeds the %ss budget (a slow runner is not a defect)\n' "$ELAPSED" "$WALL_BUDGET_S"
rows_gate_floor
ROWS_FLOOR_REACHED=1
if [ "$ROWS_HI" = 0 ]; then RANGE_DESC="full 1-$DECLARED_TOTAL"; else RANGE_DESC="$ROWS_LO-$ROWS_HI"; fi
printf 'rows range=%s expected-rows=%s expected-classes must-kill=%s equivalent=%s[%s] residual=%s[%s] expected-checks=%s unconditional-check-base=%s\n' \
  "$RANGE_DESC" "$EXPECTED_ROWS" "$RANGE_MUST_KILL_EXPECT" "$RANGE_EQUIV_EXPECT" "$(printf '%s,' "${RANGE_EQUIV_IDS_EXPECTED[@]}")" \
  "$RANGE_RESID_EXPECT" "$(printf '%s,' "${RANGE_RESID_IDS_EXPECTED[@]}")" "$((CHECKS_BEFORE_MUTANTS + EXPECTED_ROWS + 2))" "$CHECKS_BEFORE_MUTANTS"
printf '\nmutants selected=%s killed=%s equivalent-survivors=%s residual-gaps=%s unresolved=%s; checks=%s pass=%s fail=%s; %ss\n' "$SELECTED" "$KILLED" "$SURVIVED_EQ" "$SURVIVED_RES" "$UNRESOLVED" "$CHECKED" "$PASS" "$FAIL" "$ELAPSED"

# A --only run is a partial battery: it has its own verdict and never reaches the authoritative floors below.
if [ -n "$ONLY" ]; then
  if [ "$UNRESOLVED" -gt 0 ]; then exit 3; fi
  if [ "$FAIL" -gt 0 ]; then exit 1; fi
  exit 0
fi

# Verdict classes of a full run: exactly the documented survivors (4 equivalent: G1-R4, G1-W6, G1-GD24, G1-ISO7b; 2 residual gaps:
# G1-F5, G1-DB3) and at least MIN_KILLED must-kill rows killed. A deleted or reclassified row moves one of these literals.
# A rows arm uses the exact ordinal intersection instead: the full-run literals stay authoritative only for the unflagged run.
if [ "$_seen_rows_flag" = 1 ]; then
  actual_eq_set="$(printf '%s\n' "${SURVIVED_EQ_IDS[@]}" | sort | tr '\n' ' ')"
  expected_eq_set="$(printf '%s\n' "${RANGE_EQUIV_IDS_EXPECTED[@]}" | sort | tr '\n' ' ')"
  actual_resid_set="$(printf '%s\n' "${SURVIVED_RES_IDS[@]}" | sort | tr '\n' ' ')"
  expected_resid_set="$(printf '%s\n' "${RANGE_RESID_IDS_EXPECTED[@]}" | sort | tr '\n' ' ')"
  if [ "$actual_eq_set" != "$expected_eq_set" ] || [ "$actual_resid_set" != "$expected_resid_set" ]; then
    printf '[FATAL] range survivor membership: rows=%s equivalent actual=[%s] exact=[%s]; residual actual=[%s] exact=[%s]\n' \
      "$RANGE_DESC" "$actual_eq_set" "$expected_eq_set" "$actual_resid_set" "$expected_resid_set" >&2
    exit 1
  fi
  if [ "$SURVIVED_EQ" != "$RANGE_EQUIV_EXPECT" ] || [ "$SURVIVED_RES" != "$RANGE_RESID_EXPECT" ] || [ "$KILLED" != "$RANGE_MUST_KILL_EXPECT" ]; then
    printf '[FATAL] range verdict classes: rows=%s killed=%s (exact %s) equivalent=%s (exact %s) residual=%s (exact %s)\n' \
      "$RANGE_DESC" "$KILLED" "$RANGE_MUST_KILL_EXPECT" "$SURVIVED_EQ" "$RANGE_EQUIV_EXPECT" "$SURVIVED_RES" "$RANGE_RESID_EXPECT" >&2
    exit 1
  fi
else
  EXPECT_EQUIV=4
  EXPECT_RESID=2
  MIN_KILLED=603
  if [ "$SURVIVED_EQ" != "$EXPECT_EQUIV" ] || [ "$SURVIVED_RES" != "$EXPECT_RESID" ] || [ "$KILLED" -lt "$MIN_KILLED" ]; then
    printf '[FATAL] verdict classes: killed=%s (floor %s) equivalent=%s (expected %s) residual=%s (expected %s)\n' "$KILLED" "$MIN_KILLED" "$SURVIVED_EQ" "$EXPECT_EQUIV" "$SURVIVED_RES" "$EXPECT_RESID" >&2
    exit 1
  fi
fi

# Anti-vacuity: the floor is a literal directly above its `if`, and reported by printf + exit, never through ok/bad.
# 1304 = 693 checks before the mutant loop (19 harness + 70 control files + 603 rows with a named detector + harness row b;
# a rows arm prints it as unconditional-check-base=693) + 609 mutants + 2 after the loop
# (tracked-status, harness row c). Rows arms enforce that base as MIN_UNCONDITIONAL_CHECKS and then exact range accounting below.
# Keep MIN_CHECKS directly above a standalone `if` inside the unflagged branch: guard-vacuity-floor slices
# that pair into an executable mutant, while an `elif` or separated threshold is unconstructible.
if [ "$_seen_rows_flag" = 1 ]; then
  EXPECTED_CHECKS=$((CHECKS_BEFORE_MUTANTS + EXPECTED_ROWS + 2))
  if [ "$CHECKED" != "$EXPECTED_CHECKS" ]; then
    printf '[FATAL] range assertion accounting: rows=%s checks=%s exact %s (unconditional base %s + expected rows %s + post-loop 2): the battery is vacuous or overcounted\n' \
      "$RANGE_DESC" "$CHECKED" "$EXPECTED_CHECKS" "$CHECKS_BEFORE_MUTANTS" "$EXPECTED_ROWS" >&2
    exit 1
  fi
else
  MIN_CHECKS=1304
  if [ "$CHECKED" -lt "$MIN_CHECKS" ]; then
    printf '[FATAL] assertion floor: only %s assertions ran, floor %s: the battery is vacuous\n' "$CHECKED" "$MIN_CHECKS" >&2
    exit 1
  fi
fi
if [ $((PASS + FAIL)) -lt "$CHECKED" ]; then printf 'HALT: pass+fail (%s) is below the checks counted (%s)\n' "$((PASS + FAIL))" "$CHECKED"; exit 1; fi
if [ "$UNRESOLVED" -gt 0 ]; then exit 3; fi
if [ "$FAIL" -gt 0 ]; then exit 1; fi
exit 0
