#!/usr/bin/env bash
# Executes the `change`, `dispatch`, `verdict` and (#10650) `gate` run: bodies of
# .github/workflows/registry-host-replace-dispatch.yml (#8279) under the runner's own shell
# (`bash --noprofile --norc -eo pipefail`) with a stubbed `gh`, and pins what each arm DECIDES.
#
# Why this exists: the verdict's composition lives in YAML, where nothing unit-tests it — the
# one real defect the review panel found on #8279 (the "unchanged since the watermark" sentence
# keyed on `prs=` instead of `commits=`) sat in exactly that code path. A body-grep AC pins
# spelling; this pins behaviour. Every fixture is synthesized (cq-test-fixtures-synthesized-only).
#
# Auto-globbed by scripts/test-all.sh (`plugins/soleur/test/*.test.sh`).

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WF="$ROOT/.github/workflows/registry-host-replace-dispatch.yml"

PASS=0; FAIL=0; FAILURES=()
pass() { echo "  pass: $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); FAILURES+=("$1"); }

TMP="$(mktemp -d)" || exit 2
trap 'rm -rf "$TMP"' EXIT

# Extract the two bodies with PyYAML (the interpreter the alarm guard already uses).
python3 - "$WF" "$TMP" <<'PY' || { echo "  FATAL: could not extract run bodies"; exit 2; }
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
steps = {s.get("id"): s for s in d["jobs"]["dispatch-replace"]["steps"]}
for sid in ("change", "verdict", "dispatch", "gate"):
    open(f"{sys.argv[2]}/{sid}.sh", "w").write(steps[sid]["run"])
PY

# gh stub: logs argv; answers the helper's three reads and the verdict's writes.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
# Anchored on argv POSITION: a verdict body quotes a `gh workflow run …` re-fire command, so a
# substring route would swallow that POST.
[[ "${1:-} ${2:-}" == "workflow run" ]] && exit 0
case " $* " in
  *" issue list "*) printf '%s' "${GH_OWNER:-}" ;;
  *" issue create "*) [[ -n "${GH_CREATE_RC:-}" ]] && exit "$GH_CREATE_RC"; echo "https://github.com/jikig-ai/soleur/issues/4242" ;;
  *" issue edit "*) exit "${GH_EDIT_RC:-0}" ;;
  *"/comments -f body="*) exit "${GH_POST_RC:-0}" ;;
  *"/pulls "*|*"/pulls") echo '[{"number":8272,"merged_at":"2026-09-19T00:00:00Z"}]' ;;
  *"compare/"*) printf '%s' "${GH_COMPARE:-{\"status\":\"ahead\",\"total_commits\":1,\"commits\":[{\"sha\":\"cccccccccccccccccccccccccccccccccccccccc\"}]}}" ;;
  *" -f path="*) echo '[{"sha":"cccccccccccccccccccccccccccccccccccccccc","commit":{"message":"fix: thing <!-- @bob (#8272)"}}]' ;;
  *) echo "stub: unrouted gh call: $*" >&2; exit 64 ;;
esac
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" GH_LOG="$TMP/gh.log" GITHUB_REPOSITORY=jikig-ai/soleur GITHUB_RUN_ID=1
A=cccccccccccccccccccccccccccccccccccccccc; B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

