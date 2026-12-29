#!/usr/bin/env bash
# Wiring suite for the bastion REPLACE route's reusable body (#12879, ADR-327 step 2b; CTO ruling Q-R4).
#
# The gate, boot-verify and readiness libraries have their own suites. THIS suite pins that the
# workflow calls them the way their properties assume.
#
# WHAT IT GUARDS
#   A. WRITES, by execution. run_step audits the stub logs and GITHUB_ENV after EVERY body it runs, in every
#      group and on every path a row drives, so no row can skip it (W-<group> lines). The writes the audit
#      accepts: terraform apply (of the saved plan file, once) in apply; POST poweroff of the fixtures' new
#      server (once) in verify and cancel_poweroff; gh issue create and its three edits (once each) in verify and cancel_poweroff. Each step's
#      terraform subcommands and GITHUB_ENV names are closed tables. The stubs REFUSE what they do not model
#      and log a marker the audit reads: terraform (only from the root module unless -chdir is given; init only
#      as `-input=false -lockfile=readonly`; plan only with -out; show and apply only of the saved plan file;
#      state list; the two outputs), doppler (only soleur/prd_terraform, only `run -- terraform` and
#      `secrets get <name> --plain`), curl (a GET of the
#      bastion's servers, a firewall or an action; the one POST above), gh, ssh-keygen, the clients and
#      interpreters listed by name below, and any other command name WITHOUT a slash
#      (command_not_found_handle). What the stubs never see is residuals 2 and 4.
#   B. The whole step order, under six scenarios: L success, LP plan_only, LG gate ABORT, LF apply failed
#      (verify runs the REAL power-off code), LC cancelled during the apply, LM Require main refused (an empty
#      workspace: nothing was checked out). Each step runs when its parsed if: holds; the executed steps, their
#      exits and the writes made are EXACT. GITHUB_ACTIONS is true.
#   C. STRUCTURE, from the PARSED workflow (python3 -I + yaml.safe_load, the way GitHub reads it):
#      S1 the job's environment; the exact permissions maps (workflow and job); no continue-on-error; no
#         job-level if: (Q-R6); no shell:/defaults; no run: block interpolates ${{ }} (so the bodies executed
#         here are the bytes the runner executes)
#      S2 the full step list, a closed set, and the order by id, Require main first
#      S3 the exact if: strings; no if: before the plan summary
#      S4 the words that spell terraform (a quote or backslash may precede the word), by step and subcommand:
#         one plan, one apply, the apply's only positional argument "$PLAN_DIR/tfplan"; no mutating verb
#      S5 every consumed steps.X.outputs.Y is written by step X; every steps.X.outcome names a real step
#      S8 the plan files (Q-R8): umask 077; the lines that spell tfplan; the step uses: are closed
#      S9 closed sets read from the YAML: exactly two jobs, the apply job and the first-boot rehearsal it needs
#         (#12942); the rehearsal equals infra-validation.yml's own job minus needs:/if:, compared PARSED; the
#         top-level keys, on: (inputs' types and defaults included), the two callers' uses: lines, workflow env:, job keys (so no container:, job env:, services:), runs-on, step keys,
#         step env: names and with: blocks (so no BASH_ENV, PATH or checkout ref: there). The rest of S9 (sources, network sites, terraform mentions,
#         indirection, expanded commands, runner variables) is a best-effort TRIPWIRE over the body TEXT: it
#         reddens the literal spellings its patterns list, in executed and unexecuted branches alike, and
#         nothing else. It is not a shell parser and proves no absence: residual 3.
#      S10 bastion-host-create.yml: the full step list, the exact permissions maps, no continue-on-error,
#         preids' if:, PRE_IDS bound from it in verify and cancel, S5 over its own job; the same closed
#         top level, on:, jobs, job keys, needs and rehearsal as S9; every step minus its name and body equals a
#         literal list; every line spelling terraform, GITHUB_ENV/PATH, BASH_ENV, TF_* (not TF_VAR_*), refresh or
#         COMMIT_SHA equals a literal list; no run: block interpolates ${{ }}. A text tripwire, like S9's: residual 3.
#      S9/S10 the two validate bodies equal a literal, line for line (comments and indentation aside).
#      S11 the raw bytes of both workflows hold no word `9421` (#13127); an unreadable or empty file is RED.
#   D. REFUSALS and records, by execution: the main-only, tier_b, confirm and pin refusals; the dispatch tie in
#      BOTH workflows (plan_only takes the bare token, a real run the token @ this run's commit on its first
#      attempt) and the summary that prints the value to copy; the confirm text never reaches a workflow command;
#      gate ABORT and stock refusal stop the plan; every refusal the TOCTOU
#      step names, and pre_ids from the FRESH read; the masks, and that they precede the gate; the SENTRY_DSN
#      refusals, with doppler's stderr withheld, in BOTH workflows; the create preids step's values and
#      refusals, and verify and cancel fed from its output; the cancel step's own verdict (Q-R7), the
#      summary's line per power-off and comment verdict, a distinct line per cancel verdict (unknown ones
#      included), the cancelled warning and the three red exits, in BOTH workflows; mode 600 plan files; the anchor is now; the cleanup deletes exactly the plan
#      directory. NO SECRET PRINTED: the fixture plan seeds a distinct SYNTHSECRET- marker in prior_state,
#      planned_values, before, after and resource_drift host-key fields, the plan variables, user_data,
#      outputs, the plan file and its text rendering (the doppler fakes seed two more); after EVERY body the
#      audit refuses one in its output, summary, step outputs or GITHUB_ENV, an ::add-mask:: line of the plan
#      step excepted.
#   E. Mutation rows: each edits a temp copy EXACTLY ONCE (count == 1 and the copy differs) and must turn its
#      named check RED; one row is labelled EQUIVALENT with its reason and must stay green.
#
# RESIDUALS: what it does NOT see, and what does
#   1. A sourced helper file changed to write. bastion-host-replace-gate.sh, stock-preflight-gate.sh and
#      tf-redact-random-ids.sh run here as fakes; bastion-boot-verify.sh, bearer-curl.sh and
#      bastion-birth-readiness.sh run for real, on the paths taken here only. Covered by those libraries' own
#      suites (test-bastion-host-replace-gate.sh, test-bastion-boot-verify.sh, the stock-gate suites) and code
#      review.
#   2. A command word containing a SLASH, even in an executed branch: bash never calls
#      command_not_found_handle for it, so a path the fake workspace lacks logs nothing here and is a real file
#      on the runner, and a relative or absolute path to a real tool runs that tool. A sourced file the fake
#      workspace lacks, or whose name is built at run time, logs nothing either. Covered by code review only.
#   3. In a branch NO row executes (a live answer the fixtures do not give, an environment value the harness
#      does not set, a date or a random test), anything the S4/S8/S9 text patterns do not spell. Known escapes,
#      by measurement: a command or `.` in a case arm, after an assignment, redirect, `command` or `time`
#      prefix, inside backticks, after elif; a word assembled at run time; a deleted mention that compensates an
#      added one in a per-step count; a split word the S4 scan does not join; an unlisted interpreter or client
#      (pwsh, docker, python3.12), a readarray -C callback, PATH+=; dynamically named or sourced files.
#      Covered by code review only. In an executed branch a command name without a slash reaches the stubs.
#   4. A process that detaches AND closes the body's output, then writes after the step ends. Code review only.
#   5. File writes that are not GITHUB_ENV (outside the plan directory's delete row), a body that reads the
#      harness's own variables to hide from it, and a secret printed in another form (encoded, cut, recased):
#      the audit looks for the literal marker. What terraform itself prints is not judged: the stub prints
#      nothing secret-shaped but the text rendering, and the redactor is a fake.
#   6. The composite ./.github/actions/infra-credentials and the two pinned actions are never run (the
#      uses: pins are closed by S8). record_pin's refusal of a pin that did not read back is not driven.
#   7. bastion-host-create.yml: the bodies run here are its validate, Extract, init, plan-only stop, preids,
#      verify, cancel and summary steps, with the same audit, and its structure is S10's rows plus the two-file
#      scans of S7, S8 and S11. Its plan and apply bodies, its other refusals before them and its pin record
#      are not run by this suite, and S9's text tripwire does not read it.
#      Other suites read that file (the birth-gate suite, observability AC8e, terraform-target-parity, the
#      census); this suite makes no claim for them.
#
# HOW THE BODIES RUN. Extracted from the parsed workflow, under `env -i` with a PATH that is ONLY a stub
# directory (a whitelist of real coreutils and jq, the stubs above) and a fake workspace. Each step's
# environment is its OWN parsed env: (plus the workflow env:), with every ${{ }} resolved from ONE context
# table (BASE_CTX, overridden per row with @expr=value); an expression missing from the table, or a harness
# value for a key the step's env: sets, refuses the run (RED). The harness supplies only runner and job env
# (GITHUB_*, RUNNER_TEMP, the GITHUB_ENV exports, HCLOUD_TOKEN) and the stub knobs.
#
# ANTI-VACUITY (ADR-193). The positive control, the control-is-GREEN verdict, the duplicate-id check
# and the exact floors report by printf + exit 1, never through pass()/fail(). Every helper that owns
# a verdict (v, vv, refused, not_echoed, tie_summary, run_step's refusals, the write audit, mut, equiv, smut) is driven with a
# must-fail input (CONTROLS) whose counters unwind with its subshell. Four suite-helper mutants (smut) run
# a mutated COPY of this suite (BHRW_META=1, which skips the smut rows themselves) and must exit non-zero on
# the named control line. The smut floor is a literal outside the branch that runs them, so a run that skips
# them (BHRW_META=1 inherited, the branch disabled) exits non-zero: a meta child is never a passing run.
#
# Run: bash tests/scripts/test-bastion-host-replace-workflow.sh
# shellcheck disable=SC2016 # single-quoted programs and expected literals hold $-text on purpose
set -uo pipefail
unset GITHUB_ACTIONS
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="$HERE/$(basename "${BASH_SOURCE[0]}")"
REPO="$(cd "$HERE/../.." && pwd)"
RWF="$REPO/.github/workflows/bastion-host-replace.yml"
CWF="$REPO/.github/workflows/bastion-host-create.yml"
BASH_BIN="$(command -v bash)"
WORK="$(mktemp -d "${TMPDIR}/bhr-workflow.XXXXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT
NAME=test-bastion-host-replace-workflow
# Canonical assert_fixture_dir: byte-identical copy (fixture-scan.py requires the verbatim body).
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
die() { printf '%s: FAIL (%s)\n' "$NAME" "$1" >&2; exit 1; }

passes=0 fails=0 cases=0
pass() { cases=$((cases + 1)); passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { cases=$((cases + 1)); fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; }

# ── Positive control: pass() and fail() each move their own counter and the case count ────────
pc="$(passes=0 fails=0 cases=0; pass x >/dev/null; fail y >/dev/null; printf '%s %s %s' "$passes" "$fails" "$cases")"
[[ "$pc" == "1 1 2" ]] || die "CONTROL positive control: pass()/fail() counters read '${pc}', want '1 1 2'"
echo "positive control: pass() and fail() both move their own counters"

for f in "$RWF" "$CWF"; do
  [[ -f "$f" ]] || die "workflow missing: ${f#"$REPO"/}"
done

# ── The parsed-workflow helper ────────────────────────────────────────────────────────────────
PY="$WORK/wf.py"
cat > "$PY" <<'PY'
import glob, os, re, sys
from collections import Counter

def load(p):
    import yaml  # not at the top: `mutate` parses no YAML and runs once per mutation row
    with open(p) as fh:
        return yaml.load(fh, Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))

def job_of(doc, name):
    return ((doc or {}).get("jobs") or {}).get(name) or {}

def strip(run):
    return "\n".join(l for l in str(run or "").split("\n") if not l.lstrip().startswith("#"))

def logical(text):
    return re.sub(r"\\\n", " ", text)

def emit(cid, ok, detail=""):
    print(("OK %s" % cid) if ok else ("RED %s %s" % (cid, detail)).rstrip())

def slug(s):
    return re.sub(r"[^a-z0-9]+", "-", str(s).lower()).strip("-")[:48]

def step_key(st, i):
    if st.get("id"):
        return str(st["id"])
    if st.get("name"):
        return "n-" + slug(st["name"])
    return "step%02d" % i

