#!/usr/bin/env bash
# Wiring suite for .github/workflows/git-data-host-reboot.yml (keyward slice B-2, plan §5b; C2, PR-D3,
# PR-D5, S10 as amended by C3; Test Scenario 17).
#
# The Better Stack reads live in scripts/lib/keyward-enroll-readback.sh, which has its own suite
# (tests/scripts/test-keyward-enroll-readback.sh). THIS suite pins that the workflow calls it the way its
# contract assumes, and that the reboot route keeps the shape the rulings fixed:
#   S  STRUCTURE, from the PARSED workflow (python3 -I + yaml.safe_load, the way GitHub reads it):
#      workflow_dispatch only; inputs exactly {mode, label, confirm, server_id, since_epoch}; mode a choice of
#      exactly {verify, readback} (C2: no remedy); no force input (PR-D5); environment infra-privileged;
#      job-level concurrency git-data-state, cancel-in-progress false; permissions contents: read only;
#      the step list and order; the exact if: of the mode-gated steps (the reboot POST can only run in
#      verify, the readback only in readback); every run body starts with `set -euo pipefail` and carries
#      no `${{` (inputs reach bodies only through env:); the lib calls use the documented argument order;
#      the reopen poll is anchored on the Hetzner action's finished time; timeout-minutes covers the poll.
#   R  RUNTIME, by EXECUTING the step bodies extracted from the parsed YAML against stubs (bc_curl, the
#      readback lib, sleep): the main-only refusal, the confirm word (verify only), the label/ids checks,
#      the S10/C3 refusal (`retry after <UTC>`, also on an unreadable read), the single reboot POST and the
#      finished-time output, and the verify/readback call arguments.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WF="${GIT_DATA_HOST_REBOOT_WF:-$ROOT/.github/workflows/git-data-host-reboot.yml}"

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s%s\n' "$1" "${2:+ -- $2}"; }

T="$(mktemp -d -t gdreboot.XXXXXXXX)"
# lint-trap-ownership: ok standalone suite — owns its process and its scratch dir
trap 'rm -rf "$T"' EXIT

S_VALIDATE="Validate dispatch inputs (main-only, mode, label, confirm word, ids)"
S_RESOLVE="Resolve the git-data server (read-only Hetzner)"
S_INTERLOCK="Birth-enroll interlock (refuses while the birth enroll may still run)"
S_REBOOT="Reboot request (the one Hetzner write)"
S_VERIFY="Verify the reopen row after the reboot"
S_READBACK="Read back the enroll row (no reboot)"
S_SUMMARY="Dispatch summary"

if [[ ! -f "$WF" ]]; then
  bad "workflow file exists" "$WF"
  printf '\n=== git-data-host-reboot: %d passed, %d failed ===\n' "$PASS" "$FAIL"
  exit 1
fi

# ---------------------------------------------------------------------------------------------
# S — structure (parsed)
# ---------------------------------------------------------------------------------------------
python3 -I - "$WF" \
  "$S_VALIDATE" "$S_RESOLVE" "$S_INTERLOCK" "$S_REBOOT" "$S_VERIFY" "$S_READBACK" "$S_SUMMARY" \
  > "$T/static.tsv" 2>&1 <<'PY'
import re, sys, yaml
wf_path = sys.argv[1]
names = sys.argv[2:]
S_VALIDATE, S_RESOLVE, S_INTERLOCK, S_REBOOT, S_VERIFY, S_READBACK, S_SUMMARY = names
rows = []
def check(name, cond, detail=""):
    rows.append("%s\t%s\t%s" % ("ok" if cond else "FAIL", name, str(detail)[:300].replace("\t", " ").replace("\n", " ")))
try:
    wf = yaml.safe_load(open(wf_path))
except Exception as e:  # noqa: BLE001
    print("FAIL\tS0: the workflow parses as YAML\t%s" % e); sys.exit(0)
on = wf.get("on", wf.get(True)) or {}
check("S1: triggered by workflow_dispatch ONLY (no push, schedule or call)",
      isinstance(on, dict) and list(on.keys()) == ["workflow_dispatch"], list(on) if isinstance(on, dict) else on)
inputs = ((on or {}).get("workflow_dispatch") or {}).get("inputs") or {}
check("S2: inputs are exactly {mode, label, confirm, server_id, since_epoch} (no force: PR-D5)",
      sorted(inputs) == sorted(["mode", "label", "confirm", "server_id", "since_epoch"]), sorted(inputs))
