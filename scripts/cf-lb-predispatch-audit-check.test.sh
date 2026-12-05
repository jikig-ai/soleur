#!/usr/bin/env bash
# cf-lb-predispatch-audit-check.test.sh — Guard 4 of PR #13387 (#13351): `cf-lb-overlay.yml mode=serve`
# refuses without a valid CLO pre-dispatch audit.
#
# Drives scripts/cf-lb-predispatch-audit-check.sh against synthesized audit files
# (cq-test-fixtures-synthesized-only) with a stubbed `gh` that REJECTS (exit 64) any argv it does not
# model, and a fixed NOW_EPOCH so no row depends on the wall clock. Every refusal row starts from the
# must-PASS fixture and changes ONE thing, then asserts rc=1 AND the exact `reason=<word>`, so a refusal
# for another reason is red. The workflow's own `run:` body is executed too, under the runner's shell
# (`bash --noprofile --norc -eo pipefail`), with the step env read from the workflow file.
#
# Registered in scripts/test-all.sh (scripts/*.test.sh is not globbed).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GATE="$ROOT/scripts/cf-lb-predispatch-audit-check.sh"
WF="$ROOT/.github/workflows/cf-lb-overlay.yml"
RUNBOOK="$ROOT/knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md"

TMP="$(mktemp -d -t cf-lb-predispatch.XXXXXXXX)" || exit 2
trap 'rm -rf "$TMP"' EXIT
fail=0
checks=0
ok() { checks=$((checks+1)); if [[ "$2" -eq "$3" ]]; then echo "ok: $1"; else echo "FAIL: $1 (want rc $3, got $2)"; fail=1; fi; }