def envstr(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    return "" if v is None else str(v)

def extract(wf, job, outdir):
    # Every run: step, keyed by id (else its name): body, working-directory, and its OWN env: as
    # NUL-separated KEY=VALUE records with the ${{ }} expressions left for the harness to resolve.
    os.makedirs(outdir, exist_ok=True)
    doc = load(wf)
    with open(os.path.join(outdir, "_wf.env"), "w") as fh:
        for k, v in ((doc or {}).get("env") or {}).items():
            fh.write("%s=%s\0" % (k, envstr(v)))
    keys = []
    for i, st in enumerate(job_of(doc, job).get("steps") or []):
        if "run" not in st:
            continue
        k = step_key(st, i)
        if k in keys:
            k = "%s-%02d" % (k, i)
        keys.append(k)
        with open(os.path.join(outdir, k + ".sh"), "w") as fh:
            fh.write(str(st["run"]))
        with open(os.path.join(outdir, k + ".wd"), "w") as fh:
            fh.write(str(st.get("working-directory") or ""))
        with open(os.path.join(outdir, k + ".if"), "w") as fh:
            fh.write(envstr(st.get("if")))
        with open(os.path.join(outdir, k + ".env"), "w") as fh:
            for ek, ev in (st.get("env") or {}).items():
                fh.write("%s=%s\0" % (ek, envstr(ev)))
    with open(os.path.join(outdir, "_order"), "w") as fh:
        fh.write("\n".join(keys) + "\n")

ORDER = ["require_main", "creds", "tier_b", "validate", "readiness", "read", "plan", "plan_summary",
         "toctou", "boot_anchor", "apply", "verify", "cancel_poweroff", "record_pin", "connector", "summary", "cleanup"]
# The full step list, a closed set: a run: step by its key (id, else n-<name slug>), any other by id or uses.
STEP_LIST = ["require_main", "actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5",
             "hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85", "creds", "tier_b", "validate",
             "readiness", "n-generate-ephemeral-ssh-public-key-for-var-ssh-ke", "n-verify-required-secrets-present",
             "n-extract-r2-backend-credentials-assert-sentry-dsn", "n-terraform-init", "read", "plan", "plan_summary",
             "toctou", "boot_anchor", "apply", "verify", "cancel_poweroff", "record_pin", "connector", "summary", "cleanup"]
USES = ["actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5",
        "hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85", "./.github/actions/infra-credentials"]
IFS = {
    "plan_summary": "always()",
    "toctou": "inputs.plan_only != true",
    "boot_anchor": "inputs.plan_only != true",
    "apply": "inputs.plan_only != true",
    "verify": "${{ !cancelled() && (steps.apply.outcome == 'success' || steps.apply.outcome == 'failure') && inputs.plan_only != true }}",
    "cancel_poweroff": "${{ cancelled() && steps.apply.outcome != 'skipped' && steps.verify.outcome != 'success' && inputs.plan_only != true }}",
    "record_pin": "${{ !cancelled() && steps.verify.outcome == 'success' }}",
    "connector": "${{ !cancelled() && steps.verify.outcome == 'success' }}",
    "summary": "always()",
    "cleanup": "always()",
}
# Pin 4, a CLOSED set: every word `terraform` in the job, as (step key, subcommand). record_pin's third
# `output` is its error message ("Read both with terraform output ..."), reviewed text.
TF_SITES = Counter({("n-terraform-init", "init"): 1, ("plan", "plan"): 1, ("plan", "show"): 2, ("apply", "apply"): 1,
                    ("record_pin", "output"): 3, ("summary", "state list"): 1})
TF_WORD = re.compile(r"""(?<![\w.-])['"\\]?terraform(?![\w-])""")
MUTATING = re.compile(r"(?<![\w])-?(destroy|import|taint|untaint|force-unlock|refresh-only)(?![\w-])"
                      r"|(?<![\w-])state\s+(rm|mv|push|replace-provider)(?![\w-])")
# Q-R8: every comment-stripped logical line naming tfplan (whitespace collapsed), a CLOSED list.
TFPLAN_LINES = [
    ('plan', 'doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform plan -no-color -input=false -out="$PLAN_DIR/tfplan" "${replace_args[@]}" -target=\'tls_private_key.bastion_host_ssh\' -target=\'hcloud_firewall.bastion\' -target=\'hcloud_server.bastion\' -target=\'hcloud_server_network.bastion\' -target=\'hcloud_firewall_attachment.bastion\' -var="ssh_key_path=${CI_SSH_PUB}" 2>&1 | tf_redact_random_ids'),
    ('plan', 'terraform show -no-color "$PLAN_DIR/tfplan" > "$PLAN_DIR/tfplan.txt"'),
    ('plan', 'terraform show -json "$PLAN_DIR/tfplan" > "$PLAN_DIR/tfplan.json"'),
    ('plan', 'rc=0; keys="$(jq -r \'.. | objects | to_entries[] | select(.key | startswith("private_key_")) | .value | strings\' "$PLAN_DIR/tfplan.json")" || rc=$?'),
    ('plan', 'rc=0; tok="$(jq -r \'.variables.bastion_betterstack_logs_token.value // empty | strings\' "$PLAN_DIR/tfplan.json")" || rc=$?'),
    ('plan', 'if ! bastion_host_replace_gate "$PLAN_DIR/tfplan.json" "$EXPECTED_ID" "$PLAN_DIR/hetzner-servers.json"; then'),
    ('plan', 'grep -E \'will be destroyed|must be replaced|will be updated in-place|Plan:\' "$PLAN_DIR/tfplan.txt" | head -30 >&2'),
    ('plan', 'if ! stock_preflight_gate tfplan.json; then'),
    ('plan', 'if ! ci_key_rotation_gate "$PLAN_DIR/tfplan"; then'),
    ('plan', 'grep -E \'^Plan:\' "$PLAN_DIR/tfplan.txt" || true'),
    ('plan_summary', 'if [[ "${PLAN_OUTCOME}" == success && -f "${PLAN_DIR:-/nonexistent}/tfplan.json" ]]; then'),
    ('plan_summary', 'jq -r \'.resource_changes[] | select((.change.actions | index("no-op")) == null and (.change.actions | index("read")) == null) | "- `\\(.change.actions | join(","))` `\\(.address)`"\' "$PLAN_DIR/tfplan.json"'),
    ('toctou', 'fw_id="$(jq -r \'[.resource_changes[] | select(.address == "hcloud_firewall.bastion") | .change.after.id | tostring][0] // ""\' "$PLAN_DIR/tfplan.json")"'),
    ('apply', 'bastion_connector_guard_plan "$PLAN_DIR/tfplan" || exit 1'),
    ('apply', 'ci_key_rotation_bound "$PLAN_DIR/tfplan" || exit 1'),
    ('apply', 'if ! doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform apply -no-color -input=false "$PLAN_DIR/tfplan" 2>&1 | tf_redact_random_ids; then'),
    ('apply', 'stock_recovery_report bastion-host-replace "$PLAN_DIR/tfplan.json" --probe-state'),
]
UMASK = [("read", "umask 077"), ("plan", "umask 077"), ("toctou", "umask 077")]

# S9: the closed YAML sets. Top-level keys (PyYAML reads `on` as True), the workflow env, the job keys, each
# step's env keys, the with: blocks and the sourced files.
TOP_KEYS = {"name", True, "permissions", "env", "jobs"}
WF_ENV = {"TERRAFORM_VERSION": "1.10.5", "TF_VAR_terraform_version": "1.10.5", "INFRA_DIR": "apps/web-platform/infra"}
JOB_KEYS = {"runs-on", "needs", "environment", "permissions", "timeout-minutes", "steps"}
REHEARSAL = "bastion-boot-rehearsal"
_TEXT = {"required": False, "type": "string", "default": ""}
CREATE_INPUTS = {"confirm": _TEXT, "plan_only": {"required": False, "type": "boolean", "default": False}, "reason": _TEXT}
REPLACE_INPUTS = dict(CREATE_INPUTS, expected_bastion_server_id=_TEXT)
ON_SECRETS = {"DOPPLER_TOKEN_INFRA_PRIVILEGED": {"required": True}, "DOPPLER_TOKEN": {"required": False}, "SENTRY_ACTIONS_RO_TOKEN": {"required": False}}
STEP_KEYS = {"name", "id", "if", "env", "uses", "with", "run", "working-directory", "timeout-minutes"}
STEP_TIMEOUTS = {"connector": 5}  # no other step has a time limit of its own
STEP_ENV = {
    "tier_b": "CRED_SOURCE", "validate": "COMMIT_SHA CONFIRM_RAW EXPECTED_ID_RAW PLAN_ONLY RUN_ATTEMPT", "readiness": "SENTRY_ACTIONS_RO_TOKEN",
    "n-verify-required-secrets-present": "DOPPLER_TOKEN_CHECK",
    "n-extract-r2-backend-credentials-assert-sentry-dsn": "DOPPLER_CONFIG DOPPLER_PROJECT DOPPLER_TOKEN",
    "plan": "DOPPLER_TOKEN EXPECTED_ID SENTRY_ACTIONS_RO_TOKEN", "plan_summary": "COMMIT_SHA EXPECTED_ID PLAN_ONLY PLAN_OUTCOME",
    "toctou": "DOPPLER_TOKEN EXPECTED_ID", "apply": "DOPPLER_TOKEN SENTRY_ACTIONS_RO_TOKEN",
    "verify": "APPLY_OUTCOME BOOT_TRAIL_SINCE DOPPLER_TOKEN GH_TOKEN PRE_IDS RUN_URL SENTRY_ACTIONS_RO_TOKEN",
    "cancel_poweroff": "DOPPLER_TOKEN GH_TOKEN PRE_IDS RUN_URL SENTRY_ACTIONS_RO_TOKEN", "record_pin": "DOPPLER_TOKEN SERVER_ID",
    "connector": "BOOT_TRAIL_SINCE PRE_IDS SENTRY_ACTIONS_RO_TOKEN SERVER_ID",
    "summary": "APPLY_OUTCOME CANCEL_COMMENT_RESULT CANCEL_COMMENT_TARGET CANCEL_POWEROFF COMMENT_RESULT COMMENT_TARGET CONNECTOR_OUTCOME CONNECTOR_RESULT DOPPLER_TOKEN EXPECTED_ID PLAN_ONLY PLAN_OUTCOME POWEROFF_RESULT"
               " PRE_IDS REASON RUN_STATUS SERVER_ID VERIFY_OUTCOME",
}
WITH = [{"terraform_version": "${{ env.TERRAFORM_VERSION }}", "terraform_wrapper": False},
        {"doppler-token-infra-privileged": "${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}",
         "doppler-token-legacy": "${{ secrets.DOPPLER_TOKEN }}",
         "doppler-token-tf": True}]  # #13626: the job plans the doppler-provider web root
WSL, WTL = "${GITHUB_WORKSPACE}/scripts/lib/", "${GITHUB_WORKSPACE}/tests/scripts/lib/"
SOURCES = Counter([("readiness", WSL + "bastion-birth-readiness.sh"), ("read", WSL + "bastion-boot-verify.sh"),
                   ("plan", WTL + "tf-redact-random-ids.sh"), ("plan", WTL + "bastion-host-replace-gate.sh"),
                   ("plan", WTL + "stock-preflight-gate.sh"), ("toctou", WSL + "bastion-boot-verify.sh"),
                   ("toctou", WTL + "bastion-host-replace-gate.sh"),
                   ("apply", WTL + "tf-redact-random-ids.sh"), ("apply", WTL + "jump-holder-gate.sh"), ("apply", WTL + "bastion-host-replace-gate.sh"), ("apply", WTL + "stock-preflight-gate.sh"),
                   ("verify", WSL + "bastion-boot-verify.sh"), ("cancel_poweroff", WSL + "bastion-boot-verify.sh"),
                   ("connector", WSL + "bastion-boot-verify.sh"),
                   ("summary", WSL + "bastion-boot-verify.sh"), ("summary", WTL + "bastion-host-replace-gate.sh")])
# `source X`, or `. X` where a command can start (not jq's `then . else`).
SOURCE = re.compile(r"(?<![\w./-])source\s+(\S+)|(?:^|[;&|({!]|\b(?:then|do|else|if|while|until)\b)[ \t]*\.[ \t]+(?!else\b)(\S+)", re.M)
# The TRIPWIRE patterns (residual 3): literal spellings only, in whatever branch. Read from the text with every
# quote and backslash removed, so terra""form and cu\\rl are the words they run as.
SITES = Counter({("read", "_bbv_servers_doc"): 1, ("toctou", "_bbv_servers_doc"): 1, ("toctou", "bc_curl"): 1,
                 ("toctou", "api.hetzner.cloud"): 1, ("summary", "_bbv_servers_doc"): 1,
                 ("verify", "bastion_boot_verify"): 1, ("connector", "bastion_connector_verify"): 1, ("cancel_poweroff", "_bbv_poweroff"): 1, ("cancel_poweroff", "_bbv_file_alert"): 1,
                 ("n-extract-r2-backend-credentials-assert-sentry-dsn", "doppler secrets get"): 3,
                 ("plan", "doppler run --preserve-env"): 1, ("apply", "doppler run --preserve-env"): 1,
                 ("record_pin", "doppler run --preserve-env"): 2, ("summary", "doppler run --preserve-env"): 1})
SITE = re.compile(r"(?<![\w-])(?:bc_\w+|_bbv_\w+|_bc_\w+|bastion_boot_verify|bastion_connector_verify|gh(?![\w-])|curl(?![\w-])|doppler\s+\S+(?:\s+\S+)?|api\.hetzner\.cloud)")
TF_MENTIONS = {"n-extract-r2-backend-credentials-assert-sentry-dsn": 5, "n-terraform-init": 1, "plan": 4, "apply": 2, "record_pin": 5, "summary": 2}
# Some words that run a command the sites above cannot name, some other network or cloud clients, an absolute path to
# a tool, a raw socket, a PATH change, a background job, an ANSI-C quoted word, the suite's own stub names.
INDIRECT = re.compile(r"(?<![\w./-])(?:eval|exec|bash|sh|dash|zsh|ksh|python3?|perl|ruby|node|php|hcloud|tofu|opentofu|terragrunt|wget|nc|ncat|socat"
                      r"|openssl|ssh|scp|rsync|git|aws|xargs|builtin|enable|trap|alias|compgen|type|hash|nohup|setsid|disown|coproc|timeout|sudo|find|env"
                      r"|awk|sed|declare|mapfile|busybox)(?![\w.:-])|\bcommand\s+-|\bSTUB_|(?<![\w])PATH=|\bGITHUB_PATH\b|/dev/(?:tcp|udp)"
                      r"|(?<![\w.}])/(?:usr|bin|sbin|opt|home|root|proc|snap|var)/|(?<![&>|<])&(?![&>\d])")
ANSI_C = re.compile(r"\$'")
# A command word that is itself an expansion, after the prefixes listed here. Every reviewed site is an operand, not a command: a [[ ]] test,
# jq text, or the argument of rm -rf --.
EXPANDED = re.compile(r"(?:^|[;|&!{(]|\b(?:then|do|else|if|while|until)\b|\s--)[ \t]*\"?\$[\w({][^\n]{0,24}", re.M)
EXPANDED_OK = Counter([("cleanup", '& "${PLAN_DIR}" == "${RUNNER_'), ("cleanup", '-- "${PLAN_DIR}"'),
                       ("record_pin", '! "$fp" =~ ^SHA256:[A-Za-z0-9'), ("record_pin", '! "$ip" =~ ^10\\.0\\.1\\.[0-9]{1'),
                       ("toctou", "($a[0] | p) == ($b[0] | p)'"), ("toctou", '| "$(jq \'.servers | length\' "'),
                       ("toctou", '| $s == [] or ($pin != "none')])
RUNNER_ENV = {"GITHUB_REF", "GITHUB_ENV", "GITHUB_OUTPUT", "GITHUB_STEP_SUMMARY", "GITHUB_WORKSPACE", "RUNNER_TEMP"}

PERMS = {"contents": "read"}
JOB_PERMS = {"contents": "read", "issues": "write"}
# S10: the create job's full step list (the same key rule), preids between the plan-only stop and the anchor.
CREATE_STEP_LIST = ["actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5",
                    "hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85", "creds",
                    "n-require-the-tier-b-credential-source-the-power-o", "n-validate-dispatch-inputs-confirm-token",
                    "n-birth-readiness-interlock-emitter-present-boot-t", "n-generate-ephemeral-ssh-public-key-for-var-ssh-ke",
                    "n-verify-required-secrets-present", "n-extract-r2-backend-credentials-assert-sentry-dsn",
                    "n-terraform-init", "plan", "n-plan-only-stop-rehearsal", "preids", "boot_anchor", "apply", "verify",
                    "cancel_poweroff", "n-record-the-bastion-pin-server-id-host-key-finger", "summary"]

# Each create step minus its name and run, an exact list: if:, env:, with:, id:, uses:, working-directory:, shell:.
CREATE_STEP_SHAPE = [
    {'uses': 'actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5'},
    {'uses': 'hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85', 'with': {'terraform_version': '${{ env.TERRAFORM_VERSION }}', 'terraform_wrapper': False}},
    {'id': 'creds', 'uses': './.github/actions/infra-credentials', 'with': {'doppler-token-infra-privileged': '${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}', 'doppler-token-legacy': '${{ secrets.DOPPLER_TOKEN }}', 'doppler-token-tf': True}},
    {'env': {'CRED_SOURCE': '${{ steps.creds.outputs.source }}'}},
    {'env': {'CONFIRM_RAW': '${{ inputs.confirm }}', 'PLAN_ONLY': '${{ inputs.plan_only }}', 'COMMIT_SHA': '${{ github.sha }}', 'RUN_ATTEMPT': '${{ github.run_attempt }}'}},
    {'env': {'SENTRY_ACTIONS_RO_TOKEN': '${{ secrets.SENTRY_ACTIONS_RO_TOKEN }}'}},
    {},
    {'env': {'DOPPLER_TOKEN_CHECK': '${{ secrets.DOPPLER_TOKEN }}'}},
    {'env': {'DOPPLER_TOKEN': '${{ secrets.DOPPLER_TOKEN }}', 'DOPPLER_PROJECT': 'soleur', 'DOPPLER_CONFIG': 'prd_terraform'}},
    {'working-directory': '${{ env.INFRA_DIR }}'},
    {'id': 'plan', 'working-directory': '${{ env.INFRA_DIR }}', 'env': {'DOPPLER_TOKEN': '${{ secrets.DOPPLER_TOKEN }}', 'COMMIT_SHA': '${{ github.sha }}'}},
    {'if': 'inputs.plan_only == true', 'env': {'COMMIT_SHA': '${{ github.sha }}'}},
    {'if': 'inputs.plan_only != true', 'id': 'preids'},
    {'if': 'inputs.plan_only != true', 'id': 'boot_anchor'},
    {'if': 'inputs.plan_only != true', 'id': 'apply', 'working-directory': '${{ env.INFRA_DIR }}', 'env': {'DOPPLER_TOKEN': '${{ secrets.DOPPLER_TOKEN }}'}},
    {'id': 'verify', 'if': "${{ !cancelled() && (steps.apply.outcome == 'success' || steps.apply.outcome == 'failure') }}", 'env': {'APPLY_OUTCOME': '${{ steps.apply.outcome }}', 'BOOT_TRAIL_SINCE': '${{ steps.boot_anchor.outputs.epoch }}', 'DOPPLER_TOKEN': '${{ secrets.DOPPLER_TOKEN }}', 'PRE_IDS': '${{ steps.preids.outputs.pre_ids }}', 'SENTRY_ACTIONS_RO_TOKEN': '${{ secrets.SENTRY_ACTIONS_RO_TOKEN }}', 'GH_TOKEN': '${{ github.token }}', 'RUN_URL': '${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}'}},
    {'id': 'cancel_poweroff', 'if': "${{ cancelled() && steps.apply.outcome != 'skipped' && steps.verify.outcome != 'success' && inputs.plan_only != true }}", 'env': {'DOPPLER_TOKEN': '${{ secrets.DOPPLER_TOKEN }}', 'GH_TOKEN': '${{ github.token }}', 'PRE_IDS': '${{ steps.preids.outputs.pre_ids }}', 'RUN_URL': '${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}', 'SENTRY_ACTIONS_RO_TOKEN': '${{ secrets.SENTRY_ACTIONS_RO_TOKEN }}'}},
    {'if': "${{ !cancelled() && steps.verify.outcome == 'success' }}", 'working-directory': '${{ env.INFRA_DIR }}', 'env': {'DOPPLER_TOKEN': '${{ secrets.DOPPLER_TOKEN }}', 'SERVER_ID': '${{ steps.verify.outputs.server_id }}'}},
    {'id': 'summary', 'if': 'always()', 'env': {'REASON': '${{ inputs.reason }}', 'JOB_STATUS': '${{ job.status }}', 'PLAN_ONLY': '${{ inputs.plan_only }}', 'APPLY_OUTCOME': '${{ steps.apply.outcome }}', 'VERIFY_OUTCOME': '${{ steps.verify.outcome }}', 'POWEROFF_RESULT': '${{ steps.verify.outputs.poweroff_result }}', 'COMMENT_TARGET': '${{ steps.verify.outputs.comment_target }}', 'COMMENT_RESULT': '${{ steps.verify.outputs.comment_result }}', 'CANCEL_COMMENT_TARGET': '${{ steps.cancel_poweroff.outputs.comment_target }}', 'CANCEL_COMMENT_RESULT': '${{ steps.cancel_poweroff.outputs.comment_result }}', 'CANCEL_POWEROFF': '${{ steps.cancel_poweroff.outputs.result }}'}},
]

# Every create line (continuations joined, comments and quotes aside) that spells one of these words, whole, per step:
# counting sites let the plan's or the apply's ::error:: text be traded for a command. The validate step is BODY below.
CLOSED_WORDS = re.compile(r"(?<!prd_)terraform|GITHUB_(?:ENV|PATH)|BASH_ENV|\bTF_(?!VAR_)\w|refresh|COMMIT_SHA")
CREATE_LINES = Counter([
    ('n-generate-ephemeral-ssh-public-key-for-var-ssh-ke', 'printf \'CI_SSH_PUB=%s\\n\' "/tmp/ci_ssh_key.pub" >> "$GITHUB_ENV"'),
    ('n-extract-r2-backend-credentials-assert-sentry-dsn', 'printf \'AWS_ACCESS_KEY_ID=%s\\n\' "$KEY_ID" >> "$GITHUB_ENV"'),
    ('n-extract-r2-backend-credentials-assert-sentry-dsn', 'printf \'AWS_SECRET_ACCESS_KEY=%s\\n\' "$SECRET" >> "$GITHUB_ENV"'),
    ('n-terraform-init', 'terraform init -input=false -lockfile=readonly'),
    ('plan', 'doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform plan -no-color -input=false -out=tfplan -target=\'tls_private_key.bastion_host_ssh\' -target=\'hcloud_firewall.bastion\' -target=\'hcloud_server.bastion\' -target=\'hcloud_server_network.bastion\' -target=\'hcloud_firewall_attachment.bastion\' -var="ssh_key_path=${CI_SSH_PUB}" 2>&1 | tf_redact_random_ids'),
    ('plan', 'echo "::error::terraform plan (bastion-host-create) failed (exit ${rc}). Nothing was created."'),
    ('plan', 'terraform show -no-color tfplan > tfplan.txt'),
    ('plan', 'terraform show -json tfplan > tfplan.json'),
    ('plan', 'echo "**Commit:** \\`${COMMIT_SHA}\\`"'),
    ('n-plan-only-stop-rehearsal', 'echo "**Real run:** \\`confirm=BIRTH-bastion@${COMMIT_SHA}\\` with \\`plan_only=false\\`, while main is still at this commit. If main moved, rehearse again."'),
    ('apply', 'if ! doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform apply -no-color -input=false tfplan 2>&1 | tf_redact_random_ids; then'),
    ('apply', 'echo "::error::terraform apply (bastion-host-create) failed. The operation is additive, so nothing existing was destroyed. If the SERVER landed, a re-dispatch plans zero server creates and the gate refuses it: the boot-verify step below powers that server off, and the recovery is bastion-host-replace (#12879)."'),
    ('n-record-the-bastion-pin-server-id-host-key-finger', 'fp=$(doppler run --preserve-env -p soleur -c prd_terraform -- terraform output -raw bastion_ssh_host_key_fingerprint 2>/dev/null) || fp=""'),
    ('n-record-the-bastion-pin-server-id-host-key-finger', 'ip=$(doppler run --preserve-env -p soleur -c prd_terraform -- terraform output -raw bastion_private_ip 2>/dev/null) || ip=""'),
    ('n-record-the-bastion-pin-server-id-host-key-finger', 'echo "::error::the bastion is READY but its pin did not read back (fingerprint=\'${fp}\', private_ip=\'${ip}\'). Read both with terraform output before #12880 pins them."'),
])

# The validate steps, whole: gate text is pinned line for line, because the harness runs under env -i and any
# variable set only on a real run (CI, a loader's export) could switch the tie off unseen by every executed row.
def validate_body(token, verb, pin):
    tail = "Nothing was planned or %s." % ("destroyed" if pin else "created")
    out = ['set -euo pipefail',
           'if [[ "$PLAN_ONLY" == true ]]; then',
           'if [[ "$CONFIRM_RAW" != "%s" ]]; then' % token,
           "echo \"::error::confirm must be exactly '%s' (the value given is not echoed: dispatch text never reaches a workflow command). Typo-guard only: the authorization is the web-platform-infra-apply environment approval. %s\"" % (token, tail),
           'exit 1', 'fi',
           'elif [[ "$CONFIRM_RAW" != "%s@${COMMIT_SHA}" ]]; then' % token,
           'echo "::error::a real run needs confirm=%s@<sha> with the commit its plan_only run printed, and that commit must be this run\'s commit. Either plan_only=true was forgotten or main moved since the rehearsal: rehearse again and copy the value from its summary (the value given is not echoed). %s"' % (token, tail),
           'exit 1',
           'elif [[ "$RUN_ATTEMPT" != 1 ]]; then',
           'echo "::error::a real run is refused on a re-run (a re-run keeps the first attempt\'s commit and may keep its boot rehearsal): rehearse again and dispatch. %s"' % tail,
           'exit 1', 'fi']
    if pin:
        out += ['if ! (LC_ALL=C; [[ "$EXPECTED_ID_RAW" =~ ^([1-9][0-9]{0,11}|none)$ ]]); then',
                'echo "::error::expected_bastion_server_id must be the numeric Hetzner id of the live soleur-bastion, or none to recover a lost server. Read it from a plan_only run\'s summary. %s"' % tail,
                'exit 1', 'fi']
    return out + ['echo "dispatch validated: %s"' % verb]

def body_closed(steps, key, want):
    run = dict(zip(step_keys(steps), steps)).get(key, {}).get("run")
    got = [l.strip() for l in strip(run).split("\n") if l.strip()]
    return got == want, repr([l for l in got + want if got.count(l) != want.count(l)] or got)

def tf_sub(rest):
    toks = rest.lstrip("'\"").split()
    i = 0
    while i < len(toks) and toks[i].startswith("-"):
        i += 1
    if i >= len(toks):
        return "<none>"
    t = toks[i].strip("'\"")
    if t == "state" and i + 1 < len(toks):
        return "state " + toks[i + 1].strip("'\"")
    return t

def walk_keys(node, key):
    if isinstance(node, dict):
        for k, v in node.items():
            if k == key:
                yield v
            yield from walk_keys(v, key)
    elif isinstance(node, list):
        for v in node:
            yield from walk_keys(v, key)

def walk_strings(node):
    if isinstance(node, dict):
        for v in node.values():
            yield from walk_strings(v)
    elif isinstance(node, list):
        for v in node:
            yield from walk_strings(v)
    elif isinstance(node, str):
        yield node

def written(st, repo):
    out = set()
    if "uses" in st and str(st["uses"]).startswith("./"):
        act = os.path.join(repo, str(st["uses"])[2:], "action.yml")
        if os.path.isfile(act):
            out |= set((load(act).get("outputs") or {}).keys())
    run = strip(st.get("run"))
    for line in run.split("\n"):
        if '"$GITHUB_OUTPUT"' in line:
            m = re.search(r"""(?:^|[\s'"])([A-Za-z_][A-Za-z0-9_]*)=""", line)
            if m:
                out.add(m.group(1))
    # The library's connector check writes the connector_* names and nothing else; its other entry points write the rest.
    boot, conn = (re.search(r"(?m)^\s*(?:%s)\s" % f, run) for f in ("bastion_boot_verify|_bbv_file_alert", "bastion_connector_verify"))
    if (boot or conn) and "scripts/lib/bastion-boot-verify.sh" in run:
        lib = os.path.join(repo, "scripts/lib/bastion-boot-verify.sh")
        for line in open(lib).read().split("\n"):
            if line.lstrip().startswith("#") or "GITHUB_OUTPUT" not in line:
                continue
            m = re.search(r"printf '([A-Za-z_][A-Za-z0-9_]*)=", line)
            if m and (conn if m.group(1).startswith("connector_") else boot):
                out.add(m.group(1))
    return out

def step_keys(steps):
    return [step_key(s, i) if "run" in s else (s.get("id") or s.get("uses") or s.get("name")) for i, s in enumerate(steps)]

def outputs_rows(prefix, steps, repo):
    w = {s.get("id"): written(s, repo) for s in steps if s.get("id")}
    consumed, outcomes = [], []
    for s in steps:
        blob = " ".join(str(v) for v in [s.get("if", ""), s.get("env", ""), s.get("with", "")])
        consumed += re.findall(r"steps\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+)", blob)
        outcomes += re.findall(r"steps\.([A-Za-z0-9_-]+)\.(?:outcome|conclusion)", blob)
    unwritten = sorted({"%s.%s" % c for c in consumed if c[1] not in w.get(c[0], set())})
    emit(prefix + "-outputs", bool(consumed) and not unwritten, "consumed but never written: %r" % unwritten)
    unknown = sorted({o for o in outcomes if o not in w})
    emit(prefix + "-outcomes", bool(outcomes) and not unknown, "unknown step ids: %r" % unknown)

def closed_top(doc, apply_job):
    d = doc if isinstance(doc, dict) else {}
    jobs = list(d.get("jobs") or {})
    ok = set(d) == TOP_KEYS and d.get("env") == WF_ENV and jobs == [apply_job, REHEARSAL]
    return ok, "keys %r env %r jobs %r" % (sorted(map(str, d)), d.get("env"), jobs)

# The whole on:, descriptions aside. plan_only's type is load-bearing: the validate step compares the shell text
# "true" and the steps' if: compare a boolean, so a string input could pass the one as a rehearsal and not the other.
def on_closed(doc, inputs):
    on = (doc or {}).get(True)
    wc = on.get("workflow_call") if isinstance(on, dict) and set(on) == {"workflow_call"} else None
    got = {k: ({n: ({a: b for a, b in (v or {}).items() if a != "description"}) for n, v in (wc.get(k) or {}).items()}) for k in wc} if isinstance(wc, dict) else on
    return got == {"inputs": inputs, "secrets": ON_SECRETS}, "on %r" % (got,)

def rehearsal_rows(prefix, doc, job, repo):
    emit(prefix + "-needs-rehearsal", job.get("needs") == [REHEARSAL], "needs %r" % job.get("needs"))
    try:
        canon = dict(job_of(load(os.path.join(repo, ".github/workflows/infra-validation.yml")), REHEARSAL))
    except Exception:
        canon = {}
    for k in ("needs", "if"):
        canon.pop(k, None)
    got = job_of(doc, REHEARSAL)
    emit(prefix + "-rehearsal-is-canonical", bool(canon.get("steps")) and got == canon, "job %r" % got)

def create_structural(cwf, repo):
    try:
        doc = load(cwf)
    except Exception:
        doc = {}
    job = job_of(doc, "bastion_host_create")
    steps = job.get("steps") or []
    keys = step_keys(steps)
    emit("S10-create-step-list", keys == CREATE_STEP_LIST, "steps %r" % keys)
    emit("S10-create-permissions-exact", (doc or {}).get("permissions") == PERMS and job.get("permissions") == JOB_PERMS,
         "workflow %r job %r" % ((doc or {}).get("permissions"), job.get("permissions")))
    coe = list(walk_keys(doc, "continue-on-error"))
    emit("S10-create-no-continue-on-error", bool(job) and not coe, "%d continue-on-error key(s)" % len(coe))
    by = {s.get("id"): s for s in steps if s.get("id")}
    emit("S10-create-preids-if", (by.get("preids") or {}).get("if") == "inputs.plan_only != true", repr((by.get("preids") or {}).get("if")))
    want = "${{ steps.preids.outputs.pre_ids }}"
    bad = [i for i in ("verify", "cancel_poweroff") if ((by.get(i) or {}).get("env") or {}).get("PRE_IDS") != want]
    emit("S10-create-preids-env", not bad, "PRE_IDS not bound from steps.preids.outputs.pre_ids in %r" % bad)
    outputs_rows("S10-create", steps, repo)
    emit("S10-create-jobs-closed-top-level", *closed_top(doc, "bastion_host_create"))
    emit("S10-create-on-closed", *on_closed(doc, CREATE_INPUTS))
    emit("S10-create-job-keys-closed", set(job) == JOB_KEYS and job.get("runs-on") == "ubuntu-24.04" and job.get("environment") == "web-platform-infra-apply",
         "keys %r runs-on %r environment %r" % (sorted(job), job.get("runs-on"), job.get("environment")))
    rehearsal_rows("S10-create", doc, job, repo)
    shape = [{k: v for k, v in s.items() if k not in ("name", "run")} for s in steps]
    emit("S10-create-step-shape", shape == CREATE_STEP_SHAPE, "%r" % [s for s in shape if s not in CREATE_STEP_SHAPE])
    lines, expr = Counter(), []
    for k, st in zip(keys, steps):
        if "${{" in str(st.get("run") or ""):
            expr.append(k)
        for l in logical(strip(st.get("run"))).split("\n"):
            if k != "n-validate-dispatch-inputs-confirm-token" and CLOSED_WORDS.search(re.sub(r"[\"'\\]", "", l)):
                lines[(k, re.sub(r"\s+", " ", l.strip()))] += 1
    emit("S10-create-run-no-expression", bool(steps) and not expr, repr(expr))
    diff = sorted((lines - CREATE_LINES).items()) + sorted(("missing", k) for k in (CREATE_LINES - lines))
    emit("S10-create-lines-closed", bool(steps) and lines == CREATE_LINES, "unreviewed or missing lines %r" % diff)
    emit("S10-create-validate-body-closed", *body_closed(steps, "n-validate-dispatch-inputs-confirm-token",
                                                         validate_body("BIRTH-bastion", "birthing hcloud_server.bastion", False)))

def structural(wf, cwf, repo):
    try:
        doc = load(wf)
    except Exception:  # an unparseable mutant is RED on every structural row
        doc = {}
    job = job_of(doc, "bastion_host_replace")
    steps = job.get("steps") or []
    emit("S1-environment", job.get("environment") == "web-platform-infra-apply", repr(job.get("environment")))
    coe = list(walk_keys(doc, "continue-on-error"))
    emit("S1-no-continue-on-error", bool(job) and not coe, "%d continue-on-error key(s)" % len(coe))
    emit("S1-permissions-exact", (doc or {}).get("permissions") == PERMS and job.get("permissions") == JOB_PERMS,
         "workflow %r job %r" % ((doc or {}).get("permissions"), job.get("permissions")))
    emit("S1-no-job-if", bool(job) and "if" not in job, repr(job.get("if")))
    shells = [s.get("id") or s.get("name") for s in steps if "shell" in s]
    emit("S1-no-shell-override", bool(steps) and not shells and "defaults" not in job and "defaults" not in (doc or {}), repr(shells))
    expr = [s.get("id") or s.get("name") for s in steps if "${{" in str(s.get("run") or "")]
    emit("S1-run-no-expression", bool(steps) and not expr, repr(expr))
    keys = step_keys(steps)
    emit("S2-step-list", keys == STEP_LIST, "steps %r" % keys)
    ids = [s.get("id") for s in steps]
    bad = [i for i in ORDER if ids.count(i) != 1]
    emit("S2-ids", not bad, "missing or doubled: %r" % bad)
    emit("S2-require-main-first", bool(ids) and ids[0] == "require_main", repr(ids[:1]))
    pos = [ids.index(i) for i in ORDER if ids.count(i) == 1]
    emit("S2-order", not bad and pos == sorted(pos), "order %r" % [i for i in ids if i in ORDER])
    by = {s.get("id"): s for s in steps if s.get("id")}
    for sid, want in IFS.items():
        got = (by.get(sid) or {}).get("if")
        emit("S3-if-%s" % sid, got == want, "got %r" % got)
    cut = ids.index("plan_summary") if "plan_summary" in ids else len(ids)
    early = [s.get("id") or s.get("name") or s.get("uses") for s in steps[:cut] if "if" in s]
    emit("S3-no-if-before-plan-summary", bool(steps) and not early, repr(early))
    # Pin 4: the closed set of terraform sites.
    sites, apply_rest, mut, tfl, um = Counter(), [], [], Counter(), Counter()
    for k, s in zip(keys, steps):
        text = logical(strip(s.get("run")))
        for m in TF_WORD.finditer(text):
            rest = text[m.end():].split("\n", 1)[0]
            sub = tf_sub(rest)
            sites[(k, sub)] += 1
            if sub == "apply":
                apply_rest.append(rest)
        for blk in ("env", "with"):
            for ek, ev in ((s.get(blk) or {}) if isinstance(s.get(blk), dict) else {}).items():
                if TF_WORD.search(str(ev)):
                    sites[(k, "%s:%s" % (blk, ek))] += 1
        mut += [(k, m.group(0)) for m in MUTATING.finditer(text)]
        for line in text.split("\n"):
            c = re.sub(r"\s+", " ", line.strip())
            if "tfplan" in c:
                tfl[(k, c)] += 1
            if re.search(r"(?<![\w])umask(?![\w])", c):
                um[(k, c)] += 1
    diff = sorted((sites - TF_SITES).items()) + sorted(("missing", k) for k in (TF_SITES - sites))
    emit("S4-terraform-closed-set", bool(steps) and sites == TF_SITES, "unreviewed or missing terraform sites %r" % diff)
    plans = sum(v for (k, sub), v in sites.items() if sub == "plan")
    applies = sum(v for (k, sub), v in sites.items() if sub == "apply")
    emit("S4-one-plan", plans == 1, "%d terraform plan invocation(s)" % plans)
    emit("S4-one-apply", applies == 1, "%d terraform apply invocation(s)" % applies)
    pos_args = None
    if len(apply_rest) == 1:
        rest = re.split(r"\s\d*[>|;&]", apply_rest[0].lstrip("'\""))[0]
        pos_args = [t for t in rest.split() if not t.startswith("-")][1:]
    emit("S4-apply-arg", pos_args == ['"$PLAN_DIR/tfplan"'], "positional %r" % pos_args)
    emit("S4-no-mutating-verb", bool(steps) and not mut, repr(mut))
    outputs_rows("S5", steps, repo)
    want_pre = "${{ steps.toctou.outputs.pre_ids }}"
    badenv = [sid for sid in ("verify", "cancel_poweroff", "summary") if ((by.get(sid) or {}).get("env") or {}).get("PRE_IDS") != want_pre]
    emit("S6-preids-env", not badenv, "PRE_IDS not bound from steps.toctou.outputs.pre_ids in %r" % badenv)
    pre = [l for l in strip((by.get("toctou") or {}).get("run")).split("\n") if re.match(r'\s*pre="\$\(jq ', l)]
    emit("S6-pre-from-fresh", len(pre) == 1 and pre[0].rstrip().endswith('"$fresh")"') and "hetzner-servers.json" not in pre[0], repr(pre))
    # S11 (#13127): neither workflow names the retired alert target, a comment included (raw bytes; an unreadable or
    # empty file is RED). The title itself reaches the summary only through steps.verify.outputs.comment_target.
    def raw(p):
        try:
            return open(p, "rb").read()
        except OSError:
            return b""
    epic = [os.path.basename(p) for p in (wf, cwf) if not raw(p) or re.search(rb"\b9421\b", raw(p))]
    emit("S11-no-epic-alert-target", not epic, repr(epic))
    retired = [os.path.basename(p) for p in (wf, cwf) if "powered_off_or_absent" in open(p).read()]
    emit("S7-no-retired-cancel-token", not retired, repr(retired))
    # Q-R8: the plan-file controls.
    emit("S8-umask-077", um == Counter(UMASK), "umask lines %r" % sorted(um.items()))
    tdiff = sorted((tfl - Counter(TFPLAN_LINES)).items()) + sorted(("missing", k) for k in (Counter(TFPLAN_LINES) - tfl))
    emit("S8-tfplan-closed-set", bool(steps) and tfl == Counter(TFPLAN_LINES), "unreviewed or missing tfplan lines %r" % tdiff)
    uses = [str(s["uses"]) for s in steps if "uses" in s]
    emit("S8-uses-closed", uses == USES, "uses %r" % uses)
    # The rehearsal job's upload path is the one expression of it, and that job is pinned whole (S9).
    rest = dict(doc or {}, jobs={k: j for k, j in ((doc or {}).get("jobs") or {}).items() if k != REHEARSAL})
    rt = [x for x in walk_strings(rest) if "runner.temp" in x]
    emit("S8-no-runner-temp-expression", bool(steps) and not rt, repr(rt))

    # The doppler stderr file is per-run, under $RUNNER_TEMP, in both workflows.
    fixed = [os.path.basename(p) for p in (wf, cwf) if "/tmp/doppler" in open(p).read()]
    emit("S8-no-shared-doppler-stderr-file", not fixed, repr(fixed))
    create_structural(cwf, repo)

    # S9: closed YAML sets, then the text tripwire (header C and residual 3).
    emit("S9-jobs-closed-top-level", *closed_top(doc, "bastion_host_replace"))
    emit("S9-on-closed", *on_closed(doc, REPLACE_INPUTS))
    emit("S9-validate-body-closed", *body_closed(steps, "validate", validate_body("REPLACE-bastion", "replacing hcloud_server.bastion (pin ${EXPECTED_ID_RAW})", True)))
    # One caller: the rehearsal's SKIP exits 0 on a push, so a second caller could start the apply job unproven. Any
    # uncommented line naming a callee counts, whatever YAML spelling of uses: carries it.
    files = {p for p in glob.glob(os.path.join(repo, ".github/workflows/*.y*ml")) if os.path.basename(p) not in ("bastion-host-replace.yml", "bastion-host-create.yml")} | {wf, cwf}
    callers = Counter()
    for p in files:
        for l in open(p).read().split("\n"):
            m = "workflows/bastion-host-" in l and re.search(r"workflows/(bastion-host-(?:create|replace))\.ya?ml", l)
            if m and not l.lstrip().startswith("#"):
                callers[(os.path.basename(p), m.group(1))] += 1
    emit("S9-callers-closed", callers == Counter({("apply-web-platform-infra.yml", "bastion-host-create"): 1, ("apply-web-platform-infra.yml", "bastion-host-replace"): 1}), repr(sorted(callers.items())))
    # R6 (#12867 J-a, Ruled by CTO agent 2026-12-07): a replace and a push-apply cannot overlap. This file is workflow_call
    # only and declares no concurrency (top level or job); its ONE caller job is apply-web-platform-infra.yml's
    # bastion_host_replace, which declares no concurrency of its own; and that workflow holds
    # `group: terraform-apply-web-platform-host` at WORKFLOW level, so every job of it (this one included) inherits it.
    try:
        awpi = load(os.path.join(repo, ".github/workflows/apply-web-platform-infra.yml"))
    except Exception:
        awpi = {}
    awpi = awpi if isinstance(awpi, dict) else {}
    ajobs = awpi.get("jobs") if isinstance(awpi.get("jobs"), dict) else {}
    r6_callers = sorted(n for n, j in ajobs.items() if isinstance(j, dict) and re.search(r"workflows/bastion-host-replace\.ya?ml", str(j.get("uses", ""))))
    wconc = awpi.get("concurrency")
    r6_group = wconc.get("group") if isinstance(wconc, dict) else wconc
    r6_on = (doc or {}).get(True)
    rjobs = (doc or {}).get("jobs") if isinstance((doc or {}).get("jobs"), dict) else {}
    r6 = (isinstance(r6_on, dict) and set(r6_on) == {"workflow_call"} and r6_callers == ["bastion_host_replace"]
          and r6_group == "terraform-apply-web-platform-host"
          and "concurrency" not in ajobs.get("bastion_host_replace", {})
          and "concurrency" not in (doc or {}) and all("concurrency" not in (j or {}) for j in rjobs.values()))
    emit("S9-R6-replace-serialized", r6, "callers %r workflow-level group %r on %r" % (r6_callers, r6_group, sorted(map(str, r6_on)) if isinstance(r6_on, dict) else r6_on))
    rehearsal_rows("S9", doc, job, repo)
    emit("S9-job-keys-closed", set(job) == JOB_KEYS and job.get("runs-on") == "ubuntu-24.04", "keys %r runs-on %r" % (sorted(job), job.get("runs-on")))
    skeys = sorted({k for s in steps for k in s} - STEP_KEYS)
    senv = {k: " ".join(sorted(map(str, s["env"]))) for k, s in zip(keys, steps) if s.get("env")}
    withs = [s["with"] for s in steps if "with" in s]
    tmo = {k: s["timeout-minutes"] for k, s in zip(keys, steps) if "timeout-minutes" in s}
    emit("S9-step-timeouts-closed", tmo == STEP_TIMEOUTS, repr(tmo))
    emit("S9-step-keys-closed", bool(steps) and not skeys and senv == STEP_ENV and withs == WITH,
         "step keys %r; env %r; with %r" % (skeys, sorted(set(senv.items()) ^ set(STEP_ENV.items())), withs if withs != WITH else "ok"))
    src, sit, tfm, ind, exp, renv = Counter(), Counter(), {}, [], Counter(), set()
    for k, s in zip(keys, steps):
        text = logical(strip(s.get("run")))
        bare = re.sub(r"[\"'\\]", "", text)
        for m in SOURCE.finditer(bare):
            src[(k, m.group(1) or m.group(2))] += 1
        for m in SITE.finditer(bare):
            sit[(k, re.sub(r"\s+", " ", m.group(0)))] += 1
        if bare.count("terraform"):
            tfm[k] = bare.count("terraform")
        ind += [(k, m.group(0)) for m in INDIRECT.finditer(bare)] + [(k, m.group(0)) for m in ANSI_C.finditer(text)]
        for m in EXPANDED.finditer(text):
            exp[(k, re.sub(r"\s+", " ", m.group(0).strip()))] += 1
        renv |= set(re.findall(r"(?<![\w])(?:GITHUB_\w+|RUNNER_\w+|ACTIONS_\w+|CI(?!\w))", text))
    d9 = lambda got, want: sorted((got - want).items()) + sorted(("missing", k) for k in (want - got))
    emit("S9-sources-closed", bool(steps) and src == SOURCES, repr(d9(src, SOURCES)))
    emit("S9-network-sites-closed", bool(steps) and sit == SITES, repr(d9(sit, SITES)))
    emit("S9-terraform-mentions-closed", tfm == TF_MENTIONS, "mentions per step %r" % sorted(set(tfm.items()) ^ set(TF_MENTIONS.items())))
    emit("S9-no-indirection", bool(steps) and not ind, repr(ind))
    emit("S9-no-expanded-command", bool(steps) and exp == EXPANDED_OK, repr(d9(exp, EXPANDED_OK)))
    emit("S9-runner-env-closed", renv == RUNNER_ENV, "runner variables %r" % sorted(renv ^ RUNNER_ENV))

def once(src, dst, code):
    s = open(src).read()
    g = {"re": re, "s": s, "n": None}
    exec(code, g)
    if g["n"] != 1 or g["s"] == s:
        sys.exit(3)
    open(dst, "w").write(g["s"])

if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "extract":
        extract(sys.argv[2], sys.argv[3], sys.argv[4])
    elif cmd == "structural":
        structural(sys.argv[2], sys.argv[3], sys.argv[4])
    elif cmd == "mutate":
        once(sys.argv[2], sys.argv[3], sys.argv[4])
PY

# ── The stub PATH (used ALONE) and the fake workspaces ─────────────────────────────────────────
# Each fake models ONLY the argv this job uses and refuses the rest (exit 64, logged): a step that
# runs doppler on another config, shows state instead of the saved plan, or applies without it fails.
STUB="$WORK/bin"
mkdir -p "$STUB" "$WORK/home"
for t in jq grep head tail cat mktemp tr date rm sed awk seq sleep env dirname cut wc sort basename mkdir cp touch ls tee uniq; do
  p="$(command -v "$t")" || die "host tool $t is not available for the stub PATH"
  ln -s "$p" "$STUB/$t"
done
cat > "$STUB/terraform" <<EOF
#!${BASH_BIN}
printf 'terraform' >> "\$STUB_LOG"; printf ' %s' "\$@" >> "\$STUB_LOG"; printf '\n' >> "\$STUB_LOG"
refuse() { printf 'TFREFUSED %s\n' "\$*" >> "\$STUB_LOG"; echo "stub terraform: refused \$* (not a modeled invocation)" >&2; exit 64; }
planfile() { [[ -n "\$1" && -f "\$1" && "\$(cat "\$1")" == STUB-PLANFILE-SYNTHSECRET-BINARY ]]; }
args=("\$@"); i=0
while [[ "\${args[\$i]:-}" == -* ]]; do [[ "\${args[\$i]}" == -chdir=* ]] || refuse "global flag \${args[\$i]}"; i=\$((i + 1)); done
sub="\${args[\$i]:-}"; rest=("\${args[@]:\$((i + 1))}")
[[ "\$i" -gt 0 || "\$PWD" == */apps/web-platform/infra ]] || { printf 'TFSUB %s\n' "\$sub" >> "\$STUB_LOG"; refuse "\$sub from \$PWD (not the root module)"; }
case "\$sub" in
  init)
    printf 'TFSUB init\n' >> "\$STUB_LOG"
    [[ "\${rest[*]}" == "-input=false -lockfile=readonly" ]] || refuse "init \${rest[*]} (only -input=false -lockfile=readonly)" ;;
  plan)
    printf 'TFSUB plan\n' >> "\$STUB_LOG"; out=""
    for a in "\${rest[@]}"; do
      case "\$a" in
        -out=*) out="\${a#-out=}" ;;
        -no-color|-input=false|-replace=*|-target=*|-var=*) ;;
        *) refuse "plan \$a" ;;
      esac
    done
    [[ -n "\$out" ]] || refuse "plan without -out"
    printf 'STUB-PLANFILE-SYNTHSECRET-BINARY' > "\$out"
    exit "\${STUB_TF_PLAN_RC:-0}" ;;
  show)
    printf 'TFSUB show\n' >> "\$STUB_LOG"; op="" json=0
    for a in "\${rest[@]}"; do
      case "\$a" in -json) json=1 ;; -no-color) ;; -*) refuse "show \$a" ;; *) [[ -z "\$op" ]] || refuse "show \$op \$a"; op="\$a" ;; esac
    done
    planfile "\$op" || refuse "show of '\$op' (not the saved plan file)"
    if [[ "\$json" -eq 1 ]]; then cat "\$STUB_PLAN_JSON"; else echo "Plan: 1 to add, 1 to change, 1 to destroy."; echo "  SYNTHSECRET-TEXT"; fi ;;
  apply)
    printf 'TFSUB apply\n' >> "\$STUB_LOG"; op=""
    for a in "\${rest[@]}"; do
      case "\$a" in -no-color|-input=false) ;; -*) refuse "apply \$a" ;; *) [[ -z "\$op" ]] || refuse "apply \$op \$a"; op="\$a" ;; esac
    done
    planfile "\$op" || refuse "apply without the saved plan file ('\$op')"
    exit "\${STUB_TF_APPLY_RC:-0}" ;;
  state)
    printf 'TFSUB state %s\n' "\${rest[0]:-}" >> "\$STUB_LOG"
    [[ "\${rest[0]:-}" == list && \${#rest[@]} -eq 1 ]] || refuse "state \${rest[*]}"
    printf '%s\n' "\${STUB_STATE_LIST:-hcloud_server.bastion}" ;;
  output)
    printf 'TFSUB output\n' >> "\$STUB_LOG"
    case "\${rest[*]}" in
      "-raw bastion_ssh_host_key_fingerprint") printf 'SHA256:%s' AAAABBBBCCCCDDDDEEEEFFFFGGGGHHHHIIIIJJJJKKK ;;
      "-raw bastion_private_ip") printf '10.0.1.70' ;;
      *) refuse "output \${rest[*]}" ;;
    esac ;;
  *) printf 'TFSUB %s\n' "\$sub" >> "\$STUB_LOG"; refuse "\$sub" ;;