mode = inputs.get("mode") or {}
check("S3: mode is a required choice of exactly [verify, readback] (C2: no remedy)",
      mode.get("type") == "choice" and mode.get("options") == ["verify", "readback"] and mode.get("required") is True, mode)
label = inputs.get("label") or {}
check("S4: label is a choice of exactly [prd, rehearsal], default prd",
      label.get("type") == "choice" and label.get("options") == ["prd", "rehearsal"] and label.get("default") == "prd", label)
check("S5: no input or option anywhere spells force or remedy",
      not any(re.search(r"force|remedy", k, re.I) for k in inputs)
      and not any(re.search(r"remedy", str(o), re.I) for v in inputs.values() for o in (v.get("options") or [])), sorted(inputs))
check("S6: workflow permissions are exactly {contents: read}", wf.get("permissions") == {"contents": "read"}, wf.get("permissions"))
jobs = wf.get("jobs") or {}
check("S7: exactly one job, reboot", list(jobs) == ["reboot"], list(jobs))
job = jobs.get("reboot") or {}
check("S8: environment is infra-privileged", job.get("environment") == "infra-privileged", job.get("environment"))
conc = job.get("concurrency") or {}
check("S9: job concurrency is git-data-state with cancel-in-progress false (serialised with the replace and the birth)",
      isinstance(conc, dict) and conc.get("group") == "git-data-state" and conc.get("cancel-in-progress") is False, conc)
check("S10: job permissions are exactly {contents: read}", job.get("permissions") == {"contents": "read"}, job.get("permissions"))
check("S11: runs-on ubuntu-24.04; no job-level if: (a skipped job reads green)",
      job.get("runs-on") == "ubuntu-24.04" and "if" not in job, (job.get("runs-on"), job.get("if")))
tmo = job.get("timeout-minutes")
# The verify poll is 20 reads x 30 s with each read capped at 45 s (GIT_DATA_BOOT_READ_TIMEOUT_S), i.e. 25 min,
# plus the action wait (5 min), the interlock read and the loader: the job must leave room for all of them.
check("S12: timeout-minutes is an integer in [35, 60] (covers the 25-min reopen poll, the action wait and the loader)",
      isinstance(tmo, int) and 35 <= tmo <= 60, tmo)
steps = job.get("steps") or []
snames = [s.get("name") or s.get("uses") for s in steps]
want = ["actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5", "Load infra credentials (tiered)", S_VALIDATE,
        S_RESOLVE, S_INTERLOCK, S_REBOOT, S_VERIFY, S_READBACK, S_SUMMARY]
check("S13: the step list and order are exact (the input validation follows the loader (census G8i) and precedes every read and the reboot)",
      snames == want, snames)
by = {s.get("name"): s for s in steps if s.get("name")}
loader = by.get("Load infra credentials (tiered)") or {}
check("S14: the loader is the infra-credentials action with the Tier-B and legacy inputs only (no terraform here, so no doppler-token-tf opt-in: census G8c/G8d)",
      loader.get("uses") == "./.github/actions/infra-credentials"
      and loader.get("with") == {"doppler-token-infra-privileged": "${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}",
                                 "doppler-token-legacy": "${{ secrets.DOPPLER_TOKEN }}"}, loader.get("with"))
def norm(c): return " ".join(str(c or "").split())
check("S15: validation, resolve and loader steps are UNCONDITIONAL (a skipped gate reads as a pass)",
      all("if" not in (by.get(n) or {"if": "x"}) for n in (S_VALIDATE, S_RESOLVE, "Load infra credentials (tiered)")),
      [(n, (by.get(n) or {}).get("if")) for n in (S_VALIDATE, S_RESOLVE)])
check("S16: the interlock, the reboot POST and the reopen verify run ONLY in mode verify (exact if:)",
      all(norm((by.get(n) or {}).get("if")) == "inputs.mode == 'verify'" for n in (S_INTERLOCK, S_REBOOT, S_VERIFY)),
      [(n, (by.get(n) or {}).get("if")) for n in (S_INTERLOCK, S_REBOOT, S_VERIFY)])
