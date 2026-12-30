# shellcheck shell=bash
set -euo pipefail
# Shared last fragment of every ci-deploy suite. The entrypoint sets CI_DEPLOY_EXPECTED_ROWS; this file turns a FAIL row,
# a lost row or an orphan fragment into a red exit. The EXIT trap of fragment 01 rejects a suite that never got here.
: "${CI_DEPLOY_EXPECTED_ROWS:?the entrypoint must state how many counted rows its fragments print}"

# A fragment that no entrypoint sources would drop its rows with every suite still green.
_cid_orphans=""
for _cid_f in "$SCRIPT_DIR"/ci-deploy-test-[0-9][0-9]-*.sh; do
  grep -qxF "source \"\$SCRIPT_DIR/${_cid_f##*/}\"" "$SCRIPT_DIR"/ci-deploy*.test.sh || _cid_orphans+=" ${_cid_f##*/}"
done
[[ -z "$_cid_orphans" ]] || { printf 'FAIL: no ci-deploy*.test.sh sources:%s\n' "$_cid_orphans"; exit 1; }

# #6665: surface a sleep-cap fire BY NAME. Any test whose run_deploy hot-spun under the no-op
# `sleep` aborted with a bare nonzero rc, which reads as an ordinary assertion failure naming the
# wrong cause (the mock's stderr is discarded at 18 call sites, and $MOCK_DIR is removed by
# run_deploy's EXIT trap). This is the one channel that survives, so report it adjacent to the
# results line where it cannot be mistaken for an assertion message.
if [[ -s "$MOCK_SLEEP_CAP_MARKER" ]]; then
  TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
  echo ""
  echo "  FAIL: sleep-mock invocation cap fired — a wall-clock-gated loop hot-spun under the no-op sleep."
  echo "        This is the named cause; the failing assertion above will name a different one."
  sort -u "$MOCK_SLEEP_CAP_MARKER" | sed 's/^/          /'
fi
rm -f "$MOCK_SLEEP_CAP_MARKER"

echo ""
echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="