# Instrument self-test: both outcomes of ok() must move their own state before any verdict is read.
ok "instrument self-test (a match)" 0 0 >/dev/null; st_pass=$fail
ok "instrument self-test (a mismatch)" 1 0 >/dev/null; st_fail=$fail
if [[ "$st_pass" -ne 0 || "$st_fail" -ne 1 || "$checks" -ne 2 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: ok() left fail=%s/%s checks=%s\n' "$st_pass" "$st_fail" "$checks"; exit 1
fi
fail=0
checks=0

# --- fixed clock -------------------------------------------------------------------------------------
NOW="$(date -u -d 2026-12-02T15:00:00Z +%s)"
TODAY=2026-12-02
YDAY=2026-12-01
REPO=jikig-ai/soleur
RUN_ID=9001
TOK=tok-synthetic-predispatch

# --- gh stub -------------------------------------------------------------------------------------------
# Models exactly two reads; anything else is recorded in $STUB/bad and exits 64.
#   gh issue view <n> -R <repo> --json state --jq .state          -> $STUB/issue.<n> (FAIL = exit 1;
#                                                                   $STUB/issue.<n>.rc = exit code after printing)
#   gh run list -R <repo> --workflow cf-lb-overlay.yml --created >=<yday> --limit 200
#              --json databaseId,displayTitle,status,conclusion  -> $STUB/runs.json (FAIL = exit 1;
#                                                                   $STUB/runs.rc = exit code after printing)
STUB="$TMP/stub"; mkdir -p "$STUB/bin"
cat > "$STUB/bin/gh" <<'SHIM'
#!/bin/bash
bad() { printf '%s\n' "$1: $*" >> "$STUB/bad"; exit 64; }
[[ "${GH_TOKEN:-}" == "$STUB_TOKEN" ]] || bad "token"
printf '%s\n' "$*" >> "$STUB/calls"
if [[ $# -eq 9 && "$1" == issue && "$2" == view && "$4" == -R && "$5" == "$STUB_REPO" && "$6" == --json && "$7" == state && "$8" == --jq && "$9" == .state ]]; then
  [[ "$3" =~ ^[0-9]+$ && -e "$STUB/issue.$3" ]] || bad "unmodelled issue $3"
  [[ "$(cat "$STUB/issue.$3")" != FAIL ]] || exit 1
  cat "$STUB/issue.$3"; exit "$(cat "$STUB/issue.$3.rc" 2>/dev/null || echo 0)"
fi
if [[ $# -eq 12 && "$1 $2" == "run list" && "$3" == -R && "$4" == "$STUB_REPO" && "$5" == --workflow && "$6" == cf-lb-overlay.yml \
      && "$7" == --created && "$8" == ">=$STUB_YDAY" && "$9" == --limit && "${10}" == 200 && "${11}" == --json \
      && "${12}" == databaseId,displayTitle,status,conclusion ]]; then
  [[ -e "$STUB/runs.json" ]] || bad "no runs fixture"
  [[ "$(cat "$STUB/runs.json")" != FAIL ]] || exit 1
  cat "$STUB/runs.json"; exit "$(cat "$STUB/runs.rc" 2>/dev/null || echo 0)"
fi
bad "argv" "$@"
SHIM
chmod +x "$STUB/bin/gh"

# --- fixtures ------------------------------------------------------------------------------------------
WS="$TMP/ws"
AUD_DIR="$WS/knowledge-base/legal/audits"
mkdir -p "$AUD_DIR"
P_OK="knowledge-base/legal/audits/${TODAY}-clo-predispatch-13351.md"
# Must-PASS (not the canonical template): today's date, read_utc 11 h old, owner and alias rows only, the
# acceptance keys present while #13364/#13365 are OPEN, #13389 CLOSED.
FM_OK='---
title: "CLO pre-dispatch re-evaluation (synthetic fixture)"
read_utc: 2026-12-02T04:00:00Z
finding_a: accepted-for-dispatch
finding_b: "accepted-for-dispatch; interim_cure: D28"
d39_read: "synthetic D39 read 2026-12-02, count=0"
---'
BODY_OK='
## Classification read

The query returns the hash prefix and the creation month only. Rows the owner has not classified read unclassified.

| hash prefix | created | class |
|---|---|---|
| a1b2c3 | 2026-05 | owner |
| d4e5f6 | 2026-06 | owner'"'"'s alias |
'
AUD_OK="${FM_OK}
${BODY_OK}"
ROW_ARMS='| 0f9e8d | 2026-09 | arms-length |'
COUNSEL='external_counsel: https://github.com/jikig-ai/soleur/issues/13350#issuecomment-7000001'

# runs: the current run (in progress, its own title carries the path), another path's success, and a
# failed serve of another path. Any completed run naming THIS path spends it (reused), whatever its conclusion.
runs_json() { # <extra json objects, comma-led or empty>
  printf '[{"databaseId":%s,"displayTitle":"CF LB overlay ga-pool-update serve %s","status":"in_progress","conclusion":""},' "$RUN_ID" "$P_OK"
  printf '{"databaseId":8001,"displayTitle":"CF LB overlay ga-pool-update serve knowledge-base/legal/audits/%s-clo-predispatch-13351-r1.md","status":"completed","conclusion":"success"},' "$TODAY"
  printf '{"databaseId":8002,"displayTitle":"CF LB overlay ga-pool-update serve knowledge-base/legal/audits/%s-clo-predispatch-13351-r3.md","status":"completed","conclusion":"failure"},' "$TODAY"
  printf '{"databaseId":8003,"displayTitle":"CF LB overlay ga-pool-update","status":"completed","conclusion":"success"}%s]' "${1:-}"
}

reset_stub() {
  rm -f "$STUB"/issue.* "$STUB/runs.json" "$STUB/runs.rc" "$STUB/bad" "$STUB/calls"
  : > "$STUB/calls"
  printf OPEN > "$STUB/issue.13364"; printf OPEN > "$STUB/issue.13365"; printf CLOSED > "$STUB/issue.13389"
  runs_json > "$STUB/runs.json"
}
write_audit() { # <relpath> <content>
  mkdir -p "$(dirname "$WS/$1")"
  printf '%s' "$2" > "$WS/$1"
}

OUT=""; RC=0
# gate_run [VAR=value ...] — runs the gate with the baseline env, overridden by the arguments.
gate_run() {
  : > "$TMP/sum"
  OUT="$(env PATH="$STUB/bin:$PATH" STUB="$STUB" STUB_TOKEN="$TOK" STUB_REPO="$REPO" STUB_YDAY="$YDAY" \
    GH_TOKEN="$TOK" GITHUB_REF=refs/heads/main GITHUB_REPOSITORY="$REPO" GITHUB_RUN_ID="$RUN_ID" GITHUB_RUN_ATTEMPT=1 \
    GITHUB_WORKSPACE="$WS" GITHUB_STEP_SUMMARY="$TMP/sum" NOW_EPOCH="$NOW" PREDISPATCH_AUDIT="$P_OK" \
    "$@" bash "$GATE" 2>&1)"; RC=$?
}
# refuse_row <label> <reason> [VAR=value ...] — expects rc 1, the exact reason in output AND summary.
# Review ruling R2-6: once the input names a path, this run's title carries it and the run spends it, so
# EVERY such refusal line (the ::error:: line and the summary line) ENDS with one `next:` saying the path
# is spent and to dispatch a -r<n> copy. Only missing_input and bad_path come before the binding; a
# bad_path row whose input still contains a well-formed path sets WANT_SPENT=<that path>. Arms with a
# first step of their own put it first in the same `next:`. run_name_unbound is the one post-binding
# exception (ruling R3-10): this run's title does not carry the path, so the reuse read does not count
# this run against it, and that line names the run-name fix and no spent path.
declare -A SPENT_SEEN=()
WANT_SPENT=""
refuse_row() {
  local label="$1" reason="$2"; shift 2
  gate_run "$@"
  local re="predispatch_audit_refused reason=${reason}( |$)"
  local spent_path="" a
  case "$reason" in
    missing_input | bad_path) spent_path="$WANT_SPENT" ;;
    run_name_unbound) spent_path="" ;;
    *) spent_path="$P_OK"; for a in "$@"; do [[ "$a" == PREDISPATCH_AUDIT=* ]] && spent_path="${a#PREDISPATCH_AUDIT=}"; done ;;
  esac
  local step=""
  case "$reason" in
    unclassified) step="the owner classifies each such account and the CLO agent makes a new read" ;;
    product_blocker_open) step="merge the #13389 fix and close it" ;;
    concurrent_serve) step="let that run finish or cancel it" ;;
    run_name_unbound) step="fix the run-name template in cf-lb-overlay.yml so the run title carries the predispatch_audit input, then dispatch a new run with the same path (this run's title does not carry it, so the reuse read does not count this run)" ;;
  esac
  local suffix_ok=1 l
  for l in "$(grep -E "$re" <<<"$OUT" | head -1)" "$(grep -E "$re" "$TMP/sum" | head -1)"; do
    [[ "$(grep -o 'next:' <<<"$l" | wc -l)" -le 1 ]] || suffix_ok=0
    if [[ -n "$spent_path" ]]; then
      [[ "$l" == *". next: ${step:+$step; }this run named $spent_path, so that path is spent whatever the outcome (a path serves once) — file a fresh audit as a -r<n> copy on main and dispatch a new run with it, not a re-run" ]] || suffix_ok=0
    else
      [[ "$l" != *spent* ]] || suffix_ok=0
      if [[ -n "$step" ]]; then [[ "$l" == *". next: $step" ]] || suffix_ok=0; fi
    fi
  done
  if [[ "$RC" -eq 1 ]] && grep -qE "$re" <<<"$OUT" && grep -qE "$re" "$TMP/sum" && [[ ! -e "$STUB/bad" ]] \
     && (( suffix_ok )); then
    [[ -z "$spent_path" ]] || SPENT_SEEN[$reason]=1
    ok "$label (reason=$reason)" 0 0
  else
    echo "  rc=$RC bad=$(cat "$STUB/bad" 2>/dev/null) out=$(head -c 600 <<<"$OUT")"
    ok "$label (want rc 1, reason=$reason)" 1 0
  fi
}
# pass_row <label> [VAR=value ...] — expects rc 0, the ok line, and all three issue reads plus the run list.
pass_row() {
  local label="$1"; shift
  gate_run "$@"
  local n_issue n_runs
  n_issue="$(grep -cE '^issue view (13364|13365|13389) ' "$STUB/calls")"
  n_runs="$(grep -cE '^run list ' "$STUB/calls")"
  if [[ "$RC" -eq 0 && "$OUT" == *"predispatch_audit_ok path="* && "$n_issue" -eq 3 && "$n_runs" -eq 1 && ! -e "$STUB/bad" ]] \
     && grep -q 'predispatch_audit_ok' "$TMP/sum"; then
    ok "$label" 0 0
  else
    echo "  rc=$RC issue_reads=$n_issue run_lists=$n_runs bad=$(cat "$STUB/bad" 2>/dev/null) out=$(head -c 600 <<<"$OUT")"
    ok "$label (want rc 0 with every read made)" 1 0
  fi
}