check("S17: the readback runs ONLY in mode readback (exact if:), so a readback can never reach the reboot POST",
      norm((by.get(S_READBACK) or {}).get("if")) == "inputs.mode == 'readback'", (by.get(S_READBACK) or {}).get("if"))
check("S18: the summary runs always()", norm((by.get(S_SUMMARY) or {}).get("if")) == "always()", (by.get(S_SUMMARY) or {}).get("if"))
runs = [(s.get("name"), str(s.get("run"))) for s in steps if "run" in s]
check("S19: every run body starts with `set -euo pipefail`",
      runs and all(r.lstrip().startswith("set -euo pipefail") for _, r in runs), [n for n, r in runs if not r.lstrip().startswith("set -euo pipefail")])
check("S20: no run body interpolates ${{ }} (inputs and outputs reach bodies only through env:)",
      runs and not any("${{" in r for _, r in runs), [n for n, r in runs if "${{" in r])
check("S21: no step carries continue-on-error or shell:",
      not any(("continue-on-error" in s) or ("shell" in s) for s in steps), [s.get("name") for s in steps if "continue-on-error" in s or "shell" in s])
rb = str((by.get(S_REBOOT) or {}).get("run"))
check("S22: exactly one POST, to /v1/servers/<id>/actions/reboot, and it is in the reboot step only",
      len(re.findall(r"actions/reboot", rb)) == 1 and len(re.findall(r"-X\s+POST", rb)) == 1
      and not any("actions/reboot" in r or re.search(r"-X\s+POST", r) for n, r in runs if n != S_REBOOT), len(re.findall(r"-X\s+POST", rb)))
check("S23: the reboot step polls the action and publishes its `finished` time as finished_epoch",
      ".action.finished" in rb and "finished_epoch=" in rb and re.search(r"/actions/\$\{?aid", rb) is not None, "")
vf = by.get(S_VERIFY) or {}
check("S24: the verify step anchors the reopen poll on the reboot action's finished time",
      (vf.get("env") or {}).get("FINISHED_EPOCH") == "${{ steps.reboot.outputs.finished_epoch }}"
      and (by.get(S_REBOOT) or {}).get("id") == "reboot", vf.get("env"))
check("S25: keyward_reopen_verify is called as <prd> <server_id> <finished_epoch> verify 20 30",
      re.search(r'keyward_reopen_verify prd "\$SERVER_ID" "\$FINISHED_EPOCH" verify 20 30', str(vf.get("run"))) is not None, "")
il = by.get(S_INTERLOCK) or {}
check("S26: the interlock calls keyward_enroll_row_present prd <server_id> and prints `retry after`",
      re.search(r'keyward_enroll_row_present prd "\$SERVER_ID"', str(il.get("run"))) is not None
      and "retry after" in str(il.get("run")) and "1700" in str(il.get("run")), "")
rd = by.get(S_READBACK) or {}
check("S27: keyward_enroll_readback is called as <label> <server_id> <since_epoch>",
      re.search(r'keyward_enroll_readback "\$READBACK_LABEL" "\$SERVER_ID" "\$SINCE_EPOCH"', str(rd.get("run"))) is not None, "")
for n in (S_INTERLOCK, S_VERIFY, S_READBACK):
    e = (by.get(n) or {}).get("env") or {}
    check("S28: %s binds DOPPLER_TOKEN (the lib reads Better Stack through doppler run)" % n,
          e.get("DOPPLER_TOKEN") == "${{ secrets.DOPPLER_TOKEN }}", sorted(e))
src = "source \"${GITHUB_WORKSPACE:?}/scripts/lib/keyward-enroll-readback.sh\""
check("S29: the three Better Stack steps source the readback lib from the checkout",
      all(src in str((by.get(n) or {}).get("run")) for n in (S_INTERLOCK, S_VERIFY, S_READBACK)), "")
hz = [n for n, r in runs if "api.hetzner.cloud" in r]
check("S30: every Hetzner call goes through bc_curl with --proto =https --max-redirs 0 --max-time 20, and masks HCLOUD_TOKEN",
      hz == [S_RESOLVE, S_REBOOT] and all(
          "bc_curl git-data-host-reboot 'Authorization:Bearer :HCLOUD_TOKEN'" in str(by[n]["run"])
          and "--proto =https" in str(by[n]["run"]) and "--max-redirs 0" in str(by[n]["run"])
          and "--max-time 20" in str(by[n]["run"]) and "::add-mask::" in str(by[n]["run"]) for n in hz), hz)
