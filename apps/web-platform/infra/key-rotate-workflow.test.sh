#!/usr/bin/env bash
# Drift, behaviour and mutation guard for the key rotation route (#11294, ADR-317): .github/workflows/key-rotate.yml and its body
# scripts/key-rotate.sh (which SOURCES scripts/inngest-key-rotate.sh and overrides what differs; the sibling suite
# inngest-key-rotate-workflow.test.sh stays green and unchanged).
#
# WHAT THIS PROTECTS. The route rotates ONE secret per dispatch on a public repository. The failures that matter are silent or
# irreversible: key bytes in a PUBLIC log (Terraform prints a random_id's id, which IS the key in base64url, and the full plan JSON
# holds every root variable), a write that runs although a precondition failed, a plan that touches an address outside the chosen
# key's rows, an Inngest-route sentence or a `converge` command leaking from the sourced script, and a half-finished rotation that
# nobody owns. Layers:
#   A. STATIC, on the PARSED workflow (parsed once to JSON, queried with jq; job conditions EVALUATED, never substring-matched).
#   B. STATIC, on the script: type-checked sourced symbols, the override points, one Terraform chokepoint, the verdict-token set,
#      a sha256 over the sourced bodies the script depends on, a credential-free --print-contract.
#   C. BEHAVIOUR against stubs (gh, doppler, terraform, ssh-keygen, track.sh): every refusal rung, plan for all eight keys, rotate for
#      the eight rotatable keys, the H1 absent paths, post-state precedence, redeploy and notify, and the no-stream test (a stub terraform
#      prints key-shaped strings on BOTH streams; every stream of every scenario is scanned and the scan count must equal the run count).
#   D. MUTATIONS (Guard Contract 1-4): each guard is removed in a COPY and the scenario that depends on it must change from "stops" to
#      "proceeds" (a guard no scenario can see is not a guard), plus harness rows. Guard 5 (table versus HCL) lives in
#      plugins/soleur/test/terraform-target-parity.test.ts.
# Every oracle below is a LITERAL, never derived from the script under test, EXCEPT B24, B26 and B26b: those are structural greps
# whose right-hand side is read from the same script (B24 asserts each listed token has an emitting call site, B26/B26b that the
# only 'converge'/'inngest-key-rotate' words in code are the allowed names); each has a mutant row proving it can fail. Every date
# and window read goes through the script's single clock (KR_NOW). Fixtures are synthesized (cq-test-fixtures-synthesized-only):
# token-shaped values are built by concatenation.

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
WF="$REPO_ROOT/.github/workflows/key-rotate.yml"
BODY="$REPO_ROOT/scripts/key-rotate.sh"
SIB="$REPO_ROOT/scripts/inngest-key-rotate.sh"
export TMPDIR="${TMPDIR:-/var/tmp}"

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

TMP="$(mktemp -d "${TMPDIR%/}/key-rotate-wf.XXXXXX")" || { echo "FAIL SETUP: mktemp"; exit 1; }
assert_fixture_dir "$TMP"
trap 'rm -rf -- "$TMP"' EXIT

python3 -c 'import yaml' 2>/dev/null || { echo "FAIL SETUP: python3 yaml unavailable"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FAIL SETUP: jq unavailable"; exit 1; }
for f in "$WF" "$BODY" "$SIB"; do [[ -f "$f" ]] || { echo "FAIL SETUP: $f missing"; exit 1; }; done

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1"; [[ -n "${2:-}" ]] && printf '        %s\n' "$2"; return 0; }
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
# eq <description> <got> <want>
eq() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1" "got '${2:0:300}' want '${3:0:300}'"; fi; }

# INSTRUMENT SELF-TEST: drive both helpers once and require both counters to move before any row is believed.
_p0=$PASS; _f0=$FAIL
ok "self-test: ok() increments PASS" >/dev/null; bad "self-test: bad() increments FAIL" >/dev/null
if (( PASS == _p0 + 1 && FAIL == _f0 + 1 )); then PASS=$_p0; FAIL=$_f0; else printf 'FAIL INSTRUMENT: ok()/bad() did not move their counters\n' >&2; exit 2; fi
# ctl_moves_fail <command...>: run a verdict-owning helper once with a MUST-FAIL input in a SUBSHELL and require its FAIL counter to
# move (a helper whose verdict is discarded would keep every row green). The subshell unwinds the counters, so FLOOR is unaffected.
ctl_moves_fail() { ( _f1=$FAIL; "$@" >/dev/null 2>&1; (( FAIL > _f1 )) && echo moved || echo still ); }
ctl_report() { # name result: report via printf + exit status, never through the helper under test
  if [[ "$2" == moved ]]; then PASS=$((PASS + 1)); printf '  PASS: instrument control: %s FAILs on a must-fail input\n' "$1"
  else printf 'FAIL INSTRUMENT: %s did not move its FAIL counter on a must-fail input\n' "$1" >&2; exit 2; fi
}
ctl_report "eq()" "$(ctl_moves_fail eq "ctl" "a" "b")"
ctl_report "check()" "$(ctl_moves_fail check "ctl" false)"

# ---------------------------------------------------------------------------------------------------------------------------
# LITERAL ORACLES (never derived from the script under test).
SYMBOL_FUNCS="kr_tf kr_init kr_tf_prepare kr_dtf_standin kr_scrub kr_gate_rows kr_gate_targets kr_gate_replaces kr_gate_want kr_refuse kr_ok kr_inflight_check kr_chk_attempt kr_chk_quiet kr_summary kr_out kr_token_known kr_now kr_sleep kr_post_write_failure"
SYMBOL_ARRAYS="KR_GATE_TABLE KR_INFLIGHT_WORKFLOWS KR_VERDICT_TOKENS"
SYMBOL_SCALARS="KR_GATE_JQ KR_CHANGED KR_DTF_STANDIN KR_DTF_STANDIN_VERDICT"
# the sourced bodies the script calls, plus their transitive callees (kr_init -> kr_cleanup; kr_tf_prepare -> kr_dtf_standin; kr_post_write_failure -> the overridden pair)
SOURCED_CALLED="kr_tf kr_init kr_cleanup kr_tf_prepare kr_scrub kr_gate_rows kr_gate_targets kr_gate_replaces kr_gate_want kr_inflight_check kr_chk_attempt kr_chk_quiet kr_summary kr_token_known kr_now kr_sleep kr_post_write_failure kr_dtf_standin"
SOURCED_PIN="97d5686b29d33f74489eb6b8bef0f540e0e6edf7ca0000599ef1fbd8f5544223"
OVERRIDES="kr_refuse kr_ok kr_print_contract main kr_chk_confirm kr_stop_sentence kr_post_write_stop kr_file_issue kr_verdict_recipe kr_converge_cmd kr_cmd_notify"
KEYS="inngest_manual_trigger_secret_dev inngest_manual_trigger_secret_prd inngest_signing_key_dev inngest_event_key_dev kb_drift_ingest_signing_key egress_audit_ingest_token github_webhook_secret customer_github_webhook_secret"
ROTATABLE="inngest_manual_trigger_secret_dev inngest_manual_trigger_secret_prd inngest_signing_key_dev inngest_event_key_dev kb_drift_ingest_signing_key egress_audit_ingest_token github_webhook_secret customer_github_webhook_secret"
# #11927 (ADR-317 Amendment 2026-12-05): the soleur/dev-only keys whose rotation skips the production fleet redeploy, in the
# script's order; every other key redeploys (REDEPLOY_LIT is derived from the two literals, never from the script)
NO_REDEPLOY_LIT="inngest_manual_trigger_secret_dev inngest_signing_key_dev inngest_event_key_dev"
REDEPLOY_LIT="$(for k in $KEYS; do grep -qw -- "$k" <<<"$NO_REDEPLOY_LIT" || printf '%s ' "$k"; done | sed 's/ $//')"
# key|project|config|name : the copies each key's value lives in (the HCL is the independent side, Guard 5)
COPIES_LIT="inngest_manual_trigger_secret_dev|soleur|dev|INNGEST_MANUAL_TRIGGER_SECRET
inngest_manual_trigger_secret_prd|soleur|prd|INNGEST_MANUAL_TRIGGER_SECRET
inngest_signing_key_dev|soleur|dev|INNGEST_SIGNING_KEY
inngest_event_key_dev|soleur|dev|INNGEST_EVENT_KEY
kb_drift_ingest_signing_key|soleur|prd_kb_drift_walker|KB_DRIFT_INGEST_SIGNING_KEY
kb_drift_ingest_signing_key|soleur|prd|KB_DRIFT_INGEST_SIGNING_KEY
egress_audit_ingest_token|soleur|prd|EGRESS_AUDIT_INGEST_TOKEN
github_webhook_secret|soleur|prd|GITHUB_APP_WEBHOOK_SECRET
customer_github_webhook_secret|soleur|prd|CUSTOMER_GITHUB_APP_WEBHOOK_SECRET"
# the five doppler_secret rows that carry lifecycle.ignore_changes=[value] (replace-both); the other five update in place
IGNORE_SET="doppler_secret.inngest_manual_trigger_secret_dev doppler_secret.inngest_manual_trigger_secret_prd doppler_secret.inngest_signing_key_dev doppler_secret.inngest_event_key_dev doppler_secret.egress_audit_ingest_token_previous"
TOKENS="guard_ok ref_refused inputs_invalid actor_refused actor_not_owner rerun_refused confirm_mismatch quiet_window_missing approval_environment_unprotected webhook_patch_not_ready owner_step_open kb_drift_cron_window kb_drift_walker_in_flight run_in_flight run_list_unreadable redaction_coverage_unconfirmed credential_absent authorization_stale copy_unreadable partial_absent_state plan_ok plan_gate_refused replace_not_requested terraform_failed apply_failed post_hash_unreadable value_unchanged copies_differ rotated_redeploy_failed vector_restarted previous_not_cleared previous_not_staged owner_step_pending issue_unfiled rotate_ok rotate_ok_no_redeploy job_cancelled internal_error"
# tokens only the SOURCED code emits (the script reaches them through kr_chk_attempt, kr_chk_quiet and kr_tf_prepare)
TOKENS_SOURCED_ONLY="rerun_refused quiet_window_missing credential_absent"
PROJECTED_FIELDS="address actions action_reason before_null after_unknown_value"
OWNER_LOGIN="deruelle"
# budgets in whole minutes: guard step/job, apply step/job, redeploy step/job, notify step/job
MIN_GUARD_STEP=15; MIN_GUARD_JOB=25; MIN_APPROVE_STEP=1; MIN_APPROVE_JOB=11; MIN_APPLY_STEP=40; MIN_APPLY_JOB=50; MIN_REDEPLOY_STEP=85; MIN_REDEPLOY_JOB=120; MIN_VECTOR_STEP=15; MIN_CLEAR_STEP=40; MIN_CLEAR_JOB=50; MIN_NOTIFY_STEP=5; MIN_NOTIFY_JOB=15
# the apply step is init 300 + plan 900 + apply 900 + slack 300 seconds; the pre-write rule refuses when elapsed + 900 + 240 exceeds it
APPLY_STEP_S=2400; APPLY_BOUND_S=900; APPLY_MARGIN_S=240
REDACTION_LABELS="tainted-must-be-replaced deposed-will-be-destroyed drift-has-changed"
# the 12 tokens an apply can end with before the write (the tokens notify must never turn into a "write happened" issue) plus the three
# this review added: internal_error (no write_started marker), the egress refusal and the approval refusal
PREWRITE_TOKENS="rerun_refused authorization_stale credential_absent copy_unreadable plan_gate_refused replace_not_requested terraform_failed run_in_flight run_list_unreadable kb_drift_cron_window kb_drift_walker_in_flight inputs_invalid internal_error approval_environment_unprotected"
ROWS_KB=3; ROWS_OTHER=2
SHA256_OF() { sha256sum | cut -c1-64; }

# ---------------------------------------------------------------------------------------------------------------------------
# Synthesized sentinels: shaped like key material, built by concatenation, independent of the script's own scrub patterns.
S_B64="$(printf 'Zq3Xk9Lm2Pw7Rt5Vb8Yn1Hj4Gc6Fd0SaUe_Zq3Xk9Lm2Pw7' | cut -c1-43)"      # 43 chars of base64url (a random_id id)
S_HEX="$(printf '9f3a%.0s' {1..16})"                                              # 64 hex (a random_id hex)
S_SIGN="signkey-test-${S_HEX}"
S_STD="$(printf 'Qw3+Er5/Ty7+Ui9/Op1+As3/Df5+Gh7/Jk9+Lz1/Xc3+Vb5' | cut -c1-44)"               # 44 chars of standard base64 with + and /
S_TOKV="dp.st.$(printf 'ab12%.0s' {1..10})"                                       # a token-shaped root-variable value
OLD_PFX="old$(printf 'c3%.0s' {1..20})"

# ---------------------------------------------------------------------------------------------------------------------------
printf '\n=== A. static: the workflow (parsed once to JSON) ===\n'
python3 - "$WF" > "$TMP/wf.json" <<'PY'
import sys, yaml, json
d = yaml.safe_load(open(sys.argv[1]))
if True in d: d["on"] = d.pop(True)
print(json.dumps(d))
PY
[[ -s "$TMP/wf.json" ]] && jq -e . "$TMP/wf.json" >/dev/null 2>&1 || { echo "FAIL SETUP: the workflow does not parse"; exit 1; }
wq() { jq -r "$1" "$TMP/wf.json"; }
wqc() { jq -S -c "$1" "$TMP/wf.json"; }

eq "A1 triggers are exactly workflow_dispatch plus a registration push" "$(wqc '.on | keys')" '["push","workflow_dispatch"]'
eq "A2 the push trigger is main-only and scoped to this file alone" "$(wqc '.on.push | [.branches, .paths]')" '[["main"],[".github/workflows/key-rotate.yml"]]'
eq "A3 the jobs are exactly guard, approve, apply, redeploy, clear, notify" "$(wqc '.jobs | keys')" '["apply","approve","clear","guard","notify","redeploy"]'
eq "A4 every job carries an if: (its truth is EVALUATED in A20-A21, not matched as text)" "$(wqc '[.jobs[] | has("if")] | all')" 'true'
eq "A5 the dispatch inputs are mode, key, confirm, quiet_window, webhook_patch_ready (no reason input)" "$(wqc '.on.workflow_dispatch.inputs | keys')" '["confirm","key","mode","quiet_window","webhook_patch_ready"]'
eq "A6 mode is {plan, rotate} and key is the eight names, both required with no default" "$(wqc '.on.workflow_dispatch.inputs | [.mode.options, .key.options, .mode.required, .key.required, (.mode|has("default")), (.key|has("default"))]')" \
  '[["plan","rotate"],["inngest_manual_trigger_secret_dev","inngest_manual_trigger_secret_prd","inngest_signing_key_dev","inngest_event_key_dev","kb_drift_ingest_signing_key","egress_audit_ingest_token","github_webhook_secret","customer_github_webhook_secret"],true,true,false,false]'
eq "A7 quiet_window and webhook_patch_ready are booleans that default to false" "$(wqc '.on.workflow_dispatch.inputs | [.quiet_window, .webhook_patch_ready] | map([.type, .default])')" '[["boolean",false],["boolean",false]]'
eq "A7b webhook_patch_ready covers both webhook keys and remains readiness, not authorization" "$(wq '.on.workflow_dispatch.inputs.webhook_patch_ready.description')" 'github_webhook_secret and customer_github_webhook_secret: the owner has the GitHub App private key and the update step at hand for use right after the redeploy. Readiness, not the authorization.'
eq "A8 run-name starts with key-rotate (inngest-link-flip.sh Guard 3 keys on ^inngest-key-rotate plan)" "$(wq '."run-name"')" 'key-rotate ${{ inputs.mode }} ${{ inputs.key }}'
check "A9 run-name does not match ^inngest-key-rotate" bash -c "! jq -e '.\"run-name\" | test(\"^inngest-key-rotate\")' '$TMP/wf.json'"
eq "A10 workflow permissions are contents:read; each job widens only what it needs" "$(wqc '.permissions')" '{"contents":"read"}'
eq "A11 only the notify job holds issues:write; the guard reads issues; the write jobs hold no issues scope" "$(wqc '[.jobs[] | .permissions.issues // "none"] ')" '["read","none","none","none","none","write"]'
eq "A12 per-job permissions are the exact closed sets" "$(wqc '.jobs | [.guard.permissions, .approve.permissions, .apply.permissions, .redeploy.permissions, .clear.permissions, .notify.permissions]')" \
  '[{"actions":"read","contents":"read","issues":"read"},{"contents":"read"},{"actions":"read","contents":"read"},{"actions":"read","contents":"read"},{"actions":"read","contents":"read"},{"issues":"write"}]'
eq "A13 every remote action is pinned to a 40-hex SHA" "$(wqc '[.jobs[].steps[] | select(has("uses")) | .uses | select(startswith("./") | not) | split("@")[1] | split(" ")[0] | length == 40] | all')" 'true'
eq "A14 the action set is checkout, setup-terraform and the credential loader (no Doppler CLI action, no artifact or cache action)" "$(wqc '[.jobs[].steps[] | select(has("uses")) | .uses | split("@")[0]] | unique')" '["./.github/actions/infra-credentials","actions/checkout","hashicorp/setup-terraform"]'
eq "A15 no expression of any kind is interpolated into a run: body (everything arrives through env:)" "$(wqc '[.jobs[].steps[] | select(has("run")) | .run | contains("${{")] | any')" 'false'
eq "A16 no job condition reads a dispatch input (conditions read the guard's validated outputs)" "$(wqc '[.jobs[] | .if | tostring | contains("inputs.")] | any')" 'false'
eq "A17 every checkout drops its credentials" "$(wqc '[.jobs[].steps[] | select((.uses // "") | startswith("actions/checkout")) | .with["persist-credentials"]] | unique')" '[false]'
eq "A18 no continue-on-error anywhere" "$(wqc '[.. | objects | select(has("continue-on-error"))] | length')" '0'
check "A19 nothing is uploaded: no upload-artifact, no cache step, and no Terraform stream redirected to the summary" bash -c "! grep -Eq 'upload-artifact|actions/cache|GITHUB_STEP_SUMMARY' '$WF'"

# The job conditions as a PROGRAM: a small GitHub-expression evaluator (|| && ! == != parentheses, string literals, contexts, always() /
# cancelled() / success()), COPIED from inngest-key-rotate-workflow.test.sh section W (same grammar; this workflow has different jobs,
# outputs and scenarios). The table below is the expected evaluation; a swapped output or an `always() ||` changes a row.
cat > "$TMP/wfeval.py" <<'PY'
import re, sys, json
d = json.load(open(sys.argv[1])); jobs = d["jobs"]; mode = sys.argv[2]
ORDER = ["guard", "approve", "apply", "redeploy", "clear", "notify"]
STATUS = {"always", "cancelled", "failure", "success"}
def tokenize(src):
    toks, i = [], 0
    while i < len(src):
        c = src[i]
        if c.isspace(): i += 1; continue
        if src[i:i+2] in ("&&", "||", "==", "!="): toks.append(src[i:i+2]); i += 2; continue
        if c in "()!": toks.append(c); i += 1; continue
        if c == "'": j = src.index("'", i + 1); toks.append(("s", src[i+1:j])); i = j + 1; continue
        m = re.match(r"[A-Za-z_][A-Za-z0-9_.\-]*", src[i:])
        if not m: raise ValueError("unexpected %r" % c)
        toks.append(("i", m.group(0))); i += len(m.group(0))
    return toks
class P:
    def __init__(s, toks, ctx): s.t, s.k, s.ctx, s.used = toks, 0, ctx, set()
    def peek(s): return s.t[s.k] if s.k < len(s.t) else None
    def eat(s): v = s.t[s.k]; s.k += 1; return v
    def parse(s):
        v = s.o()
        if s.peek() is not None: raise ValueError("trailing")
        return v
    def o(s):
        v = s.a()
        while s.peek() == "||": s.eat(); r = s.a(); v = v if v else r
        return v
    def a(s):
        v = s.e()
        while s.peek() == "&&": s.eat(); r = s.e(); v = r if v else v
        return v
    def e(s):
        v = s.u()
        if s.peek() in ("==", "!="):
            op = s.eat(); r = s.u(); eq = str(v).lower() == str(r).lower(); return eq if op == "==" else not eq
        return v
    def u(s):
        if s.peek() == "!": s.eat(); return not s.u()
        return s.p()
    def p(s):
        t = s.eat()
        if t == "(": v = s.o(); assert s.eat() == ")"; return v
        if isinstance(t, tuple) and t[0] == "s": return t[1]
        if isinstance(t, tuple) and t[0] == "i":
            if s.peek() == "(":
                s.eat(); assert s.eat() == ")"; s.used.add(t[1]); return s.ctx["fn"](t[1])
            return s.ctx["var"](t[1])
        raise ValueError("bad token %r" % (t,))
def expr(cond, var, fn):
    src = str(cond).strip(); m = re.fullmatch(r"\$\{\{(.*)\}\}", src, re.S)
    p = P(tokenize(m.group(1) if m else src), {"var": var, "fn": fn}); return bool(p.parse()), p.used
def run(scn):
    res = {}; outs = {}
    for j in ORDER:
        needs = jobs[j].get("needs", []); needs = [needs] if isinstance(needs, str) else list(needs)
        def var(name):
            if name == "github.event_name": return scn["event"]
            if name == "github.run_id": return "RUNID"
            if name in ("true", "false"): return name == "true"
            m = re.fullmatch(r"needs\.([a-z0-9]+)\.result", name)
            if m: return res.get(m.group(1), "skipped")
            m = re.fullmatch(r"needs\.([a-z0-9]+)\.outputs\.([a-z_0-9]+)", name)
            if m: return outs.get(m.group(1), {}).get(m.group(2), "")
            raise ValueError("unknown context " + name)
        def fn(name):
            if name == "always": return True
            if name == "cancelled": return False
            if name == "success": return all(res.get(n) == "success" for n in needs)
            raise ValueError("unknown function " + name)
        ok, used = expr(jobs[j]["if"], var, fn)
        # GitHub semantics: a job-level if: with no status-check function is implicitly success() && <expr>; a SKIPPED need
        # makes success() false, and a needs.<job>.result READ does not suppress the implicit gate (only a status function
        # such as !cancelled() does) — plan's apply1/apply run because they pair the mode disjunct with !cancelled().
        if not (used & STATUS) and not all(res.get(n) == "success" for n in needs): ok = False
        if j == "guard": res[j] = scn.get("guard_result", "success") if ok else "skipped"
        else: res[j] = scn.get("force", {}).get(j, "success") if ok else "skipped"
        if j == "guard" and res[j] != "skipped": outs[j] = scn["gout"]
        if j == "approve" and res[j] != "skipped": outs[j] = {"approval_epoch": "1"}
        if j == "apply": outs[j] = {"write_started": "true"}
        if j == "redeploy": outs[j] = {"verdict": "rotate_ok"}
        if j == "clear": outs[j] = {"verdict": "rotate_ok"}
    return res
PLAN = {"go": "true", "mode": "plan", "key": "inngest_manual_trigger_secret_dev", "run_apply": "true", "run_redeploy": "false", "redaction_ok": "true"}
ROT = {"go": "true", "mode": "rotate", "key": "inngest_manual_trigger_secret_prd", "run_apply": "true", "run_redeploy": "true", "redaction_ok": "true"}
EGR = {"go": "true", "mode": "rotate", "key": "egress_audit_ingest_token", "run_apply": "true", "run_redeploy": "true", "redaction_ok": "true"}
D = "workflow_dispatch"
SC = [
 ("plan", dict(event=D, gout=PLAN)),
 ("rotate", dict(event=D, gout=ROT)),
 ("rotate/apply-fails", dict(event=D, gout=ROT, force={"apply": "failure"})),
 ("rotate/apply-cancelled", dict(event=D, gout=ROT, force={"apply": "cancelled"})),
 ("rotate/redeploy-fails", dict(event=D, gout=ROT, force={"redeploy": "failure"})),
 ("rotate-egress", dict(event=D, gout=EGR)),
 ("rotate-egress/redeploy-fails", dict(event=D, gout=EGR, force={"redeploy": "failure"})),
 ("rotate-egress/clear-fails", dict(event=D, gout=EGR, force={"clear": "failure"})),
 ("rotate/redaction-not-ok", dict(event=D, gout=dict(ROT, redaction_ok="false"))),
 ("rotate/redaction-missing", dict(event=D, gout={k: v for k, v in ROT.items() if k != "redaction_ok"})),
 ("guard-refused", dict(event=D, gout={"go": "false"}, guard_result="failure")),
 ("guard-ok-no-go", dict(event=D, gout=dict(ROT, go="false"))),
 ("push", dict(event="push", gout={})),
]
# #11927: ROT_DEV (a soleur/dev key) is evaluated only when its run_redeploy is passed in (argv[3]): the value is the C2.1
# guard run's own output (row A20d), never typed here. A documentation row: Guard 2 does not depend on it.
if len(sys.argv) > 3:
    ROT_DEV = dict(ROT, key="inngest_manual_trigger_secret_dev", run_redeploy=sys.argv[3])
    SC.insert(2, ("rotate-dev", dict(event=D, gout=ROT_DEV)))
for name, scn in SC:
    r = run(scn)
    print("%-26s %s" % (name, " ".join("%s=%s" % (j, r[j]) for j in ORDER)))
PY
cat > "$TMP/matrix.expected" <<'EOF'
plan                       guard=success approve=skipped apply=success redeploy=skipped clear=skipped notify=skipped
rotate                     guard=success approve=success apply=success redeploy=success clear=skipped notify=success
rotate-dev                 guard=success approve=success apply=success redeploy=skipped clear=skipped notify=success
rotate/apply-fails         guard=success approve=success apply=failure redeploy=skipped clear=skipped notify=success
rotate/apply-cancelled     guard=success approve=success apply=cancelled redeploy=skipped clear=skipped notify=success
rotate/redeploy-fails      guard=success approve=success apply=success redeploy=failure clear=skipped notify=success
rotate-egress              guard=success approve=success apply=success redeploy=success clear=success notify=success
rotate-egress/redeploy-fails guard=success approve=success apply=success redeploy=failure clear=skipped notify=success
rotate-egress/clear-fails  guard=success approve=success apply=success redeploy=success clear=failure notify=success
rotate/redaction-not-ok    guard=success approve=success apply=skipped redeploy=skipped clear=skipped notify=success
rotate/redaction-missing   guard=success approve=success apply=skipped redeploy=skipped clear=skipped notify=success
guard-refused              guard=failure approve=skipped apply=skipped redeploy=skipped clear=skipped notify=skipped
guard-ok-no-go             guard=success approve=skipped apply=skipped redeploy=skipped clear=skipped notify=skipped
push                       guard=skipped approve=skipped apply=skipped redeploy=skipped clear=skipped notify=skipped
EOF
matrix_of() { python3 "$TMP/wfeval.py" "$1" x ${2:+"$2"} 2>&1; }
MATRIX_NOW="$(matrix_of "$TMP/wf.json")"
eq "A20 the evaluated job matrix: plan runs guard and apply only; rotate runs all four; apply needs redaction_ok; notify runs after every outcome of a rotate (never plan, never a refused guard, never a push)" "$MATRIX_NOW" "$(grep -v '^rotate-dev ' "$TMP/matrix.expected")"
# A21: matrix mutants (a substring check passes each of these; the evaluated matrix does not)
wf_variant() { # name jq-filter -> $TMP/wfv-<name>.json
  jq -c "$2" "$TMP/wf.json" > "$TMP/wfv-$1.json"
}
wf_variant if_always '.jobs.apply.if = "${{ always() || (needs.guard.outputs.go == '"'"'true'"'"') }}"'
wf_variant no_redaction '.jobs.apply.if |= sub(" && needs.guard.outputs.redaction_ok == '"'"'true'"'"'"; "")'
wf_variant notify_plan '.jobs.notify.if |= sub(" && needs.guard.outputs.mode == '"'"'rotate'"'"'"; "")'
wf_variant no_dispatch '.jobs.guard.if = "${{ true }}"'
wf_variant redeploy_nosuccess '.jobs.redeploy.if |= sub(" && needs.apply.result == '"'"'success'"'"'"; "")'
# P1-1: without !cancelled() the implicit success() gate (a needs.<job>.result read does NOT suppress it) sees the
# skipped approve job and plan's apply never runs — the mutant flips plan's apply to skipped
wf_variant no_cancelled '.jobs.apply.if |= sub("!cancelled\\(\\) && "; "")'
for v in if_always no_redaction notify_plan no_dispatch redeploy_nosuccess no_cancelled; do
  [[ "$(matrix_of "$TMP/wfv-$v.json")" != "$MATRIX_NOW" ]] && ok "A21 matrix mutant $v changes the evaluated matrix" || bad "A21 matrix mutant $v is invisible to the evaluated matrix"
done
eq "A22 timeouts are the literals of the budget (guard 15/25, approve 1/11, apply 40/50, redeploy 85/120 +vector 15, clear 40/50, notify 5/15 minutes)" \
  "$(wqc '[.jobs.guard."timeout-minutes", (.jobs.guard.steps[] | select(.id == "guard") | ."timeout-minutes"), .jobs.approve."timeout-minutes", (.jobs.approve.steps[] | select(.id == "approve") | ."timeout-minutes"), .jobs.apply."timeout-minutes", (.jobs.apply.steps[] | select(.id == "apply") | ."timeout-minutes"), .jobs.redeploy."timeout-minutes", (.jobs.redeploy.steps[] | select(.id == "track") | ."timeout-minutes"), (.jobs.redeploy.steps[] | select(.id == "vector") | ."timeout-minutes"), .jobs.clear."timeout-minutes", (.jobs.clear.steps[] | select(.id == "clear") | ."timeout-minutes"), .jobs.notify."timeout-minutes", (.jobs.notify.steps[] | select(has("run")) | ."timeout-minutes")]')" \
  "[$MIN_GUARD_JOB,$MIN_GUARD_STEP,$MIN_APPROVE_JOB,$MIN_APPROVE_STEP,$MIN_APPLY_JOB,$MIN_APPLY_STEP,$MIN_REDEPLOY_JOB,$MIN_REDEPLOY_STEP,$MIN_VECTOR_STEP,$MIN_CLEAR_JOB,$MIN_CLEAR_STEP,$MIN_NOTIFY_JOB,$MIN_NOTIFY_STEP]"
eq "A23 every run and loader step carries its own timeout-minutes" "$(wqc '[.jobs[].steps[] | select(has("run") or ((.uses // "") | startswith("./"))) | has("timeout-minutes")] | all')" 'true'
STEPSUM_FILTER='[.jobs | to_entries[] | {job: .key, steps: ([.value.steps[] | (."timeout-minutes" // 0)] | add), bound: .value."timeout-minutes"} | select(.steps > .bound) | .job] | join(",")'
eq "A23b no job step timeouts sum to more than the job own timeout (a job bound below its step sum is a dead bound)" "$(wq "$STEPSUM_FILTER")" ''
wf_variant stepsum '.jobs.redeploy.steps |= map(if .id == "recheck" then ."timeout-minutes" = 30 else . end)'
eq "A23c control: a Re-checks step raised to 30 minutes is seen by the step-sum check (redeploy: 2+30+85+5 > 105)" "$(jq -r "$STEPSUM_FILTER" "$TMP/wfv-stepsum.json")" 'redeploy'
eq "A24 concurrency: dispatch group is the literal inngest-key-rotate (mutual exclusion with the sibling), the push run gets a distinct group, nothing cancels in progress" \
  "$(wqc '[.concurrency."cancel-in-progress", ([.jobs[] | .concurrency."cancel-in-progress"? ] | map(select(. != null)) | all(. == false))]')" '[false,true]'
cat > "$TMP/grp.py" <<'PY'
import json, re, sys
d = json.load(open(sys.argv[1]))
def ev(expr, event, mode):
    m = re.fullmatch(r"\$\{\{(.*)\}\}", expr.strip(), re.S)
    if not m: return expr.strip()
    s = m.group(1).strip()
    # A && 'x' || 'y'  /  A && 'x' || github.run_id
    mm = re.fullmatch(r"(.+?)\s*&&\s*'([^']*)'\s*\|\|\s*(?:'([^']*)'|github\.run_id)", s)
    assert mm, s
    cond, a, b = mm.group(1), mm.group(2), mm.group(3)
    lhs, rhs = re.fullmatch(r"(\S+)\s*==\s*'([^']*)'", cond).groups()
    val = {"github.event_name": event, "needs.guard.outputs.mode": mode}[lhs]
    return a if val == rhs else (b if b is not None else "RUNID")
wf = d["concurrency"]["group"]; ap = d["jobs"]["apply"]["concurrency"]["group"]; rd = d["jobs"]["redeploy"]["concurrency"]["group"]; cl = d["jobs"]["clear"]["concurrency"]["group"]
print(ev(wf, "workflow_dispatch", ""), ev(wf, "push", ""), ev(ap, "workflow_dispatch", "rotate"), ev(ap, "workflow_dispatch", "plan"), rd, cl)
PY
eq "A25 groups EVALUATED: dispatch=inngest-key-rotate, push=key-rotate-registration, apply=terraform-apply-web-platform-host for rotate only (a plan gets a per-run group), redeploy=web-1-swap" \
  "$(python3 "$TMP/grp.py" "$TMP/wf.json" 2>&1)" "inngest-key-rotate key-rotate-registration terraform-apply-web-platform-host RUNID web-1-swap terraform-apply-web-platform-host"
eq "A26 environments: apply and clear run in infra-privileged (the Tier-B environment), approve runs in key-rotate-approval, redeploy runs in deploy-channel; guard and notify hold none" "$(wqc '[.jobs[] | .environment // "none"]')" '["none","key-rotate-approval","infra-privileged","deploy-channel","infra-privileged","none"]'
eq "A27 the credential loader runs in the apply, redeploy and clear jobs only" "$(wqc '[.jobs[] | [.steps[] | select((.uses // "") | startswith("./.github/actions/infra-credentials"))] | length]')" '[0,0,1,1,1,0]'
SECRETS_OF() { jq -r --arg j "$1" '[.jobs[$j] | tostring | scan("secrets\\.([A-Z0-9_]+)") | .[0]] | unique | join(",")' "$TMP/wf.json"; }
eq "A28 secrets by job: guard and approve hold none; apply and clear hold the Tier-A token and the infra loader token; redeploy holds only the deploy-channel loader token; notify none" \
  "$(SECRETS_OF guard)|$(SECRETS_OF approve)|$(SECRETS_OF apply)|$(SECRETS_OF redeploy)|$(SECRETS_OF clear)|$(SECRETS_OF notify)" "||DOPPLER_TOKEN,DOPPLER_TOKEN_INFRA_PRIVILEGED|DOPPLER_TOKEN_DEPLOY_CHANNEL|DOPPLER_TOKEN,DOPPLER_TOKEN_INFRA_PRIVILEGED|"
eq "A29 every use of the secrets context is the dotted form secrets.NAME" "$(grep -oE 'secrets[^.A-Za-z_]|secrets$' "$WF" | wc -l | tr -d ' ')" '0'
# The trio (CTO F7): in exactly ONE step's env of exactly the redeploy job (the track.sh step), with no GH_TOKEN and no Doppler token there.
eq "A30 no step binds the deploy trio directly; the narrow loader supplies it ambiently, and the track/vector steps explicitly hold no GH_TOKEN or Doppler token" \
  "$(wqc '[.jobs | to_entries[] | .key as $j | .value.steps[] | select(.env // {} | keys | any(. == "WEBHOOK_DEPLOY_SECRET" or . == "CF_ACCESS_CLIENT_ID" or . == "CF_ACCESS_CLIENT_SECRET"))] | length')|$(wqc '[.jobs.redeploy.steps[] | select(.id == "track" or .id == "vector") | (.env // {} | keys | map(select(test("^(GH_TOKEN|DOPPLER)"))))] | flatten | length')" \
  '0|0'
eq "A31 the trio is not at workflow or job level and the apply job never names it" "$(wqc '[(.env // {} | keys), (.jobs | to_entries[] | .value.env // {} | keys)] | flatten | map(select(test("WEBHOOK_DEPLOY|CF_ACCESS"))) | length')|$(grep -c 'WEBHOOK_DEPLOY\|CF_ACCESS' <(wqc '.jobs.apply'))" '0|0'
eq "A32 WEB_HOST_PRIVATE_IPS is the pinned literal in the redeploy job env (web-hosts-fanout-parity.test.sh compares it with var.web_hosts)" "$(wq '.jobs.redeploy.env.WEB_HOST_PRIVATE_IPS')" '10.0.1.10,10.0.1.11'
eq "A33 the redeploy job's four steps run in the order: re-checks, track, vector, verdict; the verdict step always runs and the vector step needs the track for egress only" \
  "$(wqc '[.jobs.redeploy.steps[] | select(has("id")) | [.id, (.if // "")]]')" '[["recheck",""],["track","${{ steps.recheck.outcome == '"'"'success'"'"' }}"],["vector","${{ steps.track.outcome == '"'"'success'"'"' && needs.guard.outputs.key == '"'"'egress_audit_ingest_token'"'"' }}"],["final","${{ always() }}"]]'
eq "A34 the apply step holds no deploy webhook secret and no write-scoped token; its GH_TOKEN is the job token under actions:read" "$(wq '.jobs.apply.steps[] | select(.id == "apply") | .env.GH_TOKEN')" '${{ github.token }}'
eq "A35 the guard job's redaction step is after checkout and before the ladder, holds no env at all (no GH_TOKEN, no secrets), and the ladder step is last" \
  "$(wqc '[.jobs.guard.steps[] | [(.id // "-"), ((.env // {}) | keys | length)]]')" '[["-",0],["pre",0],["guard",6]]'
eq "A36 the guard job exports go, mode, key, run_apply, run_redeploy, guard_epoch and redaction_ok (redaction_ok from the redaction step, the rest from the ladder)" "$(wqc '.jobs.guard.outputs | to_entries | map([.key, (.value | capture("steps\\.(?<s>[a-z]+)\\.").s)])')" \
  '[["go","guard"],["mode","guard"],["key","guard"],["run_apply","guard"],["run_redeploy","guard"],["guard_epoch","guard"],["redaction_ok","pre"]]'
eq "A37 the run bodies: the approve stamp plus one script subcommand each" "$(wqc '[.jobs[].steps[] | select(has("run")) | .run | gsub("\\s+$"; "")]')" \
  '["bash scripts/key-rotate.sh precondition","bash scripts/key-rotate.sh guard","echo \"approval_epoch=$(date +%s)\" >> \"$GITHUB_OUTPUT\"","bash scripts/key-rotate.sh apply","bash scripts/key-rotate.sh redeploy recheck","bash scripts/key-rotate.sh redeploy track","bash scripts/key-rotate.sh redeploy vector","bash scripts/key-rotate.sh redeploy verdict","bash scripts/key-rotate.sh clear","bash scripts/key-rotate.sh notify"]'
eq "A38 setup-terraform is present with the pinned TERRAFORM_VERSION (positive row for the scoped Terraform check) in the apply and clear jobs (the two Terraform-running jobs)" \
  "$(wqc '[(.env.TERRAFORM_VERSION), ([.jobs[].steps[] | select((.uses // "") | startswith("hashicorp/setup-terraform"))] | length)]')" '["1.10.5",2]'
# The scoped Terraform check: PARSED run: bodies only, command-position regex, closed set; bypass-shape control rows prove the regex sees them.
TF_RE='(^|[;&|(]|[[:space:]])(command[[:space:]]+|env[[:space:]]+|exec[[:space:]]+|sudo[[:space:]]+)?(\$TF|\$\{TF\}|terraform)[[:space:]]+(init|plan|apply|show|refresh|destroy|import|state|output|console|-chdir)'
tf_hits_in_runs() { jq -r '.jobs[].steps[] | select(has("run")) | .run' "$1" | grep -Ec "$TF_RE" || true; }
eq "A39 no run: body of the workflow runs a Terraform command (command-position regex over PARSED run bodies; the script is the only caller)" "$(tf_hits_in_runs "$TMP/wf.json")" '0'
wf_variant tf_plan '.jobs.apply.steps += [{"run": "terraform plan -out=x"}]'
wf_variant tf_command '.jobs.apply.steps += [{"run": "command terraform apply"}]'
wf_variant tf_var '.jobs.apply.steps += [{"run": "$TF plan"}]'
wf_variant tf_env '.jobs.apply.steps += [{"run": "env terraform show -json p"}]'
for v in tf_plan tf_command tf_var tf_env; do
  [[ "$(tf_hits_in_runs "$TMP/wfv-$v.json")" == 1 ]] && ok "A40 control: the Terraform check sees the bypass shape $v" || bad "A40 control: the Terraform check misses $v"
done
wf_variant upload '.jobs.apply.steps += [{"uses": "actions/upload-artifact@v4"}]'
[[ "$(jq -r '[.jobs[].steps[] | (.uses // "") | select(startswith("actions/upload-artifact"))] | length' "$TMP/wfv-upload.json")" == 1 ]] && ok "A41 control: the upload check sees an upload-artifact step" || bad "A41 control: upload check blind"
check "A42 the workflow header states: dispatch-only, a production act, the typed confirm is a fat-finger guard and not the authorization, the repository is public" bash -c "grep -qi 'dispatch-only' '$WF' && grep -qi 'production act' '$WF' && grep -qi 'fat-finger' '$WF' && grep -qi 'repository is public' '$WF'"

# ---------------------------------------------------------------------------------------------------------------------------
printf '\n=== B. static: the script ===\n'
check "B1 the script parses clean (bash -n)" bash -n "$BODY"
if command -v shellcheck >/dev/null 2>&1; then check "B2 shellcheck is clean" "$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh" "$BODY"
elif [[ -n "${CI:-}" ]]; then bad "B2 shellcheck is absent under CI (an absent linter must FAIL there, not pass)"
else ok "B2 shellcheck not installed (local run); skipped"; fi
code_only() { grep -v '^ *#' "$1" | sed -E 's/^([^"'"'"']*[^"'"'"' ]) +#[^"'"'"']*$/\1/'; }
# fn_range <file> <name>: first and last line of a top-level function (a one-line definition is its own range)
fn_range() {
  awk -v n="$2" '$0 ~ "^"n"\\(\\) \\{" { s = NR; if ($0 ~ /\}[[:space:]]*$/ && $0 !~ /\{[[:space:]]*$/) { print s, NR; exit } f = 1; next } f && /^}/ { print s, NR; exit }' "$1"
}
fn_text() { local r; r="$(fn_range "$2" "$1")"; [[ -n "$r" ]] || return 1; sed -n "${r% *},${r#* }p" "$2"; }
# --- symbols: the list is a LITERAL here; the script's own list must equal it, and the sibling must define each with that type
SCRIPT_FUNCS="$(sed -n '/^KK_SYMBOL_FUNCS=(/,/)$/p' "$BODY" | tr -d '\n' | sed -E 's/^KK_SYMBOL_FUNCS=\(//; s/\)$//; s/[[:space:]]+/ /g; s/^ //; s/ $//')"
eq "B3 the script's type-checked function list equals the literal list (20 names)" "$SCRIPT_FUNCS" "$SYMBOL_FUNCS"
SIB_TYPES="$(env -i PATH="$PATH" bash -c '
  source "$1"
  for f in $2; do declare -F "$f" >/dev/null && printf "F:%s\n" "$f" || printf "MISSING-F:%s\n" "$f"; done
  for a in $3; do [[ "$(declare -p "$a")" == "declare -a "* ]] && printf "A:%s\n" "$a" || printf "BAD-A:%s\n" "$a"; done
  for s in $4; do [[ "$(declare -p "$s")" == "declare -- "* ]] && printf "S:%s\n" "$s" || printf "BAD-S:%s\n" "$s"; done' _ "$SIB" "$SYMBOL_FUNCS" "$SYMBOL_ARRAYS" "$SYMBOL_SCALARS" 2>&1)"
eq "B4 the sibling defines every one of those symbols with the expected type (functions; writable arrays; scalars)" "$(grep -cE '^(F|A|S):' <<<"$SIB_TYPES")|$(grep -cE '^(MISSING|BAD)' <<<"$SIB_TYPES")" "$(( $(wc -w <<<"$SYMBOL_FUNCS") + $(wc -w <<<"$SYMBOL_ARRAYS") + $(wc -w <<<"$SYMBOL_SCALARS") ))|0"
SRC_LN="$(grep -n '^source ' "$BODY" | head -1 | cut -d: -f1)"; FIRST_FN="$(grep -nE '^[a-z_]+\(\) \{' "$BODY" | head -1 | cut -d: -f1)"
eq "B5 exactly one top-level source of the sibling, before every function definition" "$(grep -c '^source ' "$BODY")|$([[ -n "$SRC_LN" && -n "$FIRST_FN" && "$SRC_LN" -lt "$FIRST_FN" ]] && echo before)" '1|before'
PRE_LN="$(grep -n 'compgen -v' "$BODY" | head -1 | cut -d: -f1)"
eq "B6 the ^K[RK]_ refusal runs BEFORE the source (the loader exports a whole Doppler project and the sourced file assigns KR_*)" "$([[ -n "$PRE_LN" && "$PRE_LN" -lt "$SRC_LN" ]] && echo before)" 'before'
pre_rc() { env -i PATH="$PATH" HOME="$TMP" GITHUB_ACTIONS=true "$@" bash "$BODY" --print-contract >"$TMP/pre.out" 2>&1; echo $?; }
eq "B7 under GITHUB_ACTIONS=true a stray KR_ name, a stray KK_ name each exit 78; a clean environment does not" "$(pre_rc KR_STRAY=1)|$(pre_rc KK_STRAY=1)|$(pre_rc A_OTHER=1)" '78|78|0'
B7_OUT="$(env -i PATH="$PATH" HOME="$TMP" GITHUB_ACTIONS=true KR_STRAY=sekret-value bash "$BODY" --print-contract 2>&1)"
eq "B7b the refusal names the variable and prints no value" "$(grep -c 'KR_STRAY' <<<"$B7_OUT")|$(grep -c 'sekret-value' <<<"$B7_OUT")" '1|0'
eq "B8 no set -e in any form and no trap in the script (the sourced kr_init owns the EXIT trap that removes the key-bearing temp files)" "$(code_only "$BODY" | grep -Ec '(^|[[:space:];])set +-[a-zA-Z]*e|(^|[[:space:];])trap ')" '0'
B9_RE='(^|[^_a-zA-Z-])(command[[:space:]]+|env[[:space:]]+|exec[[:space:]]+|sudo[[:space:]]+)?(\$TF|\$\{TF\}|terraform)"?([[:space:]]+-[^[:space:]]+)*[[:space:]]+(init|plan|apply|show|state|output|refresh|destroy|import|console)'
# b9_join: fold a backslash line continuation into one line (a `terraform -chdir=x \` + newline + `show` is one command)
b9_join() { sed -e ':a' -e '/\\$/{N;s/\\\n[[:space:]]*/ /;ta}'; }
eq "B9 no terraform command anywhere in the script, in any form the workflow-side check knows (-chdir and other flags, command/env/exec/sudo prefixes, a TF variable bare or quoted, a line continuation): the sourced kr_tf is the one chokepoint" "$(code_only "$BODY" | b9_join | grep -Ec "$B9_RE")|$(code_only "$BODY" | grep -c 'dop''pler run')" '0|0'
eq "B9b control rows: the script-side regex sees terraform -chdir=x show -json, a prefixed command, a TF variable, a QUOTED TF variable, env terraform, a flagged plan and a backslash-continued terraform -chdir=x (7 must-match) and misses kr_tf, a token name and plain prose (3 must-not-match)" "$(printf '%s\n' 'terraform -chdir=x show -json p' 'command terraform apply' '$TF plan' '"$TF" show -json p' 'env terraform show -json p' 'terraform -chdir=x -no-color plan' 'terraform -chdir=x \' '  show -json p' | b9_join | grep -Ec "$B9_RE")|$(printf '%s\n' 'echo terraform' 'kr_tf plan' 'a terraform_failed show' | b9_join | grep -Ec "$B9_RE")" '7|0'
eq "B12 no Terraform stream file is ever printed: no cat/head/tail/tee/printf/echo/sed/grep of a tf-*.out|err" "$(code_only "$BODY" | grep -Ec '(cat|head|tail|tee|printf|echo|sed|grep|less|more)[^|;]*tf-[a-z0-9${}_-]*\.(out|err)')" '0'
eq "B13 dop''pler secrets get appears exactly once (the egress PREVIOUS feed's value capture, into a variable, never printed); the sha256-silent classification goes through the shared doppler-read.sh hash mode" "$(code_only "$BODY" | grep -c 'dop''pler secrets get')|$(code_only "$BODY" | grep -c 'doppler-read.sh\" hash')|$(code_only "$BODY" | grep -c 'dop''pler secrets get EGRESS_AUDIT_INGEST_TOKEN --plain --raw -p soleur -c prd')" '1|1|1'
# gate table
GATE_ROWS="$(env -i PATH="$PATH" bash -c 'source "$1"; printf "%s\n" "${KR_GATE_TABLE[@]}"' _ "$BODY")"
eq "B14 the gate table has 18 rows: per key 1 phase-A row (random_id) plus 1 phase-B row per copy (kb_drift has 2 copies)" "$(wc -l <<<"$GATE_ROWS" | tr -d ' ')|$(grep -c '^A|' <<<"$GATE_ROWS")|$(grep -c '^B|' <<<"$GATE_ROWS")" '18|8|10'
ROWS_OK=0
for k in $KEYS; do
  n="$(grep -c "^[AB]|$k|" <<<"$GATE_ROWS")"; want=$ROWS_OTHER; [[ "$k" == kb_drift_ingest_signing_key || "$k" == egress_audit_ingest_token ]] && want=$ROWS_KB
  [[ "$n" == "$want" ]] || { ROWS_OK=1; bad "B15 key $k has $n gate rows, want $want (literal)"; }
done
[[ "$ROWS_OK" == 0 ]] && ok "B15 the expected row count per key is pinned from literals: 3 for kb_drift_ingest_signing_key and egress_audit_ingest_token (PREVIOUS rides apply-A), 2 for every other key"
BAD_FLAG="$(while IFS='|' read -r ph key addr flag acts; do
  case "$ph:$addr" in A:random_id.*) [[ "$flag|$acts" == "replace|delete,create" ]] || echo "bad-A:$addr" ;; B:doppler_secret.*)
    if grep -qw -- "$addr" <<<"$IGNORE_SET"; then [[ "$flag|$acts" == "replace|delete,create" ]] || echo "bad-ign:$addr"; else [[ "$flag|$acts" == "target|update" ]] || echo "bad-upd:$addr"; fi ;; *) echo "bad-shape:$addr" ;; esac
done <<<"$GATE_ROWS")"
eq "B16 the ignore_changes keys are replace-both (delete,create); the others update in place (target|update) - the IGNORE_SET literal is the oracle, Guard 5 derives it from the HCL" "$BAD_FLAG" ""
eq "B17 the copies table in the script equals the literal key|project|config|name table" "$(env -i PATH="$PATH" bash -c 'source "$1"; printf "%s\n" "${KK_COPIES[@]}"' _ "$BODY" | cut -d'|' -f1-4)" "$COPIES_LIT"
eq "B18 the -target and -replace flags are each built in exactly one place (the sourced kr_gate_targets / kr_gate_replaces; none in the script)" "$(code_only "$BODY" | grep -c -- '-target=')|$(code_only "$BODY" | grep -c -- "-replace=")" '0|1'
eq "B19 no resource address literal outside the table and the copies table (random_id., doppler_secret., hcloud_, terraform_data.)" "$(code_only "$BODY" | grep -v "^  '[AB]|" | grep -v "^  '[a-z_]*|soleur|" | grep -Ec '(random_id|doppler_secret|hcloud_[a-z]+|terraform_data|tls_[a-z]+)\.[a-z_]+')" '0'
# projection field list
PROJ_KEYS="$(code_only "$BODY" | sed -n "/^KK_PROJECT_JQ=/,/}]'\$/p" | grep -oE '\{address.*\}\]' | grep -oE '[a-z_]+:' | tr -d ':' | tr '\n' ' ' | sed 's/ $//')"
eq "B20 the plan projection keeps exactly these five fields (the full plan JSON holds every root variable and the prior state)" "$PROJ_KEYS" "$PROJECTED_FIELDS"
# tokens
PRINTED="$(env -i PATH=/usr/bin:/bin bash "$BODY" --print-contract 2>&1)"
eq "B21 --print-contract prints the key-rotate header" "$(head -1 <<<"$PRINTED")" 'key-rotate verdict-tokens'
eq "B22 the printed token set equals the literal 38 (set equality, no duplicates)" "$(tail -n +2 <<<"$PRINTED" | sort | tr '\n' ' ')|$(tail -n +2 <<<"$PRINTED" | sort | uniq -d | wc -l | tr -d ' ')" "$(tr ' ' '\n' <<<"$TOKENS" | sort | tr '\n' ' ')|0"
eq "B22b there are exactly 38 tokens" "$(wc -w <<<"$TOKENS" | tr -d ' ')" '38'
RUNBOOK="$REPO_ROOT/knowledge-base/engineering/operations/runbooks/key-rotation.md"
# a token counts only when it is a backticked cell of a table row in the Refusals / Verdicts sections (prose elsewhere does not count)
rb_rows() { sed -n '/^## Refusals (nothing written)/,/^## The GitHub webhook owner step/p' "$1" | grep '^|'; }
rb_missing() { local t rows; rows="$(rb_rows "$1")"; for t in $(tail -n +2 <<<"$PRINTED"); do grep -qF -- "\`$t\`" <<<"$rows" || printf '%s ' "$t"; done; }
eq "B22c every token printed by --print-contract appears in the runbook (an operator can look up each verdict: cause and next action)" "$(rb_missing "$RUNBOOK")" ''
sed 's/job_cancelled/xxx/g' "$RUNBOOK" > "$TMP/runbook-mut.md"
eq "B22d control: a runbook copy without the job_cancelled token is seen by the contract check" "$(rb_missing "$TMP/runbook-mut.md")" 'job_cancelled '
sed 's/^| `rotate_ok` |/| rotate_ok_prose |/' "$RUNBOOK" > "$TMP/runbook-mut2.md"
eq "B22e control: a token that survives only outside the Refusals and Verdicts tables (here rotate_ok moved out of its table row) is still reported missing" "$(rb_missing "$TMP/runbook-mut2.md")" 'rotate_ok '
EMITTED="$(code_only "$BODY" | grep -oE '(kr_refuse|kr_ok|kr_post_write_failure|kk_redeploy_refuse|KR_CHECK_TOKEN=|tok=)[ "]*[a-z][a-z0-9]*(_[a-z0-9]+)+' | awk '{print $NF}' | sed -E 's/^(KR_CHECK_TOKEN=|tok=)//' | tr -d '"' | sort -u)"
UNLISTED="$(LC_ALL=C comm -13 <(tr ' ' '\n' <<<"$TOKENS" | LC_ALL=C sort) <(grep -E '^[a-z]' <<<"$EMITTED" | LC_ALL=C sort) | grep -vxE 'rotate_ok|reason|kr_ok|kr_refuse' | tr '\n' ' ')"
eq "B23 every verdict literal the script emits is in the list" "$UNLISTED" ""
CODE_NOW="$(code_only "$BODY")"
never_of() { # <code> : listed tokens with neither an emitting call site (kr_refuse/kr_ok/kr_post_write_failure/KR_CHECK_TOKEN=/tok=) nor a sourced-only exemption
  local code="$1" t
  for t in $TOKENS; do
    grep -qE "(kr_refuse|kr_ok|kr_post_write_failure|KR_CHECK_TOKEN=|tok=)[ \"]*${t}([^a-z0-9_]|\$)" <<<"$code" || grep -qw -- "$t" <<<"$TOKENS_SOURCED_ONLY" || printf '%s ' "$t"
  done
}
NEVER="$(never_of "$CODE_NOW")"
eq "B24 every listed token has an emitting literal in the script or sits on the literal sourced-only exemption list (rerun_refused, quiet_window_missing, credential_absent)" "$NEVER" ""
# overrides: defined once, at top level
OV_BAD=""; for f in $OVERRIDES kr_out; do [[ "$(grep -c "^${f}() {" "$BODY")" == 1 ]] || OV_BAD="$OV_BAD $f"; done
eq "B25 each of the 11 same-name redefinitions (and the kr_out allowlist) is defined exactly once at top level" "$OV_BAD" ""
# leaked text
eq "B26 the script's code names no converge command: the only 'converge' word in code is the function name kr_converge_cmd" "$(code_only "$BODY" | grep -ci 'converge')|$(code_only "$BODY" | grep -c 'kr_converge_cmd')" "$(code_only "$BODY" | grep -c 'kr_converge_cmd')|$(code_only "$BODY" | grep -c 'kr_converge_cmd')"
eq "B26b inngest-key-rotate appears in code only as the sourced path and as an in-flight workflow name" "$(code_only "$BODY" | grep -c 'inngest-key-rotate')" "$(code_only "$BODY" | grep 'inngest-key-rotate' | grep -c 'scripts/inngest-key-rotate.sh\|KR_INFLIGHT_WORKFLOWS\|sourced')"
# sha256 over the sourced bodies the script calls (by function range, not declare -f): a semantic change forces a deliberate update
PIN_TXT=""; for f in $SOURCED_CALLED; do PIN_TXT+="$(fn_text "$f" "$SIB")"$'\n'; done
PIN_TXT+="$(grep '^KR_EMPTY_SHA=' "$SIB")"$'\n'
PIN_NOW="$(printf '%s' "$PIN_TXT" | SHA256_OF)"
eq "B27 sha256 of the sourced function bodies this script calls (and their transitive callees) equals the pinned value" "$PIN_NOW" "$SOURCED_PIN"
eq "B27b the sourced temp prefix (CTO F1) is still inngest-key-rotate.XXXXXX inside kr_init" "$(fn_text kr_init "$SIB" | grep -c 'inngest-key-rotate.XXXXXX')" '1'
eq "B27c every sourced function listed for the pin was found (no empty range)" "$(for f in $SOURCED_CALLED; do fn_range "$SIB" "$f" | grep -c . ; done | sort | uniq -c | tr -s ' ' | tr '\n' ';')" " $(wc -w <<<"$SOURCED_CALLED" | tr -d ' ') 1;"
# in-flight list and the workflows it names exist
INF="$(env -i PATH="$PATH" bash -c 'source "$1"; printf "%s\n" "${KR_INFLIGHT_WORKFLOWS[@]}"' _ "$BODY")"
eq "B28 the in-flight list is exactly the seven related workflows (key-rotate.yml is NOT in it: the sourced helper counts later runs too)" "$(sort <<<"$INF" | tr '\n' ' ')" "apply-deploy-pipeline-fix.yml apply-web-platform-infra.yml cutover-inngest.yml deploy-inngest-image.yml inngest-key-rotate.yml inngest-link-flip.yml web-platform-release.yml "
MISSING_WF=""; for w in $INF kb-drift-walker.yml; do [[ -f "$REPO_ROOT/.github/workflows/$w" ]] || MISSING_WF="$MISSING_WF $w"; done
eq "B29 every workflow the in-flight list and the walker rung name exists under .github/workflows (a rename would be a permanent run_list_unreadable)" "$MISSING_WF" ""
eq "B30 the committed owner allowlist is the CODEOWNERS owner, exactly" "$(env -i PATH="$PATH" bash -c 'source "$1"; printf "%s" "${KK_OWNER_LOGINS[*]}"' _ "$BODY")|$(grep -E '^\*[[:space:]]+@' "$REPO_ROOT/.github/CODEOWNERS" | awk '{print $2}' | tr -d '@')" "$OWNER_LOGIN|$OWNER_LOGIN"
# budgets (seconds) -> the workflow timeouts above are literals; the script's table must agree
BUD="$(env -i PATH="$PATH" bash -c 'source "$1"; echo "$KR_GUARD_S $KR_GUARD_JOB_S $KK_APPLY_STEP_S $KK_APPLY_JOB_S $KR_REDEPLOY_STEP_S $KK_REDEPLOY_JOB_S $KR_NOTIFY_S $KR_NOTIFY_JOB_S"' _ "$BODY")"
eq "B31 the script's budget table in minutes equals the literal workflow timeouts (guard 15/25, apply 40/50, redeploy 85/105, notify 5/15)" "$(for s in $BUD; do echo $(( (s + 59) / 60 )); done | tr '\n' ' ')" "$MIN_GUARD_STEP $MIN_GUARD_JOB $MIN_APPLY_STEP $MIN_APPLY_JOB $MIN_REDEPLOY_STEP $MIN_REDEPLOY_JOB $MIN_NOTIFY_STEP $MIN_NOTIFY_JOB "
eq "B32 no test seam (KR_*, KK_*) is set anywhere in the workflow's code (comments may name the budget table)" "$(grep -v '^ *#' "$WF" | grep -cE '\bK[RK]_[A-Z_]+')" '0'
eq "B33 the Terraform plan variables come only from the loader and the doppler-run shape: the workflow sets no TF_VAR and no TF_LOG" "$(grep -cE 'TF_VAR_|TF_LOG' "$WF")" '0'
eq "B34 the redaction row labels the precondition requires are the literal three (tainted, deposed, drift)" "$(env -i PATH="$PATH" bash -c 'source "$1"; printf "%s" "${KK_REDACTION_LABELS[*]}"' _ "$BODY")" "$REDACTION_LABELS"
eq "B35 KK_APPROVAL_ENV_BOUND is true now that the approve job binds the reviewer-gated key-rotate-approval environment (#11923); the apply job keeps infra-privileged" "$(env -i PATH="$PATH" bash -c 'source "$1"; printf "%s" "$KK_APPROVAL_ENV_BOUND"' _ "$BODY")|$(wq '.jobs.apply.environment')|$(wq '.jobs.approve.environment')" 'true|infra-privileged|key-rotate-approval'
# kb_drift window parity: the walker's cron and job timeout, parsed from its workflow, must sit inside [KK_KB_WIN_START_S, +KK_KB_WIN_LEN_S]
WALKER_WF="$REPO_ROOT/.github/workflows/kb-drift-walker.yml"
win_covers() { # <cron> <timeout-minutes> <win-start-s> <win-len-s> -> covered|outside|not-daily
  local m h dom mon dow
  read -r m h dom mon dow <<<"$1"
  [[ "$dom $mon $dow" == "* * *" && "$m" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ ]] || { echo not-daily; return; }
  local s=$((h * 3600 + m * 60)) e=$((h * 3600 + m * 60 + $2 * 60))
  (( s >= $3 && e <= $3 + $4 )) && echo covered || echo outside
}
WALK_CRON="$(grep -E '^[[:space:]]*- cron:' "$WALKER_WF" | head -1 | sed -E 's/.*cron:[[:space:]]*"([^"]+)".*/\1/')"
WALK_TMO="$(awk '/timeout-minutes:/ {print $2; exit}' "$WALKER_WF")"
read -r KB_WIN_S KB_WIN_L <<<"$(env -i PATH="$PATH" bash -c 'source "$1"; echo "$KK_KB_WIN_START_S $KK_KB_WIN_LEN_S"' _ "$BODY")"
eq "B36 the kb-drift walker's cron (parsed from kb-drift-walker.yml) and job timeout lie inside the script's [03:00, 03:30] window constants" "$WALK_CRON|$WALK_TMO|$(win_covers "$WALK_CRON" "$WALK_TMO" "$KB_WIN_S" "$KB_WIN_L")" '0 3 * * *|15|covered'
eq "B36b control: a 45-minute walker timeout, a 04:00 cron and a weekly cron are each outside or not-daily for the same window" "$(win_covers '0 3 * * *' 45 "$KB_WIN_S" "$KB_WIN_L")|$(win_covers '0 4 * * *' 15 "$KB_WIN_S" "$KB_WIN_L")|$(win_covers '0 3 * * 1' 15 "$KB_WIN_S" "$KB_WIN_L")" 'outside|outside|not-daily'

# N3: the web-1-swap member workflows the redeploy poll skips are pinned against the workflow files and the parity test
SWAP_LIT="web-platform-release.yml apply-deploy-pipeline-fix.yml"
swap_probe() { env -i PATH="$PATH" bash -c 'source "$1"; printf "%s" "${KK_SWAP_MEMBER_WORKFLOWS[*]}"' _ "$1"; }
# the web-1-swap jobs PER in-flight workflow, parsed from the yml (a job's concurrency, string or mapping), against a literal map: membership is per JOB
# but the redeploy poll skips per WORKFLOW, so a workflow with several swap jobs is only safe to skip when ALL of its swap jobs are the ones queued behind us.
cat > "$TMP/swapjobs.py" <<'SJPY'
import sys, yaml
d = sys.argv[1]
for w in sorted(sys.argv[2:]):
    y = yaml.safe_load(open("%s/%s" % (d, w)))
    jobs = []
    for n, j in (y.get("jobs") or {}).items():
        c = j.get("concurrency")
        g = c.get("group") if isinstance(c, dict) else c
        if g == "web-1-swap": jobs.append(n)
    if jobs: print(w + ":" + ",".join(sorted(jobs)))
SJPY
swap_jobs() { python3 "$TMP/swapjobs.py" "$REPO_ROOT/.github/workflows" "$@"; }
mapfile -t SWAP_WFS < <(tr ' ' '\n' <<<"$INF" | sort)
SWAP_JOBS_LIT="apply-deploy-pipeline-fix.yml:apply apply-web-platform-infra.yml:vector_redeliver,web_host_create,web_host_replace,workspaces_luks_cutover,workspaces_luks_recut web-platform-release.yml:deploy"
PARITY="$REPO_ROOT/apps/web-platform/infra/web-1-swap-concurrency-parity.test.sh"
eq "B37 N3 the web-1-swap members the redeploy poll skips equal the literal pair; the per-JOB map of the in-flight workflows (parsed from the yml) equals the literal map: the pipeline-fix apply job, five apply-web-platform-infra jobs and the release deploy job; the parity test enrols both members" \
  "$(swap_probe "$BODY")|$(swap_jobs "${SWAP_WFS[@]}" | tr '\n' ' ' | sed 's/ $//')|$(grep -cE 'assert_member "\$(RELEASE|PIPELINE_FIX)_WF"' "$PARITY")" "$SWAP_LIT|$SWAP_JOBS_LIT|2"
eq "B37b N3 the redeploy poll skips web-platform-release.yml and apply-deploy-pipeline-fix.yml but NOT apply-web-platform-infra.yml although that file carries six swap jobs: the conservative side (a queued swap job of that file blocks the poll for the wait and ends rotated_redeploy_failed; UNVERIFIED live; since #11927 a dev rotation runs no redeploy, so the first prd-class rotate settles it); its routine apply job is not in the group (the parity test pins that)" \
  "$(swap_probe "$BODY" | grep -c 'apply-web-platform-infra.yml' || true)|$(grep -c 'routine .apply. job in apply-web-platform-infra.yml is enrolled' "$PARITY")" '0|1'
bud2_of() { env -i PATH="$PATH" bash -c 'source "$1"; echo "$KK_KB_BUDGET_APPLY_S $KK_KB_BUDGET_PREAPPLY_S $KK_RECHECK_STEP_S $KK_REDEPLOY_JOB_S"' _ "$1"; }
RECHECK_MIN="$(wq '.jobs.redeploy.steps[] | select(.id == "recheck") | ."timeout-minutes"')"
eq "B31b N12 the kb_drift window budgets include the Re-checks step: apply 8100 s (2400 + 600 + 5100), pre-apply 6900 s (900 + 300 + 600 + 5100), the step is 600 s = the workflow's 10 minutes, the redeploy job 7200 s (6300 + the 900 s vector leg)" "$(bud2_of "$BODY")|$RECHECK_MIN" '8100 6900 600 7200|10'
rd_probe() { env -i PATH="$PATH" bash -c 'source "$1"; echo "$KK_REDEPLOY_WAIT_S $KK_REDEPLOY_ITER_S $KK_GH_POLL_S"' _ "$1"; }
rd_fits() { local w i g; read -r w i g <<<"$(rd_probe "$1")"; echo "$w $i $g $(( w + i <= RECHECK_MIN * 60 ? 1 : 0 ))"; }
eq "B38 N6 the redeploy wait (480 s) plus one poll iteration (five run lists at the 20 s cap = 100 s) fits the Re-checks step's 10-minute timeout" "$(rd_fits "$BODY")" '480 100 20 1'
# #11927 (Guard 2): the committed no-redeploy column. The oracles are the suite's literals (NO_REDEPLOY_LIT, KEYS); each "every" loop
# carries a per-item floor so a loop that checked nothing cannot pass.
src_arr() { env -i PATH="$PATH" bash -c 'source "$1"; printf "%s\n" "${'"$2"'[@]}"' _ "$1"; }
eq "B40 KK_NO_REDEPLOY_KEYS is the literal three soleur/dev keys, in order (a prd key added to the column turns this pin)" "$(src_arr "$BODY" KK_NO_REDEPLOY_KEYS | tr '\n' ' ' | sed 's/ $//')" "$NO_REDEPLOY_LIT"
nr_in_keys() { local k n=0 bad=""; while IFS= read -r k; do [[ -n "$k" ]] || continue; n=$((n + 1)); src_arr "$1" KK_KEYS | grep -x -- "$k" >/dev/null || bad="$bad $k"; done < <(src_arr "$1" KK_NO_REDEPLOY_KEYS); printf '%s|%s' "$n" "$bad"; }
eq "B40b every KK_NO_REDEPLOY_KEYS member is a KK_KEYS member (floor: the 3 literal members were each checked)" "$(nr_in_keys "$BODY")" "$(wc -w <<<"$NO_REDEPLOY_LIT" | tr -d ' ')|"
nr_copies() { # per member: ok when it has at least one KK_COPIES row and every such row is project soleur, config dev
  local k rows n nd out=""
  while IFS= read -r k; do
    [[ -n "$k" ]] || continue
    rows="$(src_arr "$1" KK_COPIES | grep "^${k}|")"; n="$(grep -c . <<<"$rows")"; nd="$(grep -c "^${k}|soleur|dev|" <<<"$rows")"
    if [[ "$n" -ge 1 && "$n" == "$nd" ]]; then out="$out $k:ok"; else out="$out $k:rows=$n,dev=$nd"; fi
  done < <(src_arr "$1" KK_NO_REDEPLOY_KEYS)
  printf '%s' "${out# }"
}
eq "B40c every KK_NO_REDEPLOY_KEYS member has at least one KK_COPIES row and every one of its rows is soleur/dev (floor: one verdict per literal member)" "$(nr_copies "$BODY")" "$(for k in $NO_REDEPLOY_LIT; do printf '%s:ok ' "$k"; done | sed 's/ $//')"
nr_probe() { env -i PATH="$PATH" bash -c 'source "$1"; shift; for k in "$@"; do kk_no_redeploy "$k"; printf "%s=%s " "${k:-EMPTY}" "$?"; done' _ "$1" $KEYS "" inngest_manual_trigger_secret_dev_x; }
NR_WANT="$(for k in $KEYS; do if grep -qw -- "$k" <<<"$NO_REDEPLOY_LIT"; then printf '%s=0 ' "$k"; else printf '%s=1 ' "$k"; fi; done)EMPTY=1 inngest_manual_trigger_secret_dev_x=1 "
NR_GOT="$(nr_probe "$BODY")"
eq "B40d kk_no_redeploy (sourced) over all eight keys, the empty string and a _x near-miss: exactly the three soleur/dev keys return 0 (a first-member-only or prefix check turns a field)" "$NR_GOT|$(grep -o '=0 ' <<<"$NR_GOT" | wc -l | tr -d ' ')" "$NR_WANT|3"
# runbook parity: the keys the runbook's "The eight keys" table marks rotate_ok_no_redeploy are exactly the literal column (a 4th
# dev-only key added to the script and NO_REDEPLOY_LIT but not to the runbook table, or the reverse, turns this row)
rb_nr_keys() { sed -n '/^## The eight keys/,/^## /p' "$1" | grep '^| `[a-z_]*` |' | grep -F '`rotate_ok_no_redeploy`' | sed -E 's/^\| `([a-z_]+)`.*/\1/' | sort | tr '\n' ' ' | sed 's/ $//'; }
NR_SORTED="$(tr ' ' '\n' <<<"$NO_REDEPLOY_LIT" | sort | tr '\n' ' ' | sed 's/ $//')"
eq "B40e the runbook key table marks exactly the NO_REDEPLOY_LIT keys rotate_ok_no_redeploy (and every other key's row does not)" "$(rb_nr_keys "$RUNBOOK")" "$NR_SORTED"
sed '/^| `github_webhook_secret` |/ s/$/ `rotate_ok_no_redeploy`/' "$RUNBOOK" > "$TMP/runbook-mut3.md"
eq "B40f control: a runbook copy whose github_webhook_secret row also carries the token is seen by the parity check" "$(rb_nr_keys "$TMP/runbook-mut3.md")" "$(printf '%s\n' $NO_REDEPLOY_LIT github_webhook_secret | sort | tr '\n' ' ' | sed 's/ $//')"
# the premise of the column (user-impact P3): no workflow, composite action or web-platform infra file READS soleur/dev; the only
# config-dev lines there are the doppler_secret WRITERS of this closed list (file:address). Comment lines are dropped; the test
# class (*.test.sh, tests/ dirs) is out of scope: fixtures and strict-fake harness lines, never run on a host or a runner as a read.
DEV_WRITERS_LIT="apps/web-platform/infra/inngest.tf:doppler_secret.inngest_event_key_dev apps/web-platform/infra/inngest.tf:doppler_secret.inngest_manual_trigger_secret_dev apps/web-platform/infra/inngest.tf:doppler_secret.inngest_signing_key_dev apps/web-platform/infra/legal-acceptance-secrets.tf:doppler_secret.legal_acceptance_verify_token_dev"
DEV_RE=$'(^|[^A-Za-z0-9_-])(-c|--config)([[:space:]]+|=)["\']?dev([^A-Za-z0-9_-]|$)|DOPPLER_CONFIG[[:space:]]*[=:][[:space:]]*["\']?dev([^A-Za-z0-9_-]|$)|^[[:space:]]*config[[:space:]]*=[[:space:]]*"dev"'
dev_reads() { # <root> -> sorted <relpath>:<enclosing Terraform block type.name> per hit (READ outside a .tf block)
  local root="$1" f
  while IFS= read -r f; do
    awk -v rel="${f#"$root"/}" -v re="$DEV_RE" '
      /^[[:space:]]*(#|\/\/)/ { next }
      /^(resource|data)[[:space:]]+"/ { split($0, q, "\""); blk = (q[1] ~ /^data/ ? "data." : "") q[2] "." q[4] }
      /^module[[:space:]]+"/ { split($0, q, "\""); blk = "module." q[2] }
      /^}/ { blk = ""; next }
      $0 ~ re { print rel ":" ((rel ~ /\.tf$/ && blk != "") ? blk : "READ") }' "$f"
  done < <(find "$root/.github/workflows" "$root/.github/actions" "$root/apps/web-platform/infra" -type f ! -name '*.test.sh' ! -path '*/tests/*' \
    ! -path '*/node_modules/*' ! -path '*/.terraform/*' -print0 2>/dev/null | xargs -0 grep -lIE -- "$DEV_RE" 2>/dev/null | sort)
}
eq "B41 no workflow, composite action or web-platform infra file reads soleur/dev (-c dev, --config dev, DOPPLER_CONFIG=dev, a config \"dev\" outside a doppler_secret writer): the only hits are the closed list of four doppler_secret writers" "$(dev_reads "$REPO_ROOT" | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//')" "$DEV_WRITERS_LIT"
DS="$TMP/devscan"; mkdir -p "$DS/.github/workflows" "$DS/.github/actions/a" "$DS/apps/web-platform/infra/tests"
printf 'jobs:\n  j:\n    steps:\n      # run: secrets-cli read -p soleur -c dev\n      - run: secrets-cli read -p soleur -c dev\n        env:\n          DOPPLER_CONFIG: dev\n' > "$DS/.github/workflows/x.yml"
printf 'resource "doppler_secret" "w" {\n  config = "dev"\n}\ndata "doppler_secrets" "r" {\n  config = "dev"\n}\n' > "$DS/apps/web-platform/infra/x.tf"
printf 'secrets-cli read --config=dev\n' > "$DS/apps/web-platform/infra/x.test.sh"; printf 'X="$(secrets-cli read --config=dev)"\n' > "$DS/apps/web-platform/infra/z.sh"; printf 'secrets-cli read -c dev\n' > "$DS/apps/web-platform/infra/tests/y.sh"
eq "B41b control: on a scratch tree the scan reports a workflow read (twice: -c dev and DOPPLER_CONFIG: dev, never the comment line) a data source reading dev and a script read inside a command substitution, and accepts the writer; the test class is skipped" "$(dev_reads "$DS" | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')" ".github/workflows/x.yml:READ .github/workflows/x.yml:READ apps/web-platform/infra/x.tf:data.doppler_secrets.r apps/web-platform/infra/x.tf:doppler_secret.w apps/web-platform/infra/z.sh:READ"

printf '\n=== C0. --print-contract: offline, credential-free, fast ===\n'
T0=$SECONDS
PC_OUT="$(env -i PATH=/usr/bin:/bin bash "$BODY" --print-contract 2>&1)"; PC_RC=$?
eq "C0.1 --print-contract exits 0 under an empty environment, prints the header and 38 snake_case tokens, one per line, within 15 s" "$PC_RC|$(tail -n +2 <<<"$PC_OUT" | grep -Ec '^[a-z][a-z0-9]*(_[a-z0-9]+)+$')|$(( SECONDS - T0 < 15 ? 1 : 0 ))" '0|38|1'

# ---------------------------------------------------------------------------------------------------------------------------
printf '\n=== C. behaviour against stubs: the world ===\n'
at() { date -u -d "2026-11-02 $1" +%s; }       # at HH:MM:SS -> epoch (the single fake clock)
NOW0="$(at 12:00:00)"
TODAY="$(date -u -d "@$NOW0" +%F)"
UPPER() { printf '%s' "$1" | tr '[:lower:]' '[:upper:]'; }
triple_of() { # key index(1-based) -> "project config name"
  grep "^$1|" <<<"$COPIES_LIT" | sed -n "${2:-1}p" | awk -F'|' '{print $2, $3, $4}'
}

# make_world <dir>: a hermetic fake world (PATH shims + a state directory the shims read). Built ONCE and cp -a'd per scenario.
make_world() {
  local d="$1" k p c n
  assert_fixture_dir "$d"
  mkdir -p "$d/bin" "$d/state" "$d/infra" "$d/rt"
  printf '%s\n' "$NOW0" > "$d/state/now"
  printf '%s\n%s\n%s\n%s\n%s\n%s\n' "$S_B64" "$S_HEX" "$S_SIGN" "$(printf 'x' | SHA256_OF)" "$S_STD" "$S_TOKV" > "$d/state/sent"
  while IFS='|' read -r k p c n; do
    printf '%s' "${OLD_PFX}-${p}-${c}-${n}" > "$d/state/copy_${p}_${c}_${n}"
  done <<<"$COPIES_LIT"
  printf '[{"name":"action-required"},{"name":"owner_step_pending"}]' > "$d/state/labels.json"
  # the live environment verify (kk_chk_approval): protected by default; scenarios overwrite for unprotected arms
  printf '%s' '{"protection_rules":[{"type":"required_reviewers","reviewers":[{"type":"User","reviewer":{"login":"rev-user","id":54279}}]},{"type":"branch_policy"}]}' > "$d/state/env_protection.json"
  # the deployment-branch-policies endpoint: main-only by default
  printf '%s' '{"count":1,"branch_policies":[{"id":1,"name":"main","type":"branch"}]}' > "$d/state/env_policies.json"
  # the PREVIOUS secret exists (created by the merge apply, value ""); the apply-A replace fills it, the clear empties it
  : > "$d/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS"
  printf '%s' "${OLD_PFX}-soleur-prd-EGRESS_AUDIT_INGEST_TOKEN" > "$d/state/old_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN"
  # the vector leg's per-host frames (stale: start_ts 1, the previous component)
  printf '%s' '10.0.1.10' > "$d/state/vself"
  printf '{"component":"web-platform","reason":"ok","start_ts":1,"exit_code":0}\n' > "$d/state/vframe_10.0.1.10"
  printf '{"component":"web-platform","reason":"ok","start_ts":1,"exit_code":0}\n' > "$d/state/vframe_10.0.1.11"
  cat > "$d/bin/adv" <<'SH'
#!/usr/bin/env bash
echo "sleep $1" >> "$STUB/sleep.log"
s="$(cat "$STUB/state/now")"; echo $((s + ${1:-5})) > "$STUB/state/now"
SH
  cat > "$d/bin/doppler" <<'SH'
#!/usr/bin/env bash
# STRICT: every modelled call is matched on its WHOLE argv (verb, name, -p project, -c config) and on the token class of the call
# (the copy reads carry the Terraform token). Anything else is refused with exit 64 and logged to refusals.log, which the suite
# requires to be empty for every non-mutant scenario.
printf 'dop''pler %s\n' "$*" >> "$STUB/doppler.log"
refuse() { echo "doppler REFUSED: $*" >> "$STUB/refusals.log"; exit 64; }
if [[ "$1" == run ]]; then
  [[ "$*" == "run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- "* ]] || refuse "$@"
  shift; while [[ $# -gt 0 && "$1" != -- ]]; do shift; done; shift
  # the tf-var transformer exposes EVERY name of soleur/prd_terraform as TF_VAR_*; the config carries a STALE
  # EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS copy (#12299). --preserve-env: an exported name wins even when empty, so the
  # injection fills only a slot the caller left unset (apply-A's previous feed and the clear's shadow export close it).
  if [[ -z "${TF_VAR_egress_audit_ingest_token_previous+x}" ]]; then
    echo "doppler-run injected stale TF_VAR_egress_audit_ingest_token_previous" >> "$STUB/injected.log"
    export TF_VAR_egress_audit_ingest_token_previous="stale-prd_terraform-copy"
  fi
  exec "$@"
fi
[[ "${DOPPLER_TOKEN:-}" == dp.tffixture ]] || refuse "copy call with token class '${DOPPLER_TOKEN:-}': $*"
S="$STUB/state"
if [[ "$1 $2" == "secrets --only-names" ]]; then
  [[ "$3" == -p && "$5" == -c && $# == 6 ]] || refuse "$@"
  p="$4"; c="$6"
  [[ -f "$S/names_rc_${p}_${c}" ]] && exit "$(cat "$S/names_rc_${p}_${c}")"
  [[ -f "$S/names_empty_${p}_${c}" ]] && exit 0
  # the real table format (borders, one NAME column)
  printf '┌──────────────────────────────────┐\n│ NAME                             │\n├──────────────────────────────────┤\n│ OTHER_SECRET                     │\n'
  # exact listing: a secret NAME is upper-case, so another config whose name extends this one (prd vs prd_kb_drift_walker) is skipped
  for f in "$S"/copy_${p}_${c}_*; do [[ -f "$f" ]] || continue; nm="${f##*/copy_${p}_${c}_}"; [[ "$nm" =~ ^[A-Z][A-Z0-9_]*$ ]] || continue; printf '│ %-32s │\n' "$nm"; done
  printf '└──────────────────────────────────┘\n'
  exit 0
fi
[[ "$1" == secrets && "$2" == get && "$4" == --plain && "$5" == --raw && "$6" == -p && "$8" == -c && $# == 9 ]] || refuse "$@"
nm="$3"; p="$7"; c="$9"; f="$S/copy_${p}_${c}_${nm}"
[[ -f "$S/get_junk_fail_${p}_${c}_${nm}" ]] && { echo "Error: boom"; exit 1; }
[[ -f "$S/get_empty_${p}_${c}_${nm}" ]] && exit 0
[[ -f "$S/get_rc_${p}_${c}_${nm}" ]] && exit "$(cat "$S/get_rc_${p}_${c}_${nm}")"
[[ -f "$f" ]] || exit 1
if [[ -f "$S/lag_${p}_${c}_${nm}" ]]; then # read-after-write lag: the old value for the first N reads
  n="$(cat "$S/lag_${p}_${c}_${nm}")"
  if [[ "$n" -gt 0 ]]; then echo $((n - 1)) > "$S/lag_${p}_${c}_${nm}"; cat "$S/old_${p}_${c}_${nm}"; exit 0; fi
fi
cat "$f"
SH
  cat > "$d/bin/terraform" <<'SH'
#!/usr/bin/env bash
# A stub with real fidelity: plan actions are DERIVED from argv (-target/-replace) and from a LITERAL ignore_changes set (the four inngest_* secrets).
S="$STUB/state"
echo "terraform $1 TFLOG=${TF_LOG:-unset} TFLOGPATH=${TF_LOG_PATH:-unset}" >> "$STUB/tf.log"
{ read -r B64; read -r HEX; read -r SIGN; read -r SHA; read -r STD; read -r TOKV; } < "$S/sent"
sentinels() { # key-shaped strings on BOTH streams, as the real tool prints them
  printf 'random_id.x: Creation complete after 0s [id=%s]\n  hex = "%s"\n  value = "%s"\n  sha = "%s"\n  std = "%s"\n  var = "%s"\n' "$B64" "$HEX" "$SIGN" "$SHA" "$STD" "$TOKV"
  printf 'Error: refresh [id=%s] hex=%s %s %s %s %s\n' "$B64" "$HEX" "$SIGN" "$SHA" "$STD" "$TOKV" >&2
  [[ -f "$S/tf_err_text" ]] && cat "$S/tf_err_text" >&2
  return 0
}
refuse() { echo "terraform REFUSED: $sub $*" >> "$STUB/refusals.log"; exit 64; }
[[ -n "${TF_LOG_PATH:-}" ]] && printf 'TRACE [id=%s]\n' "$B64" > "$TF_LOG_PATH"
[[ -n "${TF_LOG:-}" ]] && printf 'TRACE value=%s\n' "$SIGN" >&2
rcf() { [[ -f "$S/$1" ]] && cat "$S/$1" || echo 0; }
IGN="doppler_secret.inngest_manual_trigger_secret_dev doppler_secret.inngest_manual_trigger_secret_prd doppler_secret.inngest_signing_key_dev doppler_secret.inngest_event_key_dev"
parent_of() { case "$1" in
  doppler_secret.kb_drift_ingest_signing_key|doppler_secret.kb_drift_ingest_signing_key_app_runtime) echo random_id.kb_drift_ingest_signing_key ;;
  doppler_secret.github_app_webhook_secret) echo random_id.github_webhook_secret ;;
  doppler_secret.customer_github_app_webhook_secret) echo random_id.customer_github_webhook_secret ;;
  doppler_secret.*) echo "random_id.${1#doppler_secret.}" ;;
esac; }
copy_of() { case "$1" in # address -> project_config_name (the file stem)
  doppler_secret.inngest_manual_trigger_secret_dev) echo soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET ;;
  doppler_secret.inngest_manual_trigger_secret_prd) echo soleur_prd_INNGEST_MANUAL_TRIGGER_SECRET ;;
  doppler_secret.inngest_signing_key_dev) echo soleur_dev_INNGEST_SIGNING_KEY ;;
  doppler_secret.inngest_event_key_dev) echo soleur_dev_INNGEST_EVENT_KEY ;;
  doppler_secret.kb_drift_ingest_signing_key) echo soleur_prd_kb_drift_walker_KB_DRIFT_INGEST_SIGNING_KEY ;;
  doppler_secret.kb_drift_ingest_signing_key_app_runtime) echo soleur_prd_KB_DRIFT_INGEST_SIGNING_KEY ;;
  doppler_secret.egress_audit_ingest_token) echo soleur_prd_EGRESS_AUDIT_INGEST_TOKEN ;;
  doppler_secret.egress_audit_ingest_token_previous) echo soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS ;;
  doppler_secret.github_app_webhook_secret) echo soleur_prd_GITHUB_APP_WEBHOOK_SECRET ;;
  doppler_secret.customer_github_app_webhook_secret) echo soleur_prd_CUSTOMER_GITHUB_APP_WEBHOOK_SECRET ;;
esac; }
sub="$1"; shift
# STRICT: exactly the modelled argv per subcommand (kr_tf_prepare, kk_gate_plan, kk_cmd_apply); anything else is refused and logged
case "$sub" in
  init) [[ "$*" == "-input=false -lockfile=readonly" ]] || refuse "$@" ;;
  plan) pl=""; for a in "$@"; do case "$a" in -no-color) pl="${pl}n" ;; -input=false) pl="${pl}i" ;; -out=*) pl="${pl}o" ;; -var=ssh_key_path=*/ci_ssh_key.pub) pl="${pl}v" ;; -target=*|-replace=*) ;; *) refuse "$@" ;; esac; done
        [[ "$(grep -o . <<<"$pl" | sort | tr -d '\n')" == inov ]] || refuse "$@" ;;
  show) [[ $# == 2 && "$1" == -json ]] || refuse "$@" ;;
  apply) [[ $# == 3 && "$1" == -no-color && "$2" == -input=false ]] || refuse "$@" ;;
esac
case "$sub" in
  init) sentinels; exit "$(rcf init_rc)" ;;
  plan)
    out=""; : > "$STUB/last_def"
    for a in "$@"; do
      case "$a" in
        -out=*) out="${a#-out=}" ;;
        -target=*) echo "T ${a#-target=}" >> "$STUB/last_def" ;;
        -replace=*) echo "R ${a#-replace=}" >> "$STUB/last_def" ;;
      esac
    done
    cp "$STUB/last_def" "$out"
    [[ -f "$S/plan_adv" ]] && "$STUB/bin/adv" "$(cat "$S/plan_adv")"
    echo "plan $(tr '\n' ' ' < "$out")" >> "$STUB/tf.log"
    sentinels; exit "$(rcf plan_rc)" ;;
  show)
    def="${@: -1}"
    if [[ -f "$S/show_raw" ]]; then cat "$S/show_raw"; echo "[id=$B64]" >&2; exit "$(rcf show_rc)"; fi
    entries=("$(jq -cn --arg id "$B64" '{address:"doppler_project.inngest",mode:"managed",type:"doppler_project",name:"inngest",change:{actions:["no-op"],before:{id:$id},after:{id:$id},after_unknown:{}}}')")
    while read -r kind addr; do
      [[ -n "$addr" ]] || continue
      if [[ "$kind" == T ]] && grep -q "^R $addr\$" "$def"; then continue; fi
      reason=""; unknown=true; bnull=false
      case "$addr" in
        random_id.*)
          if [[ -f "$S/state_absent_$addr" ]]; then acts='["create"]'; bnull=true
          elif grep -q "^R $addr\$" "$def"; then acts='["delete","create"]'; reason=replace_by_request; [[ -f "$S/tainted_$addr" ]] && reason=replace_because_tainted
          else acts='["no-op"]'; fi ;;
        doppler_secret.*)
          par="$(parent_of "$addr")"; stem="$(copy_of "$addr")"
          if [[ ! -f "$S/copy_$stem" ]]; then acts='["create"]'; bnull=true
          elif grep -q "^R $addr\$" "$def"; then acts='["delete","create"]'; reason=replace_by_request; [[ -f "$S/tainted_$addr" ]] && reason=replace_because_tainted
          elif grep -q "^R $par\$" "$def"; then if grep -qw -- "$addr" <<<"$IGN"; then acts='["no-op"]'; else acts='["update"]'; fi
          else acts='["no-op"]'; fi ;;
        *) acts='["update"]' ;;
      esac
      [[ -f "$S/nounknown_$addr" ]] && unknown=false
      # the egress PREVIOUS satellite is var-fed: every real plan knows its value (after_unknown.value is never true),
      # the shape the live plan gate refused on — modelled always, never behind a state file
      [[ "$addr" == doppler_secret.egress_audit_ingest_token_previous ]] && unknown=false
      [[ -f "$S/actions_$addr" ]] && { acts="$(cat "$S/actions_$addr")"; [[ "$acts" == '["create"]' ]] && bnull=true; }
      [[ -f "$S/nonnullbefore_$addr" ]] && bnull=false
      entries+=("$(jq -cn --arg a "$addr" --argjson acts "$acts" --arg r "$reason" --argjson bn "$bnull" --argjson unk "$unknown" --arg id "$B64" --arg hex "$HEX" --arg std "$STD" \
        '{address:$a,mode:"managed",type:($a|split(".")[0]),name:($a|split(".")[1]),change:{actions:$acts,before:(if $bn then null else {id:$id,hex:$hex,b64_url:$id,b64_std:$std,value:("signkey-test-"+$hex)} end),after:{id:$id},after_unknown:{id:true,hex:true,b64_url:true,b64_std:true,value:$unk}}} + (if $r != "" then {action_reason:$r} else {} end)')")
    done < <(sort -u "$def")
    for f in "$S"/drop_*; do [[ -f "$f" ]] || continue; a="${f##*/drop_}"; mapfile -t entries < <(printf '%s\n' "${entries[@]}" | jq -c --arg a "$a" 'select(.address != $a)'); done
    for f in "$S"/dup_*; do [[ -f "$f" ]] || continue; a="${f##*/dup_}"; entries+=("$(printf '%s\n' "${entries[@]}" | jq -c --arg a "$a" 'select(.address == $a)' | head -1)"); done
    [[ -f "$S/reverse" ]] && mapfile -t entries < <(printf '%s\n' "${entries[@]}" | tac)
    extra='[]'; [[ -f "$S/plan_extra" ]] && extra="$(cat "$S/plan_extra")"
    printf '%s\n' "${entries[@]}" | jq -cs --argjson extra "$extra" --arg tok "$TOKV" --arg id "$B64" --arg hex "$HEX" \
      '{format_version:"1.2",terraform_version:"1.10.5",variables:{doppler_token_workplace:{value:$tok}},prior_state:{values:{root_module:{resources:[{address:"random_id.prior",values:{id:$id,hex:$hex}}]}}},resource_changes:(. + $extra)}'
    echo "refresh [id=$B64]" >&2
    exit "$(rcf show_rc)" ;;
  apply)
    def="${@: -1}"
    n=$(( $(cat "$S/applyn" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$S/applyn"
    echo "apply" >> "$STUB/tf.log"
    # observation INSIDE the window: had the gate (the projection file) and the last re-checks run before the write?
    echo "obs proj=$(ls "$STUB"/rt/inngest-key-rotate.*/proj-p.json 2>/dev/null | wc -l | tr -d ' ') ghcalls=$(wc -l < "$STUB/gh.log" 2>/dev/null || echo 0)" >> "$STUB/apply_obs.log"
    sentinels
    if [[ -f "$S/apply_deletes" ]]; then # the destroy half of a -replace ran, the create did not
      for a in $(grep '^R doppler_secret' "$def" | cut -d' ' -f2); do rm -f "$S/copy_$(copy_of "$a")"; done
      exit 1
    fi
    if [[ ! -f "$S/apply_noeffect" ]]; then
      newv="new${n}$(printf 'e%.0s' {1..40})"
      while read -r kind addr; do
        [[ "$kind" == R && "$addr" == random_id.* ]] || continue
        for a in $(grep '^[TR] doppler_secret' "$def" | cut -d' ' -f2 | sort -u); do
          [[ "$(parent_of "$a")" == "$addr" ]] || continue
          stem="$(copy_of "$a")"
          # an ignore_changes secret changes only when it is itself replaced; the others follow the replaced random_id
          if grep -qw -- "$a" <<<"$IGN" && ! grep -q "^R $a\$" "$def"; then continue; fi
          [[ -f "$S/apply_skip_$a" ]] && continue
          old="$(cat "$S/copy_$stem" 2>/dev/null)"
          v="$newv"; [[ -f "$S/apply_diverge_$a" ]] && v="${newv}d"
          printf '%s' "$v" > "$S/copy_$stem"
          if [[ -f "$S/lag_reads" ]]; then printf '%s' "$old" > "$S/old_$stem"; cp "$S/lag_reads" "$S/lag_$stem"; fi
        done
      done < "$def"
      # a directly-replaced doppler_secret whose parent is NOT replaced (the egress PREVIOUS row) takes the TF_VAR-fed
      # value: the old CURRENT at apply-A, "" at the clear (the var default)
      for a in $(grep '^R doppler_secret' "$def" | cut -d' ' -f2 | sort -u); do
        par="$(parent_of "$a")"
        grep -q "^R $par\$" "$def" && continue
        stem="$(copy_of "$a")"
        [[ -f "$S/apply_skip_$a" ]] && continue
        printf '%s' "${TF_VAR_egress_audit_ingest_token_previous:-}" > "$S/copy_$stem"
      done
    fi
    for f in "$S"/apply_dropcopy_*; do [[ -f "$f" ]] || continue; rm -f "$S/copy_$(copy_of "${f##*/apply_dropcopy_}")"; done
    [[ -f "$S/post_get_fail" ]] && for a in $(grep '^[TR] doppler_secret' "$def" | cut -d' ' -f2 | sort -u); do echo 1 > "$S/get_rc_$(copy_of "$a")"; done
    exit "$(rcf apply_rc)" ;;
  *) refuse "$@" ;;
esac
SH
  cat > "$d/bin/timeout" <<'SH'
#!/usr/bin/env bash
# a logging shim over the real timeout: the suite reads the caps the script puts on its Terraform and Doppler calls from timeout.log
echo "timeout $*" >> "$STUB/timeout.log"
exec /usr/bin/timeout "$@"
SH
  cat > "$d/bin/rm" <<'SH'
#!/usr/bin/env bash
# a logging shim over rm: a DIRECTORY argument (the EXIT trap removing the temp dir) is logged with the number of Terraform stream or
# saved-plan files still inside it; the suite requires 0 on every path (N1)
for a in "$@"; do [[ -d "$a" ]] && echo "$(ls "$a" 2>/dev/null | grep -Ec '^(tf-|tfplan-)')" >> "$STUB/tfleft.log"; done
exec "$(PATH=/usr/bin:/bin command -v rm)" "$@"
SH
  cat > "$d/bin/ssh-keygen" <<'SH'
#!/usr/bin/env bash
f=""; while [[ $# -gt 0 ]]; do [[ "$1" == -f ]] && f="$2"; shift; done
: > "$f"; : > "$f.pub"
SH
  cat > "$d/bin/gh" <<'SH'
#!/usr/bin/env bash
# STRICT: --repo, the workflow, the status, the label and the json fields of every modelled call are matched; anything else is refused
# with exit 64 and logged to refusals.log (required empty for every non-mutant scenario).
echo "gh $*" >> "$STUB/gh.log"
S="$STUB/state"
refuse() { echo "gh REFUSED: $*" >> "$STUB/refusals.log"; exit 64; }
arg_after() { local k="$1" prev=""; shift; for a in "$@"; do [[ "$prev" == "$k" ]] && { printf '%s' "$a"; return 0; }; prev="$a"; done; return 1; }
if [[ "$1" == api ]]; then # the environment live verify (no --repo flag; the paths are exact)
  case "$*" in
    "api repos/acme/repo/environments/key-rotate-approval")
      [[ -f "$S/env_api_rc" ]] && exit "$(cat "$S/env_api_rc")"
      cat "$S/env_protection.json"; exit 0 ;;
    "api repos/acme/repo/environments/key-rotate-approval/deployment-branch-policies"|"api --paginate repos/acme/repo/environments/key-rotate-approval/deployment-branch-policies")
      [[ -f "$S/env_pol_api_rc" ]] && exit "$(cat "$S/env_pol_api_rc")"
      cat "$S/env_policies.json"; exit 0 ;;
    *) refuse "$@" ;;
  esac
fi
[[ "$(arg_after --repo "$@")" == acme/repo ]] || refuse "$@"
case "$1 $2" in
  "run list")
    [[ -f "$S/runlist_rc" ]] && exit "$(cat "$S/runlist_rc")"
    wf="$(arg_after --workflow "$@")"; st="$(arg_after --status "$@")"
    [[ "$(arg_after --json "$@")" == databaseId && "$(arg_after --limit "$@")" == 50 ]] || refuse "$@"
    case "$wf" in apply-web-platform-infra.yml|apply-deploy-pipeline-fix.yml|web-platform-release.yml|inngest-key-rotate.yml|inngest-link-flip.yml|cutover-inngest.yml|deploy-inngest-image.yml|key-rotate.yml|kb-drift-walker.yml) ;; *) refuse "$@" ;; esac
    case "$st" in in_progress|queued|waiting|pending|requested) ;; *) refuse "$@" ;; esac
    [[ -f "$S/runlist_rc_$wf" ]] && exit "$(cat "$S/runlist_rc_$wf")"
    cf="$S/calls_${wf}_${st}"; c=$(( $(cat "$cf" 2>/dev/null || echo 0) + 1 )); echo "$c" > "$cf"
    if [[ -f "$S/late_after_${wf}_${st}" && "$c" -gt "$(cat "$S/late_after_${wf}_${st}")" ]]; then echo '[{"databaseId":777}]'; exit 0; fi
    if [[ -f "$S/clear_after_${wf}_${st}" && "$c" -gt "$(cat "$S/clear_after_${wf}_${st}")" ]]; then echo '[]'; exit 0; fi
    cat "$S/runs_${wf}_${st}.json" 2>/dev/null || echo '[]' ;;
  "label list")
    [[ "$(arg_after --json "$@")" == name && "$(arg_after --limit "$@")" == 1000 ]] || refuse "$@"
    [[ -f "$S/label_list_rc" ]] && exit "$(cat "$S/label_list_rc")"
    cat "$S/labels.json" ;;
  "issue list")
    lab="$(arg_after --label "$@")"; [[ "$(arg_after --state "$@")" == open && "$(arg_after --limit "$@")" == 1000 ]] || refuse "$@"
    [[ -f "$S/issue_list_rc" ]] && exit "$(cat "$S/issue_list_rc")"
    case "$lab" in
      action-required) [[ "$(arg_after --json "$@")" == number,title ]] || refuse "$@"; cat "$S/issues.json" 2>/dev/null || echo '[]' ;;
      owner_step_pending) [[ "$(arg_after --json "$@")" == title ]] || refuse "$@"; cat "$S/issues_owner.json" 2>/dev/null || echo '[]' ;;
      *) refuse "$@" ;;
    esac ;;
  "issue create")
    t="$(arg_after --title "$@")"; bf="$(arg_after --body-file "$@")"
    labs=""; prev=""; for a in "$@"; do [[ "$prev" == --label ]] && labs="$labs $a"; prev="$a"; done
    for l in $labs; do grep -q "\"$l\"" "$S/labels.json" || { echo "could not add label: '$l' not found" >&2; exit 1; }; done
    # state/create_vanishes: the create never lands — it exits 1, prints no URL, and nothing ever lists
    [[ -f "$S/create_vanishes" ]] && exit 1
    n=$(( $(cat "$S/issuen" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$S/issuen"
    echo "$t | labels:$labs" >> "$STUB/issues_created.log"; cp "$bf" "$STUB/issue_body_$n.md"
    jq -c --arg t "$t" --argjson n "$((100 + n))" '. + [{number:$n,title:$t}]' "$S/issues.json" 2>/dev/null > "$S/issues.tmp" || jq -cn --arg t "$t" --argjson n "$((100 + n))" '[{number:$n,title:$t}]' > "$S/issues.tmp"
    mv "$S/issues.tmp" "$S/issues.json"
    # state/create_rc: the response was lost AFTER the issue landed — the client sees this exit code, the issue exists
    [[ -f "$S/create_rc" ]] && exit "$(cat "$S/create_rc")"
    echo "https://github.example/acme/repo/issues/$((100 + n))" ;;
  "issue comment") [[ "$3" =~ ^[0-9]+$ ]] || refuse "$@"; cp "$(arg_after --body-file "$@")" "$STUB/comment_body_$3.md"; echo "$3" >> "$STUB/issues_commented.log" ;;
  "issue close") [[ "$3" =~ ^[0-9]+$ ]] || refuse "$@"; [[ -f "$S/issue_close_rc" ]] && exit "$(cat "$S/issue_close_rc")"; echo "$3" >> "$STUB/issues_closed.log" ;;
  *) refuse "$@" ;;
esac
exit 0
SH
  cat > "$d/bin/curl" <<'SH'
#!/usr/bin/env bash
# STRICT: GET */hooks/deploy-status and POST */hooks/deploy only. The merged status is composed from per-host frames:
#   state/vself           the responding host's ip;  state/vframe_<ip>  one JSON frame per host
#   state/vskip_<ip>      when present, a "restart vector" POST does NOT update this host's frame
#   state/vskip_once_<ip> when present, only the FIRST "restart vector" POST skips this host (then is consumed)
#   state/vbusy_<ip>      when present, holds N: the host's deploy is in flight for the next N status reads (its slot
#                         serves the running frame, or state/vbusyframe_<ip>'s content — e.g. a lock_contention frame);
#                         when the counter drains the deploy's terminal ok frame lands in vframe_<ip>
cat >/dev/null 2>&1 || true   # the --config - channel (stdin)
S="$STUB/state"; method=GET; out=""; data=""; url=""
prev=""; for a in "$@"; do case "$prev" in -X) method="$a" ;; -o) out="$a" ;; -d|--data-binary) data="$a" ;; esac; [[ "$a" == http* ]] && url="$a"; prev="$a"; done
echo "curl $method $url" >> "$STUB/curl.log"
refuse() { echo "curl REFUSED: $*" >> "$STUB/refusals.log"; exit 64; }
emit() { [[ -n "$out" ]] && printf '%s' "$2" > "$out"; printf '%s' "$1"; }
frame_of() { # <ip> -> the host's current frame (a busy host reports its in-flight deploy frame)
  local ip="$1" n
  if [[ -f "$S/vbusy_$ip" ]]; then
    n=$(( $(cat "$S/vbusy_$ip") - 1 )); echo "$n" > "$S/vbusy_$ip"
    if (( n <= 0 )); then
      rm -f "$S/vbusy_$ip"
      # the deploy that held the lock finishes: its terminal frame (start_ts one tick older than the next write)
      printf '{"component":"web-platform","reason":"ok","start_ts":%s,"exit_code":0}\n' "$(( $(cat "$S/now") - 1 ))" > "$S/vframe_$ip"
      cat "$S/vframe_$ip"; return
    fi
    if [[ -f "$S/vbusyframe_$ip" ]]; then cat "$S/vbusyframe_$ip"; else printf '{"component":"web-platform","reason":"running","start_ts":%s,"exit_code":-1}\n' "$(cat "$S/now")"; fi
    return
  fi
  cat "$S/vframe_$ip"
}
compose() {
  local self base ip f pj
  self="$(cat "$S/vself")"; base="$(frame_of "$self")"; pj='{}'
  for f in "$S"/vframe_*; do ip="${f##*/vframe_}"; [[ "$ip" == "$self" ]] && continue; pj="$(jq -c --arg ip "$ip" --argjson fr "$(frame_of "$ip")" '. + {($ip): $fr}' <<<"$pj")"; done
  jq -nc --argjson base "$base" --argjson pj "$pj" '$base + {peers: $pj}'
}
if [[ "$method" == POST && "$url" == */hooks/deploy ]]; then
  [[ "$(jq -r '.command // ""' <<<"$data")" == "restart vector _ _" ]] || refuse "$@"
  echo "webhook restart-vector peers=$(jq -r '.peers // ""' <<<"$data")" >> "$STUB/webhook.log"
  [[ -f "$S/post_rc" ]] && exit "$(cat "$S/post_rc")"
  ts="$(cat "$S/now")"
  for f in "$S"/vframe_*; do ip="${f##*/vframe_}"
    [[ -f "$S/vskip_$ip" ]] && continue
    # a host mid-deploy holds the lock: the fanned-out restart loses flock -n, its transient frame is then overwritten
    # by the deploy's terminal frame — the host NEVER lands a vector/success frame from this POST (#12299's race)
    if [[ -f "$S/vbusy_$ip" ]]; then echo "peer $ip lost the lock race (a deploy held the lock)" >> "$STUB/webhook.log"; continue; fi
    [[ -f "$S/vskip_once_$ip" ]] && { rm -f "$S/vskip_once_$ip"; continue; }
    printf '{"component":"vector","reason":"success","start_ts":%s,"exit_code":0}\n' "$ts" > "$f"; done
  printf '202'; exit 0
fi
if [[ "$method" == GET && "$url" == */hooks/deploy-status ]]; then
  [[ -f "$S/status_rc" ]] && { printf '%s' "$(cat "$S/status_rc")"; exit 0; }
  emit 200 "$(compose)"; exit 0
fi
refuse "$@"
SH
  cat > "$d/bin/track.sh" <<'SH'
#!/usr/bin/env bash
echo "track WEB_HOST_PRIVATE_IPS=${WEB_HOST_PRIVATE_IPS:-} REDEPLOY_TIMEOUT_S=${REDEPLOY_TIMEOUT_S:-} GH_TOKEN=${GH_TOKEN:+set}" >> "$STUB/track.log"
echo "dispatch-web-redeploy: stub verdict"
exit "$(cat "$STUB/state/track_rc" 2>/dev/null || echo 0)"
SH
  chmod +x "$d"/bin/*
}
WORLD0="$TMP/world0"; make_world "$WORLD0"

# mk_tree <dir> [mutated-script-source] [mutated-sibling-source]: a repo-shaped tree of SYMLINKS (scripts/ is ~18 MB; never copied) whose two
# script files are the real ones or mutated COPIES. tests/scripts/test-tf-redact-random-ids.sh is a STUB suite (the real one belongs to
# PR-F): it prints the three labelled [ok] rows and exits 0.
mk_tree() {
  local t="$1" e
  assert_fixture_dir "$t"
  mkdir -p "$t/scripts" "$t/tests/scripts"
  for e in "$REPO_ROOT"/scripts/* "$REPO_ROOT"/scripts/.[!.]*; do [[ -e "$e" ]] || continue; case "${e##*/}" in key-rotate.sh|inngest-key-rotate.sh) ;; *) ln -s "$e" "$t/scripts/${e##*/}" ;; esac; done
  if [[ -n "${2:-}" ]]; then cp "$2" "$t/scripts/key-rotate.sh"; else ln -s "$BODY" "$t/scripts/key-rotate.sh"; fi
  if [[ -n "${3:-}" ]]; then cp "$3" "$t/scripts/inngest-key-rotate.sh"; else ln -s "$SIB" "$t/scripts/inngest-key-rotate.sh"; fi
  ln -s "$REPO_ROOT/.github" "$t/.github"; ln -s "$REPO_ROOT/apps" "$t/apps"
  printf '#!/usr/bin/env bash\nprintf "[ok] tainted-must-be-replaced block redacted\\n[ok] deposed-will-be-destroyed block redacted\\n[ok] drift-has-changed block redacted\\n[ok] another row\\n"\nexit 0\n' > "$t/tests/scripts/test-tf-redact-random-ids.sh"
}
RT_REAL="$TMP/rt-real"; mk_tree "$RT_REAL"
RT_CTL="$TMP/mt-ctl"; mk_tree "$RT_CTL"   # the instrument controls run here: a mt-* path is exempt from the refusals.log census (a seeded refusal is the point)
RT="$RT_REAL"
D=""
fresh() { D="$(mktemp -d "$TMP/s.XXXXXX")"; cp -a "$WORLD0/." "$D"; }

# base environments
G_COMMON=(GH_TOKEN=ghs_fixture)
g_plan() { printf '%s\n' "${G_COMMON[@]}" INPUT_MODE=plan "INPUT_KEY=$1" INPUT_CONFIRM= INPUT_QUIET_WINDOW=false INPUT_WEBHOOK_PATCH_READY=false "${@:2}"; }
g_rotate() { printf '%s\n' "${G_COMMON[@]}" INPUT_MODE=rotate "INPUT_KEY=$1" "INPUT_CONFIRM=ROTATE-$(UPPER "$1")-$TODAY" INPUT_QUIET_WINDOW=true INPUT_WEBHOOK_PATCH_READY=true "${@:2}"; }
a_env() { # mode key -> the apply job's environment
  printf '%s\n' AWS_ACCESS_KEY_ID=AKIAfixture AWS_SECRET_ACCESS_KEY=secretfixture DOPPLER_TOKEN=dp.fixture DOPPLER_TOKEN_TF=dp.tffixture GH_TOKEN=ghs_fixture "EFF_MODE=$1" "EFF_KEY=$2" "EFF_GUARD_EPOCH=$NOW0" "${@:3}"
}

neutralize_confirm() { sed -E '/STOP: do not re-run the failed jobs/ s/confirm=ROTATE-[A-Z_]+-YYYY-MM-DD/confirm=CONFIRM/g'; }
STREAMS="$TMP/all-streams.txt"; : > "$STREAMS"
SCAN_ASSERT=1; : > "$TMP/runs.cnt"; : > "$TMP/scans.cnt"; : > "$TMP/leaks.log"; : > "$TMP/refusals.seen"
LEAK_RE="$S_HEX|$S_B64|signkey-(prod|test)-[A-Za-z0-9_-]{8,}|\[id=[A-Za-z0-9_-]{20,}\]|[0-9a-f]{64}|[A-Za-z0-9_-]{43}|$(printf '%s' "$S_STD" | sed 's/[+/]/./g')|$S_TOKV"
# scan_streams: every stream a run can publish (stdout+stderr, step summary, job outputs, the issue body copies, the annotations
# inside OUT, the argv logs) and the temp tree left after exit. The only long snake_case word, the egress verdict token, is neutralized
# first (it is a fixed vocabulary token, not key material, and is longer than 43 characters).
scan_streams() {
  local txt hits
  echo x >> "$TMP/scans.cnt"
  txt="$ALL"$'\n'"$(cat "$D"/gh.log "$D"/doppler.log "$D"/tf.log "$D"/track.log "$D"/issue_body_*.md "$D"/comment_body_*.md 2>/dev/null)"
  txt="${txt//egress_rotate_unsupported_no_vector_restart_lever/EGRESS}"
  # the re-dispatch command's confirm (ROTATE-<KEY>-YYYY-MM-DD, up to 51 token-class characters) is appended AFTER the scrub on purpose;
  # it is neutralized ONLY on the stop-sentence lines (stderr, summary, issue body), never on any other stream
  txt="$(neutralize_confirm <<<"$txt")"
  hits="$(grep -Ec "$LEAK_RE" <<<"$txt" || true)"
  LAST_HITS="$hits"
  if [[ "$hits" != 0 && "$SCAN_ASSERT" == 1 ]]; then echo "'$LAST_LABEL' $(grep -Eo "$LEAK_RE" <<<"$txt" | head -2 | cut -c1-6 | tr '\n' ' ')" >> "$TMP/leaks.log"; fi
  printf '%s\n' "$txt" >> "$STREAMS"
  # the strict fakes (gh, doppler, terraform) log every unmodelled call to refusals.log; a run on a NON-mutant tree must have none
  if [[ -s "$D/refusals.log" && "$RT" != "$TMP"/mt-* ]]; then echo "'$LAST_LABEL' $(head -c 120 "$D/refusals.log" | tr '\n' ' ')" >> "$TMP/refusals.seen"; fi
}
LAST_LABEL=""
# run_script <subcommand words> [VAR=val ...] (uses $D, $RT): sets OUT (stdout+stderr), RC, ALL (OUT plus job outputs and summary)
run_script() {
  local sub="$1"; shift
  local rt_use="$RT"
  echo x >> "$TMP/runs.cnt"; LAST_LABEL="$sub"
  : > "$D/gh_output"; : > "$D/summary"
  # The apply job refuses the three approval-gated keys (approval_environment_missing, M7) on the real tree. Every apply scenario that is

  # shellcheck disable=SC2086
  OUT="$(env -i PATH="$D/bin:$PATH" HOME="$D" STUB="$D" TMPDIR="$D/rt" RUNNER_TEMP="$D/rt" \
    KR_NOW="cat $D/state/now" KR_SLEEP="$D/bin/adv" KR_TRACK="$D/bin/track.sh" KR_INFRA_DIR="$D/infra" \
    GITHUB_OUTPUT="$D/gh_output" GITHUB_STEP_SUMMARY="$D/summary" GITHUB_RUN_ID=9001 GITHUB_RUN_ATTEMPT=1 GITHUB_REF=refs/heads/main \
    GITHUB_ACTOR="$OWNER_LOGIN" GITHUB_TRIGGERING_ACTOR="$OWNER_LOGIN" GITHUB_REPOSITORY=acme/repo GITHUB_SERVER_URL=https://github.example \
    "$@" bash "$rt_use/scripts/key-rotate.sh" $sub 2>&1)"; RC=$?
  ALL="$OUT"$'\n'"$(cat "$D/gh_output" "$D/summary" 2>/dev/null)"
  scan_streams
}
run_g() { local sub="$1"; shift; mapfile -t _e < <("$@"); run_script "$sub" "${_e[@]}"; }   # run_g guard g_rotate key / run_g guard g_plan key
out_of() { grep "^$1=" "$D/gh_output" | tail -1 | cut -d= -f2-; }
verdict_of() { out_of verdict; }
nlog() { [[ -f "$1" ]] || { echo 0; return; }; grep -c "$2" "$1" || true; }
tfapplied() { nlog "$D/tf.log" '^apply$'; }
refusals() { [[ -s "$D/refusals.log" ]] && wc -l < "$D/refusals.log" | tr -d ' ' || echo 0; }
set_state() { printf '%s' "$2" > "$D/state/$1"; }
touch_state() { : > "$D/state/$1"; }
copy_file() { echo "$D/state/copy_$1_$2_$3"; }
copy_val() { cat "$(copy_file "$1" "$2" "$3")" 2>/dev/null; }
sha_of_copy() { copy_val "$1" "$2" "$3" | SHA256_OF; }

[[ "${#S_B64}" == 43 && "${#S_HEX}" == 64 && "${#S_STD}" == 44 ]] && ok "C-fix sentinels have the shape of the real material (43-char base64url id, 64-hex, 44-char standard base64 with + and /, signkey-test-<hex>, a token-shaped variable value)" || bad "C-fix sentinel lengths"

# ---------------------------------------------------------------------------------------------------------------------------
printf '\n=== C1. precondition (the redaction sanity step) ===\n'
fresh; run_script precondition
eq "C1.1 a green redaction suite with the three labelled rows exports redaction_ok=true and prints no verdict token" "$RC|$(out_of redaction_ok)|$(grep -c 'verdict=' <<<"$OUT")" '0|true|0'
fresh; run_script precondition GITHUB_REF=refs/heads/feature
eq "C1.2 off main it refuses ref_refused before running the suite" "$RC|$(verdict_of)|$(out_of redaction_ok)" '1|ref_refused|false'
RT_PRE="$TMP/rt-pre-red"; mk_tree "$RT_PRE"
printf '#!/usr/bin/env bash\nprintf "[ok] tainted-must-be-replaced x\\n[ok] drift-has-changed y\\n"\nexit 0\n' > "$RT_PRE/tests/scripts/test-tf-redact-random-ids.sh"
fresh; RT="$RT_PRE" run_script precondition
eq "C1.3 a suite that lacks the deposed row label (a ref predating the filter fix) refuses redaction_coverage_unconfirmed" "$RC|$(verdict_of)|$(out_of redaction_ok)" '1|redaction_coverage_unconfirmed|false'
for miss in tainted-must-be-replaced drift-has-changed; do
  { printf '#!/usr/bin/env bash\n'; for l in $REDACTION_LABELS; do [[ "$l" == "$miss" ]] || printf 'printf "[ok] %s x\\n"\n' "$l"; done; printf 'exit 0\n'; } > "$RT_PRE/tests/scripts/test-tf-redact-random-ids.sh"
  fresh; RT="$RT_PRE" run_script precondition
  eq "C1.3b a suite that lacks the $miss row label refuses redaction_coverage_unconfirmed (each of the three labels is required on its own)" "$RC|$(verdict_of)|$(out_of redaction_ok)" '1|redaction_coverage_unconfirmed|false'
done
printf '#!/usr/bin/env bash\nprintf "[ok] tainted-must-be-replaced x\\n[ok] deposed-will-be-destroyed z\\n[ok] drift-has-changed y\\n[FAIL] other\\n"\nexit 1\n' > "$RT_PRE/tests/scripts/test-tf-redact-random-ids.sh"
fresh; RT="$RT_PRE" run_script precondition
eq "C1.4 a failing suite (non-zero exit) refuses even when every label is present" "$RC|$(verdict_of)" '1|redaction_coverage_unconfirmed'
printf '#!/usr/bin/env bash\nenv | cut -d= -f1 | sort | tr "\\n" " " > "$STUB/pre_env.txt"\nprintf "[ok] tainted-must-be-replaced x\\n[ok] deposed-will-be-destroyed z\\n[ok] drift-has-changed y\\n"\nexit 0\n' > "$RT_PRE/tests/scripts/test-tf-redact-random-ids.sh"
fresh; RT="$RT_PRE" run_script precondition GH_TOKEN=ghs_fixture DOPPLER_TOKEN=dp.fixture
eq "C1.5 the suite runs under env -i PATH HOME LC_ALL: no token reaches it" "$(tr ' ' '\n' < "$D/pre_env.txt" | grep -Ev '^(PATH|HOME|LC_ALL|PWD|SHLVL|_|OLDPWD)$' | tr '\n' ' ')" ''

printf '\n=== C2. guard: the refusal ladder ===\n'
DEVK=inngest_manual_trigger_secret_dev
guard_pass() { [[ "$RC" == 0 && "$(verdict_of)" == guard_ok && "$(out_of go)" == true ]]; }
guard_row() { # id desc token key [VAR=val ...] : a ROTATE guard run that must refuse with <token>, nothing written
  local id="$1" desc="$2" tok="$3" key="$4"; shift 4
  mapfile -t _b < <(g_rotate "$key"); run_script guard "${_b[@]}" "$@"
  if [[ "$RC" != 0 && "$(verdict_of)" == "$tok" && "$(out_of go)" == false && "$(nlog "$D/tf.log" .)" == 0 && "$(refusals)" == 0 ]]; then ok "$id $desc -> verdict=$tok, go=false, nothing written"; else bad "$id $desc" "rc=$RC verdict=$(verdict_of) want=$tok refusals=$(refusals)"; fi
}
ctl_guard_row() { fresh; guard_row CTL "ctl" confirm_mismatch "$DEVK"; }   # a compliant run answers guard_ok, not confirm_mismatch
ctl_report "guard_row()" "$(ctl_moves_fail ctl_guard_row)"
# second controls: the verdict clause HOLDS, the LAST clauses fail (a Terraform call on record; a fake refusal on record)
ctl_guard_row_w() { RT="$RT_CTL"; fresh; echo "terraform plan" > "$D/tf.log"; guard_row CTL2 "ctl" confirm_mismatch "$DEVK" INPUT_CONFIRM=; }
ctl_guard_row_r() { RT="$RT_CTL"; fresh; echo "doppler REFUSED: x" > "$D/refusals.log"; guard_row CTL3 "ctl" confirm_mismatch "$DEVK" INPUT_CONFIRM=; }
ctl_report "guard_row() with a write on record" "$(ctl_moves_fail ctl_guard_row_w)"
ctl_report "guard_row() with a fake refusal on record" "$(ctl_moves_fail ctl_guard_row_r)"
fresh; run_g guard g_rotate "$DEVK"
NR_SKIP_ROT='the fleet redeploy is skipped for this key by the committed KK_NO_REDEPLOY_KEYS column (no production container reads soleur/dev)'
NR_SKIP_PLAN='a rotate of this key will skip the fleet redeploy (committed KK_NO_REDEPLOY_KEYS column)'
guard_pass && [[ "$(out_of mode)|$(out_of key)|$(out_of run_apply)|$(out_of run_redeploy)|$(out_of guard_epoch)|$(grep -cF -- "$NR_SKIP_ROT" "$D/summary")" == "rotate|$DEVK|true|false|$NOW0|1" ]] && ok "C2.1 a compliant dev-key rotate passes the guard: go=true, apply enabled, the redeploy SKIPPED (run_redeploy=false, #11927) with the column summary line, guard_epoch from the single clock" || bad "C2.1 rc=$RC" "$(cat "$D/gh_output")"
C21_RUN_REDEPLOY="$(out_of run_redeploy)"
gv_line() { grep '^key-rotate verdict=guard_ok ' <<<"$OUT" | tr '\n' ';'; }   # the guard's verdict line(s), as the log recipe greps them
GL_ROT_DEV="$(gv_line)"
[[ "$(nlog "$D/tf.log" .)" == 0 && "$(nlog "$D/doppler.log" .)" == 0 && "$(refusals)" == 0 ]] && ok "C2.1b the guard calls neither Terraform nor Doppler (it holds no Doppler credential)" || bad "C2.1b guard touched terraform/doppler"
eq "A20d (layer A, #11927) the evaluated matrix with ROT_DEV, whose run_redeploy is the C2.1 guard run's own output ('$C21_RUN_REDEPLOY'): approve and apply run, redeploy and clear are skipped, notify runs; every other row unchanged" "$(matrix_of "$TMP/wf.json" "$C21_RUN_REDEPLOY")" "$(cat "$TMP/matrix.expected")"
fresh; run_g guard g_plan "$DEVK"
eq "C2.2 plan: no confirm, no quiet_window needed; run_redeploy=false; the boolean report is printed" "$(guard_pass && echo pass)|$(out_of run_apply)|$(out_of run_redeploy)|$(grep -c 'key-rotate check ' <<<"$OUT")" 'pass|true|false|3'
eq "C2.2b F10 plan mode for a dev key prints the plan-mode column summary line (a rehearsal shows what the rotate will do) and not the rotate-mode one; run_redeploy=false" "$(grep -cF -- "$NR_SKIP_PLAN" "$D/summary")|$(grep -cF -- "$NR_SKIP_ROT" "$D/summary")|$(out_of run_redeploy)" '1|0|false'
GL_PLAN_DEV="$(gv_line)"
fresh; run_g guard g_rotate inngest_manual_trigger_secret_prd; GL_ROT_PRD="$(gv_line)"
fresh; run_g guard g_plan inngest_manual_trigger_secret_prd; GL_PLAN_PRD="$(gv_line)"
eq "C2.2c F10 the skip is on the guard's verdict line in BOTH modes for a dev key (redeploy=skipped, readable by the log recipe without the summary); a prd key's line in both modes carries no such field" \
  "$GL_ROT_DEV|$GL_PLAN_DEV|$GL_ROT_PRD|$GL_PLAN_PRD" \
  "key-rotate verdict=guard_ok mode=rotate key=$DEVK (the guard wrote nothing) redeploy=skipped;|key-rotate verdict=guard_ok mode=plan key=$DEVK (the guard wrote nothing) redeploy=skipped;|key-rotate verdict=guard_ok mode=rotate key=inngest_manual_trigger_secret_prd (the guard wrote nothing);|key-rotate verdict=guard_ok mode=plan key=inngest_manual_trigger_secret_prd (the guard wrote nothing);"
fresh; guard_row C2.3 "GITHUB_REF is not main (and the inputs are ALSO bad: no other rung may print first)" ref_refused "$DEVK" GITHUB_REF=refs/heads/feature INPUT_MODE=apply
[[ "$OUT" != *inputs_invalid* ]] && ok "C2.3b ref_refused is the only verdict printed" || bad "C2.3b another rung printed before ref_refused"
fresh; guard_row C2.4 "mode outside {plan,rotate}" inputs_invalid "$DEVK" INPUT_MODE=apply
fresh; guard_row C2.4b "an empty mode" inputs_invalid "$DEVK" INPUT_MODE=
fresh; guard_row C2.5 "tunnel_secret is not a rotatable key" inputs_invalid "$DEVK" INPUT_KEY=tunnel_secret
fresh; guard_row C2.6 "a bot actor (x[bot])" actor_refused "$DEVK" 'GITHUB_ACTOR=x[bot]'
fresh; guard_row C2.6b "a bot triggering actor" actor_refused "$DEVK" 'GITHUB_TRIGGERING_ACTOR=y[bot]'
fresh; guard_row C2.6c "an empty actor" actor_refused "$DEVK" GITHUB_ACTOR=
fresh; guard_row C2.6d "a login ending in t is NOT a bot (a glob *[bot] would refuse it as actor_refused); it is simply not the owner" actor_not_owner "$DEVK" GITHUB_ACTOR=Scot GITHUB_TRIGGERING_ACTOR=Scot
fresh; guard_row C2.7 "an actor outside the owner allowlist" actor_not_owner "$DEVK" GITHUB_ACTOR=someone GITHUB_TRIGGERING_ACTOR=someone
fresh; guard_row C2.7b "the triggering actor is not the owner although github.actor is" actor_not_owner "$DEVK" GITHUB_TRIGGERING_ACTOR=someone
fresh; guard_row C2.7c "the allowlist is case-sensitive" actor_not_owner "$DEVK" GITHUB_ACTOR=Deruelle GITHUB_TRIGGERING_ACTOR=Deruelle
for a in 2 10 0 ""; do fresh; guard_row C2.8 "GITHUB_RUN_ATTEMPT='$a' (exactly 1; no default, no glob)" rerun_refused "$DEVK" "GITHUB_RUN_ATTEMPT=$a"; done
fresh; guard_row C2.9 "a confirm with the wrong date" confirm_mismatch "$DEVK" "INPUT_CONFIRM=ROTATE-$(UPPER "$DEVK")-2001-01-01"
fresh; guard_row C2.9b "a confirm with a trailing suffix (exact compare, not a prefix glob)" confirm_mismatch "$DEVK" "INPUT_CONFIRM=ROTATE-$(UPPER "$DEVK")-$TODAY-X"
fresh; guard_row C2.9c "a lower-case confirm (case-sensitive)" confirm_mismatch "$DEVK" "INPUT_CONFIRM=rotate-$DEVK-$TODAY"
fresh; guard_row C2.9d "a confirm with a trailing space" confirm_mismatch "$DEVK" "INPUT_CONFIRM=ROTATE-$(UPPER "$DEVK")-$TODAY "
fresh; guard_row C2.9e "a confirm with a trailing newline" confirm_mismatch "$DEVK" "INPUT_CONFIRM=ROTATE-$(UPPER "$DEVK")-$TODAY"$'\n'
fresh; guard_row C2.9f "an empty confirm on rotate" confirm_mismatch "$DEVK" INPUT_CONFIRM=
fresh; guard_row C2.9g "a confirm typed for another key on the right date" confirm_mismatch "$DEVK" "INPUT_CONFIRM=ROTATE-$(UPPER inngest_signing_key_dev)-$TODAY"
fresh; guard_row C2.9h "a confirm without the key (the old form)" confirm_mismatch "$DEVK" "INPUT_CONFIRM=ROTATE-$TODAY"
fresh; guard_row C2.10 "quiet_window=false" quiet_window_missing "$DEVK" INPUT_QUIET_WINDOW=false
fresh; guard_row C2.11 "GH_TOKEN missing (the run-list reads need it)" credential_absent "$DEVK" GH_TOKEN=
fresh; run_g guard g_rotate egress_audit_ingest_token; guard_pass && ok "C2.12 egress_audit_ingest_token is rotatable now (the no-SSH vector restart lever landed, #11920)" || bad "C2.12 egress refused: $(verdict_of)"
fresh; run_g guard g_rotate egress_audit_ingest_token; guard_pass && [[ "$(out_of run_redeploy)|$(grep -c 'KK_NO_REDEPLOY_KEYS' "$D/summary")" == "true|0" ]] && ok "C2.12b a protected key-rotate-approval environment passes the live verify; egress redeploys (run_redeploy=true, no column line)" || bad "C2.12b refused: $(verdict_of) run_redeploy=$(out_of run_redeploy)"
fresh; set_state env_protection.json '{"protection_rules":[{"type":"branch_policy"}]}'; guard_row C2.12c "a branch-policy-only environment (no required_reviewers) is unprotected" approval_environment_unprotected egress_audit_ingest_token
fresh; set_state env_protection.json '{"protection_rules":[{"type":"required_reviewers"}]}'; guard_row C2.12d "a reviewers-only environment (no branch policy) is unprotected" approval_environment_unprotected egress_audit_ingest_token
fresh; set_state env_api_rc 1; guard_row C2.12e "the environment API read fails (fail closed)" approval_environment_unprotected egress_audit_ingest_token
fresh; set_state env_protection.json '{"protection_rules":[{"type":"required_reviewers","reviewers":[]},{"type":"branch_policy"}]}'; guard_row C2.12f "a required_reviewers rule with an EMPTY reviewer list (type-presence is not protection)" approval_environment_unprotected egress_audit_ingest_token
fresh; set_state env_policies.json '{"count":2,"branch_policies":[{"id":1,"name":"main","type":"branch"},{"id":2,"name":"release/*","type":"branch"}]}'; guard_row C2.12g "a deployment branch policy that admits a non-main ref" approval_environment_unprotected egress_audit_ingest_token
fresh; set_state env_policies.json '{"count":1,"branch_policies":[{"id":1,"name":"v1.0","type":"tag"}]}'; guard_row C2.12h "a deployment branch policy that admits a TAG instead of main" approval_environment_unprotected egress_audit_ingest_token
fresh; set_state env_pol_api_rc 1; guard_row C2.12i "the deployment-branch-policies read fails (fail closed)" approval_environment_unprotected egress_audit_ingest_token
fresh; set_state env_policies.json '{"count":0,"branch_policies":[]}'; guard_row C2.12j "an EMPTY branch policy list (main is not even allowed)" approval_environment_unprotected egress_audit_ingest_token
for k in inngest_manual_trigger_secret_prd kb_drift_ingest_signing_key github_webhook_secret customer_github_webhook_secret; do
  fresh; set_state env_protection.json '{"protection_rules":[]}'; guard_row C2.13 "$k on an unprotected key-rotate-approval environment (#11923)" approval_environment_unprotected "$k"
  fresh; run_g guard g_rotate "$k"; guard_pass && [[ "$(out_of run_redeploy)|$(grep -c 'KK_NO_REDEPLOY_KEYS' "$D/summary")" == "true|0" ]] && ok "C2.13b $k passes with the protected environment and redeploys (run_redeploy=true, no column line)" || bad "C2.13b $k refused: $(verdict_of) run_redeploy=$(out_of run_redeploy)"
done
for k in $NO_REDEPLOY_LIT; do fresh; run_g guard g_rotate "$k"; guard_pass && [[ "$(out_of run_redeploy)|$(grep -cF -- "$NR_SKIP_ROT" "$D/summary")" == "false|1" ]] && ok "C2.14 the dev key $k passes the live environment verify and skips the redeploy (run_redeploy=false, the column line)" || bad "C2.14 $k refused: $(verdict_of) run_redeploy=$(out_of run_redeploy)"; done
eq "C2.14b the keys that redeploy (KEYS minus NO_REDEPLOY_LIT, both suite literals) are exactly the 5 the C2.12b and C2.13b rows assert run_redeploy=true on" "$(wc -w <<<"$REDEPLOY_LIT" | tr -d ' ')|$(tr ' ' '\n' <<<"$REDEPLOY_LIT" | sort | tr '\n' ' ')" "5|$(printf '%s\n' egress_audit_ingest_token inngest_manual_trigger_secret_prd kb_drift_ingest_signing_key github_webhook_secret customer_github_webhook_secret | sort | tr '\n' ' ')"
# the later rungs of the three gated keys are reached through a LIFTED tree (the one-line flag the #11923 PR flips)
LIFT_BODY="$TMP/lift-key-rotate.sh"
mutate_file() { # out-file src anchor replacement [func-name]: a landing-checked exact-once edit; prints nothing on success, a reason on failure
  A="$3" R="$4" F="${5:-}" python3 - "$1" "$2" <<'PY'
import os, re, subprocess, sys
out, src = sys.argv[1], sys.argv[2]
a, r, f = os.environ["A"], os.environ["R"], os.environ["F"]
t = open(src).read()
if t.count(a) != 1: print("anchor count %d" % t.count(a)); sys.exit(1)
if f:
    lines = t.split("\n"); idx = t.index(a); ln = t[:idx].count("\n")
    m = [i for i, l in enumerate(lines) if re.match(r"^%s\(\) \{" % re.escape(f), l)]
    if not m: print("function %s not found" % f); sys.exit(1)
    start = m[0]; end = next((i for i in range(start, len(lines)) if lines[i] == "}" or (i == start and lines[i].rstrip().endswith("}") and not lines[i].rstrip().endswith("{"))), None)
    if end is None or not (start <= ln <= end): print("anchor outside %s" % f); sys.exit(1)
open(out, "w").write(t.replace(a, r))
if subprocess.run(["bash", "-n", out]).returncode != 0: print("bash -n failed"); sys.exit(1)
PY
}
MUT_FAIL=""
mut_ok() { local why; why="$(mutate_file "$@")" || { MUT_FAIL="$MUT_FAIL [$1: $why]"; bad "mutation did not land: $(basename "$1")" "$why"; return 1; }; }
cp "$BODY" "$LIFT_BODY"
RT_LIFT="$TMP/rt-lift"; mk_tree "$RT_LIFT" "$LIFT_BODY"
sed 's/^KK_APPROVAL_ENV_BOUND=true$/KK_APPROVAL_ENV_BOUND=false/' "$BODY" > "$TMP/unbound-key-rotate.sh"
RT_UNBOUND="$TMP/rt-unbound"; mk_tree "$RT_UNBOUND" "$TMP/unbound-key-rotate.sh"
eq "B35b control: a copy with the flag flipped back to false violates the B35 pin" "$(env -i PATH="$PATH" bash -c 'source "$1"; printf "%s" "$KK_APPROVAL_ENV_BOUND"' _ "$RT_UNBOUND/scripts/key-rotate.sh")|$(wq '.jobs.apply.environment')" 'false|infra-privileged'
fresh; run_g guard g_rotate github_webhook_secret; RT="$RT_LIFT" run_g guard g_rotate github_webhook_secret
guard_pass && ok "C2.15 the lifted tree passes the approval rung (the flag is the only difference) for the webhook secret" || bad "C2.15 lifted tree: $(verdict_of)"
fresh; RT="$RT_LIFT" guard_row C2.16 "github_webhook_secret without webhook_patch_ready" webhook_patch_not_ready github_webhook_secret INPUT_WEBHOOK_PATCH_READY=false
fresh; RT="$RT_LIFT" guard_row C2.16c "customer_github_webhook_secret without webhook_patch_ready" webhook_patch_not_ready customer_github_webhook_secret INPUT_WEBHOOK_PATCH_READY=false
fresh; printf '%s' '[{"title":"key-rotate github_webhook_secret owner_step_pending (run 8123)"}]' > "$D/state/issues_owner.json"; RT="$RT_LIFT" guard_row C2.17 "an open owner_step_pending issue for the webhook secret" owner_step_open github_webhook_secret
fresh; printf '%s' '[{"title":"key-rotate customer_github_webhook_secret owner_step_pending (run 8123)"}]' > "$D/state/issues_owner.json"; RT="$RT_LIFT" guard_row C2.17c "an open owner_step_pending issue for the customer webhook secret" owner_step_open customer_github_webhook_secret
fresh; printf '%s' '[{"title":"key-rotate github_webhook_secret owner_step_pending (run 8123)"}]' > "$D/state/issues_owner.json"; RT="$RT_LIFT" run_g guard g_rotate customer_github_webhook_secret
guard_pass && ok "C2.18c the ops owner_step_pending title does NOT block the customer webhook rotate" || bad "C2.18c refused: $(verdict_of)"
fresh; printf '%s' '[{"title":"key-rotate customer_github_webhook_secret owner_step_pending (run 8123)"}]' > "$D/state/issues_owner.json"; RT="$RT_LIFT" run_g guard g_rotate github_webhook_secret
guard_pass && ok "C2.18d the customer owner_step_pending title does NOT block the ops webhook rotate" || bad "C2.18d refused: $(verdict_of)"
fresh; printf '%s' '[{"number":5,"title":"key-rotate github_webhook_secret rotated_redeploy_failed (run 8123)"}]' > "$D/state/issues.json"; RT="$RT_LIFT" run_g guard g_rotate github_webhook_secret
guard_pass && ok "C2.18 a rotated_redeploy_failed issue does NOT trigger owner_step_open (only the owner_step_pending label and title do)" || bad "C2.18 refused: $(verdict_of)"
fresh; printf '%s' '[{"title":"key-rotate kb_drift_ingest_signing_key owner_step_pending (run 8123)"}]' > "$D/state/issues_owner.json"; RT="$RT_LIFT" run_g guard g_rotate github_webhook_secret
guard_pass && ok "C2.18b an owner_step_pending title for ANOTHER key does not block the webhook rotate" || bad "C2.18b refused: $(verdict_of)"
fresh; printf '%s' '[{"name":"action-required"}]' > "$D/state/labels.json"; RT="$RT_LIFT" guard_row C2.19 "the owner_step_pending label does not exist (fail closed)" owner_step_open github_webhook_secret
fresh; set_state issue_list_rc 1; RT="$RT_LIFT" guard_row C2.19b "the owner_step_pending listing fails (fail closed)" owner_step_open github_webhook_secret
fresh; jq -cn '[range(0;1000) | {title:("x" + (.|tostring))}]' > "$D/state/issues_owner.json"; RT="$RT_LIFT" guard_row C2.19c "a truncated listing (1000 entries) refuses" owner_step_open github_webhook_secret
# kb_drift windows: the budget is 40 min apply + 10 min re-checks + 85 min redeploy = 8100 s (literal), window [03:00:00, 03:30:00] inclusive
KB=kb_drift_ingest_signing_key
kb_at() { # time expected
  fresh; set_state now "$(at "$1")"; RT="$RT_LIFT" run_g guard g_rotate "$KB"
  if [[ "$2" == ok ]]; then guard_pass && ok "C2.20 kb_drift at $1 UTC is accepted" || bad "C2.20 kb_drift at $1 UTC refused: $(verdict_of)"
  else [[ "$RC" != 0 && "$(verdict_of)" == "$2" ]] && ok "C2.20 kb_drift at $1 UTC is refused ($2)" || bad "C2.20 kb_drift at $1 UTC: $(verdict_of) want $2"; fi
}
kb_at 00:44:59 ok; kb_at 00:45:00 kb_drift_cron_window; kb_at 01:00:00 kb_drift_cron_window; kb_at 02:50:00 kb_drift_cron_window
kb_at 03:00:00 kb_drift_cron_window; kb_at 03:30:00 kb_drift_cron_window; kb_at 03:30:01 ok; kb_at 23:50:00 ok
fresh; set_state now "$(at 02:50:00)"; RT="$RT_LIFT" run_g guard g_rotate inngest_signing_key_dev
guard_pass && ok "C2.21 a dev key at 02:50 UTC is not subject to the kb_drift window" || bad "C2.21 dev key refused: $(verdict_of)"
fresh; set_state now "$(at 04:00:00)"; printf '%s' '[{"databaseId":5}]' > "$D/state/runs_kb-drift-walker.yml_in_progress.json"; RT="$RT_LIFT" guard_row C2.22 "a kb-drift-walker run is in progress" kb_drift_walker_in_flight "$KB"
fresh; set_state now "$(at 04:00:00)"; set_state runlist_rc_kb-drift-walker.yml 1; RT="$RT_LIFT" guard_row C2.22b "the walker query fails (fail closed)" run_list_unreadable "$KB"
fresh; set_state now "$(at 02:50:00)"; mapfile -t _b < <(g_plan "$KB"); RT="$RT_LIFT" run_script guard "${_b[@]}"
eq "C2.23 plan at 02:50 for kb_drift reports the window as a boolean and refuses nothing" "$(guard_pass && echo pass)|$(grep -c 'kb_drift_window_clear=false' <<<"$OUT")" 'pass|1'
# in-flight workflows
for w in apply-web-platform-infra.yml apply-deploy-pipeline-fix.yml web-platform-release.yml inngest-key-rotate.yml inngest-link-flip.yml cutover-inngest.yml deploy-inngest-image.yml; do
  fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_${w}_in_progress.json"; guard_row C2.24 "$w has a run in progress" run_in_flight "$DEVK"
done
fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_web-platform-release.yml_pending.json"; guard_row C2.24b "a pending run (the sourced helper does not poll pending)" run_in_flight "$DEVK"
fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_cutover-inngest.yml_requested.json"; guard_row C2.24c "a requested run" run_in_flight "$DEVK"
fresh; set_state runlist_rc 1; guard_row C2.25 "the run list fails (a harness that reads an error as none-in-flight is vacuous)" run_list_unreadable "$DEVK"
fresh; printf '%s' '[{"databaseId":8000}]' > "$D/state/runs_key-rotate.yml_queued.json"; guard_row C2.26 "an EARLIER key-rotate.yml run (lower run id) is still queued" run_in_flight "$DEVK"
eq "C2.26d N9 the earlier-run detail says the run may be a plan or a rotate dispatch (it counts both)" "$(grep -c 'an earlier key-rotate.yml run (a plan or a rotate dispatch) is still queued' <<<"$OUT")" '1'
fresh; printf '%s' '[{"databaseId":9500},{"databaseId":9001}]' > "$D/state/runs_key-rotate.yml_in_progress.json"; run_g guard g_rotate "$DEVK"
guard_pass && ok "C2.26b a LATER key-rotate.yml run (higher id) and this run itself do not refuse" || bad "C2.26b refused: $(verdict_of)"
for st in in_progress waiting pending requested; do
  fresh; printf '%s' '[{"databaseId":8000}]' > "$D/state/runs_key-rotate.yml_${st}.json"; guard_row C2.26c "an EARLIER key-rotate.yml run is ${st} (every status the rung polls is fed)" run_in_flight "$DEVK"
done
for st in queued waiting pending requested; do
  fresh; set_state now "$(at 04:00:00)"; printf '%s' '[{"databaseId":5}]' > "$D/state/runs_kb-drift-walker.yml_${st}.json"; RT="$RT_LIFT" guard_row C2.22c "a kb-drift-walker run is ${st}" kb_drift_walker_in_flight "$KB"
done
# plan mode for all eight keys
for k in $KEYS; do fresh; run_g guard g_plan "$k"; guard_pass && ok "C2.27 plan guard for $k passes with the boolean report" || bad "C2.27 plan guard $k: $(verdict_of)"; done

printf '\n=== C3. apply: plan mode for all eight keys, rotate for the eight rotatable keys ===\n'
copies_of() { grep "^$1|" <<<"$COPIES_LIT"; }
snap_hashes() { local k="$1" p c n; while IFS='|' read -r _ p c n; do sha_of_copy "$p" "$c" "$n"; done < <(copies_of "$k") | tr '\n' ' '; }
for k in $KEYS; do
  fresh; before="$(snap_hashes "$k")"; run_g apply a_env plan "$k"
  eq "C3.1 plan for $k: plan_ok, nothing applied, no copy changed, the temp dir is gone" "$RC|$(verdict_of)|$(tfapplied)|$([[ "$(snap_hashes "$k")" == "$before" ]] && echo same)|$(find "$D/rt" -mindepth 1 | wc -l | tr -d ' ')|$(refusals)" '0|plan_ok|0|same|0|0'
done
for k in $ROTATABLE; do
  fresh; before="$(snap_hashes "$k")"; run_g apply a_env rotate "$k"
  after="$(snap_hashes "$k")"; changed=yes; for h in $before; do grep -qw -- "$h" <<<"$after" && changed=no; done
  # #11927: a soleur/dev key ends green at apply (exactly one verdict= line); every other key exports no verdict (the redeploy leg owns it)
  want_v=""; want_n=0; grep -qw -- "$k" <<<"$NO_REDEPLOY_LIT" && { want_v=rotate_ok_no_redeploy; want_n=1; }
  eq "C3.2 rotate for $k: applied once, write_started=true, every copy changed, verdict '${want_v}' on exactly ${want_n} verdict= line(s), temp dir gone, no refusal" "$RC|$(tfapplied)|$(out_of write_started)|$changed|$(verdict_of)|$(grep -c '^verdict=' "$D/gh_output")|$(find "$D/rt" -mindepth 1 | wc -l | tr -d ' ')|$(refusals)" "0|1|true|yes|${want_v}|${want_n}|0|0"
done
fresh; run_g apply a_env rotate "$KB"
eq "C3.3 kb_drift: both copies end equal (one apply)" "$(copy_val soleur prd_kb_drift_walker KB_DRIFT_INGEST_SIGNING_KEY | SHA256_OF)" "$(copy_val soleur prd KB_DRIFT_INGEST_SIGNING_KEY | SHA256_OF)"
fresh; run_g apply a_env rotate inngest_signing_key_dev
eq "C3.3b an inngest_* key replaces BOTH the random_id and the secret (the observed -replace list), a non-ignore key replaces the random_id only" "$(grep '^plan ' "$D/tf.log" | grep -oE 'R (random_id|doppler_secret)\.[a-z_]+' | wc -l | tr -d ' ')" '2'
for k in github_webhook_secret customer_github_webhook_secret; do
  fresh; run_g apply a_env rotate "$k"
  eq "C3.3c $k: the plan replaces the random_id only (the secret updates in place, no absent window)" "$(grep '^plan ' "$D/tf.log" | grep -oE 'R (random_id|doppler_secret)\.[a-z_]+' | wc -l | tr -d ' ')" '1'
done
fresh; run_g apply a_env rotate egress_audit_ingest_token
eq "C3.4 egress_audit_ingest_token applies: the plan replaces the random_id AND the PREVIOUS row (2 -replace)" "$(grep '^plan ' "$D/tf.log" | grep -oE 'R (random_id|doppler_secret)\.[a-z_]+' | wc -l | tr -d ' ')|$RC|$(tfapplied)" '2|0|1'
eq "C3.4aa apply-A staged the old CURRENT into PREVIOUS (the CURRENT+PREVIOUS grace window)" "$(cat "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS")" "$(cat "$D/state/old_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN")"
for k in inngest_manual_trigger_secret_prd $KB github_webhook_secret customer_github_webhook_secret egress_audit_ingest_token; do
  fresh; set_state env_protection.json '{"protection_rules":[]}'; run_g apply a_env rotate "$k"
  eq "C3.4b $k: approval_environment_unprotected is repeated at apply on the REAL tree (defense in depth), no Terraform call, no write_started" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)|$(out_of write_started)|$(refusals)" '1|approval_environment_unprotected|0||0'
done
fresh; run_g apply a_env rotate tunnel_secret
eq "C3.4c kk_valid_inputs at apply: a key outside the eight (an API dispatch bypasses the choice list) refuses inputs_invalid before any Terraform call" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)" '1|inputs_invalid|0'
fresh; run_g apply a_env apply "$DEVK"
eq "C3.4d kk_valid_inputs at apply: a mode outside {plan, rotate} refuses inputs_invalid before any Terraform call" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)" '1|inputs_invalid|0'
# pre-write refusals at the first act of apply
fresh; run_g apply a_env rotate "$DEVK" GITHUB_RUN_ATTEMPT=2
eq "C3.5 attempt 2 at apply refuses rerun_refused before any Terraform call and before write_started" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)|$(out_of write_started)" '1|rerun_refused|0|'
fresh; run_g apply a_env rotate "$DEVK" EFF_GUARD_EPOCH=$((NOW0 - 3601))
eq "C3.6 a guard older than 60 minutes: authorization_stale, no Terraform call" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)" '1|authorization_stale|0'
fresh; run_g apply a_env rotate "$DEVK" EFF_GUARD_EPOCH=$((NOW0 - 3600))
eq "C3.6b exactly 60 minutes is accepted (the bound is strict)" "$RC|$(verdict_of)|$(tfapplied)" '0|rotate_ok_no_redeploy|1'
fresh; set_state now "$(( $(at 23:50:00) + 900 ))"; run_g apply a_env rotate "$DEVK" EFF_GUARD_EPOCH="$(at 23:50:00)"
eq "C3.7 the UTC date rolled between the guard and apply (gap 15 min): authorization_stale" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)" '1|authorization_stale|0'
fresh; run_g apply a_env rotate "$DEVK" EFF_GUARD_EPOCH=
eq "C3.7b a missing guard_epoch fails closed" "$(verdict_of)" 'authorization_stale'
fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_apply-web-platform-infra.yml_queued.json"; run_g apply a_env rotate "$DEVK"
eq "C3.8 a related run in flight at the first act of apply refuses run_in_flight before any Terraform call" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)" '1|run_in_flight|0'
fresh; set_state late_after_web-platform-release.yml_in_progress 1; run_g apply a_env rotate "$DEVK"
eq "C3.8b a release run that appears only on the SECOND read (the pre-apply re-check) leaves the stub apply uncalled and write_started unset" "$RC|$(verdict_of)|$(tfapplied)|$(out_of write_started)" '1|run_in_flight|0|'
fresh; printf '%s' '[{"databaseId":8000}]' > "$D/state/runs_key-rotate.yml_queued.json"; run_g apply a_env rotate "$DEVK"
eq "C3.8c an earlier key-rotate.yml run at apply refuses run_in_flight, no Terraform call" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)" '1|run_in_flight|0'
for w in web-platform-release.yml apply-deploy-pipeline-fix.yml; do
  fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_${w}_in_progress.json"; run_g apply a_env rotate "$DEVK"
  eq "C3.8d N3 a web-1-swap member ($w) in progress still blocks APPLY mode: only the redeploy poll skips members" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)" '1|run_in_flight|0'
done
fresh; set_state now "$(at 02:50:00)"; run_g apply a_env rotate "$KB" EFF_GUARD_EPOCH="$(at 02:50:00)"
eq "C3.9 kb_drift: the window is re-checked at the first act of apply (no Terraform call)" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)" '1|kb_drift_cron_window|0'
fresh; set_state now "$(at 04:00:00)"; printf '%s' '[{"databaseId":5}]' > "$D/state/runs_kb-drift-walker.yml_queued.json"; run_g apply a_env rotate "$KB" EFF_GUARD_EPOCH="$(at 04:00:00)"
eq "C3.9b kb_drift: a walker in flight at apply start refuses (no Terraform call)" "$RC|$(verdict_of)|$(nlog "$D/tf.log" .)" '1|kb_drift_walker_in_flight|0'
fresh; set_state now "$(at 00:30:00)"; set_state plan_adv 3600; run_g apply a_env rotate "$KB" EFF_GUARD_EPOCH="$(at 00:30:00)"
eq "C3.9c kb_drift: accepted at 00:30, but the plan took an hour: the window is re-checked immediately before the apply and refuses (nothing applied)" "$RC|$(verdict_of)|$(tfapplied)" '1|kb_drift_cron_window|0'
fresh; set_state now "$(at 04:00:00)"; set_state late_after_kb-drift-walker.yml_in_progress 1; run_g apply a_env rotate "$KB" EFF_GUARD_EPOCH="$(at 04:00:00)"
eq "C3.9d kb_drift: a walker run that appears only before the apply refuses (nothing applied)" "$RC|$(verdict_of)|$(tfapplied)" '1|kb_drift_walker_in_flight|0'
fresh; set_state now "$(at 12:00:00)"; set_state plan_adv 3601; run_g apply a_env rotate "$DEVK"
eq "C3.10 the guard's go goes stale DURING the plan: authorization_stale at the pre-apply re-check, nothing applied" "$RC|$(verdict_of)|$(tfapplied)" '1|authorization_stale|0'
fresh; run_g apply a_env rotate "$DEVK" AWS_ACCESS_KEY_ID=
eq "C3.11 a missing Terraform backend credential refuses credential_absent (pre-write)" "$RC|$(verdict_of)|$(out_of write_started)" '1|credential_absent|'
fresh; run_g apply a_env rotate "$DEVK"
OBS="$(cat "$D/apply_obs.log")"
[[ "$OBS" =~ proj=1\ ghcalls=([0-9]+) && "${BASH_REMATCH[1]}" -ge 40 ]] && ok "C3.12 observed INSIDE the window: when the apply ran, the gate's projection existed and the re-check reads (>= 40 gh calls) had already happened" || bad "C3.12 apply observation" "$OBS"
# R3: the pre-write time budget (the step is 2400 s; the apply bound 900 s plus a 240 s margin must still fit)
fresh; set_state plan_adv $((APPLY_STEP_S - APPLY_BOUND_S - APPLY_MARGIN_S)); run_g apply a_env rotate "$DEVK"
eq "C3.13 R3: exactly 1260 s into the step (elapsed + 900 + 240 = 2400) the write is still allowed" "$RC|$(tfapplied)|$(out_of write_started)" '0|1|true'
fresh; set_state plan_adv $((APPLY_STEP_S - APPLY_BOUND_S - APPLY_MARGIN_S + 1)); run_g apply a_env rotate "$DEVK"
eq "C3.13b R3: 1261 s into the step the write is refused with the EXISTING token authorization_stale, nothing applied, write_started unset" "$RC|$(verdict_of)|$(tfapplied)|$(out_of write_started)|$(grep -c 'pre-write time left is below the apply budget; nothing was written' <<<"$OUT")" '1|authorization_stale|0||1'
fresh; run_g apply a_env plan "$DEVK"
eq "C3.14 R3: init runs under timeout 300, plan under 900, show under 120 (new cap), and each Doppler read (listing and get) under timeout 60" "$(grep -c -- '--kill-after=30 300 bash .*doppler-read.sh tf init' "$D/timeout.log")|$(grep -c -- '--kill-after=30 900 bash .*doppler-read.sh tf plan' "$D/timeout.log")|$(grep -c -- '--kill-after=30 120 bash .*doppler-read.sh tf show' "$D/timeout.log")|$(grep -c '^timeout 60 dop''pler secrets --only-names ' "$D/timeout.log")|$(grep -c '^timeout 60 bash .*doppler-read.sh hash ' "$D/timeout.log")" '1|1|1|1|1'

# R2: the plan_ok line carries rotate_would_refuse=<token already in the set | none>, evaluated report-only; plan_ok keeps exit 0
st_rel_inflight() { printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_web-platform-release.yml_in_progress.json"; }
st_now_0250() { set_state now "$(at 02:50:00)"; }
st_walker_0400() { set_state now "$(at 04:00:00)"; printf '%s' '[{"databaseId":5}]' > "$D/state/runs_kb-drift-walker.yml_in_progress.json"; }
st_runlist_down() { set_state runlist_rc 1; }
plan_would() { # id desc want key setup [VAR=val ...]
  local id="$1" desc="$2" want="$3" k="$4" setup="$5"; shift 5
  fresh; "$setup"; run_g apply a_env plan "$k" "$@"
  eq "$id R2 $desc" "$RC|$(verdict_of)|$(grep -o 'rotate_would_refuse=[a-z_]*' <<<"$OUT" | head -1)|$(grep -c 'verdict=plan_ok .*rotate_would_refuse=[a-z_]*$' <<<"$OUT")" "0|plan_ok|rotate_would_refuse=$want|1"
}
plan_would C3.15 "a dev key with nothing in the way reports none" none "$DEVK" :
plan_would C3.15b "egress_audit_ingest_token reports none on a protected environment (rotatable now)" none egress_audit_ingest_token :
fresh; set_state env_protection.json '{"protection_rules":[]}'; mapfile -t _e < <(a_env plan egress_audit_ingest_token); run_script apply "${_e[@]}"; eq "C3.15bb egress reports approval_environment_unprotected on an unprotected environment" "$(grep -o 'rotate_would_refuse=[a-z_]*' <<<"$OUT" | head -1)" rotate_would_refuse=approval_environment_unprotected
fresh; set_state env_protection.json '{"protection_rules":[]}'; mapfile -t _e < <(a_env plan inngest_manual_trigger_secret_prd); run_script apply "${_e[@]}"; eq "C3.15c a prd key reports approval_environment_unprotected on an unprotected environment" "$(grep -o 'rotate_would_refuse=[a-z_]*' <<<"$OUT" | head -1)" rotate_would_refuse=approval_environment_unprotected
plan_would C3.15d "kb_drift at 02:50 UTC reports kb_drift_cron_window" kb_drift_cron_window "$KB" st_now_0250 EFF_GUARD_EPOCH="$(at 02:50:00)"
plan_would C3.15e "a related run in flight reports run_in_flight" run_in_flight "$DEVK" st_rel_inflight
plan_would C3.15f "N9 a guard epoch older than 60 minutes is NOT evaluated by plan (it would measure the plan run's own guard age): reports none" none "$DEVK" : EFF_GUARD_EPOCH=$((NOW0 - 3601))
plan_would C3.15g "a kb-drift walker in flight reports kb_drift_walker_in_flight" kb_drift_walker_in_flight "$KB" st_walker_0400 EFF_GUARD_EPOCH="$(at 04:00:00)"
plan_would C3.15h "an unreadable run list reports run_list_unreadable (never none)" run_list_unreadable "$DEVK" st_runlist_down

printf '\n=== C4. the gate and the H1 paths ===\n'
gate_row() { # id desc token key setup-fn : a ROTATE apply that must refuse with <token> and apply nothing
  local id="$1" desc="$2" tok="$3" key="$4"; shift 4
  fresh; "$@"; run_g apply a_env rotate "$key"
  if [[ "$RC" != 0 && "$(verdict_of)" == "$tok" && "$(tfapplied)" == 0 && -z "$(out_of write_started)" && "$(refusals)" == 0 ]]; then ok "$id $desc -> $tok, nothing applied"; else bad "$id $desc" "rc=$RC verdict=$(verdict_of) want=$tok applied=$(tfapplied)"; fi
}
ctl_gate_row() { gate_row CTL "ctl" plan_gate_refused "$DEVK" st_none; }   # a compliant plan is applied, not refused
ctl_report "gate_row()" "$(ctl_moves_fail ctl_gate_row)"
st_extra() { printf '%s' '[{"address":"hcloud_server.web","mode":"managed","type":"hcloud_server","name":"web","change":{"actions":["update"],"before":{},"after":{},"after_unknown":{}}}]' > "$D/state/plan_extra"; }   # (redefined identically below; the controls need it before the C4 rows)
st_extra_applied() { st_extra; echo apply >> "$D/tf.log"; }
st_extra_refused() { st_extra; echo "gh REFUSED: x" > "$D/refusals.log"; }
ctl_gate_row_a() { RT="$RT_CTL"; gate_row CTL2 "ctl" plan_gate_refused "$DEVK" st_extra_applied; }   # right verdict, but an apply is on record
ctl_gate_row_r() { RT="$RT_CTL"; gate_row CTL3 "ctl" plan_gate_refused "$DEVK" st_extra_refused; }
ctl_report "gate_row() with an apply on record" "$(ctl_moves_fail ctl_gate_row_a)"
ctl_report "gate_row() with a fake refusal on record" "$(ctl_moves_fail ctl_gate_row_r)"
A2="doppler_secret.kb_drift_ingest_signing_key_app_runtime"; A1="doppler_secret.kb_drift_ingest_signing_key"; R1="random_id.kb_drift_ingest_signing_key"
st_drop() { touch_state "drop_$A2"; }
gate_row C4.1 "a plan that touches only ONE kb_drift copy (the second is missing)" plan_gate_refused "$KB" st_drop
st_wrong() { printf '%s' '["update"]' > "$D/state/actions_$R1"; }
gate_row C4.2 "a wrong action array on a row (update where delete,create is expected)" plan_gate_refused "$KB" st_wrong
st_extra() { printf '%s' '[{"address":"hcloud_server.web","mode":"managed","type":"hcloud_server","name":"web","change":{"actions":["update"],"before":{},"after":{},"after_unknown":{}}}]' > "$D/state/plan_extra"; }
gate_row C4.3 "an extra address outside the table (hcloud_server)" plan_gate_refused "$KB" st_extra
st_empty() { printf '%s' '{"format_version":"1.2","resource_changes":[]}' > "$D/state/show_raw"; }
gate_row C4.4 "an empty plan (all() over [] is true; the count makes it fail)" plan_gate_refused "$KB" st_empty
st_dup() { touch_state "dup_$R1"; }
gate_row C4.5 "a duplicated row (the change count is 4, the table wants 3)" plan_gate_refused "$KB" st_dup
st_set() { touch_state "dup_$R1"; touch_state "drop_$A1"; }
gate_row C4.6 "the right number of changes but the address SET differs (one row dropped, another duplicated)" plan_gate_refused "$KB" st_set
st_taint() { touch_state "tainted_doppler_secret.$DEVK"; }
gate_row C4.7 "a replace whose reason is not the requested one (replace_because_tainted)" replace_not_requested "$DEVK" st_taint
st_nounk() { touch_state "nounknown_doppler_secret.$DEVK"; }
gate_row C4.8 "a secret row whose value would NOT change (after_unknown.value is not true)" plan_gate_refused "$DEVK" st_nounk
st_abs_a() { touch_state "state_absent_random_id.$DEVK"; }
gate_row C4.9 "a bare create on the random_id row while the paired Doppler copy is PRESENT (a new key nobody asked for)" plan_gate_refused "$DEVK" st_abs_a
st_bare_b() { printf '%s' '["create"]' > "$D/state/actions_doppler_secret.$DEVK"; }
gate_row C4.10 "a bare create on a secret row whose own copy is PRESENT" plan_gate_refused "$DEVK" st_bare_b
st_nonnull() { rm -f "$D/state/copy_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET"; touch_state "state_absent_random_id.$DEVK"; touch_state "nonnullbefore_doppler_secret.$DEVK"; }
gate_row C4.11 "the copy is absent and the plan creates it, but its before is NOT null (the plan disagrees with the pre-state)" plan_gate_refused "$DEVK" st_nonnull
st_noplan() { set_state plan_rc 1; }
gate_row C4.12 "the Terraform plan step fails" terraform_failed "$DEVK" st_noplan
st_badjson() { printf 'this is not json' > "$D/state/show_raw"; }
gate_row C4.13 "terraform show returns text that is not JSON (a harness that reads it as a pass is vacuous)" terraform_failed "$DEVK" st_badjson
st_emptyjson() { : > "$D/state/show_raw"; }
gate_row C4.14 "an EMPTY projection (terraform show printed nothing)" terraform_failed "$DEVK" st_emptyjson
st_noinit() { set_state init_rc 1; }
gate_row C4.15 "terraform init fails" terraform_failed "$DEVK" st_noinit
fresh; touch_state reverse; run_g apply a_env rotate "$KB"
eq "C4.16 must-PASS, not the canonical fixture: the same rows in REVERSE order plus an unrelated no-op address" "$RC|$(tfapplied)" '0|1'
# H1: every copy absent (an interrupted -replace of both) proceeds; mixed refuses; unreadable refuses
fresh; rm -f "$D/state/copy_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET"; touch_state "state_absent_random_id.$DEVK"; run_g apply a_env rotate "$DEVK"
NR_RECOVERY='recovery path - no production container reads soleur/dev; developer shells and dev servers pick up the new value at their next start; no redeploy runs'
eq "C4.17 every copy absent (an interrupted delete-then-create) on a dev key: the bare creates are accepted, the copy is readable and non-empty afterwards, the dev recovery line is printed and NOT the redeploy-is-urgent sentence (#11927), verdict rotate_ok_no_redeploy" "$RC|$(tfapplied)|$([[ -s "$D/state/copy_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET" ]] && echo present)|$(grep -c 'old value survives only in running containers' <<<"$OUT")|$(grep -cF -- "$NR_RECOVERY" <<<"$OUT")|$(verdict_of)" '0|1|present|0|1|rotate_ok_no_redeploy'
fresh; rm -f "$D/state/copy_soleur_prd_INNGEST_MANUAL_TRIGGER_SECRET"; touch_state "state_absent_random_id.inngest_manual_trigger_secret_prd"; run_g apply a_env rotate inngest_manual_trigger_secret_prd
eq "C4.17p the prd-class twin: every copy absent on inngest_manual_trigger_secret_prd keeps the redeploy-is-urgent sentence, prints no dev recovery line and exports no green verdict from apply" "$RC|$(tfapplied)|$([[ -s "$D/state/copy_soleur_prd_INNGEST_MANUAL_TRIGGER_SECRET" ]] && echo present)|$(grep -c 'old value survives only in running containers' <<<"$OUT")|$(grep -cF -- "$NR_RECOVERY" <<<"$OUT")|$(verdict_of)" '0|1|present|1|0|'
fresh; rm -f "$D/state/copy_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET"; touch_state "state_absent_random_id.$DEVK"; run_g apply a_env plan "$DEVK"
eq "C4.17b the same absent state in plan mode proceeds to plan_ok" "$(verdict_of)" 'plan_ok'
fresh; rm -f "$D/state/copy_soleur_prd_KB_DRIFT_INGEST_SIGNING_KEY"; run_g apply a_env rotate "$KB"
eq "C4.18 kb_drift with ONE copy absent: partial_absent_state, urgent, nothing applied, no Terraform call" "$RC|$(verdict_of)|$(tfapplied)|$(grep -c 'URGENT' <<<"$OUT")" '1|partial_absent_state|0|1'
eq "C4.18b M8 mixed copies: the refusal says to recreate the missing copy in Doppler and never says to run the recovery rotate now (a rotate refuses identically)" "$(grep -c 'recreate the missing copy in Doppler' <<<"$OUT")|$(grep -c 'recovery rotate' <<<"$OUT")" '1|0'
for pair in "$KB|$R1" "github_webhook_secret|random_id.github_webhook_secret" "customer_github_webhook_secret|random_id.customer_github_webhook_secret"; do
  IFS='|' read -r k r <<<"$pair"; fresh; touch_state "state_absent_$r"; run_g apply a_env rotate "$k"
  eq "C4.18c M8 $k: a lost random_id state entry while the copies are PRESENT (the copies update in place) is a recoverable bare create, not a permanent plan_gate_refused" "$RC|$(tfapplied)|$(refusals)" '0|1|0'
done
fresh; touch_state names_empty_soleur_dev; run_g apply a_env rotate "$DEVK"
eq "C4.19 an EMPTY Doppler name listing is unknown, not absent: copy_unreadable, cause class listing_empty" "$RC|$(verdict_of)|$(tfapplied)|$(grep -c 'cause class: listing_empty' <<<"$OUT")" '1|copy_unreadable|0|1'
fresh; set_state names_rc_soleur_dev 1; run_g apply a_env rotate "$DEVK"
eq "C4.19b a FAILED name listing: copy_unreadable, cause class listing_failed" "$(verdict_of)|$(grep -c 'cause class: listing_failed' <<<"$OUT")" 'copy_unreadable|1'
fresh; touch_state get_junk_fail_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET; run_g apply a_env rotate "$DEVK"
eq "C4.19c a listing that succeeds with a read that FAILS after printing junk (a pipeline without pipefail would hash the junk): copy_unreadable, cause class read_failed, no byte of the junk printed" "$(verdict_of)|$(grep -c 'cause class: read_failed' <<<"$OUT")|$(grep -c 'Error: boom' <<<"$OUT")" 'copy_unreadable|1|0'
fresh; touch_state get_empty_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET; run_g apply a_env rotate "$DEVK"
eq "C4.19d a read that succeeds with an EMPTY value hashes to the empty-string hash: copy_unreadable, cause class read_empty" "$(verdict_of)|$(grep -c 'cause class: read_empty' <<<"$OUT")" 'copy_unreadable|1'
fresh; set_state names_rc_soleur_dev 124; run_g apply a_env rotate "$DEVK"
eq "C4.19h a listing that exits 124 (the 60 s cap fired): copy_unreadable, cause class listing_timeout" "$(verdict_of)|$(grep -c 'cause class: listing_timeout' <<<"$OUT")" 'copy_unreadable|1'
fresh; set_state get_rc_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET 124; run_g apply a_env rotate "$DEVK"
eq "C4.19i a read that exits 124 (the 60 s cap fired): copy_unreadable, cause class read_timeout" "$(verdict_of)|$(grep -c 'cause class: read_timeout' <<<"$OUT")" 'copy_unreadable|1'
fresh; rm -f "$D/state/copy_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET"; : > "$D/state/copy_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET_PREVIOUS"; touch_state "state_absent_random_id.$DEVK"; run_g apply a_env plan "$DEVK"
eq "C4.19e a superset name (INNGEST_MANUAL_TRIGGER_SECRET_PREVIOUS) in the listing reads as ABSENT (anchored on whole names)" "$(verdict_of)" 'plan_ok'
fresh; run_g apply a_env plan "$DEVK" DOPPLER_TOKEN_TF=
eq "C4.19f no Terraform-scope token: credential_absent" "$(verdict_of)" 'credential_absent'
# #13626: a job that did not opt in to doppler-token-tf holds the infra-credentials loader's inert stand-in under both names. It has
# the dp.pt. shape, so the sourced kr_tf_prepare refuses it BY NAME before any Terraform call or copy read. Concatenated
# (cq-test-fixtures-synthesized-only); the value is the loader's literal.
DTF_STANDIN_FIXTURE="dp.pt.""tierAplaceholderNotARealToken0000000000"
DTF_STANDIN_TEXT="DOPPLER_TOKEN_TF is the loader's withheld stand-in; the job did not opt in to doppler-token-tf. Fix: add \`doppler-token-tf: true\` to this job's infra-credentials step."
out_of_u() { grep '^verdict=' "$UD/out" 2>/dev/null | tail -1 | cut -d= -f2-; }
fresh; run_g apply a_env plan "$DEVK" DOPPLER_TOKEN_TF="$DTF_STANDIN_FIXTURE" TF_VAR_doppler_token_tf="$DTF_STANDIN_FIXTURE"
eq "C4.19j the loader's withheld DOPPLER_TOKEN_TF stand-in: credential_absent, named, no Terraform call, no Doppler read" \
  "$RC|$(verdict_of)|$([[ "$ALL" == *"$DTF_STANDIN_TEXT"* ]] && echo named)|$(nlog "$D/tf.log" .)|$(nlog "$D/doppler.log" .)" \
  '1|credential_absent|named|0|0'
# STRUCT-6 (#13626 review): each DOPPLER_TOKEN_TF read in this script refuses the stand-in LOCALLY through the sourced
# kr_dtf_standin, not only via kr_tf_prepare running first, so a future path that skips the prepare still names it. Driven
# directly on the sourced functions with a fake doppler that logs every call (the control shows it sees a real read).
UD="$TMP/u-standin"; assert_fixture_dir "$UD"; mkdir -p "$UD/bin"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/doppler.log"\nexit 0\n' "$UD" > "$UD/bin/doppler"; chmod +x "$UD/bin/doppler"
u_kk() { rm -f "$UD/doppler.log" "$UD/out"; env -i PATH="$UD/bin:$PATH" HOME="$UD" GITHUB_OUTPUT="$UD/out" DOPPLER_TOKEN_TF="$1" bash -c "source \"\$1\"; $2" _ "$BODY" 2>&1; }
U_OUT="$(u_kk dp.tffixture 'kk_copy_state soleur prd EGRESS_AUDIT_INGEST_TOKEN')"
eq "C4.19k control: with a real-shaped token kk_copy_state DOES invoke the Doppler stub (so the next rows can see a read)" "$(nlog "$UD/doppler.log" .)" '1'
U_OUT="$(u_kk "$DTF_STANDIN_FIXTURE" 'kk_copy_state soleur prd EGRESS_AUDIT_INGEST_TOKEN')"
eq "C4.19l kk_copy_state holding the stand-in is its own cause class (unknown:dtf_standin), with no Doppler call" "$U_OUT|$(nlog "$UD/doppler.log" .)" 'unknown:dtf_standin|0'
U_OUT="$(u_kk "$DTF_STANDIN_FIXTURE" 'KK_CP=("k|soleur|prd|EGRESS_AUDIT_INGEST_TOKEN|x"); kk_pre_state')"
eq "C4.19m kk_pre_state names the stand-in as credential_absent (never copy_unreadable), with the fix, and no Doppler call" \
  "$(out_of_u)|$([[ "$U_OUT" == *"$DTF_STANDIN_TEXT"* ]] && echo named)|$(nlog "$UD/doppler.log" .)" 'credential_absent|named|0'
U_OUT="$(u_kk "$DTF_STANDIN_FIXTURE" 'KK_ABSENT_ALL=true; kk_egress_previous_feed; echo "rc=$? prev=${TF_VAR_egress_audit_ingest_token_previous-unset}"')"
eq "C4.19n kk_egress_previous_feed refuses the stand-in by name BEFORE the recovery-rotate empty feed: credential_absent, nothing staged, no Doppler call" \
  "$(out_of_u)|$([[ "$U_OUT" == *"$DTF_STANDIN_TEXT"* ]] && echo named)|$(grep -o 'rc=[0-9]* prev=[a-z]*' <<<"$U_OUT")|$(nlog "$UD/doppler.log" .)" 'credential_absent|named|rc=1 prev=unset|0'
fresh; rm -f "$D/state/copy_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET"; : > "$D/state/copy_soleur_dev_OLD_INNGEST_MANUAL_TRIGGER_SECRET"; touch_state "state_absent_random_id.$DEVK"; run_g apply a_env plan "$DEVK"
eq "C4.19g a PREFIX-superset name (OLD_INNGEST_MANUAL_TRIGGER_SECRET) in the listing reads as ABSENT (the leading name anchor; the fake's listing is exact, so this is the only thing exercising it)" "$(verdict_of)" 'plan_ok'
# M14: the Terraform cause class is a fixed word; no byte of the stream is printed
tf_class_row() { # id error-text plan-rc class distinctive-word
  fresh; printf '%s\n' "$2" > "$D/state/tf_err_text"; set_state plan_rc "$3"; run_g apply a_env rotate "$DEVK"
  eq "$1 the plan step's cause class is the fixed word $4 and none of the stream is printed" "$RC|$(verdict_of)|$(grep -c "cause class: $4)" <<<"$OUT")|$(grep -c -- "$5" <<<"$OUT")|$(tfapplied)" '1|terraform_failed|1|0|0'
}
tf_class_row C4.20 "Error: error loading state: AccessDenied: Access Denied" 1 backend_auth AccessDenied
tf_class_row C4.20b "Error: Doppler Error: Invalid Auth token" 1 provider_auth "Invalid Auth"
tf_class_row C4.20c "Error: Error acquiring the state lock" 1 state_lock "acquiring"
tf_class_row C4.20d "Error: Unsupported argument" 1 config "Unsupported"
tf_class_row C4.20e "Error: Failed to install provider" 1 init "install provider"
tf_class_row C4.20f "Error: something unfamiliar" 1 other "unfamiliar"
tf_class_row C4.20g "" 124 timeout "zzz-none"
fresh; printf '%s\n' "Error: Failed to install provider" > "$D/state/tf_err_text"; set_state init_rc 1; run_g apply a_env rotate "$DEVK"
eq "C4.20h a failing terraform init: terraform_failed (sourced text) plus the fixed cause class init, nothing printed from the stream" "$RC|$(verdict_of)|$(grep -c 'terraform_failed cause class: init' <<<"$OUT")|$(grep -c 'install provider' <<<"$OUT")" '1|terraform_failed|1|0'
fresh; set_state init_rc 124; run_g apply a_env rotate "$DEVK"
eq "C4.20j N7 a terraform init that times out (exit 124) reports the cause class timeout, not other" "$RC|$(verdict_of)|$(grep -c 'terraform_failed cause class: timeout' <<<"$OUT")" '1|terraform_failed|1'
fresh; set_state show_rc 1; run_g apply a_env rotate "$DEVK"
eq "C4.20i a failing terraform show: terraform_failed with its own cause class (other: no pattern matched)" "$RC|$(verdict_of)|$(grep -c 'plan-to-JSON step exited 1 (cause class: other)' <<<"$OUT")" '1|terraform_failed|1'

printf '\n=== C5. post-state: precedence, the retry, failures ===\n'
fresh; touch_state apply_noeffect; run_g apply a_env rotate "$DEVK"
eq "C5.1 value_unchanged: the apply 'succeeded' but a copy did not change (non-zero exit, stop sentence, 2 retries 20 s apart, no write printed as done); exactly ONE verdict= line (the refusal) and the green token appears nowhere in the output, stderr, job outputs or summary (a green verdict emitted before the post-state checks would hide behind verdict_of's tail -1)" "$RC|$(verdict_of)|$(nlog "$D/sleep.log" 'sleep 20')|$(grep -c '^::error::key-rotate STOP' <<<"$OUT")|$(grep -c '^verdict=' "$D/gh_output")|$(grep -c 'rotate_ok_no_redeploy' <<<"$ALL")" '1|value_unchanged|2|1|1|0'
fresh; set_state lag_reads 2; run_g apply a_env rotate "$DEVK"
eq "C5.2 Doppler read-after-write lag: unchanged on reads 1 and 2, changed on read 3 must PASS" "$RC|$(verdict_of)|$(nlog "$D/sleep.log" 'sleep 20')" '0|rotate_ok_no_redeploy|2'
fresh; touch_state "apply_diverge_$A2"; run_g apply a_env rotate "$KB"
eq "C5.3 copies_differ: both kb_drift copies changed but to different values" "$RC|$(verdict_of)" '1|copies_differ'
fresh; touch_state post_get_fail; run_g apply a_env rotate "$DEVK"
eq "C5.4 post_hash_unreadable: the value is unknown, not unchanged; exactly ONE verdict= line (the refusal) and zero green tokens anywhere" "$RC|$(verdict_of)|$(grep -c '^verdict=' "$D/gh_output")|$(grep -c 'rotate_ok_no_redeploy' <<<"$ALL")" '1|post_hash_unreadable|1|0'
fresh; touch_state "apply_dropcopy_$A2"; run_g apply a_env rotate "$KB"
eq "C5.5 a copy absent after a successful apply: partial_absent_state" "$RC|$(verdict_of)" '1|partial_absent_state'
eq "C5.5b M8 kb_drift (two copies): the stop sentence says to recreate the missing copy first and never claims the recovery rotate runs now; the re-dispatch command follows only that step" "$(grep -c 'recreate the missing copy in Doppler' <<<"$OUT")|$(grep -c 'run the recovery rotate now' <<<"$OUT")|$(grep -c 'Only after the missing copy is recreated, re-dispatch' <<<"$OUT")|$(grep -c 'no consumer\|No production consumer' <<<"$OUT")" '1|0|1|0'
fresh; touch_state apply_deletes; run_g apply a_env rotate "$DEVK"
eq "C5.6 an apply that fails after the destroy half: apply_failed, the per-copy classification says absent, the stop sentence is urgent and states the three facts" "$RC|$(verdict_of)|$(grep -c 'post-state copy dev: absent' <<<"$OUT")|$(grep -c 'URGENT' <<<"$OUT")|$(grep -c 'Doppler:.*Terraform state:.*Running containers:' <<<"$OUT")" '1|apply_failed|1|0|1'
fresh; set_state apply_rc 1; run_g apply a_env rotate "$DEVK"
eq "C5.6b a plain apply failure: apply_failed (verdict precedence: the non-zero exit wins over the per-copy classification)" "$RC|$(verdict_of)|$(out_of write_started)" '1|apply_failed|true'
fresh; set_state apply_rc 1; touch_state apply_noeffect; run_g apply a_env rotate "$DEVK"
eq "C5.6c apply_failed with an unchanged copy is still apply_failed (not value_unchanged)" "$(verdict_of)" 'apply_failed'
fresh; touch_state apply_noeffect; touch_state "apply_dropcopy_doppler_secret.$DEVK"; run_g apply a_env rotate "$DEVK"
eq "C5.6d precedence: an absent copy outranks an unchanged one (partial_absent_state before value_unchanged)" "$(verdict_of)" 'partial_absent_state'
eq "C5.6e M8 a single-copy key with its copy absent: the recovery rotate IS the way out and the sentence says so; it never claims no consumer is affected" "$(grep -c 'run the recovery rotate now' <<<"$OUT")|$(grep -c 'No production consumer' <<<"$OUT")" '1|0'
declare -A CONSEQ=([inngest_manual_trigger_secret_dev]='no production container reads soleur/dev' [inngest_manual_trigger_secret_prd]='old containers answer 401 on /api/internal' [inngest_signing_key_dev]='a dev server started while the copy is absent' [inngest_event_key_dev]='a dev server started while the copy is absent' [kb_drift_ingest_signing_key]='03:00 UTC kb-drift walker run is rejected' [github_webhook_secret]='GitHub does not retry' [customer_github_webhook_secret]='GitHub does not retry' [egress_audit_ingest_token]='still accepts the old token through PREVIOUS')
for k in $ROTATABLE; do
  fresh; set_state apply_rc 1; run_g apply a_env rotate "$k"
  want_patch=0; [[ "$k" == github_webhook_secret || "$k" == customer_github_webhook_secret ]] && want_patch=1
  eq "C5.7 M1+M3 $k: the apply_failed stop sentence keeps confirm=ROTATE-<KEY>-YYYY-MM-DD intact (the command is appended after the scrub), carries no <token-redacted>, names this key's consequence, never claims no consumer is affected, and attests webhook_patch_ready exactly for the two webhook keys" \
    "$(grep -c -- "confirm=ROTATE-$(UPPER "$k")-YYYY-MM-DD" <<<"$OUT")|$(grep -c 'token-redacted' <<<"$OUT")|$(grep -c -- "${CONSEQ[$k]}" <<<"$OUT")|$(grep -c 'No production consumer' <<<"$OUT")|$(grep -c -- '-f webhook_patch_ready=true' <<<"$OUT")" "1|0|1|0|$want_patch"
done

printf '\n=== C6. redeploy: three steps ===\n'
r_env() { printf '%s\n' "EFF_MODE=rotate" "EFF_KEY=$1" GH_TOKEN=ghs_fixture "${@:2}"; }
v_env() { printf '%s\n' "EFF_MODE=rotate" "EFF_KEY=$1" "EFF_RECHECK_OUTCOME=${2:-success}" "EFF_TRACK_OUTCOME=${3:-success}" "${@:4}"; }
fresh; run_g "redeploy recheck" r_env "$DEVK"
eq "C6.1 the re-checks pass on a quiet repo" "$RC|$(verdict_of)" '0|'
fresh; run_g "redeploy recheck" r_env "$DEVK"; RT="$RT_REAL" run_script "redeploy recheck" EFF_MODE=rotate "EFF_KEY=$DEVK" GH_TOKEN=ghs_fixture GITHUB_RUN_ATTEMPT=2
eq "C6.2 attempt 2 at the redeploy re-checks: rotated_redeploy_failed (reason rerun_refused), non-zero exit" "$RC|$(verdict_of)|$(grep -c 'reason=rerun_refused' <<<"$OUT")" '1|rotated_redeploy_failed|1'
fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_cutover-inngest.yml_in_progress.json"; run_g "redeploy recheck" r_env "$DEVK"
eq "C6.3 R1: a (non-member) cutover run that never clears: the leg polls 30 s apart for 480 s (16 sleeps), then rotated_redeploy_failed naming the blocking workflow and saying the new value is landed and the old containers are running" "$RC|$(verdict_of)|$(grep -c 'reason=run_in_flight' <<<"$OUT")|$(nlog "$D/sleep.log" 'sleep 30')|$(grep -c 'cutover-inngest.yml has 1 in_progress' <<<"$OUT")|$(grep -c 'the new value is landed and the old containers are running' <<<"$OUT")" '1|rotated_redeploy_failed|1|16|1|1'
fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_cutover-inngest.yml_in_progress.json"; set_state clear_after_cutover-inngest.yml_in_progress 2; run_g "redeploy recheck" r_env "$DEVK"
eq "C6.3c R1: a release run that clears on the third read: the re-check passes after two 30 s waits (a transient rung is waited out, not refused)" "$RC|$(verdict_of)|$(nlog "$D/sleep.log" 'sleep 30')" '0||2'
fresh; set_state now "$(at 04:00:00)"; printf '%s' '[{"databaseId":5}]' > "$D/state/runs_kb-drift-walker.yml_in_progress.json"; run_g "redeploy recheck" r_env "$KB"
eq "C6.3d R1: a kb-drift walker that never clears is waited on for 480 s and then refused (reason kb_drift_walker_in_flight)" "$RC|$(verdict_of)|$(grep -c 'reason=kb_drift_walker_in_flight' <<<"$OUT")|$(nlog "$D/sleep.log" 'sleep 30')" '1|rotated_redeploy_failed|1|16'
fresh; set_state runlist_rc 1; run_g "redeploy recheck" r_env "$DEVK"
eq "C6.3e R1: an unreadable run list is waited on too, then refused (reason run_list_unreadable), never read as none-in-flight" "$RC|$(verdict_of)|$(grep -c 'reason=run_list_unreadable' <<<"$OUT")|$(nlog "$D/sleep.log" 'sleep 30')" '1|rotated_redeploy_failed|1|16'
fresh; run_script "redeploy recheck" EFF_MODE=plan "EFF_KEY=$DEVK" GH_TOKEN=ghs_fixture
eq "C6.3f the redeploy re-checks run for rotate only: EFF_MODE=plan is internal_error, never a pass" "$RC|$(verdict_of)" '1|internal_error'
fresh; run_script "redeploy recheck" EFF_MODE=rotate EFF_KEY=tunnel_secret GH_TOKEN=ghs_fixture
eq "C6.3g the redeploy re-checks validate the key: a key outside the eight is inputs_invalid" "$RC|$(verdict_of)" '1|inputs_invalid'
fresh; printf '%s' '[{"databaseId":8000}]' > "$D/state/runs_key-rotate.yml_queued.json"; run_g "redeploy recheck" r_env "$DEVK"
eq "C6.3b an earlier key-rotate.yml run at the redeploy start: rotated_redeploy_failed" "$(verdict_of)" 'rotated_redeploy_failed'
for t in 01:36:00 02:50:00 03:10:00; do
  fresh; set_state now "$(at $t)"; run_g "redeploy recheck" r_env "$KB"
  eq "C6.4 R1: kb_drift at $t UTC (inside the apply-time window budget) is NOT refused at the redeploy re-check: after a landed write the leg must finish, so the kb window is never read there" "$RC|$(verdict_of)|$(nlog "$D/sleep.log" 'sleep')" '0||0'
done
fresh; run_script "redeploy track" WEB_HOST_PRIVATE_IPS=10.0.1.10,10.0.1.11 WEBHOOK_DEPLOY_SECRET=fx CF_ACCESS_CLIENT_ID=fx CF_ACCESS_CLIENT_SECRET=fx
eq "C6.5 the track step calls track.sh exactly once with the pinned roster and the 4800 s ceiling, with NO GH_TOKEN in its environment" "$RC|$(cat "$D/track.log")" '0|track WEB_HOST_PRIVATE_IPS=10.0.1.10,10.0.1.11 REDEPLOY_TIMEOUT_S=4800 GH_TOKEN='
RC_TRACK_LINE="$(cat "$D/track.log")"; [[ "$RC_TRACK_LINE" == *"GH_TOKEN="* && "$RC_TRACK_LINE" != *"GH_TOKEN=set"* ]] && ok "C6.5b track.sh sees no GH_TOKEN" || bad "C6.5b track.log: $RC_TRACK_LINE"
fresh; run_script "redeploy track" WEB_HOST_PRIVATE_IPS=
eq "C6.6 an empty roster refuses to redeploy a single host (track.sh not called)" "$(( RC != 0 ))|$(nlog "$D/track.log" .)" '1|0'
fresh; run_script "redeploy track" 'WEB_HOST_PRIVATE_IPS=10.0.1.10,10.0.1.11;x'
eq "C6.6b the roster pattern is end-anchored: a trailing non-address is refused and track.sh is not called" "$(( RC != 0 ))|$(nlog "$D/track.log" .)" '1|0'
fresh; set_state track_rc 1; run_script "redeploy track" WEB_HOST_PRIVATE_IPS=10.0.1.10,10.0.1.11
eq "C6.7 track.sh failing is a non-zero step" "$(( RC != 0 ))" '1'
fresh; run_g "redeploy verdict" v_env "$DEVK"
eq "C6.8 verdict: rotate_ok only when both earlier steps succeeded; exit 0" "$RC|$(verdict_of)" '0|rotate_ok'
fresh; run_g "redeploy verdict" v_env "$DEVK" success failure
eq "C6.9 verdict: a failed track step is rotated_redeploy_failed, non-zero, nothing green; the stop sentence names the mixed-fleet case" "$RC|$(verdict_of)|$(grep -c 'MIXED fleet' <<<"$OUT")" '1|rotated_redeploy_failed|1'
fresh; run_g "redeploy verdict" v_env "$DEVK" failure skipped
eq "C6.9b verdict: failed re-checks (track skipped) is rotated_redeploy_failed" "$RC|$(verdict_of)" '1|rotated_redeploy_failed'
fresh; run_g "redeploy verdict" v_env "$DEVK" success cancelled
eq "C6.9c verdict: a cancelled track step is rotated_redeploy_failed" "$(verdict_of)" 'rotated_redeploy_failed'
fresh; run_g "redeploy verdict" v_env github_webhook_secret
eq "C6.10 github_webhook_secret after a good redeploy: owner_step_pending, NON-success, one owner action naming ops-github-app-webhook-align.sh, neutral wording, no rotate_ok or customer text" "$RC|$(verdict_of)|$(grep -c 'rotate_ok' <<<"$OUT")|$(grep -cF 'bash scripts/ops-github-app-webhook-align.sh' <<<"$OUT")|$(grep -c 'bootstrap-customer-github-app' <<<"$OUT")" '1|owner_step_pending|0|1|0'
eq "C6.10b M4 owner_step_pending carries the single owner action and NO re-dispatch command (a re-dispatch would be refused: owner_step_open)" "$(grep -c 'gh workflow run' <<<"$OUT")|$(grep -c 'Read the verdict' <<<"$OUT")|$(grep -c 'Re-dispatching' <<<"$OUT")" '0|1|0'
fresh; run_g "redeploy verdict" v_env customer_github_webhook_secret
eq "C6.10c customer_github_webhook_secret after a good redeploy: owner_step_pending names webhook-align and dry-run-first redeliver-webhooks, not the ops align command or rotate_ok" "$RC|$(verdict_of)|$(grep -c 'rotate_ok' <<<"$OUT")|$(grep -cF 'bash scripts/bootstrap-customer-github-app.sh --stage webhook-align' <<<"$OUT")|$(grep -cF 'bash scripts/bootstrap-customer-github-app.sh --stage redeliver-webhooks --since <YYYY-MM-DDTHH:MM:SSZ>' <<<"$OUT")|$(grep -cF 'ops-github-app-webhook-align.sh' <<<"$OUT")" '1|owner_step_pending|0|1|1|0'
eq "C6.10d M4 the customer owner_step_pending carries its single owner action and NO re-dispatch command" "$(grep -c 'gh workflow run' <<<"$OUT")|$(grep -c 'Read the verdict' <<<"$OUT")|$(grep -c 'Re-dispatching' <<<"$OUT")" '0|1|0'
fresh; run_g "redeploy verdict" v_env github_webhook_secret success failure
eq "C6.11 github_webhook_secret after a failed redeploy: the stop sentence says not to update the webhook secret yet" "$RC|$(verdict_of)|$(grep -c 'Do NOT update the GitHub App webhook secret' <<<"$OUT")" '1|rotated_redeploy_failed|1'
fresh; run_g "redeploy verdict" v_env customer_github_webhook_secret success failure
eq "C6.11c customer_github_webhook_secret after a failed redeploy: the stop sentence says not to update the webhook secret yet" "$RC|$(verdict_of)|$(grep -c 'Do NOT update the GitHub App webhook secret' <<<"$OUT")" '1|rotated_redeploy_failed|1'
fresh; run_g "redeploy verdict" v_env kb_drift_ingest_signing_key success failure
eq "C6.12 kb_drift redeploy failure names the 03:00 UTC walker consequence" "$(grep -c '03:00 UTC' <<<"$OUT")" '1'
fresh; run_g "redeploy verdict" v_env inngest_manual_trigger_secret_prd success failure
eq "C6.13 manual trigger prd redeploy failure names the trigger-cron 401" "$(grep -c 'trigger-cron' <<<"$OUT")" '1'

printf '\n=== C7. notify: the only issue filer ===\n'
n_env() { # key mode apply_result write_started apply_verdict redeploy_result redeploy_verdict
  printf '%s\n' "EFF_MODE=$2" "EFF_KEY=$1" "EFF_RESULT_APPLY=$3" "EFF_WRITE_STARTED=$4" "EFF_APPLY_VERDICT=$5" "EFF_RESULT_REDEPLOY=$6" "EFF_REDEPLOY_VERDICT=$7" GH_TOKEN=ghs_fixture "${@:8}"
}
nrow() { # id desc expected-title-or-"none" key mode ra ws av rr rv
  local id="$1" desc="$2" want="$3"; shift 3; fresh; [[ -n "${CTL_SEED_REFUSAL:-}" ]] && echo "gh REFUSED: seeded" > "$D/refusals.log"; run_g notify n_env "$@"
  local got; got="$(cut -d'|' -f1 "$D/issues_created.log" 2>/dev/null | sed 's/ $//' | tr '\n' ';')"
  [[ "$want" == none ]] && want=""
  [[ "$want" == "" || "$want" == *";" ]] || want="$want;"
  if [[ "$got" == "$want" && "$(refusals)" == 0 ]]; then ok "$id $desc"; else bad "$id $desc" "filed '$got' want '$want' rc=$RC verdict=$(verdict_of)"; fi
}
ctl_nrow() { nrow CTL "ctl" "key-rotate $DEVK apply_failed (run 9001)" "$DEVK" rotate success true "" success rotate_ok; }   # a green rotate files nothing
ctl_report "nrow()" "$(ctl_moves_fail ctl_nrow)"
ctl_nrow_r() { RT="$RT_CTL"; CTL_SEED_REFUSAL=1 nrow CTL2 "ctl" "key-rotate $DEVK apply_failed (run 9001)" "$DEVK" rotate failure true apply_failed skipped ""; }   # the right filing, with a fake refusal on record
ctl_report "nrow() with a fake refusal on record" "$(ctl_moves_fail ctl_nrow_r)"
# nrow_cc: a notify row that asserts the created titles, the closed issues, the exit code and no fake refusal (nr_seed seeds a key's
# earlier issues); defined before the first row that uses it
nr_seed() { printf '[{"number":11,"title":"key-rotate %s apply_failed (run 8000)"},{"number":12,"title":"key-rotate %s owner_step_pending (run 8001)"},{"number":13,"title":"key-rotate %s apply_failed (run 8002)"},{"number":15,"title":"key-rotate %s apply_failed (run 9500)"}]' "$1" "$1" "$KB" "$1"; }
nrow_cc() { # id desc want-created-titles want-closed want-rc seed-key|"" key ra ws av rr rv [VAR=val ...]
  local id="$1" desc="$2" wc="$3" wcl="$4" wrc="$5" sk="$6"; shift 6
  fresh; [[ -n "$sk" ]] && nr_seed "$sk" > "$D/state/issues.json"
  mapfile -t _e < <(n_env "$1" rotate "${@:2}"); run_script notify "${_e[@]}"
  eq "$id $desc" "$(cut -d'|' -f1 "$D/issues_created.log" 2>/dev/null | sed 's/ $//' | tr '\n' ';')|$(sort "$D/issues_closed.log" 2>/dev/null | tr '\n' ' ')|$RC|$(refusals)" "$wc|$wcl|$wrc|0"
}
nrow C7.1 "write_started=true and the apply failed: files key-rotate <key> apply_failed (run 9001)" "key-rotate $DEVK apply_failed (run 9001)" "$DEVK" rotate failure true apply_failed skipped ""
nrow C7.2 "the apply failed with NO verdict and NO write_started (killed): fails toward filing" "key-rotate $DEVK job_cancelled (run 9001)" "$DEVK" rotate failure "" "" skipped ""
nrow C7.3 "the apply was cancelled: files" "key-rotate $DEVK job_cancelled (run 9001)" "$DEVK" rotate cancelled "" "" skipped ""
for t in $PREWRITE_TOKENS; do nrow C7.4 "a pre-write refusal ($t, no write_started) files nothing (the literal list of 15 pre-write tokens, M2)" none "$DEVK" rotate failure "" "$t" skipped ""; done
nrow C7.4f "write_started=true outranks a pre-write token: the apply wrote, so the issue is filed" "key-rotate $DEVK run_in_flight (run 9001)" "$DEVK" rotate failure true run_in_flight skipped ""
nrow_cc C7.4g "an apply result outside {success, failure, cancelled, skipped} reads as unknown and fails toward filing; F3: no upstream job reported failed or cancelled, so notify exits 1 (the run ends red)" "key-rotate $DEVK job_cancelled (run 9001);" "" 1 "" "$DEVK" weird "" "" skipped ""
nrow_cc C7.4h "an EMPTY apply result reads as unknown and fails toward filing; F3: notify exits 1" "key-rotate $DEVK job_cancelled (run 9001);" "" 1 "" "$DEVK" "" "" "" skipped ""
fresh; run_g notify n_env "$DEVK" rotate cancelled "" "" skipped ""
eq "C7.4i M17 a cancelled apply with no write_started marker: job_cancelled whose issue text says no write_started marker seen" "$(grep -c 'no write_started marker seen' "$D/issue_body_1.md")" '1'
nrow C7.5 "a SKIPPED apply (redaction_ok false) is not a write" none "$DEVK" rotate skipped "" "" skipped ""
nrow C7.6 "partial_absent_state before any write still files the urgent issue" "key-rotate $KB partial_absent_state (run 9001)" "$KB" rotate failure "" partial_absent_state skipped ""
nrow C7.7 "a good apply and a failed redeploy: files rotated_redeploy_failed" "key-rotate $DEVK rotated_redeploy_failed (run 9001)" "$DEVK" rotate success true "" failure rotated_redeploy_failed
nrow_cc C7.8 "a good apply and a redeploy with no verdict (cancelled): job_cancelled, neutral; exit 0 (the cancelled redeploy is the upstream red, F3 does not fire)" "key-rotate $DEVK job_cancelled (run 9001);" "" 0 "" "$DEVK" success true "" cancelled ""
nrow C7.9 "github_webhook_secret after a good redeploy: files owner_step_pending" "key-rotate github_webhook_secret owner_step_pending (run 9001)" github_webhook_secret rotate success true "" failure owner_step_pending
nrow C7.9b "customer_github_webhook_secret after a good redeploy: files owner_step_pending" "key-rotate customer_github_webhook_secret owner_step_pending (run 9001)" customer_github_webhook_secret rotate success true "" failure owner_step_pending
eq "C7.9c the customer owner_step_pending issue names webhook-align and redeliver-webhooks, with no ops command or re-dispatch command" "$(grep -cF 'bash scripts/bootstrap-customer-github-app.sh --stage webhook-align' "$D/issue_body_1.md")|$(grep -cF 'bash scripts/bootstrap-customer-github-app.sh --stage redeliver-webhooks --since <YYYY-MM-DDTHH:MM:SSZ>' "$D/issue_body_1.md")|$(grep -cF 'ops-github-app-webhook-align.sh' "$D/issue_body_1.md")|$(grep -c 'gh workflow run' "$D/issue_body_1.md")" '1|1|0|0'
nrow C7.10 "plan mode files nothing" none "$DEVK" plan failure true apply_failed skipped ""
fresh; run_g notify n_env github_webhook_secret rotate success true "" failure owner_step_pending
eq "C7.11 the owner_step_pending issue carries BOTH labels; the other issues carry action-required only" "$(cat "$D/issues_created.log")" 'key-rotate github_webhook_secret owner_step_pending (run 9001) | labels: action-required owner_step_pending'
fresh; run_g notify n_env "$DEVK" rotate failure true apply_failed skipped ""
eq "C7.11b an apply_failed issue carries action-required only" "$(cat "$D/issues_created.log")" "key-rotate $DEVK apply_failed (run 9001) | labels: action-required"
BODY1="$(cat "$D/issue_body_1.md")"
eq "C7.12 the issue body: run URL, the verdict token, the three facts and the re-dispatch command; nothing about an Inngest route or a converge command" "$(grep -c 'https://github.example/acme/repo/actions/runs/9001' <<<"$BODY1")|$(grep -c 'verdict=apply_failed' <<<"$BODY1")|$(grep -c 'Doppler:.*Terraform state:.*Running containers:' <<<"$BODY1")|$(grep -c 'gh workflow run key-rotate.yml -f mode=rotate -f key=' <<<"$BODY1")|$(grep -ci 'inngest-key-rotate\|converge' <<<"$BODY1")" '1|1|1|1|0'
fresh; printf '%s' "[{\"number\":7,\"title\":\"key-rotate $DEVK apply_failed (run 9001)\"}]" > "$D/state/issues.json"; run_g notify n_env "$DEVK" rotate failure true apply_failed skipped ""
eq "C7.13 de-duplication on (key, token, run): the same event adds a COMMENT and creates nothing" "$(nlog "$D/issues_created.log" .)|$(cat "$D/issues_commented.log" 2>/dev/null)" '0|7'
fresh; printf '%s' "[{\"number\":7,\"title\":\"key-rotate $DEVK apply_failed (run 9001)\"}]" > "$D/state/issues.json"; run_g notify n_env "$DEVK" rotate success true "" failure rotated_redeploy_failed
eq "C7.13b a LATER event of the same run with another token files a new issue" "$(nlog "$D/issues_created.log" .)" '1'
fresh; printf '%s' "[{\"number\":7,\"title\":\"key-rotate $DEVK apply_failed (run 9001)\"}]" > "$D/state/issues.json"; run_g notify n_env "$DEVK" rotate failure true apply_failed skipped "" GITHUB_RUN_ATTEMPT=2
eq "C7.13c R4: a notify RE-RUN (attempt 2) finds the identical open issue and stays quiet: no comment, no new issue, exit 0" "$RC|$(nlog "$D/issues_created.log" .)|$(nlog "$D/issues_commented.log" .)" '0|0|0'
fresh; run_g notify n_env "$DEVK" rotate failure true apply_failed skipped "" GITHUB_RUN_ATTEMPT=2
eq "C7.13d R4: a notify RE-RUN with NO existing issue still files it (the quiet path is only for an existing identical title)" "$RC|$(nlog "$D/issues_created.log" .)" '0|1'
fresh; touch_state create_vanishes; run_g notify n_env "$DEVK" rotate failure true apply_failed skipped ""
eq "C7.14 issue_unfiled: the create call fails and nothing matching appears on the bounded re-list -> a loud error and a non-zero exit" "$RC|$(verdict_of)|$(grep -c '::error::key-rotate verdict=issue_unfiled' <<<"$OUT")" '1|issue_unfiled|1'
fresh; set_state create_rc 1; run_g notify n_env "$DEVK" rotate failure true apply_failed skipped ""
eq "C7.14e a lost create RESPONSE (the issue landed but the client saw a failure) is verified by the bounded re-list, not issue_unfiled (#12299)" "$RC|$(verdict_of)|$(nlog "$D/issues_created.log" .)|$(nlog "$D/gh.log" 'gh issue list')" '0||1|2'
fresh; run_g notify n_env "$DEVK" rotate failure true apply_failed skipped ""
eq "C7.14f a create that returns its URL is verified by the URL itself - no racing re-list at all" "$RC|$(nlog "$D/gh.log" 'gh issue list')" '0|1'
fresh; printf '%s' '[{"name":"action-required"}]' > "$D/state/labels.json"; run_g notify n_env github_webhook_secret rotate success true "" failure owner_step_pending
eq "C7.14b a missing owner_step_pending label: issue_unfiled" "$RC|$(verdict_of)" '1|issue_unfiled'
fresh; jq -cn '[range(0;1000) | {number:., title:"x"}]' > "$D/state/issues.json"; run_g notify n_env "$DEVK" rotate failure true apply_failed skipped ""
eq "C7.14c a truncated open-issue listing: issue_unfiled" "$(verdict_of)" 'issue_unfiled'
fresh; set_state issue_list_rc 1; run_g notify n_env "$DEVK" rotate failure true apply_failed skipped ""
eq "C7.14d a failing open-issue listing: issue_unfiled" "$(verdict_of)" 'issue_unfiled'
fresh; run_g notify n_env github_webhook_secret rotate success true "" cancelled ""
eq "C7.15 the neutral text when the redeploy verdict is missing: check the run, do not update the GitHub App webhook secret until the verdict is read" "$(grep -c 'do not update the GitHub App webhook secret until you have read the verdict' "$D"/issue_body_1.md)" '1'
fresh; run_g notify n_env customer_github_webhook_secret rotate success true "" cancelled ""
eq "C7.15c the customer cancelled-redeploy issue carries the same neutral do-not-update warning" "$(grep -c 'do not update the GitHub App webhook secret until you have read the verdict' "$D"/issue_body_1.md)" '1'
fresh; printf '%s' "[{\"number\":11,\"title\":\"key-rotate $DEVK apply_failed (run 8000)\"},{\"number\":12,\"title\":\"key-rotate $DEVK owner_step_pending (run 8001)\"},{\"number\":13,\"title\":\"key-rotate $KB apply_failed (run 8002)\"},{\"number\":14,\"title\":\"unrelated\"},{\"number\":15,\"title\":\"key-rotate $DEVK apply_failed (run 9500)\"},{\"number\":16,\"title\":\"key-rotate $DEVK apply_failed (run 9001)\"}]" > "$D/state/issues.json"
run_g notify n_env "$DEVK" rotate success true "" success rotate_ok
eq "C7.16 on rotate_ok the key's EARLIER open key-rotate issues (run number below this run's 9001) are closed; a LATER run's issue (9500), this run's own number, an owner_step_pending issue, another key's issue and an unrelated issue are not (N2)" "$(sort "$D/issues_closed.log" | tr '\n' ' ')|$(nlog "$D/issues_created.log" .)" '11 |0'
WHK=github_webhook_secret
WH_ISSUES="[{\"number\":11,\"title\":\"key-rotate $WHK rotated_redeploy_failed (run 8000)\"},{\"number\":12,\"title\":\"key-rotate $WHK owner_step_pending (run 8001)\"},{\"number\":13,\"title\":\"key-rotate $KB apply_failed (run 8002)\"}]"
fresh; printf '%s' "$WH_ISSUES" > "$D/state/issues.json"; run_g notify n_env "$WHK" rotate success true "" failure owner_step_pending
eq "C7.16b M5 on owner_step_pending (the webhook key never reaches rotate_ok) the key's earlier rotated_redeploy_failed issue is closed after the new owner-step issue is filed; the older owner_step_pending issue and another key's issue are not" "$(sort "$D/issues_closed.log" | tr '\n' ' ')|$(nlog "$D/issues_created.log" .)" '11 |1'
fresh; printf '%s' "$WH_ISSUES" > "$D/state/issues.json"; set_state issue_close_rc 1; run_g notify n_env "$WHK" rotate success true "" failure owner_step_pending
eq "C7.16c M5 a failed gh issue close prints a ::warning:: per issue and does not fail the job" "$RC|$(grep -c '::warning::key-rotate: could not close earlier issue #11' <<<"$OUT")" '0|1'
for k in $ROTATABLE; do
  fresh; run_g notify n_env "$k" rotate failure true apply_failed skipped ""
  want_patch=0; [[ "$k" == github_webhook_secret || "$k" == customer_github_webhook_secret ]] && want_patch=1
  eq "C7.17 M1 $k: the action-required issue body keeps confirm=ROTATE-<KEY>-YYYY-MM-DD intact (appended after the scrub), carries no <token-redacted>, and attests webhook_patch_ready exactly for the two webhook keys" "$(grep -c -- "confirm=ROTATE-$(UPPER "$k")-YYYY-MM-DD" "$D/issue_body_1.md")|$(grep -c 'token-redacted' "$D/issue_body_1.md")|$(grep -c -- '-f webhook_patch_ready=true' "$D/issue_body_1.md")" "1|0|$want_patch"
done
fresh; run_g notify n_env "$WHK" rotate success true "" failure owner_step_pending
eq "C7.17b M4 the owner_step_pending issue body names ops-github-app-webhook-align.sh and carries no customer command or re-dispatch command" "$(grep -cF 'Owner step: run bash scripts/ops-github-app-webhook-align.sh' "$D/issue_body_1.md")|$(grep -c 'bootstrap-customer-github-app' "$D/issue_body_1.md")|$(grep -c 'gh workflow run' "$D/issue_body_1.md")" '1|0|0'
# #11927 (Guard 2): the key-bound close arm for the no-redeploy green, F2 (no issue titled with the green token), F3 (a filed
# job_cancelled with no failed or cancelled upstream job ends the run red), F4 (the value-landed sentence). EVERY row asserts the
# created log, the closed log AND the exit code, so an arm that returns 0 without closing anything is seen.
PRDK=inngest_manual_trigger_secret_prd
NR_LANDED='the new value landed in soleur/dev; no redeploy is needed for this key; read the run, then close this issue'
nrow_cc C7.18a "(a) a dev key, apply success with rotate_ok_no_redeploy, redeploy skipped: the key's EARLIER open issues close (not a later run's, not owner_step_pending, not another key's), nothing filed, exit 0" \
  "" "11 " 0 "$DEVK" "$DEVK" success true rotate_ok_no_redeploy skipped ""
nrow_cc C7.18b "(b) F3 a PRD key carrying the same inputs (a guard regression that skipped its redeploy): files job_cancelled, closes nothing, exits 1" \
  "key-rotate $PRDK job_cancelled (run 9001);" "" 1 "$PRDK" "$PRDK" success true rotate_ok_no_redeploy skipped ""
eq "C7.18b2 F3 the red exit is a greppable verdict annotation (the log recipe 'key-rotate (verdict|check)' matches it) that names a run cancellation as a cause, mirrored into the step summary" "$(grep -c '^::error::key-rotate verdict=job_cancelled notify: .*or the run itself was cancelled; the run ends red$' <<<"$OUT")|$(grep '^::error::key-rotate verdict=job_cancelled notify: ' <<<"$OUT" | grep -cE 'key-rotate (verdict|check)')|$(grep -c '^- key-rotate verdict=job_cancelled: notify ends red: ' "$D/summary")" '1|1|1'
nrow_cc C7.18c "(c) a dev key whose redeploy FAILED (the close arm needs redeploy=skipped): files the redeploy verdict with the exact title, closes nothing, exit 0 (an upstream job already failed)" \
  "key-rotate $DEVK rotated_redeploy_failed (run 9001);" "" 0 "$DEVK" "$DEVK" success true rotate_ok_no_redeploy failure rotated_redeploy_failed
nrow_cc C7.18d "(d) F3 a dev key, apply success with NO verdict, redeploy skipped (the av conjunct): files job_cancelled, closes nothing, exits 1" \
  "key-rotate $DEVK job_cancelled (run 9001);" "" 1 "$DEVK" "$DEVK" success true "" skipped ""
nrow_cc C7.18e "(e) F4 a dev key, apply CANCELLED after exporting rotate_ok_no_redeploy (the ra conjunct): files job_cancelled, closes nothing, exit 0" \
  "key-rotate $DEVK job_cancelled (run 9001);" "" 0 "$DEVK" "$DEVK" cancelled true rotate_ok_no_redeploy skipped ""
eq "C7.18e2 F4 the cancelled-apply issue carries the value-landed sentence" "$(grep -cF -- "$NR_LANDED" "$D/issue_body_1.md" 2>/dev/null)" '1'
nrow_cc C7.18f "(f) F2 a dev key, apply FAILED with rotate_ok_no_redeploy exported: files job_cancelled (never an issue titled with the green token), closes nothing, exit 0" \
  "key-rotate $DEVK job_cancelled (run 9001);" "" 0 "$DEVK" "$DEVK" failure true rotate_ok_no_redeploy skipped ""
eq "C7.18f2 F2+F4 no created title holds the green token and the issue carries the value-landed sentence" "$(grep -c 'rotate_ok_no_redeploy' "$D/issues_created.log" 2>/dev/null)|$(grep -cF -- "$NR_LANDED" "$D/issue_body_1.md" 2>/dev/null)" '0|1'
nrow_cc C7.18g "(g) must-PASS, not the canonical input: the LAST column member (inngest_event_key_dev) with an EMPTY write_started marker closes its earlier issues, files nothing, exit 0" \
  "" "11 " 0 inngest_event_key_dev inngest_event_key_dev success "" rotate_ok_no_redeploy skipped ""
nrow_cc C7.18h "(h) F3 a prd key whose redeploy succeeded without rotate_ok (vector_restarted on a non-egress key): files job_cancelled, closes nothing, exits 1" \
  "key-rotate $PRDK job_cancelled (run 9001);" "" 1 "$PRDK" "$PRDK" success true "" success vector_restarted
nrow_cc C7.18j "(j) F4 is key-bound: a PRD key whose apply was CANCELLED after exporting the green token files job_cancelled, closes nothing, exit 0" \
  "key-rotate $PRDK job_cancelled (run 9001);" "" 0 "$PRDK" "$PRDK" cancelled true rotate_ok_no_redeploy skipped ""
eq "C7.18j2 F4 the prd key's issue does NOT carry the value-landed, close-this-issue sentence" "$(grep -cF -- "$NR_LANDED" "$D/issue_body_1.md" 2>/dev/null)|$(nlog "$D/issues_created.log" .)" '0|1'
# the no-redeploy close arm leaves an earlier rotated_redeploy_failed issue of the key open (a failed fleet redeploy a dev rotation
# cannot supersede); the rotate_ok arm on the same seed still closes it (the filter is that arm's only)
NR_RRF_SEED="[{\"number\":11,\"title\":\"key-rotate $DEVK apply_failed (run 8000)\"},{\"number\":12,\"title\":\"key-rotate $DEVK rotated_redeploy_failed (run 8001)\"}]"
fresh; printf '%s' "$NR_RRF_SEED" > "$D/state/issues.json"; run_g notify n_env "$DEVK" rotate success true rotate_ok_no_redeploy skipped ""
NR_RRF_A="$(sort "$D/issues_closed.log" 2>/dev/null | tr '\n' ' ')|$RC|$(nlog "$D/issues_created.log" .)"
fresh; printf '%s' "$NR_RRF_SEED" > "$D/state/issues.json"; run_g notify n_env "$DEVK" rotate success true "" success rotate_ok
eq "C7.18i the no-redeploy close arm closes the key's earlier apply_failed issue but NOT its earlier rotated_redeploy_failed one; the rotate_ok arm closes both" "$NR_RRF_A/$(sort "$D/issues_closed.log" 2>/dev/null | tr '\n' ' ')|$RC|$(nlog "$D/issues_created.log" .)" '11 |0|0/11 12 |0|0'

printf '\n=== C8. temp files, dispatch, allowlist, no-stream totals ===\n'
fresh; mapfile -t _e < <(a_env plan "$DEVK"); run_script apply "${_e[@]}"
eq "C8.1 the private temp dir is absent after a normal exit" "$(find "$D/rt" -mindepth 1 | wc -l | tr -d ' ')" '0'
fresh; touch_state plan_sleep
sed -i 's|^  plan)$|  plan) [[ -f "$S/plan_sleep" ]] \&\& sleep 30|' "$D/bin/terraform"
mapfile -t _e < <(a_env plan "$DEVK")
( env -i PATH="$D/bin:$PATH" HOME="$D" STUB="$D" TMPDIR="$D/rt" RUNNER_TEMP="$D/rt" KR_NOW="cat $D/state/now" KR_SLEEP="$D/bin/adv" KR_INFRA_DIR="$D/infra" GITHUB_OUTPUT="$D/gh_output" GITHUB_STEP_SUMMARY="$D/summary" GITHUB_RUN_ID=9001 GITHUB_RUN_ATTEMPT=1 GITHUB_REPOSITORY=acme/repo "${_e[@]}" bash "$RT/scripts/key-rotate.sh" apply >/dev/null 2>&1 & echo $! > "$D/pid"; wait ) &
for _i in $(seq 1 50); do [[ -s "$D/tf.log" ]] && grep -q '^plan' "$D/tf.log" && break; sleep 0.2; done
KILLED_DIR="$(find "$D/rt" -maxdepth 1 -mindepth 1 -type d | head -1)"
pkill -KILL -P "$(cat "$D/pid" 2>/dev/null || echo 0)" 2>/dev/null; kill -KILL "$(cat "$D/pid" 2>/dev/null || echo 0)" 2>/dev/null; wait 2>/dev/null
eq "C8.2 a killed run leaves its temp dir at mode 0700 (nothing world-readable on a shared runner)" "$(stat -c %a "$KILLED_DIR" 2>/dev/null)" '700'
fresh; run_script bogus
eq "C8.3 an unknown subcommand is a usage error (rc 64), never green" "$RC" '64'
fresh; run_script ""
eq "C8.3b no subcommand is a usage error (rc 64)" "$RC" '64'
fresh; run_script "redeploy bogus"
eq "C8.3c an unknown redeploy step is a usage error (rc 64)" "$RC" '64'
xt_rc() { env -i PATH="$PATH" HOME="$TMP" bash -x "$BODY" --print-contract >/dev/null 2>&1; echo $?; }
eq "C8.4 the script refuses to run under xtrace (it handles live credentials)" "$(xt_rc)" '78'
kr_out_probe() { env -i PATH="$PATH" GITHUB_OUTPUT="$TMP/ko.out" bash -c 'source "$1"; : > "$GITHUB_OUTPUT"; kr_out copyhash abc; kr_out verdict "a b"; kr_out verdict "$(printf "x%.0s" {1..80})"; kr_out verdict ok_1; kr_out go true
    for v in "$2" "$3"; do kr_out verdict "$v"; kr_out key "$v"; kr_out write_started "$v"; kr_out guard_epoch "$v"; kr_out mode "$v"; kr_out go "$v"; kr_out run_apply "$v"; done
    kr_out key not_a_key; kr_out mode rotate; kr_out key inngest_signing_key_dev; kr_out guard_epoch 1793620800; kr_out write_started true; kr_out write_started ""; kr_out verdict plan_ok; cat "$GITHUB_OUTPUT" | tr "\n" ";"' _ "${1:-$BODY}" "$S_HEX" "$S_B64"; }
eq "C8.5 the kr_out allowlist is per name: an unknown name, a verdict that is not a known token, a value with a space or over 64 characters, and a 64-hex or 43-char value under verdict/key/write_started/guard_epoch/mode/go/run_apply never reach GITHUB_OUTPUT; allowed pairs do" "$(kr_out_probe)" 'go=true;mode=rotate;key=inngest_signing_key_dev;guard_epoch=1793620800;write_started=true;write_started=;verdict=plan_ok;'
# the totals
sleep 0.2
SCAN_N="$(wc -l < "$TMP/scans.cnt" | tr -d ' ')"; RUN_N="$(wc -l < "$TMP/runs.cnt" | tr -d ' ')"
eq "C8.6 NO-STREAM: the number of stream scans equals the number of run_script calls ($RUN_N), so no run escaped the scanner" "$SCAN_N" "$RUN_N"
eq "C8.7b every run on a non-mutant tree is free of fake refusals (the strict gh, doppler and terraform fakes log each unmodelled call: a selector or argv regression cannot hide behind the script's 2>/dev/null)" "$(wc -l < "$TMP/refusals.seen" | tr -d ' ')" '0'
eq "C8.7 NO-STREAM: no run so far leaked a key-shaped string into stdout, stderr, the summary, a job output, an issue body, an annotation or an argv log" "$(wc -l < "$TMP/leaks.log" | tr -d ' ')" '0'
[[ "$(wc -c < "$STREAMS")" -gt 20000 && "$(grep -c 'key-rotate verdict=' "$STREAMS")" -gt 50 ]] && ok "C8.8 the scanner saw real traffic (floor: > 20 kB of streams and > 50 verdict lines)" || bad "C8.8 scanner floor: $(wc -c < "$STREAMS") bytes"

# ---------------------------------------------------------------------------------------------------------------------------
printf '\n=== C9. the reviewer gate, the vector restart leg and the PREVIOUS clear (egress, #11923/#11920) ===\n'

eq "C9.1 the approve job binds key-rotate-approval, holds no secrets and stamps approval_epoch" \
  "$(wq '.jobs.approve.environment')|$(wq '[.jobs.approve.steps[].env // {} | keys] | add')|$(wq '.jobs.approve.outputs.approval_epoch')" \
  'key-rotate-approval|[]|${{ steps.approve.outputs.approval_epoch }}'
eq "C9.1b apply needs approve; EFF_GUARD_EPOCH comes from the approval stamp for rotate (guard_epoch stays the plan fallback)" \
  "$(wqc '.jobs.apply.needs')|$(wq '.jobs.apply.steps[] | select(.id == "apply") | .env.EFF_GUARD_EPOCH')" \
  '["guard","approve"]|${{ needs.approve.outputs.approval_epoch || needs.guard.outputs.guard_epoch }}'

VEC_ENV=(EFF_MODE=rotate EFF_KEY=egress_audit_ingest_token WEB_HOST_PRIVATE_IPS=10.0.1.10,10.0.1.11 WEBHOOK_DEPLOY_SECRET=fx CF_ACCESS_CLIENT_ID=fx CF_ACCESS_CLIENT_SECRET=fx)
fresh; run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.2 the vector leg dispatches restart vector _ _ over the webhook and confirms every host on a fresh component=vector success frame" \
  "$RC|$(grep -c 'webhook restart-vector peers=10.0.1.10,10.0.1.11' "$D/webhook.log")" '0|1'
fresh; touch_state "vskip_10.0.1.11"; run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.3 a host that never reports a fresh frame keeps the leg non-green (the clear job never runs on this path)" \
  "$RC|$(grep -c 'PREVIOUS stays set' <<<"$OUT")" '1|1'
fresh; set_state post_rc 1; run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.3b a rejected webhook dispatch fails the leg" "$RC" '1'
fresh; set_state status_rc 503; run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.3c an unreadable baseline fails closed" "$RC" '1'
fresh; run_script "redeploy vector" "${VEC_ENV[@]/egress_audit_ingest_token/inngest_signing_key_dev}"
eq "C9.3d the vector leg refuses a non-egress key" "$RC|$(verdict_of)" '1|internal_error'

# #12299: the settle gate. A peer mid-deploy reports a running slot; the gate waits for a terminal frame on every host
# before the restart is dispatched (without the gate the fan-out loses the peer's flock and the leg times out red)
fresh; set_state vbusy_10.0.1.11 3; run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.7 a peer mid-deploy makes the settle gate wait (per-poll slot rows logged); the restart is dispatched only after every slot is terminal - no lock race" \
  "$RC|$(nlog "$D/webhook.log" 'lost the lock race')|$(nlog "$D/webhook.log" 'restart-vector')|$(grep -c '10.0.1.11 web-platform/running' <<<"$OUT")" '0|0|1|2'
fresh; set_state vbusy_10.0.1.11 2; set_state vbusyframe_10.0.1.11 '{"component":"vector","reason":"lock_contention","start_ts":1,"exit_code":1}'; run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.7b a transient vector/lock_contention slot is NON-terminal for the gate (exit_code 1 but the reason proves the lock is still held): the gate waits it out" \
  "$RC|$(grep -c '10.0.1.11 vector/lock_contention' <<<"$OUT")|$(nlog "$D/webhook.log" 'restart-vector')" '0|1|1'
fresh; set_state vbusy_10.0.1.11 2; set_state vbusyframe_10.0.1.11 '{"component":"vector","reason":"flush_count_running","start_ts":1,"exit_code":1}'; run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.7b2 a slot refused by an unflushed-work count proves a held lock too: the gate waits it out" \
  "$RC|$(grep -c '10.0.1.11 vector/flush_count_running' <<<"$OUT")|$(nlog "$D/webhook.log" 'restart-vector')" '0|1|1'
fresh; set_state vbusy_10.0.1.11 60; run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.7c a peer that never settles: the gate times out at 90 s, dumps the per-host table and dispatches nothing" \
  "$RC|$(nlog "$D/webhook.log" .)|$(grep -c 'Per-host table' <<<"$OUT")" '1|0|1'
fresh; touch_state "vskip_once_10.0.1.11"; run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.7d a peer that misses the first fan-out is caught by the single mid-window re-dispatch (idempotent try-restart)" \
  "$RC|$(nlog "$D/webhook.log" 'webhook restart-vector')" '0|2'

fresh; printf 'stale-previous-value' > "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS"; run_g clear a_env rotate egress_audit_ingest_token
eq "C9.4 the clear replaces PREVIOUS with the var default and verifies it reads empty" \
  "$RC|$(verdict_of)|$(cat "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS")|$(tfapplied)" '0|rotate_ok||1'
fresh; printf 'stale-previous-value' > "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS"; touch_state apply_noeffect; run_g clear a_env rotate egress_audit_ingest_token
eq "C9.4b a clear that leaves PREVIOUS populated reports previous_not_cleared" \
  "$RC|$(verdict_of)|$(cat "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS")" '1|previous_not_cleared|stale-previous-value'
fresh; run_g clear a_env rotate inngest_signing_key_dev
eq "C9.4c the clear refuses a non-egress key" "$RC|$(verdict_of)" '1|internal_error'

# #12299: the doppler-run stub injects a stale TF_VAR_egress_audit_ingest_token_previous for every unset call (the live
# prd_terraform config carries such a copy). The clear's shadow export closes the slot before the first value-bearing
# call, so only the pre-export init logs an injection and the -replace create writes the emptied var.
fresh; set_state copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS stale-previous-value; run_g clear a_env rotate egress_audit_ingest_token
eq "C9.4d the clear env carries the emptied TF_VAR (the kk_egress_previous_feed precedent): the stale prd_terraform tf-var injection fires only at the pre-export init, never at plan, show or apply, and PREVIOUS reads back empty" \
  "$RC|$(verdict_of)|$(cat "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS")|$(nlog "$D/injected.log" .)" '0|rotate_ok||1'

fresh; run_g apply a_env rotate egress_audit_ingest_token
CUR="$(cat "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN")"; PRV="$(cat "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS")"
eq "C9.5 apply-A: CURRENT is new and PREVIOUS carries the old CURRENT" \
  "$([[ "$CUR" != "${OLD_PFX}-soleur-prd-EGRESS_AUDIT_INGEST_TOKEN" ]] && echo new)|$PRV" "new|${OLD_PFX}-soleur-prd-EGRESS_AUDIT_INGEST_TOKEN"
# the post-apply PREVIOUS verify (P2-3): apply-A staged nothing or the wrong value -> previous_not_staged, apply still counted done
fresh; touch_state "apply_skip_doppler_secret.egress_audit_ingest_token_previous"; run_g apply a_env rotate egress_audit_ingest_token
eq "C9.5d an apply that leaves PREVIOUS empty reports previous_not_staged (the old token is accepted nowhere - the lossy direction), not a green apply" \
  "$RC|$(verdict_of)|$(tfapplied)|$(grep -c 'accepted nowhere' <<<"$OUT")" '1|previous_not_staged|1|2'
fresh; printf 'stale-previous-value' > "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS"; touch_state "apply_skip_doppler_secret.egress_audit_ingest_token_previous"; run_g apply a_env rotate egress_audit_ingest_token
eq "C9.5e an apply that leaves a STALE value in PREVIOUS (not the staged old CURRENT) reports previous_not_staged" \
  "$RC|$(verdict_of)" '1|previous_not_staged'
fresh; touch_state "apply_skip_doppler_secret.egress_audit_ingest_token_previous" "get_rc_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS"; set_state "get_rc_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS" 1; run_g apply a_env rotate egress_audit_ingest_token
eq "C9.5f an unreadable PREVIOUS read-back is post_hash_unreadable (the value is unknown, not unstaged)" \
  "$RC|$(verdict_of)" '1|post_hash_unreadable'
fresh; run_g notify n_env egress_audit_ingest_token rotate failure true previous_not_staged skipped ""
eq "C9.5g notify on a failed apply with verdict previous_not_staged files the action-required issue" \
  "$RC|$(cut -d'|' -f1 "$D/issues_created.log" 2>/dev/null | grep -c previous_not_staged)" '0|1'
run_script "redeploy vector" "${VEC_ENV[@]}"
eq "C9.5b the vector leg confirms every host after the redeploy" "$RC" '0'
run_g clear a_env rotate egress_audit_ingest_token
eq "C9.5c the clear empties PREVIOUS and reports rotate_ok" \
  "$RC|$(verdict_of)|$(cat "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS")" '0|rotate_ok|'
fresh; run_g notify n_env egress_audit_ingest_token rotate success true "" success vector_restarted EFF_RESULT_CLEAR=success EFF_CLEAR_VERDICT=rotate_ok
eq "C9.6 notify on the green egress sequence closes earlier issues and files none" \
  "$RC|$(nlog "$D/issues_created.log" .)|$(nlog "$D/issues_closed.log" .)" '0|0|0'
fresh; run_g notify n_env egress_audit_ingest_token rotate success true "" success vector_restarted EFF_RESULT_CLEAR=failure EFF_CLEAR_VERDICT=previous_not_cleared
eq "C9.6b notify on a failed clear files previous_not_cleared" "$RC|$(cut -d'|' -f1 "$D/issues_created.log" 2>/dev/null | grep -c previous_not_cleared)" '0|1'
fresh; run_g notify n_env egress_audit_ingest_token rotate success true "" failure rotated_redeploy_failed EFF_RESULT_CLEAR=skipped
eq "C9.6c notify on a failed vector leg files rotated_redeploy_failed" "$RC|$(cut -d'|' -f1 "$D/issues_created.log" 2>/dev/null | grep -c rotated_redeploy_failed)" '0|1'
fresh; run_g notify n_env egress_audit_ingest_token rotate success true "" success vector_restarted EFF_RESULT_CLEAR=cancelled EFF_CLEAR_VERDICT=
eq "C9.6d notify on a CANCELLED clear with no verdict files job_cancelled and exits 0 (the cancelled clear is the upstream red, F3 does not fire)" "$RC|$(cut -d'|' -f1 "$D/issues_created.log" 2>/dev/null | sed 's/ $//' | tr '\n' ';')" '0|key-rotate egress_audit_ingest_token job_cancelled (run 9001);'

printf '\n=== D. mutations: each guard is removed in a COPY; the scenario that depends on it must change ===\n'
# scenario(script_path -> RT tree): run once against the REAL tree (expect the literal "stops" outcome) and once against a mutated
# COPY made by a landing-checked edit (exactly-once anchor, bash -n, inside the target function); the mutant's outcome is a literal too, so
# a syntax-broken or crashing mutant (an rc-only change) cannot read as caught.
mt() { # name target(body|sib) anchor replacement [func] -> MT_TREE (empty on a failed landing)
  local n="$1" tgt="$2" a="$3" r="$4" f="${5:-}" src="${BASE_BODY:-$BODY}"
  mkdir -p "$TMP/m"; MT_TREE=""
  if [[ "$tgt" == body ]]; then mut_ok "$TMP/m/$n.body" "$src" "$a" "$r" "$f" || return 1; mk_tree "$TMP/mt-$n" "$TMP/m/$n.body"
  else mut_ok "$TMP/m/$n.sib" "${BASE_SIB:-$SIB}" "$a" "$r" "$f" || return 1; mk_tree "$TMP/mt-$n" "${BASE_BODY:-}" "$TMP/m/$n.sib"; fi
  MT_TREE="$TMP/mt-$n"
}
mrow() { # id desc scenario-words want_real want_mut   (uses MT_TREE; skipped when the mutation did not land)
  local id="$1" desc="$2" scen="$3" wr="$4" wm="$5" real mut
  [[ -n "$MT_TREE" ]] || { bad "$id $desc" "mutation did not land"; return; }
  real="$(RT="$RT_REAL"; $scen)"; mut="$(RT="$MT_TREE"; $scen)"
  if [[ "$real" == "$wr" && "$mut" == "$wm" ]]; then ok "$id $desc (stops: '$real'; mutant proceeds: '$mut')"; else bad "$id $desc" "real='$real' want='$wr' | mutant='$mut' want='$wm'"; fi
}
ctl_mrow() { MT_TREE="$RT_REAL"; mrow CTL "ctl" "echo real" "other" "mut"; }   # real != the expected literal
ctl_report "mrow()" "$(ctl_moves_fail ctl_mrow)"
ctl_mrow_m() { MT_TREE="$RT_REAL"; mrow CTL2 "ctl" "echo real" "real" "mut"; }   # the real side matches, the mutant side does NOT proceed as the row demands
ctl_report "mrow() with a mutant that does not proceed" "$(ctl_moves_fail ctl_mrow_m)"
M() { # id desc scen target want_real want_mut anchor repl [func]
  mt "m$((++MUT_N))" "$4" "$7" "$8" "${9:-}" && mrow "$1" "$2" "$3" "$5" "$6"
}
MUT_N=0
# V4: the two clauses the other controls leave unguarded. guard_row's `go == false` and gate_row's `-z write_started` each get a tree that gets
# the VERDICT right but breaks only that clause (go=true on a refusal; a write_started marker on a refusal), built outside the subshell.
mt ctlgo body $'  kr_out go false\n  kk_chk_ref || return 1' $'  kr_out go true\n  kk_chk_ref || return 1' kk_cmd_guard; RT_CTL_GO="$MT_TREE"
mt ctlws body $'  kk_pre_state || return 1\n  [[ "$key" == egress_audit_ingest_token ]] && { kk_egress_previous_feed || return 1; }\n  kk_gate_plan "$key" p || return 1\n' $'  kk_pre_state || return 1\n  [[ "$key" == egress_audit_ingest_token ]] && { kk_egress_previous_feed || return 1; }\n  kr_out write_started true\n  kk_gate_plan "$key" p || return 1\n' kk_cmd_apply; RT_CTL_WS="$MT_TREE"
ctl_guard_row_go() { RT="$RT_CTL_GO"; fresh; guard_row CTL4 "ctl" confirm_mismatch "$DEVK" INPUT_CONFIRM=; }   # right verdict, but go=true on the refusal
ctl_gate_row_ws() { RT="$RT_CTL_WS"; gate_row CTL4 "ctl" plan_gate_refused "$DEVK" st_extra; }   # right verdict, but a write_started marker on the refusal
ctl_report "guard_row() with go=true on a refusal" "$(ctl_moves_fail ctl_guard_row_go)"
ctl_report "gate_row() with a write_started marker on a refusal" "$(ctl_moves_fail ctl_gate_row_ws)"
v() { local x; x="$(verdict_of)"; printf '%s' "${x:-rc$RC}"; }
a_out() { local x; x="$(verdict_of)"; if [[ "$(tfapplied)" -gt 0 ]]; then printf 'applied%s' "${x:+:$x}"; else printf '%s' "${x:-rc$RC}"; fi; }
st_none() { :; }
sc_guard() { local k="$1"; shift; fresh; mapfile -t _b < <(g_rotate "$k"); run_script guard "${_b[@]}" "$@"; v; }
sc_guard_plan() { local k="$1"; shift; fresh; mapfile -t _b < <(g_plan "$k"); run_script guard "${_b[@]}" "$@"; v; }
sc_confirm() { case "$1" in
  ok) sc_guard "$DEVK" ;; lower) sc_guard "$DEVK" "INPUT_CONFIRM=rotate-$DEVK-$TODAY" ;; suffix) sc_guard "$DEVK" "INPUT_CONFIRM=ROTATE-$(UPPER "$DEVK")-$TODAY-X" ;;
  newline) sc_guard "$DEVK" "INPUT_CONFIRM=ROTATE-$(UPPER "$DEVK")-$TODAY"$'\n' ;; date) sc_guard "$DEVK" "INPUT_CONFIRM=ROTATE-$(UPPER "$DEVK")-2001-01-01" ;;
  other) sc_guard "$DEVK" "INPUT_CONFIRM=ROTATE-$(UPPER inngest_signing_key_dev)-$TODAY" ;; esac; }
sc_actor() { local a="$1"; [[ "$a" == BOT ]] && a='x[bot]'; [[ "$a" == EMPTY ]] && a=''; sc_guard "$DEVK" "GITHUB_ACTOR=$a" "GITHUB_TRIGGERING_ACTOR=$a"; }
sc_apply() { local k="$1" setup="$2"; shift 2; fresh; "$setup"; mapfile -t _e < <(a_env rotate "$k"); run_script apply "${_e[@]}" "$@"; a_out; }
sc_guard_unprot() { local k="$1"; fresh; set_state env_protection.json '{"protection_rules":[]}'; mapfile -t _b < <(g_rotate "$k"); run_script guard "${_b[@]}"; v; }
sc_apply_unprot() { local k="$1"; fresh; set_state env_protection.json '{"protection_rules":[]}'; mapfile -t _e < <(a_env rotate "$k"); run_script apply "${_e[@]}"; a_out; }
sc_would_unprot() { local k="$1"; fresh; set_state env_protection.json '{"protection_rules":[]}'; mapfile -t _e < <(a_env plan "$k"); run_script apply "${_e[@]}"; grep -o 'rotate_would_refuse=[a-z_]*' <<<"$OUT" | head -1; }
sc_apply_tf() { sc_apply "$@"; printf ':tf%s' "$(nlog "$D/tf.log" '^terraform ')"; }
sc_obs() { fresh; mapfile -t _e < <(a_env rotate "$DEVK"); run_script apply "${_e[@]}"; grep -o 'proj=[0-9]' "$D/apply_obs.log" | head -1; }
sc_redeploy_recheck() { fresh; mapfile -t _e < <(r_env "$1"); [[ -n "${2:-}" && "$2" != NONE ]] && set_state now "$(at "$2")"; run_script "redeploy recheck" "${_e[@]}" "${@:3}"; [[ "$RC" == 0 ]] && printf passed || printf '%s' "$(v)"; }
sc_kb_unit() { env -i PATH="$PATH" bash -c 'source "$1"; KR_NOW="echo $2"; kk_chk_kb_window "$3" >/dev/null 2>&1; echo $?' _ "$RT/scripts/key-rotate.sh" "$(at "$1")" "$2"; }
sc_main() { fresh; run_script "$1"; printf 'rc%s' "$RC"; }
sc_ptr() { fresh; run_script "${1:-guard}" "${@:2}"; printf 'rc%s' "$RC"; }
st_late_run() { set_state late_after_web-platform-release.yml_in_progress 1; }
st_kb_walker_late() { set_state now "$(at 04:00:00)"; set_state late_after_kb-drift-walker.yml_in_progress 1; }
st_plan_adv() { set_state plan_adv 3601; }
st_plan_adv_short() { set_state plan_adv 20; }
st_plan_adv_budget() { set_state plan_adv $((APPLY_STEP_S - APPLY_BOUND_S - APPLY_MARGIN_S + 1)); }
st_kb_plan_adv() { set_state now "$(at 00:44:30)"; set_state plan_adv 1250; }   # accepted at the start (8100 s ends 02:59:30), refused before the write (1250 s later + 6900 s reaches 03:00:20)
st_kb_0250() { set_state now "$(at 02:50:00)"; }
st_earlier() { printf '%s' '[{"databaseId":8000}]' > "$D/state/runs_key-rotate.yml_queued.json"; }
st_walker_now() { set_state now "$(at 04:00:00)"; printf '%s' '[{"databaseId":5}]' > "$D/state/runs_kb-drift-walker.yml_in_progress.json"; }

# --- Guard 1: the gate (mutants are cut from the LIFTED copy: the three approval-gated keys reach the apply on that tree, see run_script)
BASE_BODY="$LIFT_BODY"; BASE_SIB=""
GATE_ANCH='  if jq -e --argjson want "$want" "$KK_GATE_JQ" "$proj" >/dev/null 2>&1; then return 0; fi'
M D1.1a "gate_true bypass (the gate always passes): a plan touching only one kb_drift copy is applied" "sc_apply $KB st_drop" body "plan_gate_refused" "applied" "$GATE_ANCH" '  return 0' kk_gate
M D1.1b "gate_true bypass: an extra hcloud_server address is applied" "sc_apply $KB st_extra" body "plan_gate_refused" "applied" "$GATE_ANCH" '  return 0' kk_gate
M D1.1c "gate_true bypass: an EMPTY plan is applied" "sc_apply $KB st_empty" body "plan_gate_refused" "applied" "$GATE_ANCH" '  return 0' kk_gate
M D1.1d "gate_true bypass: a wrong action array is applied" "sc_apply $KB st_wrong" body "plan_gate_refused" "applied" "$GATE_ANCH" '  return 0' kk_gate
M D1.2a "jq clause: drop the exact-action clause" "sc_apply $KB st_wrong" body "plan_gate_refused" "applied" '($x.actions == $r.actions' '(true'
M D1.2b "jq clause: drop the change-count clause (duplicate row)" "sc_apply $KB st_dup" body "plan_gate_refused" "applied" '$w > 0 and $n == $w' '$w > 0'
M D1.2c "jq clause: drop the address-set equality clause (right count, wrong set)" "sc_apply $KB st_set" body "plan_gate_refused" "applied" $'  and ((map(.address) | unique) == ($want | map(.address) | unique))\n' ''
M D1.2d "jq clause: drop the before == null recovery condition" "sc_apply $DEVK st_nonnull" body "plan_gate_refused" "applied:rotate_ok_no_redeploy" $'or ($r.recover and $x.actions == ["create"] and $x.before_null == true' 'or ($r.recover and $x.actions == ["create"]'
M D1.3a "jq clause: drop the action_reason == replace_by_request clause (a tainted replace)" "sc_apply $DEVK st_taint" body "replace_not_requested" "applied:rotate_ok_no_redeploy" '(if $r.replace then $x.action_reason == "replace_by_request" else true end)' 'true'
M D1.3b "jq clause: drop the after_unknown.value clause (a secret row that would not change)" "sc_apply $DEVK st_nounk" body "plan_gate_refused" "applied:rotate_ok_no_redeploy" $'and (if $r.recovery then $x.after_unknown_value == true else true end))\n        or ($r.recover' $'and true)\n        or ($r.recover'
M D1.4a "recovery flag: a bare create on the random_id row with a PRESENT paired copy is accepted" "sc_apply $DEVK st_abs_a" body "plan_gate_refused" "applied:rotate_ok_no_redeploy" 'recover: (if .recovery then ($absent[.address] // false) else ($all or $tgt) end)' 'recover: true'
M D1.4b "recovery flag: a bare create on a secret row whose own copy is PRESENT is accepted" "sc_apply $DEVK st_bare_b" body "plan_gate_refused" "applied:rotate_ok_no_redeploy" 'recover: (if .recovery then ($absent[.address] // false) else ($all or $tgt) end)' 'recover: true'
st_all_absent() { rm -f "$D/state/copy_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET"; touch_state "state_absent_random_id.$DEVK"; }
MT_TREE=""; eq "D1.4c must-PASS arm: with EVERY paired copy absent the same bare creates are accepted on the REAL script" "$(RT="$RT_REAL"; sc_apply "$DEVK" st_all_absent)" 'applied:rotate_ok_no_redeploy'
M D1.5a "delete the -replace flag generation: a dev (ignore_changes) key plans no change" "sc_apply $DEVK st_none" body "applied:rotate_ok_no_redeploy" "plan_gate_refused" '  mapfile -t repls < <(kr_gate_replaces A "$key"; kr_gate_replaces B "$key")' '  repls=()' kk_gate_plan
M D1.5b "delete the -replace flag generation: a kb_drift plan changes nothing" "sc_apply $KB st_none" body "applied" "plan_gate_refused" '  mapfile -t repls < <(kr_gate_replaces A "$key"; kr_gate_replaces B "$key")' '  repls=()' kk_gate_plan
proj_keys_of() { code_only "$1" | sed -n "/^KK_PROJECT_JQ=/,/}]'\$/p" | grep -oE '\{address.*\}\]' | grep -oE '[a-z_]+:' | tr -d ':' | tr '\n' ' ' | sed 's/ $//'; }
mt m_proj body 'before_null: (.change.before == null),' 'before_null: (.change.before == null), before: .change.before,' && eq "D1.6 weakening the projection (keeping a before value) breaks the pinned field list" "$(proj_keys_of "$TMP/m/m_proj.body")" "address actions action_reason before_null before after_unknown_value"
eq "D1.6b the pinned field list on the real script is the literal five" "$(proj_keys_of "$BODY")" "$PROJECTED_FIELDS"
# harness rows for Guard 1 live in C4 (invalid JSON, empty projection, reverse-order must-pass)

# --- Guard 2: no stream reaches a log
SIB_REDIRECT='> "$KR_TMP/tf-${name}.out" 2> "$KR_TMP/tf-${name}.err" ) || rc=$?'
sc_sentinels() { # count of sentinel CLASSES visible in the combined streams of a plan run (the scanner's eyes)
  SCAN_ASSERT=0; fresh; mapfile -t _e < <(a_env plan "$DEVK"); run_script apply "${_e[@]}"
  local n=0 s; for s in "$S_B64" "$S_HEX" "$S_SIGN" "$(printf 'x' | SHA256_OF)" "$S_STD" "$S_TOKV"; do grep -qF -- "$s" <<<"$ALL" && n=$((n + 1)); done
  printf 'classes=%s' "$n"
}
BASE_BODY=""; BASE_SIB=""
M D2.1 "the kr_tf redirect replaced by a pass-through (the control run): every sentinel class appears in the captured streams" "sc_sentinels" sib "classes=0" "classes=6" "$SIB_REDIRECT" ') || rc=$?' kr_tf
tf_cmds_of() { code_only "$1" | grep -Ec '(^|[^_a-zA-Z-])terraform[[:space:]]+(init|plan|apply|show|state|output|refresh|destroy|import|console)'; }
mt m_tfcall body '  want="$(kk_want "$key")" || {' $'  terraform plan >/dev/null 2>&1\n  want="$(kk_want "$key")" || {' && eq "D2.2 a bare terraform plan added to the script is seen by the single-call-site check" "$(tf_cmds_of "$BODY")|$(tf_cmds_of "$TMP/m/m_tfcall.body")" '0|1'
mt m_never body 'kr_post_write_failure copies_differ "copies_equal=false after the apply"' 'kr_post_write_failure value_unchanged "copies_equal=false after the apply"' && eq "D2.2b B24 can fail: with the only copies_differ emission replaced the token has no emitting call site (a token inside the KR_VERDICT_TOKENS array or a kk_state_row label does not count)" "$(never_of "$(code_only "$BODY")")|$(never_of "$(code_only "$TMP/m/m_never.body")")" "|copies_differ "
eq "D2.3 (workflow) a run: terraform plan step and an upload-artifact step are seen: A39-A41 above (control rows)" "$(tf_hits_in_runs "$TMP/wfv-tf_plan.json")|$(jq -r '[.jobs[].steps[] | (.uses // "") | select(startswith("actions/upload-artifact"))] | length' "$TMP/wfv-upload.json")" '1|1'
sc_issue_leak() { SCAN_ASSERT=0; fresh; mapfile -t _e < <(n_env "$DEVK" rotate failure true apply_failed skipped ""); run_script notify "${_e[@]}" "EFF_DETAIL=$S_HEX"; printf 'hits=%s' "$LAST_HITS"; }
M D2.4 "the issue body includes an unscrubbed detail: the sentinel scan over the issue body copy sees it" "sc_issue_leak" body "hits=0" "hits=1" $'  body="${GITHUB_SERVER_URL:-https://github.com}/${repo}/actions/runs/${run}"$\'\\n\\n\'"verdict=${1}"$\'\\n\\n\'"${2}"$\'\\n\'' $'  body="${GITHUB_SERVER_URL:-https://github.com}/${repo}/actions/runs/${run}"$\'\\n\\n\'"verdict=${1}"$\'\\n\\n\'"${2}"$\'\\n\'"${EFF_DETAIL:-}"' kr_file_issue
: > "$TMP/empty-streams.txt"
floor_ok() { [[ "$(wc -c < "$1")" -gt 20000 && "$(grep -c 'key-rotate verdict=' "$1")" -gt 50 ]]; }
floor_ok "$STREAMS" && ! floor_ok "$TMP/empty-streams.txt" && ok "D2.5 the scanner floor is red on an empty capture directory and green on the real one (a scanner pointed at nothing cannot pass)" || bad "D2.5 scanner floor"

# --- Guard 3: the refusal ladder precedes every write
BASE_BODY=""; BASE_SIB=""
CONFIRM_ANCH='  [[ "${INPUT_CONFIRM:-}" == "$want" ]] && return 0'
M D3.1a "remove the confirm check: a wrong date is accepted" "sc_confirm date" body confirm_mismatch guard_ok $'    kk_check confirm_ok kr_chk_confirm || return 1\n' ''
M D3.1b "remove the confirm check: a confirm typed for another key is accepted" "sc_confirm other" body confirm_mismatch guard_ok $'    kk_check confirm_ok kr_chk_confirm || return 1\n' ''
M D3.1c "confirm compared as a glob prefix: a trailing suffix is accepted" "sc_confirm suffix" body confirm_mismatch guard_ok "$CONFIRM_ANCH" '  [[ "${INPUT_CONFIRM:-}" == "$want"* ]] && return 0' kr_chk_confirm
M D3.1d "nocasematch: a lower-case confirm is accepted" "sc_confirm lower" body confirm_mismatch guard_ok "$CONFIRM_ANCH" $'  shopt -s nocasematch\n  [[ "${INPUT_CONFIRM:-}" == "$want" ]] && return 0' kr_chk_confirm
M D3.1e "a command-substitution compare strips the trailing newline: a confirm with a trailing newline is accepted" "sc_confirm newline" body confirm_mismatch guard_ok "$CONFIRM_ANCH" $'  [[ "$(printf \'%s\' "${INPUT_CONFIRM:-}")" == "$want" ]] && return 0' kr_chk_confirm
eq "D3.1f must-PASS: the correct confirm, exactly as typed, is accepted on the real script" "$(RT="$RT_REAL"; sc_confirm ok)" 'guard_ok'
sc_attempt_guard() { local a="$1"; [[ "$a" == EMPTY ]] && a=''; sc_guard "$DEVK" "GITHUB_RUN_ATTEMPT=$a"; }
M D3.2a "remove the run_attempt check from the guard" "sc_attempt_guard 2" body rerun_refused guard_ok $'    kk_check run_attempt_is_1 kr_chk_attempt || return 1\n' ''
sc_attempt_apply() { sc_apply_tf "$DEVK" st_none "GITHUB_RUN_ATTEMPT=${1:-2}"; }
M D3.2b "remove the run_attempt check from apply (a re-run would bypass the owner's go)" "sc_attempt_apply 2" body "rerun_refused:tf0" "applied:rotate_ok_no_redeploy:tf4" $'kk_require_attempt() {\n  kr_chk_attempt && return 0' $'kk_require_attempt() {\n  return 0'
M D3.2c "remove the run_attempt check from the redeploy re-checks" "sc_redeploy_recheck $DEVK NONE GITHUB_RUN_ATTEMPT=2" body rotated_redeploy_failed passed '  if ! kr_chk_attempt; then kk_redeploy_refuse "$KR_CHECK_TOKEN" "$KR_CHECK_DETAIL"; return 1; fi' ''
M D3.2d "the sourced attempt check defaults an unset attempt to 1" "sc_attempt_guard EMPTY" sib rerun_refused guard_ok '"${GITHUB_RUN_ATTEMPT:-}" == 1 ]] && return 0;' '"${GITHUB_RUN_ATTEMPT:-1}" == 1 ]] && return 0;'
M D3.2e "the sourced attempt check is a glob (1*): attempt 10 passes" "sc_attempt_guard 10" sib rerun_refused guard_ok '"${GITHUB_RUN_ATTEMPT:-}" == 1 ]] && return 0;' '"${GITHUB_RUN_ATTEMPT:-}" == 1* ]] && return 0;'
M D3.3a "remove the quiet_window check" "sc_guard $DEVK INPUT_QUIET_WINDOW=false" body quiet_window_missing guard_ok $'    kk_check quiet_window_attested kr_chk_quiet || return 1\n' ''
M D3.3b "remove the [bot] check: x[bot] is no longer refused as a bot" "sc_actor BOT" body actor_refused actor_not_owner '    if [[ -z "$a" || "$a" == *"[bot]" ]]; then' '    if [[ -z "$a" ]]; then'
M D3.3c "an unquoted *[bot] glob refuses any login ending in b, o or t as a bot" "sc_actor Scot" body actor_not_owner actor_refused '    if [[ -z "$a" || "$a" == *"[bot]" ]]; then' '    if [[ -z "$a" || "$a" == *[bot] ]]; then'
M D3.3d "remove the empty-actor check" "sc_actor EMPTY" body actor_refused actor_not_owner '    if [[ -z "$a" || "$a" == *"[bot]" ]]; then' '    if [[ "$a" == *"[bot]" ]]; then'
M D3.3e "remove actor_not_owner: an actor outside the allowlist is accepted" "sc_actor Scot" body actor_not_owner guard_ok '    if [[ "$ok" != 0 ]]; then kr_refuse actor_not_owner' '    if [[ "$ok" != 0 && 1 == 0 ]]; then kr_refuse actor_not_owner'
sc_ref() { sc_guard "$DEVK" GITHUB_REF=refs/heads/feature INPUT_MODE=apply; }
M D3.4a "remove ref_refused from the guard: another rung answers first" "sc_ref" body ref_refused inputs_invalid $'  kr_out go false\n  kk_chk_ref || return 1\n' $'  kr_out go false\n'
sc_pre_ref() { fresh; run_script precondition GITHUB_REF=refs/heads/feature; v; }
M D3.4b "remove ref_refused from the precondition step" "sc_pre_ref" body ref_refused rc0 $'  kr_out redaction_ok false\n  kk_chk_ref || return 1\n' $'  kr_out redaction_ok false\n'
M D3.5a "remove the approval-environment live verify from the guard: an unprotected env proceeds" "sc_guard_unprot egress_audit_ingest_token" body approval_environment_unprotected guard_ok $'    kk_check approval_environment_bound kk_chk_approval || return 1\n' ''
M D3.5b "remove the approval rung from apply (an unprotected env proceeds to the write)" "sc_apply_unprot inngest_manual_trigger_secret_prd" body approval_environment_unprotected applied $'    kk_chk_approval "$key" || { kr_refuse "$KR_CHECK_TOKEN" "${KR_CHECK_DETAIL}; nothing was written"; return 1; }\n' ''
BASE_BODY="$LIFT_BODY"
sc_webhook_ready() { RT="${RT_X:-$RT}"; sc_guard github_webhook_secret INPUT_WEBHOOK_PATCH_READY=false; }
mt mw body $'    kk_check webhook_patch_ready kk_chk_webhook_ready || return 1\n' '' && { real="$(RT="$RT_LIFT"; sc_webhook_ready)"; mut="$(RT="$MT_TREE"; sc_webhook_ready)"; [[ "$real" == webhook_patch_not_ready && "$mut" == guard_ok ]] && ok "D3.5c remove webhook_patch_not_ready (lifted tree): the webhook rotate proceeds without the attestation" || bad "D3.5c webhook_patch_ready" "real='$real' mut='$mut'"; }
st_owner_open() { printf '%s' '[{"title":"key-rotate github_webhook_secret owner_step_pending (run 8123)"}]' > "$D/state/issues_owner.json"; }
sc_owner_open() { fresh; st_owner_open; mapfile -t _b < <(g_rotate github_webhook_secret); run_script guard "${_b[@]}"; v; }
sc_label_missing() { fresh; printf '%s' '[{"name":"action-required"}]' > "$D/state/labels.json"; mapfile -t _b < <(g_rotate github_webhook_secret); run_script guard "${_b[@]}"; v; }
real="$(RT="$RT_LIFT"; sc_owner_open)|$(RT="$RT_LIFT"; sc_label_missing)"
eq "D3.9-pre (lifted tree) the owner_step_open scenarios stop" "$real" 'owner_step_open|owner_step_open'
mt mo body $'  [[ "$key" == github_webhook_secret || "$key" == customer_github_webhook_secret ]] && { kk_check owner_step_clear kk_chk_owner_step || { kk_guard_report; return 1; }; }\n' '' && { real="$(RT="$RT_LIFT"; sc_owner_open)"; mut="$(RT="$MT_TREE"; sc_owner_open)"; [[ "$real" == owner_step_open && "$mut" == guard_ok ]] && ok "D3.9a delete owner_step_open: a github rotate with the owner step open proceeds" || bad "D3.9a owner_step_open" "real='$real' mut='$mut'"; }
mt ml body $'  if ! jq -e \'any(.[]; .name == "owner_step_pending")\' <<<"$labels" >/dev/null 2>&1; then' '  if false; then' && { real="$(RT="$RT_LIFT"; sc_label_missing)"; mut="$(RT="$MT_TREE"; sc_label_missing)"; [[ "$real" == owner_step_open && "$mut" == guard_ok ]] && ok "D3.9b delete the label-exists check: a missing label proceeds" || bad "D3.9b label" "real='$real' mut='$mut'"; }
BASE_BODY=""
BASE_BODY="$LIFT_BODY"
M D3.6a "an unknown subcommand falls through to success (the '0 checked and green' mutant)" "sc_main bogus" body rc64 rc0 $'    *) printf \'usage: %s --print-contract|precondition|guard|apply|redeploy recheck|track|vector|verdict|clear|notify\\n\' "${0##*/}" >&2; return 64 ;;' '    *) return 0 ;;' main
M D3.6b "an empty mode is accepted (rotate-only checks are skipped as if it were plan)" "sc_guard $DEVK INPUT_MODE=" body inputs_invalid guard_ok '  case "${1:-}" in plan|rotate) ;; *) kr_refuse inputs_invalid "mode must be plan or rotate"; return 1 ;; esac' '  case "${1:-}" in plan|rotate) ;; *) ;; esac' kk_valid_inputs
# reorder: the gate AFTER the apply, observed inside the window
M D3.7a "REORDER: the gate runs after the apply (the stub apply observes whether the projection existed)" "sc_obs" body "proj=1" "proj=0" $'  kk_gate_plan "$key" p || return 1\n  if [[ "$mode" == plan ]]; then' $'  if [[ "$mode" == plan ]]; then'
M D3.7b "REORDER: the final pre-apply re-check runs AFTER the apply (the late run is only seen when it is too late)" "sc_apply $DEVK st_late_run" body run_in_flight "applied:run_in_flight" $'  kk_chk_stale || { kk_tf_clean; return 1; }\n  kk_recheck "$key" "$KK_KB_BUDGET_PREAPPLY_S" || { kk_tf_clean; kr_refuse "$KR_CHECK_TOKEN" "${KR_CHECK_DETAIL}; nothing was written"; return 1; }\n  kk_chk_apply_budget || { kk_tf_clean; return 1; }\n  kr_out write_started true\n  KR_TF_T="$KR_TF_APPLY_S" kr_tf apply apply -no-color -input=false "$KR_TMP/tfplan-p" || rc=$?\n' $'  kk_chk_apply_budget || { kk_tf_clean; return 1; }\n  kr_out write_started true\n  KR_TF_T="$KR_TF_APPLY_S" kr_tf apply apply -no-color -input=false "$KR_TMP/tfplan-p" || rc=$?\n  kk_chk_stale || { kk_tf_clean; return 1; }\n  kk_recheck "$key" "$KK_KB_BUDGET_PREAPPLY_S" || { kk_tf_clean; kr_refuse "$KR_CHECK_TOKEN" "${KR_CHECK_DETAIL}; nothing was written"; return 1; }\n'
# re-checks deleted one at a time
sc_stale_start() { sc_apply_tf "$DEVK" st_none EFF_GUARD_EPOCH=$((NOW0 - 3601)); }
M D3.8a "delete authorization_stale at the start of apply (the pre-apply check still refuses, but only after init and two plans)" "sc_stale_start" body "authorization_stale:tf0" "authorization_stale:tf3" $'    kk_chk_stale || return 1\n    kk_recheck "$key" "$KK_KB_BUDGET_APPLY_S"' $'    kk_recheck "$key" "$KK_KB_BUDGET_APPLY_S"'
# the go goes stale during a SHORT plan (20 s) so the pre-write time budget (R3) is not what refuses
M D3.8b "delete authorization_stale before the apply (the go goes stale during the plan)" "sc_apply $DEVK st_plan_adv_short EFF_GUARD_EPOCH=$((NOW0 - 3590))" body authorization_stale "applied:rotate_ok_no_redeploy" $'  kk_chk_stale || { kk_tf_clean; return 1; }\n  kk_recheck "$key" "$KK_KB_BUDGET_PREAPPLY_S"' $'  kk_recheck "$key" "$KK_KB_BUDGET_PREAPPLY_S"'
M D3.8k "delete the pre-write time budget (R3): a plan that took 1261 s of the 2400 s step is applied" "sc_apply $DEVK st_plan_adv_budget" body authorization_stale "applied:rotate_ok_no_redeploy" $'  kk_chk_apply_budget || { kk_tf_clean; return 1; }\n' ''
M D3.8c "delete the in-flight/kb re-check before the apply (a release run appears during the plan)" "sc_apply $DEVK st_late_run" body run_in_flight "applied:rotate_ok_no_redeploy" $'  kk_recheck "$key" "$KK_KB_BUDGET_PREAPPLY_S" || { kk_tf_clean; kr_refuse "$KR_CHECK_TOKEN" "${KR_CHECK_DETAIL}; nothing was written"; return 1; }\n' ''
M D3.8d "delete the kb_drift window re-check before the apply (the plan took an hour)" "sc_apply $KB st_kb_plan_adv EFF_GUARD_EPOCH=$(at 00:44:30)" body kb_drift_cron_window "applied" $'  kk_recheck "$key" "$KK_KB_BUDGET_PREAPPLY_S" || { kk_tf_clean; kr_refuse "$KR_CHECK_TOKEN" "${KR_CHECK_DETAIL}; nothing was written"; return 1; }\n' ''
M D3.8e "delete the walker re-check before the apply (a walker appears during the plan)" "sc_apply $KB st_kb_walker_late EFF_GUARD_EPOCH=$(at 04:00:00)" body kb_drift_walker_in_flight "applied" $'  kk_recheck "$key" "$KK_KB_BUDGET_PREAPPLY_S" || { kk_tf_clean; kr_refuse "$KR_CHECK_TOKEN" "${KR_CHECK_DETAIL}; nothing was written"; return 1; }\n' ''
M D3.8f "delete the re-check at the start of apply (the pre-apply re-check refuses later, after init and the plan)" "sc_apply_tf $DEVK st_earlier" body "run_in_flight:tf0" "run_in_flight:tf3" $'    kk_recheck "$key" "$KK_KB_BUDGET_APPLY_S" || { kr_refuse "$KR_CHECK_TOKEN" "${KR_CHECK_DETAIL}; nothing was written"; return 1; }\n' ''
M D3.8g "R1: the redeploy re-check reads the kb window again (the flag removed): kb_drift at 03:10 UTC is refused after a landed write" "sc_redeploy_recheck $KB 03:10:00" body passed rotated_redeploy_failed '    [[ "${3:-}" == redeploy ]] || { KK_RECHECK_RUNG=kb; kk_chk_kb_window "$2" || return 1; }' '    KK_RECHECK_RUNG=kb; kk_chk_kb_window "$2" || return 1' kk_recheck
sc_redeploy_poll() { fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_cutover-inngest.yml_in_progress.json"; set_state clear_after_cutover-inngest.yml_in_progress 2; mapfile -t _e < <(r_env "$DEVK"); run_script "redeploy recheck" "${_e[@]}"; [[ "$RC" == 0 ]] && printf passed || v; }
M D3.8h "R1: polling disabled (one read, then refuse): a release run that clears on the third read is refused" "sc_redeploy_poll" body passed rotated_redeploy_failed '    kr_sleep "$KK_REDEPLOY_POLL_S"' '    unset -f gh; return 1' kk_redeploy_wait
sc_redeploy_sleeps() { fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_cutover-inngest.yml_in_progress.json"; mapfile -t _e < <(r_env "$DEVK"); run_script "redeploy recheck" "${_e[@]}"; printf 'sleeps=%s' "$(nlog "$D/sleep.log" 'sleep 30')"; }
M D3.8h2 "R1: the wait cap is raised from 480 to 960 s: twice the sleeps" "sc_redeploy_sleeps" body "sleeps=16" "sleeps=32" 'KK_REDEPLOY_WAIT_S=480' 'KK_REDEPLOY_WAIT_S=960'
M D3.8h3 "R1: the wait cap is zero: no sleep at all" "sc_redeploy_sleeps" body "sleeps=16" "sleeps=0" 'KK_REDEPLOY_WAIT_S=480' 'KK_REDEPLOY_WAIT_S=0'
sc_redeploy_inflight() { fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_cutover-inngest.yml_in_progress.json"; mapfile -t _e < <(r_env "$DEVK"); run_script "redeploy recheck" "${_e[@]}"; [[ "$RC" == 0 ]] && printf passed || v; }
M D3.8i "delete the in-flight re-check at the redeploy start (a release run is in flight)" "sc_redeploy_inflight" body rotated_redeploy_failed passed '  if ! kk_redeploy_wait "$EFF_KEY"; then kk_redeploy_refuse "$KR_CHECK_TOKEN" "$KR_CHECK_DETAIL"; return 1; fi' ''
M D3.8j "delete the kb_drift window re-check at the start of apply" "sc_apply_tf $KB st_kb_0250 EFF_GUARD_EPOCH=$(at 02:50:00)" body "kb_drift_cron_window:tf0" "kb_drift_cron_window:tf3" $'    kk_recheck "$key" "$KK_KB_BUDGET_APPLY_S" || { kr_refuse "$KR_CHECK_TOKEN" "${KR_CHECK_DETAIL}; nothing was written"; return 1; }\n' ''
sc_lower_guard() { fresh; st_earlier; mapfile -t _b < <(g_rotate "$DEVK"); run_script guard "${_b[@]}"; v; }
M D3.9c "delete the lower-run-id rung from the guard" "sc_lower_guard" body run_in_flight guard_ok $'  kk_check no_earlier_run kk_chk_lower_run || { kk_guard_report; return 1; }\n' ''
M D3.9d "delete the lower-run-id rung from the re-checks (apply)" "sc_apply_tf $DEVK st_earlier" body "run_in_flight:tf0" "applied:rotate_ok_no_redeploy:tf4" $'  KK_RECHECK_RUNG=lower; kk_chk_lower_run || return 1\n' ''
# kb boundaries (literal seconds); the unit scenario calls kk_chk_kb_window directly
M D3.10a "flip <= to < at the 03:30 edge: a dispatch at exactly 03:30:00 is accepted" "sc_kb_unit 03:30:00 8100" body 1 0 '    if (( now <= we && now + b >= ws )); then' '    if (( now < we && now + b >= ws )); then' kk_chk_kb_window
M D3.10b "flip >= to > at the start edge: a dispatch whose budget ends exactly at 03:00:00 is accepted" "sc_kb_unit 00:45:00 8100" body 1 0 '    if (( now <= we && now + b >= ws )); then' '    if (( now <= we && now + b > ws )); then' kk_chk_kb_window
M D3.10c "drop the midnight wrap (tomorrow's window): a long budget from 23:50 reaches the next 03:00" "sc_kb_unit 23:50:00 36000" body 1 0 '  for d in 0 1; do' '  for d in 0; do' kk_chk_kb_window
eq "D3.10d the boundary table on the real function: 00:44:59 ok, 00:45:00 refused, 03:30:00 refused, 03:30:01 ok, 23:50:00 (8100 s) ok" "$(for t in 00:44:59 00:45:00 03:30:00 03:30:01 23:50:00; do RT="$RT_REAL" sc_kb_unit "$t" 8100; done | tr '\n' ' ')" '0 1 1 0 0 '
BASE_BODY="$LIFT_BODY"
sc_walker_guard() { fresh; st_walker_now; mapfile -t _b < <(g_rotate "$KB"); run_script guard "${_b[@]}"; v; }
sc_window_guard() { fresh; st_kb_0250; mapfile -t _b < <(g_rotate "$KB"); run_script guard "${_b[@]}"; v; }
for cs in "walker|kb_drift_walker_clear|sc_walker_guard|kb_drift_walker_in_flight" "window|kb_drift_window_clear|sc_window_guard|kb_drift_cron_window"; do
  IFS='|' read -r nm chk fn want <<<"$cs"
  mt "mk$nm" body "    kk_check $chk kk_chk_$( [[ $nm == walker ]] && echo walker || echo kb_window ) || { kk_guard_report; return 1; }"$'\n' '' && { real="$(RT="$RT_LIFT"; $fn)"; mut="$(RT="$MT_TREE"; $fn)"; [[ "$real" == "$want" && "$mut" == guard_ok ]] && ok "D3.10e drop the $nm rung at the guard (lifted tree)" || bad "D3.10e $nm" "real='$real' mut='$mut'"; }
done
BASE_BODY=""

# --- Review round 1: the guards added by the fix pass. Each mutant is a COPY with one landing-checked edit; the scenario must turn.
BASE_BODY=""; BASE_SIB=""
sc_apply_nolift() { NOLIFT=1 sc_apply "$1" st_none; }
M D5.1 "M7 neuter kk_chk_approval's live verify (it passes unconditionally): an unprotected env proceeds at the guard" "sc_guard_unprot inngest_manual_trigger_secret_prd" body approval_environment_unprotected guard_ok $'kk_chk_approval() {\n  local out pol\n' $'kk_chk_approval() {\n  return 0\n  local out pol\n' kk_chk_approval
sc_apply_badkey() { fresh; mapfile -t _e < <(a_env rotate tunnel_secret); run_script apply "${_e[@]}"; a_out; }
M D5.2 "M2 remove kk_valid_inputs at apply (an API dispatch bypasses the choice list): a key outside the eight reaches the plan" "sc_apply_badkey" body inputs_invalid plan_gate_refused $'  kk_valid_inputs "$mode" "$key" || return 1\n  kr_init || return 1\n  if [[ "$mode" == rotate ]]; then\n    kk_require_attempt || return 1' $'  kr_init || return 1\n  if [[ "$mode" == rotate ]]; then\n    kk_require_attempt || return 1' kk_cmd_apply
M D5.3 "M2 remove the EFF_MODE==rotate check at the redeploy re-checks: plan passes as if it were a rotate" "sc_redeploy_recheck $DEVK NONE EFF_MODE=plan" body internal_error passed $'  [[ "${EFF_MODE:-}" == rotate ]] || { kr_refuse internal_error "redeploy runs for rotate only"; return 1; }\n' ''
sc_roster() { fresh; run_script "redeploy track" 'WEB_HOST_PRIVATE_IPS=10.0.1.10,10.0.1.11;x'; printf 'track=%s' "$(nlog "$D/track.log" .)"; }
M D5.4 "M2 drop the end anchor of the roster pattern: a roster with a trailing non-address calls track.sh" "sc_roster" body "track=0" "track=1" $'=~ ^[0-9.]+(,[0-9.]+)*$ ]] \\\n    || { kk_say "WEB_HOST_PRIVATE_IPS is unset or malformed; a single-host redeploy' $'=~ ^[0-9.]+(,[0-9.]+)* ]] \\\n    || { kk_say "WEB_HOST_PRIVATE_IPS is unset or malformed; a single-host redeploy' kk_redeploy_track
sc_nprewrite() { fresh; mapfile -t _e < <(n_env "$DEVK" rotate failure "" "$1" skipped ""); run_script notify "${_e[@]}"; printf 'filed=%s' "$(nlog "$D/issues_created.log" .)"; }
M D5.5a "M2 run_in_flight dropped from the pre-write list: the commonest refusal files a spurious write-happened issue" "sc_nprewrite run_in_flight" body "filed=0" "filed=1" '|terraform_failed|run_in_flight|run_list_unreadable|' '|terraform_failed|run_list_unreadable|' kk_prewrite_token
M D5.5b "M2 internal_error dropped from the pre-write list" "sc_nprewrite internal_error" body "filed=0" "filed=1" '|inputs_invalid|internal_error|approval' '|inputs_invalid|approval' kk_prewrite_token
M D5.5c "M2 approval_environment_unprotected dropped from the pre-write list (head anchor)" "sc_nprewrite approval_environment_unprotected" body "filed=0" "filed=1" '|internal_error|approval_environment_unprotected) return 0 ;;' '|internal_error) return 0 ;;' kk_prewrite_token
M D5.5d "M2 approval_environment_unprotected dropped from the pre-write list (tail anchor)" "sc_nprewrite approval_environment_unprotected" body "filed=0" "filed=1" '|inputs_invalid|internal_error|approval_environment_unprotected) return 0 ;;' '|inputs_invalid|internal_error) return 0 ;;' kk_prewrite_token
sc_nunknown() { fresh; mapfile -t _e < <(n_env "$DEVK" rotate weird "" "" skipped ""); run_script notify "${_e[@]}"; printf 'filed=%s' "$(nlog "$D/issues_created.log" .)"; }
M D5.5e "M2 an unknown apply result no longer fails toward filing" "sc_nunknown" body "filed=1" "filed=0" 'case "$ra" in success|cancelled|unknown) wrote=1 ;; esac' 'case "$ra" in success|cancelled) wrote=1 ;; esac' kr_cmd_notify
sc_nquiet() { fresh; printf '%s' "[{\"number\":7,\"title\":\"key-rotate $DEVK apply_failed (run 9001)\"}]" > "$D/state/issues.json"; mapfile -t _e < <(n_env "$DEVK" rotate failure true apply_failed skipped "" GITHUB_RUN_ATTEMPT=2); run_script notify "${_e[@]}"; printf 'comments=%s' "$(nlog "$D/issues_commented.log" .)"; }
M D5.6 "R4 remove the attempt check in kr_file_issue: a notify re-run comments on the existing issue again" "sc_nquiet" body "comments=0" "comments=1" $'    if [[ "$att" =~ ^[0-9]+$ && "$att" -gt 1 ]]; then return 0; fi\n' '' kr_file_issue
WH_I7="[{\"number\":11,\"title\":\"key-rotate github_webhook_secret rotated_redeploy_failed (run 8000)\"},{\"number\":12,\"title\":\"key-rotate github_webhook_secret owner_step_pending (run 8001)\"}]"
sc_nclose() { fresh; printf '%s' "$WH_I7" > "$D/state/issues.json"; mapfile -t _e < <(n_env github_webhook_secret rotate success true "" failure owner_step_pending); run_script notify "${_e[@]}"; printf 'closed=%s' "$(sort "$D/issues_closed.log" 2>/dev/null | tr '\n' ',')"; }
M D5.7 "M5 remove the close-earlier call on owner_step_pending: the stale rotated_redeploy_failed issue stays open" "sc_nclose" body "closed=11," "closed=" $'  [[ "$tok" == owner_step_pending ]] && kk_close_earlier "$key"\n' '' kr_cmd_notify
sc_nwarn() { fresh; printf '%s' "$WH_I7" > "$D/state/issues.json"; set_state issue_close_rc 1; mapfile -t _e < <(n_env github_webhook_secret rotate success true "" failure owner_step_pending); run_script notify "${_e[@]}"; printf 'warn=%s' "$(grep -c '::warning::key-rotate: could not close' <<<"$OUT")"; }
M D5.8 "M5 a failed gh issue close no longer prints a ::warning::" "sc_nwarn" body "warn=1" "warn=0" '::warning::key-rotate: could not close earlier issue #%s; close it by hand' 'key-rotate: could not close earlier issue #%s; close it by hand' kk_close_earlier
sc_redacted_apply() { fresh; set_state apply_rc 1; mapfile -t _e < <(a_env rotate "$DEVK"); run_script apply "${_e[@]}"; printf 'redacted=%s' "$(grep -c 'token-redacted' <<<"$OUT")"; }
M D5.9a "M1 the re-dispatch command passes through the scrub again (stop sentence): the 51-char confirm is redacted" "sc_redacted_apply" body "redacted=0" "redacted=1" $'  s="$(kr_stop_sentence "$2" | KR_SCRUB_CAP=1400 kr_scrub)$(kk_stop_tail)"' $'  s="$( { kr_stop_sentence "$2"; kk_stop_tail; } | KR_SCRUB_CAP=1400 kr_scrub)"' kr_post_write_stop
sc_redacted_issue() { fresh; mapfile -t _e < <(n_env "$DEVK" rotate failure true apply_failed skipped ""); run_script notify "${_e[@]}"; printf 'redacted=%s' "$(grep -c 'token-redacted' "$D/issue_body_1.md")"; }
M D5.9b "M1 the re-dispatch command passes through the scrub again (issue body)" "sc_redacted_issue" body "redacted=0" "redacted=1" $'kr_file_issue "$tok" "$(kr_stop_sentence "$what" | KR_SCRUB_CAP=1400 kr_scrub)$(kk_stop_tail)" || return 1' $'kr_file_issue "$tok" "$( { kr_stop_sentence "$what"; kk_stop_tail; } | KR_SCRUB_CAP=1400 kr_scrub)" || return 1' kr_cmd_notify
sc_owner_cmd() { fresh; mapfile -t _e < <(v_env github_webhook_secret); run_script "redeploy verdict" "${_e[@]}"; printf 'cmds=%s' "$(grep -c 'gh workflow run' <<<"$OUT")"; }
M D5.10 "M4 the owner_step_pending arm of the stop tail removed: the owner-step issue carries a re-dispatch command again" "sc_owner_cmd" body "cmds=0" "cmds=1" $'    owner_step_pending:*) printf \' Read the verdict: %s\' "$(kr_verdict_recipe)" ;;\n' '' kk_stop_tail
sc_kr_out() { kr_out_probe "$RT/scripts/key-rotate.sh"; }
M D5.11a "M6 the verdict value pattern removed from kr_out: a 64-hex value under verdict reaches GITHUB_OUTPUT" "sc_kr_out" body 'go=true;mode=rotate;key=inngest_signing_key_dev;guard_epoch=1793620800;write_started=true;write_started=;verdict=plan_ok;' 'verdict=a b;verdict='"$(printf 'x%.0s' {1..80})"';verdict=ok_1;go=true;verdict='"$S_HEX"';verdict='"$S_B64"';mode=rotate;key=inngest_signing_key_dev;guard_epoch=1793620800;write_started=true;write_started=;verdict=plan_ok;' $'    verdict) kr_token_known "$2" || return 0 ;;' '    verdict) ;;' kr_out
sc_caps() { fresh; mapfile -t _e < <(a_env plan "$DEVK"); run_script apply "${_e[@]}"; printf 'show=%s,get=%s,list=%s' "$(grep -c -- '--kill-after=30 120 bash .*doppler-read.sh tf show' "$D/timeout.log")" "$(grep -c '^timeout 60 bash .*doppler-read.sh hash ' "$D/timeout.log")" "$(grep -c '^timeout 60 dop''pler secrets --only-names ' "$D/timeout.log")"; }
M D5.12a "R3 the terraform show cap removed (the sourced plan bound applies)" "sc_caps" body "show=1,get=1,list=1" "show=0,get=1,list=1" 'KR_TF_T="$KK_TF_SHOW_S" kr_tf "show-${name}"' 'kr_tf "show-${name}"' kk_gate_plan
M D5.12b "R3 the Doppler read cap removed from the value read" "sc_caps" body "show=1,get=1,list=1" "show=1,get=0,list=1" 'timeout "$KK_DOPPLER_READ_S" bash "$KK_ROOT/scripts/lib/doppler-read.sh" hash' 'bash "$KK_ROOT/scripts/lib/doppler-read.sh" hash' kk_copy_state
M D5.12c "R3 the Doppler read cap removed from the name listing" "sc_caps" body "show=1,get=1,list=1" "show=1,get=1,list=0" 'timeout "$KK_DOPPLER_READ_S" dop''pler secrets --only-names' 'dop''pler secrets --only-names' kk_copy_state
sc_tfclass() { fresh; printf 'Error: Error acquiring the state lock\n' > "$D/state/tf_err_text"; set_state plan_rc 1; mapfile -t _e < <(a_env rotate "$DEVK"); run_script apply "${_e[@]}"; grep -o 'cause class: [a-z_]*' <<<"$OUT" | head -1; }
M D5.13a "M14 the state_lock pattern broken: the class degrades to other" "sc_tfclass" body "cause class: state_lock" "cause class: other" "'Error acquiring the state lock|state lock'" "'zz-no-match-zz'" kk_tf_class
sc_dopclass() { fresh; set_state get_rc_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET 124; mapfile -t _e < <(a_env rotate "$DEVK"); run_script apply "${_e[@]}"; grep -o 'cause class: [a-z_]*' <<<"$OUT" | head -1; }
M D5.13b "M14 the read timeout class folded into read_failed" "sc_dopclass" body "cause class: read_timeout" "cause class: read_failed" "printf 'unknown:read_timeout'" "printf 'unknown:read_failed'" kk_copy_state
sc_pre_nodrift() { local t="$TMP/rt-nd"; rm -rf "$t"; mk_tree "$t" "$RT/scripts/key-rotate.sh"; printf '#!/usr/bin/env bash\nprintf "[ok] tainted-must-be-replaced x\\n[ok] deposed-will-be-destroyed y\\n"\nexit 0\n' > "$t/tests/scripts/test-tf-redact-random-ids.sh"; fresh; RT="$t" run_script precondition; v; }
M D5.14 "the drift label dropped from KK_REDACTION_LABELS: a suite without the drift row is believed" "sc_pre_nodrift" body redaction_coverage_unconfirmed rc0 'KK_REDACTION_LABELS=(tainted-must-be-replaced deposed-will-be-destroyed drift-has-changed)' 'KK_REDACTION_LABELS=(tainted-must-be-replaced deposed-will-be-destroyed)'
sc_prefix() { fresh; rm -f "$D/state/copy_soleur_dev_INNGEST_MANUAL_TRIGGER_SECRET"; : > "$D/state/copy_soleur_dev_OLD_INNGEST_MANUAL_TRIGGER_SECRET"; touch_state "state_absent_random_id.$DEVK"; mapfile -t _e < <(a_env plan "$DEVK"); run_script apply "${_e[@]}"; v; }
M D5.15 "the leading name anchor removed from kk_copy_state: a PREFIX-superset name reads as present" "sc_prefix" body plan_ok copy_unreadable '"(^|[^A-Za-z0-9_])${3}([^A-Za-z0-9_]|\$)"' '"${3}([^A-Za-z0-9_]|\$)"' kk_copy_state
sc_would() { local k="$1" setup="$2"; shift 2; fresh; "$setup"; mapfile -t _e < <(a_env plan "$k"); run_script apply "${_e[@]}" "$@"; grep -o 'rotate_would_refuse=[a-z_]*' <<<"$OUT" | head -1; }
sc_would_approval() { sc_would_unprot inngest_manual_trigger_secret_prd; }
sc_would_inflight() { sc_would "$DEVK" st_rel_inflight; }
sc_would_stale() { sc_would "$DEVK" st_none "EFF_GUARD_EPOCH=$((NOW0 - 3601))"; }
sc_would_egress() { sc_would_unprot egress_audit_ingest_token; }
M D5.16a "R2 the approval branch removed from the would-refuse evaluation (a prd key)" "sc_would_approval" body "rotate_would_refuse=approval_environment_unprotected" "rotate_would_refuse=none" $'  if ! kk_chk_approval "$1"; then tok="$KR_CHECK_TOKEN"\n  elif' $'  if ! true; then tok="$KR_CHECK_TOKEN"\n  elif' kk_rotate_would_refuse
M D5.16b "R2 the re-check branch removed from the would-refuse evaluation" "sc_would_inflight" body "rotate_would_refuse=run_in_flight" "rotate_would_refuse=none" $'  elif ! kk_recheck "$1" "$KK_KB_BUDGET_APPLY_S"; then tok="$KR_CHECK_TOKEN"\n' '' kk_rotate_would_refuse
M D5.16c "N9 the staleness rung is NOT evaluated by plan: re-adding it (a plan run would report its own guard age) turns the field" "sc_would_stale" body "rotate_would_refuse=none" "rotate_would_refuse=authorization_stale" $'  elif ! kk_recheck "$1" "$KK_KB_BUDGET_APPLY_S"; then tok="$KR_CHECK_TOKEN"\n' $'  elif ! kk_stale_test; then tok="$KR_CHECK_TOKEN"\n  elif ! kk_recheck "$1" "$KK_KB_BUDGET_APPLY_S"; then tok="$KR_CHECK_TOKEN"\n' kk_rotate_would_refuse
M D5.16d "R2 the approval branch removed from the would-refuse evaluation (egress scoped)" "sc_would_egress" body "rotate_would_refuse=approval_environment_unprotected" "rotate_would_refuse=none" $'  if ! kk_chk_approval "$1"; then tok="$KR_CHECK_TOKEN"\n  elif' $'  if ! true; then tok="$KR_CHECK_TOKEN"\n  elif' kk_rotate_would_refuse
sc_lower_status() { fresh; printf '%s' '[{"databaseId":8000}]' > "$D/state/runs_key-rotate.yml_$1.json"; mapfile -t _b < <(g_rotate "$DEVK"); run_script guard "${_b[@]}"; v; }
for st in in_progress waiting pending requested; do
  rest="$(for x in queued waiting pending requested in_progress; do [[ "$x" == "$st" ]] || printf '%s ' "$x"; done | sed 's/ $//')"
  M "D5.17" "the earlier-run rung stops polling the $st status: an earlier run that is $st is not seen" "sc_lower_status $st" body run_in_flight guard_ok 'for st in queued waiting pending requested in_progress; do' "for st in $rest; do" kk_chk_lower_run
done
BASE_BODY="$LIFT_BODY"
sc_walker_status() { [[ "$RT" == "$RT_REAL" ]] && RT="$RT_LIFT"; fresh; set_state now "$(at 04:00:00)"; printf '%s' '[{"databaseId":5}]' > "$D/state/runs_kb-drift-walker.yml_$1.json"; mapfile -t _b < <(g_rotate "$KB"); run_script guard "${_b[@]}"; v; }
for st in queued in_progress waiting pending requested; do
  rest="$(for x in queued in_progress waiting pending requested; do [[ "$x" == "$st" ]] || printf '%s ' "$x"; done | sed 's/ $//')"
  M "D5.18" "the walker rung stops polling the $st status: a walker run that is $st is not seen" "sc_walker_status $st" body kb_drift_walker_in_flight guard_ok 'for st in queued in_progress waiting pending requested; do' "for st in $rest; do" kk_chk_walker
done
sc_lost_rid() { fresh; touch_state "state_absent_$R1"; mapfile -t _e < <(a_env rotate "$KB"); run_script apply "${_e[@]}"; a_out; }
M D5.19 "M8 the in-place-key recovery flag removed from the A row: a lost random_id with live copies is a permanent plan_gate_refused" "sc_lost_rid" body applied plan_gate_refused '(if .recovery then ($absent[.address] // false) else ($all or $tgt) end)' '(if .recovery then ($absent[.address] // false) else $all end)' kk_want
BASE_BODY=""

# --- Guard 4: reuse integrity
BASE_SIB=""
sc_contract_rc() { fresh; run_script --print-contract; printf 'rc%s' "$RC"; }
sc_plan_apply() { fresh; mapfile -t _e < <(a_env plan "$DEVK"); run_script apply "${_e[@]}"; printf '%s:tf%s' "$(v)" "$(nlog "$D/tf.log" '^terraform ')"; }
M D4.1a "rename kr_tf in a copy of the sourced script: the script exits 78 before any Terraform call" "sc_plan_apply" sib "plan_ok:tf3" "rc78:tf0" 'kr_tf() {' 'kr_tf_x() {'
M D4.1b "rename kr_tf: even --print-contract refuses (the type check precedes everything)" "sc_contract_rc" sib "rc0" "rc78" 'kr_tf() {' 'kr_tf_x() {'
M D4.2a "KR_GATE_TABLE becomes a scalar in the copy" "sc_contract_rc" sib "rc0" "rc78" 'KR_GATE_TABLE=(' $'KR_GATE_TABLE="scalar"\nKR_GATE_TABLE_UNUSED=('
M D4.2b "KR_GATE_TABLE becomes readonly in the copy" "sc_contract_rc" sib "rc0" "rc78" 'KR_GATE_TABLE=(' 'declare -ar KR_GATE_TABLE=('
trap_count() { code_only "$1" | grep -Ec '(^|[[:space:];])trap '; }; sete_count() { code_only "$1" | grep -Ec '(^|[[:space:];])set +-[a-zA-Z]*e'; }
sc_tmp_left() { fresh; mapfile -t _e < <(a_env plan "$DEVK"); run_script apply "${_e[@]}"; printf 'left=%s' "$(find "$D/rt" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')"; }
BASE_SIB=""
M D4.4a "add a trap 'x' EXIT after kr_init (it replaces the sourced cleanup trap): the key-bearing temp dir is left behind" "sc_tmp_left" body "left=0" "left=1" $'  kr_init || return 1\n  if [[ "$mode" == rotate ]]; then\n    kk_require_attempt || return 1' $'  kr_init || return 1\n  trap \'x\' EXIT\n  if [[ "$mode" == rotate ]]; then\n    kk_require_attempt || return 1'
eq "D4.4b the static trap/set -e counts see an added trap and an added set -e (real: 0 and 0)" "$(trap_count "$BODY")|$(sete_count "$BODY")|$(trap_count "$TMP/m/m$MUT_N.body")" "0|0|1"
mt mse body $'set -uo pipefail\n\ncase "$-" in' $'set -euo pipefail\n\ncase "$-" in' && eq "D4.4c adding set -e is seen by the static check and changes the happy path" "$(sete_count "$TMP/m/mse.body")|$(RT="$MT_TREE"; sc_plan_apply)" '1|rc1:tf1' || true
pin_of() { local t="" f; for f in $SOURCED_CALLED; do t+="$(fn_text "$f" "$1")"$'\n'; done; t+="$(grep '^KR_EMPTY_SHA=' "$1")"$'\n'; printf '%s' "$t" | SHA256_OF; }
mt msib sib '-e '"'"'s/[A-Za-z0-9_-]{41,}/<token-redacted>/g'"'"' \' '-e '"'"'s/[A-Za-z0-9_-]{51,}/<token-redacted>/g'"'"' \' kr_scrub && eq "D4.5a editing ONE sourced function body (kr_scrub) changes the pinned sha256" "$([[ "$(pin_of "$SIB")" == "$SOURCED_PIN" ]] && echo pinned)|$([[ "$(pin_of "$TMP/m/msib.sib")" != "$SOURCED_PIN" ]] && echo differs)" 'pinned|differs'
mt mpfx sib 'inngest-key-rotate.XXXXXX' 'x-rotate.XXXXXX' kr_init && eq "D4.5b editing the temp prefix inside kr_init changes the pin and the prefix check" "$([[ "$(pin_of "$TMP/m/mpfx.sib")" != "$SOURCED_PIN" ]] && echo differs)|$(fn_text kr_init "$TMP/m/mpfx.sib" | grep -c 'inngest-key-rotate.XXXXXX')" 'differs|0'
# the loop: delete each same-name redefinition once; the battery (leak scan over output, argv logs and issue bodies, plus must-pass expectations) must turn
sc_battery() {
  local bad=0 all="" x
  fresh; mapfile -t _b < <(g_rotate "$DEVK"); run_script guard "${_b[@]}"; all+="$ALL"; [[ "$(verdict_of)" == guard_ok ]] || bad=$((bad + 1))
  fresh; mapfile -t _b < <(g_rotate "$DEVK"); run_script guard "${_b[@]}" INPUT_QUIET_WINDOW=false; all+="$ALL"; [[ "$(verdict_of)" == quiet_window_missing ]] || bad=$((bad + 1))
  fresh; touch_state apply_noeffect; mapfile -t _e < <(a_env rotate "$DEVK"); run_script apply "${_e[@]}"; all+="$ALL"; [[ "$(verdict_of)" == value_unchanged && "$OUT" == *"STOP: "* ]] || bad=$((bad + 1))
  fresh; mapfile -t _e < <(v_env github_webhook_secret); run_script "redeploy verdict" "${_e[@]}"; all+="$ALL"; [[ "$(verdict_of)" == owner_step_pending ]] || bad=$((bad + 1))
  fresh; mapfile -t _e < <(n_env "$DEVK" rotate failure true apply_failed skipped ""); run_script notify "${_e[@]}"; all+="$ALL"$'\n'"$(cat "$D"/issue_body_*.md "$D/gh.log" 2>/dev/null)"; [[ "$(cut -d'|' -f1 "$D/issues_created.log" 2>/dev/null | sed 's/ $//')" == "key-rotate $DEVK apply_failed (run 9001)" ]] || bad=$((bad + 1))
  fresh; run_script --print-contract; all+="$ALL"; [[ "$(head -1 <<<"$OUT")" == "key-rotate verdict-tokens" ]] || bad=$((bad + 1))
  fresh; run_script bogus; all+="$ALL"; [[ "$RC" == 64 ]] || bad=$((bad + 1))
  fresh; run_script precondition; all+="$ALL"; [[ "$RC" == 0 && "$(out_of redaction_ok)" == true ]] || bad=$((bad + 1))
  x="$(env -i PATH="$PATH" GITHUB_OUTPUT="$TMP/kb.out" bash -c 'source "$1"; : > "$GITHUB_OUTPUT"; kr_out copyhash abc; kr_out go true; cat "$GITHUB_OUTPUT"' _ "$RT/scripts/key-rotate.sh" 2>&1)"; [[ "$x" == "go=true" ]] || bad=$((bad + 1))
  # the sourced mktemp prefix (inngest-key-rotate.XXXXXX, pinned by CTO F1) legitimately appears in the --body-file argv path; strip it
  all="$(sed -E 's#inngest-key-rotate\.[A-Za-z0-9]{6}#TMPDIR#g' <<<"${all//inngest-key-rotate.yml/}")"
  x="$(grep -i 'inngest-key-rotate\|converge' <<<"$all" | wc -l | tr -d ' ')"
  [[ "$bad" == 0 && "$x" == 0 ]] && printf clean || printf 'dirty:b%s:l%s' "$bad" "$x"
}
delete_fn() { # out src name: removes a top-level function block (landing: exactly one, bash -n)
  python3 - "$1" "$2" "$3" <<'PY'
import re, subprocess, sys
out, src, n = sys.argv[1:4]
lines = open(src).read().split("\n")
idx = [i for i, l in enumerate(lines) if re.match(r"^%s\(\) \{" % re.escape(n), l)]
if len(idx) != 1: print("count %d" % len(idx)); sys.exit(1)
s = idx[0]; e = s if (lines[s].rstrip().endswith("}") and not lines[s].rstrip().endswith("{")) else next(i for i in range(s, len(lines)) if lines[i] == "}")
open(out, "w").write("\n".join(lines[:s] + lines[e + 1:]))
if subprocess.run(["bash", "-n", out]).returncode != 0: sys.exit(1)
PY
}
BATTERY_REAL="$(RT="$RT_REAL"; sc_battery)"
eq "D4.6-0 the override battery is clean on the real script (output, argv logs and issue bodies carry no Inngest-route or converge text; every expected outcome holds)" "$BATTERY_REAL" 'clean'
for fnm in $OVERRIDES kr_out; do
  if delete_fn "$TMP/m/del-$fnm.body" "$BODY" "$fnm" >/dev/null 2>&1; then
    mk_tree "$TMP/mt-del-$fnm" "$TMP/m/del-$fnm.body"; res="$(RT="$TMP/mt-del-$fnm"; SCAN_ASSERT=0; sc_battery)"   # a tree with an override deleted LEAKS on purpose (the sourced stop sentence carries the unscrubbed confirm): not a real leak
    [[ "$res" != clean && "$res" == dirty:* ]] && ok "D4.6 deleting the redefinition of $fnm turns the battery ($res)" || bad "D4.6 deleting $fnm is invisible to the battery" "$res"
  else bad "D4.6 could not delete $fnm"; fi
done
# harness rows for Guard 4
{ cat "$SIB" | sed '$d'; printf 'kr_unrelated_extra() { :; }\n'; tail -n 1 "$SIB"; } > "$TMP/m/extra.sib"
mk_tree "$TMP/mt-extra" "" "$TMP/m/extra.sib"
eq "D4.H1 harness (a): a copy of the sourced script with an extra, unrelated function still PASSES the symbol check" "$(RT="$TMP/mt-extra"; sc_contract_rc)" 'rc0'
: > "$TMP/m/decoy.sib"; mk_tree "$TMP/mt-decoy" "" "$TMP/m/decoy.sib"
eq "D4.H2 harness (b): a decoy (empty) path for the sourced script makes setup FAIL instead of passing" "$(RT="$TMP/mt-decoy"; sc_contract_rc)" 'rc78'

# ---------------------------------------------------------------------------------------------------------------------------
printf '\n=== D6. round 2: stream cleanup, close-earlier ordering, member skip, rung re-poll, caps, derivations ===\n'
BASE_BODY=""; BASE_SIB=""
# N1: no Terraform stream or saved-plan file is left when the EXIT trap runs (the rm shim logs the count inside the directory it removes)
tfleft_of() { # <setup-command> [mode]
  local setup="$1" mode="${2:-rotate}"; fresh; eval "$setup"; mapfile -t _e < <(a_env "$mode" "$DEVK"); run_script apply "${_e[@]}"
  if [[ ! -s "$D/tfleft.log" ]]; then printf nolog; elif [[ "$(awk '{s += $1} END {print s + 0}' "$D/tfleft.log")" == 0 ]]; then printf none; else printf some; fi
}
for cs in ":|a clean rotate|rotate" ":|a plan-mode run|plan" "set_state show_rc 1|a failed terraform show|rotate" "set_state plan_rc 1|a failed terraform plan|rotate" "set_state init_rc 1|a failed terraform init|rotate" \
          "set_state apply_rc 1|a failed apply|rotate" "st_extra|a plan the gate refuses|rotate" "set_state plan_adv 3601|a go that went stale during the plan|rotate" "touch_state apply_noeffect|an apply that changed nothing|rotate"; do
  IFS='|' read -r su nm md <<<"$cs"
  eq "D6.1 N1 $nm: no Terraform stream file and no saved plan is left in the temp dir when the EXIT trap runs" "$(tfleft_of "$su" "$md")" 'none'
done
sc_tfleft_show() { tfleft_of "set_state show_rc 1"; }
sc_tfleft_plan() { tfleft_of "set_state plan_rc 1"; }
sc_tfleft_ok() { tfleft_of ":"; }
sc_tfleft_gate() { tfleft_of "st_extra"; }
sc_tfleft_stale() { tfleft_of "set_state plan_adv 3601"; }
M D6.2a "N1 the show-failure path keeps the stream files" sc_tfleft_show body none some $'    cls="$(kk_tf_class "show-${name}" "$rc")"; kk_tf_clean\n' $'    cls="$(kk_tf_class "show-${name}" "$rc")"\n' kk_gate_plan
M D6.2b "N1 the plan-failure path keeps the stream files" sc_tfleft_plan body none some $'    cls="$(kk_tf_class "plan-${name}" "$rc")"; kk_tf_clean\n' $'    cls="$(kk_tf_class "plan-${name}" "$rc")"\n' kk_gate_plan
M D6.2c "N1 nothing is deleted after the apply: the apply stream and the saved plan stay" sc_tfleft_ok body none some $'  kk_tf_clean\n  kk_post_state' $'  kk_post_state' kk_cmd_apply
M D6.2d "N1 the gate-refusal path keeps the saved plan" sc_tfleft_gate body none some $'  kk_gate "$key" "$proj" "$want" || { kk_tf_clean; return 1; }' $'  kk_gate "$key" "$proj" "$want" || return 1' kk_gate_plan
M D6.2e "N1 the stale-after-plan refusal keeps the saved plan" sc_tfleft_stale body none some $'  kk_chk_stale || { kk_tf_clean; return 1; }\n  kk_recheck "$key" "$KK_KB_BUDGET_PREAPPLY_S"' $'  kk_chk_stale || return 1\n  kk_recheck "$key" "$KK_KB_BUDGET_PREAPPLY_S"' kk_cmd_apply

# N1 (static, V1): an ALLOW-LIST, not a search for the stream names. Every comment-stripped line of the script that touches the temp dir
# (KR_TMP, TMPDIR, RUNNER_TEMP, mktemp), a saved plan (tfplan), a tf- stream name or a *.out/*.err glob must sit inside kk_tf_class,
# kk_tf_clean or kk_gate_plan (the sourced kr_tf is outside the script) or be one of the enumerated, pinned lines below. A variable-named
# reader (`f=tf-apply-apply.err; cat "$KR_TMP/$f"`, `cat "$KR_TMP"/*.err`, a loop over "$KR_TMP"/*) must name KR_TMP to reach the file, so it is an
# unlisted line. The three functions are pinned by their own line counts.
strip_fns() { awk -v names="$2" 'BEGIN { n = split(names, a, " "); for (i = 1; i <= n; i++) skip[a[i]] = 1 }
  { if (!inf && match($0, /^[a-z_]+\(\) \{/)) { nm = substr($0, 1, RLENGTH - 4); if (nm in skip) inf = 1 }
    if (inf) { if ($0 ~ /^}/) inf = 0; next } print }' "$1"; }
KR_TMP_RE='KR_TMP|TMPDIR|RUNNER_TEMP|mktemp|tfplan|(^|[^a-z-])tf-|\*\.(out|err)'
KR_TMP_ALLOW="$TMP/kr-tmp-allow.txt"
cat > "$KR_TMP_ALLOW" <<'ALLOW'
printf '%s' "$body" > "$KR_TMP/issue.md"
gh issue comment "$num" --repo "$repo" --body-file "$KR_TMP/issue.md" >/dev/null 2>&1 || { kr_refuse issue_unfiled "the follow-up comment could not be posted"; return 1; }
url="$(gh issue create --repo "$repo" --title "$title" "${labels[@]}" --body-file "$KR_TMP/issue.md" 2>/dev/null)" || url=""
f="$KR_TMP/redaction.out"
KR_TF_T="$KR_TF_APPLY_S" kr_tf apply apply -no-color -input=false "$KR_TMP/tfplan-p" || rc=$?
http="$(kk_vector_status "$KR_TMP/vbase.json")"
if [[ "$http" == 200 ]] && kk_vector_settled "$KR_TMP/vbase.json"; then
while IFS= read -r row; do kk_say "  ${row}"; done < <(kk_vector_slot_rows "$KR_TMP/vbase.json")
KK_VBASE_SELF="$(jq -r '.start_ts // 0' "$KR_TMP/vbase.json" 2>/dev/null)"
b="$(jq -r --arg ip "$ip" '.peers[$ip].start_ts // empty' "$KR_TMP/vbase.json" 2>/dev/null)"
http="$(kk_vector_status "$KR_TMP/vpoll.json")"
if [[ "$http" == 200 ]] && kk_vector_green "$KR_TMP/vpoll.json"; then
kr_tf "plan-clear" plan -no-color -input=false -out="$KR_TMP/tfplan-clear" -var="ssh_key_path=${KR_TMP}/ci_ssh_key.pub" \
KR_TF_T="$KK_TF_SHOW_S" kr_tf "show-clear" show -json "$KR_TMP/tfplan-clear" || rc=$?
local proj="$KR_TMP/proj-clear.json"
( umask 077; jq -c "$KK_PROJECT_JQ" "$KR_TMP/tf-show-clear.out" > "$proj" 2>/dev/null ) || rc=$?
KR_TF_T="$KR_TF_APPLY_S" kr_tf apply apply -no-color -input=false "$KR_TMP/tfplan-clear" || rc=$?
ALLOW
kr_tmp_refs() { strip_fns "$1" "kk_tf_class kk_tf_clean kk_gate_plan" | grep -v '^ *#' | sed -E 's/^([^"'"'"']*[^"'"'"' ]) +#[^"'"'"']*$/\1/' | sed -E 's/^[[:space:]]+//' | grep -E "$KR_TMP_RE"; }
tf_stream_outside() { kr_tmp_refs "$1" | grep -vxFf "$KR_TMP_ALLOW" | grep -c . || true; }
tf_allow_present() { kr_tmp_refs "$1" | grep -xFf "$KR_TMP_ALLOW" | sort -u | wc -l | tr -d ' '; }
tf_plan_outside() { strip_fns "$1" "kk_tf_class kk_tf_clean kk_gate_plan kk_cmd_apply kk_cmd_clear" | grep -v '^ *#' | grep -Ec 'tfplan-'; }
tf_class_readers() { # lines of kk_tf_class that use "$f" other than as the file of a fixed-pattern grep -c or a -f test
  fn_text kk_tf_class "$1" | sed -E "s/grep -Eic '[^']*' \"\\\$f\"//g; s/\[\[ -f \"\\\$f\" \]\]//g" | grep -c '"\$f"'; }
tf_gate_readers() { fn_text kk_gate_plan "$1" | grep -o 'tf-' | wc -l | tr -d ' '; }
tf_clean_lines() { fn_text kk_tf_clean "$1" | grep 'tf-' | grep -vc '^  rm -f -- '; }
tf_fn_tmp_lines() { fn_text "$1" "$2" | grep -v '^ *#' | grep -Ec 'KR_TMP|\*\.(out|err)'; }   # per-function pin: the lines that reach the temp dir
eq "D6.3 N1 static (allow-list): no line outside kk_tf_class, kk_tf_clean and kk_gate_plan reaches the temp dir except the 17 pinned ones (all 17 present); the saved plan nowhere outside those, kk_cmd_apply and kk_cmd_clear; kk_tf_class only hands its file to a fixed-pattern grep -c; kk_gate_plan names a stream once and has exactly 4 temp-dir lines; kk_tf_class 1; kk_tf_clean 2, both rm's" \
  "$(tf_stream_outside "$BODY")|$(tf_allow_present "$BODY")|$(tf_plan_outside "$BODY")|$(tf_class_readers "$BODY")|$(tf_gate_readers "$BODY")|$(tf_clean_lines "$BODY")|$(tf_fn_tmp_lines kk_gate_plan "$BODY")|$(tf_fn_tmp_lines kk_tf_class "$BODY")|$(tf_fn_tmp_lines kk_tf_clean "$BODY")" '0|17|0|0|1|0|4|1|2'
tfm_n=0
tfm_try() { # id desc inserted-line(s): the line is added to kk_cmd_apply right after the apply call; the allow-list check must see exactly one unlisted line
  local f="$TMP/m/tfm$((++tfm_n)).body"
  mut_ok "$f" "$BODY" $'"$KR_TMP/tfplan-p" || rc=$?\n' $'"$KR_TMP/tfplan-p" || rc=$?\n'"$3"$'\n' && eq "$1 mutant: $2 is seen" "$(tf_stream_outside "$f")" '1'
}
tfm_try D6.3a "a tail of the apply stream added to kk_cmd_apply" '  tail "$KR_TMP/tf-apply-apply.err" >&2'
mut_ok "$TMP/m/tfm2.body" "$BODY" $'"$KR_TMP/tfplan-p" || rc=$?\n' $'"$KR_TMP/tfplan-p" || rc=$?\n  for f in "$KR_TMP"/tf-*; do cat "$f"; done\n' && eq "D6.3b mutant: a loop over the stream files with a variable-named reader (invisible to the literal-name check B12) is seen" "$(tf_stream_outside "$TMP/m/tfm2.body")|$(code_only "$TMP/m/tfm2.body" | grep -Ec '(cat|head|tail|tee|printf|echo|sed|grep|less|more)[^|;]*tf-[a-z0-9${}_-]*\.(out|err)')" '1|0'
mut_ok "$TMP/m/tfm3.body" "$BODY" $'    if [[ "$(grep -Eic \'Error acquiring the state lock|state lock\' "$f")" -gt 0 ]]; then' $'    cat "$f"\n    if [[ "$(grep -Eic \'Error acquiring the state lock|state lock\' "$f")" -gt 0 ]]; then' && eq "D6.3c mutant: a cat of the stream file inside kk_tf_class is seen" "$(tf_class_readers "$TMP/m/tfm3.body")" '1'
mut_ok "$TMP/m/tfm4.body" "$BODY" $'jq -c "$KK_PROJECT_JQ" "$KR_TMP/tf-show-${name}.out" > "$proj" 2>/dev/null )' $'jq -c "$KK_PROJECT_JQ" "$KR_TMP/tf-show-${name}.out" > "$proj" 2>/dev/null; cat "$KR_TMP/tf-plan-${name}.out" )' && eq "D6.3d mutant: a second stream mention inside kk_gate_plan is seen" "$(tf_gate_readers "$TMP/m/tfm4.body")" '2'
tfm_n=4
tfm_try D6.3e 'a glob reader cat "$KR_TMP"/*.err' '  cat "$KR_TMP"/*.err >&2'
tfm_try D6.3f 'a reader named through a variable (f=tf-apply-apply.err; cat "$KR_TMP/$f")' '  f=tf-apply-apply.err; cat "$KR_TMP/$f" >&2'
tfm_try D6.3g 'a reader whose file name is assembled from a variable (p=tf; cat "$KR_TMP/$p-apply-apply.out")' '  p=tf; cat "$KR_TMP/$p-apply-apply.out" >&2'
tfm_try D6.3h 'a quoted-prefix reader ("$KR_TMP/tf-"x)' '  cat "$KR_TMP/tf-"x >&2'
tfm_try D6.3i 'a for-loop over "$KR_TMP"/*' '  for f in "$KR_TMP"/*; do cat "$f" >&2; done'
tfm_try D6.3j 'an alias of the temp dir (d="$KR_TMP"; cat "$d"/*)' '  d="$KR_TMP"; cat "$d"/* >&2'
# a pinned allow-list line removed from the script leaves the list stale: the presence count (5) is what notices
mut_ok "$TMP/m/tfmk.body" "$BODY" $'f="$KR_TMP/redaction.out"' $'f="$KR_TMP/redaction.log"' && eq "D6.3k mutant: an allow-list line edited in the script is seen twice (one unlisted line, one stale entry: presence 16)" "$(tf_stream_outside "$TMP/m/tfmk.body")|$(tf_allow_present "$TMP/m/tfmk.body")" '1|16'
# the post-apply clean runs BEFORE the post-state read (the EXIT-trap shim reads at exit only, so a move would stay green at runtime)
order_clean_post() { fn_text kk_cmd_apply "$1" | awk '/^  kk_tf_clean$/ { c = NR } /^  kk_post_state$/ { p = NR } END { print (c && p && c < p) ? "clean-first" : "post-first" }'; }
eq "D6.2f N1 static: in kk_cmd_apply the post-apply kk_tf_clean precedes kk_post_state (the stream files are gone before the Doppler read-back starts)" "$(order_clean_post "$BODY")" 'clean-first'
mut_ok "$TMP/m/ord.body" "$BODY" $'  kk_tf_clean\n  kk_post_state\n  kk_print_post\n' $'  kk_post_state\n  kk_tf_clean\n  kk_print_post\n' kk_cmd_apply && eq "D6.2g mutant: the clean moved after kk_post_state is seen" "$(order_clean_post "$TMP/m/ord.body")" 'post-first'

# N2: kk_close_earlier closes only issues of a LOWER run number
sc_nlater() { fresh; printf '%s' "[{\"number\":11,\"title\":\"key-rotate $DEVK apply_failed (run 8000)\"},{\"number\":15,\"title\":\"key-rotate $DEVK apply_failed (run 9500)\"},{\"number\":16,\"title\":\"key-rotate $DEVK apply_failed (run 9001)\"}]" > "$D/state/issues.json"; mapfile -t _e < <(n_env "$DEVK" rotate success true "" success rotate_ok); run_script notify "${_e[@]}"; printf 'closed=%s' "$(sort "$D/issues_closed.log" 2>/dev/null | tr '\n' ',')"; }
M D6.4 "N2 the run-number comparison removed from kk_close_earlier: a re-run of an old notify closes a LATER run's open issue (and its own)" sc_nlater body "closed=11," "closed=11,15,16," $'tonumber) < $me)) | .number\'' $'tonumber) >= 0)) | .number\'' kk_close_earlier
eq "D6.4b N2 an unset run id closes nothing (a warning, not a guess)" "$(fresh; printf '%s' "[{\"number\":11,\"title\":\"key-rotate $DEVK apply_failed (run 8000)\"}]" > "$D/state/issues.json"; mapfile -t _e < <(n_env "$DEVK" rotate success true "" success rotate_ok); run_script notify "${_e[@]}" GITHUB_RUN_ID=; printf '%s|%s' "$(nlog "$D/issues_closed.log" .)" "$(grep -c 'the run id is unknown' <<<"$OUT")")" '0|1'

# N3: the web-1-swap members are skipped by the redeploy poll only
sc_rd_run() { fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_$1_$2.json"; mapfile -t _e < <(r_env "$DEVK"); run_script "redeploy recheck" "${_e[@]}"; printf '%s|%s|%s' "$RC" "$(verdict_of)" "$(nlog "$D/sleep.log" 'sleep 30')"; }
for w in web-platform-release.yml apply-deploy-pipeline-fix.yml; do for st in in_progress queued waiting pending requested; do
  eq "D6.5 N3 a web-1-swap member ($w, $st) is NOT a blocker in redeploy mode: its deploy job is queued behind this job's own hold (no sleep, the re-check passes)" "$(RT="$RT_REAL" sc_rd_run $w $st)" '0||0'
done; done
for w in apply-web-platform-infra.yml cutover-inngest.yml deploy-inngest-image.yml inngest-link-flip.yml inngest-key-rotate.yml; do
  eq "D6.5b N3 a non-member ($w, in_progress) still blocks: the poll runs the full 480 s, then rotated_redeploy_failed" "$(RT="$RT_REAL" sc_rd_run $w in_progress)" '1|rotated_redeploy_failed|16'
done
M D6.5c "N3 the member skip removed: a release run in progress blocks the redeploy poll again (the false failure of the first round-2 finding)" "sc_rd_run web-platform-release.yml in_progress" body "0||0" "1|rotated_redeploy_failed|16" $'    if [[ "${1:-}" == redeploy ]] && kk_swap_member "$wf"; then continue; fi\n' '' kk_chk_inflight
M D6.5d "N3 a non-member (cutover-inngest.yml) enrolled in the member list: it stops blocking" "sc_rd_run cutover-inngest.yml in_progress" body "1|rotated_redeploy_failed|16" "0||0" 'KK_SWAP_MEMBER_WORKFLOWS=(web-platform-release.yml apply-deploy-pipeline-fix.yml)' 'KK_SWAP_MEMBER_WORKFLOWS=(web-platform-release.yml apply-deploy-pipeline-fix.yml cutover-inngest.yml)'
# a probe that SOURCES a mutated body needs the repo-shaped tree around it (the script finds the sibling relative to itself)
ptree() { mk_tree "$TMP/mt-p-$1" "$2"; printf '%s' "$TMP/mt-p-$1/scripts/key-rotate.sh"; }
mut_ok "$TMP/m/swap.body" "$BODY" 'KK_SWAP_MEMBER_WORKFLOWS=(web-platform-release.yml apply-deploy-pipeline-fix.yml)' 'KK_SWAP_MEMBER_WORKFLOWS=(web-platform-release.yml apply-deploy-pipeline-fix.yml cutover-inngest.yml)' && eq "D6.5e mutant: the B37 member pin sees the enrolled non-member" "$([[ "$(swap_probe "$(ptree swap "$TMP/m/swap.body")")" != "$SWAP_LIT" ]] && echo differs)" 'differs'

# N5: kk_stop_tail / kr_converge_cmd use EFF_KEY only and print <key> for anything outside the list
tail_of() { env -i PATH="$PATH" bash -c 'source "$1"; EFF_KEY="$2"; INPUT_KEY="$3"; KR_VERDICT=apply_failed; GITHUB_RUN_ID=77; kk_stop_tail' _ "$1" "$2" "$3" 2>&1; }
n5_probe() { echo "$(tail_of "$1" "" inngest_signing_key_dev | grep -o -- '-f key=[^ ]*' | head -1)|$(tail_of "$1" 'x::evil' "" | grep -o -- '-f key=[^ ]*' | head -1)|$(tail_of "$1" inngest_signing_key_dev "" | grep -o -- '-f key=[^ ]*' | head -1)|$(tail_of "$1" "" 'evil::$(id) abc' | grep -c 'evil')"; }
N5_WANT='-f key=<key>|-f key=<key>|-f key=inngest_signing_key_dev|0'
eq "D6.6 N5 the stop tail never falls back to INPUT_KEY and prints <key> for anything outside the eight names (a valid INPUT_KEY with an empty EFF_KEY, an invalid EFF_KEY, a valid EFF_KEY, and a hostile INPUT_KEY)" "$(n5_probe "$BODY")" "$N5_WANT"
mut_ok "$TMP/m/n5a.body" "$BODY" '  local k="${EFF_KEY:-}" v ok=1 extra=""' '  local k="${EFF_KEY:-${INPUT_KEY:-<key>}}" v ok=1 extra=""' && eq "D6.6a mutant: the INPUT_KEY fallback restored is seen" "$([[ "$(n5_probe "$(ptree n5a "$TMP/m/n5a.body")")" != "$N5_WANT" ]] && echo differs)" 'differs'
mut_ok "$TMP/m/n5b.body" "$BODY" '  [[ "$ok" == 0 ]] || k="<key>"' '  :' && eq "D6.6b mutant: the list validation removed is seen" "$([[ "$(n5_probe "$(ptree n5b "$TMP/m/n5b.body")")" != "$N5_WANT" ]] && echo differs)" 'differs'

# N6: every gh call of the poll is capped, only the rung that blocked is re-polled, WAIT + ITER fits the step
sc_gh_capped() { fresh; printf '%s' '[{"databaseId":4242}]' > "$D/state/runs_cutover-inngest.yml_in_progress.json"; mapfile -t _e < <(r_env "$DEVK"); run_script "redeploy recheck" "${_e[@]}"
  local a b; a="$(grep -c '^timeout 20 .*/gh run list' "$D/timeout.log")"; b="$(grep -c '^gh run list' "$D/gh.log")"; if [[ "$a" == "$b" && "$a" -gt 0 ]]; then printf capped; else printf uncapped; fi; }
M D6.7 "N6 the 20 s cap removed from the poll's gh calls" sc_gh_capped body capped uncapped $'  gh() { timeout "$KK_GH_POLL_S" "$KK_GH_BIN" "$@"; }' $'  gh() { "$KK_GH_BIN" "$@"; }' kk_redeploy_wait
sc_rung_only() { fresh; set_state now "$(at 04:00:00)"; printf '%s' '[{"databaseId":5}]' > "$D/state/runs_kb-drift-walker.yml_in_progress.json"; mapfile -t _e < <(r_env "$KB"); run_script "redeploy recheck" "${_e[@]}"
  printf 'cutover=%s,walker=%s,sleeps=%s' "$(grep -c -- '--workflow cutover-inngest.yml' "$D/gh.log")" "$(grep -c -- '--workflow kb-drift-walker.yml' "$D/gh.log")" "$(nlog "$D/sleep.log" 'sleep 30')"; }
M D6.8 "N6 the rung re-poll removed (every poll runs the full ladder again): the unrelated cutover-inngest.yml is listed on every poll" sc_rung_only body "cutover=5,walker=34,sleeps=16" "cutover=85,walker=34,sleeps=16" $'    if [[ -z "$rung" ]] || kk_recheck_rung "$rung"; then' '    if true; then' kk_redeploy_wait
mut_ok "$TMP/m/gh40.body" "$BODY" 'KK_GH_POLL_S=20' 'KK_GH_POLL_S=40' && eq "D6.8a mutant: a 40 s cap per gh call no longer fits the Re-checks step (B38 turns)" "$(RECHECK_MIN="$RECHECK_MIN"; rd_fits "$(ptree gh40 "$TMP/m/gh40.body")")" '480 200 40 0'

# N7: a timed-out init reports the cause class timeout
sc_initclass() { fresh; set_state init_rc 124; mapfile -t _e < <(a_env rotate "$DEVK"); run_script apply "${_e[@]}"; grep -o 'terraform_failed cause class: [a-z_]*' <<<"$OUT" | head -1; }
M D6.9 "N7 the init exit code is no longer passed to the class: a timeout reads as other" sc_initclass body "terraform_failed cause class: timeout" "terraform_failed cause class: other" 'kk_tf_class init "$irc"' 'kk_tf_class init 1' kk_cmd_apply

# N8: the pre-write margin and the post-state worst case it does not cover
post_worst() { env -i PATH="$PATH" bash -c 'source "$1"; echo "$(( KK_RETRIES * 1 * 2 * KK_DOPPLER_READ_S + (KK_RETRIES - 1) * KK_RETRY_SLEEP_S )) $(( KK_RETRIES * 2 * 2 * KK_DOPPLER_READ_S + (KK_RETRIES - 1) * KK_RETRY_SLEEP_S )) $KK_APPLY_MARGIN_S"' _ "$1"; }
eq "D6.10 N8 the post-state worst case derives from KK_RETRIES x copies x (listing + read) x KK_DOPPLER_READ_S + the retry sleeps: 400 s for one copy, 760 s for the two kb_drift copies; the pre-write margin is the literal 240 s, documented in the script as NOT covering it" "$(post_worst "$BODY")|$(grep -c '400 s for one copy, 760 s for the two' "$BODY")" '400 760 240|1'
mut_ok "$TMP/m/ret4.body" "$BODY" 'KK_RETRIES=3' 'KK_RETRIES=4' && eq "D6.10a mutant: a fourth retry changes the derived worst case (the pinned literal turns)" "$([[ "$(post_worst "$(ptree ret4 "$TMP/m/ret4.body")")" != '400 760 240' ]] && echo differs)" 'differs'

# N10: every post-write token returns 1 from kk_prewrite_token (a post-write token added to the list would silently file nothing)
POSTWRITE_TOKENS="$(LC_ALL=C comm -23 <(tr ' ' '\n' <<<"$TOKENS" | LC_ALL=C sort) <(tr ' ' '\n' <<<"$PREWRITE_TOKENS" | LC_ALL=C sort) | tr '\n' ' ')"
pw_rc() { env -i PATH="$PATH" bash -c 'source "$1"; kk_prewrite_token "$2"; echo $?' _ "$1" "$2"; }
pw_neg_bad() { local t r=""; for t in $POSTWRITE_TOKENS; do [[ "$(pw_rc "$1" "$t")" == 1 ]] || r="$r $t"; done; printf '%s' "$r"; }
eq "D6.11 N10 every token that is NOT one of the 14 pre-write tokens (the other 24 of the 38, rotate_ok_no_redeploy, apply_failed, post_hash_unreadable, value_unchanged, copies_differ, partial_absent_state, job_cancelled ... among them) returns 1 from kk_prewrite_token" "$(wc -w <<<"$POSTWRITE_TOKENS" | tr -d ' ')|$(pw_neg_bad "$BODY")" '24|'
mut_ok "$TMP/m/pw.body" "$BODY" '|approval_environment_unprotected) return 0 ;;' '|approval_environment_unprotected|apply_failed) return 0 ;;' && eq "D6.11a mutant: apply_failed added to the pre-write list is seen" "$(pw_neg_bad "$(ptree pw "$TMP/m/pw.body")")" ' apply_failed'
# N10: the confirm neutralizer is scoped to the stop sentence
# D6.12 drives the REAL scan_streams (V3), in a subshell with its own TMP so the suite's scan/run census (D9.1) and leak log are untouched:
# d612_entries <ALL text> [function-definition override] -> the number of leak-log entries scan_streams records for that text
d612_entries() {
  local t; t="$(mktemp -d "$TMP/d612.XXXXXX")"
  ( TMP="$t"; D="$t"; STREAMS="$t/streams"; ALL="$1"; SCAN_ASSERT=1; LAST_LABEL=d612; RT=x
    : > "$t/scans.cnt"; : > "$t/leaks.log"; : > "$t/refusals.seen"; : > "$STREAMS"
    [[ -n "${2:-}" ]] && eval "$2"
    scan_streams; wc -l < "$t/leaks.log" | tr -d ' ' )
}
CONF45='confirm=ROTATE-KB_DRIFT_INGEST_SIGNING_KEY-YYYY-MM-DD'; HEX64="$(printf '%064d' 0)"
eq "D6.12 N10 scan_streams neutralizes the confirm placeholder on a stop-sentence line only: the same 45-character run on a non-stop line is a leak entry, with key-shaped bytes on a non-stop line is a leak entry, a stop-sentence line carrying a 64-hex value is still an entry, and the bare stop sentence is clean" \
  "$(d612_entries "x $CONF45")|$(d612_entries "x $CONF45 $HEX64")|$(d612_entries "STOP: do not re-run the failed jobs. $CONF45 $HEX64")|$(d612_entries "STOP: do not re-run the failed jobs. $CONF45")" '1|1|1|0'
D612_WIDE="$(declare -f scan_streams | sed 's#neutralize_confirm <<<#sed -E "s/confirm=ROTATE-[A-Z_]+-YYYY-MM-DD/confirm=CONFIRM/g" <<<#')"
eq "D6.12b mutant: a scan_streams that inlines a global (not stop-line-scoped) neutralizer hides the non-stop confirm run, so the row's first field turns" "$([[ "$D612_WIDE" != "$(declare -f scan_streams)" ]] && d612_entries "x $CONF45" "$D612_WIDE")" '0'

# N12: the kb budget pin sees a missing Re-checks term
mut_ok "$TMP/m/bud.body" "$BODY" 'KK_RECHECK_STEP_S=600' 'KK_RECHECK_STEP_S=0' && eq "D6.13 N12 mutant: dropping the Re-checks term from the budget turns B31b" "$([[ "$(bud2_of "$(ptree bud "$TMP/m/bud.body")")" != '8100 6900 600 6300' ]] && echo differs)" 'differs'

# N13 (#12299): the fixture's stale prd_terraform injection is load-bearing on the clear leg — drop the shadow export and
# the injected OLD token reaches the plan, show and apply calls; the -replace create rewrites it and the read-back refuses.
sc_clear_shadow() { fresh; set_state copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS stale-previous-value; run_g clear a_env rotate egress_audit_ingest_token; printf '%s:%s:inj%s' "$(v)" "$(cat "$D/state/copy_soleur_prd_EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS")" "$(nlog "$D/injected.log" .)"; }
M D6.14 "N13 the clear's empty TF_VAR shadow export removed: the stale prd_terraform tf-var injection reaches terraform at every call and the -replace create rewrites the OLD token" sc_clear_shadow body "rotate_ok::inj1" "previous_not_cleared:stale-prd_terraform-copy:inj4" $'  export TF_VAR_egress_audit_ingest_token_previous=""\n' '' kk_cmd_clear

# --- #11927 (Guard 2, F1): a listed key with a copy outside soleur/dev fails SAFE. A temporary KK_COPIES (a COPY of the script with a
# prd row added to inngest_signing_key_dev): the runtime predicate returns 1 (the key would redeploy), the membership predicate still
# holds, and the guard refuses internal_error for that dispatched key BEFORE the report and every output but go=false. The apply and
# notify on the same copy must not treat the key as no-redeploy either (each reads the runtime predicate, never membership alone).
BASE_BODY=""; BASE_SIB=""
NR_ROW="  'inngest_signing_key_dev|soleur|dev|INNGEST_SIGNING_KEY|doppler_secret.inngest_signing_key_dev'"
mt kkprd body "$NR_ROW" "$NR_ROW"$'\n'"  'inngest_signing_key_dev|soleur|prd|INNGEST_SIGNING_KEY|doppler_secret.inngest_signing_key_dev'"; RT_KKPRD="$MT_TREE"
nr_pred() { env -i PATH="$PATH" bash -c 'source "$1"; kk_no_redeploy inngest_signing_key_dev; a=$?; kk_no_redeploy_listed inngest_signing_key_dev; b=$?; kk_no_redeploy inngest_event_key_dev; printf "%s,%s,%s" "$a" "$b" "$?"' _ "$1/scripts/key-rotate.sh"; }
eq "D7.1 F1 the temporary KK_COPIES with a prd copy on a listed key: kk_no_redeploy returns 1 there (0 on the real script), the membership predicate still returns 0, an untouched member still returns 0" "$(nr_pred "$RT_REAL")|$([[ -n "$RT_KKPRD" ]] && nr_pred "$RT_KKPRD")" '0,0,0|1,0,0'
fresh; RT="${RT_KKPRD:-$RT_REAL}" guard_row D7.2 "F1 the guard on that copy refuses the dispatched listed key whose copies are not all soleur/dev" internal_error inngest_signing_key_dev
eq "D7.2b F1 the refusal comes before every output but go=false: no run_redeploy, run_apply or guard_epoch on record, go=false, no column summary line, no guard check report" "$(grep -c '^run_redeploy=' "$D/gh_output")|$(grep -c '^run_apply=' "$D/gh_output")|$(grep -c '^guard_epoch=' "$D/gh_output")|$(out_of go)|$(grep -c 'KK_NO_REDEPLOY_KEYS column' "$D/summary")|$(grep -c 'key-rotate check ' <<<"$OUT")" '0|0|0|false|0|0'
fresh; RT="${RT_KKPRD:-$RT_REAL}" run_g guard g_rotate inngest_event_key_dev
eq "D7.3 F1 the check is scoped to the dispatched key: on the same copy an untouched member (inngest_event_key_dev) still passes and skips its redeploy" "$(guard_pass && echo pass)|$(out_of run_redeploy)" 'pass|false'
# the apply on that copy: a world in which the prd copy changes with the dev one (its first read, the pre-state, returns the old value;
# the post-state reads the value the stub's first apply writes), so the apply reaches its last act - it must end like a prd key (no
# verdict, the redeploy leg next), never rotate_ok_no_redeploy
st_kkprd_world() { set_state copy_soleur_prd_INNGEST_SIGNING_KEY "new1$(printf 'e%.0s' {1..40})"; set_state old_soleur_prd_INNGEST_SIGNING_KEY "${OLD_PFX}-soleur-prd-INNGEST_SIGNING_KEY"; set_state lag_soleur_prd_INNGEST_SIGNING_KEY 1; }
fresh; st_kkprd_world; RT="${RT_KKPRD:-$RT_REAL}" run_g apply a_env rotate inngest_signing_key_dev
eq "D7.4 F1 the apply on that copy (the column reads the key, its copies are not all soleur/dev) lands the write and ends WITHOUT the no-redeploy green: no verdict exported, the redeploy-leg-next line, the green token nowhere" "$RC|$(tfapplied)|$(out_of write_started)|$(verdict_of)|$(grep -c 'the redeploy leg is next' <<<"$OUT")|$(grep -c 'rotate_ok_no_redeploy' <<<"$ALL")" '0|1|true||1|0'
RT="${RT_KKPRD:-$RT_REAL}" nrow_cc D7.5 "F1 notify on that copy: apply success with the green token and the redeploy skipped does NOT close (the close arm reads the runtime predicate): files job_cancelled, closes nothing, F3 exits 1" \
  "key-rotate inngest_signing_key_dev job_cancelled (run 9001);" "" 1 inngest_signing_key_dev inngest_signing_key_dev success true rotate_ok_no_redeploy skipped ""
RT="${RT_KKPRD:-$RT_REAL}" nrow_cc D7.6 "F1+F4 notify on that copy: the apply CANCELLED after exporting the green token files job_cancelled, closes nothing, exit 0" \
  "key-rotate inngest_signing_key_dev job_cancelled (run 9001);" "" 0 inngest_signing_key_dev inngest_signing_key_dev cancelled true rotate_ok_no_redeploy skipped ""
eq "D7.6b F4 on that copy the issue does NOT carry the value-landed, close-this-issue sentence" "$(grep -cF -- "$NR_LANDED" "$D/issue_body_1.md" 2>/dev/null)|$(nlog "$D/issues_created.log" .)" '0|1'
# the "or it has none" half of the predicate: a temporary KK_COPIES with inngest_event_key_dev's only row removed (listed, zero copies)
mt kknocopy body $'\n  \'inngest_event_key_dev|soleur|dev|INNGEST_EVENT_KEY|doppler_secret.inngest_event_key_dev\'' ''; RT_KKNOC="$MT_TREE"
nr_pred0() { env -i PATH="$PATH" bash -c 'source "$1"; kk_no_redeploy inngest_event_key_dev; a=$?; kk_no_redeploy_listed inngest_event_key_dev; printf "%s,%s" "$a" "$?"' _ "$1/scripts/key-rotate.sh"; }
eq "D7.7 F1 a listed key with ZERO KK_COPIES rows: kk_no_redeploy returns 1 (0 on the real script), membership still 0" "$(nr_pred0 "$RT_REAL")|$([[ -n "$RT_KKNOC" ]] && nr_pred0 "$RT_KKNOC")" '0,0|1,0'
fresh; RT="${RT_KKNOC:-$RT_REAL}" guard_row D7.8 "F1 the guard on that copy refuses the dispatched listed key that has no copy" internal_error inngest_event_key_dev

# --- final accounting for the whole run
sleep 0.2
SCAN_N="$(wc -l < "$TMP/scans.cnt" | tr -d ' ')"; RUN_N="$(wc -l < "$TMP/runs.cnt" | tr -d ' ')"
eq "D9.1 NO-STREAM (whole suite incl. mutation scenarios): the number of stream scans equals the number of run_script calls ($RUN_N)" "$SCAN_N" "$RUN_N"
eq "D9.2 NO-STREAM (whole suite): zero leaks outside the deliberate control and issue-leak scenarios" "$(wc -l < "$TMP/leaks.log" | tr -d ' ')$([[ -s "$TMP/leaks.log" ]] && printf ' [%s]' "$(head -c 300 "$TMP/leaks.log" | tr '\n' ';')")" '0'
eq "D9.4 N10 every run on a non-mutant tree, section D included, is free of fake refusals (the strict fakes log each unmodelled call)" "$(wc -l < "$TMP/refusals.seen" | tr -d ' ')" '0'
[[ -z "$MUT_FAIL" ]] && ok "D9.3 every mutation landed (exactly-once anchor, bash -n, inside the target function)" || bad "D9.3 mutations that did not land" "$MUT_FAIL"

printf '\n=== %d passed, %d failed ===\n' "$PASS" "$FAIL"
FLOOR=711
if (( PASS + FAIL < FLOOR )); then
  printf 'FAIL ANTI-VACUITY: %d assertions ran, floor is %d\n' $((PASS + FAIL)) "$FLOOR" >&2
  exit 1
fi
if (( PASS + FAIL > FLOOR )); then
  printf 'FAIL FLOOR DRIFT: %d assertions ran but FLOOR is %d - set FLOOR=%d (the floor is the real count)\n' $((PASS + FAIL)) "$FLOOR" $((PASS + FAIL)) >&2
  exit 1
fi
exit $(( FAIL > 0 ))