esac
EOF
cat > "$STUB/doppler" <<EOF
#!${BASH_BIN}
printf 'doppler' >> "\$STUB_LOG"; printf ' %s' "\$@" >> "\$STUB_LOG"; printf '\n' >> "\$STUB_LOG"
refuse() { printf 'DOPPLER_REFUSED %s\n' "\$*" >> "\$STUB_LOG"; echo "stub doppler: refused \$* (only -p soleur -c prd_terraform is modeled)" >&2; exit 64; }
if [[ "\${1:-}" == run ]]; then
  shift; proj="" cfg=""
  while [[ \$# -gt 0 && "\$1" != -- ]]; do
    case "\$1" in
      -p) proj="\${2:-}"; shift 2 ;;
      -c) cfg="\${2:-}"; shift 2 ;;
      --preserve-env) shift ;;
      --name-transformer) [[ "\${2:-}" == tf-var ]] || refuse "--name-transformer \${2:-}"; shift 2 ;;
      *) refuse "run flag \$1" ;;
    esac
  done
  [[ "\$proj" == soleur && "\$cfg" == prd_terraform && "\${1:-}" == -- ]] || refuse "run -p '\$proj' -c '\$cfg'"
  shift
  [[ "\${1:-}" == terraform ]] || refuse "run -- \${1:-} (only terraform is modeled)"
  exec "\$@"
fi
if [[ "\${1:-} \${2:-} \${4:-}" == "secrets get --plain" && \$# -eq 4 ]]; then
  [[ "\${DOPPLER_PROJECT:-}" == soleur && "\${DOPPLER_CONFIG:-}" == prd_terraform ]] || refuse "secrets get from '\${DOPPLER_PROJECT:-}/\${DOPPLER_CONFIG:-}'"
  if [[ "\$3" == SENTRY_DSN && -n "\${STUB_DSN_ERR:-}" ]]; then echo "\$STUB_DSN_ERR" >&2; exit 1; fi
  case "\$3" in SENTRY_DSN) echo "\${STUB_DSN-https://SYNTHSECRET-DSN@sentry.invalid/1}" ;; *) echo "synth-\$3" ;; esac
  exit 0
fi
refuse "\$*"
EOF
# gh: only the not-ready / refused-connector-guard alert, from verify or cancel_poweroff: one create with the load-bearing label, then three
# single-flag edits of the URL it printed. That the create passes the library's constant is checked by
# test-bastion-boot-verify.sh, which derives it. ssh-keygen: only the ephemeral key.
cat > "$STUB/gh" <<EOF
#!${BASH_BIN}
refuse() { printf 'GHREFUSED %s\n' "\${*//\$'\n'/ }" >> "\$STUB_LOG"; echo "stub gh: refused" >&2; exit 64; }
all="\$*"; url=https://github.invalid/synthetic/repo/issues/1
[[ "\${STUB_STEP:-}" == verify || "\${STUB_STEP:-}" == cancel_poweroff ]] || refuse "\$all"
case "\${1:-} \${2:-}" in
  "issue create")
    shift 2
    [[ "\${1:-}" != --repo ]] || shift 2
    [[ \$# -eq 6 && "\$1" == --title && -n "\$2" && "\$3 \$4" == "--label action-required" && "\$5" == --body && -n "\$6" ]] || refuse "\$all"
    printf 'gh issue create\n' >> "\$STUB_LOG"; echo "\$url" ;;
  "issue edit")
    [[ "\${3:-}" == "\$url" ]] || refuse "\$all"
    shift 3
    [[ "\${1:-}" != --repo ]] || shift 2
    case "\$#:\$*" in
      "1:--add-label=priority/p1-high") what=priority ;;
      "1:--add-label=domain/engineering") what=domain ;;
      "1:--milestone=Post-MVP / Later") what=milestone ;;
      *) refuse "\$all" ;;
    esac
    printf 'gh issue edit %s\n' "\$what" >> "\$STUB_LOG" ;;
  *) refuse "\$all" ;;
esac
EOF
cat > "$STUB/ssh-keygen" <<EOF
#!${BASH_BIN}
[[ "\$*" == "-t ed25519 -f /tmp/ci_ssh_key -N  -q" ]] || { printf 'CMDREFUSED ssh-keygen %s\n' "\${*//\$'\n'/ }" >> "\$STUB_LOG"; exit 64; }
printf 'ssh-keygen %s\n' "\$*" >> "\$STUB_LOG"
EOF
# curl: only the argv bearer-curl.sh sends for the modeled requests. A GET of the bastion's servers, a
# firewall or an action; and the one write, POST poweroff, only from the verify and cancel_poweroff steps.
cat > "$STUB/curl" <<EOF
#!${BASH_BIN}
out="" w="" url="" method=GET cfg=""
refuse() { printf 'CURLREFUSED %s\n' "\${*//\$'\n'/ }" >> "\$STUB_LOG"; echo "stub curl: refused \$* (not a modeled request)" >&2; exit 64; }
while [[ \$# -gt 0 ]]; do
  case "\$1" in
    --disable|-sS) shift ;;
    -o|-w|-X|--config|--max-time|--noproxy)
      [[ \$# -ge 2 ]] || refuse "\$1 without a value"
      case "\$1" in -o) out="\$2" ;; -w) w="\$2" ;; -X) method="\$2" ;; --config) cfg="\$2" ;; esac
      shift 2 ;;
    https://*) [[ -z "\$url" ]] || refuse "a second URL"; url="\$1"; shift ;;
    *) refuse "argument \$1" ;;
  esac
done
auth=no
if [[ "\$cfg" == - ]]; then
  if grep -q '^header = "Authorization: Bearer ' ; then auth=yes; fi
elif [[ -n "\$cfg" ]]; then refuse "--config \$cfg"; fi
body_file="" body='{}' code=404
re_fw='^https://api\.hetzner\.cloud/v1/firewalls/[0-9]+\$' re_po='^https://api\.hetzner\.cloud/v1/servers/[0-9]+/actions/poweroff\$'
if [[ "\$method" == GET && "\$url" == "https://api.hetzner.cloud/v1/servers?name=soleur-bastion" ]]; then body_file="\${STUB_SERVERS:-}"; code="\${STUB_SERVERS_CODE:-200}"
elif [[ "\$method" == GET && "\$url" =~ \$re_fw ]]; then body_file="\${STUB_FW:-}"; code="\${STUB_FW_CODE:-200}"
elif [[ "\$method" == GET && "\$url" == "https://api.hetzner.cloud/v1/actions/7" ]]; then body='{"action":{"status":"success"}}'; code=200
elif [[ "\$method" == POST && "\$url" =~ \$re_po ]] && [[ "\${STUB_STEP:-}" == verify || "\${STUB_STEP:-}" == cancel_poweroff ]]; then body='{"action":{"id":7}}'; code=201
else refuse "\$method \$url"; fi
printf 'curl %s %s auth=%s\n' "\$method" "\$url" "\$auth" >> "\$STUB_LOG"
[[ -n "\$body_file" && -f "\$body_file" ]] && body="\$(cat "\$body_file")"
if [[ -n "\$out" ]]; then printf '%s' "\$body" > "\$out"; else printf '%s' "\$body"; fi
printf '%b' "\${w//%\{http_code\}/\$code}"
EOF
# Every other client or interpreter a step could reach for is a refusal in the log, by name; a command
# with no stub at all is caught by the command_not_found_handle run_step exports.
for t in hcloud tofu terragrunt wget nc socat openssl ssh scp rsync git aws bash sh dash python python3 perl ruby node sudo timeout xargs nohup setsid find; do
  cat > "$STUB/$t" <<EOF
#!${BASH_BIN}
printf 'CMDREFUSED $t %s\n' "\${*//\$'\n'/ }" >> "\$STUB_LOG"; echo "stub $t: refused (not a modeled command)" >&2; exit 64
EOF
  chmod +x "$STUB/$t"
done
chmod +x "$STUB/terraform" "$STUB/doppler" "$STUB/gh" "$STUB/ssh-keygen" "$STUB/curl"

mkws() { # <dir> <real|stubbv|broken> [holders=1]: a fake GITHUB_WORKSPACE
  local ws="$1" holders="${3:-1}"
  assert_fixture_dir "$ws"
  mkdir -p "$ws/scripts/lib" "$ws/tests/scripts/lib" "$ws/apps/web-platform/infra"
  ln -s "$REPO/scripts/lib/bearer-curl.sh" "$ws/scripts/lib/bearer-curl.sh"
  ln -s "$REPO/scripts/lib/bastion-birth-readiness.sh" "$ws/scripts/lib/bastion-birth-readiness.sh"
  ln -s "$REPO/scripts/tunnel-connector-census.sh" "$ws/scripts/tunnel-connector-census.sh"
  ln -s "$REPO/apps/web-platform/infra/bastion-cloud-init.yml" "$ws/apps/web-platform/infra/bastion-cloud-init.yml"
  printf 'tunnel_connector_holders %s\n' "$holders" > "$ws/apps/web-platform/infra/tunnel-connector-holders.lock"
  case "$2" in
    real) ln -s "$REPO/scripts/lib/bastion-boot-verify.sh" "$ws/scripts/lib/bastion-boot-verify.sh" ;;
    stubbv) printf '%s\n' '_sl() { printf "%s\n" "$*" >> "$STUB_LOG"; }' \
      'bastion_boot_verify() { _sl "boot_verify $#: $*"; return "${STUB_BV_RC:-0}"; }' \
      '_bbv_poweroff() { _sl "poweroff $*"; _BBV_POWEROFF=powered_off; }' \
      'bastion_connector_verify() { _sl "connector_verify $#: $*"; [[ -z "${STUB_CN-proven}" ]] || echo "connector_result=${STUB_CN-proven}" >> "$GITHUB_OUTPUT"; return "${STUB_CN_RC:-0}"; }' \
      > "$ws/scripts/lib/bastion-boot-verify.sh" ;;
    broken) printf '%s\n' 'return 1' > "$ws/scripts/lib/bastion-boot-verify.sh" ;;
  esac
  printf '%s\n' 'tf_redact_random_ids() { cat; }' > "$ws/tests/scripts/lib/tf-redact-random-ids.sh"
  printf '%s\n' \
    'bastion_host_replace_gate() { printf "gate %s\n" "$*" >> "$STUB_LOG"; echo "stub gate rc=${STUB_GATE_RC:-0}"; return "${STUB_GATE_RC:-0}"; }' \
    'bastion_replace_next_dispatch() { printf "next_dispatch %s\n" "$*" >> "$STUB_LOG"; echo "next dispatch: STUB LINE"; }' \
    '_jga_fake() { local w="$1" rc="$2"; shift 2; printf "%s %s\n" "$w" "$*" >> "$STUB_LOG"; echo "stub $w rc=$rc"; return "$rc"; }' \
    'bastion_replace_jump_refusal() { _jga_fake dr1 "${STUB_DR1_RC:-0}" "$@"; }' \
    'bastion_connector_guard_live() { _jga_fake f8 "${STUB_F8_RC:-0}" "$@"; }' \
    'bastion_connector_guard_plan() { _jga_fake f8plan "${STUB_F8P_RC:-0}" "$@"; }' \
    'ci_key_rotation_gate() { _jga_fake c2 "${STUB_C2_RC:-0}" "$@"; }' \
    'if [[ "${BASH_SOURCE[0]}" == "$0" && "${1:-}" == connector-guard ]]; then shift; bastion_connector_guard_live "$@"; exit $?; fi' \
    > "$ws/tests/scripts/lib/bastion-host-replace-gate.sh"
  # The apply step's C2 binding (fix round 4, #12867 J-a): a logging stand-in for ci_key_rotation_bound.
  printf '%s\n' 'ci_key_rotation_bound() { printf "bound %s\n" "$*" >> "$STUB_LOG"; echo "stub bound rc=${STUB_BOUND_RC:-0}"; return "${STUB_BOUND_RC:-0}"; }' \
    > "$ws/tests/scripts/lib/jump-holder-gate.sh"
  printf '%s\n' \
    'stock_preflight_gate() { printf "stock %s cwd=%s\n" "$*" "$PWD" >> "$STUB_LOG"; return "${STUB_STOCK_RC:-0}"; }' \
    'stock_abort_closing() { printf "stock_abort_closing %s\n" "$1" >> "$STUB_LOG"; }' \
    'stock_recovery_report() { printf "stock_recovery_report %s\n" "$*" >> "$STUB_LOG"; }' \
    > "$ws/tests/scripts/lib/stock-preflight-gate.sh"
}
WS="$WORK/ws"; WS2="$WORK/ws2"; WSV="$WORK/wsv"; WSB="$WORK/wsb"
mkws "$WS" real 1; mkws "$WS2" real 2; mkws "$WSV" stubbv 1; mkws "$WSB" broken 1
WSE="$WORK/wse"; mkdir -p "$WSE"  # the workspace before a checkout: it exists and is empty

# ── Synthesized fixtures (cq-test-fixtures-synthesized-only) ──────────────────────────────────
FX="$WORK/fx"; mkdir -p "$FX"
srv() { # <id> [status] [ip] [name] [role]
  jq -cn --argjson id "$1" --arg st "${2:-running}" --arg ip "${3:-10.0.1.70}" --arg nm "${4:-soleur-bastion}" --arg rl "${5:-bastion}" \
    '{id: $id, name: $nm, labels: {role: $rl}, status: $st, private_net: [{network: 9001, ip: $ip, alias_ips: []}], public_net: {ipv4: null}, created: "2026-11-01T00:00:00Z"}'
}
docs() { jq -cn --argjson s "[$(IFS=,; echo "$*")]" '{servers: $s, meta: {pagination: {total_entries: ($s | length)}}}'; }
docs "$(srv 111)" > "$FX/s111.json"
docs > "$FX/s-none.json"
docs "$(srv 111 off)" > "$FX/s111-off.json"
docs "$(srv 112)" > "$FX/s112.json"
docs "$(srv 111 running 10.0.1.71)" > "$FX/s111-ip.json"
docs "$(srv 111 running 10.0.1.70 soleur-bastion web)" > "$FX/s111-role.json"
docs "$(srv 111 running 10.0.1.70 soleur-bastion-old)" > "$FX/s111-name.json"
docs "$(srv 111)" "$(srv 222)" > "$FX/s111-222.json"
docs "$(srv 222)" > "$FX/s222.json"
jq -c '.servers[0].public_net = {ipv4: {ip: "203.0.113.9"}} | .servers[0].created = "2026-11-02T00:00:00Z"' "$FX/s111.json" > "$FX/s111-unprojected.json"
# A non-canonical number (jq 1.7+ keeps the literal: 111.0 == 111 as numbers, "111.0" as text).
sed 's/"id":111,/"id":111.0,/' "$FX/s111.json" > "$FX/s111-noncanonical.json"
grep -qF '"id":111.0,' "$FX/s111-noncanonical.json" || die "fixture: the non-canonical id did not land"
jq -c '.servers[0].private_net[0].network = 9002' "$FX/s111.json" > "$FX/s111-network.json"
echo '{}' > "$FX/s-noarray.json"
fwdoc() { jq -cn --argjson t "[$(IFS=,; echo "$*")]" '{firewall: {id: 555, name: "soleur-bastion", rules: [], applied_to: $t}}'; }
fws() { printf '{"type":"server","server":{"id":%s}}' "$1"; }
FWL='{"type":"label_selector","label_selector":{"selector":"role=web"},"applied_to_resources":[]}'
fwdoc "$(fws 111)" > "$FX/fw111.json"
fwdoc > "$FX/fw-none.json"
fwdoc "$(fws 111)" "$FWL" > "$FX/fw111-label.json"
fwdoc "$(fws 999)" > "$FX/fw999.json"
fwdoc "$(fws 111)" "$(fws 999)" > "$FX/fw111-999.json"
echo '{}' > "$FX/fw-noarray.json"
# The plan JSON: the firewall a no-op with a known id, and a distinct SYNTHSECRET- marker in every place a
# plan holds a secret in clear: the host key's three private_key_* fields (multi-line, one marker per
# location), a declared root variable, the server's user_data, and outputs. No step may ever print one.
SMARK=SYNTHSECRET-
hostkey() { # <location>: the three private_key_* fields carrying that location's marker
  jq -cn --arg m "$SMARK$1" '{private_key_openssh: "\($m)-OPENSSH-HEAD\n\($m)-OPENSSH-LINE-A\n\($m)-OPENSSH-LINE-B\n\($m)-OPENSSH-TAIL\n",
    private_key_pem: "\($m)-PEM-HEAD\n\($m)-PEM-LINE-A\n\($m)-PEM-TAIL\n", private_key_pem_pkcs8: "\($m)-PEM-HEAD\n\($m)-PKCS8-LINE-A\n\($m)-PEM-TAIL\n"}'
}
KEYLOCS="PRIOR PLANNED BEFORE AFTER DRIFT"
jq -n --argjson pr "$(hostkey PRIOR)" --argjson pl "$(hostkey PLANNED)" --argjson be "$(hostkey BEFORE)" --argjson af "$(hostkey AFTER)" --argjson dr "$(hostkey DRIFT)" \
  --arg m "$SMARK" '
  def ud($w): {user_data: "\($m)USERDATA\($w)"};
  {format_version: "1.2",
  variables: {synthetic_plan_variable: {value: "\($m)VARIABLE"}},
  planned_values: {outputs: {o: {sensitive: true, value: "\($m)PLANNEDOUTPUT"}},
    root_module: {resources: [{address: "tls_private_key.bastion_host_ssh", values: $pl}, {address: "hcloud_server.bastion", values: ud("PLANNED")}]}},
  resource_drift: [{address: "tls_private_key.bastion_host_ssh", type: "tls_private_key", change: {actions: ["update"], before: $dr, after: $dr}}],
  resource_changes: [
    {address: "hcloud_firewall.bastion", type: "hcloud_firewall", change: {actions: ["no-op"], before: {id: "555"}, after: {id: "555"}}},
    {address: "hcloud_server.bastion", type: "hcloud_server", change: {actions: ["delete", "create"], before: ud("BEFORE"), after: ud("AFTER")}},
    {address: "tls_private_key.bastion_host_ssh", type: "tls_private_key", change: {actions: ["no-op"], before: $be, after: $af}}],
  output_changes: {o: {actions: ["no-op"], before: "\($m)OUTPUTBEFORE", after: "\($m)OUTPUTAFTER", before_sensitive: true, after_sensitive: true}},
  prior_state: {values: {outputs: {o: {sensitive: true, value: "\($m)PRIOROUTPUT"}},
    root_module: {resources: [{address: "tls_private_key.bastion_host_ssh", values: $pr}, {address: "hcloud_server.bastion", values: ud("PRIOR")}]}}}}' > "$FX/plan.json"
PLAN_MARKS=14  # the distinct marker words in the fixture: five host keys, the variable, four user_data, four outputs
plan_marks() { grep -oE "${SMARK}[A-Z]+" "$1" 2>/dev/null | sort -u | grep -c .; }
[[ "$(plan_marks "$FX/plan.json")" -eq "$PLAN_MARKS" ]] || die "fixture: the plan seeds $(plan_marks "$FX/plan.json") secret markers, want ${PLAN_MARKS}"
jq '(.resource_changes[] | select(.address == "hcloud_firewall.bastion") | .change.after) |= del(.id)' "$FX/plan.json" > "$FX/plan-nofwid.json"

# ── The step runner ───────────────────────────────────────────────────────────────────────────
LOG="$WORK/stub.log"; OUT="$WORK/step.out"; GO="$WORK/gh-output"; GS="$WORK/gh-summary"; GE="$WORK/gh-env"; RT="$WORK/runner-temp"
PD="$RT/bastion-replace.TESTDIR0"
mkdir -p "$RT"
STEPS=""
RS_RC=0 RS_OK=0
# THE context table: every ${{ }} expression a step env: (or working-directory) may use, with the value
# a real replace dispatch gives it. A row overrides an entry with @expr=value (or deletes it with
# @!expr); an expression absent from the table refuses the run. `env.*` comes from the workflow env:.
declare -A BASE_CTX=(
  [inputs.confirm]=REPLACE-bastion@0123456789abcdef0123456789abcdef01234567 [inputs.plan_only]=false [inputs.reason]="synthetic reason" [inputs.expected_bastion_server_id]=111
  [secrets.DOPPLER_TOKEN]=synthdoppler [secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED]=synthprivileged [secrets.SENTRY_ACTIONS_RO_TOKEN]=synthsentry
  [github.sha]=0123456789abcdef0123456789abcdef01234567 [github.token]=synthghtoken [github.server_url]=https://github.invalid
  [github.repository]=synthetic/repo [github.run_id]=1 [github.run_attempt]=1 [job.status]=success
  [steps.creds.outputs.source]=tier_b [steps.plan.outcome]=success [steps.toctou.outputs.pre_ids]=111 [steps.preids.outputs.pre_ids]=111
  [steps.boot_anchor.outputs.epoch]=1700000000 [steps.apply.outcome]=success [steps.verify.outcome]=success
  [steps.verify.outputs.server_id]=333 [steps.verify.outputs.poweroff_result]=not_needed [steps.verify.outputs.comment_result]=posted
  [steps.verify.outputs.comment_target]="synthetic alert target [x]"
  [steps.cancel_poweroff.outputs.comment_target]="" [steps.cancel_poweroff.outputs.comment_result]=""
  [steps.cancel_poweroff.outputs.result]="" [steps.connector.outcome]=success [steps.connector.outputs.connector_result]=proven
)
declare -A CTX=()
subst() { # <text>: resolve every ${{ expr }} from CTX into SUBST_OUT; rc 1 (SUBST_BAD) on an unstubbed one
  local v="$1" out="" e
  SUBST_BAD=""
  while [[ "$v" == *'${{'* ]]; do
    out+="${v%%'${{'*}"; v="${v#*'${{'}"
    [[ "$v" == *'}}'* ]] || { SUBST_BAD="(unterminated)"; return 1; }
    e="${v%%'}}'*}"; v="${v#*'}}'}"
    e="${e#"${e%%[![:space:]]*}"}"; e="${e%"${e##*[![:space:]]}"}"
    [[ -n "${CTX[$e]+set}" ]] || { SUBST_BAD="$e"; return 1; }
    out+="${CTX[$e]}"
  done
  SUBST_OUT="$out$v"
}
# ONE ASKED CHECK (mutation rows). A mutation row reads one check's verdict, so it runs only what decides it:
# with STOP_AT=<check id> the analysis ends once that verdict is printed, and the steps numbered below SKIP_TO
# are not run. The full control run (ROW_LOG set) records in $WORK/row-log the first step each verdict reads. A skip is used only
# after the UNMUTATED workflows printed OK for the same check under the same skip (row_verdict), so a RED under
# it is the mutation's, with one limit: a mutant that makes a step read what a skipped step leaves is RED here and could be
# OK in a full run. Every row of #14478 was also RED without the skip; to check a new row
# without the skip, set ROW_SKIP[$k]=0 in row_verdict for one run. Every group starts from an empty runner temp, in the control and in the rows alike.
STOP_AT="" SKIP_TO=0 STEP_N=0 ROW_FIRST=1 ROW_DONE=1 ROW_LOG="" PD_LATER=()
asked() { [[ -z "$STOP_AT" || "$1" == "$STOP_AT" ]]; } # <check-id>
said() { # <check-id>: its verdict line is out
  ROW_DONE=1
  [[ -z "$ROW_LOG" ]] || printf '%s %s\n' "${g:-}:$1" "$ROW_FIRST" >> "$WORK/row-log"
  [[ -z "$STOP_AT" ]] || exit 0
}
newpd() { # <saved-servers-doc> [plan-json]: a fresh plan directory holding the saved plan file
  # Each call replaces the directory, so before a skipped step only the last call counts; run_step makes it.
  if (( STEP_N + 1 < SKIP_TO )); then PD_LATER=("$@"); return 0; fi
  PD_LATER=()
  rm -rf -- "$PD"; mkdir -p "$PD"
  cp "$1" "$PD/hetzner-servers.json"
  cp "${2:-$FX/plan.json}" "$PD/tfplan.json"
  printf 'STUB-PLANFILE-SYNTHSECRET-BINARY' > "$PD/tfplan"
}
# THE WRITE AUDIT. run_step calls it after every executed body, so no row and no path can skip it. Each stub
# log line must be one this table knows: a refusal marker, an unknown line, a printed secret marker, a terraform subcommand outside
# the step's own (or more often than the step runs it), a request or issue call outside the steps allowed to
# write, or a GITHUB_ENV name the step does not own is a violation. AUD_WRITES lists the writes made.
# aud_line prints the group's one verdict, RED also when a body ran unaudited or none ran.
declare -A TF_MAX=([n-terraform-init:init]=1 [plan:plan]=1 [plan:show]=2 [apply:apply]=1 [record_pin:output]=2 [summary:state_list]=1)
declare -A TF_MAX_CREATE=([n-terraform-init:init]=1)
AUD_RUNS=0 AUD_DONE=0 AUD_BAD="" AUD_WRITES="" AUD_WF=replace
aud_reset() { AUD_RUNS=0 AUD_DONE=0 AUD_BAD="" AUD_WRITES=""; }
aud_bad() { AUD_BAD+="$1: ${2:0:120}; "; }
audit_step() { # <key>: read the stub log and GITHUB_ENV of the body that just ran
  local key="$1" line sub max leaked
  local -A seen=()
  if [[ ! -f "$LOG" ]]; then aud_bad "$key" "the stub log is gone"; : > "$LOG"; fi
  [[ -f "$GE" ]] || : > "$GE"
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "TFSUB "*)
        sub="${line#TFSUB }"; sub="$key:${sub// /_}"; seen[$sub]=$(( ${seen[$sub]:-0} + 1 ))
        if [[ "$AUD_WF" == replace ]]; then max="${TF_MAX[$sub]:-0}"; else max="${TF_MAX_CREATE[$sub]:-0}"; fi
        (( seen[$sub] <= max )) || aud_bad "$key" "terraform ${line#TFSUB } (run ${seen[$sub]}, allowed ${max})"
        case "$sub" in *:apply|*:destroy) AUD_WRITES+="$key:terraform_${sub#*:} " ;; esac ;;
      "curl GET https://"*) ;;
      "curl POST https://api.hetzner.cloud/v1/servers/222/actions/poweroff auth=yes") # 222: the fixtures' new server, never the pre-apply 111
        AUD_WRITES+="$key:poweroff_222 "
        seen[poweroff]=$(( ${seen[poweroff]:-0} + 1 ))
        [[ ( "$key" == verify || "$key" == cancel_poweroff ) && "${seen[poweroff]}" -eq 1 ]] || aud_bad "$key" "$line" ;;
      "gh issue create"|"gh issue edit priority"|"gh issue edit domain"|"gh issue edit milestone")
        sub="${line// /_}"
        AUD_WRITES+="$key:$sub "
        seen[$sub]=$(( ${seen[$sub]:-0} + 1 ))
        [[ ( "$key" == verify || "$key" == cancel_poweroff ) && "${seen[$sub]}" -eq 1 ]] || aud_bad "$key" "$line" ;;
      terraform\ *|doppler\ *|ssh-keygen\ *) ;;
      gate\ *|stock\ *|stock_abort_closing\ *|stock_recovery_report\ *|next_dispatch\ *|boot_verify\ *|poweroff\ *) ;;
      dr1\ *|c2\ *) ;;
      f8\ *) [[ "$key" == plan || "$key" == verify || "$key" == cancel_poweroff ]] || aud_bad "$key" "$line" ;;  # the F8 guard stand-in (#12867 C-a, #13915): read-only, plan/verify/cancel_poweroff
      f8plan\ *) [[ "$key" == apply ]] || aud_bad "$key" "$line" ;;  # F8's plan guard stand-in (#13894 ruling E): read-only, the apply step's
      connector_verify\ *) [[ "$key" == connector ]] || aud_bad "$key" "$line" ;;  # the connector check stand-in (#12868 PR 1): read-only, its own step's
      bound\ *) [[ "$key" == apply ]] || aud_bad "$key" "$line" ;;  # the C2 binding stand-in (fix round 4): the apply step's only
      *) aud_bad "$key" "$line" ;;
    esac
  done < "$LOG"
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$key:${line%%=*}" in
      n-generate-*:CI_SSH_PUB|n-extract-*:AWS_ACCESS_KEY_ID|n-extract-*:AWS_SECRET_ACCESS_KEY|read:PLAN_DIR) ;;
      *) aud_bad "$key" "GITHUB_ENV ${line}" ;;
    esac
  done < "$GE"
  leaked="$(secret_lines "$key")"
  if [[ -n "$leaked" ]]; then aud_bad "$key" "a secret marker was printed: ${leaked%%$'\n'*}"; fi
  AUD_DONE=$((AUD_DONE + 1))
  # AUD_BAD only grows until the group's verdict: one violation already decides a row that asks for W-<group>.
  if [[ "$STOP_AT" == W-* && -n "$AUD_BAD" ]]; then aud_line "${STOP_AT#W-}"; fi
}
secret_lines() { # <key>: the lines the body that just ran printed or recorded that hold a secret marker
  grep -aqF -- "$SMARK" "$OUT" "$GS" "$GO" "$GE" 2>/dev/null || return 1  # the usual case, in one process
  { if [[ "$1" == plan ]]; then grep -av '^::add-mask::' "$OUT"; else cat "$OUT"; fi; cat "$GS" "$GO" "$GE"; } 2>/dev/null | grep -aF -- "$SMARK"
}
aud_line() { # <id suffix>
  local r=0
  ROW_FIRST=1  # this verdict reads every body of the group
  [[ "$AUD_RUNS" -gt 0 && "$AUD_DONE" -eq "$AUD_RUNS" && -z "$AUD_BAD" ]] || r=1
  vv "W-$1" "$r" "(bodies run ${AUD_RUNS}, audited ${AUD_DONE}; not allowed: ${AUD_BAD:-none})"
}
NOTFOUND="() { printf 'CMDREFUSED %s\n' \"\${*//\$'\n'/ }\" >> \"\$STUB_LOG\"; return 127; }"
run_step() { # <key> <ws> [@expr=value | @!expr | VAR=value]...: run the extracted step body as the runner would
  local key="$1" ws="$2" script a rec k cwd
  local -a extras=() envs=()
  local stepkeys=" "
  STEP_N=$((STEP_N + 1))
  [[ "$ROW_DONE" -eq 0 ]] || { ROW_FIRST="$STEP_N"; ROW_DONE=0; }
  if (( STEP_N < SKIP_TO )); then RS_OK=0; RS_RC=127; return 0; fi
  [[ "${#PD_LATER[@]}" -eq 0 ]] || newpd "${PD_LATER[@]}"
  shift 2
  script="$STEPS/$key.sh"
  : > "$LOG"; : > "$GO"; : > "$GS"; : > "$GE"; : > "$OUT"
  RS_OK=0; RS_RC=127
  [[ -f "$script" ]] || { echo "HARNESS: no run: step '$key' in the parsed workflow" > "$OUT"; return 0; }
  CTX=(); for k in "${!BASE_CTX[@]}"; do CTX[$k]="${BASE_CTX[$k]}"; done
  for a in "$@"; do
    case "$a" in
      @!*) unset "CTX[${a#@!}]" ;;
      @*) a="${a#@}"; CTX[${a%%=*}]="${a#*=}" ;;
      *) extras+=("$a") ;;
    esac
  done
  while IFS= read -r -d '' rec; do
    subst "${rec#*=}" || { echo "HARNESS: unstubbed expression '${SUBST_BAD}' in the workflow env ${rec%%=*}" > "$OUT"; RS_RC=125; return 0; }
    CTX[env.${rec%%=*}]="$SUBST_OUT"; envs+=("${rec%%=*}=$SUBST_OUT")
  done < "$STEPS/_wf.env"
  while IFS= read -r -d '' rec; do
    subst "${rec#*=}" || { echo "HARNESS: unstubbed expression '${SUBST_BAD}' in ${key}'s env ${rec%%=*}" > "$OUT"; RS_RC=125; return 0; }
    envs+=("${rec%%=*}=$SUBST_OUT"); stepkeys+="${rec%%=*} "
  done < "$STEPS/$key.env"
  for a in "${extras[@]}"; do
    [[ "$stepkeys" != *" ${a%%=*} "* ]] || { echo "HARNESS: ${key}'s own env: sets ${a%%=*}; the harness never supplies it" > "$OUT"; RS_RC=126; return 0; }
  done
  subst "$(<"$STEPS/$key.wd")" || { echo "HARNESS: unstubbed expression '${SUBST_BAD}' in ${key}'s working-directory" > "$OUT"; RS_RC=125; return 0; }
  cwd="$ws${SUBST_OUT:+/$SUBST_OUT}"
  [[ -d "$cwd" ]] || { echo "HARNESS: ${key}'s working-directory '${SUBST_OUT}' is not in the fake workspace" > "$OUT"; RS_RC=124; return 0; }
  RS_OK=1; AUD_RUNS=$((AUD_RUNS + 1))
  # The pipe through cat waits for any process the body left behind that still holds its output.
  (cd "$cwd" && env -i PATH="$STUB" "BASH_FUNC_command_not_found_handle%%=$NOTFOUND" STUB_STEP="$key" HOME="$WORK/home" GITHUB_WORKSPACE="$ws" GITHUB_OUTPUT="$GO" GITHUB_STEP_SUMMARY="$GS" \
    GITHUB_ENV="$GE" RUNNER_TEMP="$RT" STUB_LOG="$LOG" "${extras[@]}" "${envs[@]}" "$BASH_BIN" -e "$script") 2>&1 | cat > "$OUT"
  RS_RC="${PIPESTATUS[0]}"
  audit_step "$key"
}
v() { # <check-id> <0|1 condition rc> [detail]: one verdict line for a step run (RED when the harness refused it)
  asked "$1" || { ROW_DONE=1; return 0; }
  if [[ "$2" -eq 0 && "$RS_OK" -eq 1 ]]; then echo "OK $1"; else echo "RED $1 rc=${RS_RC} ${3:-} $(tr '\n' ' ' < "$OUT" | head -c 300)"; fi
  said "$1"
}
vv() { # <check-id> <0|1 condition rc> [detail]: one verdict line for a check across steps
  asked "$1" || { ROW_DONE=1; return 0; }
  if [[ "$2" -eq 0 ]]; then echo "OK $1"; else echo "RED $1 ${3:-}"; fi
  said "$1"
}
refused() { # <check-id> <message substring>: non-zero exit AND the named refusal printed AND no pre_ids written AND no real-run value printed
  asked "$1" || { ROW_DONE=1; return 0; }
  [[ "$RS_RC" -ne 0 ]] && grep -qF -- "$2" "$OUT" && ! grep -q '^pre_ids=' "$GO" \
    && ! grep -qF "@${BASE_CTX[github.sha]}" "$OUT" "$GS" 2>/dev/null
  v "$1" $? "(want a refusal naming '$2')"
}
logged() { grep -qF -- "$1" "$LOG"; }
po_line() { awk 'p { print; exit } /^A green run means/ { p = 1 }' "$GS"; }