check("S31: no curl call outside bc_curl (a header on argv is readable in /proc)",
      not any(re.search(r"(^|[;&|(\s])curl\s", r, re.M) for _, r in runs), "")
va = by.get(S_VALIDATE) or {}
check("S32: the validation step reads only env (MODE, LABEL, CONFIRM_RAW, SERVER_ID_IN, SINCE_IN) and checks GITHUB_REF",
      sorted((va.get("env") or {})) == sorted(["MODE", "LABEL", "CONFIRM_RAW", "SERVER_ID_IN", "SINCE_IN"])
      and "refs/heads/main" in str(va.get("run")) and "REBOOT-GIT-DATA" in str(va.get("run")), sorted(va.get("env") or {}))
check("S33: checkout does not persist credentials",
      ((steps[0] if steps else {}).get("with") or {}).get("persist-credentials") is False, "")
for r in rows: print(r)
PY
while IFS=$'\t' read -r st name detail; do
  [[ -z "${st:-}" ]] && continue
  if [[ "$st" == ok ]]; then ok "$name"; elif [[ "$st" == FAIL ]]; then bad "$name" "$detail"; else bad "static harness" "$st $name $detail"; fi
done < "$T/static.tsv"

# ---------------------------------------------------------------------------------------------
# R — runtime: execute the parsed step bodies against stubs
# ---------------------------------------------------------------------------------------------
extract() {  # extract <step-name> <outfile>
  python3 -I - "$WF" "$1" > "$2" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
for s in (wf.get("jobs") or {}).get("reboot", {}).get("steps") or []:
    if s.get("name") == sys.argv[2]:
        sys.stdout.write(str(s.get("run") or "")); break
PY
}

WS="$T/ws"; mkdir -p "$WS/scripts/lib" "$T/bin"
# sleep is a no-op so the action poll costs nothing.
printf '#!/bin/sh\nexit 0\n' > "$T/bin/sleep"; chmod +x "$T/bin/sleep"
# bc_curl stub: logs METHOD URL, writes the fixture for the URL to -o, prints the fixture's HTTP code.
cat > "$WS/scripts/lib/bearer-curl.sh" <<'SH'
bc_curl() {
  local out="" method="GET" url="" a prev=""
  shift 2; [[ "${1:-}" == "--" ]] && shift
  for a in "$@"; do
    case "$prev" in -o) out="$a" ;; -X) method="$a" ;; esac
    prev="$a"; url="$a"
  done
  printf '%s %s\n' "$method" "$url" >> "$STUB_LOG"
  local body="" code="404"
  case "$method $url" in
    "GET https://api.hetzner.cloud/v1/servers?name=soleur-git-data") body="$STUB_SERVERS"; code="${STUB_SERVERS_CODE:-200}" ;;
    "GET https://api.hetzner.cloud/v1/servers/"[0-9]*"/actions/"[0-9]*) body="$STUB_ACTION"; code=200 ;;
    "GET https://api.hetzner.cloud/v1/servers/"[0-9]*) body="$STUB_SERVER"; code=200 ;;
    "POST https://api.hetzner.cloud/v1/servers/"[0-9]*"/actions/reboot") body="$STUB_POST"; code="${STUB_POST_CODE:-201}" ;;
  esac
  [[ -n "$out" ]] && printf '%s' "$body" > "$out"
  printf '%s' "$code"
}
SH
cat > "$WS/scripts/lib/keyward-enroll-readback.sh" <<'SH'
keyward_enroll_row_present() { printf 'row_present %s\n' "$*" >> "$STUB_LOG"; return "${STUB_ROW_RC:-0}"; }
keyward_reopen_verify() { printf 'reopen_verify %s\n' "$*" >> "$STUB_LOG"; echo "unlock_path=keyward reason=opened unlock_ms=2100"; return "${STUB_VERIFY_RC:-0}"; }
keyward_enroll_readback() { printf 'readback %s\n' "$*" >> "$STUB_LOG"; return "${STUB_READBACK_RC:-0}"; }
SH

for s in VALIDATE RESOLVE INTERLOCK REBOOT VERIFY READBACK; do
  n="S_$s"; extract "${!n}" "$T/$s.sh"
done