# Assertion-count floor (#8077 review): a suite that silently narrows (a block skipped, a loop that
# iterates zero times, a helper that returns before counting) still ends "N/N passed". Pinned to the
# exact count at the time of writing; raise it when rows are added. Deliberately a bare printf +
# exit 1 — NOT a counted assertion through a helper that could itself be the thing that broke.
# #8036 1c: raised 330 -> 336 in the SAME edit that settled this suite's row count. A floor
# left below the count it measures is pure slack, and slack in a floor is exactly how many
# rows can be deleted before the one guard that detects truncation notices. The net is +6
# over a churn of ~38 rows: 15 T-1c-* added, several GHCR-only rows deleted (§1A, #6400
# AC1/AC2/AC4/AC14/AC13, #6497 T-5B-17 x2 / T-5B-18) and the rest re-pointed one-for-one.
# #8714 5.3b-iii: raised to 342 with T-8714-1/-2 (COSIGN_IMAGE off ghcr.io + the gcr.io pull classifier).
# #6428: raised to 359 with the 17 pre-swap freshness rows (F1-F13).
# #9169: raised to 364 (measured) with the 4 GHCR_DENY rows.
# #8609: raised 359 -> 402 with the first 42 Guard 7 rows (main already ran 360: floor slack 1).
# #8609 review round (CTO ruling b-e + six P1s + test-design F1-F14): Guard 7 re-cut to 121 rows
# (per-class hijack refusals, the main-pinned identity, the boot verified-digest record, the cache
# arm, atomic merge, retry, the boot ok/ok_no_token/ok_fallback split, the row machinery self-test).
# Measured: 481 ran. Merged with #9169's 4 GHCR_DENY rows: 485 ran. The floor is that count.
# #6129: raised 485 -> 490 with the ENFORCE-default rows (4 #6129 verify rows + the T-1a-4 enforce arm).
# #8016: raised 490 -> 500 with the 10 PDEATHSIG rows (Guard 2: 2 recorded-argv rows; Guard 1: the
# real-tree scan, 4 must-flag fixtures, 3 must-pass inputs). Measured: 500 ran.
# #9795: raised 500 -> 502 with T-9795-1/-2 (the fan-out HMAC header on curl's stdin, not argv).
# #9799: raised 502 -> 508 with T-9799-1..6 (the fan-out HMAC key off argv: 33-comparison byte-identity
# matrix, no secret on any argv, log or stdin config, key in the python3 environment only, seven
# fail-closed arms, source census, and the errexit arm that pins the `|| sig=""` guard).
# #9871: raised 522 -> 568 with the 46 canary DIAG-bundle rows (D8; D1a-i; D2 x2 + D2c; D3a-h incl. D3c2 and D3c3; D4a-g incl. the
# D4f control; D5a-f; D6a-e; D9a-d).
# #2640: raised 508 -> 522 with the 13 CWI rows (9 pre-panel + 9b/10/11a/11b/12
# review-round additions: foreign-ledger stamp, vacuous-green, reason channel,
# timeout source pin). (Guard 1: recorded-argv + ordering +
#   green/no-page + FAIL/infra/timeout classification + soak accumulate-hold-reset
#   + ledger-alias skip).
# #9860 (2026-10-10): raised 568 -> 595 (measured on the live tree) with the 27 kernel-denial rows: D10a (placement, shape,
# recorder), D10b (a realistic AppArmor mount denial, closed key set), D10c x12 (ladder states: readable, journal hint,
# silent-empty, both hint-only, empty + refused, both absent, unrelated denial, banner, non-procfs mount, seccomp 1326,
# ALLOWED not a hit, 9999 cap), D10d/d2 (both rungs hang), D10e/e2/e3/e4 (4 MB streams, newest kept), D10f + control
# (credential scrub), D10g control + census + D10g2, D10h (200-char tail boundary) and D11 (sdk_noproc argv).
# #9860 review (2026-10-11): raised 595 -> 600 with the five review-round rows: D10c x4 (printk echo is not an audit record, an
# unanchored audit-looking prefix, a non-zero rc with lines reads error, a path-shaped fstype is dropped) and D10g3 (the field-key
# allowlist spelled identically in code and runbook).
# #9860 fix round (2026-10-11): raised 600 -> 608 (measured 608/608 on the live tree) with eight rows: D10c x7 (rc 1 with no hint and
# no lines reads error, a non-zero exit after an anchored denial still reports it, an unbalanced fstype quote, an ALLOWED record
# containing `type=1326 audit(`, and three multi-denial newest-first selections) and D10h2 (the 130-character field cut).
# #9860 main sync (2026-10-11): raised 608 -> 609 (measured 609/609 live) for the one CWI-1 row merged from main (vitest --no-color pin).
# #10045 (2026-10-11): raised 609 -> 618 (measured on the live tree) with the nine kdeny-grant rows: D10k1 (privileged arm
# answers first, zero unprivileged reads), D10k2 (silent-empty under the grant reads j=empty), D10k3/rs+gnu (grant-absent
# fallback under BOTH recorded denial bodies), D10k4/rs+gnu (denied + readable unprivileged still reaches j=ok), D10k5
# (accepted-but-failed reads j=error, no re-run), D10k6 (accepted-run sudo: warning stripped, empty stays empty),
# D10k7 (warning + silent failure is no masquerading denial).
# #9294 PR-1: raised 618 -> 622 (619 measured on main, which carried one slack row, plus 3 new rows) with T-9294-1..3 (fan-out
# under an `or` trigger-rule: first-HMAC-secret signing over four shapes, six fail-closed shapes, and the source census).
# #10453: raised 622 -> 659 (measured 659/659 on the live tree) with the 35 SDK Bash smoke rows: SBS-1a-e (pinned envelope, ledger record,
# ordering, canary-only targeting, no -u/-e), SBS-2a-d (failed verdict: no rollback, page row shape, Sentry event, DIAG after the page),
# SBS-3 (rc 124), SBS-4 x6 (rc 125/126/127, probe crash, no result line, unknown verdict), SBS-5a-c (old image, canary absent, HOME
# unresolved), SBS-6a-c (replay_only and coverage-less holds, resume), SBS-7a-c (stale warning at 3), SBS-8a-c (ledger write failure,
# page survives it, single atomic write), SBS-9 (scrubbing), SBS-10 (fresh nonce), SBS-11 (alias skip), SBS-12a-d (static pins).
# #10453 review round (F4, 2026-10-19): raised 659 -> 667 (the SBS block measured 43 rows, +8) with SBS-1c2 (the smoke's exec follows the GitHub App
# key gate's exec), SBS-3a/3b/3c/3d (rc 124 with and without SDK_BASH_DISPATCHED, a stray result line is not the marker, the marker does not disturb
# the result parse; SBS-3 became 3a), SBS-5d (no weak nonce), SBS-5e (a rejected key skips the smoke), SBS-12e (source ordering) and SBS-12f (probe/host
# marker parity).
# #10546 review round (A9-A11): raised 667 -> 678 (measured 678/678 on the live tree): +12 SBS rows - SBS-3e/3f/3g (any non-zero rc after the dispatch
# marker is a Bash failure; the same rc without it stays infra; a pass-shaped line never rescues it), SBS-5f/5g/5h (the ONE capped pre-exec: rc 66 is a bare
# probe_absent, a cap in the pre-exec is infra, the cause is scrubbed BEFORE the 120-char cut), SBS-8d/8e (a failed ledger write raises the stale warning once),
# SBS-8f/precondition + 8f/8g (a failed verdict whose write failed removes the stale record; an infra verdict leaves it), SBS-8h (one stamp, parity with
# cat-deploy-state.sh) - and -1 for the D6g comment-pin tombstone (a row that pinned the text of a comment, not behaviour).
# #10546 fix round C (2026-10-19): raised 678 -> 692 (measured 692/692 on the live tree) with 14 rows: SBS-3e2/3e3/3e4 (rc 143 killed mapping, a stray
# xSDK_BASH_DISPATCHEDx substring is not the marker, another non-zero rc after the marker stays a failure; SBS-3e now pins probe_killed_rc_137), SBS-5i x5
# (the pre-exec rc matrix: 125/126/127/1 are preflight_rc_N, 66 is the one probe_absent), SBS-5j (a hanging pre-exec is killed by its own 1 s scaled cap),
# SBS-8d2 (the ledger-write stale wording), SBS-8f2 (the failed-verdict + failed-write stale row), SBS-8f3/8f4 (the guarded removal keeps a foreign-stamped
# record and one not older than the run) and SBS-12a2 (the pre-exec cap pinned in comment-stripped source).
# Merged with main (#10136/#10501 and siblings): main's own rows took the bound 622 -> 649 (+27), so the combined bound is 692 + 27 = 719, confirmed against the measured total.
# #10934 (the selfgate phase fields): raised 719 -> 732, the measured total of the green run (732/732) after the https self-gate route moved onto the shared curl profile table and two end-to-end rows (raw_short3 passes the gate, req_reset fails it with the phase event) were added.
# review round 1 (#10934, CTO R2): raised 732 -> 733 (+1 PASS row, 7.s3: write_state's inngest_link_selfgate_phase closed enum); the incident-signature and the short-line rows
# gained assertions (the key reads request / is ABSENT) without becoming rows. Measured from the green run (733/733).
# review round 2 (#10934): raised 733 -> 735 (+2 PASS rows: 7.s4 the helper's token set equals write_state's enum set, 7.s5 write_state writes every token as itself,
# an out-of-enum value as invalid and an empty value as ABSENT; each carries its own mutants inside the row). Measured from the green run (735/735).
# #12167 PR-E: raised 739 (measured on main; the 735 above predates later rows) -> 751 (PE-12, the nonlocal-bind gate, is the 12th row) with PE-1..PE-11 (relay publish argv x2, the anchored resolver table + its unanchored-grep mutant, canary-gone-before-prod
# order, the peer-probe flow / closed grammar / skips / best-effort, the node probe against local TLS fixtures, and the static pins).
# #12910 (SOLEUR_HOST_KEY): raised 751 -> 777 with HK-0..HK-25 (26 rows: the hostname inverse table, retry-on-failure-only, T3 stickiness unit + end to end
# with its control, the prod/canary injection pins and once-only resolution).
# #12910 review round: raised 777 -> 805, measured (805/805). This branch added 20 of those rows: HK-26..30 — the reason-token
# map, the stray env-file key and app-rejected key that must not pin (T3a), inspect_failed, the strict-stub refusal log — plus
# HKV-0..14 over the shared host-key verification table; the other 8 arrived with main.
# #12910 review round 2: raised 805 -> 832 (+27, measured): HK-24b (the key_lost cause), HK-31..34 (stdout-only parse, case-free
# not-found, null Env, abort-token map), NX-1..9 and HK-35..38 (the CTO Q1 key_unverifiable check: unit, placement, end to end
# with its control), HK-39 (the metadata curl flags), and HKV-15..22 (eight boundary/parity rows in the shared table).
# Verify pass: 832 -> 833, HKV-23 (a trailing-comma roster pins the `try` around fromjson).
# #9294 PR-B fix round: lowered 833 -> 829 (-4, measured 829/829 on the green run). The overlay's bulk-download -> single-name-get
# narrowing retired rows 7.2 / 7.2c / 7.2e and the 7.p5/apptwo control: the untrusted multi-line body they mutated no longer exists
# (`secrets get` of one name cannot answer two key lines, production builds the env line itself, and the python newline encoding makes
# a `_RETIRED` sibling or a crafted injection line unrepresentable). The derivation is in the Guard-7 row block where they were declared.
# #13335 (#12857/#13227 plugin-mount gate): 829 -> 834 (+5), PM-1, PM-2 x3 (rc 11/12/13) and PM-3 (the captured check script run
# against fixtures), measured 834/834.
# #13311 / ADR-337 CTO T2 (blocking KB semantic canary probe): 836 (measured on main; 2 rows arrived since 834) -> 853 (+17),
# KB-1, KB-2 x3 (rc=1 failjson, rc=2, rc=1 empty), KB-3 x2 (probe_absent pre_rc 1/124), KB-4 x6 (#4941 exit codes
# 124/125/126/127/137/143), KB-5 (runtime order), KB-6 (upstream short-circuit), KB-7 (Node 22 ExperimentalWarning tolerance),
# KB-8 (static source & isolation pins), KB-9 (anchored mutation self-checks).
# #14081 PR 2a (peer fan-out TLS cutover): 853 (main's floor) -> 869 (this PR's measured total, receipt in mutation-evidence-ws-a.md), T-14081-a..h in test-06 (CA absent, symlink,
# directory, mode 000, self-only no-op, rc table, 403/502+rc56/202+rc28, dial-site census), measured 869 total.
# #14081 PR 2a review fix round: 869 -> 870 (+1), T-14081-i (CA variable unset → the installer's default path, read off
# soleur-host-bootstrap.sh). T-9795-1 now pins the whole argv and T-14081-h became the multi-file dial-site census, both
# in place (+0). 870 is computed from the added row, not yet measured (the full run timed out under host load; the fan-out
# slice of test-06 ran 13/13 in isolation).
# #9250 (shim evidence): 870 -> 873 (+3), SBS-2e precondition, SBS-2e and SBS-2f (a shim_bypassed verdict pages and does not block),
# measured 873/873.
# #9250 (soak restart): 873 -> 874 (+1), SBS-6d (a pass under the old ledger stamp does not count), measured 874/874.
# #14551 (gate for a bypassed shim, shipped disarmed): 874 -> 892 (+18), SBS-13a, SBS-13b and SBS-13c for seven verdict classes each,
# SBS-13d, SBS-13e and SBS-13f.
# A root run skips exactly the T-14081-d mode-000 row (CI_DEPLOY_ROOT_SKIPS, set in test-06), so the floor drops by
# the rows it SKIPPED, never more.
# #13062 (split into sixteen suites): 892 rows, now 895, because row 7.13 runs once in each of the four Guard 7 suites over its own rows.
# The one floor became an exact count per suite, CI_DEPLOY_EXPECTED_ROWS in each ci-deploy*.test.sh entrypoint. Exact, because
# a floor hides a row that was added without raising it, and that slack later hides a row that was lost.
(( CI_DEPLOY_ROOT_SKIPS <= 1 )) || { printf 'FAIL: CI_DEPLOY_ROOT_SKIPS=%s exceeds the one root-skippable row\n' "$CI_DEPLOY_ROOT_SKIPS"; exit 1; }
_cid_want=$((CI_DEPLOY_EXPECTED_ROWS - CI_DEPLOY_ROOT_SKIPS))
if [[ "$TOTAL" -ne "$_cid_want" || $((PASS + FAIL)) -ne "$TOTAL" ]]; then
  printf 'FAIL: row count: TOTAL=%s (PASS+FAIL=%s), expected exactly %s. A row was lost, added or miscounted; update CI_DEPLOY_EXPECTED_ROWS in the entrypoint only for a row you added or removed.\n' \
    "$TOTAL" "$((PASS + FAIL))" "$_cid_want"
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
CI_DEPLOY_FOOTER_TOTAL=$TOTAL # read by the EXIT trap of fragment 01
exit 1 # TEMPORARY (#13062): makes CI upload the complete logs once; removed in the next commit