[[ -f "$GATE" ]] || { echo "FAIL: $GATE does not exist"; ok "the gate script exists" 1 0; echo "FAILURES PRESENT"; exit 1; }

# Self-tests: a row helper given a false expectation must fail.
reset_stub; write_audit "$P_OK" "$AUD_OK"
st_f=$fail; refuse_row "self-test" no_such_reason >/dev/null; [[ "$fail" -eq 1 ]] || { echo "[FATAL] INSTRUMENT BROKEN: refuse_row passed a PASS fixture"; exit 1; }
fail=$st_f; checks=$((checks-1))
st_f=$fail; pass_row "self-test" GITHUB_REF=refs/heads/x >/dev/null; [[ "$fail" -eq 1 ]] || { echo "[FATAL] INSTRUMENT BROKEN: pass_row passed a refusal"; exit 1; }
fail=$st_f; checks=$((checks-1))

# --- must-PASS ----------------------------------------------------------------------------------------
reset_stub; write_audit "$P_OK" "$AUD_OK"
pass_row "must-PASS: today, read 11 h old, owner+alias rows, acceptance keys while #13364/#13365 open, #13389 closed"
reset_stub; P_R1="knowledge-base/legal/audits/${TODAY}-clo-predispatch-13351-r2.md"; write_audit "$P_R1" "$AUD_OK"
printf '[{"databaseId":%s,"displayTitle":"CF LB overlay ga-pool-update serve %s","status":"in_progress","conclusion":""}]' "$RUN_ID" "$P_R1" > "$STUB/runs.json"
pass_row "PASS: the -r<n> re-dispatch suffix (CTO B-8)" PREDISPATCH_AUDIT="$P_R1"
reset_stub; write_audit "$P_OK" "${AUD_OK/2026-12-02T04:00:00Z/2026-12-02T03:00:00Z}"
pass_row "PASS: read exactly 12 h old (no more than 12 h)"
reset_stub; printf CLOSED > "$STUB/issue.13364"; printf CLOSED > "$STUB/issue.13365"
write_audit "$P_OK" "$(printf '%s\n' "$FM_OK" | grep -vE '^(finding_a|finding_b|d39_read):')
${BODY_OK}"
pass_row "PASS: #13364 and #13365 closed, no acceptance keys"
reset_stub; printf CLOSED > "$STUB/issue.13364"; printf CLOSED > "$STUB/issue.13365"
write_audit "$P_OK" "${FM_OK/read_utc:/${COUNSEL}
read_utc:}
${BODY_OK}${ROW_ARMS}
"
pass_row "PASS: an arms-length row with a #13350 counsel answer and both findings closed"
reset_stub; printf CLOSED > "$STUB/issue.13364"; printf CLOSED > "$STUB/issue.13365"
write_audit "$P_OK" "${FM_OK/read_utc:/external_counsel: declined-by-owner 2026-12-01
read_utc:}
${BODY_OK}${ROW_ARMS}
"
pass_row "PASS: an arms-length row with a recorded owner decline"