# run_body <name> [VAR=value ...]  -> rc in $RC, combined output in $OUT, step outputs in $T/out
run_body() {
  local f="$T/$1.sh"; shift
  : > "$T/out"; : > "$T/log"
  OUT="$(env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T" RUNNER_TEMP="$T" GITHUB_WORKSPACE="$WS" GITHUB_OUTPUT="$T/out" \
          GITHUB_STEP_SUMMARY="$T/summary" STUB_LOG="$T/log" GITHUB_REF=refs/heads/main "$@" bash "$f" 2>&1)"
  RC=$?
}
expect_rc() { if [[ "$RC" == "$2" ]]; then ok "$1"; else bad "$1" "rc=$RC out=$(printf '%s' "$OUT" | tail -c 300)"; fi; }
expect_out() { if grep -qF -- "$2" <<<"$OUT"; then ok "$1"; else bad "$1" "missing '$2' in: $(printf '%s' "$OUT" | tail -c 300)"; fi; }

V=(MODE=verify LABEL=prd CONFIRM_RAW=REBOOT-GIT-DATA SERVER_ID_IN= SINCE_IN=)
run_body VALIDATE "${V[@]}";                                   expect_rc "R1: verify + prd + REBOOT-GIT-DATA on main passes validation" 0
run_body VALIDATE "${V[@]}" GITHUB_REF=refs/heads/feature;    expect_rc "R2: a non-main ref is a RED refusal" 1
expect_out "R2b: the refusal names refs/heads/main" "refs/heads/main"
run_body VALIDATE MODE=verify LABEL=prd CONFIRM_RAW=reboot-git-data SERVER_ID_IN= SINCE_IN=; expect_rc "R3: verify with a wrong confirm word refuses" 1
run_body VALIDATE MODE=readback LABEL=prd CONFIRM_RAW= SERVER_ID_IN= SINCE_IN=; expect_rc "R4: readback needs no confirm word" 0
run_body VALIDATE MODE=verify LABEL=rehearsal CONFIRM_RAW=REBOOT-GIT-DATA SERVER_ID_IN=123 SINCE_IN=; expect_rc "R5: verify refuses label rehearsal (verify reboots prd only)" 1
run_body VALIDATE MODE=remedy LABEL=prd CONFIRM_RAW=REBOOT-GIT-DATA SERVER_ID_IN= SINCE_IN=; expect_rc "R6: an unknown mode (remedy) refuses" 1
run_body VALIDATE MODE=readback LABEL=rehearsal CONFIRM_RAW= SERVER_ID_IN= SINCE_IN=; expect_rc "R7: readback for rehearsal without server_id refuses" 1
run_body VALIDATE MODE=readback LABEL=rehearsal CONFIRM_RAW= SERVER_ID_IN='12;id' SINCE_IN=; expect_rc "R8: a non-numeric server_id refuses" 1
run_body VALIDATE MODE=readback LABEL=prd CONFIRM_RAW= SERVER_ID_IN= SINCE_IN=17000; expect_rc "R9: a malformed since_epoch refuses" 1
run_body VALIDATE MODE=readback LABEL=rehearsal CONFIRM_RAW= SERVER_ID_IN=4242 SINCE_IN=1765000000; expect_rc "R10: readback rehearsal with id and since passes" 0
run_body VALIDATE MODE=verify LABEL=prd CONFIRM_RAW=REBOOT-GIT-DATA SERVER_ID_IN= SINCE_IN=1765000000; expect_rc "R11: since_epoch with verify refuses (the verify anchor is the action's finished time)" 1

# Resolve
ONE='{"servers":[{"id":4242,"name":"soleur-git-data","created":"2026-12-01T10:00:00+00:00"}]}'
TWO='{"servers":[{"id":4242,"name":"soleur-git-data","created":"2026-12-01T10:00:00+00:00"},{"id":4243,"name":"soleur-git-data","created":"2026-12-02T10:00:00+00:00"}]}'
CREATED=$(date -u -d '2026-12-01T10:00:00+00:00' +%s)
R=(HCLOUD_TOKEN=tok-abc MODE=verify LABEL=prd SERVER_ID_IN= SINCE_IN=)
run_body RESOLVE "${R[@]}" STUB_SERVERS="$ONE"; expect_rc "R12: exactly one soleur-git-data resolves" 0
if grep -qx "id=4242" "$T/out" && grep -qx "created_epoch=$CREATED" "$T/out" && grep -qx "since=$CREATED" "$T/out"; then
  ok "R13: resolve publishes id, created_epoch and since (= created when no since_epoch)"; else bad "R13: resolve outputs" "$(cat "$T/out")"; fi