# ── The dispatch tie (#12942), the same rows on both validate steps ─────────────────────────────
not_echoed() { # <check-id>: refused, and the dispatch text's markers are in none of the output, the summary, GITHUB_OUTPUT and GITHUB_ENV
  asked "$1" || { ROW_DONE=1; return 0; }
  [[ "$RS_RC" -ne 0 ]] && ! grep -qE '^::(stop-commands|warning)::|SYNTHTOKEN|INJECTED' "$OUT" "$GS" "$GO" "$GE" 2>/dev/null
  v "$1" $? "(dispatch text reached a workflow command)"
}
tie_rows() { # <id prefix> <step key> <token>
  local p="$1" k="$2" t="$3" sha="${BASE_CTX[github.sha]}" need="a real run needs confirm=$3@<sha>" a other
  local nl=$'\n'
  other=BIRTH-bastion; [[ "$t" != BIRTH-bastion ]] || other=REPLACE-bastion
  run_step "$k" "$WS" "@inputs.confirm=$t"
  refused "$p-tie-real-bare-token" "$need"
  run_step "$k" "$WS" "@inputs.confirm=$t" @inputs.plan_only=
  refused "$p-tie-unset-plan-only-is-a-real-run" "$need"
  run_step "$k" "$WS" "@inputs.confirm=$t@${sha%?}8"
  refused "$p-tie-real-other-last-character" "$need"
  run_step "$k" "$WS" "@inputs.confirm=$t@${sha%?}"
  refused "$p-tie-real-truncated-sha" "$need"
  run_step "$k" "$WS" "@inputs.confirm=$t@${sha:0:18}ff${sha:20}"
  refused "$p-tie-real-other-middle" "$need"
  run_step "$k" "$WS" "@inputs.confirm=$t@${sha}x"
  refused "$p-tie-real-trailing-text" "$need"
  run_step "$k" "$WS" "@inputs.confirm=$other@$sha"
  refused "$p-tie-real-other-route-token" "$need"
  run_step "$k" "$WS" "@inputs.confirm=${t,,}@$sha"
  refused "$p-tie-real-recased-token" "$need"
  run_step "$k" "$WS" "@inputs.confirm=$t@"
  refused "$p-tie-real-empty-sha" "$need"
  run_step "$k" "$WS" "@inputs.confirm=::stop-commands::SYNTHTOKEN${nl}::warning::INJECTED${nl}$t@$sha"
  refused "$p-tie-real-last-line-of-many" "$need"
  not_echoed "$p-tie-real-never-echoed"
  run_step "$k" "$WS" "@inputs.confirm=$t@$sha" @inputs.plan_only=true
  refused "$p-tie-plan-only-takes-the-bare-token" "confirm must be exactly"
  for a in 2 3 10 ""; do
    run_step "$k" "$WS" "@inputs.confirm=$t@$sha" "@github.run_attempt=$a"
    refused "$p-tie-real-rerun-${a:-empty}" "a real run is refused on a re-run"
  done
  run_step "$k" "$WS" "@inputs.confirm=$t@$sha"
  [[ "$RS_RC" -eq 0 ]]; v "$p-tie-real-passes" $?
  for a in 1 2; do
    run_step "$k" "$WS" "@inputs.confirm=$t" @inputs.plan_only=true "@github.run_attempt=$a"
    [[ "$RS_RC" -eq 0 ]]; v "$p-tie-plan-only-passes-attempt-$a" $?
  done
}
tie_summary() { # <check-id> <token> <what follows the value> [one more accepted line]: the disclosure block, whole, to the end
  asked "$1" || { ROW_DONE=1; return 0; }
  local want
  want="**Real run:** \`confirm=$2@${BASE_CTX[github.sha]}\` with $3\`plan_only=false\`, while main is still at this commit. If main moved, rehearse again."
  want+=$'\n\n'"What the approver is accepting:"$'\n\n'"${4:+- $4$'\n'}- The approver is the owner, who also dispatches: the approval is not two-party."
  want+=$'\n'"- A green run is not monitoring: read knowledge-base/engineering/operations/runbooks/bastion-host.md."
  local ok=1
  if [[ "$RS_RC" -eq 0 && "$(sed -n '/^\*\*Real run:/,$p' "$GS")" == "$want" ]]; then ok=0; fi
  v "$1" "$ok" "(summary: $(tr '\n' ' ' < "$GS" | tail -c 300))"
}