# --- Guard 4 mutation matrix rows ----------------------------------------------------------------------
reset_stub
write_audit "$P_OK" "${FM_OK}
| hash prefix | created | class |
|---|---|---|
| a1b2c3 | 2026-05 | unclassified |
"
refuse_row "G4-1: a row carries unclassified" unclassified
reset_stub; write_audit "$P_OK" "${AUD_OK}| 9a8b7c | 2026-10 | unclassified |
"
refuse_row "G4-3: first row classified, SECOND row unclassified" unclassified
reset_stub; write_audit "$P_OK" "${AUD_OK}| 9a8b7c | 2026-10 | Unclassified |
"
refuse_row "unclassified is matched case-insensitively" unclassified
reset_stub; P_Y="knowledge-base/legal/audits/${YDAY}-clo-predispatch-13351.md"; write_audit "$P_Y" "$AUD_OK"
refuse_row "G4-4: filename dated yesterday" stale_date PREDISPATCH_AUDIT="$P_Y"
reset_stub; printf CLOSED > "$STUB/issue.13364"; printf CLOSED > "$STUB/issue.13365"
write_audit "$P_OK" "${AUD_OK}${ROW_ARMS}
"
refuse_row "G4-5: an arms-length row with no external_counsel (findings closed)" no_external_counsel
reset_stub; write_audit "$P_OK" "$(printf '%s\n' "$FM_OK" | grep -v '^finding_b:')
${BODY_OK}"
refuse_row "G4-6: #13364 open and no finding_b key" finding_b_open
reset_stub; runs_json ',{"databaseId":8100,"displayTitle":"CF LB overlay ga-pool-update serve '"$P_OK"'","status":"completed","conclusion":"success"}' > "$STUB/runs.json"
write_audit "$P_OK" "$AUD_OK"
refuse_row "G4-7: the path in a prior successful serve run" reused
for concl in failure cancelled skipped timed_out startup_failure ""; do
  reset_stub; runs_json ',{"databaseId":8102,"displayTitle":"CF LB overlay ga-pool-update serve '"$P_OK"'","status":"completed","conclusion":"'"$concl"'"}' > "$STUB/runs.json"
  refuse_row "G4-7c: the path in a prior completed serve run (conclusion '${concl:-<empty>}')" reused
done
# A re-run keeps the run id, so the self-exclusion would pass it: any attempt after the first refuses.
reset_stub
refuse_row "G4-7d: a re-run (attempt 2) of this run" reused GITHUB_RUN_ATTEMPT=2
refuse_row "G4-7d: a re-run (attempt 10) of this run" reused GITHUB_RUN_ATTEMPT=10
for ba in "" 0 01 1a " 1" -1; do
  refuse_row "run attempt '${ba:-<empty>}' is unreadable" no_run_attempt GITHUB_RUN_ATTEMPT="$ba"
done
for st in queued in_progress waiting pending requested; do
  reset_stub; runs_json ',{"databaseId":8101,"displayTitle":"CF LB overlay ga-pool-update serve '"$P_OK"'","status":"'"$st"'","conclusion":""}' > "$STUB/runs.json"
  refuse_row "G4-7b: the path in a $st serve run" concurrent_serve
done
reset_stub
refuse_row "G4-8: the ref is not main" ref_not_main GITHUB_REF=refs/heads/feat-x
refuse_row "G4-8: a tag ref named main" ref_not_main GITHUB_REF=refs/tags/main
reset_stub; printf OPEN > "$STUB/issue.13389"
refuse_row "G4-9: #13389 open while every legal key is present (no key bypasses it)" product_blocker_open
reset_stub; printf OPEN > "$STUB/issue.13389"; printf CLOSED > "$STUB/issue.13364"; printf CLOSED > "$STUB/issue.13365"
refuse_row "G4-9: #13389 open while both finding issues are closed" product_blocker_open
# Harness row: a stub gh that prints nothing must make the reuse row RED, never PASS.
reset_stub; : > "$STUB/runs.json"
refuse_row "harness: an empty run list fails closed" run_list_unreadable

