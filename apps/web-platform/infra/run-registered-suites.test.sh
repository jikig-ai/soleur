#!/usr/bin/env bash
# Test: apps/web-platform/infra/run-registered-suites.sh
#
# Pins the runner's OWN logic — glob derivation, the privileged bucket, the
# shard partition, the fail-closed zero-guard, and the untracked-suite scan —
# via `--list`/`--enumerate` and fixture runs, so none of it requires the
# ~25-minute full run. The runner exists because a green test-all was mistaken
# for infra coverage (#6730); a runner whose own correctness were merely
# asserted would reproduce that defect one level up.
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT" || exit 1

# SUT seam. Exists ONLY so the mutation matrix (T7) can point these assertions at a MUTATED
# COPY of the CURRENT runner. It is deliberately NOT for pointing at a pre-change copy: the old
# runner lacks the INFRA_DIR seam, so it derives ZERO and exits 2 — which satisfies every
# "no dump appeared" assertion trivially, red for the wrong reason.
#
# Fail-closed: a typo in SUT must not silently fall back to testing the real runner and
# reporting a green mutation matrix.
SUT="${SUT:-apps/web-platform/infra/run-registered-suites.sh}"
[[ -x "$SUT" ]] || { echo "[FAIL] SUT=$SUT is not executable" >&2; exit 2; }