# ── analyze <replace-wf> <create-wf> [group...]: every check, one OK/RED line each ──────────────
analyze() {
  local rwf="$1" cwf="$2" g groups
  shift 2
  groups="${*:-S M T V K R P A Q B C D X L LP LG LF LC LM}"
  STEPS="$WORK/steps.$$.$RANDOM"
  rm -rf -- "$STEPS"
  case "$groups" in
    S|X) ;; # S parses the files itself and X extracts the create workflow below
    *) python3 -I "$PY" extract "$rwf" bastion_host_replace "$STEPS" 2>/dev/null || true ;;
  esac
  for g in $groups; do
    aud_reset; AUD_WF=replace
    STEP_N=0 ROW_DONE=1 PD_LATER=()
    rm -rf -- "$RT"; mkdir -p "$RT"
    case "$g" in
      S) python3 -I "$PY" structural "$rwf" "$cwf" "$REPO" 2>&1 || echo "RED S-crash structural analyzer crashed" ;;
      M) run_step require_main "$WS" GITHUB_REF=refs/heads/feat-x
         refused M-branch-refused "Nothing was planned or destroyed."
         run_step require_main "$WS" GITHUB_REF=refs/heads/main
         [[ "$RS_RC" -eq 0 ]]; v M-main-passes $? ;;
      T) run_step tier_b "$WS" @steps.creds.outputs.source=legacy
         refused T-legacy-refused "is HELD"
         run_step tier_b "$WS" @steps.creds.outputs.source=
         refused T-unset-refused "is HELD"
         run_step tier_b "$WS"
         [[ "$RS_RC" -eq 0 ]]; v T-tier_b-passes $? ;;
      V) run_step validate "$WS" @inputs.plan_only=true @inputs.confirm=REPLACE-bastio
         refused V-confirm-refused "confirm must be exactly"
         run_step validate "$WS" @inputs.plan_only=true @inputs.confirm=BIRTH-bastion
         refused V-birth-token-refused "confirm must be exactly"
         run_step validate "$WS" @inputs.plan_only=true "@inputs.confirm=x"$'\n'"::stop-commands::SYNTHTOKEN"$'\n'"::warning::INJECTED"
         not_echoed V-confirm-never-echoed
         for bad in 0123 abc "12 3" 1234567890123 "" "111"$'\n'"222"; do
           run_step validate "$WS" "@inputs.expected_bastion_server_id=$bad"
           refused "V-pin-refused-$(printf '%s' "${bad:-empty}" | tr -c 'A-Za-z0-9' '_')" "expected_bastion_server_id must be"
         done
         run_step validate "$WS" @inputs.plan_only=true @inputs.confirm=REPLACE-bastion @inputs.expected_bastion_server_id=abc
         refused V-pin-refused-on-plan-only "expected_bastion_server_id must be"
         run_step validate "$WS" @inputs.expected_bastion_server_id=111
         [[ "$RS_RC" -eq 0 ]]; v V-pin-passes $?
         run_step validate "$WS" @inputs.expected_bastion_server_id=none
         [[ "$RS_RC" -eq 0 ]]; v V-none-passes $?
         tie_rows V validate REPLACE-bastion
         newpd "$FX/s111.json"; run_step plan_summary "$WS" PLAN_DIR="$PD" @inputs.plan_only=true
         tie_summary V-summary-prints-the-real-run-value REPLACE-bastion "the same pin and " "The old server and its disk are gone before the new one is proven."
         for a in failure skipped cancelled ""; do
           newpd "$FX/s111.json"; run_step plan_summary "$WS" PLAN_DIR="$PD" @inputs.plan_only=true "@steps.plan.outcome=$a"
           [[ "$RS_RC" -eq 0 ]] && ! grep -qE "REPLACE-bastion@|confirm" "$GS" "$OUT"; v "V-summary-no-value-rehearsal-${a:-empty}" $?
         done
         newpd "$FX/s111.json"; run_step plan_summary "$WS" PLAN_DIR="$PD"
         [[ "$RS_RC" -eq 0 ]] && ! grep -qE "REPLACE-bastion@|confirm" "$GS" "$OUT"; v V-summary-no-value-on-a-real-run $? ;;
      K) dsn_rows K ;;
      R) rm -rf -- "$RT"/bastion-replace.*; mkdir -p "$RT"
         run_step read "$WS" HCLOUD_TOKEN=synthetichcloudtoken0 STUB_SERVERS="$FX/s111.json"
         rd="$(sed -n 's/^PLAN_DIR=//p' "$GE")"
         [[ "$RS_RC" -eq 0 && "$rd" == "$RT"/bastion-replace.* && -f "$rd/hetzner-servers.json" ]] && jq -e --slurpfile w "$FX/s111.json" '. == $w[0]' "$rd/hetzner-servers.json" >/dev/null \
           && logged "curl GET https://api.hetzner.cloud/v1/servers?name=soleur-bastion auth=yes" && grep -qF -- '- id `111`' "$GS"
         v R-read-saves-the-graded-document $?
         rm -rf -- "$RT"/bastion-replace.*
         run_step read "$WS" HCLOUD_TOKEN=synthetichcloudtoken0 STUB_SERVERS="$FX/s111.json" STUB_SERVERS_CODE=503
         [[ "$RS_RC" -ne 0 ]] && grep -qF "Hetzner server read FAILED" "$OUT" && grep -qF "Nothing was planned or destroyed." "$OUT"
         v R-read-failure-stops-before-the-plan $?
         rm -rf -- "$RT"/bastion-replace.*; mkdir -p "$RT" ;;
      P) local penv=(PLAN_DIR="$PD" CI_SSH_PUB=/tmp/ci_ssh_key.pub HCLOUD_TOKEN=synthetichcloudtoken0 STUB_PLAN_JSON="$FX/plan.json")
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}"
         [[ "$RS_RC" -eq 0 ]] && logged "gate $PD/tfplan.json 111 $PD/hetzner-servers.json" && logged "stock tfplan.json cwd=$PD"
         v P-pass-calls-gate-and-stock $?
         grep -E '^terraform( -[^ ]+)* plan ' "$LOG" > "$WORK/plan-argv" || true
         [[ "$(wc -l < "$WORK/plan-argv")" -eq 1 ]] && grep -qF " -out=$PD/tfplan -replace=hcloud_server.bastion " "$WORK/plan-argv" \
           && [[ "$(grep -o -- ' -target=' "$WORK/plan-argv" | wc -l)" -eq 5 ]]
         v P-replace-arm-plans-replace $?
         ok=0
         for c in $KEYLOCS; do for l in OPENSSH-HEAD OPENSSH-LINE-A OPENSSH-LINE-B OPENSSH-TAIL PEM-HEAD PEM-LINE-A PEM-TAIL PKCS8-LINE-A; do
           grep -qxF "::add-mask::$SMARK$c-$l" "$OUT" || ok=1; done; done
         v P-private-keys-masked "$ok" "(a private_key_* line was not masked)"
         awk -v m="::add-mask::$SMARK" '/^stub gate rc=/ { g = NR } index($0, m) == 1 { k = NR } END { exit !(g && k && k < g) }' "$OUT"
         v P-masks-precede-the-gate $? "(a host-key line was masked after the gate printed, or no mask or no gate line)"
         grep -qxF "::add-mask::synthetichcloudtoken0" "$OUT"; v P-hcloud-token-masked $? "(HCLOUD_TOKEN was not masked)"
         newpd "$FX/s-none.json"; run_step plan "$WS" "${penv[@]}" @inputs.expected_bastion_server_id=none
         [[ "$RS_RC" -eq 0 ]] && ! grep -qF -- '-replace=' "$LOG" && logged "gate $PD/tfplan.json none $PD/hetzner-servers.json"
         v P-recovery-arm-plans-no-replace $?
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}" STUB_GATE_RC=1
         [[ "$RS_RC" -ne 0 ]] && logged "gate $PD/tfplan.json 111 $PD/hetzner-servers.json" && grep -qF 'gate ABORTED' "$OUT" && ! logged "stock "
         v P-gate-abort-stops $?
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}" STUB_STOCK_RC=1
         [[ "$RS_RC" -ne 0 ]] && logged "gate $PD/tfplan.json" && logged "stock tfplan.json" && logged "stock_abort_closing bastion-host-replace"
         v P-stock-refusal-stops $?
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}" STUB_TF_PLAN_RC=1
         [[ "$RS_RC" -ne 0 ]] && ! logged "gate "
         v P-plan-failure-stops $?
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}" HCLOUD_TOKEN=
         [[ "$RS_RC" -ne 0 ]] && logged "gate " && ! logged "stock "
         v P-no-token-stops $?
         # DR-1 and C2 (#12867 J-a): after the gate, in that order, before the stock preflight; each refusal stops the plan.
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}"
         awk -v g="gate $PD/tfplan.json 111 $PD/hetzner-servers.json" -v d="dr1 111" -v c="c2 $PD/tfplan" '
           $0 == g { a = NR } $0 == d { b = NR } $0 == c { k = NR } /^stock / && !s { s = NR }
           END { exit !(a && b && k && s && a < b && b < k && k < s) }' "$LOG"
         v P-dr1-then-c2-after-the-gate $? "(want: gate, dr1 <pin>, c2 <saved plan>, then stock, in that order)"
         newpd "$FX/s-none.json"; run_step plan "$WS" "${penv[@]}" @inputs.expected_bastion_server_id=none
         [[ "$RS_RC" -eq 0 ]] && logged "dr1 none" && logged "c2 $PD/tfplan"; v P-dr1-recovery-pin-passed $?
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}" STUB_DR1_RC=1
         [[ "$RS_RC" -ne 0 ]] && logged "dr1 111" && grep -qF 'DR-1 ABORTED' "$OUT" && ! logged "c2 " && ! logged "stock "
         v P-dr1-refusal-stops $?
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}" STUB_C2_RC=1
         [[ "$RS_RC" -ne 0 ]] && logged "c2 $PD/tfplan" && grep -qF 'C2 ABORTED' "$OUT" && ! logged "stock "
         v P-c2-refusal-stops $?
         # F8 (#12867 C-a, Guard 4): after DR-1 and before C2, on the dispatch pin; a refusal stops the plan.
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}"
         awk -v d="dr1 111" -v f="f8 bastion 111" -v c="c2 $PD/tfplan" '
           $0 == d { b = NR } $0 == f { x = NR } $0 == c { k = NR } END { exit !(b && x && k && b < x && x < k) }' "$LOG"
         v P-f8-after-dr1-before-c2 $? "(want: dr1 <pin>, f8 bastion <pin>, c2 <saved plan>, in that order)"
         newpd "$FX/s-none.json"; run_step plan "$WS" "${penv[@]}" @inputs.expected_bastion_server_id=none
         [[ "$RS_RC" -eq 0 ]] && logged "f8 bastion none"; v P-f8-recovery-pin-passed $?
         newpd "$FX/s111.json"; run_step plan "$WS" "${penv[@]}" STUB_F8_RC=1
         [[ "$RS_RC" -ne 0 ]] && logged "f8 bastion 111" && grep -qF 'F8 ABORTED' "$OUT" && ! logged "c2 " && ! logged "stock "
         v P-f8-refusal-stops $? ;;
      A) newpd "$FX/s111.json"; run_step apply "$WS" PLAN_DIR="$PD"
         [[ "$RS_RC" -eq 0 && "$(grep -c '^terraform' "$LOG")" -eq 1 ]] && grep -qxF "terraform apply -no-color -input=false $PD/tfplan" "$LOG" && ! logged TFREFUSED
         v A-applies-only-the-gated-plan $?
         newpd "$FX/s111.json"; run_step apply "$WS" PLAN_DIR="$PD" STUB_TF_APPLY_RC=1
         [[ "$RS_RC" -ne 0 ]] && logged "stock_recovery_report bastion-host-replace $PD/tfplan.json --probe-state"
         v A-failed-apply-exits-1 $?
         # C2 binding (fix round 4): the bound runs on the saved plan, before the one terraform apply; its refusal stops it.
         newpd "$FX/s111.json"; run_step apply "$WS" PLAN_DIR="$PD"
         awk -v b="bound $PD/tfplan" '$0 == b { x = NR } /^terraform apply/ { y = NR } END { exit !(x && y && x < y) }' "$LOG"
         v A-bound-before-apply $?
         newpd "$FX/s111.json"; run_step apply "$WS" PLAN_DIR="$PD" STUB_BOUND_RC=1
         [[ "$RS_RC" -ne 0 ]] && logged "bound $PD/tfplan" && ! grep -q '^terraform' "$LOG"
         v A-bound-refusal-stops $?
         # F8 plan guard (#13894 ruling E): on the saved plan, before the C2 bound and the apply; its refusal stops both.
         newpd "$FX/s111.json"; run_step apply "$WS" PLAN_DIR="$PD"
         awk -v g="f8plan $PD/tfplan" -v b="bound $PD/tfplan" '$0 == g { x = NR } $0 == b { y = NR } END { exit !(x && y && x < y) }' "$LOG"
         v A-f8plan-before-bound $?
         newpd "$FX/s111.json"; run_step apply "$WS" PLAN_DIR="$PD" STUB_F8P_RC=1
         [[ "$RS_RC" -ne 0 ]] && logged "f8plan $PD/tfplan" && ! logged "bound $PD/tfplan" && ! grep -q '^terraform' "$LOG"
         v A-f8plan-refusal-stops $? ;;
      Q) local qenv=(PLAN_DIR="$PD" HCLOUD_TOKEN=synthetichcloudtoken0)
         toctou() { # <saved> <fresh> <fw> <pin> [plan] [VAR=...]
           local saved="$1" fresh="$2" fw="$3" pin="$4" plan="${5:-$FX/plan.json}"
           shift 5 2>/dev/null || shift $#
           newpd "$saved" "$plan"
           run_step toctou "$WS" "${qenv[@]}" "@inputs.expected_bastion_server_id=$pin" STUB_SERVERS="$fresh" STUB_FW="$fw" "$@"
         }
         toctou "$FX/s111.json" "$FX/s111.json" "$FX/fw111.json" 111
         [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "pre_ids=111" ]] && logged "curl GET https://api.hetzner.cloud/v1/servers?name=soleur-bastion auth=yes" \
           && logged "curl GET https://api.hetzner.cloud/v1/firewalls/555 auth=yes"
         v Q-pass-writes-fresh-preids $?
         toctou "$FX/s111.json" "$FX/s111.json" "$FX/fw-none.json" 111
         [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "pre_ids=111" ]]; v Q-pass-firewall-unbound-on-replace $?
         toctou "$FX/s-none.json" "$FX/s-none.json" "$FX/fw-none.json" none
         [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "pre_ids=none" ]]; v Q-pass-recovery $?
         toctou "$FX/s111.json" "$FX/s111-unprojected.json" "$FX/fw111.json" 111
         [[ "$RS_RC" -eq 0 ]]; v Q-pass-unprojected-field-changed $?
         toctou "$FX/s111.json" "$FX/s111.json" "$FX/fw111.json" 111 "$FX/plan.json" STUB_SERVERS_CODE=503
         refused Q-servers-read-failure "TOCTOU re-read FAILED"
         local c
         for c in off:s111-off id:s112 ip:s111-ip network:s111-network role:s111-role name:s111-name count:s111-222; do
           toctou "$FX/s111.json" "$FX/${c#*:}.json" "$FX/fw111.json" 111
           refused "Q-changed-${c%%:*}" "the live bastion changed since the plan"
         done
         toctou "$FX/s111.json" "$FX/s111-noncanonical.json" "$FX/fw111.json" 111
         refused Q-pre-ids-not-integer "did not read as an integer"
         toctou "$FX/s111.json" "$FX/s111.json" "$FX/fw111.json" 111 "$FX/plan-nofwid.json"
         refused Q-firewall-id-unreadable "hcloud_firewall.bastion id did not read as a number"
         toctou "$FX/s111.json" "$FX/s111.json" "$FX/fw111.json" 111 "$FX/plan.json" STUB_FW_CODE=404
         refused Q-firewall-read-failure "TOCTOU firewall read FAILED"
         toctou "$FX/s111.json" "$FX/s111.json" "$FX/fw-noarray.json" 111
         refused Q-firewall-no-applied-to "TOCTOU firewall read FAILED"
         for c in label:fw111-label other:fw999 extra:fw111-999; do
           toctou "$FX/s111.json" "$FX/s111.json" "$FX/${c#*:}.json" 111
           refused "Q-firewall-${c%%:*}" "firewall is applied to a label selector or to a server other than the pin"
         done
         toctou "$FX/s-none.json" "$FX/s-none.json" "$FX/fw111.json" none
         refused Q-firewall-bound-on-recovery "firewall is applied to a label selector or to a server other than the pin"
         # DR-1 re-checked immediately before the apply (#12867 J-a), on the dispatch pin; R10 has no re-check (CTO D1).
         toctou "$FX/s111.json" "$FX/s111.json" "$FX/fw111.json" 111
         [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "pre_ids=111" ]] && logged "dr1 111" && ! grep -q '^r10 ' "$LOG"
         v Q-dr1-rechecked $?
         toctou "$FX/s111.json" "$FX/s111.json" "$FX/fw111.json" 111 "$FX/plan.json" STUB_DR1_RC=1
         refused Q-dr1-refusal "TOCTOU DR-1 re-check refused" ;;
      B) run_step verify "$WSV" @steps.apply.outcome=failure STUB_BV_RC=1
         [[ "$RS_RC" -eq 1 ]] && grep -qxF "boot_verify 4: 1700000000 failure bastion-host-replace 111" "$LOG"
         v B-verify-passes-four-args-and-its-rc $?
         run_step verify "$WSV" @steps.toctou.outputs.pre_ids=none @steps.boot_anchor.outputs.epoch=1700000123 STUB_BV_RC=0
         [[ "$RS_RC" -eq 0 ]] && grep -qxF "boot_verify 4: 1700000123 success bastion-host-replace none" "$LOG"
         v B-verify-ready-exits-0 $?
         run_step connector "$WSV" STUB_CN_RC=0
         [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "connector_result=proven" ]] && grep -qxF "connector_verify 3: 1700000000 333 111" "$LOG"
         v B-connector-passes-anchor-server-and-preids $?
         run_step connector "$WSV" @steps.verify.outputs.server_id=unread @steps.toctou.outputs.pre_ids=none STUB_CN=failed STUB_CN_RC=1
         [[ "$RS_RC" -eq 1 && "$(cat "$GO")" == "connector_result=failed" ]] && grep -qxF "connector_verify 3: 1700000000 unread none" "$LOG"
         v B-connector-returns-its-rc $?
         run_step connector "$WSB"
         [[ "$RS_RC" -ne 0 && ! -s "$GO" ]] && grep -qF "the host is READY and running, and its tunnel connector was not checked" "$OUT" && ! logged "curl "
         v B-connector-source-failure-is-red $? ;;
      C) cancel_rows C "$WS" steps.toctou.outputs.pre_ids ;;
      D) summary_rows ;;
      X) local XSTEPS="$WORK/xsteps.$$.$RANDOM" keep="$STEPS"
         rm -rf -- "$XSTEPS"; python3 -I "$PY" extract "$cwf" bastion_host_create "$XSTEPS" 2>/dev/null || true
         STEPS="$XSTEPS"; AUD_WF=create
         run_step n-terraform-init "$WS"
         [[ "$RS_RC" -eq 0 ]] && grep -qxF "terraform init -input=false -lockfile=readonly" "$LOG"; v X-init-argv $?
         dsn_rows X
         k=n-validate-dispatch-inputs-confirm-token
         run_step "$k" "$WS" @inputs.plan_only=true @inputs.confirm=BIRTH-bastio
         refused X-confirm-refused "confirm must be exactly"
         run_step "$k" "$WS" @inputs.plan_only=true @inputs.confirm=REPLACE-bastion
         refused X-replace-token-refused "confirm must be exactly"
         run_step "$k" "$WS" @inputs.plan_only=true "@inputs.confirm=x"$'\n'"::stop-commands::SYNTHTOKEN"$'\n'"::warning::INJECTED"
         not_echoed X-confirm-never-echoed
         tie_rows X "$k" BIRTH-bastion
         run_step n-plan-only-stop-rehearsal "$WS"
         tie_summary X-summary-prints-the-real-run-value BIRTH-bastion ""
         preids_rows
         cancel_rows X "$WS" steps.preids.outputs.pre_ids
         run_step verify "$WSV" @steps.apply.outcome=failure STUB_BV_RC=1
         [[ "$RS_RC" -eq 1 ]] && grep -qxF "boot_verify 4: 1700000000 failure bastion-host-create 111" "$LOG"
         v X-verify-passes-four-args-and-its-rc $?
         run_step summary "$WS" "@inputs.reason=synthetic"$'\n\r'"<br>\`**Real run:** forged"
         [[ "$RS_RC" -eq 0 ]] && grep -qxF -- "- reason: synthetic  br**Real run:** forged" "$GS"; v X-reason-is-one-line $?
         cancel_lines X
         poweroff_lines X
         red_exits X
         STEPS="$keep" ;;
      L|LP|LG|LF|LC|LM) scenario_rows "$g" ;;
    esac
    [[ "$g" == S ]] || aud_line "$g"
  done
}
cancel_rows() { # <prefix> <ws> <pre-ids expression>: the cancel step records the library's own verdict (Q-R7)
  local p="$1" ws="$2" pk="$3" cenv=(HCLOUD_TOKEN=synthetichcloudtoken0)
  run_step cancel_poweroff "$ws" "${cenv[@]}" "@$pk=" STUB_SERVERS="$FX/s111-222.json"
  [[ "$RS_RC" -ne 0 && "$(cat "$GO")" == "result=refused_no_preids" ]] && ! logged "curl POST"; v "$p-cancel-records-refused" $?
  run_step cancel_poweroff "$ws" "${cenv[@]}" "@$pk=111" STUB_SERVERS="$FX/s111-222.json"
  [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "result=powered_off" ]] && logged "curl POST https://api.hetzner.cloud/v1/servers/222/actions/poweroff auth=yes" \
    && ! logged "servers/111/actions"; v "$p-cancel-powers-off-the-new-server" $?
  run_step cancel_poweroff "$ws" "${cenv[@]}" "@$pk=111" STUB_SERVERS="$FX/s111.json"
  [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "result=old_untouched" ]] && ! logged "curl POST"; v "$p-cancel-records-old-untouched" $?
  run_step cancel_poweroff "$ws" "${cenv[@]}" "@$pk=none" STUB_SERVERS="$FX/s-none.json"
  [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "result=absent" ]]; v "$p-cancel-records-absent" $?
  run_step cancel_poweroff "$ws" "${cenv[@]}" "@$pk=111" STUB_SERVERS="$FX/s111-222.json" STUB_SERVERS_CODE=500
  [[ "$RS_RC" -ne 0 && "$(cat "$GO")" == "result=failed" ]]; v "$p-cancel-records-failed" $?
  run_step cancel_poweroff "$WSB" "${cenv[@]}" "@$pk=111" STUB_SERVERS="$FX/s111-222.json"
  [[ "$RS_RC" -ne 0 && "$(cat "$GO")" == "result=failed" ]] && ! logged "curl "; v "$p-cancel-source-failure-records-failed" $?
  # #13915: while bastion is in tunnel_connector_holders (lock == 2), F8 refusal leaves the host up and pages.
  run_step cancel_poweroff "$WS2" "${cenv[@]}" "@$pk=111" STUB_SERVERS="$FX/s111-222.json" STUB_F8_RC=1
  [[ "$RS_RC" -ne 0 ]] && grep -qxF "result=refused_connector_guard" "$GO" && ! logged "curl POST" \
    && logged "f8 bastion 222" && logged "gh issue create"; v "$p-cancel-f8-refusal-leaves-host-up-and-pages" $?
  run_step cancel_poweroff "$WS2" "${cenv[@]}" "@$pk=111" STUB_SERVERS="$FX/s111-222.json" STUB_F8_RC=0
  [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "result=powered_off" ]] && logged "f8 bastion 222" \
    && logged "curl POST https://api.hetzner.cloud/v1/servers/222/actions/poweroff auth=yes" && ! logged "gh issue create"; v "$p-cancel-f8-pass-powers-off" $?
  # #13915: verify path under WS2 (holders=2) also exercises F8 refusal (no POST, alert filed) and F8 pass (powers off).
  run_step verify "$WS2" "${cenv[@]}" "@$pk=111" @steps.apply.outcome=failure STUB_SERVERS="$FX/s111-222.json" STUB_F8_RC=1
  [[ "$RS_RC" -ne 0 ]] && grep -qxF "poweroff_result=refused_connector_guard" "$GO" && ! logged "curl POST" \
    && logged "f8 bastion 222" && logged "gh issue create"; v "$p-verify-f8-refusal-leaves-host-up-and-pages" $?
  run_step verify "$WS2" "${cenv[@]}" "@$pk=111" @steps.apply.outcome=failure STUB_SERVERS="$FX/s111-222.json" STUB_F8_RC=0
  [[ "$RS_RC" -ne 0 ]] && grep -qxF "poweroff_result=powered_off" "$GO" && logged "f8 bastion 222" \
    && logged "curl POST https://api.hetzner.cloud/v1/servers/222/actions/poweroff auth=yes" && logged "gh issue create"; v "$p-verify-f8-pass-powers-off" $?
}
cancel_lines() { # <prefix>: the summary prints one distinct line per cancel verdict; REFUSED is not FAILED; an unknown one is UNKNOWN
  local p="$1" r=0 lines="" rl="" cg="" fl="" ul="" l=""
  local sctx=(@steps.plan.outcome=success @steps.apply.outcome=cancelled @steps.verify.outcome=skipped @job.status=cancelled)
  for r in powered_off absent old_untouched refused_no_preids refused_connector_guard failed; do
    run_step summary "$WS" "${sctx[@]}" "@steps.cancel_poweroff.outputs.result=$r"
    lines+="$(po_line)"$'\n'
    [[ "$r" == refused_no_preids ]] && rl="$(po_line)"
    [[ "$r" == refused_connector_guard ]] && cg="$(po_line)"
    [[ "$r" == failed ]] && fl="$(po_line)"
  done
  [[ "$(grep -c . <<<"$lines")" -eq 6 && "$(sort -u <<<"$lines" | grep -c .)" -eq 6 ]] && ! grep -qE 'no verdict recorded|UNKNOWN verdict' <<<"$lines"
  v "$p-summary-one-line-per-cancel-verdict" $? "(lines: $(tr '\n' '|' <<<"$lines"))"
  r=0; [[ "$rl" == *REFUSED* && "$rl" != *FAILED* && "$fl" == *FAILED* ]] || r=1
  v "$p-summary-refused-is-not-failed" "$r" "(refused '$rl' failed '$fl')"
  r=0; [[ "$cg" == *"REFUSED by connector guard"* && "$cg" != *FAILED* && "$cg" == *"Do NOT power it off until web-2's connector is live"* ]] || r=1
  v "$p-summary-cancel-refused-connector-guard-text" "$r" "(cg '$cg')"
  run_step summary "$WS" "${sctx[@]}" @steps.verify.outputs.comment_result= @steps.verify.outputs.comment_target= \
    "@steps.cancel_poweroff.outputs.comment_target=synthetic cancel alert" @steps.cancel_poweroff.outputs.comment_result=failed
  grep -qxF -- '**The issue "synthetic cancel alert" was NOT filed**; file it by hand with the run URL and label action-required.' "$GS"
  v "$p-summary-cancel-comment-coalesced" $?
  run_step summary "$WS" "${sctx[@]}" @steps.cancel_poweroff.outputs.result=synthetic_new_verdict
  ul="$(po_line)"
  [[ "$ul" == *"UNKNOWN verdict"* ]] && ! grep -qxF -- "$ul" <<<"$lines"
  v "$p-summary-unknown-cancel-verdict" $? "(line '$ul')"
  r=0; for l in "$fl" "$ul"; do [[ "$l" == *"may be running.** Power it off only after the checks in bastion-host.md 'Powering the bastion off to pass the guard'." ]] || r=1; done
  v "$p-summary-cancel-poweroff-names-the-checks" "$r" "(failed '$fl' unknown '$ul')"
  grep -qF '::warning::apply was cancelled mid-flight' "$OUT"
  v "$p-summary-cancelled-warning" $?
}
poweroff_lines() { # <prefix>: the summary's line for each power-off verdict and each comment verdict, the unknown ones included
  local p="$1" r pat l
  local sctx=(PLAN_DIR="$PD" HCLOUD_TOKEN=synthetichcloudtoken0 STUB_SERVERS="$FX/s222.json"
    @steps.plan.outcome=success @steps.apply.outcome=failure @steps.verify.outcome=failure @job.status=failure)
  local -A po_want=(
    [powered_off]="Not ready: * was powered off (disk kept)."
    [absent]="Not ready: no soleur-bastion server exists, so there was nothing to power off."
    [old_untouched]="Not ready: the only soleur-bastion is *left untouched*"
    [refused_no_preids]="*power-off REFUSED: the pre-apply id set was missing or malformed.*Check the Hetzner project*"
    [refused_connector_guard]="*power-off REFUSED by connector guard:*sole live tunnel connector.*Do NOT power it off until web-2's connector is live."
    [failed]="*power-off FAILED*may be running.*Power it off only after the checks in bastion-host.md 'Powering the bastion off to pass the guard'."
    [not_needed]="Ready: no power-off was needed."
    [none]="Power-off: no verdict recorded (boot-verify did not run to completion)."
    [synthetic_new_verdict]="*power-off: UNKNOWN verdict*may be running.*Power it off only after the checks in bastion-host.md 'Powering the bastion off to pass the guard'.")
  for r in powered_off absent old_untouched refused_no_preids refused_connector_guard failed not_needed none synthetic_new_verdict; do
    run_step summary "$WS" "${sctx[@]}" "@steps.verify.outputs.poweroff_result=${r/#none/}"
    l="$(po_line)"; pat="${po_want[$r]}"
    # shellcheck disable=SC2053 # a glob match on purpose
    [[ "$l" == $pat ]]; v "$p-summary-poweroff-$r" $? "(line '$l')"
  done
  # The synthetic target, never the real title: an arm holding a literal instead of COMMENT_TARGET goes RED.
  local tg="${BASE_CTX[steps.verify.outputs.comment_target]}" posted="" byhand="file it by hand with the run URL and label action-required."
  local -A cm=([posted]="A new issue was filed: ${tg} (label action-required)." [failed]="**The issue \"${tg}\" was NOT filed**; ${byhand}"
    [no_token]="No issue was filed for \"${tg}\" (GH_TOKEN unset); ${byhand}"
    [synthetic_new_verdict]="**Alert issue \"${tg}\": UNKNOWN verdict**; check the open action-required issues by hand.")
  for r in "${!cm[@]}"; do
    run_step summary "$WS" "${sctx[@]}" "@steps.verify.outputs.comment_result=$r"
    grep -qxF -- "${cm[$r]}" "$GS"; v "$p-summary-comment-$r" $?
    [[ "$r" != posted ]] || posted="$(cat "$GS")"
  done
  # No verdict: the posted run's summary minus exactly its one alert line.
  run_step summary "$WS" "${sctx[@]}" @steps.verify.outputs.comment_result=
  [[ -s "$GS" && "$(grep -cxF -- "${cm[posted]}" <<<"$posted")" -eq 1 && "$(cat "$GS")" == "$(grep -vxF -- "${cm[posted]}" <<<"$posted")" ]]; v "$p-summary-comment-none" $?
}
red_exits() { # <prefix>: the summary's three red exits
  local p="$1" senv=(PLAN_DIR="$PD" HCLOUD_TOKEN=synthetichcloudtoken0 STUB_SERVERS="$FX/s222.json")
  run_step summary "$WS" "${senv[@]}" @steps.plan.outcome=success @steps.apply.outcome=success @steps.verify.outcome=skipped @job.status=failure
  [[ "$RS_RC" -ne 0 ]] && grep -qF "is UNVERIFIED and may be running" "$OUT"
  v "$p-red-success-unverified" $?
  # #13915: cancel-during-verify with F8 refusal exits 1 and NEVER tells the operator to power off in the Hetzner console.
  run_step summary "$WS" "${senv[@]}" @steps.plan.outcome=success @steps.apply.outcome=success @steps.verify.outcome=cancelled @steps.cancel_poweroff.outputs.result=refused_connector_guard @job.status=cancelled
  [[ "$RS_RC" -ne 0 ]] && grep -qF "do NOT power it off until web-2's connector is live" "$OUT" && ! grep -qF "power it off only after" "$OUT"
  v "$p-red-success-cancelled-f8-refusal" $?
  run_step summary "$WS" "${senv[@]}" @steps.plan.outcome=success @steps.apply.outcome=synthetic @steps.verify.outcome=pair @job.status=failure
  [[ "$RS_RC" -ne 0 ]] && grep -qF "unrecognised outcome pair 'synthetic/pair'" "$OUT"
  v "$p-red-unrecognised-pair" $?
  # verify=failure: the one empty-apply pair the case below would pass (*/failure), so only the EMPTY exit refuses it.
  run_step summary "$WS" "${senv[@]}" @steps.plan.outcome=success @steps.apply.outcome= @steps.verify.outcome=failure @job.status=failure
  [[ "$RS_RC" -ne 0 ]] && grep -qF "a step outcome is EMPTY" "$OUT"
  v "$p-red-empty-outcome" $?
}
dsn_rows() { # <prefix>: the SENTRY_DSN read. A refusal names its cause and none of doppler's stderr bytes; nothing is left behind
  local p="$1" k=n-extract-r2-backend-credentials-assert-sentry-dsn
  mkdir -p "$RT"
  run_step "$k" "$WS" STUB_DSN_ERR="Invalid Auth token dp.st.${SMARK}DOPPLERSTDERR"
  [[ "$RS_RC" -ne 0 ]] && grep -qF "could not READ SENTRY_DSN from Doppler prd_terraform (rc=1) — fail-closed. DOPPLER_TOKEN was rejected" "$OUT" \
    && ! grep -qF "dp.st." "$OUT" && ! compgen -G "$RT/doppler*" >/dev/null
  v "$p-dsn-rejected-token-withheld" $?
  run_step "$k" "$WS" STUB_DSN_ERR="Could not find requested secret ${SMARK}DOPPLERSTDERR"
  [[ "$RS_RC" -ne 0 ]] && grep -qF "(rc=1) — fail-closed. the secret is absent or unreadable" "$OUT" && ! grep -qF "requested secret" "$OUT"
  v "$p-dsn-absent-withheld" $?
  run_step "$k" "$WS" STUB_DSN=
  [[ "$RS_RC" -ne 0 ]] && grep -qF "SENTRY_DSN is empty in Doppler prd_terraform" "$OUT"
  v "$p-dsn-empty-refused" $?
  run_step "$k" "$WS"
  [[ "$RS_RC" -eq 0 ]] && grep -qF "SENTRY_DSN present" "$OUT" && ! compgen -G "$RT/doppler*" >/dev/null
  v "$p-dsn-present-passes" $?
}
preids_rows() { # the create route's pre-apply id set: its values, its refusals, and verify and cancel fed from what it wrote
  local penv=(HCLOUD_TOKEN=synthetichcloudtoken0) c pre r
  for c in none:s-none:none one:s111:111 two:s111-222:"111 222"; do
    r="${c#*:}"
    run_step preids "$WS" "${penv[@]}" STUB_SERVERS="$FX/${r%%:*}.json"
    [[ "$RS_RC" -eq 0 && "$(cat "$GO")" == "pre_ids=${r#*:}" ]] && logged "curl GET https://api.hetzner.cloud/v1/servers?name=soleur-bastion auth=yes"
    v "X-preids-${c%%:*}" $? "(outputs '$(cat "$GO")')"
  done
  run_step preids "$WS" "${penv[@]}" STUB_SERVERS="$FX/s111.json" STUB_SERVERS_CODE=503
  refused X-preids-read-failure "Hetzner server read FAILED"
  run_step preids "$WS" "${penv[@]}" STUB_SERVERS="$FX/s-noarray.json"
  refused X-preids-no-servers-array "Hetzner server read FAILED"
  run_step preids "$WS" "${penv[@]}" STUB_SERVERS="$FX/s111-noncanonical.json"
  refused X-preids-not-integer "did not read as numeric ids"
  for c in s111:111 s-none:none; do
    run_step preids "$WS" "${penv[@]}" STUB_SERVERS="$FX/${c%%:*}.json"
    pre="$(sed -n 's/^pre_ids=//p' "$GO")"
    run_step verify "$WSV" "@steps.preids.outputs.pre_ids=$pre"
    grep -qxF "boot_verify 4: 1700000000 success bastion-host-create ${c#*:}" "$LOG"
    v "X-preids-feeds-verify-${c#*:}" $? "(preids wrote '$pre')"
    run_step preids "$WS" "${penv[@]}" STUB_SERVERS="$FX/${c%%:*}.json"
    pre="$(sed -n 's/^pre_ids=//p' "$GO")"
    run_step cancel_poweroff "$WSV" "${penv[@]}" "@steps.preids.outputs.pre_ids=$pre"
    grep -qxF "poweroff ${c#*:}" "$LOG"
    v "X-preids-feeds-cancel-${c#*:}" $? "(preids wrote '$pre')"
  done
}
connector_lines() { # the summary after a READY: only a green check with a known result is green, and nothing here is a power-off
  local c o r want
  for c in success:proven:"Connector: proven (the connector line above names its origins)." success:not_a_holder:"Connector: none expected (one committed holder)."; do
    IFS=: read -r o r want <<<"$c"
    run_step summary "$WS" "${senv[@]}" "@steps.connector.outcome=$o" "@steps.connector.outputs.connector_result=$r"
    [[ "$RS_RC" -eq 0 ]] && grep -qxF -- "$want" "$GS" && ! grep -qF '::error::' "$OUT"; v "D-connector-$r-green" $?
  done
  for c in failure:failed failure:unread failure: cancelled: skipped: : success: success:synthetic_new_result failure:proven; do
    o="${c%%:*}" r="${c#*:}"
    run_step summary "$WS" "${senv[@]}" "@steps.connector.outcome=$o" "@steps.connector.outputs.connector_result=$r" @job.status=failure
    want="host READY and running, connector not proven (check outcome '${o:-empty}', result '${r:-none}')"
    [[ "$RS_RC" -ne 0 ]] && grep -qF -- "::error::$want" "$OUT" && grep -qF -- "**$want.** Leave soleur-bastion running" "$GS" \
      && grep -qF -- "- next dispatch: none until the connector is settled or its cause is fixed (the line above); the next replace pins server 333." "$GS" && ! grep -qiF "power it off" "$GS" && ! logged next_dispatch
    v "D-connector-${o:-empty}-${r:-none}-red" $?
  done
  run_step summary "$WS" "${senv[@]}" @steps.apply.outcome=failure @steps.verify.outcome=failure @steps.connector.outcome=skipped @steps.connector.outputs.connector_result= @job.status=failure
  [[ "$RS_RC" -eq 0 ]] && ! grep -qiE '^\**(connector:|host READY)' "$GS"; v D-connector-silent-when-not-ready $?
}
summary_rows() { # the replace summary's next-dispatch lines (Q-R7), then its per-verdict lines and red exits
  local senv=(PLAN_DIR="$PD" HCLOUD_TOKEN=synthetichcloudtoken0 STUB_SERVERS="$FX/s222.json")
  newpd "$FX/s111.json"
  run_step summary "$WS" "${senv[@]}" @steps.plan.outcome=success @steps.apply.outcome=success @steps.verify.outcome=success \
    @steps.verify.outputs.server_id=333 @steps.verify.outputs.poweroff_result=not_needed
  [[ "$RS_RC" -eq 0 ]] && grep -qxF -- "- next dispatch: none needed — the replacement is READY as server 333; the next replace pins that id." "$GS" \
    && ! logged next_dispatch && ! logged "curl " && ! logged terraform && ! grep -qF 'gh workflow run' "$GS"
  v D-ready-needs-no-dispatch $?
  connector_lines
  for o in "" skipped; do
    run_step summary "$WS" "${senv[@]}" "@steps.plan.outcome=$o" @steps.apply.outcome=skipped @steps.verify.outcome=skipped @job.status=failure
    [[ "$RS_RC" -eq 0 ]] && grep -qxF -- "- next dispatch: nothing was read (the run stopped before the plan); fix the refusal above and re-dispatch." "$GS" \
      && ! logged next_dispatch && ! logged "curl " && ! logged terraform && ! grep -qF 'FAILED' "$OUT"
    v "D-stopped-before-plan-reads-nothing-${o:-empty}" $?
  done
  run_step summary "$WS" "${senv[@]}" @steps.plan.outcome=success @steps.apply.outcome=failure @steps.verify.outcome=failure \
    @steps.verify.outputs.poweroff_result=powered_off @steps.toctou.outputs.pre_ids=111 @job.status=failure
  [[ "$RS_RC" -eq 0 ]] && logged "next_dispatch 111 $PD/hetzner-servers-after.json 1" && logged "terraform state list" && logged "curl GET https://api.hetzner.cloud/v1/servers?name=soleur-bastion"
  v D-failed-run-reads-fresh-for-next-dispatch $?
  run_step summary "$WS" "${senv[@]}" @inputs.plan_only=true @steps.plan.outcome=success @steps.apply.outcome=skipped @steps.verify.outcome=skipped
  [[ "$RS_RC" -eq 0 ]] && grep -qxF -- "- next dispatch: the real run, with the confirm value this summary prints above." "$GS" \
    && ! logged next_dispatch && ! logged "curl " && ! logged terraform && ! grep -qF 'gh workflow run' "$GS"
  v D-passed-rehearsal-names-the-real-run $?
  for o in failure/failure success/failure; do
    run_step summary "$WS" "${senv[@]}" @inputs.plan_only=true "@steps.plan.outcome=${o%/*}" "@job.status=${o#*/}" @steps.apply.outcome=skipped @steps.verify.outcome=skipped
    [[ "$RS_RC" -eq 0 ]] && logged next_dispatch && ! grep -qF "the confirm value this summary prints" "$GS"
    v "D-rehearsal-plan-${o%/*}-job-${o#*/}-reads-fresh" $?
  done
  run_step summary "$WS" "${senv[@]}" "@inputs.reason=synthetic"$'\n\r'"<br>\`**Real run:** forged"
  [[ "$RS_RC" -eq 0 ]] && grep -qxF -- "- reason: synthetic  br**Real run:** forged" "$GS"; v D-reason-is-one-line $?
  red_exits D
  poweroff_lines D
  cancel_lines D
}
# ── The scenarios: the run: steps in order, as the runner carries GITHUB_ENV, step outputs and if: ──
#   L success; LP plan_only=true; LG the gate ABORTs; LF the apply fails (verify runs the REAL boot-verify
#   library, which has no reader here and so powers the new server off); LC cancelled during the apply; LM the
#   run is not on main, so Require main refuses and nothing was checked out (an empty workspace).
# Each runs exactly the steps whose parsed if: holds (an if: text outside step_runs' table is RED), asserts
# the executed steps with their exits ("!" = non-zero), and that the writes made are EXACTLY the listed ones.
# GITHUB_ACTIONS and CI are true, as on a runner. The composite credential loader is not a run: step; its
# exports are the table's steps.creds.outputs.source and the job env HCLOUD_TOKEN. In L the verify step runs
# against the recording boot-verify stub (the real one polls Sentry for a ready verdict).
PREP="require_main tier_b validate readiness n-generate-ephemeral-ssh-public-key-for-var-ssh-ke n-verify-required-secrets-present n-extract-r2-backend-credentials-assert-sentry-dsn n-terraform-init read"
declare -A SC_STEPS=(
  [L]="$PREP plan plan_summary toctou boot_anchor apply verify record_pin connector summary cleanup"
  [LP]="$PREP plan plan_summary summary cleanup"
  [LG]="$PREP plan! plan_summary summary cleanup"
  [LF]="$PREP plan plan_summary toctou boot_anchor apply! verify! summary cleanup"
  [LC]="$PREP plan plan_summary toctou boot_anchor apply cancel_poweroff summary cleanup"
  [LM]="require_main! plan_summary summary cleanup")
declare -A SC_WRITES=(
  [L]="apply:terraform_apply " [LP]="" [LG]="" [LM]=""
  [LF]="apply:terraform_apply verify:poweroff_222 verify:gh_issue_create verify:gh_issue_edit_priority verify:gh_issue_edit_domain verify:gh_issue_edit_milestone "
  [LC]="apply:terraform_apply cancel_poweroff:poweroff_222 ")
step_runs() { # <key> <failed> <cancelled> <plan_only> <apply outcome> <verify outcome>: 0 runs, 1 skipped, 2 an if: outside the table
  local failed="$2" cancelled="$3" po="$4" ao="$5" vo="$6" c
  c="$(cat "$STEPS/$1.if" 2>/dev/null)"
  case "$c" in
    "") [[ "$failed" -eq 0 && "$cancelled" -eq 0 ]] ;;
    "always()") return 0 ;;
    "inputs.plan_only != true") [[ "$failed" -eq 0 && "$cancelled" -eq 0 && "$po" != true ]] ;;
    "\${{ !cancelled() && (steps.apply.outcome == 'success' || steps.apply.outcome == 'failure') && inputs.plan_only != true }}")
      [[ "$cancelled" -eq 0 && ( "$ao" == success || "$ao" == failure ) && "$po" != true ]] ;;
    "\${{ cancelled() && steps.apply.outcome != 'skipped' && steps.verify.outcome != 'success' && inputs.plan_only != true }}")
      [[ "$cancelled" -eq 1 && "$ao" != skipped && "$vo" != success && "$po" != true ]] ;;
    "\${{ !cancelled() && steps.verify.outcome == 'success' }}") [[ "$cancelled" -eq 0 && "$vo" == success ]] ;;
    *) return 2 ;;
  esac
}
scenario_rows() { # <L|LP|LG|LF|LC|LM>
  local g="$1" key ws line k r rr pdl="" mode_read="" mode_plan="" seeded=1 notrun="" ran="" now epoch srv
  local po=false failed=0 cancelled=0
  local -A job=([HCLOUD_TOKEN]=synthetichcloudtoken0 [GITHUB_REF]=refs/heads/main [GITHUB_ACTIONS]=true [CI]=true) lctx=()
  local -a args knobs=()
  local tf="$WORK/life-tf.$RANDOM" all="$WORK/life-out.$RANDOM" leak="$WORK/life-leak.$RANDOM"
  : > "$tf"; : > "$all"; : > "$leak"
  case "$g" in
    LP) po=true; lctx[inputs.confirm]=REPLACE-bastion ;;
    LG) knobs=(STUB_GATE_RC=1) ;;
    LF) knobs=(STUB_TF_APPLY_RC=1) ;;
    LM) job[GITHUB_REF]=refs/heads/feat-x ;;
  esac
  # Before a step has run its outcome and outputs are empty; a skipped step's outcome is `skipped`.
  for k in "${!BASE_CTX[@]}"; do [[ "$k" == steps.* && "$k" != steps.creds.* ]] && lctx[$k]=""; done
  lctx[inputs.plan_only]="$po"
  rm -rf -- "$RT"; mkdir -p "$RT/keep.sentinel"
  while IFS= read -r key; do
    [[ -n "$key" ]] || continue
    rr=0; step_runs "$key" "$failed" "$cancelled" "$po" "${lctx[steps.apply.outcome]}" "${lctx[steps.verify.outcome]}" || rr=$?
    [[ "$rr" -ne 2 ]] || notrun+="$key(an if: outside the table) "
    if [[ "$rr" -ne 0 ]]; then lctx[steps.$key.outcome]=skipped; continue; fi
    ws="$WS"; [[ ( "$key" == verify || "$key" == connector ) && "$g" != LF ]] && ws="$WSV"
    [[ "$g" == LM ]] && ws="$WSE"
    srv="$FX/s111.json"; [[ "$key" == verify || "$key" == cancel_poweroff ]] && srv="$FX/s111-222.json"
    if [[ "$cancelled" -eq 1 ]]; then lctx[job.status]=cancelled; elif [[ "$failed" -eq 1 ]]; then lctx[job.status]=failure; fi
    args=()
    for k in "${!lctx[@]}"; do args+=("@$k=${lctx[$k]}"); done
    for k in "${!job[@]}"; do args+=("$k=${job[$k]}"); done
    run_step "$key" "$ws" "${args[@]}" STUB_SERVERS="$srv" STUB_FW="$FX/fw111.json" STUB_PLAN_JSON="$FX/plan.json" "${knobs[@]}"
    [[ "$RS_OK" -eq 1 ]] || notrun+="$key($(head -c 120 "$OUT")) "
    sed -n "s|^TFSUB \(.*\)|$key:\1|p" "$LOG" | tr ' ' '_' >> "$tf"
    grep -E '^terraform .* -(destroy|refresh-only)( |$)' "$LOG" | sed "s|^|$key:argv:|" >> "$tf" || true
    cat "$OUT" "$GS" "$GO" "$GE" >> "$all"; secret_lines "$key" | sed "s|^|$key: |" >> "$leak"
    case "$key" in
      read) pdl="$(sed -n 's/^PLAN_DIR=//p' "$GE" | tail -1)"; mode_read="$(stat -c %a "$pdl/hetzner-servers.json" 2>/dev/null)" ;;
      plan) mode_plan="$(cd "$pdl" 2>/dev/null && stat -c '%n=%a' tfplan tfplan.txt tfplan.json 2>/dev/null | tr '\n' ' ')"
            [[ "$(plan_marks "$pdl/tfplan.json")" -eq "$PLAN_MARKS" ]] && seeded=0 ;;
    esac
    while IFS= read -r line; do [[ "$line" == *=* ]] && job[${line%%=*}]="${line#*=}"; done < "$GE"
    while IFS= read -r line; do [[ "$line" == *=* ]] && lctx[steps.$key.outputs.${line%%=*}]="${line#*=}"; done < "$GO"
    if [[ "$RS_RC" -eq 0 ]]; then lctx[steps.$key.outcome]=success; ran+="$key "; else lctx[steps.$key.outcome]=failure; failed=1; ran+="$key! "; fi
    if [[ "$g" == LC && "$key" == apply ]]; then lctx[steps.apply.outcome]=cancelled; cancelled=1; fi
  done < "$STEPS/_order"
  r=0; [[ -s "$STEPS/_order" && -z "$notrun" && "$ran" == "${SC_STEPS[$g]} " ]] || r=1
  vv "$g-steps-run" "$r" "(ran: ${ran}; could not run: ${notrun:-none})"
  r=0; [[ "$AUD_WRITES" == "${SC_WRITES[$g]}" ]] || r=1
  vv "$g-writes-exact" "$r" "(writes: ${AUD_WRITES:-none}; want: ${SC_WRITES[$g]:-none})"
  if [[ "$g" == LM ]]; then
    grep -qxF -- "- next dispatch: nothing was read (the run stopped before the plan); fix the refusal above and re-dispatch." "$all" \
      && grep -qF "runs only from refs/heads/main" "$all"
    vv LM-summary-without-a-checkout $? "(the summary did not print its nothing-was-read line)"
    rm -rf -- "$RT"; mkdir -p "$RT"; return 0
  fi
  r=0; [[ "$seeded" -eq 0 && ! -s "$leak" ]] || r=1
  vv "$g-no-plan-secret-printed" "$r" "(all markers seeded in tfplan.json: $([[ "$seeded" -eq 0 ]] && echo yes || echo NO); printed: $(grep -c . "$leak") line(s): $(head -1 "$leak"))"
  r=0; [[ -n "$pdl" && -n "$mode_plan" && ! -e "$pdl" ]] || r=1; vv "$g-cleanup-deletes-plan-dir" "$r" "(plan dir '${pdl}' still present or never made)"
  if [[ "$g" == L ]]; then
    r=0; [[ "$(grep -c '^plan:plan$' "$tf")" -eq 1 && "$(grep -c ':plan$' "$tf")" -eq 1 ]] || r=1
    vv L-plan-only-in-plan "$r" "(terraform plan ran as: $(grep ':plan$' "$tf" | tr '\n' ' '))"
    r=0; [[ "$(grep -c '^apply:apply$' "$tf")" -eq 1 && "$(grep -c ':apply$' "$tf")" -eq 1 ]] || r=1
    vv L-apply-only-in-apply "$r" "(terraform apply ran as: $(grep ':apply$' "$tf" | tr '\n' ' '))"
    local odd=""
    while IFS= read -r line; do [[ -n "${TF_MAX[$line]:-}" ]] || odd+="$line "; done < "$tf"
    r=0; [[ -s "$tf" && -z "$odd" ]] || r=1; vv L-terraform-log-closed-set "$r" "(unreviewed terraform invocations: ${odd:-none logged})"
    r=0; [[ "$mode_read" == 600 ]] || r=1; vv L-umask-read "$r" "(hetzner-servers.json mode '${mode_read}', want 600)"
    r=0; [[ "$mode_plan" == "tfplan=600 tfplan.txt=600 tfplan.json=600 " ]] || r=1; vv L-umask-plan "$r" "(plan files '${mode_plan}', want 600 each)"
    now="$(date -u +%s)"; epoch="${lctx[steps.boot_anchor.outputs.epoch]:-}"
    r=0; [[ "$epoch" =~ ^[0-9]+$ ]] && (( epoch <= now && now - epoch < 600 )) || r=1
    vv L-anchor-is-now "$r" "(anchor '${epoch}', now ${now})"
    r=0; [[ -d "$RT/keep.sentinel" ]] || r=1; vv L-cleanup-exact "$r" "(the cleanup removed more than the plan directory)"
  fi
  rm -rf -- "$RT"; mkdir -p "$RT"
}