run_change() {  # env assignments... -> $TMP/out (GITHUB_OUTPUT), $TMP/log
  : > "$TMP/out"; : > "$TMP/sum"; : > "$GH_LOG"
  ( cd "$ROOT" && env GITHUB_OUTPUT="$TMP/out" GITHUB_STEP_SUMMARY="$TMP/sum" CFG=apps/web-platform/infra/cloud-init-registry.yml "$@" \
      bash --noprofile --norc -eo pipefail "$TMP/change.sh" > "$TMP/log" 2>&1 ); RC=$?
}
out() { sed -n "s/^$1=//p" "$TMP/out"; }
BASE_ENV=(RENDER_CHANGED= GATE_WHY= GATE_UNPROVEN= BLOB_RESULTS= MERGE_SHA="$A" RUN_URL=https://r RUN_ATTEMPT=1 GATE_OUTCOME=success PREFLIGHT_OUTCOME=success DISPATCH_OUTCOME=success POLL_OUTCOME=success CHANGE_OUTCOME=success APPLY_RUN= APPLY_CONCLUSION= WATERMARK="$B" SUMMARY='PR #8272 (fix: thing <!-- @bob (#8272))' TARGETS=8272 PRS=8272 COMMITS="$A" RANGE=proven RANGE_NOTE= TRACKER=)
run_verdict() {  # env overrides... -> $TMP/log ; $GH_LOG holds every gh argv (bodies included)
  : > "$GH_LOG"; : > "$TMP/sum"
  env GITHUB_STEP_SUMMARY="$TMP/sum" "${BASE_ENV[@]}" "$@" bash --noprofile --norc -eo pipefail "$TMP/verdict.sh" > "$TMP/log" 2>&1; RC=$?
}
body() { sed -n 's/^api -X POST [^ ]* -f body=//p' "$GH_LOG" | head -1; }

echo "change step"
run_change EVENT_NAME=push BEFORE="$B" AFTER="$A" TRACKER='#7960'
[[ "$RC" -eq 0 && "$(out targets)" == "8272 7960" ]] && pass "C1: targets = derived PR ∪ tracker, '#' stripped" || fail "C1: rc=$RC targets=$(out targets)"
grep -q '^summary=PR #8272' "$TMP/out" && pass "C1: every helper key lands in GITHUB_OUTPUT" || fail "C1: summary missing from GITHUB_OUTPUT"
grep -q '^```$' "$TMP/sum" && pass "C1: the step summary copy is fenced (contributor text)" || fail "C1: summary not fenced"
run_change EVENT_NAME=push BEFORE="$B" AFTER="$A" TRACKER=' #08272 '
[[ "$(out targets)" == "8272" ]] && pass "C2: whitespace + leading-zero tracker dedupes against the derived PR" || fail "C2: targets=$(out targets)"
run_change EVENT_NAME=push BEFORE="$B" AFTER="$A" TRACKER='PR-1'
[[ "$(out targets)" == "8272" ]] && grep -q '::warning::tracker input' "$TMP/log" && pass "C3: a non-numeric tracker is dropped with a ::warning::" || fail "C3: targets=$(out targets)"
GH_COMPARE='{"status":"diverged","total_commits":2,"commits":[]}' run_change EVENT_NAME=workflow_dispatch BEFORE="$B" AFTER="$A" TRACKER=7960
[[ "$(out targets)" == "7960" && "$(out range)" == "unproven" ]] && pass "C4: manual re-fire + unproven range -> targets are the tracker only" || fail "C4: targets=$(out targets) range=$(out range)"
GH_COMPARE='{"status":"diverged","total_commits":2,"commits":[]}' run_change EVENT_NAME=push BEFORE="$B" AFTER="$A" TRACKER=
[[ "$(out targets)" == "8272" ]] && grep -q '::warning::attribution unproven' "$TMP/log" && pass "C5: push + unproven keeps the derived PR and warns" || fail "C5: targets=$(out targets)"

echo "dispatch step"
run_dispatch() {  # env overrides... -> $GH_LOG holds the `gh workflow run` argv (the reason)
  : > "$GH_LOG"; : > "$TMP/sum"; : > "$TMP/env"
  env GITHUB_STEP_SUMMARY="$TMP/sum" GITHUB_ENV="$TMP/env" MERGE_SHA="$A" MANUAL_REASON= COMMITS= RENDER_CHANGED= GATE_WHY= \
    SUMMARY='the cloud-init-registry.yml user_data at ccccccc (unchanged since the delivery watermark bbbbbbb)' "$@" \
    bash --noprofile --norc -eo pipefail "$TMP/dispatch.sh" > "$TMP/log" 2>&1; RC=$?
}
# (#7582) A delivery decided by a non-template render input has no template commit: the reason
# must carry what the gate measured, never the helper's "unchanged since the watermark".
run_dispatch RENDER_CHANGED=true GATE_WHY='rendered user_data differs (render inputs changed: zot-registry.tf)'
grep -q 'workflow run apply-web-platform-infra.yml' "$GH_LOG" && grep -q 'render inputs changed: zot-registry.tf' "$GH_LOG" && ! grep -q 'unchanged since' "$GH_LOG" && pass "D1: render-only delivery -> the reason names the gate's measurement" || fail "D1: rc=$RC $(head -c 300 "$GH_LOG")"
# With a template commit in range (e.g. a comment edit beside a digest bump) the gate's
# measurement is APPENDED, so the digest bump is still named.
run_dispatch RENDER_CHANGED=true COMMITS="$A" SUMMARY='PR #8272 (docs: comment)' GATE_WHY='rendered user_data differs (render inputs changed: cloud-init-registry.yml, zot-registry.tf)'
grep -q 'PR #8272' "$GH_LOG" && grep -q '\[gate: rendered user_data differs' "$GH_LOG" && pass "D2: template commit in range -> reason names the PR AND the gate's measurement" || fail "D2: rc=$RC $(head -c 300 "$GH_LOG")"

echo "verdict step"
run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped
[[ "$RC" -eq 0 ]] && grep -q 'issues/8272/comments' "$GH_LOG" && pass "V1: refused -> one comment on the derived PR, rc 0" || fail "V1: rc=$RC $(head -c 200 "$GH_LOG")"
b="$(body)"
[[ "$b" == "Delivery REFUSED by the preflight for"* ]] && pass "V1: WHAT = refused" || fail "V1: body=$(printf '%s' "$b" | head -c 80)"
[[ "$b" == *"&lt;!-- &#64;bob"* && "$b" != *"<!-- @bob"* ]] && pass "V1: summary is HTML-escaped on the markdown surface" || fail "V1: raw <!-- reached the body"
[[ "$b" == *"are NOT live."* ]] && pass "V1: not-live sentence on the refused arm" || fail "V1: no not-live sentence"
grep -q -- '-f tracker=8272' "$GH_LOG" && pass "V1: re-fire command names the first target" || fail "V1: re-fire lacks the tracker"
grep -q 'refusing predicate' "$GH_LOG" && pass "V1: P1/P5 predicate notes on the refused arm" || fail "V1: predicate notes missing"
[[ "$(tail -1 "$GH_LOG")" == *"<!-- registry-delivery run=1 kind=refused attempt=1 reason=none -->" ]] && pass "V1: marker is the LAST line of the body (reason=none off the gate-unproven kind)" || fail "V1: marker not last: $(tail -1 "$GH_LOG")"

run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped SUMMARY='commit ccccccc (direct push)' TARGETS= PRS= COMMITS="$A"
if grep -q 'issue create' "$GH_LOG" && grep -q 'are NOT live' "$GH_LOG" && ! grep -q 'unchanged since' "$GH_LOG"; then pass "V2: proven range, unattributed direct push -> NOT live (commits non-empty), owner issue created"; else fail "V2: $(grep -c 'issue create' "$GH_LOG") creates; unchanged=$(grep -c 'unchanged since' "$GH_LOG")"; fi
grep -q -- '--label action-required' "$GH_LOG" && grep -q 'issue edit .* --add-label domain/engineering' "$GH_LOG" && pass "V2: created with action-required; classification labels added afterwards" || fail "V2: label wiring"

run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped SUMMARY='the cloud-init-registry.yml user_data at ccccccc' TARGETS= PRS= COMMITS= RANGE_NOTE='no commit in range touched x'
grep -q "user_data is unchanged since the delivery watermark ${B:0:7}; this run was not applied" "$GH_LOG" && ! grep -q 'are NOT live' "$GH_LOG" && pass "V3: proven range with NO config touch -> 'unchanged' sentence, never NOT live" || fail "V3: sentence wrong"

# V3b (#7582): the gate delivered on a NON-template render input (a zot digest bump in
# zot-registry.tf), so no commit in range touched the template and `commits=` is empty. That is NOT
# "unchanged": the render changed, and a refusal leaves it not live.
run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped SUMMARY='the cloud-init-registry.yml user_data at ccccccc' TARGETS= PRS= COMMITS= RANGE_NOTE='no commit in range touched x' RENDER_CHANGED=true GATE_WHY='rendered user_data differs (render inputs changed: zot-registry.tf)'
if grep -q 'NOT live' "$GH_LOG" && grep -q 'render inputs changed: zot-registry.tf' "$GH_LOG" && ! grep -q 'unchanged since' "$GH_LOG"; then pass "V3b: render changed via a non-template input -> NOT live naming the why, never 'unchanged'"; else fail "V3b: unchanged=$(grep -c 'unchanged since' "$GH_LOG") notlive=$(grep -c 'NOT live' "$GH_LOG")"; fi

GH_OWNER=4100 run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped TARGETS= PRS= COMMITS=
grep -q 'issues/4100/comments' "$GH_LOG" && ! grep -q 'issue create' "$GH_LOG" && pass "V4: an open owner issue receives the verdict instead of a new issue" || fail "V4: dedupe against the open owner issue failed"

run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped CHANGE_OUTCOME=cancelled SUMMARY= TARGETS= PRS= COMMITS= RANGE= TRACKER='../evil'
[[ "$RC" -eq 0 ]] && grep -q '::warning::dropping non-numeric verdict target' "$TMP/log" && grep -q 'issue create' "$GH_LOG" && pass "V5: change step killed + non-numeric raw tracker -> dropped loudly, owner issue still created" || fail "V5: rc=$RC"
grep -q 'attribution unavailable: derivation step cancelled' "$GH_LOG" && pass "V5: attribution-unavailable note when the change step did not succeed" || fail "V5: note missing"

run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped TARGETS= PRS= COMMITS= TRACKER='PR-1'
! grep -q '::warning::dropping' "$TMP/log" && pass "V6: a raw tracker is NOT re-read when the change step succeeded and emptied targets" || fail "V6: raw tracker re-read"

run_verdict JOB_STATUS=cancelled POLL_OUTCOME=cancelled APPLY_RUN=555
grep -q 'kind=cancelled' "$GH_LOG" && grep -q 'apply run 555; read it first' "$GH_LOG" && ! grep -q 'NOT live' "$GH_LOG" && ! grep -q 'refusing predicate' "$GH_LOG" && pass "V7: cancelled -> names the apply run, no NOT-live claim, no predicate notes" || fail "V7"

run_verdict JOB_STATUS=failure POLL_OUTCOME=failure APPLY_RUN=999 APPLY_CONCLUSION=failure
grep -q 'kind=apply-failed' "$GH_LOG" && grep -q 'run 999 concluded failure' "$GH_LOG" && ! grep -q 'NOT live' "$GH_LOG" && pass "V8: apply-failed -> names run + conclusion, no NOT-live claim" || fail "V8"

run_verdict JOB_STATUS=failure DISPATCH_OUTCOME=failure POLL_OUTCOME=skipped
grep -q 'kind=dispatch-failed' "$GH_LOG" && grep -q 'READ IT BEFORE RE-FIRING' "$GH_LOG" && pass "V9: dispatch-failed carries the double-replace remediation" || fail "V9"

run_verdict JOB_STATUS=success APPLY_CONCLUSION=unverified
grep -q 'kind=unverified' "$GH_LOG" && ! grep -q 'NOT live' "$GH_LOG" && pass "V10: unverified (green job) posts, without a NOT-live claim" || fail "V10"

run_verdict JOB_STATUS=failure GATE_OUTCOME=failure PREFLIGHT_OUTCOME=skipped DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped
grep -q 'kind=gate-failed' "$GH_LOG" && pass "V11: a gate failure has its own arm" || fail "V11: $(grep -o 'kind=[a-z-]*' "$GH_LOG" | head -1)"

run_verdict JOB_STATUS=failure GATE_OUTCOME=skipped PREFLIGHT_OUTCOME=skipped DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped
grep -q 'kind=undetermined' "$GH_LOG" && grep -q 'gate=skipped' "$GH_LOG" && pass "V12: checkout-failure shape -> undetermined, printing the outcomes" || fail "V12"

GH_POST_RC=1 run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped
[[ "$RC" -eq 1 ]] && grep -q '::error::could not post the delivery verdict to #8272' "$TMP/log" && pass "V13: a failed post is a ::error:: and exit 1, never swallowed" || fail "V13: rc=$RC"

run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped RANGE=unproven RANGE_NOTE='compare rc=22'
grep -q 'attribution unproven: compare rc=22' "$GH_LOG" && pass "V14: an unproven range is labelled 'unproven'" || fail "V14"
run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped RANGE_NOTE='PR #8272 attributed by commit subject, not by the API'
grep -q 'attribution note: PR #8272' "$GH_LOG" && ! grep -q 'attribution unproven' "$GH_LOG" && pass "V15: a note on a PROVEN range is a note, not 'unproven'" || fail "V15"

# --- gate step (#10650): the compare API's 300-file cap must never default to deliver ----------
# The terraform-free cap rows. They live HERE (not only in apps/web-platform/infra/
# registry-render-delta.test.sh) because this suite is selected on EVERY edit to the workflow
# and runs in the always-on `test` job, while render-delta needs terraform and is not selected on
# a workflow-only diff (#11325). The gate runs under the SHARED refusing stub, with terraform off
# PATH and CI=1, so any render attempt fails closed instead of silently rendering.
echo "gate step (compare-API cap)"
GSTUB="$ROOT/plugins/soleur/test/lib/registry-gate-gh-stub.sh"
INFRA_REL=apps/web-platform/infra
CFG_REL="$INFRA_REL/cloud-init-registry.yml"; TF_REL="$INFRA_REL/zot-registry.tf"; VARS_REL="$INFRA_REL/variables.tf"
W=cccccccccccccccccccccccccccccccccccccccc   # the delivery watermark (BEFORE)
H=dddddddddddddddddddddddddddddddddddddddd   # github.sha (AFTER)
mkdir -p "$TMP/gbin"
cp "$GSTUB" "$TMP/gbin/gh"; chmod +x "$TMP/gbin/gh"
# No-op sleep: the retry and fetch_before delays must not cost wall time.
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/gbin/sleep"; chmod +x "$TMP/gbin/sleep"
# PATH with every directory holding a `terraform` removed.
GATE_NO_TF_PATH=""
IFS=: read -ra _pp <<<"$PATH"
for _d in "${_pp[@]}"; do [[ -x "$_d/terraform" ]] || GATE_NO_TF_PATH="${GATE_NO_TF_PATH:+$GATE_NO_TF_PATH:}$_d"; done
GSB="$TMP/gsb"; GBF="$TMP/gbf"
reset_gate_trees() {  # head tree (= the gate's cwd) and watermark tree, both copies of the real inputs
  rm -rf "$GSB" "$GBF"; mkdir -p "$GSB/$INFRA_REL" "$GBF/$INFRA_REL" || exit 2
  for f in cloud-init-registry.yml zot-registry.tf variables.tf; do
    cp "$ROOT/$INFRA_REL/$f" "$GSB/$INFRA_REL/$f" || exit 2
    cp "$ROOT/$INFRA_REL/$f" "$GBF/$INFRA_REL/$f" || exit 2
  done
  cp "$ROOT/$INFRA_REL/registry-userdata-budget.sh" "$GSB/$INFRA_REL/" || exit 2   # K9 reaches the render arm
}
# gmutate <file> <python-expr over s>: asserts the edit LANDED (a no-op mutation reads as the baseline).
gmutate() {
  python3 - "$1" "$2" <<'PY2' || { echo "  FATAL: mutation did not land on $1"; exit 2; }
import re, sys
p, expr = sys.argv[1], sys.argv[2]
s = open(p).read()
n = eval(expr, {"re": re, "s": s})
assert n != s, "mutation changed nothing"
open(p, "w").write(n)
PY2
}
# A compare of exactly $1 files (default 300) naming NO render input: the shape a truncated list
# hides a change behind. Asserts its own preconditions, so editing a fixture to name a render
# input flips the row to FATAL rather than silently testing the file-list path.
gcompare() {
  local n="${1:-300}" j
  j="$(seq 1 "$n" | sed 's#^#docs/filler-#; s#$#.md#' | jq -R . | jq -sc '{status:"ahead", total_commits:64, files: map({filename: .})}')"
  [[ "$(jq '.files|length' <<<"$j")" -eq "$n" && "$(jq -r .status <<<"$j")" == ahead ]] || { echo "  FATAL: compare fixture precondition" >&2; exit 2; }
  [[ "$(jq -r '.files[].filename' <<<"$j" | grep -cE 'cloud-init-registry|zot-registry|variables\.tf' || true)" -eq 0 ]] || { echo "  FATAL: compare fixture names a render input" >&2; exit 2; }
  printf '%s' "$j"
}
# A compare whose ONLY entry is a rename AWAY from $1 (previous_filename = $1, filename = a doc): the
# shape in which a render input is touched yet never appears as a `.filename`. Asserts its own
# preconditions: the filename must NOT be a render input (the scan above reads `.filename` only,
# so a rename row naming an input as previous_filename is the only way to exercise this path).
gcompare_rn() {
  local j
  j="$(jq -nc --arg p "$1" '{status:"ahead", total_commits:1, files:[{filename:"docs/relocated-note.md", previous_filename:$p, status:"renamed"}]}')"
  [[ "$(jq '.files|length' <<<"$j")" -eq 1 && "$(jq -r '.files[0].previous_filename' <<<"$j")" == "$1" ]] || { echo "  FATAL: rename fixture precondition" >&2; exit 2; }
  [[ "$(jq -r '.files[].filename' <<<"$j" | grep -cE 'cloud-init-registry|zot-registry|variables\.tf' || true)" -eq 0 ]] || { echo "  FATAL: rename fixture names a render input as its filename" >&2; exit 2; }
  printf '%s' "$j"
}
run_gate() {  # extra env assignments... ; uses $GCOMPARE
  : > "$TMP/gout"; : > "$TMP/ggh.log"; : > "$TMP/gstub.err"
  ( cd "$GSB" && env PATH="$TMP/gbin:$GATE_NO_TF_PATH" GH_LOG="$TMP/ggh.log" STUB_ERR="$TMP/gstub.err" \
      STUB_WATERMARK="$W" STUB_AFTER="$H" STUB_COMPARE="$GCOMPARE" STUB_BEFORE="$GBF" STUB_HEAD="$GSB" \
      STUB_INPUTS="$CFG_REL $TF_REL $VARS_REL" \
      GITHUB_OUTPUT="$TMP/gout" GITHUB_REPOSITORY=jikig-ai/soleur GH_TOKEN=x CI=1 \
      EVENT_NAME=push AFTER_SHA="$H" CFG="$CFG_REL" SELF=registry-host-replace-dispatch.yml "$@" \
      bash --noprofile --norc -eo pipefail "$TMP/gate.sh" > "$TMP/glog" 2>&1 ); RC=$?
  # Harness row: a refusal means the gate asked something the stub did not expect.
  if [[ -s "$TMP/gstub.err" ]]; then fail "harness: the gate made a request the stub refused: $(head -1 "$TMP/gstub.err")"; fi
}
gout() { sed -n "s/^$1=//p" "$TMP/gout" | tail -1; }
blob_reads() { grep -cF -- '--jq select(.type=="file")|.sha' "$TMP/ggh.log" || true; }
reads_of() { grep -cF -- "contents/$1?ref=$2 --jq select" "$TMP/ggh.log" || true; }

# K1: a cap hit (EXACTLY 300 entries, none a render input) whose three inputs are byte-identical at
# both ends is NOT a delivery: six blob reads (3 inputs x 2 refs), no content fetch, no render.
reset_gate_trees; GCOMPARE="$(gcompare 300)"; run_gate
[[ "$RC" -eq 0 && "$(gout deliver)" == "false" ]] && pass "K1: 300 files + identical render-input blobs -> deliver=false, rc 0 (the old arm delivered)" || fail "K1: rc=$RC deliver=$(gout deliver) $(tail -2 "$TMP/glog" | tr '\n' ' ')"
[[ "$(blob_reads)" -eq 6 ]] && ! grep -qF -- '--jq .content' "$TMP/ggh.log" && pass "K1: exactly six blob reads (3 inputs x 2 refs) and no content fetch" || fail "K1: blob reads=$(blob_reads), content fetches=$(grep -cF -- '--jq .content' "$TMP/ggh.log" || true)"
grep -qF 'compare list truncated at 300 files' "$TMP/glog" && pass "K1: the derived cap hit is announced (::notice::)" || fail "K1: no truncation notice"
grep -qF 'none of the render inputs' "$TMP/glog" && pass "K1: the capped deliver=false sentence names the blob compare" || fail "K1: capped sentence missing"
[[ -z "$(gout unproven)" && -z "$(gout render_changed)" ]] && pass "K1: no unproven / render_changed output on a proven-unchanged cap hit" || fail "K1: stray outputs"

# K1b: 299 files is a COMPLETE list: the file-list path decides and no blob is read (boundary of -ge 300).
reset_gate_trees; GCOMPARE="$(gcompare 299)"; run_gate
[[ "$RC" -eq 0 && "$(gout deliver)" == "false" && "$(blob_reads)" -eq 0 ]] && grep -qF 'Nothing since the watermark' "$TMP/glog" && pass "K1b: 299 files is not capped -> file-list path, zero blob reads" || fail "K1b: rc=$RC deliver=$(gout deliver) blob reads=$(blob_reads)"

# K2: THE #10501 INCIDENT SHAPE (measured read-only on the live range): 300 files, the template and
# zot-registry.tf identical, variables.tf differing only by an unrelated new variable. The three
# by-value variables are equal, so the gate decides deliver=false with no render.
reset_gate_trees
printf '\nvariable "synthesized_unrelated_flag" {\n  description = "unrelated to the registry host (K2 fixture)"\n  type        = bool\n  default     = true\n}\n' >> "$GSB/$VARS_REL"
GCOMPARE="$(gcompare 300)"; run_gate
[[ "$RC" -eq 0 && "$(gout deliver)" == "false" ]] && pass "K2: #10501 replay (300 files, unrelated variables.tf block) -> deliver=false" || fail "K2: rc=$RC deliver=$(gout deliver) $(tail -2 "$TMP/glog" | tr '\n' ' ')"
[[ "$(blob_reads)" -eq 6 ]] && grep -qF -- "contents/$VARS_REL?ref=$W --jq .content" "$TMP/ggh.log" && pass "K2: variables.tf blobs differ -> it was compared BY VALUE at the watermark" || fail "K2: blob reads=$(blob_reads)"

# K3v: a cap hit HIDING a real change: registry_server_type differs. Must still deliver, through the
# existing by-value arm (a bare deliver=true would also satisfy the old cap arm; render_changed and
# the why carry the discrimination).
reset_gate_trees
gmutate "$GBF/$VARS_REL" "re.sub(r'(variable \"registry_server_type\" \\{.*?\n  default = )\"cpx22\"', r'\\1\"cx23\"', s, count=1, flags=re.S)"
GCOMPARE="$(gcompare 300)"; run_gate
[[ "$RC" -eq 0 && "$(gout deliver)" == "true" && "$(gout render_changed)" == "true" && "$(gout why)" == *"registry_server_type"* ]] && pass "K3v: cap hit + registry_server_type changed -> deliver=true, render_changed, why names it" || fail "K3v: rc=$RC deliver=$(gout deliver) render_changed=$(gout render_changed) why=$(gout why)"

# K6: UNPROVABLE. HTTP 502 on variables.tf at the HEAD ref, after two compliant inputs: refuse
# (rc 1), emit unproven=cap BEFORE exiting, write NO deliver line, name the cap and the input, and
# make exactly three attempts at that exact URL.
reset_gate_trees; GCOMPARE="$(gcompare 300)"; run_gate STUB_SHA_FAIL="$VARS_REL@$H"
[[ "$RC" -eq 1 && "$(gout unproven)" == "cap" && -z "$(gout deliver)" ]] && pass "K6: unreadable blob after a cap hit -> rc 1, unproven=cap, NO deliver line" || fail "K6: rc=$RC unproven=$(gout unproven) deliver=$(gout deliver)"
grep -q '::error::.*300 cap.*variables\.tf' "$TMP/glog" && pass "K6: the ::error:: names the cap and the unreadable input" || fail "K6: error text: $(grep '::error::' "$TMP/glog" | head -c 200)"
[[ "$(reads_of "$VARS_REL" "$H")" -eq 3 ]] && pass "K6: three attempts at the exact URL, then give up" || fail "K6: attempts=$(reads_of "$VARS_REL" "$H")"
K6_BLOB="$(gout blob_results)"   # the gate's per-input results on a cap refusal; V17 feeds them to the verdict
[[ "$K6_BLOB" == "identical,identical,unreadable" ]] && pass "K6: blob_results names each input's result (identical,identical,unreadable)" || fail "K6: blob_results=$K6_BLOB"

# K6b: a render input ABSENT at the watermark (404) is unprovable too (a genuine add costs one re-fire).
reset_gate_trees; rm -f "$GBF/$TF_REL"; GCOMPARE="$(gcompare 300)"; run_gate
[[ "$RC" -eq 1 && "$(gout unproven)" == "cap" && -z "$(gout deliver)" ]] && grep -q '::error::.*zot-registry\.tf' "$TMP/glog" && pass "K6b: an input absent at one ref -> unprovable (rc 1), never 'unchanged'" || fail "K6b: rc=$RC unproven=$(gout unproven) deliver=$(gout deliver)"

# K6c: the watermark-side blob of the FIRST input fails: the gate stops at the first unprovable
# input and names IT (cloud-init-registry.yml), reading nothing for the later inputs.
reset_gate_trees; GCOMPARE="$(gcompare 300)"; run_gate STUB_SHA_FAIL="$CFG_REL@$W"
[[ "$RC" -eq 1 && "$(gout unproven)" == "cap" ]] && grep -q '::error::.*cloud-init-registry\.yml' "$TMP/glog" && [[ "$(reads_of "$TF_REL" "$W")" -eq 0 ]] && pass "K6c: first input unreadable -> named, later inputs not read" || fail "K6c: rc=$RC reads(tf)=$(reads_of "$TF_REL" "$W")"
K6C_BLOB="$(gout blob_results)"
[[ "$K6C_BLOB" == "unreadable,not_compared,not_compared" ]] && pass "K6c: blob_results marks the unread later inputs not_compared" || fail "K6c: blob_results=$K6C_BLOB"

# K6d: the API answers rc 0 but NOT with a blob sha (a symlink or submodule makes
# `select(.type=="file")` print nothing). Blanked at BOTH refs the two values are equal, so only the
# 40-hex validation separates "unreadable" from "unchanged".
reset_gate_trees; GCOMPARE="$(gcompare 300)"; run_gate STUB_SHA_EMPTY="$CFG_REL@$W $CFG_REL@$H"
[[ "$RC" -eq 1 && "$(gout unproven)" == "cap" && -z "$(gout deliver)" ]] && grep -q '::error::.*cloud-init-registry\.yml.*symlink, submodule' "$TMP/glog" && pass "K6d: empty answers at both refs -> unprovable (rc 1), never 'unchanged'" || fail "K6d: rc=$RC unproven=$(gout unproven) deliver=$(gout deliver)"
reset_gate_trees; GCOMPARE="$(gcompare 300)"; run_gate STUB_SHA_GARBAGE="$TF_REL@$H"
[[ "$RC" -eq 1 && "$(gout unproven)" == "cap" && -z "$(gout deliver)" ]] && grep -q '::error::.*zot-registry\.tf' "$TMP/glog" && [[ "$(reads_of "$TF_REL" "$H")" -eq 3 ]] && pass "K6e: a non-sha answer -> unprovable after 3 attempts" || fail "K6e: rc=$RC unproven=$(gout unproven) attempts=$(reads_of "$TF_REL" "$H")"
# The recovery text must not steer to the host-replacing re-fire as the first move.
grep -q 'gh run rerun' "$TMP/glog" && pass "K6e: the ::error:: offers the non-replacing recovery (gh run rerun)" || fail "K6e: no rerun advice"
# K6f (test-design G3): one input DIFFERS and a later one is unreadable. K9 and K9c also make the
# cap arm write a `differs` (unasserted there: their subject is the render arm), so K6f is the only
# row that asserts a `differs`, and on a cap refusal; V17c feeds it to the verdict, so a `differs`
# written as `identical` cannot tell the operator a changed input is unchanged.
reset_gate_trees
gmutate "$GBF/$CFG_REL" "s.replace('#cloud-config\\n', '#cloud-config\\n# rationale-only line (K6f)\\n', 1)"
GCOMPARE="$(gcompare 300)"; run_gate STUB_SHA_FAIL="$VARS_REL@$H"
K6F_BLOB="$(gout blob_results)"
[[ "$RC" -eq 1 && "$(gout unproven)" == "cap" && -z "$(gout deliver)" && "$K6F_BLOB" == "differs,identical,unreadable" ]] && pass "K6f: a differing input then an unreadable one -> rc 1, unproven=cap, blob_results=differs,identical,unreadable" || fail "K6f: rc=$RC unproven=$(gout unproven) deliver=$(gout deliver) blob_results=$K6F_BLOB"

# K9b: TWO inputs differ (template edit + an unrelated variables.tf block): both must reach the
# downstream arms; a `changed` that kept only the last differing input would skip the render.
reset_gate_trees
gmutate "$GBF/$CFG_REL" "s.replace('#cloud-config\\n', '#cloud-config\\n# rationale-only line (K9b)\\n', 1)"
printf '\nvariable "synthesized_unrelated_flag" {\n  type    = bool\n  default = true\n}\n' >> "$GSB/$VARS_REL"
GCOMPARE="$(gcompare 300)"; run_gate
[[ "$RC" -ne 0 && "$(gout deliver)" != "false" && -z "$(gout unproven)" ]] && grep -qi 'unmeasurable' "$TMP/glog" && pass "K9b: template + variables.tf both differ -> the render arm is still reached" || fail "K9b: rc=$RC deliver=$(gout deliver) $(tail -2 "$TMP/glog" | tr '\n' ' ')"

# K9c: ONLY zot-registry.tf differs (the #7582 zot digest shape) -> the render arm is reached.
reset_gate_trees
gmutate "$GBF/$TF_REL" "s.replace('registry_host_reserve_mb = 1024', 'registry_host_reserve_mb = 1000', 1)"
GCOMPARE="$(gcompare 300)"; run_gate
[[ "$RC" -ne 0 && "$(gout deliver)" != "false" && -z "$(gout unproven)" ]] && grep -qi 'unmeasurable' "$TMP/glog" && pass "K9c: only zot-registry.tf differs -> the render arm is reached" || fail "K9c: rc=$RC deliver=$(gout deliver) $(tail -2 "$TMP/glog" | tr '\n' ' ')"

# K9: a cap hit where the TEMPLATE blob differs reaches the render arm (terraform is off PATH under
# CI=1 here, so the head render fails closed: non-zero and NO deliver=false). Proves a changed blob
# falls into the existing downstream arms rather than being decided by the cap arm.
reset_gate_trees
gmutate "$GBF/$CFG_REL" "s.replace('#cloud-config\\n', '#cloud-config\\n# rationale-only line (K9)\\n', 1)"
GCOMPARE="$(gcompare 300)"; run_gate
[[ "$RC" -ne 0 && "$(gout deliver)" != "false" && -z "$(gout unproven)" ]] && grep -qi 'unmeasurable' "$TMP/glog" && pass "K9: a differing template blob enters the render arm (fails closed with no terraform), not the cap arm" || fail "K9: rc=$RC deliver=$(gout deliver) unproven=$(gout unproven) $(tail -2 "$TMP/glog" | tr '\n' ' ')"

# R0-R4: the compare API reports a rename as {filename: <new>, previous_filename: <old>}. A render input
# renamed AWAY never appears as a `.filename`, so reading `.filename` alone concluded "registration-only
# push" and the host kept a user_data whose input was gone. The previous_filename must count as touched.
reset_gate_trees; GCOMPARE="$(gcompare_rn docs/unrelated-note.md)"; run_gate
[[ "$RC" -eq 0 && "$(gout deliver)" == "false" ]] && grep -qF 'Nothing since the watermark' "$TMP/glog" && pass "R0: a rename of an UNRELATED file is still 'registration-only' (control: the rename shape alone changes nothing)" || fail "R0: rc=$RC deliver=$(gout deliver)"
reset_gate_trees; GCOMPARE="$(gcompare_rn "$CFG_REL")"; run_gate
[[ "$RC" -ne 0 && "$(gout deliver)" != "false" && -z "$(gout unproven)" ]] && ! grep -qF 'Nothing since the watermark' "$TMP/glog" && grep -qi 'unmeasurable' "$TMP/glog" && pass "R1: cloud-init-registry.yml renamed AWAY -> the render arm is reached, never deliver=false" || fail "R1: rc=$RC deliver=$(gout deliver) $(tail -2 "$TMP/glog" | tr '\n' ' ')"
reset_gate_trees; GCOMPARE="$(gcompare_rn "$TF_REL")"; run_gate
[[ "$RC" -ne 0 && "$(gout deliver)" != "false" && -z "$(gout unproven)" ]] && ! grep -qF 'Nothing since the watermark' "$TMP/glog" && grep -qi 'unmeasurable' "$TMP/glog" && pass "R2: zot-registry.tf renamed AWAY -> the render arm is reached, never deliver=false" || fail "R2: rc=$RC deliver=$(gout deliver) $(tail -2 "$TMP/glog" | tr '\n' ' ')"
# variables.tf is compared BY VALUE: make registry_server_type differ at the watermark so the by-value arm
# (not the registration-only arm) is what decides, and deliver=true proves the rename was read as a touch.
reset_gate_trees
gmutate "$GBF/$VARS_REL" "re.sub(r'(variable \"registry_server_type\" \\{.*?\n  default = )\"cpx22\"', r'\\1\"cx23\"', s, count=1, flags=re.S)"
GCOMPARE="$(gcompare_rn "$VARS_REL")"; run_gate
[[ "$RC" -eq 0 && "$(gout deliver)" == "true" && "$(gout render_changed)" == "true" && "$(gout why)" == *"registry_server_type"* ]] && pass "R3: variables.tf renamed AWAY (server type differs) -> deliver=true, render_changed, why names it" || fail "R3: rc=$RC deliver=$(gout deliver) render_changed=$(gout render_changed) why=$(gout why)"
# A 200 whose `files` is absent or null used to read as "0 files" -> deliver=false. It is unreadable: refuse.
reset_gate_trees; GCOMPARE='{"status":"ahead","total_commits":1}'; run_gate
[[ "$RC" -eq 1 && -z "$(gout deliver)" ]] && grep -q '::error::.*files' "$TMP/glog" && pass "R4: compare answer with no files array -> ::error:: and rc 1, no deliver line (not 'registration-only')" || fail "R4: rc=$RC deliver=$(gout deliver) $(tail -2 "$TMP/glog" | tr '\n' ' ')"
reset_gate_trees; GCOMPARE='{"status":"ahead","total_commits":1,"files":null}'; run_gate
[[ "$RC" -eq 1 && -z "$(gout deliver)" ]] && grep -q '::error::.*files' "$TMP/glog" && pass "R4b: compare answer with files:null -> ::error:: and rc 1, no deliver line" || fail "R4b: rc=$RC deliver=$(gout deliver) $(tail -2 "$TMP/glog" | tr '\n' ' ')"

# V16: the verdict for an unproven cap hit is its OWN kind, never gate-failed, and never claims the
# host is stale ("NOT live") or current ("unchanged since").
run_verdict JOB_STATUS=failure GATE_OUTCOME=failure GATE_UNPROVEN=cap PREFLIGHT_OUTCOME=skipped DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped TARGETS= PRS= COMMITS=
if [[ "$RC" -eq 0 ]] && grep -q 'kind=gate-unproven' "$GH_LOG" && ! grep -q 'kind=gate-failed' "$GH_LOG" && ! grep -q 'NOT live' "$GH_LOG" && ! grep -q 'unchanged since' "$GH_LOG"; then pass "V16: GATE_UNPROVEN=cap -> kind=gate-unproven, no NOT-live / unchanged-since claim"; else fail "V16: rc=$RC kinds=$(grep -o 'kind=[a-z-]*' "$GH_LOG" | tr '\n' ' ')"; fi
grep -q 'issue create' "$GH_LOG" && grep -qF -- 'kind=gate-unproven attempt=1 reason=cap --> --label action-required' "$GH_LOG" && pass "V16: owner issue created when nothing is derivable; marker is the LAST line" || fail "V16: owner issue / marker position"
grep -q 'UNPROVEN' "$GH_LOG" && grep -qF 'at 300 files' "$GH_LOG" && grep -qF 'gh run rerun' "$GH_LOG" && ! grep -qF 'to deliver again' "$GH_LOG" && pass "V16: the body names the cap and says UNPROVEN" || fail "V16: wording"
# V16b: a stale GATE_UNPROVEN without a gate failure must not select the arm.
run_verdict JOB_STATUS=failure GATE_OUTCOME=success GATE_UNPROVEN=cap PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped
grep -q 'kind=refused' "$GH_LOG" && ! grep -q 'kind=gate-unproven' "$GH_LOG" && pass "V16b: gate-unproven is keyed on the gate's own failure outcome" || fail "V16b"

# --- gate step (#11488): the no-watermark and non-ancestor arms never default to deliver -------
# Before #11488 both arms wrote deliver=true: a missing watermark (first run, run retention, or a
# transient run-list error) and a watermark that is not an ancestor of the head each destroyed and
# recreated the sole image-pull path with the render inputs byte-identical.
echo "gate step (#11488 watermark + ancestry arms)"
compare_n() { grep -cF -- "compare/" "$TMP/ggh.log" || true; }
main_compares() { grep -cF -- "compare/$W...refs/heads/main --jq .status" "$TMP/ggh.log" || true; }
# A refusal: rc 1, unproven=<reason> written, and NO deliver line at all (catches an `exit 1` lost
# inside a `$( )` subshell, after which the step would carry on to deliver=false and go green).
refused_with() {  # $1 = row id, $2 = expected reason
  if [[ "$RC" -eq 1 && "$(gout unproven)" == "$2" ]] && ! grep -q '^deliver=' "$TMP/gout"; then pass "$1: rc 1, unproven=$2, no deliver line"
  else fail "$1: rc=$RC unproven=$(gout unproven) deliver=$(gout deliver) $(grep '::error::' "$TMP/glog" | head -c 200)"; fi
}
WM_EMPTY_LIST='[]'
WM_NO_SHA='[{"createdAt":"2026-01-01T00:00:00Z"}]'
WM_BLANK_SHA='[{"headSha":"","createdAt":"2026-01-01T00:00:00Z"}]'
WM_GARBAGE='[{"headSha":"not-a-sha","createdAt":"2026-01-01T00:00:00Z"}]'

# N1: the run list is EMPTY (no successful run within retention). The gate's jq prints NONE.
reset_gate_trees; GCOMPARE="$(gcompare 1)"; run_gate STUB_RUNLIST_JSON="$WM_EMPTY_LIST"
refused_with N1 no-watermark
grep -q '::error::.*no successful run' "$TMP/glog" && [[ "$(compare_n)" -eq 0 && -z "$(gout watermark)" ]] && pass "N1: the ::error:: names the missing watermark; no compare, no watermark output" || fail "N1: compares=$(compare_n) watermark=$(gout watermark)"
# AN-1: `reason` is a REQUIRED workflow_dispatch input, so a re-fire command without it is a 422.
grep -qF -- "gh workflow run registry-host-replace-dispatch.yml --ref main -f reason='<why>'" "$TMP/glog" && pass "N1: the annotation's re-fire command carries the required -f reason=" || fail "N1: re-fire command lacks -f reason="
# N1b: rc 0 but an EMPTY answer (an entry with a blank headSha) is not "none": it is unreadable.
reset_gate_trees; GCOMPARE="$(gcompare 1)"; run_gate STUB_RUNLIST_JSON="$WM_BLANK_SHA"
refused_with N1b watermark-unreadable
# N3b: an entry without headSha. The gate's string interpolation renders it as the TEXT `null`
# (real gh prints an EMPTY line only for a bare JSON null), which fails the sha check.
reset_gate_trees; GCOMPARE="$(gcompare 1)"; run_gate STUB_RUNLIST_JSON="$WM_NO_SHA"
refused_with N3b watermark-unreadable
# N2: the run-list API itself fails (rc 1). Before #11488 this was folded into "no watermark" -> deliver.
reset_gate_trees; GCOMPARE="$(gcompare 1)"; run_gate STUB_RUNLIST_RC=1
refused_with N2 watermark-unreadable
grep -q '::error::.*two re-runs' "$TMP/glog" && [[ "$(compare_n)" -eq 0 ]] && pass "N2: the ::error:: carries the two-reruns stop; no compare" || fail "N2: $(grep '::error::' "$TMP/glog" | head -c 200)"
# N3: a garbage headSha.
reset_gate_trees; GCOMPARE="$(gcompare 1)"; run_gate STUB_RUNLIST_JSON="$WM_GARBAGE"
refused_with N3 watermark-unreadable
# N5 (D1): an unusable createdAt on the watermark run does NOT make the watermark unreadable; only
# the `behind` arm needs it. An ahead range with no render input still decides deliver=false.
WM_BAD_TS="[{\"headSha\":\"$W\",\"createdAt\":\"yesterday\"}]"
reset_gate_trees; GCOMPARE="$(gcompare 1)"; run_gate STUB_RUNLIST_JSON="$WM_BAD_TS"
[[ "$RC" -eq 0 && "$(gout deliver)" == "false" && -z "$(gout unproven)" && "$(gout watermark)" == "$W" ]] && pass "N5: a garbage watermark createdAt is not 'unreadable' (ahead -> deliver=false)" || fail "N5: rc=$RC deliver=$(gout deliver) unproven=$(gout unproven) watermark=$(gout watermark)"
# N6 (test-design F2): the run list is NOT in chronological order and the newest run sits in the
# middle, so only `sort_by(.createdAt) | last` picks it (an unsorted first/last, or a sorted
# `first`, would name an older head, which the refusing stub's compare route rejects).
E=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee; F=ffffffffffffffffffffffffffffffffffffffff
WM_UNORDERED="[{\"headSha\":\"$E\",\"createdAt\":\"2026-02-01T00:00:00Z\"},{\"headSha\":\"$W\",\"createdAt\":\"2026-03-01T00:00:00Z\"},{\"headSha\":\"$F\",\"createdAt\":\"2026-01-01T00:00:00Z\"}]"
reset_gate_trees; GCOMPARE="$(gcompare 1)"; run_gate STUB_RUNLIST_JSON="$WM_UNORDERED"
[[ "$RC" -eq 0 && "$(gout deliver)" == "false" && "$(gout watermark)" == "$W" ]] && pass "N6: an out-of-order run list -> the watermark is the NEWEST run's head" || fail "N6: rc=$RC watermark=$(gout watermark) $(grep '::error::' "$TMP/glog" | head -c 200)"
# N4 (control, must pass before AND after): a manual dispatch still delivers with no watermark.
reset_gate_trees; GCOMPARE="$(gcompare 1)"; run_gate EVENT_NAME=workflow_dispatch STUB_RUNLIST_JSON="$WM_EMPTY_LIST"
[[ "$RC" -eq 0 && "$(gout deliver)" == "true" && -z "$(gout unproven)" ]] && pass "N4: workflow_dispatch + no watermark -> deliver=true (the manual arm is unchanged)" || fail "N4: rc=$RC deliver=$(gout deliver) unproven=$(gout unproven)"

# A1-A4 (CTO ruling D2): DIVERGED (a force-push / rewritten history) REFUSES whatever the render
# inputs look like: identical, a differing server type, an unreadable input, a differing template.
# No blob read and no main compare: the old blob arm is gone, and a skip on a diverged range would
# have been a conclusion drawn from a history the head is not on.
a_div() {  # $1 = row id; the trees are prepared by the caller; extra env passes through
  local id="$1"; shift
  GCOMPARE='{"status":"diverged","total_commits":2,"files":[]}'; run_gate "$@"
  refused_with "$id" ancestry
  [[ "$(blob_reads)" -eq 0 && "$(main_compares)" -eq 0 && -z "$(gout blob_results)" ]] && pass "$id: zero blob reads, zero main compares, no blob_results" || fail "$id: blob reads=$(blob_reads) main=$(main_compares) blob_results=$(gout blob_results)"
}
reset_gate_trees; a_div "A1(identical)"
grep -qF "as 'diverged'" "$TMP/glog" && grep -qF "Re-running cannot help" "$TMP/glog" && grep -qF -- "-f reason='<why>'" "$TMP/glog" && pass "A1: the ::error:: names 'diverged' and the deliberate re-fire, with -f reason=" || fail "A1: $(grep '::error::' "$TMP/glog" | head -c 250)"
reset_gate_trees
gmutate "$GBF/$VARS_REL" "re.sub(r'(variable \"registry_server_type\" \\{.*?\n  default = )\"cpx22\"', r'\\1\"cx23\"', s, count=1, flags=re.S)"
a_div "A2(differs)"
reset_gate_trees; a_div "A3(unreadable)" STUB_SHA_FAIL="$VARS_REL@$H"
reset_gate_trees
gmutate "$GBF/$CFG_REL" "s.replace('#cloud-config\\n', '#cloud-config\\n# rationale-only line (A4)\\n', 1)"
a_div "A4(template differs)"
# A5: BEHIND, the watermark still in main's history (watermark...main is ahead), and this run was
# CREATED BEFORE the watermark run (D1): a newer run already left the host current, so delivering
# would roll it back -> deliver=false, no blob reads.
RUN_OLDER=2025-12-31T23:00:00Z   # the default run-list fixture's watermark run is 2026-01-01T00:00:00Z
reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS=ahead STUB_RUN_CREATED="$RUN_OLDER"
[[ "$RC" -eq 0 && "$(gout deliver)" == "false" && -z "$(gout unproven)" && "$(blob_reads)" -eq 0 ]] && grep -qF 'roll the host back' "$TMP/glog" && pass "A5: behind + watermark...main ahead -> deliver=false, zero blob reads" || fail "A5: rc=$RC deliver=$(gout deliver) blob reads=$(blob_reads) $(tail -1 "$TMP/glog")"
[[ "$(main_compares)" -eq 1 ]] && pass "A5: exactly one compare against refs/heads/main" || fail "A5: main compares=$(main_compares)"
reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS=identical STUB_RUN_CREATED="$RUN_OLDER"
[[ "$RC" -eq 0 && "$(gout deliver)" == "false" && "$(blob_reads)" -eq 0 ]] && pass "A5b: behind + watermark...main identical -> deliver=false" || fail "A5b: rc=$RC deliver=$(gout deliver)"
# A6: behind, but the watermark is NOT in main's history any more (main was rewound) -> ancestry.
for _ms in behind diverged; do
  reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS="$_ms" STUB_RUN_CREATED="$RUN_OLDER"
  refused_with "A6($_ms)" ancestry
  [[ "$(blob_reads)" -eq 0 ]] && pass "A6($_ms): no blob reads" || fail "A6($_ms): blob reads=$(blob_reads)"
  grep -qF 'is then the only thing that moves the watermark' "$TMP/glog" && grep -qF -- "-f reason='<why>'" "$TMP/glog" && pass "A6($_ms): a watermark missing from main -> two re-runs, then the re-fire" || fail "A6($_ms): $(grep '::error::' "$TMP/glog" | head -c 250)"
done
# A6b (data FR2-D2): the watermark is off main AND this run's creation time cannot be read. The
# rewound-main arm must win: the timestamp arm would say "No re-fire is needed", yet the next push
# compares `diverged` (A1) and only a re-fire moves the watermark.
reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS=diverged STUB_RUN_CREATED=FAIL
refused_with A6b ancestry
grep -qF 'is then the only thing that moves the watermark' "$TMP/glog" && grep -qF -- "-f reason='<why>'" "$TMP/glog" && ! grep -qF 'No re-fire is needed' "$TMP/glog" && pass "A6b: off main + unreadable creation time -> the re-fire advice, never 'No re-fire is needed'" || fail "A6b: $(grep '::error::' "$TMP/glog" | head -c 250)"
# A7: the second compare fails, A7b: it answers a status outside the four -> ancestry.
reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS=FAIL STUB_RUN_CREATED="$RUN_OLDER"
refused_with A7 ancestry
reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS=sideways STUB_RUN_CREATED="$RUN_OLDER"
refused_with A7b ancestry
# A7c (test-design F5): the SECOND compare's status is closed to a token too: one carrying an
# annotation line is never echoed, mirroring A9b for the first compare.
reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS=$'ahead\n::warning::forged' STUB_RUN_CREATED="$RUN_OLDER"
refused_with A7c ancestry
! grep -q '^::warning::forged' "$TMP/glog" && grep -qF "watermark...main is 'malformed'" "$TMP/glog" && pass "A7c: a malformed main-compare status is not echoed as an annotation" || fail "A7c: forged annotation reached the log, or the status was not closed"
# A8: the compare answer has NO status; A9: an unknown status. Neither may read a blob.
reset_gate_trees; GCOMPARE='{"total_commits":1,"files":[]}'; run_gate
refused_with A8 ancestry
[[ "$(blob_reads)" -eq 0 && "$(main_compares)" -eq 0 ]] && pass "A8: no blob reads, no main compare" || fail "A8: blob reads=$(blob_reads) main=$(main_compares)"
reset_gate_trees; GCOMPARE='{"status":"sideways","total_commits":1,"files":[]}'; run_gate
refused_with A9 ancestry
[[ "$(blob_reads)" -eq 0 ]] && pass "A9: no blob reads" || fail "A9: blob reads=$(blob_reads)"
grep -qF 'wait for the next push' "$TMP/glog" && ! grep -qF 'only thing that moves the watermark' "$TMP/glog" && pass "A9: an unknown status -> re-run or the next push, not 'only a re-fire'" || fail "A9: $(grep '::error::' "$TMP/glog" | head -c 250)"
# A9b: a status that is not a closed token is never echoed (annotation injection) and still refuses.
reset_gate_trees; GCOMPARE='{"status":"ahead\n::warning::forged","total_commits":1,"files":[]}'; run_gate
refused_with A9b ancestry
! grep -q '^::warning::forged' "$TMP/glog" && pass "A9b: a malformed status is not echoed as an annotation" || fail "A9b: forged annotation reached the log"

# A10 (CTO ruling D1): BEHIND with main AHEAD, but this run was created AT or AFTER the watermark
# run. A skip would make this run the newest success and move the watermark BACK to an older head,
# so it refuses: ancestry, zero blob reads, and its own ::error:: (re-running cannot help).
for _rc in 2026-01-01T00:00:00Z 2026-02-01T00:00:00Z; do
  reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS=ahead STUB_RUN_CREATED="$_rc"
  refused_with "A10($_rc)" ancestry
  [[ "$(blob_reads)" -eq 0 ]] && grep -qF 'is newer than the watermark run' "$TMP/glog" && grep -qF 'a re-run keeps' "$TMP/glog" && pass "A10($_rc): zero blob reads; the ::error:: says newer-than-watermark and that a re-run cannot help" || fail "A10($_rc): blob reads=$(blob_reads) $(grep '::error::' "$TMP/glog" | head -c 250)"
  grep -qF 'No re-fire is needed' "$TMP/glog" && ! grep -qF -- "-f reason=" "$TMP/glog" && pass "A10($_rc): no re-fire advice" || fail "A10($_rc): re-fire advice on a current host"
  # (Ruling E2) the verdict has already posted to the owner issue, so "escalate there only if this
  # persists" would send the operator to post what is already there.
  grep -qF 'This verdict is also posted to the owner issue: close that issue once a later run of this workflow on main is green' "$TMP/glog" && ! grep -qF 'only if this persists' "$TMP/glog" && pass "A10($_rc): names the owner-issue copy and its close condition" || fail "A10($_rc): $(grep '::error::' "$TMP/glog" | tail -c 200)"
done
# A10b: this run's creation time cannot be read (HTTP 502) or is garbage -> ancestry, never a skip.
for _rc in FAIL not-a-timestamp; do
  reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS=ahead STUB_RUN_CREATED="$_rc"
  refused_with "A10b($_rc)" ancestry
  grep -qF 'creation time of this run' "$TMP/glog" && pass "A10b($_rc): the ::error:: names the unreadable creation time" || fail "A10b($_rc): $(grep '::error::' "$TMP/glog" | head -c 250)"
  grep -qF 'No re-fire is needed' "$TMP/glog" && ! grep -qF 'only thing that moves the watermark' "$TMP/glog" && ! grep -qF -- "-f reason=" "$TMP/glog" && pass "A10b($_rc): watermark still in main -> leave it red, no re-fire advice" || fail "A10b($_rc): re-fire advice on a current host"
  grep -qF 'This verdict is also posted to the owner issue: close that issue once a later run of this workflow on main is green' "$TMP/glog" && ! grep -qF 'only if this persists' "$TMP/glog" && pass "A10b($_rc): names the owner-issue copy and its close condition" || fail "A10b($_rc): $(grep '::error::' "$TMP/glog" | tail -c 200)"
done
# A10c: the WATERMARK run's createdAt is unusable (N5's fixture): the behind arm cannot order the two.
reset_gate_trees; GCOMPARE='{"status":"behind","total_commits":0,"files":[]}'; run_gate STUB_MAIN_STATUS=ahead STUB_RUN_CREATED="$RUN_OLDER" STUB_RUNLIST_JSON="$WM_BAD_TS"
refused_with A10c ancestry
grep -qF 'or of the watermark run could not be read as a timestamp' "$TMP/glog" && pass "A10c: the ::error:: names the unreadable creation time" || fail "A10c: $(grep '::error::' "$TMP/glog" | head -c 250)"
# A11 (test-design F1): an `identical` compare (a re-fire already delivered this SHA) with an empty
# file list is a plain deliver=false, never an ancestry refusal and never a main compare.
reset_gate_trees; GCOMPARE='{"status":"identical","total_commits":0,"files":[]}'; run_gate
[[ "$RC" -eq 0 && "$(gout deliver)" == "false" && -z "$(gout unproven)" && "$(main_compares)" -eq 0 ]] && pass "A11: identical + empty files -> deliver=false, rc 0, no unproven, no main compare" || fail "A11: rc=$RC deliver=$(gout deliver) unproven=$(gout unproven) main=$(main_compares)"

# --- verdict step (#11488): one gate-unproven arm, reason-keyed ---------------------------------
UNP=(JOB_STATUS=failure GATE_OUTCOME=failure PREFLIGHT_OUTCOME=skipped DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped)
# V17 (FQ-1): the per-input results belong to the cap refusal, the one arm whose gate reads a blob.
# Fed the gate's own K6 output, never a hand-written value.
run_verdict "${UNP[@]}" GATE_UNPROVEN=cap BLOB_RESULTS="$K6_BLOB" TARGETS= PRS= COMMITS=
if [[ "$RC" -eq 0 ]] && grep -q 'kind=gate-unproven' "$GH_LOG" && grep -qF 'file list was truncated' "$GH_LOG" && grep -qF 'cloud-init-registry.yml: identical, zot-registry.tf: identical, variables.tf: unreadable' "$GH_LOG"; then pass "V17: cap -> gate-unproven, the gate's per-input compare results printed"; else fail "V17: rc=$RC $(body | head -c 300)"; fi
grep -qF 'two re-runs' "$GH_LOG" && ! grep -q 'NOT live' "$GH_LOG" && ! grep -qF 'not an ancestor' "$GH_LOG" && pass "V17: the two-reruns stop; no NOT-live claim; not the ancestry text" || fail "V17: wording"
grep -qF 'deleted, renamed or turned into a symlink' "$GH_LOG" && pass "V17: a persistent unreadable input names a deleted/renamed/symlinked input, not only an unreachable commit" || fail "V17: persistent-unreadable cause"
# V17c (test-design G3): the gate's own K6f output, the one carrying `differs`.
run_verdict "${UNP[@]}" GATE_UNPROVEN=cap BLOB_RESULTS="$K6F_BLOB" TARGETS= PRS= COMMITS=
grep -qF 'cloud-init-registry.yml: differs, zot-registry.tf: identical, variables.tf: unreadable' "$GH_LOG" && pass "V17c: cap with a differing input -> the verdict prints 'differs' for it" || fail "V17c: $(body | head -c 300)"
# V22 (AN-5/PR-5): what a CURRENT gate produces for ancestry: nothing was compared. The body must
# still name a way out: re-run and stop, the diverged and newer-run cases, then a deliberate
# re-fire (with the required -f reason=) and escalation on the owner issue.
run_verdict "${UNP[@]}" GATE_UNPROVEN=ancestry BLOB_RESULTS= TARGETS= PRS= COMMITS=
if grep -qF 'No render input was compared' "$GH_LOG" && grep -qF 'stop after two re-runs' "$GH_LOG" && grep -qF "registry-host-replace-dispatch.yml --ref main -f reason='<why>'" "$GH_LOG" && grep -qF 'escalate that decision on the owner issue' "$GH_LOG" && grep -qF 'names `diverged`' "$GH_LOG" && grep -qF 'a re-run keeps its creation time' "$GH_LOG"; then pass "V22: ancestry with nothing compared -> re-run/stop, diverged + newer-run cases, re-fire with -f reason=, escalate"; else fail "V22: $(body | head -c 300)"; fi
! grep -qF 'If an input is unreadable' "$GH_LOG" && ! grep -qF "compare result" "$GH_LOG" && pass "V22: no per-input results or advice when no input was compared" || fail "V22: per-input text on a no-compare refusal"
grep -qF 'no re-fire is needed' "$GH_LOG" && grep -qF 'could not be shown to be in main' "$GH_LOG" && pass "V22: the re-fire is reserved for diverged and a watermark missing from main" || fail "V22: recovery split"
run_verdict "${UNP[@]}" GATE_UNPROVEN=ancestry BLOB_RESULTS="$K6_BLOB" TARGETS= PRS= COMMITS=
! grep -qF 'compare result' "$GH_LOG" && ! grep -qF 'variables.tf: unreadable' "$GH_LOG" && pass "V22: ancestry ignores blob_results (only the cap arm reads it)" || fail "V22: ancestry printed blob_results"
run_verdict "${UNP[@]}" GATE_UNPROVEN=cap BLOB_RESULTS="$K6C_BLOB" TARGETS= PRS= COMMITS=
grep -qF 'cloud-init-registry.yml: unreadable, zot-registry.tf: not compared, variables.tf: not compared' "$GH_LOG" && pass "V17b: cap with the first input unreadable -> the later inputs print 'not compared'" || fail "V17b: $(body | head -c 300)"
run_verdict "${UNP[@]}" GATE_UNPROVEN=cap BLOB_RESULTS='identical,x<y>,identical' TARGETS= PRS= COMMITS=
grep -qF 'not reported in a readable form' "$GH_LOG" && ! grep -qF 'x<y>' "$GH_LOG" && ! grep -qF 'cloud-init-registry.yml: identical' "$GH_LOG" && pass "V17b: blob_results outside the closed tokens -> never echoed" || fail "V17b: injection"
# (test-design G4) Three valid tokens with a payload glued to either END: only the regex's ^ and $
# anchors refuse these, so each one separates an anchored regex from an unanchored one.
for _br in 'identical,identical,identical<b>' '<b>identical,identical,identical'; do
  run_verdict "${UNP[@]}" GATE_UNPROVEN=cap BLOB_RESULTS="$_br" TARGETS= PRS= COMMITS=
  grep -qF 'not reported in a readable form' "$GH_LOG" && ! grep -qF '<b>' "$GH_LOG" && pass "V17b($_br): a payload at either end -> not echoed raw" || fail "V17b($_br): $(body | head -c 300)"
done
run_verdict "${UNP[@]}" GATE_UNPROVEN=watermark-unreadable TARGETS= PRS= COMMITS=
grep -q 'kind=gate-unproven' "$GH_LOG" && grep -qF 'could not be read' "$GH_LOG" && grep -qF 'two re-runs' "$GH_LOG" && grep -qF 'gh run rerun' "$GH_LOG" && grep -qF 'escalate on the owner issue' "$GH_LOG" && pass "V18: watermark-unreadable -> rerun, stop after two re-runs, then escalate" || fail "V18: $(grep -o 'kind=[a-z-]*' "$GH_LOG" | head -1)"
run_verdict "${UNP[@]}" GATE_UNPROVEN=no-watermark TARGETS= PRS= COMMITS=
grep -q 'kind=gate-unproven' "$GH_LOG" && grep -qF 'Leaving this red is safe' "$GH_LOG" && grep -qF -- "gh workflow run registry-host-replace-dispatch.yml --ref main -f reason='<why>'" "$GH_LOG" && pass "V19: no-watermark -> safe-to-leave-red + the exact re-fire line, with the required -f reason=" || fail "V19: wording"
! grep -qF 'For a transient cause, re-run' "$GH_LOG" && ! grep -qF 'to deliver again' "$GH_LOG" && pass "V19: no 're-run' advice (re-running cannot help)" || fail "V19: contradicting re-run advice present"
run_verdict "${UNP[@]}" GATE_UNPROVEN='future<b>' TARGETS= PRS= COMMITS=
grep -q 'kind=gate-unproven' "$GH_LOG" && ! grep -q 'kind=gate-failed' "$GH_LOG" && grep -qF 'future&lt;b&gt;' "$GH_LOG" && ! grep -qF 'future<b>' "$GH_LOG" && pass "V20: an unknown reason -> generic gate-unproven text printing the escaped raw value" || fail "V20: $(grep -o 'kind=[a-z-]*' "$GH_LOG" | head -1)"
# V21 (Rulings R5 and E2): a standing condition is about the watermark or the run history, not
# this push's diff, so later pushes inherit it (only a force-push rewinding main causes its own
# `ancestry`) and the PR comment alone can miss it: it ALSO reaches the owner issue (no-watermark,
# diverged and a watermark off main recur until a re-fire; a transient case adds one comment to
# the open owner issue, or opens one when none is open). No contributor text (the commit
# subjects) is published on either surface.
for _r in no-watermark watermark-unreadable ancestry; do
  run_verdict "${UNP[@]}" GATE_UNPROVEN="$_r"
  if grep -q 'issues/8272/comments' "$GH_LOG" && grep -q 'issue list' "$GH_LOG" && grep -q 'issue create' "$GH_LOG"; then pass "V21($_r): PR comment AND the owner issue"; else fail "V21($_r): $(grep -c 'comments' "$GH_LOG") comments, $(grep -c 'issue create' "$GH_LOG") creates"; fi
  ! grep -qF 'Delivering:' "$GH_LOG" && ! grep -qF '&#64;bob' "$GH_LOG" && pass "V21($_r): no 'Delivering:' line and no commit subjects" || fail "V21($_r): contributor text published"
done
run_verdict "${UNP[@]}" GATE_UNPROVEN=cap
grep -q 'issues/8272/comments' "$GH_LOG" && ! grep -q 'issue create' "$GH_LOG" && pass "V21: cap is push-caused -> the PR only" || fail "V21: cap targeting"
! grep -qF 'Close this issue once' "$GH_LOG" && pass "V21b: a PR-only verdict carries no owner-issue close instruction" || fail "V21b: close instruction on a PR comment"
# V21b (agent-native FR2-AN-2): no workflow step closes the owner issue, so its body names the exit.
# One standing run writes the PR comment AND creates the issue; only the issue carries the line.
run_verdict "${UNP[@]}" GATE_UNPROVEN=ancestry
[[ "$(grep -cF 'Close this issue once a later run of this workflow on main is green' "$GH_LOG")" -eq 1 ]] && grep -qF 'issue create' "$GH_LOG" && pass "V21b: the owner issue body (only) says to close it once a later run on main is green" || fail "V21b: close-line count=$(grep -cF 'Close this issue once' "$GH_LOG")"
GH_OWNER=4100 run_verdict "${UNP[@]}" GATE_UNPROVEN=no-watermark TARGETS= PRS= COMMITS=
grep -q 'issues/4100/comments' "$GH_LOG" && grep -qF 'Close this issue once' "$GH_LOG" && pass "V21b: a comment on the open owner issue carries the close line too" || fail "V21b: owner comment lacks the close line"
# V21b (data E-D1, agent-native ESC-AN-1): the STANDING close line is true only for STANDING kinds.
# An `unverified` run is itself green (a later green run proves nothing about the host), and after
# an `apply-failed` the next push can be a green skip with the host still dark. Each no-target
# owner issue carries its own exit, or none.
_STAND='Close this issue once a later run of this workflow on main is green'
run_verdict JOB_STATUS=success APPLY_CONCLUSION=unverified APPLY_RUN=777 TARGETS= PRS= COMMITS=
grep -qF 'issue create' "$GH_LOG" && grep -q 'kind=unverified' "$GH_LOG" && ! grep -qF "$_STAND" "$GH_LOG" && grep -qF 'Close this issue once apply run 777 is read as success (`gh run view 777 --json conclusion`)' "$GH_LOG" && pass "V21b(unverified): the owner issue says to close once apply run 777 reads success, not on a later green run" || fail "V21b(unverified): $(grep -oF 'Close this issue once' "$GH_LOG" | wc -l) close lines, create=$(grep -c 'issue create' "$GH_LOG")"
run_verdict JOB_STATUS=success APPLY_CONCLUSION=unverified APPLY_RUN= TARGETS= PRS= COMMITS=
grep -qF 'issue create' "$GH_LOG" && ! grep -qF "$_STAND" "$GH_LOG" && grep -qF "Close this issue once the dispatched apply run (apply-web-platform-infra.yml's run list) is read as success" "$GH_LOG" && pass "V21b(unverified, no run id): close once the dispatched apply run reads success" || fail "V21b(unverified, no run id): $(grep -c 'issue create' "$GH_LOG") creates"
run_verdict JOB_STATUS=failure POLL_OUTCOME=failure APPLY_RUN=999 APPLY_CONCLUSION=failure TARGETS= PRS= COMMITS=
grep -qF 'issue create' "$GH_LOG" && grep -q 'kind=apply-failed' "$GH_LOG" && ! grep -qF "$_STAND" "$GH_LOG" && ! grep -qF 'Close this issue once' "$GH_LOG" && grep -qF 'Do not close this issue until the registry host is confirmed serving' "$GH_LOG" && pass "V21b(apply-failed): the owner issue says do not close until the host is confirmed serving" || fail "V21b(apply-failed): $(grep -c 'issue create' "$GH_LOG") creates"
run_verdict JOB_STATUS=failure PREFLIGHT_OUTCOME=failure DISPATCH_OUTCOME=skipped POLL_OUTCOME=skipped TARGETS= PRS= COMMITS=
grep -qF 'issue create' "$GH_LOG" && grep -q 'kind=refused' "$GH_LOG" && ! grep -qF 'Close this issue' "$GH_LOG" && ! grep -qF 'Do not close this issue' "$GH_LOG" && pass "V21b(refused): a non-standing owner issue gets no close line" || fail "V21b(refused): a close line on a refused owner issue"
# V23 (AN-6/PR-2/CQ-4): a STANDING verdict that posted to its PR and then could not create the owner
# issue must not claim "no PR or tracker could be derived ... this run is the only record".
GH_CREATE_RC=1 run_verdict "${UNP[@]}" GATE_UNPROVEN=no-watermark
if [[ "$RC" -eq 1 ]] && grep -qF '::error::this standing-condition verdict also belongs on the owner issue, beside target(s) #8272' "$TMP/log" && ! grep -qF 'no PR or tracker could be derived' "$TMP/log" && ! grep -qF 'this run is the only record' "$TMP/log"; then pass "V23: standing + PR target + failed owner create -> names the PR copy, no false 'only record'"; else fail "V23: rc=$RC $(grep '::error::' "$TMP/log" | head -c 250)"; fi
GH_CREATE_RC=1 run_verdict "${UNP[@]}" GATE_UNPROVEN=cap TARGETS= PRS= COMMITS=
[[ "$RC" -eq 1 ]] && grep -qF '::error::no PR or tracker could be derived for this delivery AND the owner issue could not be created — this run is the only record' "$TMP/log" && pass "V23: no target + failed owner create -> 'this run is the only record' (unchanged)" || fail "V23 control: rc=$RC $(grep '::error::' "$TMP/log" | head -c 250)"
# V24 (PR-3): the marker carries the reason as a closed token; an unknown reason is `unknown`, never raw.
for _r in cap ancestry watermark-unreadable no-watermark 'future<b>'; do
  _want="$_r"; [[ "$_r" == 'future<b>' ]] && _want=unknown
  run_verdict "${UNP[@]}" GATE_UNPROVEN="$_r" TARGETS= PRS= COMMITS=
  grep -qF -- "kind=gate-unproven attempt=1 reason=${_want} -->" "$GH_LOG" && pass "V24($_want): marker carries reason=${_want}" || fail "V24($_want): $(grep -o '<!-- registry-delivery[^>]*>' "$GH_LOG" | head -1)"
done

# VS: the reason set is CLOSED on both sides. Every unproven value the gate can write (always a
# literal `unproven=<x>`; no write is computed) has a verdict `case` arm, and vice versa; a generic
# `*)` arm exists for anything else; and the runbook's `gate-unproven` row names every token.
VS="$(python3 - "$TMP/gate.sh" "$TMP/verdict.sh" "$ROOT/knowledge-base/engineering/operations/runbooks/registry-host-replace-dispatch.md" <<'PY3'
import re, sys
g = open(sys.argv[1]).read(); v = open(sys.argv[2]).read()
# The runbook's `gate-unproven` row must name every reason token too (PR-3), as `token`.
row = next((l for l in open(sys.argv[3]).read().splitlines() if l.startswith("| `gate-unproven` |")), "")
code = "\n".join(l for l in g.splitlines() if not l.lstrip().startswith("#"))
lits = set(re.findall(r'echo "unproven=([a-z-]+)"', code))
nonlit = re.findall(r'unproven=\$', code)
m = re.search(r'case "\$GATE_UNPROVEN" in\n(.*?)\n\s*esac', v, re.S)
arms = set(re.findall(r'^\s*([a-z*][a-z-]*)\)', m.group(1), re.M)) if m else set()
want = {"cap", "ancestry", "watermark-unreadable", "no-watermark"}
missing_rb = sorted(t for t in want if f"`{t}`" not in row)
ok = lits == want and len(nonlit) == 0 and (arms - {"*"}) == want and "*" in arms and row and not missing_rb
print(("OK" if ok else "BAD"), sorted(lits), len(nonlit), sorted(arms), "runbook-missing:", missing_rb)
PY3
)"
[[ "$VS" == OK* ]] && pass "VS: the unproven reason set is closed on both sides ($VS)" || fail "VS: $VS"