expect_out "R14: HCLOUD_TOKEN is masked" "::add-mask::tok-abc"
if ! grep -q POST "$T/log"; then ok "R15: resolve makes no write"; else bad "R15: resolve makes no write" "$(cat "$T/log")"; fi
run_body RESOLVE "${R[@]}" STUB_SERVERS="$TWO"; expect_rc "R16: two servers named soleur-git-data refuse" 1
run_body RESOLVE "${R[@]}" STUB_SERVERS='{"servers":[]}'; expect_rc "R17: zero servers refuse" 1
run_body RESOLVE "${R[@]}" STUB_SERVERS="$ONE" STUB_SERVERS_CODE=500; expect_rc "R18: a non-200 lookup refuses" 1
run_body RESOLVE HCLOUD_TOKEN= MODE=verify LABEL=prd SERVER_ID_IN= SINCE_IN= STUB_SERVERS="$ONE"; expect_rc "R19: an empty HCLOUD_TOKEN refuses" 1
run_body RESOLVE HCLOUD_TOKEN=tok-abc MODE=verify LABEL=prd SERVER_ID_IN=999 SINCE_IN= STUB_SERVERS="$ONE"; expect_rc "R20: a server_id input that disagrees with the live server refuses" 1
run_body RESOLVE HCLOUD_TOKEN=tok-abc MODE=readback LABEL=rehearsal SERVER_ID_IN=777 SINCE_IN=1765000000 \
  STUB_SERVER='{"server":{"id":777,"name":"soleur-git-data-rehearsal-123","created":"2026-12-01T10:00:00+00:00"}}'
expect_rc "R21: readback rehearsal resolves the given id" 0
if grep -qx "id=777" "$T/out" && grep -qx "since=1765000000" "$T/out"; then ok "R22: an explicit since_epoch wins"; else bad "R22" "$(cat "$T/out")"; fi
run_body RESOLVE HCLOUD_TOKEN=tok-abc MODE=readback LABEL=rehearsal SERVER_ID_IN=777 SINCE_IN= \
  STUB_SERVER='{"server":{"id":777,"name":"soleur-git-data","created":"2026-12-01T10:00:00+00:00"}}'
expect_rc "R23: a rehearsal readback whose id names the PRODUCTION host refuses" 1

# Interlock (S10 as amended by C3; PR-D5: no force, a retry-after time)
NOW=$(date -u +%s)
YOUNG=$((NOW - 300)); OLD=$((NOW - 1800))
I=(SERVER_ID=4242 DOPPLER_TOKEN=dp)
run_body INTERLOCK "${I[@]}" CREATED_EPOCH="$YOUNG" STUB_ROW_RC=1; expect_rc "R24: birth < 1700 s and no enroll row refuses" 1
expect_out "R24b: the refusal prints retry after <UTC>" "retry after $(date -u -d "@$((YOUNG + 1700))" +'%Y-%m-%d %H:%M:%S UTC')"
run_body INTERLOCK "${I[@]}" CREATED_EPOCH="$YOUNG" STUB_ROW_RC=2; expect_rc "R25: birth < 1700 s and an UNREADABLE enroll read refuses (fail closed)" 1
expect_out "R25b: the unreadable refusal also prints retry after" "retry after"
run_body INTERLOCK "${I[@]}" CREATED_EPOCH="$YOUNG" STUB_ROW_RC=0; expect_rc "R26: birth < 1700 s with an enroll row passes" 0
if grep -qx 'row_present prd 4242' "$T/log"; then ok "R27: the row read is keyward_enroll_row_present prd <id>"; else bad "R27" "$(cat "$T/log")"; fi
run_body INTERLOCK "${I[@]}" CREATED_EPOCH="$OLD" STUB_ROW_RC=1; expect_rc "R28: birth >= 1700 s passes without reading" 0
if ! grep -q row_present "$T/log"; then ok "R29: an old birth reads nothing"; else bad "R29" "$(cat "$T/log")"; fi
run_body INTERLOCK "${I[@]}" CREATED_EPOCH=garbage STUB_ROW_RC=0; expect_rc "R30: a malformed created_epoch refuses" 1