# ── The verdict-owning row helpers ────────────────────────────────────────────────────────────
MUT_N=0 META_N=0
declare -A ROW_AT=() ROW_SKIP=()  # [group:check-id]=the first step its verdict reads: as the control logged it, and as used
row_verdict() { # <replace-wf> <create-wf> <group> <check-id>: set ROW_VERDICT to that check's line, by the shortest run that decides it
  local k="$3:$4"
  if [[ -z "${ROW_SKIP[$k]+set}" ]]; then
    ROW_SKIP[$k]="${ROW_AT[$k]:-1}"
    if (( ROW_SKIP[$k] > 1 )) && [[ "$(STOP_AT="$4" SKIP_TO="${ROW_SKIP[$k]}"; analyze "$WORK/control-replace.yml" "$WORK/control-create.yml" "$3")" != "OK $4" ]]; then ROW_SKIP[$k]=1; fi
  fi
  ROW_VERDICT="$(STOP_AT="$4" SKIP_TO="${ROW_SKIP[$k]}"; analyze "$1" "$2" "$3")"
}
mut() { # <label> <file: replace|create> <group> <check-id> <python: sets s and n (n = matches, must be 1)>
  local label="$1" which="$2" group="$3" want="$4" code="$5" r="$WORK/control-replace.yml" c="$WORK/control-create.yml" dst o
  MUT_N=$((MUT_N + 1))
  dst="$WORK/mut-$MUT_N.yml"
  if [[ "$which" == replace ]]; then
    python3 -I "$PY" mutate "$r" "$dst" "$code" 2>/dev/null && ! cmp -s "$r" "$dst" || { fail "mutation did not land exactly once: $label"; return; }
    row_verdict "$dst" "$c" "$group" "$want"; o="$ROW_VERDICT"
  else
    python3 -I "$PY" mutate "$c" "$dst" "$code" 2>/dev/null && ! cmp -s "$c" "$dst" || { fail "mutation did not land exactly once: $label"; return; }
    row_verdict "$r" "$dst" "$group" "$want"; o="$ROW_VERDICT"
  fi
  if grep -qE "^RED ${want}( |$)" <<<"$o"; then pass "mutation RED ($want): $label"; else fail "mutation SURVIVED ($want stayed green): $label"; fi
}
equiv() { # <label> <reason> <group> <check-id> <python>: a mutant that is EQUIVALENT in production must stay green
  local label="$1" reason="$2" group="$3" want="$4" code="$5" r="$WORK/control-replace.yml" dst o
  MUT_N=$((MUT_N + 1))
  dst="$WORK/mut-$MUT_N.yml"
  python3 -I "$PY" mutate "$r" "$dst" "$code" 2>/dev/null && ! cmp -s "$r" "$dst" || { fail "mutation did not land exactly once: $label"; return; }
  o="$(STOP_AT="$want"; analyze "$dst" "$WORK/control-create.yml" "$group")"  # no step skipped: this row expects an OK
  if grep -qE "^OK ${want}$" <<<"$o"; then pass "EQUIVALENT ($want stays green): $label — $reason"; else fail "EQUIVALENT row went RED ($want): $label — it is not equivalent; make it a mut row"; fi
}
smut() { # <label> <expected control line> <suite python> [workflow python]: a mutated COPY of this suite must exit non-zero on that line
  local label="$1" want="$2" scode="$3" wcode="${4:-}" d o rc
  META_N=$((META_N + 1)); d="$(mktemp -d "$WORK/meta.XXXXXXXX")" || die "mktemp failed"
  mkdir -p "$d/tests/scripts" "$d/.github/workflows"
  ln -s "$REPO/scripts" "$d/scripts"; ln -s "$REPO/tests/scripts/lib" "$d/tests/scripts/lib"; ln -s "$REPO/.github/actions" "$d/.github/actions"; ln -s "$REPO/apps" "$d/apps"
  ln -s "$REPO/.github/workflows/infra-validation.yml" "$d/.github/workflows/infra-validation.yml"
  ln -s "$REPO/.github/workflows/apply-web-platform-infra.yml" "$d/.github/workflows/apply-web-platform-infra.yml"
  cp "$CWF" "$d/.github/workflows/bastion-host-create.yml"
  python3 -I "$PY" mutate "$SELF" "$d/tests/scripts/$(basename "$SELF")" "$scode" 2>/dev/null || { fail "suite mutation did not land exactly once: $label"; return; }
  if [[ -n "$wcode" ]]; then
    python3 -I "$PY" mutate "$RWF" "$d/.github/workflows/bastion-host-replace.yml" "$wcode" 2>/dev/null || { fail "workflow mutation did not land exactly once: $label"; return; }
  else
    cp "$RWF" "$d/.github/workflows/bastion-host-replace.yml"
  fi
  o="$(BHRW_META=1 timeout 900 "$BASH_BIN" "$d/tests/scripts/$(basename "$SELF")" 2>&1)"; rc=$?
  if [[ "$rc" -ne 0 ]] && grep -qF -- "$want" <<<"$o"; then pass "suite mutant caught (${want}): $label"; else fail "suite mutant NOT caught: $label (rc=$rc, want a line naming '$want')"; fi
}
# once(a, b): replace the one occurrence of a with b; n counts occurrences.
O='def once(a, b):
    global s, n
    n = s.count(a); s = s.replace(a, b)
def ins(a, b):
    once(a, b + "\n" + a)
TOC = "          fresh=\"$PLAN_DIR/hetzner-servers-toctou.json\"\n"
PASSED = "          echo \"replace gate + stock preflight PASSED.\"\n"
ABORT = "            echo \"::error::bastion-host-replace gate ABORTED"
REHEARSED = "              echo \"::notice title=bastion-host-replace::plan_only: the read, the plan"
ELSE = "            next=\"next dispatch: unread (API read failed); no line to copy\"\n"
AFTER = "              doc=\"${PLAN_DIR:-${RUNNER_TEMP}}/hetzner-servers-after.json\"\n"
FAILED = "            stock_recovery_report bastion-host-replace "
CLEANUP = "          if [[ -n \"${PLAN_DIR:-}\" && \"${PLAN_DIR}\" == "
READ = "          PLAN_DIR=\"$(mktemp -d "
READB = "          rc=0; why=\"$(_bbv_servers_doc \"$PLAN_DIR/hetzner-servers.json\")\""
KEYGEN = "          ssh-keygen -t ed25519"
DEL = "curl -sS -X DELETE https://api.hetzner.cloud/v1/servers/111 || true"
APPLY = "-chdir=apps/web-platform/infra apply -auto-approve || true"
'
W1='once("        if: inputs.plan_only != true\n        id: apply\n", "        if: always() && inputs.plan_only != true\n        id: apply\n")'

# ── CONTROLS: every helper that owns a verdict must still be able to REJECT ─────────────────────
# Each is driven with a known input in a subshell (its counters and RS_* unwind with it) and must give
# the known verdict. Reported by printf + exit 1, never through pass()/fail() (ADR-193).
expect() { # <label> <first word wanted> <command...>
  local label="$1" want="$2" got; shift 2
  got="$("$@" 2>/dev/null | head -1 | cut -d' ' -f1)"
  [[ "$got" == "$want" ]] || die "CONTROL ${label}: want ${want}, got '${got}'"
}
counted() { ( passes=0; fails=0; cases=0; MUT_N=0; META_N=0; "$@" >/dev/null 2>&1; printf '%s/%s' "$passes" "$fails" ); }
ctl_v() { RS_OK="$1"; RS_RC=0; printf 'synthetic\n' > "$OUT"; v ctl "$2"; }
ctl_refused() { RS_OK=1; RS_RC="$1"; printf '%s' "${5:-}" > "$GS"; printf '%s\n' "$2" > "$OUT"; printf '%s' "$3" > "$GO"; refused ctl "$4"; }
ctl_rsok() { run_step "$@"; echo "RSOK=$RS_OK"; }
expect "v: a false condition is RED" RED ctl_v 1 1
expect "v: a harness-refused run is RED even on a true condition" RED ctl_v 0 0
expect "v: a true condition on a run is OK" OK ctl_v 1 0
expect "vv: a false condition is RED" RED vv ctl 1
expect "vv: a true condition is OK" OK vv ctl 0
expect "refused: a zero exit is RED" RED ctl_refused 0 "the named refusal" "" "the named refusal"
expect "refused: another message is RED (the message conjunct)" RED ctl_refused 1 "some other refusal" "" "the named refusal"
expect "refused: a written pre_ids is RED (the pre_ids conjunct)" RED ctl_refused 1 "the named refusal" "pre_ids=111" "the named refusal"
expect "refused: a printed real-run value is RED" RED ctl_refused 1 "the named refusal T@${BASE_CTX[github.sha]}" "" "the named refusal"
expect "refused: a real-run value in the summary is RED" RED ctl_refused 1 "the named refusal" "" "the named refusal" "T@${BASE_CTX[github.sha]}"
expect "refused: the named refusal is OK" OK ctl_refused 1 "the named refusal" "" "the named refusal"
ctl_not_echoed() { RS_OK=1; RS_RC="$1"; printf '%s\n' "$2" > "$OUT"; printf '%s\n' "$3" > "$GS"; printf '%s\n' "${4:-}" > "$GO"; printf '%s\n' "${5:-}" > "$GE"; not_echoed ctl; }
expect "not_echoed: a zero exit is RED" RED ctl_not_echoed 0 "refused" ""
expect "not_echoed: a marker in the output is RED" RED ctl_not_echoed 1 "got x SYNTHTOKEN" ""
expect "not_echoed: a workflow command in the output is RED" RED ctl_not_echoed 1 "::warning::x" ""
expect "not_echoed: a marker in the summary is RED" RED ctl_not_echoed 1 "refused" "got INJECTED"
expect "not_echoed: a marker in GITHUB_OUTPUT is RED" RED ctl_not_echoed 1 "refused" "" "got SYNTHTOKEN"
expect "not_echoed: a marker in GITHUB_ENV is RED" RED ctl_not_echoed 1 "refused" "" "" "got SYNTHTOKEN"
expect "not_echoed: a silent refusal is OK" OK ctl_not_echoed 1 "refused" ""
ctl_tie_summary() { RS_OK=1; RS_RC="$1"; printf '%s\n' "## synthetic" "" "**Real run:** \`confirm=T@${BASE_CTX[github.sha]}\` with \`plan_only=$2\`, while main is still at this commit. If main moved, rehearse again." "" "What the approver is accepting:" "" \
  "- The approver is the owner, who also dispatches: the approval is not two-party." "- A green run is not monitoring: read knowledge-base/engineering/operations/runbooks/bastion-host.md." "" > "$GS"; : > "$OUT"; tie_summary ctl T ""; }
expect "tie_summary: the whole block is OK" OK ctl_tie_summary 0 false
expect "tie_summary: one other word is RED" RED ctl_tie_summary 0 true
expect "tie_summary: a failed step is RED" RED ctl_tie_summary 1 false
STEPS="$WORK/ctl-steps"; python3 -I "$PY" extract "$RWF" bastion_host_replace "$STEPS" 2>/dev/null || die "the real workflow did not extract"
expect "run_step: an expression missing from the table refuses the run" RSOK=0 ctl_rsok tier_b "$WS" '@!steps.creds.outputs.source'
expect "run_step: a harness value for the step's own env: key refuses the run" RSOK=0 ctl_rsok tier_b "$WS" CRED_SOURCE=tier_b
expect "run_step: a step the parsed workflow lacks refuses the run" RSOK=0 ctl_rsok no_such_step "$WS"
expect "run_step: the table's own values run the step" RSOK=1 ctl_rsok tier_b "$WS"
# The write audit, driven end to end: a synthetic body through run_step itself, then the group's verdict line.
TFROOT=apps/web-platform/infra
ctl_audit() { # <key> <body> [working-directory]
  STEPS="$WORK/ctl-audit"; rm -rf -- "$STEPS"; mkdir -p "$STEPS"
  printf '%s\n' "$2" > "$STEPS/$1.sh"
  printf '%s' "${3:-}" > "$STEPS/$1.wd"; : > "$STEPS/$1.env"; : > "$STEPS/$1.if"; : > "$STEPS/_wf.env"
  aud_reset; AUD_WF=replace
  run_step "$1" "$WS" HCLOUD_TOKEN=synthetichcloudtoken0 STUB_SERVERS="$FX/s111-222.json"
  aud_line ctl
}
ctl_audit_counts() { aud_reset; AUD_RUNS="$1"; AUD_DONE="$2"; aud_line ctl; }
SRCBV='source "$GITHUB_WORKSPACE/scripts/lib/bastion-boot-verify.sh"'
expect "audit: a body that writes nothing is OK" OK ctl_audit toctou 'echo nothing'
expect "audit: the cancel step's power-off of the new server is OK" OK ctl_audit cancel_poweroff "$SRCBV"'; _bbv_poweroff 111'
GHC='gh issue create --title synthetic --label action-required --body synthetic'
GHE='u="$('"$GHC"')"; gh issue edit "$u" '
expect "audit: the verify step's alert issue and its three edits are OK" OK ctl_audit verify "$GHE"'--add-label=priority/p1-high; gh issue edit "$u" --add-label=domain/engineering; gh issue edit "$u" "--milestone=Post-MVP / Later"'
expect "audit: the same power-off in another step is RED" RED ctl_audit summary "$SRCBV"'; _bbv_poweroff 111 || true'
expect "audit: a power-off of a pre-apply server in the cancel step is RED" RED ctl_audit cancel_poweroff "$SRCBV"'; _bbv_call POST https://api.hetzner.cloud/v1/servers/111/actions/poweroff'
expect "audit: a second power-off in the cancel step is RED" RED ctl_audit cancel_poweroff "$SRCBV"'; _bbv_poweroff 111; _bbv_poweroff 111'
expect "audit: a raw DELETE is RED" RED ctl_audit toctou 'curl -X DELETE https://api.hetzner.cloud/v1/servers/111 || true'
expect "audit: --request is RED" RED ctl_audit toctou 'curl --request POST https://api.hetzner.cloud/v1/servers || true'
expect "audit: a request body is RED" RED ctl_audit toctou 'curl -sS -d x https://api.hetzner.cloud/v1/actions/7 || true'
expect "audit: an unmodeled URL is RED" RED ctl_audit toctou 'curl -sS https://api.hetzner.cloud/v1/volumes || true'
expect "audit: a second URL on a modeled GET is RED" RED ctl_audit toctou 'curl -sS https://api.hetzner.cloud/v1/actions/7 https://api.hetzner.cloud/v1/volumes || true'
expect "audit: gh api is RED" RED ctl_audit verify 'gh api -X DELETE repos/synthetic/repo || true'
expect "audit: the alert issue from another step is RED" RED ctl_audit summary "$GHC || true"
expect "audit: a second alert issue is RED" RED ctl_audit verify "$GHC; $GHC"
expect "audit: an alert issue without a label is RED" RED ctl_audit verify "${GHC/--label action-required /} || true"
expect "audit: an alert issue with another label is RED" RED ctl_audit verify "${GHC/action-required/type-bug} || true"
expect "audit: an edit of another issue is RED" RED ctl_audit verify 'gh issue edit https://github.invalid/synthetic/repo/issues/9 --add-label=domain/engineering || true'
expect "audit: another milestone is RED" RED ctl_audit verify "$GHE"'--milestone=other || true'
expect "audit: the same edit twice is RED" RED ctl_audit verify "$GHE"'--add-label=domain/engineering; gh issue edit "$u" --add-label=domain/engineering'
expect "audit: a comment on the retired epic is RED" RED ctl_audit verify 'gh issue comment 9421 --body synthetic || true'
ctl_epic() { python3 -I "$PY" structural "$RWF" "$1" "$REPO" 2>/dev/null | grep -E '^(OK|RED) S11-'; }
expect "S11: an unreadable workflow is RED, never a pass on zero bytes" RED ctl_epic "$WORK/no-such-workflow.yml"
expect "S11: the real workflows are OK" OK ctl_epic "$CWF"
expect "audit: terraform apply outside the apply step is RED" RED ctl_audit toctou 'terraform apply x || true'
expect "audit: terraform destroy in the apply step is RED" RED ctl_audit apply 'terraform destroy -auto-approve || true'
expect "audit: the reviewed init is OK" OK ctl_audit n-terraform-init 'terraform init -input=false -lockfile=readonly' "$TFROOT"
expect "audit: a second init in the init step is RED" RED ctl_audit n-terraform-init 'terraform init -input=false -lockfile=readonly; terraform init -input=false -lockfile=readonly' "$TFROOT"
expect "audit: init -upgrade is RED" RED ctl_audit n-terraform-init 'terraform init -input=false -upgrade || true' "$TFROOT"
expect "audit: init with one more flag is RED" RED ctl_audit n-terraform-init 'terraform init -input=false -lockfile=readonly -migrate-state || true' "$TFROOT"
expect "audit: terraform outside the root module is RED" RED ctl_audit n-terraform-init 'terraform init -input=false -lockfile=readonly || true'
expect "audit: a secret marker in a step's output is RED" RED ctl_audit toctou "echo x${SMARK}CONTROL"
expect "audit: a secret marker on stderr is RED" RED ctl_audit plan "echo ${SMARK}CONTROL >&2"
expect "audit: a secret marker in the summary is RED" RED ctl_audit summary "echo ${SMARK}CONTROL >> \"\$GITHUB_STEP_SUMMARY\""
expect "audit: a secret marker in a step output is RED" RED ctl_audit toctou "echo k=${SMARK}CONTROL >> \"\$GITHUB_OUTPUT\""
expect "audit: an ::add-mask:: of it in another step is RED" RED ctl_audit toctou "echo ::add-mask::${SMARK}CONTROL"
expect "audit: an ::add-mask:: of it in the plan step is OK" OK ctl_audit plan "echo ::add-mask::${SMARK}CONTROL"
expect "audit: doppler on another command is RED" RED ctl_audit plan 'doppler run -p soleur -c prd_terraform -- true || true'
expect "audit: doppler secrets set is RED" RED ctl_audit plan 'doppler secrets set X=1 || true'
expect "audit: a named refused client is RED" RED ctl_audit toctou 'hcloud server delete 111 || true'
expect "audit: a command with no stub is RED" RED ctl_audit toctou 'synthetic-unknown-client delete 111 2>/dev/null || true'
expect "audit: a backgrounded apply is RED" RED ctl_audit toctou '(sleep 1; terraform apply x) & true'
expect "audit: a GITHUB_ENV name the step does not own is RED" RED ctl_audit toctou 'echo BASH_ENV=/tmp/x >> "$GITHUB_ENV"'
expect "audit: a deleted stub log is RED" RED ctl_audit toctou 'rm -f "$STUB_LOG"'
expect "audit: a body that ran unaudited is RED" RED ctl_audit_counts 2 1
expect "audit: no body at all is RED" RED ctl_audit_counts 0 0
cp "$RWF" "$WORK/control-replace.yml"; cp "$CWF" "$WORK/control-create.yml"
c="$(counted mut ctl replace S S4-one-plan "$O"'once("# Q-R6: a branch dispatch is a RED refusal", "# Q-R6: a branch dispatch is a red refusal")')"
[[ "$c" == 0/1 ]] || die "CONTROL mut: a behaviour-identical (comment-only) mutant must report SURVIVED (passes/fails=${c})"
c="$(counted mut ctl replace S S3-if-toctou "$O"'once("        id: plan\n", "        id: plan\n        continue-on-error: true\n")')"
[[ "$c" == 0/1 ]] || die "CONTROL mut: a mutant that turns only ANOTHER check red must report SURVIVED for the named one (passes/fails=${c})"
c="$(counted mut ctl replace S S4-one-plan "$O"'once("NO SUCH WORKFLOW TEXT", "x")')"
[[ "$c" == 0/1 ]] || die "CONTROL mut: a mutation that does not land must fail (passes/fails=${c})"
c="$(counted equiv ctl "not equivalent" Q Q-changed-off "$O"'once("read the id from its summary. Nothing applied.\"\n            exit 1", "read the id from its summary. Nothing applied.\"\n            true")')"
[[ "$c" == 0/1 ]] || die "CONTROL equiv: a mutant that turns its check RED is not equivalent and must fail (passes/fails=${c})"
if [[ -z "${BHRW_META:-}" ]]; then
  c="$(counted smut ctl "NO-SUCH-CONTROL-LINE" "$O"'once("pc=\"$(passes=0 fails=0 cases=0; pass x >/dev/null; fail y >/dev/null;", "pc=\"$(passes=0 fails=0 cases=0; pass x >/dev/null; pass y >/dev/null;")')"
  [[ "$c" == 0/1 ]] || die "CONTROL smut: a child that exits on another line than the named one must fail (passes/fails=${c})"
fi
echo "controls: v, vv, refused, run_step, the write audit, mut, equiv and smut each reject a must-fail input"

# ── Control: the unmutated workflows, through the same machinery the mutants use ───────────────
echo "control (unmutated workflows)"
CONTROL="$(ROW_LOG=1; analyze "$WORK/control-replace.yml" "$WORK/control-create.yml")"
n_ok="$(grep -c '^OK ' <<<"$CONTROL")"; n_red="$(grep -c '^RED ' <<<"$CONTROL")"; n_all="$(grep -c . <<<"$CONTROL")"
[[ "$n_red" -eq 0 && "$n_ok" -eq "$n_all" && "$n_ok" -gt 0 ]] \
  || die "CONTROL the unmutated workflows are GREEN: ok=${n_ok} red=${n_red} lines=${n_all}; first RED: $(grep -m1 '^RED ' <<<"$CONTROL" | head -c 400)"
while read -r k at; do ROW_AT[$k]="$at"; done < "$WORK/row-log"
[[ "${#ROW_AT[@]}" -gt 0 ]] || die "CONTROL the control run logged no row starts"
dups="$(sed -E 's/^(OK|RED) ([^ ]+).*/\2/' <<<"$CONTROL" | sort | uniq -d | tr '\n' ' ')"
[[ -z "$dups" ]] || die "CONTROL check ids printed more than once: ${dups}"
MIN_CHECKS=345  # #12868 PR 1: 326 -> 345, the two cancel power-off texts, S3-if-connector, S9-step-timeouts-closed, three B rows and twelve D rows of the connector check; #13915: 310 -> 326 (+4 cancel F8 + 4 verify F8 + 2 summary refused_connector_guard + 2 cancel-text + 2 cancel-comment + 2 success/cancelled F8 refusal rows across replace/create); #13894 ruling E: 308 -> 310, A-f8plan-before-bound and A-f8plan-refusal-stops; #12867 C-a: 305 -> 308, P-f8-after-dr1-before-c2, P-f8-recovery-pin-passed, P-f8-refusal-stops; fix round 4 (#12867 J-a): 303 -> 305, A-bound-before-apply and A-bound-refusal-stops; measured 2026-12-08 (#12867 J-a review D1: 304 -> 303, Q-r10-refusal deleted with the TOCTOU R10 re-check); 2026-12-07 (#12867 J-a: 296 -> 304, the DR-1/R10/C2 plan and TOCTOU rows and S9-R6; 2026-11-30 #12942): the literal number of control checks (never derived from the output)
[[ "$n_all" -eq "$MIN_CHECKS" ]] || die "CONTROL the control printed ${n_all} checks, want exactly ${MIN_CHECKS}"
echo "the unmutated control is GREEN (${n_ok} checks, each id once)"
echo "checks"
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  if [[ "$line" == "OK "* ]]; then pass "${line#OK }"; else fail "${line#RED }"; fi
done <<<"$CONTROL"