# --- anti-vacuity: helper self-test + a floor that reads the append-only ledger ---------------
_cp=$PASS; _cf=$FAIL; _cl=${#FAILURES[@]}
pass "canary: pass() counts"; fail "canary: fail() counts (EXPECTED)"
if [[ "$PASS" -ne $((_cp+1)) || "$FAIL" -ne $((_cf+1)) || "${#FAILURES[@]}" -ne $((_cl+1)) ]]; then
  printf '  FATAL: the assertion helpers are not counting — every verdict above is void.\n' >&2; exit 2
fi
FAIL=$((FAIL-1)); unset 'FAILURES[-1]'
# 166 = main's 64 + the 102 #11488 rows (N, A, K6/K6c/K6f blob_results, V17-V24, VS, after the
# review's D1/D2/E2 rulings, the round-2 and round-3 fixes, and the escalation round's A10/A10b
# owner-issue rows and four V21b per-kind close-line rows), counted from a green run.
# A literal bound adjacent to the test, reported by a direct printf + exit 1 (never through the
# helpers it backstops), so scripts/guard-vacuity-floor.test.sh can construct its mutant.
if [[ "$PASS" -lt 166 ]]; then
  printf '  FATAL: anti-vacuity: only %s passes; the floor is 166 (fix the dispatch, do not lower it).\n' "$PASS" >&2
  exit 1
fi
echo "=== Results: $PASS/$((PASS+FAIL)) passed, $FAIL failed ==="
[[ "${#FAILURES[@]}" -eq 0 ]]