# --- every other fail-closed branch, one isolating fixture each --------------------------------------
reset_stub
refuse_row "no input" missing_input PREDISPATCH_AUDIT=
# A malformed input that still contains a well-formed path spends THAT path (the reuse read matches run
# titles by substring), so its refusal names it as spent; one that contains none names nothing.
for bp in "knowledge-base/legal/audits/2026-12-02-clo-predispatch-x.md" \
          "knowledge-base/legal/2026-12-02-clo-predispatch-13351.md" \
          "knowledge-base/legal/audits/../audits/2026-12-02-clo-predispatch-13351.md" \
          "knowledge-base/legal/audits/2026-12-02-clo-predispatch-13351-r.md"; do
  refuse_row "a malformed path ($(head -1 <<<"$bp"))" bad_path PREDISPATCH_AUDIT="$bp"
done
for bp in "/knowledge-base/legal/audits/2026-12-02-clo-predispatch-13351.md" \
          "knowledge-base/legal/audits/2026-12-02-clo-predispatch-13351.md.bak" \
          "knowledge-base/legal/audits/2026-12-02-clo-predispatch-13351.md
x"; do
  WANT_SPENT="knowledge-base/legal/audits/2026-12-02-clo-predispatch-13351.md"
  refuse_row "a malformed path that contains a well-formed one ($(head -1 <<<"$bp")) names it spent" bad_path PREDISPATCH_AUDIT="$bp"
  WANT_SPENT=""
done
refuse_row "the file is absent" not_found PREDISPATCH_AUDIT="knowledge-base/legal/audits/${TODAY}-clo-predispatch-1.md"
P_LN="knowledge-base/legal/audits/${TODAY}-clo-predispatch-2.md"; ln -s "$WS/$P_OK" "$WS/$P_LN"
refuse_row "the file is a symlink" not_found PREDISPATCH_AUDIT="$P_LN"
refuse_row "no repository" no_repository GITHUB_REPOSITORY=
refuse_row "no run id" no_run_id GITHUB_RUN_ID=
refuse_row "a non-numeric run id" no_run_id GITHUB_RUN_ID=12a
refuse_row "no workspace" no_workspace GITHUB_WORKSPACE=
refuse_row "a relative workspace" no_workspace GITHUB_WORKSPACE=ws
refuse_row "a non-numeric clock" bad_clock NOW_EPOCH=soon
refuse_row "a negative clock (date would accept it)" bad_clock NOW_EPOCH=-86400
refuse_row "a clock date cannot render" bad_clock NOW_EPOCH=99999999999999999999
reset_stub; write_audit "$P_OK" "${BODY_OK}"
refuse_row "no frontmatter" no_frontmatter
reset_stub; write_audit "$P_OK" "${FM_OK%---}
${BODY_OK}"
refuse_row "an unterminated frontmatter" no_frontmatter
reset_stub; write_audit "$P_OK" "# heading first
${AUD_OK}"
refuse_row "a frontmatter that does not open on line 1" no_frontmatter
reset_stub; write_audit "$P_OK" "${FM_OK/read_utc:/read_utc: 2026-12-02T14:00:00Z
read_utc:}
${BODY_OK}"
refuse_row "a duplicated frontmatter key" duplicate_key
reset_stub; write_audit "$P_OK" "$(printf '%s\n' "$FM_OK" | grep -v '^read_utc:')
${BODY_OK}"
refuse_row "no read_utc" read_utc_unreadable
for bad_ts in "2026-12-02 04:00:00" "2026-12-02T04:00:00+00:00" "2026-12-02T25:00:00Z" "2026-02-30T04:00:00Z" "yesterday"; do
  reset_stub; write_audit "$P_OK" "${AUD_OK/2026-12-02T04:00:00Z/$bad_ts}"
  refuse_row "read_utc '$bad_ts'" read_utc_unreadable
done
reset_stub; write_audit "$P_OK" "${AUD_OK/2026-12-02T04:00:00Z/2026-12-02T02:59:59Z}"
refuse_row "read 12 h + 1 s old" read_stale
reset_stub; write_audit "$P_OK" "${AUD_OK/2026-12-02T04:00:00Z/2026-12-02T15:00:01Z}"
refuse_row "read in the future" read_in_future
reset_stub; write_audit "$P_OK" "${FM_OK}