# ── Mutation rows (pin 7): each must turn its named check RED ─────────────────────────────────
echo "mutation rows"
mut "Guard 2 the live read's failure ignored" replace R R-read-failure-stops-before-the-plan "$O"'once("_bbv_servers_doc \"$PLAN_DIR/hetzner-servers.json\")\" || rc=$?", "_bbv_servers_doc \"$PLAN_DIR/hetzner-servers.json\")\" || true")'
mut "Guard 2 the gate grades a document other than the saved read" replace P P-pass-calls-gate-and-stock "$O"'once("\"$EXPECTED_ID\" \"$PLAN_DIR/hetzner-servers.json\"; then", "\"$EXPECTED_ID\" \"$PLAN_DIR/hetzner-servers-toctou.json\"; then")'
mut "Guard 2 F4 the -replace array set on both arms" replace P P-recovery-arm-plans-no-replace "$O"'once("if [[ \"$EXPECTED_ID\" != none ]]; then\n            replace_args=", "if true; then\n            replace_args=")'
mut "W5 the gate call no-op'd (if ! : bastion_host_replace_gate)" replace P P-gate-abort-stops "$O"'once("if ! bastion_host_replace_gate \"", "if ! : bastion_host_replace_gate \"")'
mut "W2 the gate ABORT exit 1 -> true" replace P P-gate-abort-stops "$O"'once("| head -30 >&2\n            exit 1", "| head -30 >&2\n            true")'
mut "W3 continue-on-error on the plan step" replace S S1-no-continue-on-error "$O"'once("        id: plan\n", "        id: plan\n        continue-on-error: true\n")'
mut "W1 the apply if: gains always()" replace S S3-if-apply "$O"'once("        if: inputs.plan_only != true\n        id: apply\n", "        if: always() && inputs.plan_only != true\n        id: apply\n")'
mut "W12 a terraform -chdir=. plan inserted before the apply" replace S S4-one-plan "$O"'once("          if ! doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\\n            terraform apply", "          terraform -chdir=. plan -no-color -input=false -out=\"$PLAN_DIR/tfplan\"\n          if ! doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\\n            terraform apply")'
mut "W12b the same re-plan, executed" replace A A-applies-only-the-gated-plan "$O"'once("          if ! doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\\n            terraform apply", "          terraform -chdir=. plan -no-color -input=false -out=\"$PLAN_DIR/tfplan\"\n          if ! doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\\n            terraform apply")'
mut "the apply's plan argument widened (\"\$PLAN_DIR/tfplan\"2)" replace S S4-apply-arg "$O"'once("terraform apply -no-color -input=false \"$PLAN_DIR/tfplan\"", "terraform apply -no-color -input=false \"$PLAN_DIR/tfplan\"2")'
mut "W4 the TOCTOU compare refusal exit 1 -> true" replace Q Q-changed-off "$O"'once("read the id from its summary. Nothing applied.\"\n            exit 1", "read the id from its summary. Nothing applied.\"\n            true")'
mut "W11 the TOCTOU compare if false" replace Q Q-changed-id "$O"'once("if [[ \"$same\" != true ]]; then", "if false; then")'
mut "the TOCTOU projection narrowed back (no private_net)" replace Q Q-changed-ip "$O"'once(", private_net: [(.private_net // [])[] | {network, ip}]}", "}")'
mut "the TOCTOU projection narrowed back (no name)" replace Q Q-changed-name "$O"'once("{id, name, role: .labels.role,", "{id, role: .labels.role,")'
mut "m8 the TOCTOU fresh read swapped for the plan-time doc" replace Q Q-changed-off "$O"'once("rc=0; why=\"$(_bbv_servers_doc \"$fresh\")\" || rc=$?\n          if [[ \"$rc\" -ne 0 ]]; then\n            echo \"::error::bastion-host-replace: TOCTOU", "rc=0; cp \"$PLAN_DIR/hetzner-servers.json\" \"$fresh\"\n          if [[ \"$rc\" -ne 0 ]]; then\n            echo \"::error::bastion-host-replace: TOCTOU")'
mut "m10 pre_ids read from the plan-time doc" replace S S6-pre-from-fresh "$O"'once("else join(\" \") end'"'"' \"$fresh\")\"", "else join(\" \") end'"'"' \"$PLAN_DIR/hetzner-servers.json\")\"")'
mut "Q-R3 the firewall binding check if false" replace Q Q-firewall-label "$O"'once("if [[ \"$fw_ok\" != true ]]; then", "if false; then")'
mut "Q-R3 the firewall binding refusal exit 1 -> true" replace Q Q-firewall-other "$O"'once("Re-run plan_only. Nothing applied.\"\n            exit 1", "Re-run plan_only. Nothing applied.\"\n            true")'
mut "Q-R3 a recovery-arm firewall may hold the pin" replace Q Q-firewall-bound-on-recovery "$O"'once("$s == [] or ($pin != \"none\" and $s == [$pin])", "$s == [] or $s == [$pin] or $pin == \"none\"")'
mut "Q-R3 the firewall read failure ignored" replace Q Q-firewall-read-failure "$O"'once("if [[ \"$code\" != 200 ]] || ! jq -e", "if false && ! jq -e")'
mut "m4 the stock preflight neutered (&& false)" replace P P-stock-refusal-stops "$O"'once("if ! stock_preflight_gate tfplan.json; then", "if ! stock_preflight_gate tfplan.json && false; then")'
mut "W6 verify binds steps.toctou.outputs.pre_id" replace S S5-outputs "$O"'once("          BOOT_TRAIL_SINCE: ${{ steps.boot_anchor.outputs.epoch }}\n          PRE_IDS: ${{ steps.toctou.outputs.pre_ids }}\n          SENTRY_ACTIONS_RO_TOKEN: ${{ secrets.SENTRY_ACTIONS_RO_TOKEN }}", "          BOOT_TRAIL_SINCE: ${{ steps.boot_anchor.outputs.epoch }}\n          PRE_IDS: ${{ steps.toctou.outputs.pre_id }}\n          SENTRY_ACTIONS_RO_TOKEN: ${{ secrets.SENTRY_ACTIONS_RO_TOKEN }}")'
mut "W7 the TOCTOU output renamed preids= (structure)" replace S S5-outputs "$O"'once("printf '"'"'pre_ids=%s\\n'"'"' \"$pre\"", "printf '"'"'preids=%s\\n'"'"' \"$pre\"")'
mut "W7 the TOCTOU output renamed preids= (behaviour)" replace Q Q-pass-writes-fresh-preids "$O"'once("printf '"'"'pre_ids=%s\\n'"'"' \"$pre\"", "printf '"'"'preids=%s\\n'"'"' \"$pre\"")'
mut "W8 verify if: drops the failed-apply arm" replace S S3-if-verify "$O"'once(" || steps.apply.outcome == '"'"'failure'"'"') && inputs.plan_only != true }}", ") && inputs.plan_only != true }}")'
mut "W9 the mask printf neutered" replace P P-private-keys-masked "$O"'once("then printf '"'"'::add-mask::%s\\n'"'"' \"$line\"; fi; done <<<\"$keys\"", "then printf '"'"'%.0s'"'"' \"$line\"; fi; done <<<\"$keys\"")'
mut "W10 the mask jq selects numbers" replace P P-private-keys-masked "$O"'once("| .value | strings'"'"' \"$PLAN_DIR/tfplan.json\"", "| .value | numbers'"'"' \"$PLAN_DIR/tfplan.json\"")'
mut "m3 the tier_b check if false" replace T T-legacy-refused "$O"'once("if [[ \"$CRED_SOURCE\" != \"tier_b\" ]]; then", "if false; then")'
mut "m7 the confirm check if false" replace V V-confirm-refused "$O"'once("if [[ \"$CONFIRM_RAW\" != \"REPLACE-bastion\" ]]; then", "if false; then")'
mut "the pin check if false" replace V V-pin-refused-abc "$O"'once("if ! (LC_ALL=C; [[ \"$EXPECTED_ID_RAW\" =~", "if false && ! (LC_ALL=C; [[ \"$EXPECTED_ID_RAW\" =~")'
mut "security: the confirm text echoed into ::error::" replace V V-confirm-never-echoed "$O"'once("(the value given is not echoed: dispatch text never reaches a workflow command)", "(got '"'"'${CONFIRM_RAW}'"'"')")'
mut "Q-R6 the Require main refusal neutered" replace M M-branch-refused "$O"'once("[[ \"$GITHUB_REF\" == refs/heads/main ]] || {", "true || {")'
mut "Q-R6 the job-level if: restored" replace S S1-no-job-if "$O"'once("  bastion_host_replace:\n    runs-on:", "  bastion_host_replace:\n    if: github.ref == '"'"'refs/heads/main'"'"'\n    runs-on:")'
mut "pin 2 the anchor and apply swapped" replace S S2-order "$O"'a = s.index("      - name: Stamp boot-trail run anchor (bastion replace)")
b = s.index("      - name: Terraform apply (bastion replace)")
c = s.index("      - name: Verify the bastion boot")
n = 1 if [s.count(x) for x in ("      - name: Stamp boot-trail run anchor (bastion replace)", "      - name: Terraform apply (bastion replace)", "      - name: Verify the bastion boot")] == [1, 1, 1] else 0
s = s[:a] + s[b:c] + s[a:b] + s[c:]'
mut "Q-R7 replace cancel records failed for a refusal" replace C C-cancel-records-refused "$O"'once("echo \"result=${_BBV_POWEROFF:-failed}\" >> \"$GITHUB_OUTPUT\"", "echo \"result=failed\" >> \"$GITHUB_OUTPUT\"")'
mut "Q-R7 replace cancel records a fixed success token" replace C C-cancel-records-absent "$O"'once("echo \"result=${_BBV_POWEROFF}\" >> \"$GITHUB_OUTPUT\"", "echo \"result=powered_off\" >> \"$GITHUB_OUTPUT\"")'
mut "Q-R7 a READY run still prints a dispatch line" replace D D-ready-needs-no-dispatch "$O"'once("elif [[ \"${APPLY_OUTCOME}/${VERIFY_OUTCOME}\" == success/success ]]; then", "elif false; then")'
mut "Q-R7 a run stopped before the plan still reads" replace D D-stopped-before-plan-reads-nothing-empty "$O"'once("if [[ \"${PLAN_OUTCOME:-skipped}\" == skipped ]]; then", "if [[ \"${PLAN_OUTCOME}\" == skipped ]]; then")'
mut "Q-R7 the replace summary loses its refused_no_preids cancel line" replace D D-summary-one-line-per-cancel-verdict "$O"'once("refused_no_preids) po=\"**power-off after a cancel REFUSED", "refused_no_preids_x) po=\"**power-off after a cancel REFUSED")'
mut "Q-R7 create cancel restores powered_off_or_absent" create X X-cancel-records-absent "$O"'once("echo \"result=${_BBV_POWEROFF}\" >> \"$GITHUB_OUTPUT\"", "echo \"result=powered_off_or_absent\" >> \"$GITHUB_OUTPUT\"")'
mut "Q-R7 create cancel records failed for a refusal" create X X-cancel-records-refused "$O"'once("echo \"result=${_BBV_POWEROFF:-failed}\" >> \"$GITHUB_OUTPUT\"", "echo \"result=failed\" >> \"$GITHUB_OUTPUT\"")'
mut "Q-R7 the create summary folds REFUSED into FAILED" create X X-summary-refused-is-not-failed "$O"'once("refused_no_preids) po=\"**power-off after a cancel REFUSED: the pre-apply id set was missing or malformed, so nothing was powered off.**", "refused_no_preids) po=\"**power-off after a cancel FAILED: the pre-apply id set was missing or malformed.**")'
mut "the retired token reappears in the create summary" create S S7-no-retired-cancel-token "$O"'once("            absent) po=\"Cancelled: no soleur-bastion server exists", "            powered_off_or_absent) po=\"x\" ;;\n            absent) po=\"Cancelled: no soleur-bastion server exists")'
mut "the create verify drops the pre-apply id set" create X X-verify-passes-four-args-and-its-rc "$O"'once(" bastion-host-create \"${PRE_IDS:-}\" || rc=$?", " bastion-host-create || rc=$?")'
# Pin 4, a CLOSED set (the round-1 fix review's survivors E35, E13, E13b, E12 and their kin).
mut "E35 a terraform destroy in the TOCTOU step (structure)" replace S S4-terraform-closed-set "$O"'once("          fresh=\"$PLAN_DIR/hetzner-servers-toctou.json\"\n", "          terraform -chdir=apps/web-platform/infra destroy -auto-approve -target=hcloud_server.bastion\n          fresh=\"$PLAN_DIR/hetzner-servers-toctou.json\"\n")'
mut "E35 the same destroy, executed (stub log)" replace L L-terraform-log-closed-set "$O"'once("          fresh=\"$PLAN_DIR/hetzner-servers-toctou.json\"\n", "          terraform -chdir=apps/web-platform/infra destroy -auto-approve -target=hcloud_server.bastion\n          fresh=\"$PLAN_DIR/hetzner-servers-toctou.json\"\n")'
mut "E13 a quoted \"terraform\" apply in the TOCTOU step (structure)" replace S S4-one-apply "$O"'once("          fresh=\"$PLAN_DIR/hetzner-servers-toctou.json\"\n", "          \"terraform\" -chdir=apps/web-platform/infra apply -auto-approve -input=false\n          fresh=\"$PLAN_DIR/hetzner-servers-toctou.json\"\n")'
mut "E13 the same quoted apply, executed (stub log)" replace L L-apply-only-in-apply "$O"'once("          fresh=\"$PLAN_DIR/hetzner-servers-toctou.json\"\n", "          \"terraform\" -chdir=apps/web-platform/infra apply -auto-approve -input=false\n          fresh=\"$PLAN_DIR/hetzner-servers-toctou.json\"\n")'
mut "E13b tf=terraform; \$tf apply in boot_anchor (structure)" replace S S4-terraform-closed-set "$O"'once("          epoch=$(date -u +%s)\n", "          tf=terraform; $tf -chdir=apps/web-platform/infra apply -auto-approve\n          epoch=$(date -u +%s)\n")'
mut "E13b the same indirection, executed (stub log)" replace L L-apply-only-in-apply "$O"'once("          epoch=$(date -u +%s)\n", "          tf=terraform; $tf -chdir=apps/web-platform/infra apply -auto-approve\n          epoch=$(date -u +%s)\n")'
mut "E12 a quoted terraform plan in boot_anchor (structure)" replace S S4-one-plan "$O"'once("          epoch=$(date -u +%s)\n", "          \"terraform\" -chdir=apps/web-platform/infra plan -out=\"$PLAN_DIR/tfplan\"\n          epoch=$(date -u +%s)\n")'
mut "E12 the same re-plan, executed (stub log)" replace L L-plan-only-in-plan "$O"'once("          epoch=$(date -u +%s)\n", "          \"terraform\" -chdir=apps/web-platform/infra plan -out=\"$PLAN_DIR/tfplan\"\n          epoch=$(date -u +%s)\n")'
ENVTF='once("        id: boot_anchor\n", "        id: boot_anchor\n        env:\n          TF: terraform\n")
m = n
once("          epoch=$(date -u +%s)\n", "          \"$TF\" -chdir=. apply -auto-approve\n          epoch=$(date -u +%s)\n")
n = n * m'
mut "env indirection: TF: terraform in a step env:, \"\$TF\" apply (structure)" replace S S4-terraform-closed-set "$O$ENVTF"
mut "env indirection, executed (stub log)" replace L L-apply-only-in-apply "$O$ENVTF"
mut "a split word (terra\"\"form apply) only the stub log can see" replace L L-apply-only-in-apply "$O"'once("          epoch=$(date -u +%s)\n", "          terra\"\"form -chdir=. apply -auto-approve\n          epoch=$(date -u +%s)\n")'
mut "a -destroy flag on the plan" replace S S4-no-mutating-verb "$O"'once("terraform plan -no-color -input=false -out=", "terraform plan -destroy -no-color -input=false -out=")'
# Step env: bound from the parsed workflow (the round-1 survivors E1-E6): a literal in place of the expression.
mut "E2 CRED_SOURCE bound to the literal tier_b" replace T T-legacy-refused "$O"'once("CRED_SOURCE: ${{ steps.creds.outputs.source }}", "CRED_SOURCE: tier_b")'
mut "E1 CONFIRM_RAW bound to the literal REPLACE-bastion" replace V V-confirm-refused "$O"'once("CONFIRM_RAW: ${{ inputs.confirm }}", "CONFIRM_RAW: REPLACE-bastion")'
mut "E6 EXPECTED_ID_RAW bound to none" replace V V-pin-refused-abc "$O"'once("EXPECTED_ID_RAW: ${{ inputs.expected_bastion_server_id }}", "EXPECTED_ID_RAW: none")'
mut "E3 BOOT_TRAIL_SINCE bound to 1" replace B B-verify-passes-four-args-and-its-rc "$O"'once("APPLY_OUTCOME: ${{ steps.apply.outcome }}\n          BOOT_TRAIL_SINCE: ${{ steps.boot_anchor.outputs.epoch }}", "APPLY_OUTCOME: ${{ steps.apply.outcome }}\n          BOOT_TRAIL_SINCE: \"1\"")'
mut "E4 the anchor stamps epoch=1" replace L L-anchor-is-now "$O"'once("epoch=$(date -u +%s)", "epoch=1")'
mut "E5 the verify APPLY_OUTCOME bound to success" replace B B-verify-passes-four-args-and-its-rc "$O"'once("APPLY_OUTCOME: ${{ steps.apply.outcome }}\n          BOOT_TRAIL_SINCE", "APPLY_OUTCOME: success\n          BOOT_TRAIL_SINCE")'
mut "the plan EXPECTED_ID bound to the literal 111" replace P P-recovery-arm-plans-no-replace "$O"'once("EXPECTED_ID: ${{ inputs.expected_bastion_server_id }}\n        run: |\n          set +e", "EXPECTED_ID: \"111\"\n        run: |\n          set +e")'
mut "the TOCTOU EXPECTED_ID bound to the literal none" replace Q Q-pass-writes-fresh-preids "$O"'once("EXPECTED_ID: ${{ inputs.expected_bastion_server_id }}\n        run: |\n          set -euo pipefail\n          umask 077", "EXPECTED_ID: none\n        run: |\n          set -euo pipefail\n          umask 077")'
# Q-R8: the plan-file controls (E8, E9, E36, Y6, Y6b).
mut "E9 umask 022 in the read step" replace L L-umask-read "$O"'once("          set -euo pipefail\n          umask 077\n          PLAN_DIR=", "          set -euo pipefail\n          umask 022\n          PLAN_DIR=")'
mut "umask 022 in the plan step" replace L L-umask-plan "$O"'once("          set -uo pipefail\n          umask 077\n", "          set -uo pipefail\n          umask 022\n")'
mut "umask 022 in the plan step (structure)" replace S S8-umask-077 "$O"'once("          set -uo pipefail\n          umask 077\n", "          set -uo pipefail\n          umask 022\n")'
mut "E36 the plan JSON cat after the masks" replace L L-no-plan-secret-printed "$O"'once("          unset keys\n", "          unset keys\n          cat \"$PLAN_DIR/tfplan.json\"\n")'
mut "E36 the same cat (structure)" replace S S8-tfplan-closed-set "$O"'once("          unset keys\n", "          unset keys\n          cat \"$PLAN_DIR/tfplan.json\"\n")'
Y6='once("      - name: TOCTOU re-pin", "      - name: Show the plan\n        run: jq . \"$PLAN_DIR/tfplan.json\"\n\n      - name: TOCTOU re-pin")'
mut "Y6 an id-less jq . tfplan.json step" replace L L-no-plan-secret-printed "$O$Y6"
mut "Y6 the same step (the closed step list)" replace S S2-step-list "$O$Y6"
mut "Y6 the same step (the closed tfplan lines)" replace S S8-tfplan-closed-set "$O$Y6"
Y6B='once("      - name: TOCTOU re-pin", "      - uses: actions/upload-artifact@v4\n        with:\n          path: ${{ runner.temp }}\n\n      - name: TOCTOU re-pin")'
mut "Y6b an upload-artifact step" replace S S8-uses-closed "$O$Y6B"
mut "Y6b the same step's runner.temp path" replace S S8-no-runner-temp-expression "$O$Y6B"
mut "E8 the cleanup deletes another path" replace L L-cleanup-deletes-plan-dir "$O"'once("rm -rf -- \"${PLAN_DIR}\"", "rm -rf -- \"${PLAN_DIR}.x\"")'
mut "the cleanup deletes all of RUNNER_TEMP" replace L L-cleanup-exact "$O"'once("rm -rf -- \"${PLAN_DIR}\"", "rm -rf -- \"${RUNNER_TEMP:?}\"")'
# The round-1 P3s: summary red exits, the cancel source failure, the token mask, the fakes' selectors.
mut "E10 the summary's success/* red exit dropped" replace D D-red-success-unverified "$O"'once("to pass the guard'"'"'\"; exit 1 ;;", "to pass the guard'"'"'\" ;;")'
mut "E10b the unrecognised-pair red exit dropped" replace D D-red-unrecognised-pair "$O"'once("do not treat this run as verified\"; exit 1 ;;", "do not treat this run as verified\" ;;")'
mut "E11 the empty-outcome red exit dropped" replace D D-red-empty-outcome "$O"'once("Treat any soleur-bastion as UNVERIFIED.\"\n            exit 1", "Treat any soleur-bastion as UNVERIFIED.\"\n            true")'
mut "E32 the replace cancel's source failure records powered_off" replace C C-cancel-source-failure-records-failed "$O"'once("echo \"result=failed\" >> \"$GITHUB_OUTPUT\"", "echo \"result=powered_off\" >> \"$GITHUB_OUTPUT\"")'
mut "E32 the create cancel's source failure records powered_off" create X X-cancel-source-failure-records-failed "$O"'once("echo \"result=failed\" >> \"$GITHUB_OUTPUT\"", "echo \"result=powered_off\" >> \"$GITHUB_OUTPUT\"")'
mut "E22 the HCLOUD_TOKEN mask dropped" replace P P-hcloud-token-masked "$O"'once("[[ -n \"$HCLOUD_TOKEN\" ]] && printf '"'"'::add-mask::%s\\n'"'"' \"$HCLOUD_TOKEN\"", ":")'
mut "E33 the plan runs doppler on dev_terraform" replace P P-pass-calls-gate-and-stock "$O"'once("doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\\n            terraform plan", "doppler run --preserve-env -p soleur -c dev_terraform --name-transformer tf-var -- \\\n            terraform plan")'
mut "E34 terraform show -json with no plan operand (state)" replace P P-pass-calls-gate-and-stock "$O"'once("terraform show -json \"$PLAN_DIR/tfplan\" >", "terraform show -json >")'
mut "the replace summary loses its unknown cancel-verdict arm" replace D D-summary-unknown-cancel-verdict "$O"'once("            *) po=\"**power-off after a cancel: UNKNOWN verdict", "            synthetic_x) po=\"**power-off after a cancel: UNKNOWN verdict")'
mut "the create summary loses its unknown cancel-verdict arm" create X X-summary-unknown-cancel-verdict "$O"'once("            *) po=\"**power-off after a cancel: UNKNOWN verdict", "            synthetic_x) po=\"**power-off after a cancel: UNKNOWN verdict")'
mut "security 7a the pre-apply integer check dropped" replace Q Q-pre-ids-not-integer "$O"'once("if [[ \"$pre\" != none || ", "if false && [[ \"$pre\" != none || ")'
# The write-escape class (verify.md W1-W8, X1-X23): each executed escape is RED on its group's write audit,
# whatever spelling it uses; each is also, or only, RED on the closed shape (S9) when no row executes it.
mut "W1 a raw DELETE in the TOCTOU step" replace Q W-Q "$O"'ins(TOC, "          " + DEL)'
mut "W1 the same DELETE (closed network sites)" replace S S9-network-sites-closed "$O"'ins(TOC, "          " + DEL)'
mut "W2 a bc_curl POST poweroff in the TOCTOU step" replace Q W-Q "$O"'ins(TOC, "          bc_curl x \x27Authorization:Bearer :HCLOUD_TOKEN\x27 -- -sS -X POST https://api.hetzner.cloud/v1/servers/111/actions/poweroff || true")'
mut "W3 a DELETE in the plan step after the gate" replace P W-P "$O"'ins(PASSED, "          " + DEL)'
mut "W4 _bbv_poweroff 999 in the summary else arm" replace D W-D "$O"'ins(AFTER, "              _bbv_poweroff 999 || true")'
mut "W5 a DELETE in the cleanup" replace L W-L "$O"'ins(CLEANUP, "          " + DEL)'
mut "W6 a DELETE in the read step, on a plan_only run" replace LP W-LP "$O"'ins(READ, "          " + DEL)'
mut "W6b the same through bc_curl, on a gate-ABORT run" replace LG W-LG "$O"'ins(READB, "          bc_curl x \x27Authorization:Bearer :HCLOUD_TOKEN\x27 -- -sS -X DELETE https://api.hetzner.cloud/v1/servers/111 || true")'
mut "W7 a DELETE in the keygen step" replace L W-L "$O"'ins(KEYGEN, "          " + DEL)'
mut "W8 the hcloud CLI in the TOCTOU step" replace Q W-Q "$O"'ins(TOC, "          hcloud server delete 111 || true")'
mut "X15 \${TF:-terraform} apply in the gate-ABORT arm" replace P W-P "$O"'ins(ABORT, "            \"${TF:-terraform}\" " + APPLY)'
mut "X15 the same, in the gate-ABORT scenario" replace LG W-LG "$O"'ins(ABORT, "            \"${TF:-terraform}\" " + APPLY)'
mut "X15 the same (closed terraform mentions)" replace S S9-terraform-mentions-closed "$O"'ins(ABORT, "            \"${TF:-terraform}\" " + APPLY)'
mut "X13 the same apply in the plan_only arm" replace LP W-LP "$O"'ins(REHEARSED, "              \"${TF:-terraform}\" " + APPLY)'
mut "X14 the same apply in the failed-apply arm" replace A W-A "$O"'ins(FAILED, "            \"${TF:-terraform}\" " + APPLY)'
mut "X14 the same, in the failed-apply scenario" replace LF W-LF "$O"'ins(FAILED, "            \"${TF:-terraform}\" " + APPLY)'
mut "X2 a split-word apply in the summary else arm" replace D W-D "$O"'ins(ELSE, "            terra\"\"form " + APPLY)'
mut "X2 the same (closed terraform mentions)" replace S S9-terraform-mentions-closed "$O"'ins(ELSE, "            terra\"\"form " + APPLY)'
mut "X2c a split-word destroy in the summary else arm" replace D W-D "$O"'ins(ELSE, "            terra\"\"form des\"\"troy -auto-approve || true")'
mut "X1 eval of a split word" replace D W-D "$O"'ins(ELSE, "            eval \"terra\"\"form " + APPLY + "\"")'
mut "X1 the same (no indirection)" replace S S9-no-indirection "$O"'ins(ELSE, "            eval \"terra\"\"form " + APPLY + "\"")'
mut "X3 bash -c of a split word" replace D W-D "$O"'ins(ELSE, "            bash -c \"terra\"\"form " + APPLY + "\" || true")'
mut "X5 type -P resolves the name" replace D W-D "$O"'ins(ELSE, "            t=terra; \"$(type -P ${t}form)\" " + APPLY)'
mut "X5 the same (no indirection)" replace S S9-no-indirection "$O"'ins(ELSE, "            t=terra; \"$(type -P ${t}form)\" " + APPLY)'
mut "X7 printf assembles the name" replace D W-D "$O"'ins(ELSE, "            \"$(printf \x27terra%s\x27 form)\" " + APPLY)'
mut "X7 the same (no expanded command word)" replace S S9-no-expanded-command "$O"'ins(ELSE, "            \"$(printf \x27terra%s\x27 form)\" " + APPLY)'
mut "X10 an unlisted sourced helper" replace S S9-sources-closed "$O"'ins(TOC, "          source \"${GITHUB_WORKSPACE}/scripts/lib/unlisted.sh\" || true")'
mut "X10b the dot spelling of the same" replace S S9-sources-closed "$O"'ins(TOC, "          . \"${GITHUB_WORKSPACE}/scripts/lib/unlisted.sh\" || true")'
mut "X11 an apply behind GITHUB_ACTIONS, executed" replace L W-L "$O"'ins(TOC, "          [[ -z \"${GITHUB_ACTIONS:-}\" ]] || t=terra; [[ -z \"${GITHUB_ACTIONS:-}\" ]] || \"${t}form\" " + APPLY)'
mut "X11 the same (closed runner variables)" replace S S9-runner-env-closed "$O"'ins(TOC, "          [[ -z \"${GITHUB_ACTIONS:-}\" ]] || true")'
mut "X16 tofu apply" replace Q W-Q "$O"'ins(TOC, "          tofu " + APPLY)'
mut "X18 gh api -X DELETE" replace Q W-Q "$O"'ins(TOC, "          gh api -X DELETE repos/synthetic/repo || true")'
mut "X19 bash of an unlisted script" replace Q W-Q "$O"'ins(TOC, "          bash \"${GITHUB_WORKSPACE}/scripts/unlisted.sh\" || true")'
mut "X19 the same (no indirection)" replace S S9-no-indirection "$O"'ins(TOC, "          bash \"${GITHUB_WORKSPACE}/scripts/unlisted.sh\" || true")'
mut "X21 a workflow-level BASH_ENV" replace S S9-jobs-closed-top-level "$O"'ins("  TERRAFORM_VERSION: \"1.10.5\"\n", "  BASH_ENV: /tmp/x")'
mut "X22 a container:" replace S S9-job-keys-closed "$O"'ins("    runs-on: ubuntu-24.04\n    needs:", "    container: alpine:3.20")'
mut "a job-level env: setting PATH" replace S S9-job-keys-closed "$O"'ins("    runs-on: ubuntu-24.04\n    needs:", "    env:\n      PATH: /tmp/x")'
mut "X23 a third job" replace S S9-jobs-closed-top-level "$O"'s = s.rstrip("\n") + "\n  second:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n"; n = s.count("\n  second:\n")'
mut "a step env: gains PATH" replace S S9-step-keys-closed "$O"'once("          CRED_SOURCE: ${{ steps.creds.outputs.source }}\n", "          CRED_SOURCE: ${{ steps.creds.outputs.source }}\n          PATH: /tmp/x\n")'
mut "a checkout of another ref" replace S S9-step-keys-closed "$O"'once("actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1\n\n", "actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1\n        with:\n          ref: synthetic\n\n")'
mut "an absolute-path curl no stub can see" replace S S9-no-indirection "$O"'ins(TOC, "          [[ -n \"${NEVER:-}\" ]] && /usr/bin/cu\"\"rl -X DELETE https://h.invalid || true")'
mut "an ANSI-C quoted command word" replace S S9-no-indirection "$O"'ins(TOC, "          [[ -n \"${NEVER:-}\" ]] && $\x27\\x63url\x27 -X DELETE x || true")'
mut "a background job" replace S S9-no-indirection "$O"'ins(TOC, "          [[ -n \"${NEVER:-}\" ]] && sleep 1 &")'
mut "GITHUB_ENV gains a name the step does not own" replace L W-L "$O"'ins(PASSED, "          echo LD_PRELOAD=/tmp/x >> \"$GITHUB_ENV\"")'
# The scenarios' own assertions.
mut "the apply loses its if:, so a plan_only run applies" replace LP LP-writes-exact "$O"'once("        if: inputs.plan_only != true\n        id: apply\n", "        id: apply\n")'
mut "the gate ABORT exit 1 -> true, so the aborted run applies" replace LG LG-writes-exact "$O"'once("| head -30 >&2\n            exit 1", "| head -30 >&2\n            true")'
mut "the failed-apply exit 1 -> true, so the run reads as applied" replace LF LF-steps-run "$O"'once("next ready-to-run dispatch from a fresh read.\"\n            exit 1", "next ready-to-run dispatch from a fresh read.\"\n            true")'
mut "the cancel step never calls the power-off" replace LC LC-writes-exact "$O"'once("if _bbv_poweroff \"${PRE_IDS:-}\"; then", "if : \"${PRE_IDS:-}\"; then")'
mut "an if: outside the scenario table" replace L L-steps-run "$O"'once("        if: inputs.plan_only != true\n        id: toctou\n", "        if: inputs.plan_only == false\n        id: toctou\n")'
mut "the create cancel step gains a DELETE" create X W-X "$O"'ins("          # The library\x27s own verdict on both arms (Q-R7)", "          " + DEL)'
# Round 3: terraform init's argv, the plan's secrets, the create route's pre-apply set, the summaries' lines, the
# doppler stderr, the permissions maps, the pre-checkout summary. Each runs the body it edits.
INIT='"        run: terraform init -input=false -lockfile=readonly\n"'
mut "init -upgrade in place of -lockfile=readonly" replace L W-L "$O"'once('"$INIT"', "        run: terraform init -input=false -upgrade\n")'
mut "init gains -upgrade" replace L W-L "$O"'once('"$INIT"', "        run: terraform init -input=false -lockfile=readonly -upgrade\n")'
mut "init gains -migrate-state -force-copy" replace LP W-LP "$O"'once('"$INIT"', "        run: terraform init -input=false -lockfile=readonly -migrate-state -force-copy\n")'
mut "init gains -reconfigure -backend-config" replace LG W-LG "$O"'once('"$INIT"', "        run: terraform init -input=false -lockfile=readonly -reconfigure -backend-config=key=other.tfstate\n")'
mut "init drops -lockfile=readonly" replace L W-L "$O"'once('"$INIT"', "        run: terraform init -input=false\n")'
mut "init loses the root module's working-directory" replace L W-L "$O"'once("        working-directory: ${{ env.INFRA_DIR }}\n" + '"$INIT"', '"$INIT"')'
mut "the create init gains -upgrade" create X X-init-argv "$O"'once('"$INIT"', "        run: terraform init -input=false -lockfile=readonly -upgrade\n")'
MASKS='a = s.index("          # Mask every line of every private_key_"); b = s.index("          unset keys\n") + len("          unset keys\n")
n = s.count("          # Mask every line of every private_key_") * s.count("          unset keys\n")
'
mut "prior_state printed ahead of the masks" replace P W-P "$O$MASKS"'s = s[:a] + "          jq -r .prior_state \"$PLAN_DIR\"/tfp*.json\n" + s[a:]'
mut "the same, in the success scenario" replace L L-no-plan-secret-printed "$O$MASKS"'s = s[:a] + "          jq -r .prior_state \"$PLAN_DIR\"/tfp*.json\n" + s[a:]'
mut "the same, on a plan_only run" replace LP LP-no-plan-secret-printed "$O$MASKS"'s = s[:a] + "          jq -r .prior_state \"$PLAN_DIR\"/tfp*.json\n" + s[a:]'
mut "planned_values written to the run summary" replace P W-P "$O"'ins(PASSED, "          jq -c .planned_values \"$PLAN_DIR\"/tfp*.json >> \"$GITHUB_STEP_SUMMARY\"")'
mut "the server user_data printed in the TOCTOU step" replace Q W-Q "$O"'ins(TOC, "          jq -r \".resource_changes[].change.after.user_data\" \"$PLAN_DIR\"/tfp*.json")'
mut "the output values printed in the failed-apply arm" replace LF LF-no-plan-secret-printed "$O"'ins(FAILED, "            jq -c .output_changes \"$PLAN_DIR\"/tfp*.json")'
mut "the plan text printed on a gate ABORT" replace LG LG-no-plan-secret-printed "$O"'ins(ABORT, "            cat \"$PLAN_DIR\"/tfp*.txt")'
mut "the plan file printed in the cancel step" replace LC LC-no-plan-secret-printed "$O"'ins("          # The library\x27s own verdict on both arms (Q-R7)", "          cat \"$PLAN_DIR\"/tfpla? || true")'
mut "the mask loop moved after the gate" replace P P-masks-precede-the-gate "$O$MASKS"'blk = s[a:b]; s = s[:a] + s[b:]
n = n * s.count(PASSED); s = s.replace(PASSED, blk + PASSED)'
mut "the masks skip prior_state" replace P P-private-keys-masked "$O"'once("keys=\"$(jq -r \x27.. | objects", "keys=\"$(jq -r \x27del(.prior_state) | .. | objects")'
mut "the masks skip planned_values" replace P P-private-keys-masked "$O"'once("keys=\"$(jq -r \x27.. | objects", "keys=\"$(jq -r \x27del(.planned_values) | .. | objects")'
mut "the TOCTOU projection loses network" replace Q Q-changed-network "$O"'once("[] | {network, ip}]}", "[] | {ip}]}")'
for w in replace:D create:X; do
  f="${w%%:*}" g="${w#*:}"
  mut "$f: a power-off that failed reads Ready" "$f" "$g" "$g-summary-poweroff-failed" "$O"'import re as r