# Read the cap OUT of the runner rather than hardcoding a bound. AC2 asks for exactly this
# ("put the number in the runner and assert against it"); a hand-picked ceiling silently
# decouples from DUMP_CAP, so raising the cap would leave the assertion passing for a reason
# no reader could reconstruct. +6 is the banner/label/blank-line slop around one suite's excerpt.
DUMP_CAP_SUT=$(sed -n 's/^DUMP_CAP=\([0-9][0-9]*\)$/\1/p' "$SUT")
[[ "$DUMP_CAP_SUT" =~ ^[0-9]+$ ]] || { echo "[FAIL] could not read DUMP_CAP from $SUT" >&2; exit 2; }
DUMP_CEIL=$(( DUMP_CAP_SUT + 6 ))
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "[ok] $1"; }
no() { fail=$((fail + 1)); echo "[FAIL] $1" >&2; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Snapshot the live infra directory listing. T5c asserts it is byte-identical at the end:
# this suite runs CONCURRENTLY with every sibling suite, so anything it creates or deletes, it
# does while they are reading it (#7376).
INFRA_LS_BEFORE="$(ls -A apps/web-platform/infra/ | sort)"

# ── T1: the script exists and is executable ───────────────────────────────────
if [[ -x "$SUT" ]]; then ok "T1: $SUT exists and is executable"
else no "T1: $SUT missing or not executable"; fi

# ── T2: --list derives the real registered set and runs NOTHING ───────────────
# Bound the runtime: if --list ever started executing suites this would blow the
# timeout rather than quietly taking 25 minutes.
OUT="$(timeout 60 bash "$SUT" --list 2>&1)"; rc=$?
if (( rc == 0 )); then ok "T2a: --list exits 0"
else no "T2a: --list exited $rc (60s timeout = it executed suites instead of listing)"; fi

# Count ONLY the derived section — the privileged block and orphan report below
# it also print two-space-indented lines, so a whole-output grep double-counts.
# `\S+` in the tail accepts subdirectory suites — glob derivation crosses `/`,
# which is the entire point of the #7076 fix.
DERIVED=$(printf '%s\n' "$OUT" \
  | awk '/^Derived [0-9]+ registered infra suite/{f=1;next} /^$/{f=0} f' \
  | grep -cE '^  apps/web-platform/infra/\S+\.test\.sh$')
# Independent oracle: `find` on disk, NOT the SUT's own `git ls-tree`. The two
# disagree exactly where it matters — an untracked `.test.sh` is on disk but not
# derived (it never reaches a CI checkout), and a stale tracked-but-deleted path
# is derived but not on disk. Either reds here AND prints in the NOTE report.
EXPECTED=$(find apps/web-platform/infra -type f -name '*.test.sh' | LC_ALL=C sort -u | wc -l)
# The header's own count must agree with the lines it introduces — otherwise a
# future edit could print a plausible header over a truncated list.
HEADER_N=$(printf '%s\n' "$OUT" | sed -nE 's/^Derived ([0-9]+) registered infra suite.*/\1/p')
# Equality against the on-disk set, not a hardcoded count: presence IS
# registration now, so the test asserts the identity rather than a number that
# would need editing every time a suite is added.
if (( DERIVED > 0 )) && (( DERIVED == EXPECTED )); then
  ok "T2b: --list derives exactly the on-disk registered set ($DERIVED)"
else
  no "T2b: --list derived $DERIVED, disk holds $EXPECTED (untracked files red this too)"
fi

if [[ "$HEADER_N" == "$DERIVED" ]]; then
  ok "T2d: the header count matches the list it introduces ($HEADER_N)"
else
  no "T2d: header says $HEADER_N but $DERIVED suites are listed"
fi

# ── T2e: the privileged bucket is exactly the known set ─────────────────────
# Skipped in mutation children: this asserts which suites the WORKFLOW invokes
# under sudo, a property of the repo that no mutation of the runner can change.
#
# Under glob derivation the #7076 underived-set ratchet is GONE — subdir suites
# derive like any other. What remains worth pinning is the PRIVILEGED bucket:
# it must contain exactly the three root-requiring loopback suites plus the root-requiring
# docker /proc-mask suite (#10043: apparmor_parser + sysctl + docker daemon), no more
# (a new entry waives execution, which is a coverage decision that must be made
# in the open) and no fewer (a deleted entry would `bash` a sudo suite on every
# local run and red it).
if [[ -z "${SOLEUR_MUTATION_CHILD:-}" ]]; then
EXPECTED_PRIVILEGED=(
  apps/web-platform/infra/git-data-plaintext-snapshot-loopback.test.sh
  apps/web-platform/infra/inngest-redis-luks-loopback.test.sh
  apps/web-platform/infra/sandbox-masked-proc-docker.test.sh
  apps/web-platform/infra/workspaces-luks-loopback.test.sh
)
_priv=$(mktemp); _epriv=$(mktemp)
printf '%s\n' "$OUT" \
  | sed -n 's/^  SKIP privileged: \(apps\/web-platform\/infra\/\S*\.test\.sh\) — .*/\1/p' \
  | LC_ALL=C sort -u > "$_priv"
printf '%s\n' "${EXPECTED_PRIVILEGED[@]}" | LC_ALL=C sort -u > "$_epriv"
if cmp -s "$_priv" "$_epriv"; then
  ok "T2e: the privileged SKIP set is exactly the 3 known loopback suites plus the docker /proc-mask suite (#7076, #10043)"
else
  no "T2e: the privileged set CHANGED — a new exclusion is a coverage decision, not a refactor:"$'\n'"$(diff "$_epriv" "$_priv" | head -8)"
fi
rm -f "$_priv" "$_epriv"
# T2f: the DEDICATED bucket is exactly the known set, for the same reason. A dedicated entry
# takes a suite off every k/N leg, out of --enumerate and the shard/durations ledgers; one more
# "runs in the bastion-boot-rehearsal job" entry with one `run: bash` line satisfies the
# registration gate, so this is the row that makes the move a visible coverage decision.
EXPECTED_DEDICATED=(
  apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh
)
_ded=$(mktemp); _eded=$(mktemp)
printf '%s\n' "$OUT" \
  | sed -n 's/^  SKIP dedicated: \(apps\/web-platform\/infra\/\S*\.test\.sh\) — .*/\1/p' \
  | LC_ALL=C sort -u > "$_ded"
printf '%s\n' "${EXPECTED_DEDICATED[@]}" | LC_ALL=C sort -u > "$_eded"
if cmp -s "$_ded" "$_eded"; then
  ok "T2f: the dedicated SKIP set is exactly the bastion first-boot rehearsal (#12941)"
else
  no "T2f: the dedicated set CHANGED — a new exclusion is a coverage decision, not a refactor:"$'\n'"$(diff "$_eded" "$_ded" | head -8)"
fi
rm -f "$_ded" "$_eded"
fi

if printf '%s\n' "$OUT" | grep -cE '^(PASS|RED) ' >/dev/null; then
  no "T2c: --list executed suites (found PASS/RED lines)"
else
  ok "T2c: --list executed nothing"
fi

# ── T3: zero-derivation is FATAL, not a silent green ──────────────────────────
# The defect this guards: a glob that matches nothing (renamed directory, a
# broken pathspec) derives zero suites, and an unguarded runner prints
# "0 passed, 0 failed" and exits 0 — a false green that looks exactly like
# success.
mkdir -p "$TMP/empty-dir"
OUT_ZERO="$(SOLEUR_INFRA_DIR="$TMP/empty-dir" bash "$SUT" --list 2>&1)"; rc_zero=$?
if (( rc_zero == 2 )); then ok "T3a: zero-derivation exits 2"
else no "T3a: zero-derivation exited $rc_zero, expected 2"; fi

if printf '%s\n' "$OUT_ZERO" | grep -c 'derived ZERO suites' >/dev/null; then
  ok "T3b: zero-derivation names the cause"
else
  no "T3b: zero-derivation did not explain itself: $OUT_ZERO"
fi

if printf '%s\n' "$OUT_ZERO" | grep -cE '0 (passed|failed)' >/dev/null; then
  no "T3c: zero-derivation printed a pass/fail summary (reads as success)"
else
  ok "T3c: zero-derivation prints no pass/fail summary"
fi

# ── T4: a missing suite directory is FATAL, not an empty run ──────────────────
rc_missing=0
SOLEUR_INFRA_DIR="$TMP/does-not-exist" bash "$SUT" --list >/dev/null 2>&1 || rc_missing=$?
if (( rc_missing == 2 )); then ok "T4: missing suite directory exits 2"
else no "T4: missing suite directory exited $rc_missing, expected 2"; fi

# ── T5: the orphan scan reports suites HEAD does not hold ─────────────────────
# Asserted against an INJECTED candidate list rather than a file created in the live
# `apps/web-platform/infra/` directory (#7376).
#
# WHY THE INJECTION SEAM EXISTS. This suite is itself registered
# (infra-validation.yml), so it runs CONCURRENTLY with every sibling suite. The previous
# form created `zzz-run-registered-suites-fixture.test.sh` in the live infra dir,
# `git add -N`d it and deleted it — while `credential-persist-home-guard.test.sh`
# was copying that same directory and `diff -rq`ing the copy against the STILL-LIVE
# source. A file appearing or vanishing inside that window yields `Only in …` → RED,
# in a suite that has nothing to do with this one. That is one of the two defects
# #7376 is about, and a test that recreates the bug it guards is worse than no test.
#
# The seam injects only the CANDIDATE LIST. The check that T5 actually asserts — is the
# candidate in HEAD's listing? — still runs for real, against a path HEAD does not hold.
ORPHAN_FIXTURE="apps/web-platform/infra/zzz-orphan-fixture-not-on-disk.test.sh"
printf '%s\n' "$ORPHAN_FIXTURE" > "$TMP/orphan-candidates.txt"
OUT_ORPH="$(INFRA_ORPHAN_LIST="$TMP/orphan-candidates.txt" timeout 60 bash "$SUT" --list 2>&1)"

if printf '%s\n' "$OUT_ORPH" | grep -cF "zzz-orphan-fixture-not-on-disk.test.sh" >/dev/null; then
  ok "T5a: orphan scan reports a suite HEAD does not hold"
else
  no "T5a: orphan scan missed a suite HEAD does not hold"
fi

if printf '%s\n' "$OUT_ORPH" | grep -c 'NOT committed' >/dev/null; then
  ok "T5b: untracked-suite scan explains what the list means"
else
  no "T5b: untracked-suite scan printed no explanation"
fi

# T5d-T5g: the scan reports exactly what HEAD does not hold, without a git process per candidate.
# Parent only: a mutation child would pay for them and no matrix row targets them.
if [[ -z "${SOLEUR_MUTATION_CHILD:-}" ]]; then
# Stand-ins, first on PATH where a row asks for them: `git` counts its calls or fails one
# subcommand, `find` prints a given list, so no file appears in the live directory (#7376).
mkdir -p "$TMP/t5bin"
cat > "$TMP/t5bin/git" <<'EOF'
#!/usr/bin/env bash
[[ -z "${T5_GIT_LOG:-}" ]] || echo call >> "$T5_GIT_LOG"
[[ "${T5_GIT_FAIL:-}" != "${1:-}" ]] || exit 128
exec "$T5_REAL_GIT" "$@"
EOF
cat > "$TMP/t5bin/find" <<'EOF'
#!/usr/bin/env bash
exec cat "$T5_FIND_LIST"
EOF
chmod +x "$TMP/t5bin/git" "$TMP/t5bin/find"
T5_REAL_GIT="$(command -v git)"; export T5_REAL_GIT

# T5d: the real scan (no injected list) never reports a committed suite, whether its path is
# relative, absolute or starts with ./, nor a privileged or dedicated one, which this runner does
# not execute. An uncommitted suite that exists on disk is reported even if it shares a basename.
T5_KNOWN="apps/web-platform/infra/run-registered-suites.test.sh"
T5_TWIN="$TMP/${T5_KNOWN##*/}"; cp "$SUT" "$T5_TWIN"
printf '%s\n' "$T5_KNOWN" "$ROOT/$T5_KNOWN" "./$T5_KNOWN" "$T5_TWIN" \
  apps/web-platform/infra/{workspaces-luks-loopback,bastion-runcmd-rehearsal}.test.sh > "$TMP/orphan-mixed.txt"
T5_OUT="$(T5_FIND_LIST="$TMP/orphan-mixed.txt" PATH="$TMP/t5bin:$PATH" timeout 60 bash "$SUT" --list 2>&1)"
T5_OUT="${T5_OUT#*Execute set:}"
if [[ "$T5_OUT" == *"NOTE: 1 suite(s) on disk"*"$T5_TWIN"* ]]; then
  ok "T5d: only the suite HEAD does not hold is reported (relative, absolute and ./ paths)"
else
  no "T5d: the scan did not report exactly the one untracked suite"$'\n'"$T5_OUT"
fi

# T5e: 1+1 and 20+20 candidates (tracked + untracked) start the same number of git processes,
# and each run counts and names every untracked one.
mapfile -t T5_TRACKED < <(git ls-tree -r --name-only HEAD -- apps/web-platform/infra | grep '\.test\.sh$')
T5_BAD=""
for n in 1 20; do
  { printf '%s\n' "${T5_TRACKED[@]:0:n}"; seq -f 'apps/web-platform/infra/zzz-%g.test.sh' "$n"; } > "$TMP/orphan-$n.txt"
  : > "$TMP/calls-$n"
  rc5=0
  T5_OUT="$(T5_GIT_LOG="$TMP/calls-$n" PATH="$TMP/t5bin:$PATH" INFRA_ORPHAN_LIST="$TMP/orphan-$n.txt" \
    timeout 60 bash "$SUT" --list 2>&1)" || rc5=$?
  T5_NAMED="$(grep -c '^  apps/web-platform/infra/zzz-' <<<"$T5_OUT" || true)"
  if (( rc5 != 0 || T5_NAMED != n )) || [[ "$T5_OUT" != *"NOTE: $n suite(s) on disk"* ]]; then
    T5_BAD+=" [$n untracked: exit $rc5, $T5_NAMED named]"
  fi
done
T5_C1=$(wc -l < "$TMP/calls-1"); T5_C20=$(wc -l < "$TMP/calls-20")
if (( T5_C1 > 0 && T5_C1 == T5_C20 )) && [[ -z "$T5_BAD" ]]; then
  ok "T5e: the scan starts no git process per candidate ($T5_C1 calls for 2 and for 40 candidates)"
else
  no "T5e: $T5_C1 git calls for 2 candidates, $T5_C20 for 40 (must be equal); wrong reports:${T5_BAD:- none}"
fi

# T5f: a failing listing stops the run. It must not read as "every suite is untracked" or "none is".
rc5=0
T5_OUT="$(T5_GIT_FAIL=ls-tree PATH="$TMP/t5bin:$PATH" timeout 60 bash "$SUT" --list 2>&1)" || rc5=$?
if (( rc5 == 2 )) && [[ "$T5_OUT" == *"derived ZERO suites"* ]]; then
  ok "T5f: a failing git ls-tree exits 2, not a clean report"
else
  no "T5f: a failing git ls-tree exited $rc5, expected 2 with the ZERO-suites message"
fi

# T5g: staged is not committed. The fixture is staged in a private copy of the index.
cp "$(git rev-parse --git-path index)" "$TMP/t5-index"
GIT_INDEX_FILE="$TMP/t5-index" git update-index --add --cacheinfo "100644,$(git rev-parse "HEAD:$T5_KNOWN"),$ORPHAN_FIXTURE"
T5_STAGED="$(GIT_INDEX_FILE="$TMP/t5-index" git ls-files -- "$ORPHAN_FIXTURE")"
T5_OUT="$(GIT_INDEX_FILE="$TMP/t5-index" INFRA_ORPHAN_LIST="$TMP/orphan-candidates.txt" timeout 60 bash "$SUT" --list 2>&1)"
if [[ "$T5_STAGED" == "$ORPHAN_FIXTURE" && "$T5_OUT" == *"NOTE: 1 suite(s) on disk"* ]]; then
  ok "T5g: a staged but uncommitted suite is still reported"
else
  no "T5g: a staged suite was not reported (staged: '${T5_STAGED}')"
fi
fi

# T5c — the live-tree invariant itself, asserted rather than assumed. Snapshot the infra
# directory listing across the whole suite and require it unchanged. This is the assertion
# that keeps a future contributor from reintroducing the collision by "just" touching the
# live tree again.
INFRA_LS_AFTER="$(ls -A apps/web-platform/infra/ | sort)"
if [[ "$INFRA_LS_AFTER" == "$INFRA_LS_BEFORE" ]]; then
  ok "T5c: this suite created/removed no file under apps/web-platform/infra/"
else
  no "T5c: the live infra dir changed during this suite — the #7376 collision is back"$'\n'"$(diff <(printf '%s\n' "$INFRA_LS_BEFORE") <(printf '%s\n' "$INFRA_LS_AFTER") | head -5)"
fi

# ─────────────────────────────────────────────────────────────────────────────
# T6 — the instrument (#7376). A RED suite's own output must reach the operator.
#
# Every assertion below runs against ONE fixture that combines all three traps
# the plan identified, because split across fixtures the conjunction does not
# hold: the RED suite fails EARLY, writes its marker to STDERR at column 0, and
# then emits 120 further PASSING lines. A blind `tail` shows only the passes.
# ─────────────────────────────────────────────────────────────────────────────
FIXDIR="$TMP/fix6"; mkdir -p "$FIXDIR"

# The RED suite: marker on stderr, at column 0, EARLY — then 120 passing lines.
cat > "$FIXDIR/aaa-red.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
# The marker is BRACKETED, not first. With it on line 1, `head -n 5` and marker-anchored
# selection are indistinguishable — measured: a head-selection mutant survived the whole suite.
# The runner's own motivating case is a failure at arm 5 of 43, i.e. far from BOTH ends.
for i in $(seq 1 60); do echo "ok   - leading pass $i"; done
# `[FAIL]` shape deliberately: it is what 10 of the 93 real suites print at column 0, and it is
# the shape the monitor's `^RED |^[FAIL]` anchor matches — so T6k's count is a real measurement
# rather than 1-by-construction. A prior `FAIL:` fixture could never trip that anchor.
echo "[FAIL] T6-EARLY-SENTINEL the assertion that actually broke" >&2
echo "RED  fake/decoy-not-a-real-suite.test.sh" >&2
for i in $(seq 1 120); do echo "ok   - trailing pass $i"; done
exit 1
FIXEOF
cat > "$FIXDIR/bbb-green.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
echo "ok   - nothing to see here"
exit 0
FIXEOF
chmod +x "$FIXDIR"/*.test.sh

rc6=0
OUT6="$(SOLEUR_INFRA_DIR="$FIXDIR" timeout 120 bash "$SUT" 2>&1)" || rc6=$?

if (( rc6 != 0 )); then ok "T6a: a RED suite makes the runner exit non-zero (rc=$rc6)"
else no "T6a: runner exited 0 with a RED suite"; fi

if printf '%s\n' "$OUT6" | grep -cF "RED  ${FIXDIR}/aaa-red.test.sh" >/dev/null; then
  ok "T6b: the RED summary line keeps its exact byte shape (\`RED  <path>\`, two spaces)"
else
  no "T6b: the \`RED  <path>\` summary line changed shape"
fi

# The core of the instrument: the failing assertion — emitted early, on stderr — is present.
if printf '%s\n' "$OUT6" | grep -cF "T6-EARLY-SENTINEL" >/dev/null; then
  ok "T6c: the EARLY failing assertion appears in the dump (anchored selection, not a blind tail)"
else
  no "T6c: the early failing assertion is absent — selection fell back to a blind tail, or stderr was lost"
fi

# Capture ORDER: `2>&1 >"$f"` would send stderr to the OLD stdout and lose every marker.
# T6c is what detects that, but state it separately so the mutation matrix can name it.
if printf '%s\n' "$OUT6" | grep -cE '^SOLEUR\| .*T6-EARLY-SENTINEL' >/dev/null; then
  ok "T6d: the dumped assertion is PREFIXED with the sentinel"
else
  no "T6d: the dumped assertion is not sentinel-prefixed — it would reach the public issue body"
fi

if printf '%s\n' "$OUT6" | grep -cE '^SOLEUR\| .*rc=1' >/dev/null; then
  ok "T6e: the dump banner records the suite's exit code"
else
  no "T6e: the dump banner has no rc"
fi

if printf '%s\n' "$OUT6" | grep -cE '^SOLEUR\| .*elapsed=' >/dev/null; then
  ok "T6f: the dump banner records elapsed time"
else
  no "T6f: the dump banner has no elapsed time"
fi

# start offset — without it "which neighbours overlapped the failure window" is unanswerable,
# so H2-as-victim is not falsifiable.
if printf '%s\n' "$OUT6" | grep -cE '^SOLEUR\| .*start_offset=' >/dev/null; then
  ok "T6g: the dump banner records a start offset"
else
  no "T6g: the dump banner has no start offset"
fi

# NOTE: there is deliberately no "dump is bounded" assertion here. An earlier draft asserted
# `DUMPED <= 60` on this fixture, which emits ~10 prefixed lines — it could not fail whether the
# cap existed or not, and the row that actually pins the cap is T6p (10,000 marker lines).
# The green suite must NOT be dumped.
if printf '%s\n' "$OUT6" | grep -cF "bbb-green.test.sh" >/dev/null \
   && ! printf '%s\n' "$OUT6" | grep -E '^SOLEUR\| ' | grep -cF "bbb-green.test.sh" >/dev/null; then
  ok "T6i: only the RED suite is dumped"
else
  no "T6i: a PASSing suite was dumped (or the PASS line vanished)"
fi

# Log dir retained on failure, and its path printed — prefixed, like everything else the
# parent emits after xargs (an unprefixed path would reach the monitor's tail).
if printf '%s\n' "$OUT6" | grep -cE '^SOLEUR\| .*(retained|log dir)' >/dev/null; then
  ok "T6j: the retained log dir path is printed, prefixed"
else
  no "T6j: no retained log dir path in the output"
fi

# EXCERPT INVARIANT (AC3). Over the whole output, `^(RED |\[FAIL\])` must count ONLY genuine
# RED lines. The fixture emits 1 RED suite, so the literal expectation is 1 — never recomputed
# by grepping the same output, which would be `x == x`.
#
# The ERE alternation MUST be a bare `|`. `'^(RED \|\[FAIL\])'` is a literal pipe in an ERE:
# it matches nothing, exits 1, and passes vacuously.
# Expected count is a LITERAL derived from the fixture, never recomputed from this output:
# 1 genuine `RED  <path>` from the runner. The fixture's own `[FAIL]` and decoy `RED ` lines
# are dumped, so they MUST arrive sentinel-prefixed and therefore MUST NOT match this anchor.
# That is the whole property: 3 here means dumped bytes reached the monitor's title derivation.
N_ANCHOR=$(printf '%s\n' "$OUT6" | grep -cE '^(RED |\[FAIL\])' || true)
if (( N_ANCHOR == 1 )); then
  ok "T6k: excerpt invariant — exactly 1 line matches the monitor's anchor (the genuine RED)"
else
  no "T6k: ${N_ANCHOR} lines match the monitor's anchor, expected exactly 1 (dumped bytes leaked past the prefix)"
fi

# ── T6m: a suite that dies with NO marker still reports, and says which selection it used ──
FIXDIR2="$TMP/fix6m"; mkdir -p "$FIXDIR2"
cat > "$FIXDIR2/aaa-nomarker.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
echo "some output that carries no failure marker at all"
exit 7
FIXEOF
chmod +x "$FIXDIR2"/*.test.sh
OUT6M="$(SOLEUR_INFRA_DIR="$FIXDIR2" timeout 60 bash "$SUT" 2>&1)" || true
if printf '%s\n' "$OUT6M" | grep -cE '^SOLEUR\| .*rc=7' >/dev/null; then
  ok "T6m: a non-1 exit code is recorded verbatim (rc=7)"
else
  no "T6m: rc=7 not recorded — exit codes 137/124 would be unreadable"
fi
if printf '%s\n' "$OUT6M" | grep -ciE '^SOLEUR\| .*(selection|fallback|tail)' >/dev/null; then
  ok "T6n: the runner names which excerpt selection it used"
else
  no "T6n: the runner does not say whether the excerpt was anchored or a blind tail"
fi

# ── T6p: the cap binds AFTER selection ────────────────────────────────────────
FIXDIR3="$TMP/fix6p"; mkdir -p "$FIXDIR3"
cat > "$FIXDIR3/aaa-flood.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
for i in $(seq 1 10000); do echo "FAIL: flood line $i"; done
exit 1
FIXEOF
chmod +x "$FIXDIR3"/*.test.sh
OUT6P="$(SOLEUR_INFRA_DIR="$FIXDIR3" timeout 60 bash "$SUT" 2>&1)" || true
# Assert on what DUMP_CAP ACTUALLY governs — the selection block — not the total prefixed
# line count, which also carries a banner and footer and so drifts with unrelated edits.
FLOOD_SEL=$(printf '%s\n' "$OUT6P" | grep -cE '^SOLEUR\| FAIL: flood line ' || true)
if (( FLOOD_SEL > DUMP_CAP_SUT )); then
  no "T6p: the selection block is ${FLOOD_SEL} lines, above DUMP_CAP=${DUMP_CAP_SUT} — the cap does not bind after selection"
else
  ok "T6p: 10,000 marker lines capped to ${FLOOD_SEL} <= DUMP_CAP=${DUMP_CAP_SUT} (binds AFTER selection)"
fi

# And the dump as a whole stays bounded. On failure, PRINT the unexpected lines — a bare count
# mismatch is not self-diagnosing, and this bound is the one that drifted between local and CI.
FLOOD=$(printf '%s\n' "$OUT6P" | grep -cE '^SOLEUR\| ' || true)
if (( FLOOD > 0 && FLOOD <= DUMP_CEIL )); then
  ok "T6p-total: dump bounded at ${FLOOD} <= ${DUMP_CEIL} lines"
else
  no "T6p-total: dump is ${FLOOD} lines, ceiling ${DUMP_CEIL} = DUMP_CAP ${DUMP_CAP_SUT} + 6 banner/footer lines"$'\n'"$(printf '%s\n' "$OUT6P" | grep -E '^SOLEUR\| ' | grep -vE '^SOLEUR\| FAIL: flood line ' | cut -c1-100)"
fi

# ── T6q: two suites failing at once — both dumped, deterministic order ────────
FIXDIR4="$TMP/fix6q"; mkdir -p "$FIXDIR4"
# `aaa` is deliberately the SLOWEST. With both fixtures exiting instantly, completion order
# happens to equal alphabetical order, so dropping `| sort` from dump_reds survived the whole
# suite. Making the alphabetically-first suite finish LAST is what makes T6r discriminate.
cat > "$FIXDIR4/aaa-red.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
echo "FAIL: marker-from-aaa" >&2
sleep 3
exit 1
FIXEOF
cat > "$FIXDIR4/bbb-red.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
echo "FAIL: marker-from-bbb" >&2
exit 1
FIXEOF
chmod +x "$FIXDIR4"/*.test.sh
OUT6Q="$(SOLEUR_INFRA_DIR="$FIXDIR4" timeout 60 bash "$SUT" 2>&1)" || true
if printf '%s\n' "$OUT6Q" | grep -cF "marker-from-aaa" >/dev/null && printf '%s\n' "$OUT6Q" | grep -cF "marker-from-bbb" >/dev/null; then
  ok "T6q: both concurrently-failing suites are dumped"
else
  no "T6q: a concurrently-failing suite was not dumped"
fi
ORDER_A=$(printf '%s\n' "$OUT6Q" | grep -nF "marker-from-aaa" | sed -n '1p' | cut -d: -f1)
ORDER_B=$(printf '%s\n' "$OUT6Q" | grep -nF "marker-from-bbb" | sed -n '1p' | cut -d: -f1)
if [[ -n "$ORDER_A" && -n "$ORDER_B" ]] && (( ORDER_A < ORDER_B )); then
  ok "T6r: dump order is deterministic (sorted), not completion order"
else
  no "T6r: dump order follows COMPLETION order, not sorted order (aaa finishes last here)"
fi

# ── T6s: one log file per derived suite (filename-collision probe) ────────────
# Keying the per-suite log on `basename` instead of the sanitised full path would
# collide the moment two suites share a basename across subdirectories.
if printf '%s\n' "$OUT6Q" | grep -cE '^SOLEUR\| .*log dir: ' >/dev/null; then
  LD=$(printf '%s\n' "$OUT6Q" | grep -oE 'log dir: .*' | sed -n '1p' | sed 's/^log dir: //')
  if [[ -d "$LD" ]] && (( $(find "$LD" -name '*.log' | wc -l) == 2 )); then
    ok "T6s: one log file per derived suite (no filename collision)"
  else
    no "T6s: log file count != derived suite count in $LD"
  fi
else
  no "T6s: could not locate the retained log dir"
fi

# ── T6t: an all-green run emits NO dump and reaps its log dir ─────────────────
FIXDIR5="$TMP/fix6t"; mkdir -p "$FIXDIR5"
cat > "$FIXDIR5/aaa-green.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
echo "ok   - all good"
exit 0
FIXEOF
chmod +x "$FIXDIR5"/*.test.sh
rc6t=0
OUT6T="$(SOLEUR_INFRA_DIR="$FIXDIR5" timeout 60 bash "$SUT" 2>&1)" || rc6t=$?
if (( rc6t == 0 )); then ok "T6t: an all-green run exits 0"
else no "T6t: an all-green run exited $rc6t"; fi
if ! printf '%s\n' "$OUT6T" | grep -cE '^SOLEUR\| ' >/dev/null; then
  ok "T6u: an all-green run emits no dump at all"
else
  no "T6u: an all-green run emitted prefixed dump lines"
fi
if printf '%s\n' "$OUT6T" | grep -c '=== registered infra suites: 1 passed, 0 failed, 0 unaccounted (of 1) ===' >/dev/null; then
  ok "T6v: the summary line survives unchanged and unprefixed"
else
  no "T6v: the summary line changed shape — the monitor's tail depends on it"
fi

# ── T7: the accounting assertion closes the pre-existing FALSE GREEN ──────────
# A child whose wrapping `bash -c` is KILLED (OOM under -P 4) emits neither PASS nor
# RED. Before this change RED=0 and the runner exited 0 while printing
# "N passed, 0 failed (of M)" — two numbers that visibly disagree, with nothing
# asserting they must match. A suite could vanish and the gate went green.
FIXDIR6="$TMP/fix7"; mkdir -p "$FIXDIR6"
cat > "$FIXDIR6/aaa-suicide.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
# Kill the wrapping shell the way the OOM killer would: no PASS/RED line is ever emitted.
# The SHIM is the target, and the shim is no longer always our parent: the runner bounds
# suites through `timeout`, which interposes a supervisor process. When SOLEUR_TIMEOUT_BIN
# is exported the shim is our GRANDPARENT; unbounded (a bounder-less local host) it is the
# parent. Resolve it dynamically — a hardcoded $PPID kill would terminate `timeout` and
# leave the shim alive, which records rc=137 in .meta and reproduces exactly the
# "accounted-as-killed instead of unaccounted" misreading this fixture exists to prevent.
_shim=$PPID
[[ -n "${SOLEUR_TIMEOUT_BIN:-}" ]] && _shim=$(ps -o ppid= -p "$PPID" | tr -d '[:space:]')
kill -9 "$_shim" 2>/dev/null
# 1s, not 5. The wrapper is dead the instant SIGKILL lands; this sleep only has to outlive it.
# But the fixture holds the write end of the xargs pipe open while it sleeps, so `tee` blocks
# for the full duration, and T7 runs again in every mutation child, so each second is paid many
# times over. Measured: 5s made this suite the slowest registered suite there is.
sleep 1
FIXEOF
cat > "$FIXDIR6/bbb-green.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
exit 0
FIXEOF
chmod +x "$FIXDIR6"/*.test.sh
rc7=0
OUT7="$(SOLEUR_INFRA_DIR="$FIXDIR6" timeout 60 bash "$SUT" 2>&1)" || rc7=$?
if (( rc7 != 0 )); then
  ok "T7a: a suite that emits NEITHER PASS nor RED makes the runner exit non-zero (rc=$rc7)"
else
  no "T7a: FALSE GREEN — a vanished suite still exited 0"
fi
if printf '%s\n' "$OUT7" | grep -ciE 'accounting|did not report|unaccounted' >/dev/null; then
  ok "T7b: the runner names the accounting failure"
else
  no "T7b: the runner does not explain that a suite failed to report"
fi
if printf '%s\n' "$OUT7" | grep -cF "aaa-suicide.test.sh" >/dev/null; then
  ok "T7c: the runner names the suite that never reported"
else
  no "T7c: the unaccounted suite is not named"
fi

# ─────────────────────────────────────────────────────────────────────────────
# T10 — SIGNAL PROPAGATION (#7429). Guard 2's rows.
#
# The property: when a derived suite is TERMINATED BY A SIGNAL and nothing failed an assertion,
# this runner exits the observed 128+N so scripts/test-all.sh's run_suite renders `[KILLED]`
# instead of `[FAIL]`. The end-to-end half of that claim — that run_suite really does render
# [KILLED] and test-all.sh really does exit 3 — lives in
# scripts/test-all-killed-classification.test.sh, which already owns the sandbox harness that
# drives the real run_suite. What is asserted HERE is this runner's own exit contract.
#
# WHY `exit 137` AND NOT A REAL `kill -KILL $$` IN THESE SUITE-POSITION FIXTURES. Measured:
# at the SUITE position the two are byte-identical at every chokepoint — the shim's `rc=$?` is
# 137 either way, the `.meta` bytes are identical, and xargs returns 0 in both cases, because
# `rc=$?` captures the value before xargs can observe anything. A "real signal" fixture here
# would assert nothing a deliberate exit does not. The one position where the distinction IS
# observable is the SHIM, and that is T10g below.
# ─────────────────────────────────────────────────────────────────────────────

# ── T10a/T10b/T10c: a terminated suite, nothing failed → the observed rc propagates ──
FIXDIR7="$TMP/fix10a"; mkdir -p "$FIXDIR7"
printf '#!/usr/bin/env bash\nexit 137\n' > "$FIXDIR7/aaa-killed.test.sh"
chmod +x "$FIXDIR7"/*.test.sh
rc10a=0
OUT10A="$(SOLEUR_INFRA_DIR="$FIXDIR7" timeout 60 bash "$SUT" 2>&1)" || rc10a=$?
if (( rc10a == 137 )); then
  ok "T10a: a killed-only run exits the observed 137, not a flattened 1"
else
  no "T10a: a killed-only run exited ${rc10a}, expected 137 — run_suite would render [FAIL], not [KILLED]"
fi

# The summary line is the one this runner may NOT change: two exact-string consumers read it
# (T6v here, and the `(13)` rows of plugins/soleur/test/main-health-monitor-workflow.test.sh). A killed
# suite is still counted among `failed` there — deliberately imprecise, because correcting the
# LABEL would break both consumers. The precision is carried by the gated line T10c asserts.
if printf '%s\n' "$OUT10A" | grep -cF '=== registered infra suites: 0 passed, 1 failed, 0 unaccounted (of 1) ===' >/dev/null; then
  ok "T10b: the summary line keeps its exact byte shape on a killed run (killed still counted in \`failed\`)"
else
  no "T10b: the summary line changed on a killed run — its two exact-string consumers would break"
fi

if printf '%s\n' "$OUT10A" | grep -cF '1 were TERMINATED BY A SIGNAL' >/dev/null \
   && printf '%s\n' "$OUT10A" | grep -cF 'propagating rc 137 = SIGKILL' >/dev/null; then
  ok "T10c: the gated breakdown line reports the killed count and the propagated rc, decoded"
else
  no "T10c: no killed breakdown line — the summary's \`failed\` label is then the only reading available"
fi

# ── T10d: failure DOMINATES termination (M2 / AC3) ────────────────────────────
FIXDIR8="$TMP/fix10d"; mkdir -p "$FIXDIR8"
printf '#!/usr/bin/env bash\nexit 137\n' > "$FIXDIR8/aaa-killed.test.sh"
printf '#!/usr/bin/env bash\nexit 1\n'   > "$FIXDIR8/bbb-fail.test.sh"
chmod +x "$FIXDIR8"/*.test.sh
rc10d=0
OUT10D="$(SOLEUR_INFRA_DIR="$FIXDIR8" timeout 60 bash "$SUT" 2>&1)" || rc10d=$?
# TWO assertions, deliberately. `rc == 1` alone is VACUOUS w.r.t. the property this arm
# names: the runner exits 1 for `failed>0 || UNACCOUNTED>0`, so a classifier that detects NO
# kills at all puts both suites in `failed` and exits 1 too. Measured 2026-08-13 — neutering
# the classifier (`suite_rc_is_signal_shaped … || continue` -> `continue`) left this arm
# reporting `[ok]` while T10a/T10c/T10h all correctly reddened. An exit code is a BUCKET
# several outcomes share; asserting it proves precedence only once detection is pinned
# separately. Its sibling T10e already did this correctly, which is what made the gap legible.
if (( rc10d == 1 )); then
  ok "T10d: one killed + one failed exits 1 — an attributed failure dominates (ADR-177's contract)"
else
  no "T10d: a mixed run exited ${rc10d}, expected 1 — a real assertion failure was reported as a termination"
fi
# The DETECTION half: the kill must still have been seen and reported, not silently absorbed
# into `failed`. Without this, "failure dominates" is indistinguishable from "kills are
# invisible" — and the second is the defect this whole PR exists to remove.
if printf '%s\n' "$OUT10D" | grep -cF '1 were TERMINATED BY A SIGNAL' >/dev/null; then
  ok "T10d: the dominated kill is still DETECTED and reported (breakdown names 1 terminated suite)"
else
  no "T10d: exit 1 was reached with NO killed breakdown — the termination was absorbed into the failure count, so the runner cannot distinguish a starved suite from a regression"
fi

# ── T10e: rc 124 is an ATTRIBUTED verdict, never a kill (M3 / AC4) ────────────
FIXDIR9="$TMP/fix10e"; mkdir -p "$FIXDIR9"
printf '#!/usr/bin/env bash\nexit 124\n' > "$FIXDIR9/aaa-timeout.test.sh"
chmod +x "$FIXDIR9"/*.test.sh
rc10e=0
OUT10E="$(SOLEUR_INFRA_DIR="$FIXDIR9" timeout 60 bash "$SUT" 2>&1)" || rc10e=$?
if (( rc10e == 1 )) && ! printf '%s\n' "$OUT10E" | grep -cF 'TERMINATED BY A SIGNAL' >/dev/null; then
  ok "T10e: rc 124 (GNU timeout's own exit) stays a plain failure — exit 1, no killed line"
else
  no "T10e: rc 124 exited ${rc10e} / claimed a termination — timeout's attributed verdict was folded into the unattributed bucket"
fi

# ── T10f: BOTH classifier guards, at their boundaries ─────────────────────────
# 128: `kill -l 0` succeeds and returns EXIT, so without `rc > 128` this decodes as a signal
#      named EXIT. 160: `kill -l 32` succeeds with EMPTY output (glibc's internal SIGCANCEL),
#      so without `-n "$name"` the runner would propagate 160 and claim a nameless signal.
FIXDIR10="$TMP/fix10f"; mkdir -p "$FIXDIR10"
printf '#!/usr/bin/env bash\nexit 128\n' > "$FIXDIR10/aaa-b128.test.sh"
chmod +x "$FIXDIR10"/*.test.sh
rc10f1=0
OUT10F1="$(SOLEUR_INFRA_DIR="$FIXDIR10" timeout 60 bash "$SUT" 2>&1)" || rc10f1=$?
if (( rc10f1 == 1 )) && ! printf '%s\n' "$OUT10F1" | grep -cF 'TERMINATED BY A SIGNAL' >/dev/null; then
  ok "T10f-128: GUARD rc>128 — rc 128 stays a failure (\`kill -l 0\` returns EXIT)"
else
  no "T10f-128: rc 128 exited ${rc10f1} / claimed a termination — the \`rc > 128\` guard is gone"
fi

FIXDIR11="$TMP/fix10f2"; mkdir -p "$FIXDIR11"
printf '#!/usr/bin/env bash\nexit 160\n' > "$FIXDIR11/aaa-b160.test.sh"
chmod +x "$FIXDIR11"/*.test.sh
rc10f2=0
OUT10F2="$(SOLEUR_INFRA_DIR="$FIXDIR11" timeout 60 bash "$SUT" 2>&1)" || rc10f2=$?
if (( rc10f2 == 1 )) && ! printf '%s\n' "$OUT10F2" | grep -cF 'TERMINATED BY A SIGNAL' >/dev/null; then
  ok "T10f-160: GUARD -n name — rc 160 stays a failure (\`kill -l 32\` succeeds with EMPTY output)"
else
  no "T10f-160: rc 160 exited ${rc10f2} / claimed a termination — the non-empty-name guard is gone"
fi

# ── T10g: THE SHIM POSITION — the A6 tripwire, AC5 and D3, in one arm ─────────
# This is the ONLY position where "a real signal" is observable at all: the suite's rc is
# captured by `rc=$?` before xargs sees it, but a signal that kills the WRAPPING `bash -c`
# makes xargs exit 125 ("a child was killed by a signal") against 123 for a deliberate
# non-zero exit. If a future layer ever absorbs or re-spells that — a trap, a wrapper, a
# different dispatcher — this assertion is what says so, rather than a comment nobody re-reads.
#
# SIGTERM, not SIGKILL, and the trailing sleep is not decoration: nothing can trap SIGKILL, so
# a KILL canary only catches rc-DISCARDING layers, which a deliberate exit already catches; and
# the kill is asynchronous, so without the sleep the fixture can reach EOF and exit 0 first.
# 1s rather than the house 5s for the reason recorded at T7: the sleeping fixture holds the
# xargs pipe open, and this file runs once per mutation child.
#
# It also carries AC5: a killed suite AND an unaccounted one must still exit 1. An unaccounted
# suite is UNMEASURED — the runner cannot even say which suites ran, because xargs stops
# dispatching — so it is a failure, not a termination. See D3 in the runner's header.
FIXDIR12="$TMP/fix10g"; mkdir -p "$FIXDIR12"
printf '#!/usr/bin/env bash\nexit 137\n'                      > "$FIXDIR12/aaa-killed.test.sh"
# Kill the SHIM, not whatever sits between us and it: under the runner's per-suite
# bound, `$PPID` is `timeout` and the wrapping `bash -c` is the grandparent. A bare
# `kill $PPID` would terminate `timeout`, leave the shim alive, and record an
# accounted rc=137 — reproducing the very misreading this fixture exists to prevent.
printf '#!/usr/bin/env bash\n_shim=$PPID\n[[ -n "${SOLEUR_TIMEOUT_BIN:-}" ]] && _shim=$(ps -o ppid= -p "$PPID" | tr -d "[:space:]")\nkill -TERM "$_shim"\nsleep 1\n' > "$FIXDIR12/zzz-shimkill.test.sh"
chmod +x "$FIXDIR12"/*.test.sh
rc10g=0
OUT10G="$(SOLEUR_INFRA_DIR="$FIXDIR12" timeout 60 bash "$SUT" 2>&1)" || rc10g=$?
if printf '%s\n' "$OUT10G" | grep -cF 'MEASURED: xargs exited 125' >/dev/null; then
  ok "T10g-125: a signal at the SHIM is MEASURED — xargs' 125 reaches the report (the A6 tripwire)"
else
  no "T10g-125: the runner did not report xargs' 125 — a layer between the shim and here is swallowing the signal, or the rc is no longer captured"
fi
if (( rc10g == 1 )); then
  ok "T10g-exit: killed + UNACCOUNTED exits 1 DELIBERATELY — an unmeasured suite is a failure, not a termination (D3)"
else
  no "T10g-exit: exited ${rc10g}, expected 1 — an unaccounted suite must never be reported as merely terminated"
fi

# ── T10h: the multi-kill selection rule, asserted by CONTENT (M6 / AC24) ──────
# Three terminated suites whose lexicographic order and completion order are deliberately
# OPPOSED, with three different signals:
#
#   aaa  SIGTERM 143  completes SECOND   <- lexicographically first: the rule's answer
#   bbb  SIGKILL 137  completes FIRST    <- what "first completed" would return
#   ccc  SIGVTALRM 154 completes LAST    <- what "last completed" or "max rc" would return
#
# So a single assertion (`rc == 143`) kills first-completed, last-completed, max-rc and
# min-rc at once. Repeating a two-suite fixture and comparing runs would only assert
# STABILITY — which a "first completed" implementation satisfies on a quiet box and violates
# under contention, i.e. exactly when the answer matters.
#
# It is also the row that catches a SATURATING counter: with `killed=1` instead of
# `killed + 1`, `failed = RED - killed` is 2, the failure arm wins, and the run exits 1.
# (killed_two in test-all-killed-classification.test.sh records the same reasoning.)
FIXDIR13="$TMP/fix10h"; mkdir -p "$FIXDIR13"
printf '#!/usr/bin/env bash\nsleep 0.4\nkill -TERM $$\nsleep 5\n'   > "$FIXDIR13/aaa-term.test.sh"
printf '#!/usr/bin/env bash\nkill -KILL $$\nsleep 5\n'              > "$FIXDIR13/bbb-kill.test.sh"
printf '#!/usr/bin/env bash\nsleep 0.8\nkill -VTALRM $$\nsleep 5\n' > "$FIXDIR13/ccc-vtalrm.test.sh"
chmod +x "$FIXDIR13"/*.test.sh
rc10h=0
OUT10H="$(SOLEUR_INFRA_DIR="$FIXDIR13" timeout 90 bash "$SUT" 2>&1)" || rc10h=$?
if (( rc10h == 143 )); then
  ok "T10h-rule: three kills, opposed orders → rc 143, the LEXICOGRAPHICALLY-FIRST killed key"
else
  no "T10h-rule: exited ${rc10h}, expected 143 (137 = first-completed, 154 = last-completed or max-rc, 1 = a saturating killed counter)"
fi
if printf '%s\n' "$OUT10H" | grep -cF '3 were TERMINATED BY A SIGNAL' >/dev/null; then
  ok "T10h-count: the killed counter ACCUMULATES to 3 rather than saturating at 1"
else
  no "T10h-count: the breakdown did not report 3 terminated suites"
fi

# ── T10i: a clean run's bytes are unchanged — the breakdown line is GATED ─────
# Reuses T6t's all-green capture. Without the `killed > 0` gate this line would ride on every
# green run, which is how the same change broke byte-identical output the last two times.
if printf '%s\n' "$OUT6T" | grep -cF 'TERMINATED BY A SIGNAL' >/dev/null; then
  no "T10i: an all-green run emitted the killed breakdown line — the \`killed > 0\` gate is gone"
else
  ok "T10i: an all-green run emits no killed breakdown line (the gate holds)"
fi

# ─────────────────────────────────────────────────────────────────────────────
# T11 — shard partition + privileged bucket + per-suite bound (ADR-252).
# The contract the CI matrix legs rely on: disjoint+total over the derived set,
# fail-closed on a malformed SOLEUR_INFRA_SHARD, and a leg that owns nothing
# REFUSES rather than printing "0 failed".
# ─────────────────────────────────────────────────────────────────────────────
FIXSH="$TMP/shardfix"; mkdir -p "$FIXSH/sub"
for i in 1 2 3 4 5; do printf '#!/usr/bin/env bash\nexit 0\n' > "$FIXSH/s$i.test.sh"; done
printf '#!/usr/bin/env bash\nexit 0\n' > "$FIXSH/sub/deep.test.sh"

# T11a: a subdirectory suite derives under the glob (the #7076 blind spot —
# the old scrape's basename class could not see it). The fixture dir is
# out-of-tree, so this exercises the filesystem arm.
OUT_SUB="$(SOLEUR_INFRA_DIR="$FIXSH" bash "$SUT" --list 2>&1)"
if printf '%s\n' "$OUT_SUB" | grep -cF "$FIXSH/sub/deep.test.sh" >/dev/null; then
  ok "T11a: a subdirectory suite derives under the glob"
else
  no "T11a: subdir suite missing from --list output: $OUT_SUB"
fi

# T11b: positional partition is disjoint and total over the fixture set.
# SOLEUR_INFRA_MANIFEST=off pins the fallback arm so a committed manifest can
# never make this row vacuous.
_leg_union=$(mktemp)
for k in 1 2 3; do
  SOLEUR_INFRA_SHARD=$k/3 SOLEUR_INFRA_MANIFEST=off SOLEUR_INFRA_DIR="$FIXSH" \
    bash "$SUT" --list 2>/dev/null \
    | awk '/^Shard [0-9]+\/[0-9]+ execute set/{f=1;next} /^$/{f=0} f' \
    | sed 's/^  //' >> "$_leg_union"
done
_union_n=$(sort -u "$_leg_union" | wc -l)
if (( $(wc -l < "$_leg_union") == 6 && _union_n == 6 )); then
  ok "T11b: the 3-leg positional partition is disjoint and total (6/6)"
else
  no "T11b: partition rows=$(wc -l < "$_leg_union") distinct=$_union_n (expected 6/6)"
fi
rm -f "$_leg_union"

# T11c: malformed / out-of-range shard values refuse (exit 2), never run all-or-nothing.
rc_bad=0; SOLEUR_INFRA_SHARD=0/3 SOLEUR_INFRA_DIR="$FIXSH" bash "$SUT" --list >/dev/null 2>&1 || rc_bad=$?
rc_bad2=0; SOLEUR_INFRA_SHARD=abc SOLEUR_INFRA_DIR="$FIXSH" bash "$SUT" --list >/dev/null 2>&1 || rc_bad2=$?
rc_bad3=0; SOLEUR_INFRA_SHARD=4/3 SOLEUR_INFRA_DIR="$FIXSH" bash "$SUT" --list >/dev/null 2>&1 || rc_bad3=$?
if (( rc_bad == 2 && rc_bad2 == 2 && rc_bad3 == 2 )); then
  ok "T11c: malformed shard values exit 2 (0/3, abc, 4/3)"
else
  no "T11c: malformed shard tolerated (rc: $rc_bad $rc_bad2 $rc_bad3, want 2 2 2)"
fi

# T11d: a leg that owns nothing REFUSES — never a vacuous green leg. Two
# fixtures, shard 3/3 → leg 3 owns zero under the positional partition.
mkdir -p "$TMP/empty2"; printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/empty2/a.test.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/empty2/b.test.sh"
rc_empty=0
OUT_EMPTY="$(SOLEUR_INFRA_SHARD=3/3 SOLEUR_INFRA_MANIFEST=off SOLEUR_INFRA_DIR="$TMP/empty2" bash "$SUT" 2>&1)" || rc_empty=$?
if (( rc_empty == 2 )) && printf '%s\n' "$OUT_EMPTY" | grep -c 'owns ZERO' >/dev/null; then
  ok "T11d: a zero-assignment leg exits 2 naming the shard"
else
  no "T11d: zero-assignment leg rc=$rc_empty (want 2 + 'owns ZERO'): $(printf '%s' "$OUT_EMPTY" | tail -3)"
fi

# T11e: privileged basename is derived but NEVER executed, even in a fixture.
FIXP="$TMP/privfix"; mkdir -p "$FIXP"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FIXP/normal-suite.test.sh"
printf '#!/usr/bin/env bash\necho SHOULD-NOT-RUN\nexit 0\n' > "$FIXP/workspaces-luks-loopback.test.sh"
OUT_PRIV="$(SOLEUR_INFRA_DIR="$FIXP" timeout 60 bash "$SUT" 2>&1)"
if printf '%s\n' "$OUT_PRIV" | grep -c 'SHOULD-NOT-RUN' >/dev/null; then
  no "T11e: a privileged-named suite EXECUTED"
elif printf '%s\n' "$OUT_PRIV" | grep -c 'privileged suite' >/dev/null && \
     printf '%s\n' "$OUT_PRIV" | grep -c '1 passed, 0 failed' >/dev/null; then
  ok "T11e: privileged basename derived-skipped; the normal suite ran"
else
  no "T11e: unexpected run shape: $(printf '%s' "$OUT_PRIV" | tail -4)"
fi

# T11f: per-suite bound — a stalling suite REDs NAMED (rc=124), with the
# ::error annotation, instead of hanging the leg. SOLEUR_SUITE_TIMEOUT_DEFAULT
# is the committed map's env seam; 2s here keeps the row cheap.
FIXT="$TMP/timeoutfix"; mkdir -p "$FIXT"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FIXT/quick.test.sh"
printf '#!/usr/bin/env bash\nsleep 30\n' > "$FIXT/stalls.test.sh"
OUT_TO="$(SOLEUR_INFRA_DIR="$FIXT" SOLEUR_SUITE_TIMEOUT_DEFAULT=2 SOLEUR_INFRA_TIMINGS="$TMP/timings.tsv" \
  timeout 60 bash "$SUT" 2>&1)" || true
if printf '%s\n' "$OUT_TO" | grep -c 'RED  .*stalls\.test\.sh' >/dev/null && \
   printf '%s\n' "$OUT_TO" | grep -c '::error file=.*stalls\.test\.sh::suite exceeded its 2s bound' >/dev/null && \
   printf '%s\n' "$OUT_TO" | grep -c '1 passed, 1 failed' >/dev/null; then
  ok "T11f: a stalled suite REDs named (rc=124) with an ::error annotation"
else
  no "T11f: timeout attribution missing: $(printf '%s' "$OUT_TO" | grep -E 'RED|::error|passed' | head -4)"
fi
# …and the timings feed carried both rows in the generator's shape.
if [[ -s "$TMP/timings.tsv" ]] && \
   grep -qP "^\\S*stalls\\.test\\.sh\\t\\d+\\tFAIL$" "$TMP/timings.tsv" && \
   grep -qP "^\\S*quick\\.test\\.sh\\t\\d+\\tPASS$" "$TMP/timings.tsv"; then
  ok "T11g: SOLEUR_INFRA_TIMINGS emitted label<TAB>ms<TAB>verdict rows"
else
  no "T11g: timings feed missing/malformed: $(cat "$TMP/timings.tsv" 2>/dev/null | head -4)"
fi

# T11m: the dispatch-site bound check (PR #14338; operator policy P1). Each refusal is driven once and
# must leave the suite unstarted, RED and named with its ::error reason. Rows c-f run a copy of the
# runner with one exact edit (asserted to land), from the repo root, so the real baseline is read.
# Parent run only: the T9 mutation children re-run this file 36 times and none of them targets T11m.
if [[ -z "${SOLEUR_MUTATION_CHILD:-}" ]]; then
  FIXM="$TMP/boundfix"; mkdir -p "$FIXM"
  printf '#!/usr/bin/env bash\necho RAN >> "%s/ran"\nexit 0\n' "$TMP" > "$FIXM/guarded.test.sh"
  BDEF=$(sed -n 's/^# default=\([1-9][0-9]*\)$/\1/p' apps/web-platform/infra/suite-bounds-baseline.tsv)
  t11m_run() {  # t11m_run <runner> [VAR=value ...]: prints the run's output; $TMP/ran counts starts
    local r="$1"; shift
    rm -f "$TMP/ran"
    env "$@" CI=true SOLEUR_INFRA_DIR="$FIXM" SOLEUR_INFRA_MANIFEST=off timeout 60 bash "$r" 2>&1 || true
  }
  t11m_copy() {  # t11m_copy <id> <old> <new>: path of a runner copy with every <old> replaced
    local c="$TMP/t11m-$1.sh"
    python3 - "$SUT" "$c" "$2" "$3" <<'PY2' || return 1
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
if old not in s:
    sys.exit("the edit did not land")
open(dst, "w").write(s.replace(old, new))
PY2
    printf '%s' "$c"
  }
  t11m_check() {  # t11m_check <id> <reason text> <starts wanted> <output>
    local id="$1" want="$2" starts="$3" out="$4" n
    n=$(grep -c . "$TMP/ran" 2>/dev/null || true); n="${n:-0}"
    if [[ "$n" -eq "$starts" ]] && grep -q 'RED  .*guarded\.test\.sh' <<<"$out" \
       && grep -qF "::suite refused before it ran: $want" <<<"$out"; then
      ok "T11m-$id: refused before it ran ($want)"
    else
      no "T11m-$id: want refusal '$want' and $starts start(s); got $n: $(grep -E '^(RED|PASS)|refused' <<<"$out" | head -3 | tr '\n' ' ')"
    fi
  }
  out=$(t11m_run "$SUT")
  if grep -q 'PASS .*guarded\.test\.sh' <<<"$out" && [[ "$(grep -c . "$TMP/ran" 2>/dev/null)" == 1 ]]; then
    ok "T11m-control: the fixture suite runs and passes under CI with the real baseline"
  else
    no "T11m-control: the fixture suite did not run once and pass: $(grep -E '^(RED|PASS)|refused' <<<"$out" | head -3 | tr '\n' ' ')"
  fi
  out=$(t11m_run "$SUT" SOLEUR_SUITE_TIMEOUT_DEFAULT=0)
  t11m_check a "its bound [0] is not a whole number of seconds from 1" 0 "$out"
  out=$(t11m_run "$SUT" SOLEUR_SUITE_TIMEOUT_DEFAULT=$(( BDEF + 1 )))
  t11m_check b "its bound $(( BDEF + 1 ))s is above the ${BDEF}s in suite-bounds-baseline.tsv" 0 "$out"
  if c=$(t11m_copy c 'apps/web-platform/infra/suite-bounds-baseline.tsv' 'apps/web-platform/infra/no-such-baseline.tsv'); then
    out=$(t11m_run "$c"); t11m_check c "suite-bounds-baseline.tsv is missing, malformed, or gives no bound for it" 0 "$out"
  else no "T11m-c: the edit did not land"; fi
  if c=$(t11m_copy d 'export SOLEUR_TIMEOUT_BIN="$TIMEOUT_BIN"' 'export SOLEUR_TIMEOUT_BIN=""'); then
    out=$(t11m_run "$c"); t11m_check d "no bounder under CI" 0 "$out"
  else no "T11m-d: the edit did not land"; fi
  if c=$(t11m_copy e 'export SOLEUR_TIMEOUT_BIN="$TIMEOUT_BIN"' 'export SOLEUR_TIMEOUT_BIN="$(command -v env)"'); then
    out=$(t11m_run "$c"); t11m_check e "its bounder [$(command -v env)] is not timeout or gtimeout" 0 "$out"
  else no "T11m-e: the edit did not land"; fi
  if c=$(t11m_copy f "printf '%s\n' \"\${SUITES[@]}\" \\" "printf '%s\n' \"\${SUITES[@]}\" \"\${SUITES[@]}\" \\"); then
    out=$(t11m_run "$c"); t11m_check f "it was already dispatched in this run, or another suite shares its log key" 1 "$out"
  else no "T11m-f: the edit did not land"; fi
  # T11m-g: the counting-dir check is exported for the pipeline only; no suite may inherit it.
  FIXL="$TMP/leakfix"; mkdir -p "$FIXL"
  printf '#!/usr/bin/env bash\nif grep -q "^BASH_FUNC_assert_fixture_dir" < <(env) || declare -F assert_fixture_dir >/dev/null; then echo LEAKED > "%s/leak"; else echo clean > "%s/leak"; fi\nexit 0\n' "$TMP" "$TMP" > "$FIXL/leak.test.sh"
  rm -f "$TMP/leak"
  out=$(env CI=true SOLEUR_INFRA_DIR="$FIXL" SOLEUR_INFRA_MANIFEST=off timeout 60 bash "$SUT" 2>&1 || true)
  if grep -q 'PASS .*leak\.test\.sh' <<<"$out" && [[ "$(cat "$TMP/leak" 2>/dev/null)" == clean ]]; then
    ok "T11m-g: a suite does not inherit the shim's exported assert_fixture_dir"
  else
    no "T11m-g: suite saw the export or did not run: leak=[$(cat "$TMP/leak" 2>/dev/null)] $(grep -E '^(RED|PASS)' <<<"$out" | head -2 | tr '\n' ' ')"
  fi
  # T11m-h: a counting dir that is not absolute is refused before any write, and the suite reads
  # UNACCOUNTED with a non-zero runner exit (never a silent pass).
  if c=$(t11m_copy h 'logdir="$2"' 'logdir="relcount.d"'); then
    rm -f "$TMP/ran"
    # From the repo root like every T11m row (the runner needs a checkout). A guard that stopped
    # refusing, or ran after a write, would surface a relcount.d/ path in an error line.
    out=$(env CI=true SOLEUR_INFRA_DIR="$FIXM" SOLEUR_INFRA_MANIFEST=off timeout 60 bash "$c" 2>&1); rch=$?
    n=$(grep -c . "$TMP/ran" 2>/dev/null || true); n="${n:-0}"
    if [[ $rch -ne 0 && "$n" -eq 0 ]] && grep -q 'fixture dir relcount.d is RELATIVE' <<<"$out" \
       && ! grep -q 'relcount\.d/' <<<"$out" \
       && grep -qE '0 passed, 0 failed, 1 unaccounted' <<<"$out"; then
      ok "T11m-h: a relative counting dir is refused before the suite starts and reads unaccounted (rc $rch)"
    else
      no "T11m-h: rc=$rch starts=$n: $(grep -E 'RELATIVE|unaccounted|^(RED|PASS)' <<<"$out" | head -3 | tr '\n' ' ')"
    fi
  else no "T11m-h: the edit did not land"; fi
  # T11m-i: a worker that never received the check fails closed (`|| exit 2`), never runs the suite.
  if c=$(t11m_copy i 'export -f assert_fixture_dir' ':'); then
    rm -f "$TMP/ran"
    out=$(env CI=true SOLEUR_INFRA_DIR="$FIXM" SOLEUR_INFRA_MANIFEST=off timeout 60 bash "$c" 2>&1); rci=$?
    n=$(grep -c . "$TMP/ran" 2>/dev/null || true); n="${n:-0}"
    if [[ $rci -ne 0 && "$n" -eq 0 ]] && grep -qE '0 passed, 0 failed, 1 unaccounted' <<<"$out"; then
      ok "T11m-i: a worker without the exported check refuses to run the suite (rc $rci)"
    else
      no "T11m-i: rc=$rci starts=$n: $(grep -E 'unaccounted|^(RED|PASS)' <<<"$out" | head -3 | tr '\n' ' ')"
    fi
  else no "T11m-i: the edit did not land"; fi
fi

# T11h: --enumerate emits SUITE_REGISTRATION rows for the EXECUTE set only
# (privileged excluded — they are never timed, so the manifest lint would red
# on a row no leg can produce).
ENUM_OUT="$(SOLEUR_INFRA_DIR="$FIXP" bash "$SUT" --enumerate 2>/dev/null)"
if printf '%s\n' "$ENUM_OUT" | grep -cP '^SUITE_REGISTRATION\t\S*normal-suite\.test\.sh$' >/dev/null && \
   ! printf '%s\n' "$ENUM_OUT" | grep -c 'loopback' >/dev/null; then
  ok "T11h: --enumerate emits the execute set, privileged excluded"
else
  no "T11h: --enumerate wrong: $(printf '%s' "$ENUM_OUT" | head -4)"
fi

# T11i: an ACTIVE manifest is honored byte-for-byte — a fixture manifest whose
# assignment DELIBERATELY DIVERGES from the positional fallback (positional
# over [s1..s5,deep] is s1→1,s2→2,s3→3,s4→1,s5→2,deep→3; the fixture maps
# deep→1 and s1→3 instead). Identical leg contents under both mechanisms would
# make this row vacuous — "manifest honored" and "manifest never read" must
# produce DIFFERENT answers.
FIXM="$TMP/manifest.tsv"
{
  printf '# fixture manifest — regenerated by hand\n'
  printf '# n=3\n'
  printf '%s\t%s\n' "$FIXSH/s1.test.sh" "3"
  printf '%s\t%s\n' "$FIXSH/s2.test.sh" "2"
  printf '%s\t%s\n' "$FIXSH/s3.test.sh" "3"
  printf '%s\t%s\n' "$FIXSH/s4.test.sh" "1"
  printf '%s\t%s\n' "$FIXSH/s5.test.sh" "2"
  printf '%s\t%s\n' "$FIXSH/sub/deep.test.sh" "1"
} > "$FIXM"
_m1="$(SOLEUR_INFRA_SHARD=1/3 SOLEUR_INFRA_MANIFEST="$FIXM" SOLEUR_INFRA_DIR="$FIXSH" \
      bash "$SUT" --list 2>/dev/null | awk '/^Shard/{f=1;next}/^$/{f=0}f')"
_m3="$(SOLEUR_INFRA_SHARD=3/3 SOLEUR_INFRA_MANIFEST="$FIXM" SOLEUR_INFRA_DIR="$FIXSH" \
      bash "$SUT" --list 2>/dev/null | awk '/^Shard/{f=1;next}/^$/{f=0}f')"
if printf '%s\n' "$_m1" | grep -cF "sub/deep.test.sh" >/dev/null && \
   ! printf '%s\n' "$_m1" | grep -cF "s1.test.sh" >/dev/null && \
   printf '%s\n' "$_m3" | grep -cF "s1.test.sh" >/dev/null && \
   ! printf '%s\n' "$_m3" | grep -cF "deep.test.sh" >/dev/null; then
  ok "T11i: an active manifest drives leg ownership byte-for-byte (non-positional)"
else
  no "T11i: manifest assignment ignored or positionally identical: leg1=[$_m1] leg3=[$_m3]"
fi

# T11j: a malformed manifest row fails closed (exit 2) rather than silently
# falling back — a corrupt table must not become a silently different balance.
# (The `# n=` header must match or the whole file degrades to positional BEFORE
# rows are read — the header is what makes the malformed row reachable.)
printf '# n=3\nnot-a-valid-row\n' > "$TMP/manifest-bad.tsv"
rc_mbad=0
SOLEUR_INFRA_SHARD=1/3 SOLEUR_INFRA_MANIFEST="$TMP/manifest-bad.tsv" \
  SOLEUR_INFRA_DIR="$FIXSH" bash "$SUT" --list >/dev/null 2>&1 || rc_mbad=$?
if (( rc_mbad == 2 )); then
  ok "T11j: a malformed manifest row exits 2 (fail-closed)"
else
  no "T11j: malformed manifest tolerated (rc=$rc_mbad, want 2)"
fi

# ── T11k: the DEDICATED kind (#12941, CTO Q6/Q25) ────────────────────────────
# A DEDICATED_JOB_WHY suite (basename-keyed, so a fixture of the same name inherits
# the entry) is derive-but-do-not-execute, like PRIVILEGED: absent from EVERY k/N
# execute set AND from the plain unsharded set, listed by one `SKIP dedicated:` line
# naming its owning job, and absent from --enumerate. Positional assignment over 6
# fixtures and 4 legs (MANIFEST=off) puts the dedicated fixture on a leg the moment
# the exclusion is lost, so the shard row cannot pass by partition luck. The fixture
# drops a side-effect file when it runs, so T11k-f reads execution, not output.
FIXD="$TMP/dedfix"; mkdir -p "$FIXD"
for i in 1 2 3 4 5; do printf '#!/usr/bin/env bash\nexit 0\n' > "$FIXD/d$i.test.sh"; done
DED_RAN="$TMP/dedfix-ran"
printf '#!/usr/bin/env bash\n: > %q\nexit 0\n' "$DED_RAN" > "$FIXD/bastion-runcmd-rehearsal.test.sh"
DED_FIX="$FIXD/bastion-runcmd-rehearsal.test.sh"

_ded_on_leg=""; _ded_loud=0
for k in 1 2 3 4; do
  _lo="$(SOLEUR_INFRA_SHARD=$k/4 SOLEUR_INFRA_MANIFEST=off SOLEUR_INFRA_DIR="$FIXD" \
        bash "$SUT" --list 2>/dev/null)"
  if grep -qxF "  $DED_FIX" < <(printf '%s\n' "$_lo" | awk '/^Shard [0-9]+\/[0-9]+ execute set/{f=1;next} /^$/{f=0} f'); then
    _ded_on_leg="${_ded_on_leg} $k/4"
  fi
  grep -qF "  SKIP dedicated: $DED_FIX — owner: bastion-boot-rehearsal" <<<"$_lo" \
    && _ded_loud=$(( _ded_loud + 1 ))
done
if [[ -z "$_ded_on_leg" && "$_ded_loud" -eq 4 ]]; then
  ok "T11k-a: the dedicated suite is in no k/4 execute set, and every leg names its owner (bastion-boot-rehearsal)"
else
  no "T11k-a: dedicated suite on leg(s):${_ded_on_leg:- none}; loud owner line on ${_ded_loud}/4 legs"
fi
unset _lo _ded_on_leg _ded_loud

_lo="$(SOLEUR_INFRA_DIR="$FIXD" bash "$SUT" --list 2>/dev/null)"
if grep -qF "  SKIP dedicated: $DED_FIX — owner: bastion-boot-rehearsal" <<<"$_lo" \
   && grep -qF "run locally: bash $DED_FIX" <<<"$_lo" \
   && grep -qxF "Execute set: 5 suite(s)" <<<"$_lo"; then
  ok "T11k-b: the plain unsharded set omits the dedicated suite too (SKIP, 5 of 6), naming its owner and the direct run"
else
  no "T11k-b: the unsharded set would execute the dedicated suite: $(printf '%s\n' "$_lo" | grep -E 'dedicated:|^Execute set' | head -3)"
fi
unset _lo

ENUM_D="$(SOLEUR_INFRA_DIR="$FIXD" bash "$SUT" --enumerate 2>/dev/null)"
if [[ "$(printf '%s\n' "$ENUM_D" | grep -cP '^SUITE_REGISTRATION\t\S*d[1-5]\.test\.sh$')" == 5 ]] \
   && ! grep -qF 'bastion-runcmd-rehearsal' <<<"$ENUM_D"; then
  ok "T11k-d: --enumerate omits the dedicated suite (no leg times it, so no manifest row)"
else
  no "T11k-d: --enumerate wrong: $(printf '%s' "$ENUM_D" | grep -c '' ) rows, bastion present=$(printf '%s' "$ENUM_D" | grep -c bastion)"
fi
unset ENUM_D

# Execution, not just listing: a real unsharded run executes the 5 leg fixtures and
# NEVER the dedicated one (its side-effect file stays absent), and names it once.
rm -f "$DED_RAN" "$TMP/ded-timings.tsv"
_xo="$(SOLEUR_INFRA_DIR="$FIXD" SOLEUR_INFRA_TIMINGS="$TMP/ded-timings.tsv" timeout 60 bash "$SUT" 2>&1)"
if [[ ! -e "$DED_RAN" ]] \
   && ! grep -qF "PASS $DED_FIX" <<<"$_xo" \
   && grep -qF '5 passed, 0 failed' <<<"$_xo" \
   && grep -qF "  SKIP dedicated: $DED_FIX — owner: bastion-boot-rehearsal" <<<"$_xo"; then
  ok "T11k-f: the unsharded run executes 5/5 and never the dedicated suite (named by its SKIP line)"
else
  no "T11k-f: execution shape wrong: dedicated ran=$([[ -e "$DED_RAN" ]] && echo yes || echo no) [$(printf '%s\n' "$_xo" | grep -E 'passed|bastion' | tail -2 | tr '\n' '|')]"
fi
unset _xo
# T11k-h: the timings feed NAMES the dedicated gap (`<path>\t0\tskip=dedicated`) rather than
# omitting it — the same contract as skip=privileged, and the row the generator drops by prefix.
if [[ "$(grep -cxF "$(printf '%s\t0\tskip=dedicated' "$DED_FIX")" "$TMP/ded-timings.tsv" 2>/dev/null)" == 1 ]] \
   && [[ "$(grep -c 'skip=dedicated' "$TMP/ded-timings.tsv" 2>/dev/null)" == 1 ]]; then
  ok "T11k-h: the timings feed carries exactly one skip=dedicated row, for the dedicated suite"
else
  no "T11k-h: timings feed lacks the skip=dedicated row: $(grep -E 'bastion|skip=' "$TMP/ded-timings.tsv" 2>/dev/null | head -3 | tr '\n' '|')"
fi

# T11k-g: the same property on the REAL tree and the committed manifest — the real suite
# path, not a fixture of its name. Parent-only: it pins which committed file carries the
# DEDICATED entry (a repo property); the fixture rows above carry the runner behaviour
# into the mutation children.
if [[ -z "${SOLEUR_MUTATION_CHILD:-}" ]]; then
  REAL_DED="apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh"
  # Each leg must PRINT its own execute-set header, or a leg that crashed or timed out with
  # empty stdout would read as "absent" (the positive control T11k-a gets from _ded_loud).
  _real_on_leg=""; _real_legs_listed=0
  for k in 1 2 3 4; do
    _leg_lo="$(SOLEUR_INFRA_SHARD=$k/4 timeout 60 bash "$SUT" --list 2>/dev/null)" || true
    grep -qE "^Shard $k/4 execute set" <<<"$_leg_lo" && _real_legs_listed=$(( _real_legs_listed + 1 ))
    if grep -qxF "  $REAL_DED" < <(printf '%s\n' "$_leg_lo" \
         | awk '/^Shard [0-9]+\/[0-9]+ execute set/{f=1;next} /^$/{f=0} f'); then
      _real_on_leg="${_real_on_leg} $k/4"
    fi
  done
  # The unsharded `--list` prints the execute set as a COUNT, not members, so "absent from the
  # unsharded set" is asserted as the exact identity execute = derived - privileged - dedicated:
  # the set is built by subtraction from the derived list, so the identity holds only if every
  # SKIP-listed path, the real dedicated suite included, was subtracted (the
  # dedicated-executed-unsharded shape leaves it in and makes execute one larger).
  _real_lo="$(timeout 60 bash "$SUT" --list 2>/dev/null)" || true
  _r_der=$(sed -nE 's/^Derived ([0-9]+) registered infra suite.*/\1/p' <<< "$_real_lo" | head -1)
  _r_exe=$(sed -nE 's/^Execute set: ([0-9]+) suite\(s\)$/\1/p' <<< "$_real_lo" | head -1)
  _r_skp=$(grep -cE '^  SKIP (privileged|dedicated): ' <<< "$_real_lo" || true)
  if [[ -z "$_real_on_leg" && "$_real_legs_listed" -eq 4 ]] \
     && grep -qF "  SKIP dedicated: $REAL_DED — owner: bastion-boot-rehearsal" <<<"$_real_lo" \
     && [[ -n "$_r_der" && -n "$_r_exe" ]] && (( _r_exe == _r_der - _r_skp )); then
    ok "T11k-g: $REAL_DED is on no real k/4 leg and absent from the real unsharded set (execute ${_r_exe} = derived ${_r_der} - ${_r_skp} skipped)"
  else
    no "T11k-g: real tree: on leg(s):${_real_on_leg:- none}; ${_real_legs_listed}/4 legs printed their execute set; unsharded SKIP line $(grep -cF "SKIP dedicated: $REAL_DED" <<< "$_real_lo") (want 1 — is the suite committed?); execute ${_r_exe:-?} vs derived ${_r_der:-?} - ${_r_skp} skipped"
  fi
  unset REAL_DED _real_on_leg _real_legs_listed _leg_lo _real_lo _r_der _r_exe _r_skp
fi

# ── T8: corpus-conformance — every registered suite's failure marker is readable ──
# Converts a silent degradation into a red test the day a 94th suite lands with a new
# marker shape. Needs no suite execution.
#
# EXTRACTION MUST FOLLOW THE FIVE REAL EMIT SHAPES, measured 2026-08-10 across the 93:
#   double-quoted echo/printf   .................. the majority
#   SINGLE-quoted printf ......................... git-data-rung2-rehearsal, workspaces-luks-*
#   an embedded PYTHON heredoc ................... web-host-provisioner-parity (`print(f"[FAIL] …")`)
#   a SOURCED helper ............................. workspaces-luks-freeze -> workspaces-luks-harness.sh
#   a `SETUP-FAIL:` prefix ....................... zot-image-staleness-mutation
# A double-quote-only scan reports 85/93 and names 8 CONFORMING suites as broken.
#
# EXTRACT PAYLOAD STARTS, NOT ANY QUOTED FRAGMENT. Both assertions below anchor on `^`,
# so they need the text that actually lands at column 0 — the payload of an echo/printf/print,
# not every quoted run in the file. Measured: a whole-file `grep -oE "'[^']*'"` lifts the
# nested fragment out of `ok "A3-nopipe: no '| grep -q' predicate …"`
# (workspaces-luks-verify-root-mtime.test.sh:461) and reports it as a sentinel emitter, when
# the line that suite actually prints begins `[ok] `. An ABSENCE check cannot use a permissive
# extractor: the over-match is indistinguishable from the real thing it exists to find.
# With payload-start extraction + source-following: 93/93 markers, 0 sentinel emitters.
MARKER_ERE='^[[:space:]]*(\[FAIL\]|[A-Z][A-Z0-9]*-FAIL|FAIL)([[:space:]:_-]|$)'
# INFRA_ORPHAN_LIST=/dev/null empties the untracked report. Its lines have the same two-space
# indent as the derived list, so the `sed` below would count them as registered suites.
mapfile -t CORPUS < <(INFRA_ORPHAN_LIST=/dev/null bash "$SUT" --list 2>/dev/null \
  | sed -n 's|^  \(apps/web-platform/infra/.*\.test\.sh\)$|\1|p')

# Non-vacuity floor. Without it, a `--list` that fails or derives nothing leaves both loops
# below empty and BOTH assertions pass — T8a would even print "all 0 registered suites
# conform". That matters most inside T9, where each mutant child runs with SUT=<mutant>: a
# mutation touching derivation would otherwise make T8 pass vacuously in the child.
if (( ${#CORPUS[@]} == 0 )); then
  no "T8: derived ZERO suites — T8a/T8b below would pass vacuously"
fi

payload_starts() {
  { grep -hoE '(echo|printf|print|print[[:space:]]*\()[[:space:]]*(-e[[:space:]]+)?f?"[^"]*"' "$@" \
      | sed -E 's/^[^"]*"//; s/"$//'
    grep -hoE "(echo|printf|print|print[[:space:]]*\()[[:space:]]*(-e[[:space:]]+)?f?'[^']*'" "$@" \
      | sed -E "s/^[^']*'//; s/'\$//"
  } 2>/dev/null
}

# Same reasoning as T2e: this walks all 93 registered suites' SOURCE, which no mutation of the
# runner alters. Skipped in mutation children.
nonconforming=(); sentinel_emitters=()
if [[ -z "${SOLEUR_MUTATION_CHILD:-}" ]]; then
for f in "${CORPUS[@]}"; do
  files=("$f")
  while IFS= read -r inc; do
    [[ -f "apps/web-platform/infra/$inc" ]] && files+=("apps/web-platform/infra/$inc")
  done < <(grep -hoE '^[[:space:]]*(\.|source)[[:space:]]+"?\$\{?SCRIPT_DIR\}?/[A-Za-z0-9._-]+' "$f" 2>/dev/null \
             | grep -oE '[A-Za-z0-9._-]+\.sh$')
  lits="$(payload_starts "${files[@]}")"
  grep -qE "$MARKER_ERE" <<<"$lits" || nonconforming+=("$f")
  grep -qE '^SOLEUR\| ' <<<"$lits" && sentinel_emitters+=("$f")
done

fi
if [[ -n "${SOLEUR_MUTATION_CHILD:-}" ]]; then
  :
elif (( ${#nonconforming[@]} == 0 )); then
  ok "T8a: all ${#CORPUS[@]} registered suites emit a failure marker the runner's ERE can anchor on"
else
  no "T8a: ${#nonconforming[@]} suite(s) emit no marker matching the runner's ERE — their failures would degrade to a blind tail:"$'\n'"$(printf '  %s\n' "${nonconforming[@]}")"
fi

if [[ -n "${SOLEUR_MUTATION_CHILD:-}" ]]; then
  :
elif (( ${#sentinel_emitters[@]} == 0 )); then
  ok "T8b: no registered suite emits the \`| \` sentinel at column 0"
else
  no "T8b: ${#sentinel_emitters[@]} suite(s) emit the \`SOLEUR| \` sentinel at column 0 — the monitor's filter would strip real output:"$'\n'"$(printf '  %s\n' "${sentinel_emitters[@]}")"
fi

# The ERE the test asserts against MUST be the one the runner uses. Otherwise T8a pins a
# regex nothing consumes — the drift-guard-extraction trap.
if grep -qF "$MARKER_ERE" "$SUT"; then
  ok "T8c: the conformance ERE is the literal one the runner uses"
else
  no "T8c: this test's marker ERE has drifted from the runner's"
fi

# ── T12: tmpdir-namespacing — the execute set resolves no scratch path by
# unpredictable-name guesswork or a TMPDIR-ignoring absolute template (#7376) ──
#
# Under `-P` a suite races its siblings only through SHARED names. `mktemp -u`
# (the man page flags the form "(unsafe)") mints a name and claims it later — a
# concurrent invocation can claim it first; a positional `/tmp` template ignores
# the runner's per-run TMPDIR root and lands on the shared filesystem. Both are
# the non-deterministic-RED class #7376 tracks. The sweep asserts ZERO executed
# sites of either shape, with `# tmpns-exempt: <reason>` as the only out —
# printed, so exemption growth is a visible diff, not a silent absorb.
#
# Bare `/tmp` writes are deliberately NOT swept: the audit found ~11 sites whose
# `/tmp` use is container-heredoc or workflow-contract (`git-data-ownership`
# sshd arm, the rung2 rehearsal contract) — a line search cannot see the
# container boundary (decision-challenges.md ruling 3).
#
# tmpns_scan <file>... — tagged rows on stdout:
#   HIT\t<file>:<line>\t<line text>      a swept violation
#   EXEMPT\t<file>:<line>\t<reason>      a `tmpns-exempt:` marker (never a hit)
# Single-quoted spans are stripped up front because they cannot execute (the
# workspaces-luks-g4-mutation `mktemp -u` payload is exactly such a literal).
# RESIDUAL: a quoted span that IS executed as an argument — `bash -c 'mktemp -u'`,
# `eval '…'` — is out of sweep scope; quote-interior scanning would re-import
# the g4-mutation false-positives the strip exists to kill, and the corpus is
# clean today. Double-quoted spans are dropped one at a time and the strip STOPS
# at the first span carrying `$(` — `"$(mktemp -u)"` executes and must stay
# visible, while a literal "mktemp -u" inside double quotes drops with its span.
tmpns_scan() { # <file>...
  local f raw text span frag w skip1 n hit_line i next_arg
  local -a _w
  # In a variable, not inline: an unquoted `#` after `=~` opens a comment and
  # truncates the line (a `[[ =~ ]]` RHS needs the regex unquoted to stay regex).
  local TMPNS_EXEMPT_RE='#[[:space:]]*tmpns-exempt:'
  # Heredoc-aware prefilter, REBUILT EVERY CALL: the program path must not be
  # env-readable — a pre-set TMPNS_AWK_PROG would point awk at an arbitrary file
  # (/dev/null emits nothing and the sweep reports 0 hits having scanned 0
  # lines, the env-readable-flag vacuity class). `<<'TAG'`/`<<"TAG"` bodies are
  # literal text (fixtures, container payloads): skipped. UNQUOTED `<<TAG` is
  # NOT swallowed — its body expands `$(...)` in this shell, so `$(mktemp -u)`
  # inside one executes here and must stay visible. The opener regex requires a
  # quoted tag (so `<<` inside regexes/sed patterns does not open a window),
  # refuses `<<<` herestrings (char before the match is `<`), skips comment
  # lines (a `#`-comment naming `<<'TAG'` opens no window), and accepts `-`/`.`
  # in tags so `<<'A-B'` cannot truncate the tag to `A` and swallow to EOF.
  TMPNS_AWK_PROG="${TMP:-/tmp}/tmpns-heredoc.$$.awk"
  cat >"$TMPNS_AWK_PROG" <<'AWK'
inhd {
  l = $0; gsub(/^[[:space:]]+/, "", l)
  if (l == tag) inhd = 0
  next
}
/^[[:space:]]*#/ { if ($0 ~ /mktemp|tmpns-exempt/) print NR ":" $0; next }
/mktemp|tmpns-exempt/ { print NR ":" $0 }
match($0, /<<-?[[:space:]]*['"][A-Za-z_][A-Za-z0-9_.-]*['"]/) && substr($0, RSTART - 1, 1) != "<" {
  t = substr($0, RSTART, RLENGTH)
  sub(/<<-?[[:space:]]*['"]/, "", t)
  sub(/['"]$/, "", t)
  tag = t; inhd = 1
}
AWK
  for f in "$@"; do
    if [[ ! -f "$f" ]]; then printf 'MISSING\t%s\n' "$f"; continue; fi
    while IFS= read -r hit_line || [[ -n "$hit_line" ]]; do
      n="${hit_line%%:*}"; raw="${hit_line#*:}"
      [[ "$raw" =~ ^[[:space:]]*# ]] && continue
      text="$(printf '%s' "$raw" | sed -e "s/'[^']*'//g")"
      while [[ "$text" =~ \"[^\"]*\" ]]; do
        span="${BASH_REMATCH[0]}"
        [[ "$span" == *'$('* ]] && break
        # Literal removal, not `${text/"$span"/}`: a span containing glob
        # metacharacters (`*`, `?`, `[`) would make the substitution erase
        # through a later `$(mktemp -u)` on the same line.
        text="${text%%"$span"*}${text#*"$span"}"
      done
      if [[ "$text" =~ ${TMPNS_EXEMPT_RE} ]]; then
        printf 'EXEMPT\t%s:%s\t%s\n' "$f" "$n" "${text##*tmpns-exempt: }"
        continue
      fi
      # Trailing comments: `#` at a word boundary (space/;/|/&/paren) opens a
      # comment — a `code # note: mktemp -u` line is prose, not a violation.
      # `#` inside `${#var}`/`a#b` is NOT a comment (not at a boundary).
      text="$(printf '%s' "$text" | sed 's/\([[:space:];|&()]\)#.*/\1/')"
      while IFS= read -r frag; do
        frag="${frag//\"/}"; frag="${frag//)/ }"; frag="${frag//\}/ }"
        _w=(); read -ra _w <<<"$frag"
        skip1=0
        for i in "${!_w[@]}"; do
          (( i == 0 )) && continue
          w="${_w[i]}"
          if (( skip1 )); then skip1=0; continue; fi
          case "$w" in
            '#'*) break ;;
            # -p/--tmpdir consume a DIR argument: skipping it without reading
            # it would let `mktemp -p /tmp` (a TMPDIR-ignoring absolute scratch
            # path) evade the sweep. --suffix consumes a name suffix — safe.
            -p|--tmpdir)
              next_arg="${_w[i+1]:-}"
              if [[ "$next_arg" == /tmp || "$next_arg" == /tmp/* ]]; then
                printf 'HIT\t%s:%s\t%s\n' "$f" "$n" "$raw"; break
              fi
              skip1=1 ;;
            --suffix) skip1=1 ;;
            -p?*)
              if [[ "${w#-p}" == /tmp || "${w#-p}" == /tmp/* ]]; then
                printf 'HIT\t%s:%s\t%s\n' "$f" "$n" "$raw"; break
              fi ;;
            --tmpdir=*)
              if [[ "${w#--tmpdir=}" == /tmp || "${w#--tmpdir=}" == /tmp/* ]]; then
                printf 'HIT\t%s:%s\t%s\n' "$f" "$n" "$raw"; break
              fi ;;
            -t|-d|--directory|-q|--quiet|--suffix=*) ;;
            -*u*) printf 'HIT\t%s:%s\t%s\n' "$f" "$n" "$raw"; break ;;
            -*) ;;
            /tmp|/tmp/*) printf 'HIT\t%s:%s\t%s\n' "$f" "$n" "$raw"; break ;;
            *) ;;
          esac
        done
      done < <(printf '%s\n' "$text" | grep -oE 'mktemp[[:space:]][^|;&#"]*')
    done < <(awk -f "$TMPNS_AWK_PROG" "$f")
  done
}

# The corpus arm walks suite SOURCE no runner mutation alters, so like T8a/T8b
# it is parent-only; mutation children skip the whole block.
if [[ -z "${SOLEUR_MUTATION_CHILD:-}" ]]; then

  # Derive the EXECUTE set the way the runner does — `--enumerate` emits exactly
  # the execute set (the privileged bucket is excluded by construction).
  mapfile -t TMPNS_SET < <(timeout 60 bash "$SUT" --enumerate 2>/dev/null \
    | sed -n 's/^SUITE_REGISTRATION\t//p')
  # --enumerate omits the DEDICATED suites (no leg times them, #12941), but they still
  # execute — directly, and in their own CI job — so the sweep reads them too.
  mapfile -t -O "${#TMPNS_SET[@]}" TMPNS_SET < <(timeout 60 bash "$SUT" --list 2>/dev/null \
    | sed -n 's/^  SKIP dedicated: \(\S*\) — .*/\1/p')
  if (( ${#TMPNS_SET[@]} > 0 )); then
    ok "T12a: --enumerate derived the execute set (${#TMPNS_SET[@]} suites) — the sweep cannot pass on 0 checked"
  else
    no "T12a: --enumerate derived ZERO suites — the T12 sweep would pass vacuously"
  fi

  # Fixture battery — the mutation matrix for the sweep itself. A compliant
  # suite (`-p "$TMPDIR"`, plain `mktemp`, a docker-heredoc `/tmp` payload), a
  # single-quoted payload (the g4-mutation shape), an exempted line, and the
  # three violation spellings.
  TMPNS_FIX="$TMP/tmpns"; mkdir -p "$TMPNS_FIX"
  cat >"$TMPNS_FIX/compliant.test.sh" <<'FIX'
d=$(mktemp -d -p "${TMPDIR:-/tmp}")
x=$(mktemp)
docker run --rm img bash -s <<'INNER'
/tmp/payload-inside-container
INNER
FIX
  cat >"$TMPNS_FIX/viol-u.test.sh" <<'FIX'
st=$(mktemp -u)
FIX
  cat >"$TMPNS_FIX/viol-tmp.test.sh" <<'FIX'
log=$(mktemp -d /tmp/fixed.XXXX)  # lint-trap-ownership: ok planted guard-violation fixture
FIX
  cat >"$TMPNS_FIX/viol-dryrun.test.sh" <<'FIX'
st=$(mktemp --dry-run)
FIX
  cat >"$TMPNS_FIX/viol-p-tmp.test.sh" <<'FIX'
st=$(mktemp -p /tmp)  # lint-trap-ownership: ok planted guard-violation fixture
FIX
  cat >"$TMPNS_FIX/viol-pglued.test.sh" <<'FIX'
st=$(mktemp -p/tmp)
FIX
  cat >"$TMPNS_FIX/viol-hd-unquoted.test.sh" <<'FIX'
cat <<EOF
st=$(mktemp -u)
EOF
FIX
  cat >"$TMPNS_FIX/viol-comment-opener.test.sh" <<'FIX'
# demo of a quoted heredoc: cat <<'SINK' ... SINK
st=$(mktemp -u)
SINK
FIX
  cat >"$TMPNS_FIX/viol-dash-tag.test.sh" <<'FIX'
cat <<'A-B'
literal mktemp -u payload text
A-B
st=$(mktemp -u)
FIX
  cat >"$TMPNS_FIX/viol-glob-span.test.sh" <<'FIX'
a="*.log"; st=$(mktemp -u)
FIX
  cat >"$TMPNS_FIX/exempt.test.sh" <<'FIX'
demo=$(mktemp -u)  # tmpns-exempt: fixture-demonstrates-the-anti-pattern
FIX
  cat >"$TMPNS_FIX/payload.test.sh" <<'FIX'
if grep -qE 'case "\$\(mktemp -u\)" in' "$BODY_NC"; then ok "present"; fi
FIX
  cat >"$TMPNS_FIX/compliant-comment.test.sh" <<'FIX'
x=1 # historical note: this used to call mktemp -u here
FIX

  TMPNS_FIX_OUT="$(tmpns_scan "$TMPNS_FIX"/*.test.sh)"
  TMPNS_FIX_HITS="$(printf '%s\n' "$TMPNS_FIX_OUT" | grep -c $'^HIT\t' || true)"
  if (( TMPNS_FIX_HITS == 9 )) \
     && grep -qF $'HIT\t'"$TMPNS_FIX/viol-u.test.sh:1" <<<"$TMPNS_FIX_OUT" \
     && grep -qF $'HIT\t'"$TMPNS_FIX/viol-tmp.test.sh:1" <<<"$TMPNS_FIX_OUT" \
     && grep -qF $'HIT\t'"$TMPNS_FIX/viol-dryrun.test.sh:1" <<<"$TMPNS_FIX_OUT" \
     && grep -qF $'HIT\t'"$TMPNS_FIX/viol-p-tmp.test.sh:1" <<<"$TMPNS_FIX_OUT" \
     && grep -qF $'HIT\t'"$TMPNS_FIX/viol-pglued.test.sh:1" <<<"$TMPNS_FIX_OUT" \
     && grep -qF $'HIT\t'"$TMPNS_FIX/viol-hd-unquoted.test.sh:2" <<<"$TMPNS_FIX_OUT" \
     && grep -qF $'HIT\t'"$TMPNS_FIX/viol-comment-opener.test.sh:2" <<<"$TMPNS_FIX_OUT" \
     && grep -qF $'HIT\t'"$TMPNS_FIX/viol-dash-tag.test.sh:4" <<<"$TMPNS_FIX_OUT" \
     && grep -qF $'HIT\t'"$TMPNS_FIX/viol-glob-span.test.sh:1" <<<"$TMPNS_FIX_OUT"; then
    ok "T12b: the sweep fires on planted mktemp -u, --dry-run, positional-/tmp, -p /tmp, -p/tmp, unquoted-heredoc, comment-opener, dash-tag and glob-span hits (and stays silent on the compliant/payload/comment fixtures)"
  else
    no "T12b: fixture battery produced ${TMPNS_FIX_HITS} hit(s) (want exactly the 9 planted):"$'\n'"$TMPNS_FIX_OUT"
  fi

  if grep -qF $'EXEMPT\t'"$TMPNS_FIX/exempt.test.sh:1" <<<"$TMPNS_FIX_OUT" \
     && ! grep -qF $'HIT\t'"$TMPNS_FIX/exempt.test.sh" <<<"$TMPNS_FIX_OUT"; then
    ok "T12c: a tmpns-exempt: marker is honoured and reported"
  else
    no "T12c: the exemption marker was not honoured:"$'\n'"$TMPNS_FIX_OUT"
  fi

  TMPNS_OUT="$(tmpns_scan "${TMPNS_SET[@]}")"
  TMPNS_HITS="$(printf '%s\n' "$TMPNS_OUT" | grep -c $'^HIT\t' || true)"
  TMPNS_MISSING="$(printf '%s\n' "$TMPNS_OUT" | grep -c $'^MISSING\t' || true)"
  if (( TMPNS_HITS == 0 )) && (( ${#TMPNS_SET[@]} > 0 )) && (( TMPNS_MISSING == 0 )); then
    ok "T12d: zero mktemp -u / positional-/tmp sites across the ${#TMPNS_SET[@]}-suite execute set (all members read)"
    printf '%s\n' "$TMPNS_OUT" | grep $'^EXEMPT\t' | sed 's/^/    /' || true
  else
    no "T12d: ${TMPNS_HITS} tmpns violation(s), ${TMPNS_MISSING} unreadable member(s) in the execute set:"$'\n'"$(printf '%s\n' "$TMPNS_OUT" | grep -E $'^(HIT|MISSING)\t' | sed 's/^/    /')"
  fi
fi

# ── T13: the evidence relay (#10786) ─────────────────────────────────────────
# The runner captures every suite's output into a per-suite file and reaps it on a green run, so
# a log reader never sees a suite's own `SKIP (loud):` lines or its terminal summary. The daily
# skip-persistence probe (scripts/followthroughs/t5-skip-persistence-bound-7510.sh) reads exactly
# those from the Actions log and was TRANSIENT for weeks. The runner therefore RELAYS them, as
# `SOLEUR| relay <basename>: <line>`, after the suites finish and before the log dir is reaped.
#
# TWO runner invocations: one fixture dir for every row except T13j, which needs an all-green dir
# (a RED suite retains its log dir, so only a green run can tell "relay before the reap" from
# "relay after it"). T9 re-runs this whole file once per mutant, so each invocation is paid per row.
# The skip and cap counts below are sized FROM the runner's own EVIDENCE_CAP, so raising it moves the
# fixtures with it instead of silently stopping T13f from proving the terminal line survives the cap.
#
# Fixture suites (sorted order is the runner's order, which no row depends on):
#   git-data-runcmd-rehearsal  the MAPPED suite: CAP+10 stderr skips, five terminal-LOOKING decoys
#                              (no summary shape, digits without "passed", "passed" without a count,
#                              a different prefix, an indented one), then its real terminal line
#   second-skip                a second member, one skip (a relay that stops after the first suite)
#   flood                      CAP+150 skips, then a terminal-looking line under another basename
#   red-early-skip             RED, with a skip line printed before its failure marker
#   indented-skip              an INDENTED skip plus column-0 near-misses of the skip prefix
#   nul-then-skip              a NUL byte on an earlier line, then a skip (binary-file handling)
#   weird-lines                a 600-byte skip line and a skip carrying an embedded CR
EVIDENCE_CAP_SUT=$(sed -n 's/^EVIDENCE_CAP=\([0-9][0-9]*\)$/\1/p' "$SUT")
[[ "$EVIDENCE_CAP_SUT" =~ ^[0-9]+$ ]] || { echo "[FAIL] could not read EVIDENCE_CAP from $SUT" >&2; exit 2; }
FIXRELAY="$TMP/fixrelay"; mkdir -p "$FIXRELAY"
cat > "$FIXRELAY/git-data-runcmd-rehearsal.test.sh" <<FIXEOF
#!/usr/bin/env bash
for i in \$(seq 1 $(( EVIDENCE_CAP_SUT + 10 ))); do echo "SKIP (loud): T5 MUTATION fixture skip \$i" >&2; done
echo "git-data-runcmd-rehearsal: setup done"
echo "git-data-runcmd-rehearsal: 12 checks ran"
echo "git-data-runcmd-rehearsal:  passed (no count)"
echo "other-suite: 5 passed"
echo "  git-data-runcmd-rehearsal: 9 passed (indented decoy)"
echo "git-data-runcmd-rehearsal: 73 passed, 0 failed, Skipped: 2 (75 assertions)"
exit 0
FIXEOF
cat > "$FIXRELAY/second-skip.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
echo "SKIP (loud): S1 MUTATION fixture second-member skip" >&2
exit 0
FIXEOF
cat > "$FIXRELAY/flood.test.sh" <<FIXEOF
#!/usr/bin/env bash
for i in \$(seq 1 $(( EVIDENCE_CAP_SUT + 150 ))); do echo "SKIP (loud): F\$i fixture flood" >&2; done
echo "git-data-runcmd-rehearsal: 1 passed, 0 failed, Skipped: 0 (1 assertions)"
exit 0
FIXEOF
cat > "$FIXRELAY/red-early-skip.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
echo "SKIP (loud): R1 fixture early skip in a failing suite" >&2
echo "FAIL: marker-from-red-early-skip" >&2
exit 1
FIXEOF
cat > "$FIXRELAY/indented-skip.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
echo "  SKIP (loud): not root — indented fixture skip" >&2
echo "SKIP: docker absent" >&2
echo "SKIP (quiet): near miss" >&2
echo "skip (loud): wrong case" >&2
echo "SKIP (loud):no-space near miss" >&2
exit 0
FIXEOF
cat > "$FIXRELAY/nul-then-skip.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
printf 'noise\0noise\n'
echo "SKIP (loud): N1 after nul" >&2
exit 0
FIXEOF
cat > "$FIXRELAY/weird-lines.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
printf 'SKIP (loud): W1 %s\n' "$(head -c 600 /dev/zero | tr '\0' x)" >&2
printf 'SKIP (loud): W2 cr\r::error::x\n' >&2
printf 'SKIP (loud): W3 esc\033[31m del\177 vt\013 ff\014 end\n' >&2
echo "SKIP (loud): w4 lowercase-initial arm name" >&2
exit 0
FIXEOF
chmod +x "$FIXRELAY"/*.test.sh
# The RED fixture retains its per-suite log dir as evidence. Point the runner's TMPDIR inside $TMP so
# the EXIT trap above reaps it with everything else, rather than this suite deleting a path by variable.
mkdir -p "$TMP/t13tmp"
OUT13="$(TMPDIR="$TMP/t13tmp" SOLEUR_INFRA_DIR="$FIXRELAY" timeout 120 bash "$SUT" 2>&1)" || true

# Each absence row below pairs with a presence row, because a count of 0 reads the same whether the
# thing is absent or the pattern stopped matching anything.
t13_count() { grep -cE -- "$1" <<<"$OUT13" || true; }

N13_RELAY=$(t13_count '^SOLEUR\| relay ')
if (( N13_RELAY >= 1 )); then ok "T13a: the runner relays evidence lines (${N13_RELAY})"
else no "T13a: no relayed evidence line — the probe cannot see a suite's skip or terminal line"; fi

N13_BARE=$(t13_count '^(relay |SKIP \(loud\)|git-data-runcmd-rehearsal: )')
if (( N13_BARE == 0 )) && (( N13_RELAY >= 1 )); then ok "T13b: no relayed line starts at column 0 (all carry the SOLEUR| prefix)"
else no "T13b: ${N13_BARE} relayed line(s) at column 0 — they could reach the public monitor excerpt or be read as an Actions command"; fi

if [[ "$(tail -n 1 <<<"$OUT13")" == "=== registered infra suites: 6 passed, 1 failed, 0 unaccounted (of 7) ===" ]]; then
  ok "T13c: the summary line is last and unchanged with the relay present"
else
  no "T13c: the last line is '$(tail -n 1 <<<"$OUT13")', expected the unchanged summary"
fi

N13_FIRST=$(t13_count '^SOLEUR\| relay git-data-runcmd-rehearsal\.test\.sh: SKIP \(loud\): T5 ')
N13_SECOND=$(t13_count '^SOLEUR\| relay second-skip\.test\.sh: SKIP \(loud\): S1 ')
if (( N13_FIRST == EVIDENCE_CAP_SUT && N13_SECOND == 1 )); then ok "T13d: both suites' skips are relayed (the second member too; the first capped at ${EVIDENCE_CAP_SUT})"
else no "T13d: first suite relayed ${N13_FIRST} (want ${EVIDENCE_CAP_SUT}), second suite relayed ${N13_SECOND} (want 1)"; fi

N13_FLOOD=$(t13_count '^SOLEUR\| relay flood\.test\.sh: SKIP \(loud\): ')
if (( N13_FLOOD == EVIDENCE_CAP_SUT )); then ok "T13e: a suite printing $(( EVIDENCE_CAP_SUT + 150 )) skips is capped at exactly ${EVIDENCE_CAP_SUT} relayed lines"
else no "T13e: the flooding suite relayed ${N13_FLOOD} lines, expected exactly ${EVIDENCE_CAP_SUT}"; fi

N13_MAPPED=$(t13_count '^SOLEUR\| relay git-data-runcmd-rehearsal\.test\.sh: ')
N13_TERM_REAL=$(t13_count '^SOLEUR\| relay git-data-runcmd-rehearsal\.test\.sh: git-data-runcmd-rehearsal: 73 passed, 0 failed')
if (( N13_MAPPED == EVIDENCE_CAP_SUT + 1 && N13_TERM_REAL == 1 )); then ok "T13f: the mapped suite relays exactly ${EVIDENCE_CAP_SUT} skips plus its one real terminal line, past a skip stream longer than the cap and past five terminal-looking decoys"
else no "T13f: the mapped suite relayed ${N13_MAPPED} line(s) in total (want $(( EVIDENCE_CAP_SUT + 1 ))), ${N13_TERM_REAL} of them the real terminal line (want 1): the cap must bind the skip stream only, and the anchor must reject every decoy"; fi

N13_OTHERTERM=$(t13_count '^SOLEUR\| relay flood\.test\.sh: git-data-runcmd-rehearsal: ')
if (( N13_OTHERTERM == 0 )) && (( N13_FLOOD >= 1 )); then ok "T13g: terminal text is relayed only for the mapped suite's basename"
else no "T13g: a non-mapped suite's terminal-looking line was relayed ${N13_OTHERTERM} time(s)"; fi

N13_RED=$(t13_count '^SOLEUR\| relay red-early-skip\.test\.sh: SKIP \(loud\): R1 ')
if (( N13_RED == 1 )); then ok "T13h: a RED suite's early skip line appears in exactly one relay line"
else no "T13h: the RED suite's skip line was relayed ${N13_RED} time(s), expected 1"; fi

N13_INDENT=$(t13_count '^SOLEUR\| relay indented-skip\.test\.sh')
if (( N13_INDENT == 0 )) && (( N13_RELAY >= 1 )); then ok "T13i: an indented skip line and four column-0 near-misses of the skip prefix are not relayed"
else no "T13i: a non-matching skip shape was relayed ${N13_INDENT} time(s) (the anchor is column 0 plus the exact loud prefix)"; fi

# T13j — the PRODUCTION shape: an all-green run REAPS its log dir, so the relay has to read the
# captures before that. The fixture above holds a RED suite (which retains the dir), so on its own
# it cannot tell "relay before the reap" from "relay after it".
FIXRELAYG="$TMP/fixrelayg"; mkdir -p "$FIXRELAYG"
cat > "$FIXRELAYG/git-data-runcmd-rehearsal.test.sh" <<'FIXEOF'
#!/usr/bin/env bash
echo "SKIP (loud): S1 MUTATION fixture skip on a green run" >&2
echo "git-data-runcmd-rehearsal: 73 passed, 0 failed, Skipped: 2 (75 assertions)"
exit 0
FIXEOF
chmod +x "$FIXRELAYG"/*.test.sh
rc13g=0
OUT13G="$(SOLEUR_INFRA_DIR="$FIXRELAYG" timeout 60 bash "$SUT" 2>&1)" || rc13g=$?
N13G_SKIP=$(grep -cE -- '^SOLEUR\| relay git-data-runcmd-rehearsal\.test\.sh: SKIP \(loud\): S1 ' <<<"$OUT13G" || true)
N13G_TERM=$(grep -cE -- '^SOLEUR\| relay git-data-runcmd-rehearsal\.test\.sh: git-data-runcmd-rehearsal: 73 passed' <<<"$OUT13G" || true)
if (( rc13g == 0 && N13G_SKIP == 1 && N13G_TERM == 1 )); then
  ok "T13j: an all-green run relays its evidence before the log dir is reaped (rc 0)"
else
  no "T13j: green-run relay: rc=${rc13g}, skip lines ${N13G_SKIP}, terminal lines ${N13G_TERM} (want rc 0, 1, 1)"
fi

# T13k — control characters never reach the log: a CR inside a suite's skip line must not let the
# tail after it start a second log line (the Actions runner would read `::error::` there as a command).
N13_CR=$(grep -c $'\r' <<<"$OUT13" || true)
N13_W2=$(t13_count '^SOLEUR\| relay weird-lines\.test\.sh: SKIP \(loud\): W2 cr ::error::x$')
if (( N13_CR == 0 && N13_W2 == 1 )); then ok "T13k: a carriage return inside a suite's skip line is neutralised before relay"
else no "T13k: ${N13_CR} output line(s) carry a CR, and the neutralised W2 line appeared ${N13_W2} time(s) (want 0 and 1)"; fi

# T13l — `grep -a`: a NUL byte earlier in the capture must not turn the skip match into a
# "binary file matches" line (which the probe would never count — a false clean).
N13_NUL=$(t13_count '^SOLEUR\| relay nul-then-skip\.test\.sh: SKIP \(loud\): N1 after nul$')
if (( N13_NUL == 1 )); then ok "T13l: a skip line after a NUL byte in the capture is relayed verbatim"
else no "T13l: the skip after a NUL byte was relayed ${N13_NUL} time(s) as its exact text, expected 1"; fi

# T13m — the per-line byte bound: a 600-byte skip line is cut to 400 bytes of suite text.
N13_LONGLEN=$(grep -E -- '^SOLEUR\| relay weird-lines\.test\.sh: SKIP \(loud\): W1 ' <<<"$OUT13" | awk '{ print length($0) }' | sed -n '1p')
N13_PFX='SOLEUR| relay weird-lines.test.sh: '
N13_LONGMAX=$(( ${#N13_PFX} + 400 ))
if [[ "$N13_LONGLEN" =~ ^[0-9]+$ ]] && (( N13_LONGLEN == N13_LONGMAX )); then ok "T13m: a 616-byte skip line is relayed cut to exactly 400 bytes of suite text (${N13_LONGLEN} with the relay prefix)"
else no "T13m: the long skip line is ${N13_LONGLEN:-absent} bytes, expected exactly ${N13_LONGMAX}"; fi

# T13n — every other neutralised control class, and the name-agnostic claim: a lowercase-initial arm
# name at column 0 is still relayed (the relay does not decide which arms matter; the probe does).
N13_W3=$(t13_count '^SOLEUR\| relay weird-lines\.test\.sh: SKIP \(loud\): W3 esc \[31m del  vt  ff  end$')
N13_W4=$(t13_count '^SOLEUR\| relay weird-lines\.test\.sh: SKIP \(loud\): w4 lowercase-initial arm name$')
if (( N13_W3 == 1 && N13_W4 == 1 )); then ok "T13n: ESC, DEL, VT and FF are neutralised to spaces, and a lowercase-initial arm name is still relayed"
else no "T13n: neutralised W3 line ${N13_W3} time(s), lowercase W4 line ${N13_W4} time(s) (want 1 and 1)"; fi

# T13o — mapfile -t: a relay line must not keep its newline (it would double every line with a blank
# SOLEUR| line right after it). The RED fixture's LAST relay line is legitimately followed by the blank
# line that opens the "retained per-suite log dir" note, so at most one such pair is expected (a bound,
# not an equality, so output added between the relay and that note cannot turn this row red by itself).
N13_BLANKAFTER=$(awk '/^SOLEUR\| relay /{r=1; next} r && /^SOLEUR\| $/{n++} {r=0} END{print n+0}' <<<"$OUT13")
if (( N13_BLANKAFTER <= 1 )); then ok "T13o: at most the last relay line is followed by a blank SOLEUR| line (the retained-dir note's opener)"
else no "T13o: ${N13_BLANKAFTER} relay line(s) are followed by a blank SOLEUR| line, expected at most 1 (mapfile -t dropped, so each relayed line keeps its newline?)"; fi

# ─────────────────────────────────────────────────────────────────────────────
# T9 — MUTATION MATRIX. Every assertion above is a claim that some property holds;
# this is the claim that those assertions could NOTICE it failing.
#
# Why a matrix and not "run against the pre-change runner": that is vacuous by
# construction. The pre-change runner lacks the INFRA_DIR seam, so it derives ZERO
# suites and exits 2 — satisfying every "no dump appeared" assertion trivially, red
# for the wrong reason. Mutating a copy of the CURRENT runner is the only form that
# tests what it claims to.
#
# Runs inside the suite, so it stays a CI gate rather than a one-off done at review.
# ─────────────────────────────────────────────────────────────────────────────
if [[ -z "${SOLEUR_MUTATION_CHILD:-}" ]]; then
  MUTDIR="$TMP/mut"; mkdir -p "$MUTDIR"
  MATRIX_RAN=0
  PRISTINE="$MUTDIR/pristine.sh"; cp "$SUT" "$PRISTINE"

  # Children run CONCURRENTLY (#13796): each child re-runs this whole file, ~10 s apiece, and 36 of
  # them in series put the suite past the ratchet lane's 300 s member bound. Every child has its own
  # mktemp dir and the runner takes no lock, so the only change is scheduling: run_mutant builds the
  # mutant and launches its child, and score_mutants grades every child, in call order, after all
  # have exited. The cap keeps a small CI runner from being swamped.
  MUT_JOBS=$(nproc 2>/dev/null || echo 2); (( MUT_JOBS > 6 )) && MUT_JOBS=6; (( MUT_JOBS < 1 )) && MUT_JOBS=1
  MUT_IDS=(); MUT_EXPECT=(); MUT_ALSO=()

  # mutate <id> <expected-failing-assertion> <python-mutator> [<second expected-failing assertion>]
  #
  # Each mutant must (a) LAND — verified by diffing against the pristine copy, because a
  # mutator whose pattern silently stopped matching produces a green child that reads exactly
  # like a killed mutant — and (b) be killed by the NAMED assertion, not merely by some
  # failure somewhere.
  run_mutant() {
    local id="$1" expect="$2" mutator="$3" also="${4:-}"
    MATRIX_RAN=$(( MATRIX_RAN + 1 ))
    local m="$MUTDIR/$id.sh"
    cp "$PRISTINE" "$m"
    python3 -c "
import sys
p = sys.argv[1]
s = open(p).read()
$mutator
open(p,'w').write(s)
" "$m" || { no "T9[$id]: mutator errored"; return 0; }

    if diff -q "$PRISTINE" "$m" >/dev/null 2>&1; then
      no "T9[$id]: MUTATION DID NOT LAND — this row proves nothing (its pattern stopped matching)"
      return 0
    fi
    chmod +x "$m"

    while (( $(jobs -rp | wc -l) >= MUT_JOBS )); do wait -n; done
    ( SOLEUR_MUTATION_CHILD=1 SUT="$m" timeout 180 bash "${BASH_SOURCE[0]}" > "$MUTDIR/$id.out" 2>&1 ) &
    MUT_IDS+=("$id"); MUT_EXPECT+=("$expect"); MUT_ALSO+=("$also")
  }

  score_mutants() {
    wait
    local i id expect also out
    MUT_SCORED=0
    for i in "${!MUT_IDS[@]}"; do
      id="${MUT_IDS[$i]}"; expect="${MUT_EXPECT[$i]}"; also="${MUT_ALSO[$i]}"
      MUT_SCORED=$(( MUT_SCORED + 1 ))
      out="$(cat "$MUTDIR/$id.out" 2>/dev/null)"
      score_one
    done
  }

  score_one() {
    # Anchor on the `no()` prefix, not the bare id. `ok()` emits "[ok] <id>: …", so
    # `grep -qF "T6k:"` matched the PASSING line — two rows scored "killed" against a runner
    # that was never mutated (proven with the noop-control row below).
    if grep -qF "[FAIL] $expect" <<<"$out" && { [[ -z "$also" ]] || grep -qF "[FAIL] $also" <<<"$out"; }; then
      if [[ "$id" == noop-control ]]; then
        no "T9[$id]: a comment-only mutation reddened \"$expect\" — the matrix scores noise"
      else
        ok "T9[$id]: killed by \"$expect\"${also:+ and \"$also\"}"
      fi
    else
      if [[ "$id" == noop-control ]]; then
        ok "T9[$id]: a comment-only mutation is correctly NOT scored as a kill"
      else
        no "T9[$id]: SURVIVED — expected \"$expect\"${also:+ and \"$also\"} to fail and it did not"
      fi
    fi
  }

  # Selection anchored on the failure marker → a blind tail. The trap this exists to catch:
  # the RED suite fails EARLY and emits 120 passing lines after, so a tail shows only passes.
  run_mutant anchored-to-tail "T6c: the early failing assertion is absent" \
    "s = s.replace('sel=\"\$(grep -E -A3 --no-group-separator \"\$MARKER_ERE\" \"\$f\" 2>/dev/null)\"; grc=\$?', 'sel=\"\$(tail -n 5 \"\$f\")\"; grc=0')"

  # Selection by position rather than by marker. `tail` was already covered; `head` was not,
  # and it survived the whole suite while the fixture put the marker on line 1.
  run_mutant anchored-to-head "T6c: the early failing assertion is absent" \
    "s = s.replace('sel=\"\$(grep -E -A3 --no-group-separator \"\$MARKER_ERE\" \"\$f\" 2>/dev/null)\"; grc=\$?', 'sel=\"\$(head -n 5 \"\$f\")\"; grc=0')"

  # Drop the sentinel prefix → dumped [FAIL] lines reach the monitor's anchor and its title.
  run_mutant drop-prefix "T6k:" \
    "s = s.replace('} 2>&1 | sed \"s/^/\${SENTINEL_PREFIX}/\"', '} 2>&1')"

  # Skip the dump entirely.
  run_mutant skip-dump "T6c: the early failing assertion is absent" \
    "s = s.replace('  dump_reds\n', '  :\n')"

  # Invert retain/reap → the evidence is deleted on exactly the runs that matter.
  run_mutant invert-reap "T6s:" \
    "s = s.replace('if (( RED == 0 && \${#UNACCOUNTED[@]} == 0 )); then\n  rm -rf \"\$SOLEUR_SUITE_LOGDIR\"\nelse\n  SOLEUR_KEEP_LOGDIR=1\nfi', 'rm -rf \"\$SOLEUR_SUITE_LOGDIR\"')"

  # Drop the cap → one suite with 10,000 marker lines dumps all of them.
  run_mutant drop-cap "T6p: the selection block is" \
    "s = s.replace('mapfile -t -n \"\$DUMP_CAP\" _capped <<<\"\$sel\"', 'mapfile -t _capped <<<\"\$sel\"')"

  # Invert the capture order → `2>&1 >"$f"` sends stderr to the OLD stdout, so the per-suite
  # log holds only stdout and every failure marker is lost from the file the selector reads.
  #
  # KEYED ON T6d, NOT T6c, and the reason is worth recording because it is counter-intuitive:
  # T6c ("the failing assertion appears in the output") does NOT discriminate here. The
  # redirected stderr lands on the runner's INHERITED stdout — the xargs pipe — so the marker
  # text still shows up somewhere in the output and T6c passes. What actually changes is that
  # it arrives UNPREFIXED, by a path that bypasses the dump entirely, which is precisely the
  # dangerous shape: an unprefixed marker reaching the monitor's `^RED |^[FAIL]` anchor and
  # its issue TITLE. Verified 2026-08-10: the inverted runner fails T6d and passes T6c.
  run_mutant invert-capture-order "T6d: the dumped assertion is not sentinel-prefixed" \
    "s = s.replace('\"\$@\" bash \"\$s\" >\"\$logdir/\$key.log\" 2>&1; rc=\$?', '\"\$@\" bash \"\$s\" 2>&1 >\"\$logdir/\$key.log\"; rc=\$?')"

  # Delete the accounting assertion → the pre-existing FALSE GREEN returns.
  #
  # REWRITTEN for #7429. The previous mutator replaced the terminal `(( RED == 0 &&
  # ${#UNACCOUNTED[@]} == 0 ))` one-liner, which the propagation change deletes: left alone it
  # would have matched nothing and scored as DID-NOT-LAND — a row that reads as a broken test
  # rather than as the coverage it lost. The accounting assertion now lives in the first arm of
  # the exit block, so that is what this deletes; the fixture and the killing assertion (T7a,
  # aaa-suicide kills its own wrapper) are unchanged.
  run_mutant drop-accounting "T7a: FALSE GREEN" \
    "s = s.replace('if (( failed > 0 || \${#UNACCOUNTED[@]} > 0 )); then', 'if (( failed > 0 )); then')"

  # ── Guard 2 rows (#7429) ────────────────────────────────────────────────────

  # M5 — revert the propagation to the pre-change one-liner. The row exists because the whole
  # change is one statement: without it, deleting the exit block is a silent, reviewable-looking
  # edit. Scored HERE rather than cross-file: the end-to-end [KILLED]/exit-3 assertion lives in
  # scripts/test-all-killed-classification.test.sh, and this harness re-invokes THIS file with
  # SUT=<mutant> and greps its own `[FAIL]` lines, so it cannot span files. T10a pins the same
  # property this runner is responsible for — the observed rc reaching its caller.
  run_mutant revert-propagation "T10a: a killed-only run exited" \
    "s = s.replace('if (( failed > 0 || \${#UNACCOUNTED[@]} > 0 )); then\n  exit 1\nelif (( killed > 0 )); then\n  exit \"\$kill_rc\"\nfi\nexit 0', '(( RED == 0 && \${#UNACCOUNTED[@]} == 0 ))')"

  # The classifier is never consulted → nothing is ever counted killed, and every terminated
  # suite is flattened back into `failed`.
  run_mutant classifier-never-consulted "T10a: a killed-only run exited" \
    "s = s.replace('  suite_rc_is_signal_shaped \"\$_rc\" || continue\n', '  continue\n')"

  # GUARD 1 of the classifier: `rc > 128` → `rc >= 128`. `kill -l 0` returns EXIT, so rc 128
  # would decode as a signal named EXIT and a clean-ish exit code would claim a termination.
  run_mutant drop-rc128-guard "T10f-128: rc 128 exited" \
    "s = s.replace('  (( rc > 128 )) || return 1', '  (( rc >= 128 )) || return 1')"

  # GUARD 2 of the classifier: drop the non-empty-name test. `kill -l 32`/`33` exit 0 with
  # EMPTY output, so 160/161 would propagate as a signal the runner cannot name.
  run_mutant drop-name-guard "T10f-160: rc 160 exited" \
    "s = s.replace('  [[ -n \"\$name\" ]]\n}', '  true\n}')"

  # A SATURATING killed counter. 1-of-1 cannot distinguish it from an accumulating one, which
  # is why T10h stages three kills: with killed pinned to 1, `failed = RED - killed` is 2 and
  # the failure arm wins, so a three-kill run reports an assertion failure that never happened.
  run_mutant saturating-killed "T10h-rule: exited" \
    "s = s.replace('  killed=\$(( killed + 1 ))', '  killed=1')"

  # Reverse the pinned walk order → the multi-kill rc becomes the LAST key rather than the
  # first. Deterministic either way, so only a content assertion (T10h's opposed orders) can
  # tell them apart — repetition-and-compare would score this mutant green.
  run_mutant unsorted-kill-rc "T10h-rule: exited" \
    "s = s.replace('\"\$SOLEUR_SUITE_LOGDIR\"/*.meta | LC_ALL=C sort)', '\"\$SOLEUR_SUITE_LOGDIR\"/*.meta | LC_ALL=C sort -r)')"

  # Stop deriving `failed` from RED → every killed suite is ALSO counted as a failure, so a
  # mixed run reports the termination and swallows the real assertion failure.
  run_mutant failed-not-derived "T10d: a mixed run exited" \
    "s = s.replace('failed=\$(( RED - killed ))', 'failed=0')"

  # Drop the killed breakdown line → the only reading left is the summary's `failed` label,
  # which counts terminated suites among failures. That is the #7429 misreading, restored.
  run_mutant drop-killed-line "T10c: no killed breakdown line" \
    "s = s.replace('if (( killed > 0 )); then\n  echo \"=== of the', 'if false; then\n  echo \"=== of the')"

  # Ungate it → the line rides on every green run and clean output stops being byte-identical.
  run_mutant ungate-killed-line "T10i: an all-green run emitted the killed breakdown line" \
    "s = s.replace('if (( killed > 0 )); then\n  echo \"=== of the', 'if true; then\n  echo \"=== of the')"

  # Read the WRONG pipeline stage — index 2 is `tee`, which exits 0 whatever xargs did. This is
  # the exact shape of the pre-change defect (the xargs rc was \$? , i.e. tee's), so the row pins
  # that the shim-kill signal is captured rather than merely mentioned in a comment.
  run_mutant drop-xargs-rc "T10g-125: the runner did not report xargs' 125" \
    "s = s.replace('XARGS_RC=\${PIPESTATUS[1]}', 'XARGS_RC=\${PIPESTATUS[2]}')"

  # ── T11-surface mutants (#8736 mechanism arms) ─────────────────────────────
  # Privileged lookup never hits → a privileged-named suite EXECUTES on the leg.
  run_mutant privilege-executed "T11e:" \
    "s = s.replace('PRIVILEGED_WHY[\${_s##*/}]', 'PRIVILEGED_WHY[\${_s##*/}-x]')"

  # Zero-assignment refusal neutralized → the empty leg prints '0 failed' and
  # reads as coverage (the shape T11d exists to refuse).
  run_mutant zero-assignment-passes "T11d:" \
    "s = s.replace('(( \${#SUITES[@]} > 0 )) || {\n    echo \"ERROR: shard', '(( \${#SUITES[@]} > -1 )) || {\n    echo \"ERROR: shard')"

  # The active manifest is ignored → positional assignment. Only discriminating
  # because the T11i fixture assigns NON-positionally (the reason the fixture
  # diverges from the identity permutation).
  run_mutant manifest-ignored "T11i:" \
    "s = s.replace('_shard_manifest_active=1', '_shard_manifest_active=0')"

  # The timeout bound dropped → a stalled suite hangs the leg instead of REDing
  # named. (Costs ~30s of fixture sleep — same class as the real flake.)
  run_mutant bound-ignored "T11f:" \
    "s = s.replace('\"\$@\" bash \"\$s\" >\"\$logdir/\$key.log\"', 'bash \"\$s\" >\"\$logdir/\$key.log\"')"

  # The timings row write dropped → the manifest feed loses the suite silently.
  run_mutant timings-dropped "T11g:" \
    "s = s.replace('> \"\$logdir/\$key.trow\"', '> /dev/null')"

  # ── T11k-surface mutants (#12941 Guard 2 rows 3-4: the DEDICATED kind) ──────
  # Guard 2 row 3: the exclusion applied only when unsharded → the dedicated suite takes a k/N leg slot.
  run_mutant dedicated-on-shard "T11k-a:" \
    "a = '\nSUITES=(\"\${ENUM_SUITES[@]}\")\n'; assert s.count(a) == 1; s = s.replace(a, '\n[[ -n \"\${SOLEUR_INFRA_SHARD-}\" ]] || SUITES=(\"\${ENUM_SUITES[@]}\")\n')"

  # Guard 2 row 4 (CTO Q25): the suite put back in the execute set → an unsharded run boots
  # 9 privileged systemd containers inside every infra ship battery. Must RED T11k-b and T11k-f.
  run_mutant dedicated-executed-unsharded "T11k-b:" \
    "a = '\nSUITES=(\"\${ENUM_SUITES[@]}\")\n'; assert s.count(a) == 1; s = s.replace(a, '\n[[ -z \"\${SOLEUR_INFRA_SHARD-}\" ]] || SUITES=(\"\${ENUM_SUITES[@]}\")\n')" \
    "T11k-f:"

  # The timings feed's skip=dedicated rows dropped → the feed omits the gap instead of naming it.
  run_mutant dedicated-timings-dropped "T11k-h:" \
    "a = \"printf '%s\\\\t0\\\\tskip=dedicated\\\\n'\"; assert s.count(a) == 1; s = s.replace(a, \": '%s'\")"

  # --enumerate tables the dedicated suite → a manifest row no leg can time. (Since CTO Q25 the
  # execute set IS ENUM_SUITES, so the mutant appends DED_SUITES rather than swapping in SUITES.)
  run_mutant dedicated-enumerated "T11k-d:" \
    "a = '\"\${ENUM_SUITES[@]}\"\n  exit 0'; assert s.count(a) == 1; s = s.replace(a, '\"\${ENUM_SUITES[@]}\" \"\${DED_SUITES[@]}\"\n  exit 0')"

  # ── Guard 1 rows (#10786): the evidence relay ───────────────────────────────
  # The relay call deleted → nothing is relayed and the probe goes TRANSIENT again.
  run_mutant relay-dropped "T13a:" \
    "s = s.replace('  relay_evidence\n  if', '  :\n  if')"

  # Stop after the first suite that has evidence (a second member after a compliant first).
  run_mutant relay-first-suite-only "T13d:" \
    "a = '\"\$base\" \"\$line\"\n    done\n'; assert s.count(a) == 1; s = s.replace(a, a + '    break\n')"

  # The relay emitted OUTSIDE the SOLEUR|-prefixing block: a distinct bypass from drop-prefix
  # (T6k), because the relayed text reaches column 0 by its own path. Both anchors are asserted
  # to occur once, so a drifted anchor reds the mutator instead of degrading it into relay-dropped.
  run_mutant relay-unprefixed "T13b:" \
    "a = '  relay_evidence\n  if'; b = '} 2>&1 | sed \"s/^/\${SENTINEL_PREFIX}/\"\n'; assert s.count(a) == 1 and s.count(b) == 1; s = s.replace(a, '  :\n  if').replace(b, b + 'relay_evidence\n')"

  # The relay running AFTER the log dir is reaped: on an all-green run the captures are gone.
  run_mutant relay-after-reap "T13j:" \
    "s = s.replace('  relay_evidence\n  if', '  rm -rf \"\$SOLEUR_SUITE_LOGDIR\"\n  relay_evidence\n  if')"

  # `grep -a` dropped: a NUL byte earlier in a capture turns the match into a binary-file notice.
  run_mutant relay-drop-grep-a "T13l:" \
    "a = 'grep -a -m \"\$EVIDENCE_CAP\"'; assert s.count(a) == 1; s = s.replace(a, 'grep -m \"\$EVIDENCE_CAP\"')"

  # The control-character neutraliser dropped (the `tr` becomes `cat` plus a comment).
  run_mutant relay-no-sanitise "T13k:" \
    "a = 'cut -b1-400 | tr '; assert s.count(a) == 1; s = s.replace(a, 'cut -b1-400 | cat # ')"

  # The per-line byte bound dropped.
  run_mutant relay-no-byte-bound "T13m:" \
    "a = ' | cut -b1-400'; assert s.count(a) == 1; s = s.replace(a, '')"

  # `mapfile -t` dropped: every relayed line keeps its newline and is followed by a blank line.
  run_mutant relay-mapfile-no-t "T13o:" \
    "a = 'mapfile -t -n \"\$EVIDENCE_CAP\" lines'; assert s.count(a) == 1; s = s.replace(a, 'mapfile -n \"\$EVIDENCE_CAP\" lines')"

  # POSITIVE CONTROL for the scorer. A comment-only edit changes no behaviour, so every
  # assertion must stay green — if this row reports a kill, the matcher is matching noise and
  # every other row's verdict is worthless.
  run_mutant noop-control "T6c: the early failing assertion is absent" \
    "s = s.replace('# Cap per RED suite.', '# Cap per RED suite (noop-control mutation).')"

  # Anti-vacuity floor for the matrix itself. This counts rows that actually DISPATCHED
  # (incremented inside run_mutant), not `run_mutant` lines in this file — an earlier draft
  # grepped its own source text, which still counts 7 after gutting run_mutant's body to
  # `return 0`, i.e. it could not detect the failure mode its own comment named.
  # Floor raised 19 -> 32 for the relay rows (#10786): 24 rows on main plus 8 relay rows, so the floor
  # moved by 13 (the 5 rows of pre-existing slack plus the 8 new ones). Measured: 32 call sites.
  # Earlier: 7 -> 19 with the Guard 2 rows (#7429). It must rise WITH the row count, not
  # merely stay satisfied by it: a floor of 7 against 19 rows is 12 rows of slack a deletion
  # could spend silently.
  score_mutants
  MATRIX_CALLS=$(grep -c '^  run_mutant ' "${BASH_SOURCE[0]}" || true)
  # Floor raised 32 -> 36 for the four T11k-surface rows (#12941), then 36 -> 35 when CTO Q25 removed
  # the monitor marker and its dedicated-marker-ignored row; then 35 -> 36 for the #12941 review's
  # dedicated-timings-dropped row (T11k-h). Measured: 36 call sites.
  # Every landed mutant is scored exactly once: a launched child that is never graded is a row
  # that proves nothing, and with concurrent children that is a scheduling bug, not a test result.
  if (( MATRIX_RAN >= 36 && MATRIX_RAN == MATRIX_CALLS && MUT_SCORED == ${#MUT_IDS[@]} && MUT_SCORED > 0 )); then
    ok "T9: mutation matrix dispatched ${MATRIX_RAN} rows (all ${MATRIX_CALLS} call sites ran, ${MUT_SCORED} children scored)"
  else
    no "T9: matrix dispatched ${MATRIX_RAN} of ${MATRIX_CALLS} call sites (expected >= 36, all run); scored ${MUT_SCORED} of ${#MUT_IDS[@]} launched"
  fi
fi

# POSITIVE CONTROL. The floor below counts pass+fail, so it catches a dispatch layer that stops
# emitting — but NOT an `ok()`/`no()` neutered to a no-op, which keeps the count while making
# the suite structurally incapable of reddening. Exercise both and prove each moved.
_p0=$pass; _f0=$fail
ok "positive-control probe" >/dev/null
no "positive-control probe" 2>/dev/null
if (( pass == _p0 + 1 && fail == _f0 + 1 )); then
  pass=$(( _p0 + 1 )); fail=$_f0     # keep the ok, retract the deliberate failure
  echo "[ok] positive control: ok() and no() both mutate their counters"
else
  echo "[FAIL] positive control: ok()/no() do not mutate their counters" >&2
  exit 1
fi

# ANTI-VACUITY FLOOR. Deliberately OUTSIDE the SOLEUR_MUTATION_CHILD guard: with the floor
# inside it, a stray SOLEUR_MUTATION_CHILD in the ambient environment removed the whole matrix
# AND its own floor together, taking the suite from 46 assertions to 38 with exit 0 and nothing
# noticing. A FLOOR, not equality — a new assertion must not require editing this number — but
# set to the current count so it cannot silently absorb a deletion.
# Parent runs the full set; a mutation child legitimately skips the repo-level assertions
# (T2e, T8a/T8b) and the matrix itself, so it carries its own lower floor. Both derived from a
# green run, not from an expectation.
# Raised from 36/44 with the Guard 2 rows (#7429): 12 new T10 assertions in both, plus 10 new
# matrix rows and their scoring lines in the parent. Measured on the green run that added them
# (parent 72, child 49), not estimated — leaving the old numbers would have let the whole
# propagation battery be deleted without either floor noticing, which is the one failure both
# floors exist to prevent.
# Ratcheted to the CURRENT measured count, never left with slack: slack is deletion budget,
# so a floor trailing the real count silently permits removing exactly that many assertions.
# 73/50 after T10d gained its detection half (see the T10d block). 83/60 after
# the #8736 T11 rows (shard partition, privileged bucket, per-suite bound,
# timings feed, --enumerate, active/malformed manifest arms).
# 115/75 after the #10786 relay rows, ITEMISED: T13a-T13o are 15 assertions in both, plus 8 matrix
# scoring lines (relay-dropped, -first-suite-only, -unprefixed, -after-reap, -drop-grep-a,
# -no-sanitise, -no-byte-bound, -mapfile-no-t) in the parent only; measured on the green run (parent 115, child 75).
# 126/81 after the #12941 T11k rows; then 123/79 after CTO Q25 made the dedicated kind
# derive-but-never-execute, ITEMISED: T11k-a, -b, -d, -f are 4 assertions in both (T11k-c and -e,
# the monitor-marker rows, deleted), T11k-g (real tree) and the 3 T11k-surface matrix scoring lines
# (dedicated-on-shard, -executed-unsharded, -enumerated) in the parent only; measured on the green
# run (parent 123, child 79).
# 126/80 after the #12941 review rows, ITEMISED: T11k-h (the skip=dedicated timings row) in both;
# T2f (the exact dedicated set) and the dedicated-timings-dropped matrix scoring line in the parent
# only; measured on the green run (parent 126, child 80).
# 133/80 after PR #14338 added the seven parent-only T11m rows (control, a-f).
# 136/80 after the same PR's counting-dir guard rows, parent only: T11m-g (no suite inherits the
# exported check), T11m-h (a relative counting dir is refused) and T11m-i (a worker without it
# fails closed).
# 140/80 with the untracked-scan rows T5d-T5g, parent only.
if [[ -n "${SOLEUR_MUTATION_CHILD:-}" ]]; then MIN_ASSERTIONS=80; else MIN_ASSERTIONS=140; fi
TOTAL=$(( pass + fail ))
if (( TOTAL < MIN_ASSERTIONS )); then
  echo "[FAIL] anti-vacuity: only ${TOTAL} assertion(s) ran, expected >= ${MIN_ASSERTIONS}" >&2
  fail=$(( fail + 1 ))
else
  ok "anti-vacuity: ${TOTAL} assertions ran (floor ${MIN_ASSERTIONS})"
fi

echo ""
echo "=== run-registered-suites: ${pass} passed, ${fail} failed ==="
(( fail == 0 ))