No table here.
"
refuse_row "no classified read row" no_read_rows
# Header and separator rows are not account rows, and the class is read from the LAST cell only.
TBL_HEAD='| hash prefix | created | owner |
|---|---|---|'
reset_stub; write_audit "$P_OK" "${FM_OK}
${TBL_HEAD}
"
refuse_row "a table with only a header row (whose last header cell is a class word)" no_read_rows
reset_stub; write_audit "$P_OK" "${FM_OK}
${TBL_HEAD}
| owner1 | 2026-05 | pending |
"
refuse_row "a class word outside the last cell does not classify the row" no_read_rows
reset_stub; write_audit "$P_OK" "${FM_OK}
| hash prefix | created | class |
| :--- | :---: | ---: |
| a1b2c3 | 2026-05 | team member |
"
pass_row "PASS: a team member row (aligned separator row)"
reset_stub; write_audit "$P_OK" "${FM_OK}
| hash prefix | created | class |
|---|---|---|
| a1b2c3 | 2026-05 | team-member
"
pass_row "PASS: a team-member row without a trailing pipe"
reset_stub; printf CLOSED > "$STUB/issue.13364"; printf CLOSED > "$STUB/issue.13365"
write_audit "$P_OK" "${FM_OK}
| hash prefix | created | class |
|---|---|---|
| 0f9e8d | 2026-09 | arm's-length |
"
refuse_row "an arm's-length row (apostrophe) is an arms-length row" no_external_counsel
reset_stub; printf CLOSED > "$STUB/issue.13364"; printf CLOSED > "$STUB/issue.13365"
for bc in "external_counsel: https://github.com/jikig-ai/soleur/issues/13351#issuecomment-7000001" \
          "external_counsel: https://github.com/jikig-ai/soleur/issues/13350" \
          "external_counsel: declined-by-owner" \
          "external_counsel: declined-by-owner 2026-13-01" \
          "external_counsel: declined-by-owner 2026-02-30" \
          "external_counsel: declined-by-owner 2026-12-03" \
          "external_counsel: pending"; do
  write_audit "$P_OK" "${FM_OK/read_utc:/${bc}
read_utc:}
${BODY_OK}${ROW_ARMS}
"
  refuse_row "external_counsel '${bc#external_counsel: }'" external_counsel_invalid
done
# The ^ and $ anchors of the counsel-link pattern: a link with text before or after it is not a link.
for bc in "external_counsel: see https://github.com/jikig-ai/soleur/issues/13350#issuecomment-7000001" \
          "external_counsel: https://github.com/jikig-ai/soleur/issues/13350#issuecomment-7000001 or later" \
          "external_counsel: https://github.com/jikig-ai/soleur/issues/13350#issuecomment-7000001x"; do
  write_audit "$P_OK" "${FM_OK/read_utc:/${bc}
read_utc:}
${BODY_OK}${ROW_ARMS}
"
  refuse_row "external_counsel anchor: '${bc#external_counsel: }'" external_counsel_invalid
done
write_audit "$P_OK" "${FM_OK/read_utc:/external_counsel:
read_utc:}
${BODY_OK}${ROW_ARMS}
"
refuse_row "an empty external_counsel" no_external_counsel
reset_stub; write_audit "$P_OK" "${FM_OK/read_utc:/${COUNSEL}
read_utc:}
${BODY_OK}| 0f9e8d | 2026-09 | Arms length |
"
refuse_row "an arms-length row bars the per-dispatch acceptance (CLO L6(2))" findings_acceptance_barred
reset_stub; write_audit "$P_OK" "$(printf '%s\n' "$FM_OK" | grep -v '^finding_a:')
${BODY_OK}"
refuse_row "#13365 open and no finding_a key" finding_a_open
reset_stub; write_audit "$P_OK" "${AUD_OK/finding_a: accepted-for-dispatch/finding_a: accepted}"
refuse_row "a finding_a value other than the acceptance literal" finding_a_open
reset_stub; write_audit "$P_OK" "${AUD_OK/; interim_cure: D28/}"
refuse_row "a finding_b that does not name the D28 interim cure" finding_b_open
reset_stub; write_audit "$P_OK" "$(printf '%s\n' "$FM_OK" | grep -v '^d39_read:')
${BODY_OK}"
refuse_row "no d39_read" d39_read_missing
reset_stub; write_audit "$P_OK" "${AUD_OK/d39_read: \"synthetic D39 read 2026-12-02, count=0\"/d39_read: \"\"}"
refuse_row "an empty d39_read" d39_read_missing
# Each finding issue is read on its own: one closed and the other open still needs the keys.
for closed in 13364 13365; do
  reset_stub; printf CLOSED > "$STUB/issue.$closed"
  write_audit "$P_OK" "$(printf '%s\n' "$FM_OK" | grep -vE '^(finding_a|finding_b|d39_read):')
${BODY_OK}"
  refuse_row "only #$closed closed and no acceptance keys" finding_a_open
done
for n in 13364 13365 13389; do
  for bad_state in FAIL "" MERGED; do
    reset_stub; write_audit "$P_OK" "$AUD_OK"; printf CLOSED > "$STUB/issue.13389"; printf '%s' "$bad_state" > "$STUB/issue.$n"
    refuse_row "#$n state '${bad_state:-<empty>}' is unreadable" issue_state_unreadable
  done