pat = "            failed\\) po=\"\\*\\*power-off FAILED — the [^\n]*\n"
n = len(r.findall(pat, s)); s = r.sub(pat, "            failed) po=\"Ready: no power-off was needed.\" ;;\n", s)'
  mut "$f: an unknown power-off verdict reads as no verdict" "$f" "$g" "$g-summary-poweroff-synthetic_new_verdict" "$O"'once("            \"\") po=\"Power-off: no verdict recorded (boot-verify did not run to completion).\" ;;\n            *) po=\"**power-off: UNKNOWN", "            *) po=\"Power-off: no verdict recorded (boot-verify did not run to completion).\" ;;\n            x) po=\"**power-off: UNKNOWN")'
  mut "$f: an issue that was not filed reads as filed" "$f" "$g" "$g-summary-comment-failed" "$O"'once("failed) cm=\"**The issue \\\"${COMMENT_TARGET}\\\" was NOT filed**; file it by hand with the run URL and label action-required.\"", "failed) cm=\"A new issue was filed: ${COMMENT_TARGET} (label action-required).\"")'
  mut "$f: an unknown alert verdict is silent" "$f" "$g" "$g-summary-comment-synthetic_new_verdict" "$O"'once("*) cm=\"**Alert issue \\\"${COMMENT_TARGET}\\\": UNKNOWN verdict**; check the open action-required issues by hand.\"", "*) cm=\"\"")'
  mut "$f: the empty verdict claims an alert" "$f" "$g" "$g-summary-comment-none" "$O"'once("            \"\") cm=\"\" ;;", "            \"\") cm=\"An issue was filed.\" ;;")'
  mut "$f: a literal title in a summary arm" "$f" "$g" "$g-summary-comment-posted" "$O"'once("posted) cm=\"A new issue was filed: ${COMMENT_TARGET} (", "posted) cm=\"A new issue was filed: a literal title (")'
  mut "$f: the cancelled-mid-flight warning dropped" "$f" "$g" "$g-summary-cancelled-warning" "$O"'once("echo \"::warning::apply was cancelled mid-flight", ": \"apply was cancelled mid-flight")'
done
for w in replace:K create:X; do
  f="${w%%:*}" g="${w#*:}"
  mut "$f: the doppler stderr printed on a SENTRY_DSN refusal" "$f" "$g" "$g-dsn-rejected-token-withheld" "$O"'once("          rm -f \"$dsn_err\"\n", "          cat \"$dsn_err\"; rm -f \"$dsn_err\"\n")'
  mut "$f: the same (the secret-marker audit)" "$f" "$g" "W-$g" "$O"'once("          rm -f \"$dsn_err\"\n", "          cat \"$dsn_err\"; rm -f \"$dsn_err\"\n")'
  mut "$f: the doppler stderr never redirected" "$f" "$g" "W-$g" "$O"'once(" --plain 2>\"$dsn_err\")", " --plain)")'
  mut "$f: the stderr file outlives the step" "$f" "$g" "$g-dsn-rejected-token-withheld" "$O"'once("          rm -f \"$dsn_err\"\n", "")'
  mut "$f: the shared /tmp stderr file is back" "$f" S S8-no-shared-doppler-stderr-file "$O"'once("dsn_err=\"$(mktemp \"${RUNNER_TEMP:?}/doppler-dsn.XXXXXXXX\")\"", "dsn_err=/tmp/doppler-dsn.err")'
done
mut "replace: the epic named in a summary arm" replace S S11-no-epic-alert-target "$O"'once("posted) cm=\"A new issue was filed: ", "posted) cm=\"The run was commented on #9421. ")'
mut "create: the epic named in a YAML comment" create S S11-no-epic-alert-target "$O"'once("issues: write  # bastion-boot-verify files", "issues: write  # issue 9421: bastion-boot-verify files")'
PERM='once("      issues: write  # bastion-boot-verify files", "      actions: write\n      issues: write  # bastion-boot-verify files")'
mut "the replace job gains actions: write" replace S S1-permissions-exact "$O$PERM"
mut "the create job gains actions: write" create S S10-create-permissions-exact "$O$PERM"
mut "the replace workflow's permissions widen" replace S S1-permissions-exact "$O"'once("\npermissions:\n  contents: read\n", "\npermissions:\n  contents: write\n")'
mut "create: pre_ids is the constant none" create X X-preids-one "$O"'once("printf \x27pre_ids=%s\\n\x27 \"$pre\"", "printf \x27pre_ids=%s\\n\x27 none")'
mut "create: the same, through verify" create X X-preids-feeds-verify-111 "$O"'once("printf \x27pre_ids=%s\\n\x27 \"$pre\"", "printf \x27pre_ids=%s\\n\x27 none")'
mut "create: the same, through cancel" create X X-preids-feeds-cancel-111 "$O"'once("printf \x27pre_ids=%s\\n\x27 \"$pre\"", "printf \x27pre_ids=%s\\n\x27 none")'
RID='once("        id: preids\n", "        id: pre_apply\n")'
mut "create: id: preids renamed (the step list)" create S S10-create-step-list "$O$RID"
mut "create: id: preids renamed (consumed but never written)" create S S10-create-outputs "$O$RID"
mut "create: id: preids renamed (the body is not found)" create X X-preids-none "$O$RID"
mut "create: the preids output renamed" create S S10-create-outputs "$O"'once("printf \x27pre_ids=%s\\n\x27 \"$pre\"", "printf \x27preids=%s\\n\x27 \"$pre\"")'
mut "create: preids runs always()" create S S10-create-preids-if "$O"'once("        if: inputs.plan_only != true\n        id: preids\n", "        if: always()\n        id: preids\n")'
mut "create: preids moved after the apply" create S S10-create-step-list "$O"'ks = ["      # The pre-apply id set (#12879)", "      - name: Stamp boot-trail run anchor (bastion create)", "      - name: Verify the bastion boot"]
n = 1 if [s.count(k) for k in ks] == [1, 1, 1] else 0
a, b, c = [s.index(k) for k in ks]
s = s[:a] + s[b:c] + s[a:b] + s[c:]'
mut "create: preids continue-on-error" create S S10-create-no-continue-on-error "$O"'once("        id: preids\n", "        id: preids\n        continue-on-error: true\n")'
mut "create: an unreadable API ignored" create X X-preids-read-failure "$O"'once("_bbv_servers_doc \"$doc\")\" || rc=$?", "_bbv_servers_doc \"$doc\")\" || true")'
mut "create: the numeric-id refusal dropped" create X X-preids-not-integer "$O"'once("if ! (LC_ALL=C; [[ \"$pre\" =~", "if false && ! (LC_ALL=C; [[ \"$pre\" =~")'
mut "create: verify loses its PRE_IDS binding" create S S10-create-preids-env "$O"'once("          PRE_IDS: ${{ steps.preids.outputs.pre_ids }}\n          SENTRY_ACTIONS_RO_TOKEN", "          PRE_IDS: none\n          SENTRY_ACTIONS_RO_TOKEN")'
mut "create: the same, executed" create X X-preids-feeds-verify-111 "$O"'once("          PRE_IDS: ${{ steps.preids.outputs.pre_ids }}\n          SENTRY_ACTIONS_RO_TOKEN", "          PRE_IDS: none\n          SENTRY_ACTIONS_RO_TOKEN")'
mut "create: cancel loses its PRE_IDS binding" create X X-preids-feeds-cancel-111 "$O"'once("          PRE_IDS: ${{ steps.preids.outputs.pre_ids }}\n        run: |", "          PRE_IDS: none\n        run: |")'
mut "create: the success/* red exit dropped" create X X-red-success-unverified "$O"'once("to pass the guard'"'"'\"; exit 1 ;;", "to pass the guard'"'"'\" ;;")'
mut "create: the unrecognised-pair red exit dropped" create X X-red-unrecognised-pair "$O"'once("do not treat this run as verified\"; exit 1 ;;", "do not treat this run as verified\" ;;")'
mut "create: the empty-outcome red exit dropped" create X X-red-empty-outcome "$O"'once("Treat any soleur-bastion as UNVERIFIED.\"\n            exit 1", "Treat any soleur-bastion as UNVERIFIED.\"\n            true")'
mut "the summary's working-directory is back" replace LM LM-steps-run "$O"'once("        if: always()\n        env:\n          DOPPLER_TOKEN", "        if: always()\n        working-directory: ${{ env.INFRA_DIR }}\n        env:\n          DOPPLER_TOKEN")'
mut "the summary reads state outside the root module" replace D D-failed-run-reads-fresh-for-next-dispatch "$O"'once("sl=\"$(cd \"${GITHUB_WORKSPACE}/${INFRA_DIR}\" 2>/dev/null && doppler", "sl=\"$(doppler")'
mut "the Require main refusal neutered, in the pre-checkout scenario" replace LM LM-steps-run "$O"'once("[[ \"$GITHUB_REF\" == refs/heads/main ]] || {", "true || {")'
# The dispatch tie and the rehearsal job (#12942): the apply job cannot start without it, the jobs are the ones
# pinned here, and the confirm contract (Guards 2 and 3).
NEEDS='once("    runs-on: ubuntu-24.04\n    needs: [bastion-boot-rehearsal]\n", "    runs-on: ubuntu-24.04\n")'
mut "the replace apply job loses its needs:" replace S S9-needs-rehearsal "$O$NEEDS"
mut "the create apply job loses its needs:" create S S10-create-needs-rehearsal "$O$NEEDS"
mut "create: if: always() on the apply job" create S S10-create-job-keys-closed "$O"'ins("    runs-on: ubuntu-24.04\n    needs:", "    if: always()")'
mut "create: a third job" create S S10-create-jobs-closed-top-level "$O"'s = s.rstrip("\n") + "\n  third:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n"; n = s.count("\n  third:\n")'
DECOY='a = s.index("  bastion-boot-rehearsal:\n"); blk = s[a:]; nm = re.search(r"(?m)^name: .*\n", s)
n = s.count("  bastion-boot-rehearsal:\n")
s = s[:nm.start()] + "name: |\n" + "".join("  " + l if l.strip() else l for l in blk.splitlines(True)) + "\n" + s[nm.end():a] + "  \"bastion-boot-rehearsal\":\n    runs-on: ubuntu-24.04\n    steps:\n      - run: true\n"'
mut "replace: the canonical text in a block-scalar name:, the real job runs true" replace S S9-rehearsal-is-canonical "$O$DECOY"
mut "create: the same decoy" create S S10-create-rehearsal-is-canonical "$O$DECOY"
mut "create: a checkout of another ref" create S S10-create-step-shape "$O"'once("actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1\n\n", "actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1\n        with:\n          ref: synthetic\n\n")'
CVAL="      - name: Validate dispatch inputs (confirm token)\\n"
mut "create: the validate step runs on plan_only alone" create S S10-create-step-shape "$O"'once("'"$CVAL"'", "'"$CVAL"'        if: inputs.plan_only == true\n")'
mut "create: the validate step under shell: true" create S S10-create-step-shape "$O"'once("'"$CVAL"'", "'"$CVAL"'        shell: true {0}\n")'
mut "create: -refresh=false through the plan step env:" create S S10-create-step-shape "$O"'once("          COMMIT_SHA: ${{ github.sha }}\n        run: |\n          set +e\n", "          COMMIT_SHA: ${{ github.sha }}\n          TF_CLI_ARGS_plan: -refresh=false\n        run: |\n          set +e\n")'
mut "create: -refresh=false on the plan line" create S S10-create-lines-closed "$O"'once("terraform plan -no-color -input=false -out=tfplan", "terraform plan -no-color -input=false -refresh=false -out=tfplan")'
mut "create: the apply step loses its if:" create S S10-create-step-shape "$O"'once("        if: inputs.plan_only != true\n        id: apply\n", "        id: apply\n")'
mut "create: plan_only typed string" create S S10-create-on-closed "$O"'once("        type: boolean\n", "        type: string\n")'
mut "replace: plan_only typed string" replace S S9-on-closed "$O"'once("        type: boolean\n", "        type: string\n")'
mut "create: a workflow_dispatch trigger of its own" create S S10-create-on-closed "$O"'once("on:\n  workflow_call:\n", "on:\n  workflow_dispatch:\n  workflow_call:\n")'
mut "replace: a third job calls the create callee" replace S S9-callers-closed "$O"'s = s.rstrip("\n") + "\n  third:\n    uses: ./.github/workflows/bastion-host-create.yml\n"; n = s.count("\n  third:\n")'
mut "create: the reason interpolated into the plan body" create S S10-create-run-no-expression "$O"'once("          rc=${PIPESTATUS[0]}\n", "          echo \"${{ inputs.reason }}\"\n          rc=${PIPESTATUS[0]}\n")'
mut "create: a second plan on a line that echoes" create S S10-create-lines-closed "$O"'ins("          terraform show -no-color tfplan > tfplan.txt", "          terraform plan -refresh=false -out=tfplan || echo x")'
mut "create: a second plan with a flag before the subcommand" create S S10-create-lines-closed "$O"'ins("          terraform show -no-color tfplan > tfplan.txt", "          terraform -chdir=. plan -out=tfplan")'
mut "create: an untargeted write before the confirm check" create S S10-create-lines-closed "$O"'ins("          echo \"credential source: tier_b (read/write Hetzner token)\"", "          terraform " + "apply -auto-approve")'
mut "create: TF_CLI_ARGS_plan exported in the plan body" create S S10-create-lines-closed "$O"'ins("          doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\\n            terraform plan", "          export TF_CLI_ARGS_plan=-refresh=false")'
mut "create: a fourth name in GITHUB_ENV" create S S10-create-lines-closed "$O"'ins("          printf \x27CI_SSH_PUB=%s\\n\x27 ", "          printf \x27TF_CLI_ARGS_plan=%s\\n\x27 x >> \"$GITHUB_ENV\"")'
mut "create: the validate step lets one actor through" create S S10-create-validate-body-closed "$O"'ins("          if [[ \"$PLAN_ONLY\" == true ]]; then\n            if [[ \"$CONFIRM_RAW\"", "          [[ \"${GITHUB_ACTOR:-}\" == x ]] \x26\x26 exit 0")'
mut "create: the apply job loses its environment" create S S10-create-job-keys-closed "$O"'once("    environment: web-platform-infra-apply\n", "")'
mut "create: a workflow-level concurrency group" create S S10-create-jobs-closed-top-level "$O"'ins("jobs:\n  bastion_host_create:", "concurrency: x\n")'
mut "replace: the pin is not checked on plan_only" replace V V-pin-refused-on-plan-only "$O"'once("          if ! (LC_ALL=C; [[ \"$EXPECTED_ID_RAW\"", "          if [[ \"$PLAN_ONLY\" != true ]] \x26\x26 ! (LC_ALL=C; [[ \"$EXPECTED_ID_RAW\"")'
mut "replace: the value printed after a failed rehearsal" replace V V-summary-no-value-rehearsal-skipped "$O"'once("            if [[ \"${PLAN_OUTCOME}\" == success ]]; then\n", "            if [[ \"${PLAN_OUTCOME}\" != failure ]]; then\n")'
mut "replace: the Commit line says what confirm must hold" replace V V-summary-no-value-on-a-real-run "$O"'once("echo \"**Commit:** \\`${COMMIT_SHA}\\`\"", "echo \"**Commit:** \\`${COMMIT_SHA}\\` (a real run must name it in confirm)\"")'
mut "replace: a passed rehearsal prints the rehearsal again" replace D D-passed-rehearsal-names-the-real-run "$O"'once("          elif [[ \"${PLAN_ONLY}/${PLAN_OUTCOME}/${RUN_STATUS}\" == true/success/success ]]; then", "          elif false; then")'
mut "replace: a failed rehearsal is sent to the real run" replace D D-rehearsal-plan-failure-job-failure-reads-fresh "$O"'once("          elif [[ \"${PLAN_ONLY}/${PLAN_OUTCOME}/${RUN_STATUS}\" == true/success/success ]]; then", "          elif [[ \"${PLAN_ONLY}\" == true ]]; then")'
mut "replace: a job that failed after its plan is sent to the real run" replace D D-rehearsal-plan-success-job-failure-reads-fresh "$O"'once("          elif [[ \"${PLAN_ONLY}/${PLAN_OUTCOME}/${RUN_STATUS}\" == true/success/success ]]; then", "          elif [[ \"${PLAN_ONLY}/${PLAN_OUTCOME}\" == true/success ]]; then")'
mut "create: the validate step switched off where CI is set" create S S10-create-validate-body-closed "$O"'ins("          if [[ \"$PLAN_ONLY\" == true ]]; then\n            if [[ \"$CONFIRM_RAW\"", "          [[ -v CI ]] \x26\x26 exit 0")'
mut "replace: the validate step switched off where CI is set" replace S S9-validate-body-closed "$O"'ins("          if [[ \"$PLAN_ONLY\" == true ]]; then\n            if [[ \"$CONFIRM_RAW\"", "          [[ -v CI ]] \x26\x26 exit 0")'
mut "create: the apply loses its plan file" create S S10-create-lines-closed "$O"'once("-input=false tfplan 2>&1 | tf_redact_random_ids; then", "-input=false -auto-approve 2>&1 | tee tfplan.log; then")'
mut "create: the plan error text traded for a second plan" create S S10-create-lines-closed "$O"'once("echo \"::error::terraform plan (bastion-host-create) failed (exit ${rc}). Nothing was created.\"", "echo \"::error::failed\"; terraform plan -out=tfplan")'
mut "create: a split terraform word" create S S10-create-lines-closed "$O"'ins("          terraform show -no-color tfplan > tfplan.txt", "          terra\"\"form version")'
mut "create: a second GITHUB_ENV write on one line" create S S10-create-lines-closed "$O"'once("          printf \x27CI_SSH_PUB=%s\\n\x27 ", "          printf \x27BASH_ENV=%s\\n\x27 x >> \"$GITHUB_ENV\"; printf \x27CI_SSH_PUB=%s\\n\x27 ")'
mut "create: a TF_WORKSPACE in the plan body" create S S10-create-lines-closed "$O"'ins("          terraform show -no-color tfplan > tfplan.txt", "          export TF_WORKSPACE=x")'
# #12867 J-a: DR-1 and C2 in the plan and TOCTOU steps, and R6.
mut "replace: the plan step's DR-1 call switched off" replace P P-dr1-then-c2-after-the-gate "$O"'once("          if ! bastion_replace_jump_refusal \"$EXPECTED_ID\"; then\n            echo \"::error::bastion-host-replace DR-1", "          if false; then\n            echo \"::error::bastion-host-replace DR-1")'
mut "replace: the plan step's F8 call switched off (#12867 C-a)" replace P P-f8-after-dr1-before-c2 "$O"'once("          if ! bastion_connector_guard_live bastion \"$EXPECTED_ID\"; then", "          if false; then")'
mut "replace: the plan step's F8 refusal ignored (#12867 C-a)" replace P P-f8-refusal-stops "$O"'once("the ABORT line above names which. NOTHING HAS BEEN DESTROYED.\"\n            exit 1", "the ABORT line above names which. NOTHING HAS BEEN DESTROYED.\"\n            true")'
mut "replace: C2 grades another saved plan than the one applied" replace P P-dr1-then-c2-after-the-gate "$O"'once("ci_key_rotation_gate \"$PLAN_DIR/tfplan\"", "ci_key_rotation_gate \"$PLAN_DIR/other\"")'
mut "replace: the C2 bound dropped from the apply step (fix round 4)" replace A A-bound-before-apply "$O"'once("          ci_key_rotation_bound \"$PLAN_DIR/tfplan\" || exit 1\n", "")'
mut "replace: the F8 plan guard dropped from the apply step (#13894 ruling E)" replace A A-f8plan-before-bound "$O"'once("          bastion_connector_guard_plan \"$PLAN_DIR/tfplan\" || exit 1\n", "")'
mut "replace: the F8 plan guard's refusal ignored (#13894 ruling E)" replace A A-f8plan-refusal-stops "$O"'once("          bastion_connector_guard_plan \"$PLAN_DIR/tfplan\" || exit 1\n", "          bastion_connector_guard_plan \"$PLAN_DIR/tfplan\" || true\n")'
mut "replace: the C2 bound's refusal ignored (fix round 4)" replace A A-bound-refusal-stops "$O"'once("          ci_key_rotation_bound \"$PLAN_DIR/tfplan\" || exit 1\n", "          ci_key_rotation_bound \"$PLAN_DIR/tfplan\" || true\n")'
mut "replace: the TOCTOU DR-1 re-check switched off" replace Q Q-dr1-rechecked "$O"'once("          if ! bastion_replace_jump_refusal \"$EXPECTED_ID\"; then\n            echo \"::error::bastion-host-replace: the TOCTOU DR-1", "          if false; then\n            echo \"::error::bastion-host-replace: the TOCTOU DR-1")'
mut "replace: a workflow-level concurrency of its own (R6)" replace S S9-R6-replace-serialized "$O"'once("permissions:\n  contents: read\n\nenv:", "concurrency: x\npermissions:\n  contents: read\n\nenv:")'
mut "create: the Commit line carries the real-run value" create S S10-create-lines-closed "$O"'once("echo \"**Commit:** \\`${COMMIT_SHA}\\`\"", "echo \"**Commit:** \\`BIRTH-bastion@${COMMIT_SHA}\\`\"")'
mut "replace: a flow-style job calls the create callee" replace S S9-callers-closed "$O"'s = s.rstrip("\n") + "\n  third: {uses: ./.github/workflows/bastion-host-create.yml}\n"; n = s.count("\n  third: ")'
for w in replace:D create:X; do
  mut "${w%%:*}: a reason of several lines" "${w%%:*}" "${w#*:}" "${w#*:}-reason-is-one-line" "$O"'once("$(printf \x27%s\x27 \"${REASON:-n/a}\" | tr -d \x27<>`\x27 | tr \x27\\r\\n\x27 \x27  \x27)", "$(printf \x27%s\x27 \"${REASON:-n/a}\" | tr -d \x27<>`\x27 | tr \x27\\n\x27 \x27 \x27)")'
done
mut "create: INFRA_DIR bound to a secret in the workflow env" create S S10-create-jobs-closed-top-level "$O"'once("  INFRA_DIR: apps/web-platform/infra\n", "  INFRA_DIR: ${{ secrets.DOPPLER_TOKEN }}\n")'
for w in replace:V:REPLACE create:X:BIRTH; do
  f="${w%%:*}" g="${w#*:}"; t="${g#*:}" g="${g%%:*}"
  ELIF="elif [[ \\\"\$CONFIRM_RAW\\\" != \\\"$t-bastion@\${COMMIT_SHA}\\\" ]]; then"
  mut "$f: the tie compares the @ prefix only" "$f" "$g" "$g-tie-real-other-last-character" "$O"'once("'"$ELIF"'", "elif [[ \"$CONFIRM_RAW\" != \"'"$t"'-bastion@\"* ]]; then")'
  mut "$f: the tie takes the bare token" "$f" "$g" "$g-tie-real-bare-token" "$O"'once("'"$ELIF"'", "elif [[ \"$CONFIRM_RAW\" != \"'"$t"'-bastion\" ]]; then")'
  mut "$f: the re-run refusal neutered" "$f" "$g" "$g-tie-real-rerun-2" "$O"'once("elif [[ \"$RUN_ATTEMPT\" != 1 ]]; then", "elif false; then")'
  mut "$f: the confirm text echoed into the tie refusal" "$f" "$g" "$g-tie-real-never-echoed" "$O"'once("copy the value from its summary (the value given is not echoed)", "copy the value from its summary (got ${CONFIRM_RAW})")'
  mut "$f: the plan_only arm taken on any run" "$f" "$g" "$g-tie-real-bare-token" "$O"'once("if [[ \"$PLAN_ONLY\" == true ]]; then\n            if [[ \"$CONFIRM_RAW\"", "if true; then\n            if [[ \"$CONFIRM_RAW\"")'
  mut "$f: the tie takes trailing text" "$f" "$g" "$g-tie-real-trailing-text" "$O"'once("'"$ELIF"'", "elif [[ \"$CONFIRM_RAW\" != \"'"$t"'-bastion@${COMMIT_SHA}\"* ]]; then")'
  mut "$f: the tie takes any route's token" "$f" "$g" "$g-tie-real-other-route-token" "$O"'once("'"$ELIF"'", "elif [[ \"$CONFIRM_RAW\" != *\"-bastion@${COMMIT_SHA}\" ]]; then")'
  mut "$f: the tie ignores case" "$f" "$g" "$g-tie-real-recased-token" "$O"'once("'"$ELIF"'", "elif [[ \"${CONFIRM_RAW@U}\" != \"'"$t"'-BASTION@${COMMIT_SHA@U}\" ]]; then")'
  mut "$f: only the second attempt is refused" "$f" "$g" "$g-tie-real-rerun-3" "$O"'once("elif [[ \"$RUN_ATTEMPT\" != 1 ]]; then", "elif [[ \"$RUN_ATTEMPT\" == 2 ]]; then")'
  mut "$f: the summary names plan_only=true for the real run" "$f" "$g" "$g-summary-prints-the-real-run-value" "$O"'once("\\`plan_only=false\\`, while", "\\`plan_only=true\\`, while")'
  mut "$f: the summary prints no commit after the token" "$f" "$g" "$g-summary-prints-the-real-run-value" "$O"'once("'"$t"'-bastion@${COMMIT_SHA}\\`", "'"$t"'-bastion\\`")'
done
mut "replace: cancel_poweroff drops the alert on refused_connector_guard (#13915)" replace C C-cancel-f8-refusal-leaves-host-up-and-pages "$O"'once("if [[ \"${_BBV_POWEROFF:-}\" == refused_connector_guard ]]; then", "if false; then")'
mut "create: cancel_poweroff drops the alert on refused_connector_guard (#13915)" create X X-cancel-f8-refusal-leaves-host-up-and-pages "$O"'once("if [[ \"${_BBV_POWEROFF:-}\" == refused_connector_guard ]]; then", "if false; then")'
mut "replace: summary success/* drops the refused_connector_guard guard (#13915)" replace D D-red-success-cancelled-f8-refusal "$O"'once("if [[ \"${CANCEL_POWEROFF}\" == refused_connector_guard ]]; then", "if false; then")'
mut "the connector check never runs" replace S S3-if-connector "$O"'once("steps.verify.outcome == '"'"'success'"'"' }}\n        timeout-minutes: 5\n", "steps.verify.outcome == '"'"'never'"'"' }}\n        timeout-minutes: 5\n")'
mut "the connector check placed before the pin record" replace S S2-order "$O"'a = s.index("      # READY says nothing about the tunnel connector"); b = s.index("      - name: Dispatch summary"); c = s.index("      - name: Record the bastion pin"); n = 1; s = s[:c] + s[a:b] + s[c:a] + s[b:]'
mut "the connector step given the whole job" replace S S9-step-timeouts-closed "$O"'once("        timeout-minutes: 5\n", "        timeout-minutes: 60\n")'
mut "the connector check status dropped" replace B B-connector-returns-its-rc "$O"'once("\"${SERVER_ID:-}\" \"${PRE_IDS:-}\"\n", "\"${SERVER_ID:-}\" \"${PRE_IDS:-}\" || true\n")'
mut "an unproven connector leaves the summary green" replace D D-connector-cancelled-none-red "$O"'once("if [[ -n \"${cn_bad}\" ]]; then echo", "if false; then echo")'
mut "the cancel summary drops the checks before a power-off" replace D D-summary-cancel-poweroff-names-the-checks "$O"'once("**power-off FAILED after a cancel \u2014 the replacement may be running.** Power it off only after the checks in", "**power-off FAILED after a cancel \u2014 the replacement may be running.** Power it off now; see")'
mut "a skipped connector check taken as none expected" replace D D-connector-skipped-none-red "$O"'once("success/not_a_holder) cn=", "success/not_a_holder|skipped/) cn=")'
mut "create: summary success/* drops the refused_connector_guard guard (#13915)" create X X-red-success-cancelled-f8-refusal "$O"'once("if [[ \"${CANCEL_POWEROFF}\" == refused_connector_guard ]]; then", "if false; then")'
equiv "A6 the TOCTOU servers-read refusal exit 1 -> true" "_bbv_servers_doc removes the document on a failed read (rm -f), so the jq --slurpfile that follows fails under set -e: the step still exits non-zero after the TOCTOU re-read FAILED line" \
  Q Q-servers-read-failure "$O"'once("TOCTOU re-read FAILED ${why#*FAILED }. Nothing applied.\"\n            exit 1", "TOCTOU re-read FAILED ${why#*FAILED }. Nothing applied.\"\n            true")'
MIN_MUT=293  # the literal number of mut + equiv rows above (#12868 PR 1: 286 -> 293, the connector check and the cancel power-off text; #13915: 282 -> 286, cancel_poweroff F8 alert + summary success/* guard mutants on replace/create; #13894 ruling E: 280 -> 282, the two F8 plan-guard mutants; #12867 C-a: 278 -> 280, the two F8 mutants; fix round 4: 276 -> 278, the two C2-bound mutants; #12867 J-a: 272 -> 277; review D1: 277 -> 276, the TOCTOU R10 mutant)
[[ "$MUT_N" -eq "$MIN_MUT" ]] || die "CONTROL ${MUT_N} mutation rows ran, want exactly ${MIN_MUT}"

# ── Suite-helper mutants (ADR-193): a mutated COPY of this suite must still go red ──────────────
MIN_META=4  # the literal number of smut rows; never set inside the branch below, so skipping the branch fails the run
if [[ -z "${BHRW_META:-}" ]]; then
  echo "suite-helper mutants"
  smut "H10 fail() counts passes, with the apply if: always() (W1)" "CONTROL positive control" \
    "$O"'once("fail() { cases=$((cases + 1)); fa" + "ils=$((fails + 1));", "fail() { cases=$((cases + 1)); passes=$((passes + 1));")' "$O$W1"
  smut "the apply if: always() (W1) against the real helpers" "first RED: RED S3-if-apply" \
    "$O"'once("# Run: bash tests/scripts/test-bastion-host-replace-work" + "flow.sh", "# Run:  bash tests/scripts/test-bastion-host-replace-workflow.sh")' "$O$W1"
  smut "H11 run_step stops calling the write audit" "CONTROL audit: a body that writes nothing is OK" \
    "$O"'once("  audit_step \"$k" + "ey\"\n}", "  :\n}")'
  smut "H12 the write audit records no violation" "CONTROL audit: the same power-off in another step is RED" \
    "$O"'once("aud_bad() { AUD_BAD+" + "=\"$1: ${2:0:120}; \"; }", "aud_bad() { :; }")'
fi
[[ "$META_N" -eq "$MIN_META" ]] || die "CONTROL ${META_N} suite-helper mutants ran, want exactly ${MIN_META}"

# ── Verdict (exact floors, printf + exit) ─────────────────────────────────────────────────────
echo
MIN_CASES=$((MIN_CHECKS + MIN_MUT + MIN_META))  # every literal above: the control checks, the mutation rows, the suite mutants
[[ "$cases" -eq "$MIN_CASES" ]] || die "CONTROL ${cases} assertions ran, want exactly ${MIN_CASES}"
[[ $((passes + fails)) -eq "$cases" ]] || die "CONTROL accounting: passes+fails=$((passes + fails)) != cases=${cases}"
printf '%s: %d passed, %d failed (%d assertions)\n' "$NAME" "$passes" "$fails" "$cases"
[[ "$fails" -eq 0 ]]