# Reboot (the one write)
P=(HCLOUD_TOKEN=tok-abc SERVER_ID=4242)
FIN='2026-12-14T09:30:05+00:00'; FIN_E=$(date -u -d "$FIN" +%s)
run_body REBOOT "${P[@]}" STUB_POST='{"action":{"id":9001,"status":"running"}}' \
  STUB_ACTION="{\"action\":{\"id\":9001,\"status\":\"success\",\"finished\":\"$FIN\"}}"
expect_rc "R31: reboot POST then a successful action" 0
if [[ "$(grep -c '^POST ' "$T/log")" == 1 ]] && grep -qx 'POST https://api.hetzner.cloud/v1/servers/4242/actions/reboot' "$T/log"; then
  ok "R32: exactly ONE POST, to servers/<id>/actions/reboot"; else bad "R32" "$(cat "$T/log")"; fi
if grep -qx 'GET https://api.hetzner.cloud/v1/servers/4242/actions/9001' "$T/log"; then ok "R33: the action is polled by id"; else bad "R33" "$(cat "$T/log")"; fi
if grep -qx "finished_epoch=$FIN_E" "$T/out"; then ok "R34: finished_epoch is the action's finished time"; else bad "R34" "$(cat "$T/out")"; fi
run_body REBOOT "${P[@]}" STUB_POST='{"action":{"id":9001,"status":"running"}}' STUB_POST_CODE=403 STUB_ACTION='{}'
expect_rc "R35: a refused POST is red" 1
run_body REBOOT "${P[@]}" STUB_POST='{"action":{"id":9001,"status":"running"}}' \
  STUB_ACTION='{"action":{"id":9001,"status":"error","finished":null,"error":{"code":"x","message":"y"}}}'
expect_rc "R36: an action in status error is red" 1
if [[ "$(grep -c '^POST ' "$T/log")" == 1 ]]; then ok "R37: a failed action is not retried with a second POST"; else bad "R37" "$(cat "$T/log")"; fi
run_body REBOOT "${P[@]}" STUB_POST='{"action":{"id":9001,"status":"running"}}' STUB_ACTION='{"action":{"id":9001,"status":"running","finished":null}}'
expect_rc "R38: an action that never finishes is red (bounded poll)" 1

# Verify and readback call shapes
run_body VERIFY SERVER_ID=4242 FINISHED_EPOCH="$FIN_E" DOPPLER_TOKEN=dp STUB_VERIFY_RC=0; expect_rc "R39: verify green when the lib returns 0" 0
if grep -qx "reopen_verify prd 4242 $FIN_E verify 20 30" "$T/log"; then ok "R40: keyward_reopen_verify prd <id> <finished_epoch> verify 20 30"; else bad "R40" "$(cat "$T/log")"; fi
expect_out "R41: the reopen fields are printed" "unlock_path=keyward"
run_body VERIFY SERVER_ID=4242 FINISHED_EPOCH="$FIN_E" DOPPLER_TOKEN=dp STUB_VERIFY_RC=1; expect_rc "R42: verify red when the lib returns 1" 1
run_body VERIFY SERVER_ID=4242 FINISHED_EPOCH="$FIN_E" DOPPLER_TOKEN=dp STUB_VERIFY_RC=2; expect_rc "R43: verify red (rc 2) when the lib could not read" 2
run_body VERIFY SERVER_ID=4242 FINISHED_EPOCH= DOPPLER_TOKEN=dp; expect_rc "R44: verify refuses without a finished time" 1
run_body READBACK READBACK_LABEL=rehearsal SERVER_ID=777 SINCE_EPOCH=1765000000 DOPPLER_TOKEN=dp; expect_rc "R45: readback exits 0" 0
if grep -qx 'readback rehearsal 777 1765000000' "$T/log"; then ok "R46: keyward_enroll_readback <label> <id> <since>"; else bad "R46" "$(cat "$T/log")"; fi
run_body READBACK READBACK_LABEL=prd SERVER_ID=4242 SINCE_EPOCH=1765000000 DOPPLER_TOKEN=dp STUB_READBACK_RC=2; expect_rc "R47: readback red only on the lib's bad-args rc 2" 2

printf '\n=== git-data-host-reboot: %d passed, %d failed ===\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