done
for n in 13364 13365 13389; do
  reset_stub; write_audit "$P_OK" "$AUD_OK"; printf CLOSED > "$STUB/issue.$n"; printf 1 > "$STUB/issue.$n.rc"
  refuse_row "#$n prints CLOSED but gh exits non-zero" issue_state_unreadable
done
reset_stub; write_audit "$P_OK" "$AUD_OK"
for bad_runs in FAIL '[]' '{}' 'not json' '[{"databaseId":"9001","displayTitle":"x","status":"completed","conclusion":"success"}]' \
                "[{\"databaseId\":1,\"displayTitle\":\"CF LB overlay ga-pool-update serve $P_OK\",\"status\":\"completed\",\"conclusion\":\"failure\"}]"; do
  printf '%s' "$bad_runs" > "$STUB/runs.json"
  refuse_row "run list '$(head -c 40 <<<"$bad_runs")' is unreadable" run_list_unreadable
done
runs_json > "$STUB/runs.json"; printf 1 > "$STUB/runs.rc"
refuse_row "a run list that prints a clear answer but exits non-zero" run_list_unreadable
rm -f "$STUB/runs.rc"
python3 -c 'import json,sys; print(json.dumps([{"databaseId": 9001 if i == 0 else i, "displayTitle": "CF LB overlay ga-pool-update serve " + sys.argv[1], "status": "completed" if i else "in_progress", "conclusion": "failure"} for i in range(200)]))' "$P_OK" > "$STUB/runs.json"
refuse_row "a run list at the 200 limit may be truncated" run_list_unreadable
printf '[{"databaseId":%s,"displayTitle":"CF LB overlay ga-pool-update","status":"in_progress","conclusion":""}]' "$RUN_ID" > "$STUB/runs.json"
refuse_row "the current run's title does not carry the path (run-name unbound): names the run-name fix, no spent path" run_name_unbound

# --- R2-6: every refusal reason after the binding was seen carrying the spent suffix ----------------------
mapfile -t all_reasons < <(grep -oE '\brefuse [a-z0-9_]+ "' "$GATE" | awk '{print $2}' | LC_ALL=C sort -u)
missing_spent=()
for r in "${all_reasons[@]}"; do
  [[ "$r" == missing_input || "$r" == run_name_unbound ]] && continue
  [[ -n "${SPENT_SEEN[$r]:-}" ]] || missing_spent+=("$r")
done
if (( ${#all_reasons[@]} > 20 && ${#missing_spent[@]} == 0 )); then
  ok "every post-binding refusal reason (${#all_reasons[@]} reasons, missing_input and run_name_unbound excepted) was asserted to end with the spent next:" 0 0
else
  ok "every post-binding refusal reason carries the spent next: (not asserted for: ${missing_spent[*]:-<none>}; ${#all_reasons[@]} reasons)" 1 0
fi

# --- constants cross-checked against the runbook (CTO B-11) ---------------------------------------------
consts="$(bash -c 'eval "$(grep -E "^(FINDING_ISSUES|NO_BYPASS_ISSUES)=\([0-9 ]+\)$" "$1")"; echo "${FINDING_ISSUES[*]}|${NO_BYPASS_ISSUES[*]}"' _ "$GATE")"
rb_find="$(python3 - "$RUNBOOK" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
sec = t.split("### Legal condition for every web-2 weight>0 dispatch (#13173)", 1)[1].split("\n### ", 1)[0]
a = re.findall(r"ruling D27, #(\d+)\)", sec); b = re.findall(r"ruling D28, #(\d+)\)", sec)
nb = re.findall(r"also refuses while #(\d+) \(session continuity", sec)
print(" ".join(sorted(set(a + b))) + "|" + " ".join(sorted(set(nb))))
PY
)"
consts_sorted="$(tr ' ' '\n' <<<"${consts%%|*}" | sort | tr '\n' ' ' | sed 's/ $//')|${consts#*|}"
if [[ -n "${consts%%|*}" && "$consts_sorted" == "$rb_find" ]]; then
  ok "FINDING_ISSUES/NO_BYPASS_ISSUES match the runbook's findings A/B and its #13389 sentence" 0 0
else
  echo "  gate=$consts_sorted runbook=$rb_find"; ok "FINDING_ISSUES/NO_BYPASS_ISSUES match the runbook (gate=$consts_sorted runbook=$rb_find)" 1 0
fi

# --- the frontmatter keys the runbook documents are exactly the keys the gate reads -----------------------
gate_keys="$(grep -oE '^[[:space:]]*fm_get [a-z_0-9]+$' "$GATE" | awk '{print $2}' | LC_ALL=C sort -u | tr '\n' ' ')"
rb_keys="$(python3 - "$RUNBOOK" <<'PY2'
import re, sys
t = open(sys.argv[1]).read()
sec = t.split("### Legal condition for every web-2 weight>0 dispatch (#13173)", 1)[1].split("\n### ", 1)[0]
fm = sec.split("- **Frontmatter**", 1)[1].split("\n- **", 1)[0] if "- **Frontmatter**" in sec else ""
print(" ".join(sorted(set(re.findall(r"`([a-z_0-9]+):(?!//)", fm)))) + " ")
PY2
)"
if [[ "$gate_keys" == "d39_read external_counsel finding_a finding_b read_utc " && "$gate_keys" == "$rb_keys" ]]; then
  ok "the runbook's file-shape keys are exactly the keys the gate reads ($gate_keys)" 0 0
else
  echo "  gate=$gate_keys runbook=$rb_keys"; ok "the runbook's file-shape keys are exactly the keys the gate reads" 1 0
fi

# --- the workflow step itself, executed under the runner's shell ---------------------------------------
STEP_NAME="Pre-dispatch audit gate (serve only — fail-closed BEFORE credentials and plan)"
STEP_JSON="$(python3 - "$WF" "$STEP_NAME" <<'PY'
import json, sys, yaml
w = yaml.safe_load(open(sys.argv[1]))
st = [s for s in w["jobs"]["ga_pool_update"]["steps"] if s.get("name") == sys.argv[2]]
print(json.dumps(st[0] if len(st) == 1 else None))
PY
)"
if [[ "$STEP_JSON" == null || -z "$STEP_JSON" ]]; then
  ok "the workflow carries exactly one '$STEP_NAME' step" 1 0
else
  ok "the workflow carries exactly one '$STEP_NAME' step" 0 0
  # shellcheck disable=SC2016  # the literal, unexpanded workflow expressions
  WANT_ENV='{"GH_TOKEN":"${{ github.token }}","PREDISPATCH_AUDIT":"${{ inputs.predispatch_audit }}"}'
  got_env="$(jq -cS .env <<<"$STEP_JSON")"
  [[ "$got_env" == "$(jq -cS . <<<"$WANT_ENV")" ]]; ok "the step env is exactly GH_TOKEN=github.token and PREDISPATCH_AUDIT=inputs.predispatch_audit (got $got_env)" $? 0
  jq -r .run <<<"$STEP_JSON" > "$TMP/step.sh"
  # The runner's workspace: the gate script at its committed path plus the fixture audit.
  WSR="$TMP/wsr"; mkdir -p "$WSR/scripts" "$WSR/knowledge-base/legal/audits"
  cp "$GATE" "$WSR/scripts/cf-lb-predispatch-audit-check.sh"
  step_run() { # <want rc> <needle> <label>
    local out rc=0
    : > "$TMP/sum"
    out="$(cd "$WSR" && env PATH="$STUB/bin:$PATH" STUB="$STUB" STUB_TOKEN="$TOK" STUB_REPO="$REPO" STUB_YDAY="$YDAY" \
      GH_TOKEN="$TOK" PREDISPATCH_AUDIT="$P_OK" GITHUB_REF=refs/heads/main GITHUB_REPOSITORY="$REPO" GITHUB_RUN_ID="$RUN_ID" GITHUB_RUN_ATTEMPT=1 \
      GITHUB_WORKSPACE="$WSR" GITHUB_STEP_SUMMARY="$TMP/sum" NOW_EPOCH="$NOW" \
      bash --noprofile --norc -eo pipefail "$TMP/step.sh" 2>&1)" || rc=$?
    if [[ "$rc" -eq "$1" && "$out" == *"$2"* && ! -e "$STUB/bad" ]]; then ok "workflow step: $3" 0 0
    else echo "  rc=$rc bad=$(cat "$STUB/bad" 2>/dev/null) out=$(head -c 600 <<<"$out")"; ok "workflow step: $3 (want rc $1, '$2')" 1 0; fi
  }
  reset_stub; printf '%s' "$AUD_OK" > "$WSR/$P_OK"
  step_run 0 "predispatch_audit_ok path=$P_OK" "the must-PASS audit passes the committed run body"
  reset_stub; printf OPEN > "$STUB/issue.13389"
  step_run 1 "predispatch_audit_refused reason=product_blocker_open" "#13389 open refuses through the committed run body"
  reset_stub; printf '%s' "${AUD_OK}| 9a8b7c | 2026-10 | unclassified |
" > "$WSR/$P_OK"
  step_run 1 "predispatch_audit_refused reason=unclassified" "an unclassified row refuses through the committed run body"
fi

# anti-vacuity floor: the battery must have run, not a stubbed one.
if [[ "${checks:-0}" -lt 80 ]]; then
  printf '[FATAL] anti-vacuity: only %s assertions ran; floor is 80\n' "${checks:-0}" >&2
  exit 1
fi

if [[ $fail -eq 0 ]]; then echo "ALL TESTS PASSED ($checks assertions)"; else echo "FAILURES PRESENT"; exit 1; fi
