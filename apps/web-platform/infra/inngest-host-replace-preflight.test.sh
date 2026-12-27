#!/usr/bin/env bash
#
# Host-replace inherited-done preflight (#8252) fails closed, and the CI flip credential cannot write
# (Ref #9927 item 8; plan: knowledge-base/project/plans/archive/20261105-140457-2026-11-05-chore-retire-inngest-arm-write-cutover-ops-plan.md).
#
# Guard 1 - the single `Preflight` step of job `inngest_host_replace` in apply-web-platform-infra.yml.
#   Its `run:` body is extracted BY NAME and EXECUTED under a stubbed `doppler` (and a toggled `jq`), so a
#   grep cannot stand in for a decision. An empty token, an erroring or empty or non-object names list, a
#   missing doppler/jq, and a failing `get` of a present key all exit 1; xtrace exits 78. A successful read
#   of any flag value stays exit 0 with its warning, by design.
#   Delivery (#12158 PR 2): the token comes from Tier B only. The job's one infra-credentials step opts in with
#   `inngest-flip-read-token: true` and runs before the preflight; no workflow-, job- or step-level `env:` that reaches
#   the job binds the token's name (an empty binding would shadow the loader's value), no other part of the job names
#   it, the job uploads no artifact, and nothing under .github reads or sets a GitHub secret of that name.
# Guard 3 - inngest-flip-read-token.tf: `access = "read"`, by-reference project/config, outside the token-drift map
#   and the config inventory, and never published: the only reference to the token resource is the sensitive output's
#   `.key` (no `self.`, provisioner or connection either), and in no other .tf or .tf.json file of the repository does
#   the secret's name or the output's name appear (another root can read an output through terraform_remote_state).
#   The sibling rule: no `github_actions_*` resource may directly name a token or generated key value declared in the web
#   root's .tf files with `project = doppler_project.inngest.*`. No .tf or .tf.json file may name the
#   retired arm token by any of its names: `inngest_arm_write`, `doppler_token_inngest_arm` (any case), "inngest-cutover-arm" (#12158).
#   Whole-line comments are dropped first; .tf.json is read as it is.
#
# SCOPE (read before trusting a green): the wiring and scan checks name the SPELLINGS this repo can produce today
# (a -replace of hcloud_server.inngest in a workflow/action file, a literal or bracket secrets reference, the
# dynamic toJSON/join/format forms). They are not a proof that no other consumer can exist: a reusable workflow
# that hides the replace in a script, or a composite action fed the secret through an input, is outside them.
# Guard 1's step-order check is a tripwire for an ordinary edit that puts a terraform step ahead of the preflight
# (any flag spelling of -replace, terraform's global flags and `\` continuations, TF_CLI_ARGS* step env, a custom
# shell:, an untrusted or unreadable uses: step, a local composite judged by its own steps). Out of scope: a command
# split by shell quoting (`"terraform" apply`, `-re""place`), terraform reached through a script the run calls, and a
# reusable workflow. Each needs an author who could as easily delete the preflight itself; review covers that.
# THREAT MODEL: an accidental regression by an ordinary edit, not an author who hides one.
# Accepted residual of the delivery pins (#12158 PR 2): a script that a step calls, a step that dumps its whole
# environment, or a name built at run time can still overwrite, read or publish the token (an empty value fails closed).
# Terraform that passes a whole remote-state `outputs` object on, builds a name at run time, or splits a reference with
# a `/* */` comment is not seen. Nor is an upload inside a local composite, or a plain file that a step writes.
# Not seen for the sibling rule: a value passed through `locals`, a module or another root's output; a literal
# "soleur-inngest" project; a token declared in .tf.json; a secret type other than github_actions_*; a `}` in column 0
# inside a heredoc; a `data "doppler_secrets"` read of the carrier; a
# project written as a quoted template; the block after a one-line resource
# that holds a quoted `#`, `//` or `/*` inside `${...}` or is followed by a `/*` comment; a block that is not at column 0; a
# project given through `doppler_environment`; a `doppler_service_account_token`; a value that arrives in a `var.`. The list
# names the known shapes and is not complete. For the arm names: a \u escape, a prefixed, suffixed or new
# name, a name that comes from a .tfvars file, and files under .git, .terraform, node_modules or a symlinked folder. Top-level .claude, .soleur and .worktrees folders are not scanned at all.
# Not seen by the "sets a GitHub secret" check: folded YAML, the environment-secrets REST path, a pipe before the name.
#
# Harness conventions: code-edit rows run as MUTANTS (copy, sed the copy, assert the edit LANDED on the
# expected diff-line count, require the NAMED violation); the unmutated control runs first and must be clean;
# floors are reported with printf + exit, never through pass()/fail().
#
# Run: bash apps/web-platform/infra/inngest-host-replace-preflight.test.sh
# Presence under apps/web-platform/infra/ IS registration - derived and run by run-registered-suites.sh (#8736).

# The sed mutation expressions are deliberately single-quoted literals.
# shellcheck disable=SC2016
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
WF_REAL="${PF_WORKFLOW:-$ROOT/.github/workflows/apply-web-platform-infra.yml}"
TF_REAL="${PF_TF:-$DIR/inngest-flip-read-token.tf}"
DRIFT_REAL="$DIR/token-drift-read-tokens.tf"
INVENTORY_REAL="$DIR/doppler-config-inventory.txt"
STEP_NAME='Preflight - inherited-done check, fails closed on a blind instrument (#8252, #9927)'
JOB='inngest_host_replace'
SECRET_NAME='DOPPLER_TOKEN_INNGEST_FLIP_READ'
OLD_SECRET='DOPPLER_TOKEN_INNGEST_ARM'

passes=0; fails=0; MUTANTS_RUN=0; ROWS_RUN=0
FAILURES=()
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAILURES+=("$1"); fails=$((fails + 1)); printf '  FAIL %s\n       %s\n' "$1" "${2:-}"; }

# Instrument self-test (ADR-193): drive both helpers once in a subshell; both counters must move.
_st="$( (pass x >/dev/null; fail y >/dev/null; printf '%s %s %s' "$passes" "$fails" "${#FAILURES[@]}") )"
if [ "$_st" != "1 1 1" ]; then
  printf 'FAIL INSTRUMENT: pass()/fail() self-test read "%s", expected "1 1 1"\n' "$_st" >&2; exit 1
fi

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (fixture-dir-operand-assert pins every
# tracked copy byte-identical), executed as a statement before writes under a caller-supplied root.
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

for f in "$WF_REAL" "$DRIFT_REAL" "$INVENTORY_REAL"; do
  [ -f "$f" ] || { printf 'FAIL SETUP: %s not found\n' "$f" >&2; exit 1; }
done
python3 -c 'import yaml' 2>/dev/null || { printf 'FAIL SETUP: python3 yaml module unavailable\n' >&2; exit 1; }
REAL_JQ="$(command -v jq)" || { printf 'FAIL SETUP: jq not found\n' >&2; exit 1; }
REAL_TIMEOUT="$(command -v timeout)" || { printf 'FAIL SETUP: timeout not found\n' >&2; exit 1; }
REAL_TR="$(command -v tr)" || { printf 'FAIL SETUP: tr not found\n' >&2; exit 1; }
REAL_BASH="$(command -v bash)" || { printf 'FAIL SETUP: bash not found\n' >&2; exit 1; }

SANDBOX="$(mktemp -d)"; assert_fixture_dir "$SANDBOX"
trap 'rm -rf "$SANDBOX"' EXIT

# --- the doppler stub: scripted by STUB_NAMES / STUB_GET / STUB_VALUE; refuses (exit 64) any argv it was
# not told to expect, so querying the wrong project/config or the wrong verb cannot read a fixture. ---
STUBDIR="$SANDBOX/stub"; mkdir -p "$STUBDIR"
# The shebang is the ABSOLUTE bash: the step's PATH holds only the stub, tr and jq, so `env bash` would not resolve.
{ printf '#!%s\n' "$REAL_BASH"; cat <<'STUB'
printf '%s|%s\n' "$*" "${DOPPLER_TOKEN-<unset>}" >> "${STUB_LOG:?}"
case "${1-} ${2-}" in
  "secrets --only-names")
    [ "$*" = "secrets --only-names --json -p soleur-inngest -c prd" ] || { printf 'REFUSED|%s\n' "$*" >> "$STUB_LOG"; exit 64; }
    case "${STUB_NAMES:?}" in
      ok_key)   printf '{"INNGEST_CUTOVER_FLIP":{},"INNGEST_SIGNING_KEY":{}}\n' ;;
      ok_nokey) printf '{"INNGEST_SIGNING_KEY":{},"INNGEST_EVENT_KEY":{}}\n' ;;
      empty)    : ;;
      emptyobj) printf '{}\n' ;;
      invalid)  printf 'this is not json\n' ;;
      array)    printf '["INNGEST_CUTOVER_FLIP"]\n' ;;
      rc1)      exit 1 ;;
      rc124)    exit 124 ;;
      *)        exit 64 ;;
    esac ;;
  "secrets get")
    [ "$*" = "secrets get INNGEST_CUTOVER_FLIP -p soleur-inngest -c prd --plain" ] || { printf 'REFUSED|%s\n' "$*" >> "$STUB_LOG"; exit 64; }
    case "${STUB_GET:?}" in
      val)    printf '%b' "${STUB_VALUE-}" ;;
      absent) printf 'Doppler Error: Could not find requested secret: INNGEST_CUTOVER_FLIP\n' >&2; exit 1 ;;
      fail)  printf 'Doppler Error: boom\n' >&2; exit 1 ;;
      *)     exit 64 ;;
    esac ;;
  *) exit 64 ;;
esac
STUB
} > "$STUBDIR/doppler"
chmod +x "$STUBDIR/doppler"

# make_path <name> <with_doppler 0|1> <with_jq 0|1>: a symlink farm holding ONLY what the step may use.
make_path() {
  local d="$SANDBOX/path.$1"; assert_fixture_dir "$d"; mkdir -p "$d"
  ln -sf "$REAL_TR" "$d/tr"; ln -sf "$REAL_TIMEOUT" "$d/timeout"
  if [ "$2" = 1 ]; then ln -sf "$STUBDIR/doppler" "$d/doppler"; fi
  if [ "$3" = 1 ]; then ln -sf "$REAL_JQ" "$d/jq"; fi
  printf '%s' "$d"
}
PATH_FULL="$(make_path full 1 1)"; PATH_NODOP="$(make_path nodop 0 1)"; PATH_NOJQ="$(make_path nojq 1 0)"

# extract_step <workflow> <outdir>: writes <outdir>/body.sh and <outdir>/meta (key=value lines).
extract_step() {
  local wf="$1" out="$2"; assert_fixture_dir "$out"; mkdir -p "$out"
  python3 - "$wf" "$out" "$STEP_NAME" "$JOB" "${PF_ACTION_ROOT:-$ROOT}" <<'PY'
import json, os, sys, yaml
wf, out, name, job, root = sys.argv[1:6]
# The C loaders read this large workflow about ten times faster; the pure-Python ones give the same result.
SAFE = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
d = yaml.load(open(wf), Loader=SAFE)
steps = ((d.get("jobs") or {}).get(job) or {}).get("steps") or []  # a workflow without the job reads "found 0"
exact = [s for s in steps if s.get("name") == name]
pre = [s for s in steps if isinstance(s.get("name"), str) and s["name"].startswith("Preflight")]
body = exact[0].get("run", "") if len(exact) == 1 else ""
open(out + "/body.sh", "w").write(body)
import re
names = [s.get("name", "") for s in steps]
idx = next((i for i, s in enumerate(steps) if s.get("name") == name), -1)
def runs_of(st):
    return st.get("run") if isinstance(st.get("run"), str) else ""
# A step is plan-like when its run text invokes terraform plan/apply (global flags such as -chdir allowed, `\`
# continuations included) or passes a -replace/--replace FLAG (bounded both sides, so the word inside
# `inngest-host-replace` does not count), when its own env sets TF_CLI_ARGS*, or when it is a `uses:` step this
# guard cannot read: only the pinned checkout/setup-terraform are trusted, and a local composite is judged by its
# own steps (a missing action.yml counts as plan-like, fail-closed).
RUN_RE = re.compile(r"terraform(?:(?:\s|\\\n)+-\S+)*(?:\s|\\\n)+(plan|apply)\b|(?<![\w-])--?replace(?![\w-])")
TRUSTED_USES = ("actions/checkout@", "hashicorp/setup-terraform@")
ROOT_REAL = os.path.realpath(root)
def plan_like(st, depth=0):
    env = st.get("env")
    if env is not None and not isinstance(env, dict):
        return True  # an expression env (`${{ fromJSON(...) }}`) cannot be read for TF_CLI_ARGS*
    text = runs_of(st) + "\n" + (st.get("shell") if isinstance(st.get("shell"), str) else "")
    if RUN_RE.search(text) or any(str(k).upper().startswith("TF_CLI_ARGS") for k in (env or {})):
        return True
    if depth > 0 and "${{ inputs." in runs_of(st):
        return True  # a composite command built from the caller's with: is unreadable here
    u = st.get("uses")
    if not isinstance(u, str) or u.startswith(TRUSTED_USES):
        return False
    if not u.startswith("./") or depth > 2:
        return True
    p = os.path.realpath(os.path.join(ROOT_REAL, u[2:]))
    if not p.startswith(ROOT_REAL + os.sep):
        return True  # outside the checkout: a `./..` traversal, or a `.//` path os.path.join reads as absolute
    try:
        act = yaml.load(open(os.path.join(p, "action.yml")), Loader=SAFE)
        sub = act["runs"]["steps"]
    except Exception:
        return True
    return any(plan_like(x, depth + 1) for x in sub)
first_plan = next((i for i, st in enumerate(steps) if (isinstance(st.get("name"), str) and (st["name"].startswith("Terraform plan") or st["name"].startswith("Terraform apply"))) or (i != idx and plan_like(st))), 10**6)
pat = re.compile(r"-replace(=|[ \t]+)['\"]?[^\s'\"]*hcloud_server\.inngest")
jb = (d.get("jobs") or {}).get(job) or {}
defaults_bad = "1" if (d.get("defaults") or jb.get("defaults") or any(k in (jb.get("env") or {}) for k in ("BASH_ENV", "ENV", "PATH", "SHELLOPTS"))) else "0"
rj, bad = 0, []
for jn, j in d["jobs"].items():
    runs = "\n".join(s.get("run", "") for s in (j.get("steps") or []) if isinstance(s.get("run"), str))
    if pat.search(runs):
        rj += 1
        if sum(1 for s in (j.get("steps") or []) if s.get("name") == name) != 1:
            bad.append(jn)
# --- delivery (#12158 PR 2) ---
TOKEN = "DOPPLER_TOKEN_INNGEST_FLIP_READ"
names_token = lambda v: TOKEN in json.dumps(v, default=str).upper()
# Every part of the workflow that reaches the job and names the token, other than the preflight's own run: body. An empty
# env: binding is as wrong as a full one: a step-level env beats the value the loader put in $GITHUB_ENV.
touch = ["workflow-env"] if names_token(d.get("env")) else []
touch += [k for k in jb if k != "steps" and names_token(jb[k])]
for i, st in enumerate(steps):
    if names_token({k: v for k, v in st.items() if not (i == idx and k == "run")}):
        touch.append("step%d" % i)
# The loader step. Scalars are read as the STRINGS the file holds (BaseLoader): YAML 1.1 turns yes/on/True into true,
# and the runner hands the loader the text, which it refuses.
raw = yaml.load(open(wf), Loader=getattr(yaml, "CBaseLoader", yaml.BaseLoader))
rsteps = ((raw.get("jobs") or {}).get(job) or {}).get("steps") or []
LOADER = "./.github/actions/infra-credentials"
li = [i for i, st in enumerate(rsteps) if isinstance(st.get("uses"), str) and st["uses"].rstrip("/") == LOADER]
ld = rsteps[li[0]] if len(li) == 1 else {}
lwith = ld.get("with") if isinstance(ld.get("with"), dict) else {}
lines = [l for l in body.splitlines() if l.strip() and not l.strip().startswith("#")]
meta = {
    "found": len(exact),
    "preflight_steps": len(pre),
    "coe": "1" if len(exact) == 1 and "continue-on-error" in exact[0] else "0",
    "body_lines": len(lines),
    "step_keys": ",".join(sorted(exact[0].keys())) if len(exact) == 1 else "",
    "order_ok": "1" if 0 <= idx < first_plan else "0",
    "replace_jobs_n": rj,
    "replace_jobs_bad": ",".join(bad),
    "defaults_bad": defaults_bad,
    "token_touch": ",".join(touch),
    "loader_optin": json.dumps(lwith.get("inngest-flip-read-token")),
    "uploads": sum(1 for st in steps if "upload-artifact" in str(st.get("uses"))),
    "loader_gate": ",".join(k for k in ("if", "continue-on-error") if k in ld),
    "loader_order": "1" if len(li) == 1 and li[0] < idx else "0",
}
open(out + "/meta", "w").write("\n".join("%s=%s" % kv for kv in meta.items()) + "\n")
PY
}
meta_get() { sed -n "s/^$2=//p" "$1/meta" | head -1; }

# run_step <outdir> <path> <token> <names> <get> <value> [shellopts]: sets RUN_RC and LAST_* (call it directly, never in $(...)). rows() itself runs in a command substitution by design, so the cross-subshell execution count is the byte count of $SANDBOX/rows.count.
LAST_OUT=""; LAST_SUMMARY=""; LAST_LOG=""; RUN_RC=""; CUR_TOK=""
run_step() {
  local od="$1" pth="$2" tok="$3" names="$4" get="$5" val="$6" sopts="${7:-}"
  assert_fixture_dir "$od"; assert_fixture_dir "$SANDBOX"
  LAST_OUT="$od/out.$ROWS_RUN"; LAST_SUMMARY="$od/summary.$ROWS_RUN"; LAST_LOG="$od/stub.$ROWS_RUN"
  : > "$LAST_SUMMARY"; : > "$LAST_LOG"; : > "$od/ghenv"; : > "$od/ghout"; CUR_TOK="$tok"
  ROWS_RUN=$((ROWS_RUN + 1)); printf x >> "$SANDBOX/rows.count"
  local -a envv=("HOME=$od" "PATH=$pth" "GITHUB_STEP_SUMMARY=$LAST_SUMMARY" "GITHUB_ENV=$od/ghenv" "GITHUB_OUTPUT=$od/ghout"
                 "STUB_LOG=$LAST_LOG" "STUB_NAMES=$names" "STUB_GET=$get" "STUB_VALUE=$val")
  if [ -n "$tok" ]; then envv+=("$SECRET_NAME=$tok"); fi
  if [ -n "$sopts" ]; then envv+=("SHELLOPTS=$sopts"); fi
  local rc=0
  env -i "${envv[@]}" "$REAL_BASH" --noprofile --norc -eo pipefail "$od/body.sh" > "$LAST_OUT" 2>&1 || rc=$?
  RUN_RC=$rc
}

# rows <workflow> <label>: executes every behavioural row; prints one "BAD:<row>" per failing row.
rows() {
  local wf="$1" od="$SANDBOX/rows.$2" rc
  extract_step "$wf" "$od"
  if [ "$(meta_get "$od" found)" != "1" ]; then printf 'BAD:step-not-found-once\n'; return 0; fi
  expect() { # name want_rc [grep-pattern-in-output]
    if [ "$rc" != "$2" ]; then printf 'BAD:%s(rc=%s,want=%s)\n' "$1" "$rc" "$2"; return 0; fi
    if [ -n "${3:-}" ] && ! grep -qE -- "$3" "$LAST_OUT"; then printf 'BAD:%s(output-missing:%s)\n' "$1" "$3"; fi
    if grep -q '^REFUSED' "$LAST_LOG"; then printf 'BAD:%s(stub-refused-argv)\n' "$1"; fi
    if [ -s "$od/ghenv" ]; then printf 'BAD:%s(token-written-to-github-env)\n' "$1"; fi
    if [ -s "$od/ghout" ]; then printf 'BAD:%s(written-to-github-output)\n' "$1"; fi
    if [ -n "$CUR_TOK" ]; then
      if grep -qF -- "$CUR_TOK" "$LAST_OUT" "$LAST_SUMMARY"; then printf 'BAD:%s(token-in-output)\n' "$1"; fi
      if grep -qF -- "$CUR_TOK" < <(cut -d'|' -f1 "$LAST_LOG"); then printf 'BAD:%s(token-in-argv)\n' "$1"; fi
    fi
  }
  local TOK='tok-A1b2C3-synthetic'
  run_step "$od" "$PATH_FULL" "" ok_key val 'done'; rc=$RUN_RC;                        expect empty-token 1 "$SECRET_NAME is empty"
  # The repair must be the one that works: the repo secret is gone, so re-running the apply repairs nothing.
  local w; for w in "read the verdict in this job's step 'Load infra credentials (tiered)'" \
    'apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh, stage relay-tierb-secret and then stage verify' \
    'Re-running the apply does not repair this' 'knowledge-base/engineering/operations/runbooks/inngest-server.md'; do
    grep -qF -- "$w" "$LAST_OUT" || printf 'BAD:empty-token(repair-lacks:%s)\n' "$w"
  done
  run_step "$od" "$PATH_FULL" "$TOK" empty val 'done'; rc=$RUN_RC;                     expect names-empty-rc0 1
  run_step "$od" "$PATH_FULL" "$TOK" emptyobj val 'done'; rc=$RUN_RC;                  expect names-empty-object 1
  run_step "$od" "$PATH_FULL" "$TOK" invalid val 'done'; rc=$RUN_RC;                   expect names-invalid-json 1
  run_step "$od" "$PATH_FULL" "$TOK" array val 'done'; rc=$RUN_RC;                     expect names-not-object 1
  run_step "$od" "$PATH_FULL" "$TOK" rc1 val 'done'; rc=$RUN_RC;                       expect names-rc1 1
  run_step "$od" "$PATH_FULL" "$TOK" rc124 val 'done'; rc=$RUN_RC;                     expect names-timeout 1 'exit 124 - timed out after 30s'
  run_step "$od" "$PATH_NODOP" "$TOK" ok_key val 'done'; rc=$RUN_RC;                   expect doppler-missing 1
  run_step "$od" "$PATH_NOJQ" "$TOK" ok_key val 'done'; rc=$RUN_RC;                    expect jq-missing 1
  run_step "$od" "$PATH_FULL" "$TOK" ok_key fail ''; rc=$RUN_RC;                       expect get-fails 1
  run_step "$od" "$PATH_FULL" "$TOK" ok_nokey absent ''; rc=$RUN_RC;                   expect key-absent 0 "UNSET"
  grep -qF "is not in the config's names" "$LAST_OUT" || printf 'BAD:key-absent(wrong-unset-arm)\n'
  run_step "$od" "$PATH_FULL" "$TOK" ok_key val ''; rc=$RUN_RC;                        expect value-empty 0 'UNSET'
  run_step "$od" "$PATH_FULL" "$TOK" ok_key val 'flushed \r\n  '; rc=$RUN_RC;          expect value-flushed-crlf 0 'no inherited-done hazard'
  if grep -qE 'WILL (strand|leave)' "$LAST_OUT"; then printf 'BAD:value-flushed-crlf(false-hazard-text)\n'; fi
  run_step "$od" "$PATH_FULL" "tok-Z9y8X7-other-valid" ok_key val 'done\n'; rc=$RUN_RC; expect value-done-other-token 0 'WILL leave inngest-server refusing'
  if ! grep -qF 'op=resume' "$LAST_SUMMARY"; then printf 'BAD:value-done(summary-lacks-recover)\n'; fi
  local seen; seen="$(sed -n 's/^.*|//p' "$LAST_LOG" | sort -u | tr '\n' ' ')"
  if [ "$seen" != "tok-Z9y8X7-other-valid " ]; then printf 'BAD:value-done(stub-token-not-flip-read:%s)\n' "$seen"; fi
  if grep -qF 'WILL strand the scheduler' "$LAST_OUT"; then printf 'BAD:value-done(armed-text-on-done)\n'; fi
  if grep -qF 'op=arm' "$LAST_SUMMARY" "$LAST_OUT"; then printf 'BAD:value-done(retired-op-in-recovery)\n'; fi
  run_step "$od" "$PATH_FULL" "$TOK" ok_key val 'armed'; rc=$RUN_RC;                   expect value-armed 0 'WILL strand the scheduler'
  run_step "$od" "$PATH_FULL" "$TOK" ok_key val 'flipping'; rc=$RUN_RC;                expect value-flipping 0 'WILL strand the scheduler'
  run_step "$od" "$PATH_FULL" "$TOK" ok_key val 'weird'; rc=$RUN_RC;                   expect value-other 0 'outside inngest-server-flip-guard'
  run_step "$od" "$PATH_FULL" "$TOK" ok_key val 'Leak-Canary-9Z-0123456789-longer'; rc=$RUN_RC; expect value-bad-shape 0 'unexpected shape'
  if grep -qF 'Leak-Canary' "$LAST_OUT" "$LAST_SUMMARY"; then printf 'BAD:value-bad-shape(value-echoed)\n'; fi
  run_step "$od" "$PATH_FULL" "$TOK" ok_key val 'done' 'xtrace'; rc=$RUN_RC;           expect xtrace-refused 78
  return 0
}

# static_viol <workflow>: prints one VIOL:<code> per static violation of Guard 1.
static_viol() {
  local wf="$1" od="$SANDBOX/static.$2"
  extract_step "$wf" "$od"
  [ "$(meta_get "$od" found)" = "1" ] || printf 'VIOL:step-not-found-once\n'
  [ "$(meta_get "$od" preflight_steps)" = "1" ] || printf 'VIOL:preflight-step-count\n'
  [ "$(meta_get "$od" coe)" = "0" ] || printf 'VIOL:continue-on-error\n'
  [ "$(meta_get "$od" step_keys)" = "name,run" ] || printf 'VIOL:step-keys\n'
  [ "$(meta_get "$od" order_ok)" = "1" ] || printf 'VIOL:step-order\n'
  [ -z "$(meta_get "$od" replace_jobs_bad)" ] || printf 'VIOL:replace-job-unguarded\n'
  case "$(meta_get "$od" replace_jobs_n)" in ''|*[!0-9]*|0) printf 'VIOL:replace-job-vacuous\n' ;; esac
  [ "$(meta_get "$od" defaults_bad)" = "0" ] || printf 'VIOL:defaults-or-shell-env\n'
  [ "$(grep -c 'timeout 30 doppler secrets' "$od/body.sh")" = "2" ] || printf 'VIOL:timeout-pin\n'
  [ -z "$(meta_get "$od" token_touch)" ] || printf 'VIOL:token-overwrite\n'
  [ "$(meta_get "$od" uploads)" = "0" ] || printf 'VIOL:job-uploads-artifact\n'
  [ "$(meta_get "$od" loader_optin)" = '"true"' ] || printf 'VIOL:loader-optin\n'
  [ -z "$(meta_get "$od" loader_gate)" ] || printf 'VIOL:loader-gated\n'
  [ "$(meta_get "$od" loader_order)" = "1" ] || printf 'VIOL:loader-order\n'
  local n; n="$(meta_get "$od" body_lines)"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" -ge 60 ] || printf 'VIOL:body-too-short\n'
  if grep -qE 'secrets\.|secrets\[|toJSON\(' "$od/body.sh"; then printf 'VIOL:body-secrets-access\n'; fi
  if grep -qF "$OLD_SECRET" "$wf"; then printf 'VIOL:residual-arm-reference\n'; fi
  if ! grep -qE '^[[:space:]]*case "\$-" in \*x\*\)' "$od/body.sh"; then printf 'VIOL:xtrace-refusal-missing\n'; fi
}

# readers_of <github-dir> <secret name>: the sorted files that read it through the `secrets` context, comments included
# (case-insensitive: Actions resolves secret names case-insensitively, and secrets['name'] or `secrets . name` is a reader
# the plain dotted spelling would miss).
readers_of() { grep -rIlEi "secrets([[:space:]]*\.[[:space:]]*|[[:space:]]*\[[^]]*)$2" "$1" 2>/dev/null | sed 's#.*/##' | sort | tr '\n' ' '; }
# scan_viol <github-dir>: who may read the three secrets, repo-wide.
# This suite runs only on the paths infra-validation.yml lists. In every PR, A12-arm-token (test-cf-account-migration-scope.sh) judges
# the arm token's name on parsed YAML, folded and escaped spellings included, and G3g (test-git-data-root-token-census.sh) judges
# dynamic and split `secrets` expressions.
scan_viol() {
  local gh="$1" f n
  [ -d "$gh/workflows" ] || { printf 'VIOL:scan-missing\n'; return 0; }
  # Live control: the write token has exactly one reader, found by the same function that must find none for the other two.
  f="$(readers_of "$gh" doppler_token_inngest_cutover_write)"
  [ "$f" = "cutover-inngest.yml " ] || printf 'VIOL:write-token-readers\n'
  # Zero readers: no workflow has read the arm secret since #14686, and #14722 removes it from config (#12158).
  f="$(readers_of "$gh" doppler_token_inngest_arm)"
  [ -z "$f" ] || printf 'VIOL:arm-secret-readers\n'
  # Zero readers: the repo secret is gone.
  f="$(readers_of "$gh" doppler_token_inngest_flip_read)"
  [ -z "$f" ] || printf 'VIOL:flip-read-secret-readers\n'
  # No workflow or action puts it back either (`gh secret set NAME`, or a REST write to actions/secrets/NAME).
  # Continued lines are joined first, so a wrapped `gh secret set` is read whole.
  # Decided on the output, not the exit status: under pipefail one unreadable file would hide a match.
  [ -z "$(grep -rhI '' "$gh" 2>/dev/null | sed -e ':a' -e '/\\$/{N;s/\\\n/ /;ba' -e '}' | grep -Ei 'gh[[:space:]]+secret[[:space:]]+set[^|;&]*doppler_token_inngest_flip_read|actions/secrets/doppler_token_inngest_flip_read')" ] || printf 'VIOL:flip-read-secret-set\n'
  # Dynamic spellings reach any of them without naming it (an index that is not a quoted literal included); no workflow uses them today.
  n="$(grep -rIiEh "tojson[[:space:]]*\([[:space:]]*secrets[[:space:]]*\)|join[[:space:]]*\([[:space:]]*secrets|secrets[[:space:]]*\[[[:space:]]*[^'[:space:]]" "$gh/workflows" "$gh/actions" 2>/dev/null | grep -vcE '^[[:space:]]*#')"
  [ "$n" = "0" ] || printf 'VIOL:dynamic-secrets\n'
  # A host replace of hcloud_server.inngest anywhere in .github/workflows or .github/actions other than the guarded job's file.
  f="$(grep -rIlE -e "-replace(=|[[:space:]]+)['\"]?[^[:space:]'\"]*hcloud_server\.inngest" "$gh/workflows" "$gh/actions" 2>/dev/null | sed 's#.*/##' | sort | tr '\n' ' ')"
  [ "$f" = "apply-web-platform-infra.yml " ] || printf 'VIOL:replace-elsewhere\n'
}

# tf_refs <tf> <infra-dir> <tree-root>: who refers to the token resource, the secret name and the output name, and what
# else that opens soleur-inngest/prd is published, in every .tf and .tf.json file of the tree. <tf> stands in for the infra
# dir's own token file, so a mutated copy is read in its place. Only WHOLE-LINE comments are dropped, and one that holds
# an interpolation stays (it is a heredoc's own line): a comment after code is read, which fails in the safe direction.
tf_refs() {
  python3 - "$1" "$2" "$3" "$SECRET_NAME" <<'PYT'
import os, re, sys
tf, infra, tree, secret = sys.argv[1:5]
infra, tree, secret = os.path.realpath(infra), os.path.realpath(tree), secret.lower()
OWN = os.path.join(infra, "inngest-flip-read-token.tf")
PRUNE, TOP_PRUNE = {".git", ".terraform", "node_modules"}, {".worktrees", ".claude", ".soleur"}  # the second set at the tree root only
def read(p):
    t = open(tf if p == OWN else p, encoding="utf-8").read()
    return t if p.endswith(".json") else re.sub(r"(?m)^[ \t]*(?:#|//)(?!.*[$%]\{).*$", "", t)
wide = {OWN: read(OWN)}
for top in (tree, infra):
    for dp, dns, fns in os.walk(top):
        dns[:] = [x for x in dns if x not in PRUNE and not (dp == tree and x in TOP_PRUNE)]
        for p in (os.path.join(dp, f) for f in fns if f.endswith((".tf", ".tf.json"))):
            if p not in wide: wide[p] = read(p)
files = {p: t for p, t in wide.items() if p.startswith(infra + os.sep)}
REF = re.compile(r"doppler_service_token\s*\.\s*inngest_flip_read(?![\w-])")
NAME = re.compile(r"(?<![\w-])inngest_flip_read_token(?![\w-])")
v = lambda c: print("VIOL:" + c)
# Both sides must have read something beyond the token file, or "nobody refers to it" is vacuous.
if len(files) < 2 or len(files) == len(wide): v("tf-scan-empty")
own, others = wide[OWN], {p: t for p, t in wide.items() if p != OWN}
if any(REF.search(t) for t in others.values()): v("token-ref-elsewhere")
if len(REF.findall(own)) != 1: v("token-ref-count")
if re.search(r"\bself\s*\.|\b(?:provisioner|connection)\b", own): v("token-self-reference")
m = re.search(r'(?ms)^output\s+"inngest_flip_read_token"\s*\{(.*?)^\}', own)
blk = m.group(1) if m else ""
if not re.search(r"(?m)^\s*value\s*=\s*doppler_service_token\.inngest_flip_read\.key\s*$", blk): v("output-not-own-key")
if not re.search(r"(?m)^\s*sensitive\s*=\s*true\s*$", blk): v("output-not-sensitive")
if sum(len(NAME.findall(t)) for t in wide.values()) != 1: v("output-name-refs")
if secret in own.lower(): v("secret-name")
if any(secret in t.lower() for t in others.values()): v("secret-name-elsewhere")
# The sibling rule (header): the openers are the tokens and generated key values declared in the web root's .tf files
# with `project = doppler_project.inngest.*`. The set is derived, so a new one declared that way joins by existing.
hcl = "\n".join(t for p, t in sorted(files.items()) if not p.endswith(".json"))
# A one-line resource ends in `}` outside strings and comments; a trailing comment may follow it.
BLOCK = re.compile(r'(?ms)^resource\s+"(\w+)"\s+"([\w-]+)"\s*\{((?:[^\n"#/]|"(?:[^"\\\n]|\\.)*"|/(?![/*]))*\}[ \t]*(?:(?:#|//)[^\n]*)?$|.*?^\})')
openers = set()
for typ, nm, body in BLOCK.findall(hcl):
    if not re.search(r"\bproject\s*=\s*doppler_project\.inngest\.", body): continue
    if typ == "doppler_service_token": openers.add("%s.%s" % (typ, nm))
    if typ == "doppler_secret": openers |= {"%s.%s" % (typ, nm)} | set(re.findall(r"\b((?:random_\w+|tls_private_key)\.\w+)", body))
need = {"doppler_service_token.inngest_flip_read", "doppler_service_token.inngest_cutover_write", "random_password.inngest_redis_luks", "tls_private_key.inngest_link"}
if not need <= openers: v("openers-vacuous")
names = lambda text: {o for o in openers if re.search(re.escape(o).replace(r"\.", r"\s*\.\s*") + r"(?![\w-])", text)}
for p, t in sorted(wide.items()):
    if p.endswith(".json"):
        if "github_actions_" in t and names(t): v("opener-published")
        continue
    for typ, nm, body in BLOCK.findall(t):
        if typ.startswith("github_actions_") and names(body): v("opener-published")
# Every name of the retired arm token, bare, so that a declaration counts too. The token was destroyed on 2026-12-27 and the apply workflow
# no longer targets it (#12158). For a block that came back in this root, terraform-target-parity.test.ts asks for a `-target` line,
# and A12-arm-token in test-cf-account-migration-scope.sh refuses that line; in another root neither of the two sees the block.
arm = re.compile(r"(?i)(?<![\w-])(?:inngest_arm_write|doppler_token_inngest_arm|inngest-cutover-arm)(?![\w-])")
if any(arm.search(t) for t in wide.values()): v("arm-key-elsewhere")
PYT
}

# tf_viol <tf> <drift> <inventory> [infra-dir] [tree-root]: prints one VIOL:<code> per Guard 3 violation.
tf_viol() {
  local tf="$1" drift="$2" inv="$3" infra="${4:-$DIR}" tree="${5:-$ROOT}" norm
  if [ ! -s "$tf" ]; then printf 'VIOL:tf-missing\n'; return 0; fi
  norm="$(sed -e 's/#.*//' -e 's#//.*##' "$tf" | tr -s '[:space:]' ' ')"
  case "$norm" in *'resource "doppler_service_token" "inngest_flip_read" {'*) : ;; *) printf 'VIOL:token-resource\n' ;; esac
  [ "$(printf '%s' "$norm" | grep -o 'access *=' | wc -l)" = "1" ] || printf 'VIOL:access-count\n'
  case "$norm" in *' access = "read" '*) : ;; *) printf 'VIOL:access-not-read\n' ;; esac
  case "$norm" in *'read/write'*) printf 'VIOL:read-write-literal\n' ;; esac
  case "$norm" in *' project = doppler_project.inngest.name '*) : ;; *) printf 'VIOL:project-ref\n' ;; esac
  case "$norm" in *' config = doppler_environment.inngest_prd.slug '*) : ;; *) printf 'VIOL:config-ref\n' ;; esac
  if grep -qE 'inngest_flip_read|inngest-ci-flip-read|FLIP_READ' "$drift" "$inv"; then printf 'VIOL:in-drift-inventory\n'; fi
  case "$norm" in *' name = "inngest-ci-flip-read" '*) : ;; *) printf 'VIOL:token-name\n' ;; esac
  # ignore_changes would hide drift of this token's access or scope from the plan.
  case "$norm" in *lifecycle*|*ignore_changes*) printf 'VIOL:lifecycle\n' ;; esac
  tf_refs "$tf" "$infra" "$tree" || printf 'VIOL:tf-scan-failed\n'
}

# mutate <src> <label> <expected-diff-lines> <sed args...>: sets MUT to the mutated copy's path; aborts the
# suite if the edit did not land on exactly the expected number of diff lines. NEVER call it in $(...):
# the abort and the MUTANTS_RUN counter would die with the subshell.
mutate() {
  local src="$1" label="$2" want="$3"; shift 3
  local dst="$SANDBOX/mut.$label"; cp "$src" "$dst"
  sed -i "$@" "$dst" || { printf 'FAIL HARNESS: sed failed for %s\n' "$label" >&2; exit 1; }
  local got; got="$(diff "$src" "$dst" | grep -cE '^[<>]')"
  if [ "$got" != "$want" ]; then
    printf 'FAIL HARNESS: mutation %s landed on %s diff lines, expected %s\n' "$label" "$got" "$want" >&2; exit 1
  fi
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); MUT="$dst"
}

# --- control: the unmutated tree must be clean ---
echo "== Guard 1 control (unmutated workflow)"
v="$(static_viol "$WF_REAL" real; scan_viol "${PF_GITHUB:-$ROOT/.github}")"
if [ -z "$v" ]; then pass "G1 static: step found once, no continue-on-error, token delivered by the loader and bound nowhere, no residual arm reference, xtrace refusal"; else fail "G1 static violations on the real workflow" "$(printf '%s' "$v" | tr '\n' ' ')"; fi
b="$(rows "$WF_REAL" real)"
if [ -z "$b" ]; then pass "G1 behavioural: every stubbed execution decided as required"; else fail "G1 behavioural rows" "$(printf '%s' "$b" | tr '\n' ' ')"; fi
CONTROL_ROWS="$(wc -c < "$SANDBOX/rows.count" 2>/dev/null || echo 0)"
echo "== Guard 3 control (unmutated token file)"
v="$(tf_viol "$TF_REAL" "$DRIFT_REAL" "$INVENTORY_REAL")"
if [ -z "$v" ]; then pass "G3: access read, by-reference scope, published nowhere, one sensitive output, outside the drift map and inventory"; else fail "G3 violations on the real token file" "$(printf '%s' "$v" | tr '\n' ' ')"; fi

# need_viol <fn-output> <code> <label>
need() { if grep -qF -- "$2" <<<"$1"; then pass "$3"; else fail "$3" "wanted $2, got: $(printf '%s' "$1" | tr '\n' ' ')"; fi; }
# need_only <fn-output> <line> <label>: the output is exactly that one line, so a parse failure (which also prints
# VIOL:step-order beside VIOL:step-not-found-once) cannot pass a row for the wrong reason.
need_empty() { if [ -z "$1" ]; then pass "$2"; else fail "$2" "wanted no violation, got: $(printf '%s' "$1" | tr '\n' ' ')"; fi; }
# mutate_insert <label> <want-lines>: insert stdin's YAML lines ahead of the preflight step in a copy of the workflow
# (no sed quoting layers, so continuations and quotes reach the YAML as written); the count must land exactly.
mutate_insert() {
  local label="$1" want="$2" dst="$SANDBOX/mut.$1" snip; snip="$(cat)"
  SNIP="$snip" python3 - "$WF_REAL" "$dst" "$want" <<'PYI' || { printf 'FAIL HARNESS: insert failed for %s\n' "$label" >&2; exit 1; }
import os, sys
src, dst, want = sys.argv[1], sys.argv[2], int(sys.argv[3])
lines = open(src).read().split("\n")
hits = [i for i, l in enumerate(lines) if "- name: 'Preflight - inherited-done check" in l]
snip = os.environ["SNIP"].split("\n")
if len(hits) != 1 or len(snip) != want:
    sys.exit(1)
open(dst, "w").write("\n".join(lines[:hits[0]] + snip + lines[hits[0]:]))
PYI
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); MUT="$dst"
}
need_only() { if [ "$1" = "$2" ]; then pass "$3"; else fail "$3" "wanted exactly $2, got: $(printf '%s' "$1" | tr '\n' ' ')"; fi; }

# mutate_wf <label>: stdin is Python editing `d` (the parsed workflow) and `j` (the guarded job), dumped to a copy.
# For edits of structure (moving a step, a job- or workflow-level env); the edit must change the parsed document.
mutate_wf() {
  local label="$1" dst="$SANDBOX/mut.$1" code; code="$(cat)"
  CODE="$code" python3 - "$WF_REAL" "$dst" "$JOB" <<'PYW' || { printf 'FAIL HARNESS: workflow edit failed for %s\n' "$label" >&2; exit 1; }
import copy, os, sys, yaml
d = yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader)); before = copy.deepcopy(d); j = d["jobs"][sys.argv[3]]
def step(prefix):
    hit = [i for i, s in enumerate(j["steps"]) if str(s.get("name", "")).startswith(prefix)]
    assert len(hit) == 1, prefix
    return hit[0]
exec(os.environ["CODE"])
assert d != before
yaml.dump(d, open(sys.argv[2], "w"), Dumper=getattr(yaml, "CSafeDumper", yaml.SafeDumper), sort_keys=False)
PYW
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); MUT="$dst"
}

# The mutants only mean something against a clean control; skip them (and say so) when it is not.
if [ "${#FAILURES[@]}" -eq 0 ]; then
  echo "== Guard 1 mutants"
  S='Preflight - inherited-done check, fails closed'
  RNG='/Preflight - inherited-done check/,/Extract backend credentials/'
  mutate "$WF_REAL" g1m1 1 "/$S/a\\        continue-on-error: true"; m=$MUT;             need "$(static_viol "$m" m1)" 'VIOL:continue-on-error' "G1 m1: continue-on-error re-added -> RED"
  mutate "$WF_REAL" g1m2 2 "/${SECRET_NAME} is empty/{n;s/exit 1/exit 0/}"; m=$MUT;       need "$(rows "$m" m2)" 'BAD:empty-token' "G1 m2: empty-token arm exit 0 -> RED"
  mutate "$WF_REAL" g1m3 2 "s/$S/Preflight - renamed/"; m=$MUT;                           need "$(static_viol "$m" m3)" 'VIOL:step-not-found-once' "G1 m3: step renamed (dispatch) -> RED, not vacuous"
  mutate "$WF_REAL" g1m4 2 's/|| blind "read of INNGEST_CUTOVER_FLIP exit \${FLAG_RC}"/|| exit 0/'; m=$MUT;        need "$(rows "$m" m4)" 'BAD:get-fails' "G1 m4: present-key get failure exit 0 -> RED"
  mutate "$WF_REAL" g1m5 2 "/$S/a\\        env:\\n          ${SECRET_NAME}: ''"; m=$MUT;             need "$(static_viol "$m" m5)" 'VIOL:token-overwrite' "G1 m5: an empty env binding on the preflight step (shadows the loader's value) -> RED"
  mutate "$WF_REAL" g1m6 2 's/|| blind "names list exit \${NAMES_RC}"/|| exit 0/'; m=$MUT; need "$(rows "$m" m6)" 'BAD:names-rc1' "G1 m6: names-list error treated as absent -> RED"
  mutate "$WF_REAL" g1m7 1 '$a\          X: ${{ secrets.'"$OLD_SECRET"' }}'; m=$MUT;    need "$(static_viol "$m" m7)" 'VIOL:residual-arm-reference' "G1 m7: a reader of the arm secret in the guarded workflow -> RED"
  mutate "$WF_REAL" g1m8 3 -e "$RNG{" -e "/jq -e 'type==\"object\" and length>0'/d" -e 's/^\( *\)1)$/\1*)/' -e '}'; m=$MUT; need "$(rows "$m" m8)" 'BAD:names-invalid-json' "G1 m8: jq non-zero treated as absent -> RED"
  mutate "$WF_REAL" g1m9 1 -e "$RNG{" -e '/^          set -uo pipefail$/a\          echo "${{ secrets.OTHER }}"' -e '}'; m=$MUT; need "$(static_viol "$m" m9)" 'VIOL:body-secrets-access' "G1 m9: another secrets access inside the body -> RED"
  mutate "$WF_REAL" g1m10 1 "$RNG{/case \"\$-\" in \*x\*)/d}"; m=$MUT;                           need "$(rows "$m" m10)" 'BAD:xtrace-refused' "G1 m10: xtrace refusal removed -> RED"
  # harness rows (suite edit): a names-list fail-open edit must turn the blind-instrument rows RED.
  mutate "$WF_REAL" g1h1 4 -e "$RNG{" -e "/jq -e 'type==\"object\" and length>0'/d" -e '/\[\[ -n "\$NAMES" \]\]/d' -e 's/\*) blind "jq exit \${HAS_RC}" ;;/*) exit 0 ;;/' -e '}'; m=$MUT; b="$(rows "$m" h1)"
  need "$b" 'BAD:names-empty-rc0' "G1 harness: empty-output row is not vacuous (RED when the empty check is removed)"
  need "$b" 'BAD:names-empty-object' "G1 harness: {} row is not vacuous (RED when the object check is removed)"

  echo "== Guard 1 delivery mutants (#12158 PR 2)"
  LDRNG='/^  inngest_host_replace:$/,/Preflight - inherited-done check/'
  OPT='inngest-flip-read-token: '
  mutate "$WF_REAL" g1d1 1 "$LDRNG{/${OPT}true\$/d}"; need_only "$(static_viol "$MUT" d1)" 'VIOL:loader-optin' "G1 d1: the opt-in deleted from the loader step -> RED"
  mutate "$WF_REAL" g1d2 2 "$LDRNG{s/${OPT}true\$/${OPT}false/}"; need_only "$(static_viol "$MUT" d2)" 'VIOL:loader-optin' "G1 d2: the opt-in set to false -> RED"
  mutate "$WF_REAL" g1d2x 2 "$LDRNG{s/${OPT}true\$/${OPT}\${{ inputs.plan_only }}/}"; need_only "$(static_viol "$MUT" d2x)" 'VIOL:loader-optin' "G1 d2x: the opt-in made conditional on plan_only -> RED"
  mutate "$WF_REAL" g1d2b 2 "$LDRNG{s/${OPT}true\$/${OPT}yes/}"; need_only "$(static_viol "$MUT" d2b)" 'VIOL:loader-optin' "G1 d2b: the opt-in spelled yes (YAML true, but the loader gets the text) -> RED"
  mutate_wf g1d3 <<'EOF'
i = step("Load infra credentials"); s = j["steps"].pop(i); j["steps"].insert(step("Preflight - inherited-done") + 1, s)
EOF
  need_only "$(static_viol "$MUT" d3)" 'VIOL:loader-order' "G1 d3: the loader moved after the inherited-done step -> RED"
  mutate_wf g1d4 <<'EOF'
j["steps"][step("Load infra credentials")]["if"] = "${{ false }}"
EOF
  need_only "$(static_viol "$MUT" d4)" 'VIOL:loader-gated' "G1 d4: an if: on the loader step -> RED"
  mutate_wf g1d4b <<'EOF'
j["steps"][step("Load infra credentials")]["continue-on-error"] = True
EOF
  need_only "$(static_viol "$MUT" d4b)" 'VIOL:loader-gated' "G1 d4b: continue-on-error on the loader step -> RED"
  mutate_wf g1d5 <<'EOF'
j["steps"][step("Pre-destroy interlocks")]["env"]["DOPPLER_TOKEN_INNGEST_FLIP_READ"] = "x"
EOF
  need_only "$(static_viol "$MUT" d5)" 'VIOL:token-overwrite' "G1 d5: the binding re-added on the interlocks step only -> RED"
  mutate_wf g1d6 <<'EOF'
j["env"] = {"DOPPLER_TOKEN_INNGEST_FLIP_READ": ""}
EOF
  need_only "$(static_viol "$MUT" d6)" 'VIOL:token-overwrite' "G1 d6: a job-level env setting the name to an empty string -> RED"
  mutate_wf g1d6b <<'EOF'
d.setdefault("env", {})["DOPPLER_TOKEN_INNGEST_FLIP_READ"] = ""
EOF
  need_only "$(static_viol "$MUT" d6b)" 'VIOL:token-overwrite' "G1 d6b: a workflow-level env setting the name to an empty string -> RED"
  mutate_wf g1d9c <<'EOF'
j["steps"][step("Generate ephemeral SSH")]["run"] += 'printf "DOPPLER_TOKEN_INNGEST_FLIP_READ=\\n" >> "$GITHUB_ENV"\n'
EOF
  need_only "$(static_viol "$MUT" d9c)" 'VIOL:token-overwrite' "G1 d9c: another step writes the name to \$GITHUB_ENV between loader and reader -> RED"
  mutate_wf g1d6c <<'EOF'
j["outputs"] = {"ro": "${{ env.DOPPLER_TOKEN_INNGEST_FLIP_READ }}"}
EOF
  need_only "$(static_viol "$MUT" d6c)" 'VIOL:token-overwrite' "G1 d6c: a job output carrying the token -> RED"
  mutate_wf g1d6d <<'EOF'
j["steps"].append({"name": "Keep debug", "uses": "actions/upload-artifact@v4", "with": {"name": "x", "path": "/tmp/x"}})
EOF
  need_only "$(static_viol "$MUT" d6d)" 'VIOL:job-uploads-artifact' "G1 d6d: an artifact upload in the job (an environment dump is not masked there) -> RED"
  mutate_wf g1dn <<'EOF'
i = step("Load infra credentials"); j["steps"].insert(i, dict(j["steps"][i]))
EOF
  need "$(static_viol "$MUT" dn)" 'VIOL:loader-order' "G1 dn: a second loader step in the job -> RED"
  mutate_wf g1d10 <<'EOF'
del d["jobs"]["inngest_host_replace"]
EOF
  need "$(static_viol "$MUT" d10)" 'VIOL:step-not-found-once' "G1 d10: a workflow without the job (own dispatch) -> RED, not vacuous"
  mutate_wf g1d12 <<'EOF'
w = j["steps"][step("Load infra credentials")]["with"]; w["inngest-flip-read-token"] = "true"; w["r2-account-tokens"] = True; w["doppler-project"] = "soleur-infra-privileged"
EOF
  need_empty "$(static_viol "$MUT" d12)" "G1 d12: extra unrelated loader inputs and a quoted \"true\" stay GREEN"
  # A static_viol that returns nothing must fail a mutant row: need() is driven on empty output in a subshell.
  _h="$( (need "" 'VIOL:x' probe >/dev/null; need_only "" 'VIOL:x' probe >/dev/null; printf '%s' "$fails") )"
  if [ "$_h" = "2" ]; then pass "G1 d11 harness: a check that prints nothing fails the mutant rows"; else fail "G1 d11 harness: a check that prints nothing fails the mutant rows" "fails=$_h, wanted 2"; fi

  echo "== Guard 1 wiring + hygiene mutants"
  mutate "$WF_REAL" g1m11 1 -e "$RNG{" -e '/^          set -uo pipefail$/a\          echo "token is $DOPPLER_TOKEN_INNGEST_FLIP_READ"' -e '}'; m=$MUT; need "$(rows "$m" m11)" '(token-in-output)' "G1 m11: the token echoed to the log -> RED"
  mutate "$WF_REAL" g1m12 1 -e "$RNG{" -e '/^          set -uo pipefail$/a\          printf "DOPPLER_TOKEN=%s\\n" "$DOPPLER_TOKEN_INNGEST_FLIP_READ" >> "$GITHUB_ENV"' -e '}'; m=$MUT; need "$(rows "$m" m12)" '(token-written-to-github-env)' "G1 m12: the token written to GITHUB_ENV -> RED"
  mutate "$WF_REAL" g1m12b 1 -e "$RNG{" -e '/^          set -uo pipefail$/a\          printf "ro=%s\\n" "${DOPPLER_TOKEN_INNGEST_FLIP_READ:-}" >> "$GITHUB_OUTPUT"' -e '}'; need "$(rows "$MUT" m12b)" '(written-to-github-output)' "G1 m12b: the token written to GITHUB_OUTPUT -> RED"
  mutate "$WF_REAL" g1m2r 2 "$RNG{s/Re-running the apply does not repair this/Re-running the apply repairs this/}"; need_only "$(rows "$MUT" m2r)" 'BAD:empty-token(repair-lacks:Re-running the apply does not repair this)' "G1 m2r: a repair text that recommends the apply -> RED"
  mutate "$WF_REAL" g1m13 2 "s/timeout 30 doppler secrets get INNGEST_CUTOVER_FLIP/timeout 30 doppler --token \"\$DOPPLER_TOKEN_INNGEST_FLIP_READ\" secrets get INNGEST_CUTOVER_FLIP/"; m=$MUT; need "$(rows "$m" m13)" '(token-in-argv)' "G1 m13: the token passed on argv (the exact-argv stub also refuses the drifted call) -> RED"
  mutate "$WF_REAL" g1m14 2 -e "$RNG{" -e "s/^\( *\)printf '%s' \"\$NAMES\" | jq -e 'has(.*\$/\1HAS_RC=0/" -e '}'; m=$MUT; need "$(rows "$m" m14)" 'BAD:key-absent' "G1 m14: the has() branch skipped (an absent key falls through to a failing read) -> RED"
  mutate "$WF_REAL" g1m15 1 "/$S/a\\        if: \${{ false }}"; m=$MUT; need "$(static_viol "$m" m15)" 'VIOL:step-keys' "G1 m15: a step-level if: that skips the gate -> RED"
  mutate "$WF_REAL" g1m16 1 "/$S/a\\        shell: 'true {0}'"; m=$MUT; need "$(static_viol "$m" m16)" 'VIOL:step-keys' "G1 m16: a shell: key that turns the body into a no-op -> RED"
  mutate "$WF_REAL" g1m17 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Terraform plan decoy\\n        run: 'true'"; m=$MUT; need "$(static_viol "$m" m17)" 'VIOL:step-order' "G1 m17: a plan/apply step ahead of the preflight -> RED"
  m="$SANDBOX/mut.g1m18.yml"
  python3 - "$WF_REAL" "$m" <<'PYM'
import sys, yaml
d = yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
d["jobs"]["zz_replace"] = {"runs-on": "ubuntu-latest", "steps": [{"name": "apply", "run": "terraform apply -replace='hcloud_server.inngest' \\\n  -auto-approve\n"}]}
yaml.dump(d, open(sys.argv[2], "w"), Dumper=getattr(yaml, "CSafeDumper", yaml.SafeDumper))
PYM
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need "$(static_viol "$m" m18)" 'VIOL:replace-job-unguarded' "G1 m18: a second job that replaces the host without the preflight -> RED"
  mutate "$WF_REAL" g1m21 2 -e "$RNG{" -e 's/chars, value withheld/chars, value ${FLAG}/' -e '}'; m=$MUT; need "$(rows "$m" m21)" '(value-echoed)' "G1 m21: the unexpected flag value echoed to the log -> RED"
  mutate "$WF_REAL" g1m22 2 -e "$RNG{" -e 's/timeout 30 doppler secrets --only-names/doppler secrets --only-names/' -e '}'; m=$MUT; need "$(static_viol "$m" m22)" 'VIOL:timeout-pin' "G1 m22: the timeout dropped from a doppler call -> RED"
  mutate "$WF_REAL" g1m24 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Scoped replace\\n        run: terraform apply -auto-approve"; m=$MUT; need_only "$(static_viol "$m" m24)" 'VIOL:step-order' "G1 m24: a terraform apply step (any name) ahead of the preflight -> RED"
  # The order predicate reads terraform's `-replace` FLAG, not the word: a step ahead of the preflight whose prose names
  # the `inngest-host-replace` target is not a plan/apply step (PR #12876's confirm step tripped the bare `-replace`).
  mutate "$WF_REAL" g1m40 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Prose decoy\\n        run: echo 'inngest-host-replace requires a token'"; m=$MUT
  if ! grep -qF 'VIOL:step-order' <<<"$(static_viol "$m" m40)"; then pass "G1 m40: a step whose prose names inngest-host-replace stays GREEN"; else fail "G1 m40: a step whose prose names inngest-host-replace stays GREEN" "the bare -replace word tripped step-order"; fi
  mutate "$WF_REAL" g1m41 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Innocent name\\n        run: tf -replace=hcloud_server.inngest"; m=$MUT; need_only "$(static_viol "$m" m41)" 'VIOL:step-order' "G1 m41: a -replace= flag in any step ahead of the preflight -> RED"
  # Every other spelling of the same flag or invocation, and the two ways a step can act without readable run text.
  mutate "$WF_REAL" g1m42 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Dd\\n        run: tf --replace=hcloud_server.inngest"; m=$MUT; need_only "$(static_viol "$m" m42)" 'VIOL:step-order' "G1 m42: a --replace= (double-dash) flag ahead of the preflight -> RED"
  mutate "$WF_REAL" g1m43 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Sp\\n        run: tf -replace hcloud_server.inngest"; m=$MUT; need_only "$(static_viol "$m" m43)" 'VIOL:step-order' "G1 m43: a space-separated -replace flag ahead of the preflight -> RED"
  mutate "$WF_REAL" g1m44 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Qt\\n        run: tf \"-replace=hcloud_server.inngest\""; m=$MUT; need_only "$(static_viol "$m" m44)" 'VIOL:step-order' "G1 m44: a quoted -replace= flag ahead of the preflight -> RED"
  mutate "$WF_REAL" g1m45 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Cd\\n        run: terraform -chdir=infra apply -auto-approve"; m=$MUT; need_only "$(static_viol "$m" m45)" 'VIOL:step-order' "G1 m45: terraform -chdir=X apply ahead of the preflight -> RED"
  mutate "$WF_REAL" g1m46 4 "/- name: 'Preflight - inherited-done check/i\\      - name: Env\\n        env:\\n          TF_CLI_ARGS_plan: x\\n        run: tf plan"; m=$MUT; need_only "$(static_viol "$m" m46)" 'VIOL:step-order' "G1 m46: a TF_CLI_ARGS* step env ahead of the preflight -> RED"
  mutate "$WF_REAL" g1m47 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Uses\\n        uses: some-org/some-action@v1"; m=$MUT; need_only "$(static_viol "$m" m47)" 'VIOL:step-order' "G1 m47: an untrusted uses: step ahead of the preflight -> RED"
  mutate "$WF_REAL" g1m48 2 "/- name: 'Preflight - inherited-done check/i\\      - name: Local\\n        uses: ./.github/actions/no-such-action"; m=$MUT; need_only "$(static_viol "$m" m48)" 'VIOL:step-order' "G1 m48: a local composite with no readable action.yml ahead of the preflight -> RED"
  mutate_insert g1m49 5 <<'EOF'
      - name: Cont
        run: |
          terraform \
            -chdir=infra \
            apply
EOF
  need_only "$(static_viol "$MUT" m49)" 'VIOL:step-order' "G1 m49: a backslash-continued terraform apply ahead of the preflight -> RED"
  mutate_insert g1m50 2 <<'EOF'
      - name: Innocuous
        run: terraform plan -out=x
EOF
  need_only "$(static_viol "$MUT" m50)" 'VIOL:step-order' "G1 m50: a terraform plan under an innocuous name ahead of the preflight -> RED"
  mutate_insert g1m51 2 <<'EOF'
      - name: Lookalike
        uses: actions/checkout-lookalike@v1
EOF
  need_only "$(static_viol "$MUT" m51)" 'VIOL:step-order' "G1 m51: a lookalike of a trusted action ahead of the preflight -> RED"
  mutate_insert g1m52 3 <<'EOF'
      - name: Expr env
        env: '${{ fromJSON(vars.X) }}'
        run: tf plan
EOF
  need_only "$(static_viol "$MUT" m52)" 'VIOL:step-order' "G1 m52: an expression env (unreadable for TF_CLI_ARGS*) ahead of the preflight -> RED"
  mutate_insert g1m53 2 <<'EOF'
      - name: Prose flags
        run: echo 'see -replacement notes and the --replace-all option'
EOF
  need_empty "$(static_viol "$MUT" m53)" "G1 m53: prose words that merely start with -replace stay GREEN"
  mutate_insert g1m54 3 <<'EOF'
      - name: Shell
        shell: terraform apply -auto-approve {0}
        run: x
EOF
  need_only "$(static_viol "$MUT" m54)" 'VIOL:step-order' "G1 m54: terraform in a custom shell: ahead of the preflight -> RED"
  AROOT="$SANDBOX/aroot"; assert_fixture_dir "$AROOT"
  mkdir -p "$AROOT/.github/actions/infra-credentials" "$AROOT/.github/actions/tfc" "$AROOT/.github/actions/inp" \
    "$AROOT/.github/actions/ok" "$AROOT/.github/actions/c1" "$AROOT/.github/actions/c2" "$AROOT/.github/actions/c3" \
    "$AROOT/.github/actions/c4" "$SANDBOX/abs/benign"
  cp "$ROOT/.github/actions/infra-credentials/action.yml" "$AROOT/.github/actions/infra-credentials/action.yml"
  printf 'runs:\n  using: composite\n  steps:\n    - shell: bash\n      run: terraform apply -auto-approve\n' > "$AROOT/.github/actions/tfc/action.yml"
  printf 'runs:\n  using: composite\n  steps:\n    - shell: bash\n      run: terraform ${{ inputs.cmd }} -auto-approve\n' > "$AROOT/.github/actions/inp/action.yml"
  printf 'runs:\n  using: composite\n  steps:\n    - shell: bash\n      run: echo ok\n' > "$AROOT/.github/actions/ok/action.yml"
  cp "$AROOT/.github/actions/ok/action.yml" "$AROOT/.github/actions/c4/action.yml"
  cp "$AROOT/.github/actions/ok/action.yml" "$SANDBOX/abs/benign/action.yml"
  for c in 1 2 3; do printf 'runs:\n  using: composite\n  steps:\n    - uses: ./.github/actions/c%s\n' "$((c + 1))" > "$AROOT/.github/actions/c$c/action.yml"; done
  mutate_insert g1m55 2 <<'EOF'
      - name: Benign composite
        uses: ./.github/actions/ok
EOF
  need_empty "$(PF_ACTION_ROOT="$AROOT" static_viol "$MUT" m55)" "G1 m55: a benign local composite stays GREEN under the fixture root (the real infra-credentials resolves there too)"
  mutate_insert g1m56 2 <<'EOF'
      - name: TF composite
        uses: ./.github/actions/tfc
EOF
  need_only "$(PF_ACTION_ROOT="$AROOT" static_viol "$MUT" m56)" 'VIOL:step-order' "G1 m56: a local composite whose own step runs terraform apply ahead of the preflight -> RED"
  mutate_insert g1m57 3 <<'EOF'
      - name: Input composite
        uses: ./.github/actions/inp
        with: {cmd: apply}
EOF
  need_only "$(PF_ACTION_ROOT="$AROOT" static_viol "$MUT" m57)" 'VIOL:step-order' "G1 m57: a composite command built from the caller's inputs ahead of the preflight -> RED"
  mutate_insert g1m58 2 <<'EOF'
      - name: Deep chain
        uses: ./.github/actions/c1
EOF
  need_only "$(PF_ACTION_ROOT="$AROOT" static_viol "$MUT" m58)" 'VIOL:step-order' "G1 m58: a composite chain past the depth bound ahead of the preflight -> RED"
  mutate_insert g1m59 2 <<EOF
      - name: Escaping path
        uses: .//${SANDBOX#/}/abs/benign
EOF
  need_only "$(PF_ACTION_ROOT="$AROOT" static_viol "$MUT" m59)" 'VIOL:step-order' "G1 m59: a .// composite path that resolves outside the checkout ahead of the preflight -> RED"
  mutate_insert g1m60 2 <<'EOF'
      - name: Traversal
        uses: ./../abs/benign
EOF
  need_only "$(PF_ACTION_ROOT="$AROOT" static_viol "$MUT" m60)" 'VIOL:step-order' "G1 m60: a ./.. composite path that resolves outside the checkout ahead of the preflight -> RED"
  m="$SANDBOX/mut.g1m23.yml"
  python3 - "$WF_REAL" "$m" "$JOB" <<'PYM'
import sys, yaml
d = yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
d["jobs"][sys.argv[3]]["defaults"] = {"run": {"shell": "true {0}"}}
yaml.dump(d, open(sys.argv[2], "w"), Dumper=getattr(yaml, "CSafeDumper", yaml.SafeDumper))
PYM
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need "$(static_viol "$m" m23)" 'VIOL:defaults-or-shell-env' "G1 m23: a job-level default shell that turns the body into a no-op -> RED"
  m="$SANDBOX/mut.g1m25.yml"
  python3 - "$WF_REAL" "$m" <<'PYM'
import sys, yaml
d = yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
d["jobs"]["zz_replace"] = {"runs-on": "ubuntu-latest", "steps": [{"name": "apply", "run": "terraform apply -replace hcloud_server.inngest -auto-approve\n"}]}
yaml.dump(d, open(sys.argv[2], "w"), Dumper=getattr(yaml, "CSafeDumper", yaml.SafeDumper))
PYM
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need "$(static_viol "$m" m25)" 'VIOL:replace-job-unguarded' "G1 m25: a second job replacing the host with the space-separated -replace spelling -> RED"
  ghm="$SANDBOX/ghm"; assert_fixture_dir "$ghm"; mkdir -p "$ghm"; cp -r "$ROOT/.github/workflows" "$ghm/"; cp -r "$ROOT/.github/actions" "$ghm/"
  zz_wf() { printf 'name: zz\non: workflow_dispatch\njobs:\n  j:\n    runs-on: ubuntu-latest\n    env:\n      X: %s\n    steps:\n      - run: "true"\n' "$2" > "$ghm/workflows/$1"; } # <file> <expression>
  zz_wf zz-arm.yml '${{ secrets['\''doppler_token_inngest_arm'\''] }}'
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need_only "$(scan_viol "$ghm")" 'VIOL:arm-secret-readers' "G1 m19: a new workflow reading the arm secret (lowercase bracket spelling) -> RED"
  zz_wf zz-arm.yml '${{ secrets . DOPPLER_TOKEN_INNGEST_ARM }}'
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need_only "$(scan_viol "$ghm")" 'VIOL:arm-secret-readers' "G1 m19b: the arm secret read with spaces around the dot -> RED"
  zz_wf zz-arm.yml '${{ secrets.DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE }}'
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need_only "$(scan_viol "$ghm")" 'VIOL:write-token-readers' "G1 m19c: a second workflow reading the write token, after the compliant first -> RED"
  zz_wf zz-arm.yml '${{ toJSON( secrets ) }}'
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need_only "$(scan_viol "$ghm")" 'VIOL:dynamic-secrets' "G1 m19d: the whole secrets context with spaces inside toJSON( ) -> RED"
  zz_wf zz-arm.yml '${{ secrets[inputs.name] }}'
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need_only "$(scan_viol "$ghm")" 'VIOL:dynamic-secrets' "G1 m19e: an unquoted index into the secrets context -> RED"
  rm -f "$ghm/workflows/zz-arm.yml"
  zz_wf zz-flip.yml '${{ secrets.DOPPLER_TOKEN_INNGEST_FLIP_READ }}'
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need "$(scan_viol "$ghm")" 'VIOL:flip-read-secret-readers' "G1 m20: a new workflow reading the flip-read secret -> RED"
  zz_wf zz-flip.yml '${{ secrets['\''doppler_token_inngest_flip_read'\''] }}'
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need "$(scan_viol "$ghm")" 'VIOL:flip-read-secret-readers' "G1 d7: a new workflow reading it by the lowercase bracket spelling -> RED"
  rm -f "$ghm/workflows/zz-flip.yml"
  printf 'name: zz\non: workflow_dispatch\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - run: gh secret set DOPPLER_TOKEN_INNGEST_FLIP_READ --body "$X"\n' > "$ghm/workflows/zz-set.yml"
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need_only "$(scan_viol "$ghm")" 'VIOL:flip-read-secret-set' "G1 d7b: a workflow putting the repo secret back with gh secret set -> RED"
  printf 'name: zz\non: workflow_dispatch\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - run: |\n          gh secret set \\\n            DOPPLER_TOKEN_INNGEST_FLIP_READ --body "$X"\n' > "$ghm/workflows/zz-set.yml"
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need_only "$(scan_viol "$ghm")" 'VIOL:flip-read-secret-set' "G1 d7c: the same command wrapped over two lines -> RED"
  printf 'name: zz\non: workflow_dispatch\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - run: gh api -X PUT repos/o/r/actions/secrets/DOPPLER_TOKEN_INNGEST_FLIP_READ --input b.json\n' > "$ghm/workflows/zz-set.yml"
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need_only "$(scan_viol "$ghm")" 'VIOL:flip-read-secret-set' "G1 d7d: the same write through the REST API -> RED"
  rm -f "$ghm/workflows/zz-set.yml"
  printf 'name: zz\non: workflow_dispatch\njobs:\n  j:\n    runs-on: ubuntu-latest\n    env:\n      ALL: ${{ toJSON(secrets) }}\n    steps:\n      - run: "true"\n' > "$ghm/workflows/zz-dyn.yml"
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need "$(scan_viol "$ghm")" 'VIOL:dynamic-secrets' "G1 m26: a workflow handing the whole secrets context to a job -> RED"
  rm -f "$ghm/workflows/zz-dyn.yml"
  printf 'name: zz\non: workflow_dispatch\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - run: terraform apply -replace hcloud_server.inngest\n' > "$ghm/workflows/zz-repl.yml"
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need "$(scan_viol "$ghm")" 'VIOL:replace-elsewhere' "G1 m27: a host replace in a workflow file other than the guarded one -> RED"
  rm -rf "$ghm"

  echo "== Guard 3 mutants"
  mutate "$TF_REAL" g3m1 2 's/^  access *= *"read"/  access  = "read\/write"/'; m=$MUT;        need "$(tf_viol "$m" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:access-not-read' "G3 m1: access widened to read/write -> RED"
  m="$SANDBOX/mut.g3m3"; cp "$TF_REAL" "$m"; printf '\nresource "%s" "doppler_token_inngest_flip_read" {\n  repository  = "soleur"\n  secret_name = "%s"\n  plaintext_value = "x"\n}\n' github_actions_secret "$SECRET_NAME" >> "$m"; MUTANTS_RUN=$((MUTANTS_RUN + 1))
  need "$(tf_viol "$m" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:secret-name' "G3 m3: the retired repo secret re-added to the token file -> RED"
  d="$SANDBOX/drift.mut"; cp "$DRIFT_REAL" "$d"; printf '\n  doppler_service_token.inngest_flip_read\n' >> "$d"; MUTANTS_RUN=$((MUTANTS_RUN + 1))
  need "$(tf_viol "$TF_REAL" "$d" "$INVENTORY_REAL")" 'VIOL:in-drift-inventory' "G3 m4: token joins the token-drift map -> RED"
  need "$(tf_viol "$SANDBOX/does-not-exist.tf" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:tf-missing' "G3 m5: token file path typo -> RED, not vacuous"
  m="$SANDBOX/mut.g3m6"; cp "$TF_REAL" "$m"; printf '\nresource "doppler_service_token" "extra" {\n  access = "read/write"\n}\n' >> "$m"; MUTANTS_RUN=$((MUTANTS_RUN + 1))
  need "$(tf_viol "$m" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:access-count' "G3 m6: a second, read/write resource after the compliant first -> RED"
  mutate "$TF_REAL" g3m7 2 's/^  value *= *doppler_service_token\.inngest_flip_read\.key/  value     = doppler_service_token.inngest_cutover_write.key/'; m=$MUT; need "$(tf_viol "$m" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:output-not-own-key' "G3 m7: the output carries the read/write cutover key -> RED"
  mutate "$TF_REAL" g3m8 2 's/^  project *= *doppler_project\.inngest\.name/  project = "soleur-inngest"/'; m=$MUT; need "$(tf_viol "$m" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:project-ref' "G3 m8: project as a string literal -> RED"

  mutate "$TF_REAL" g3m16 1 '/^  sensitive *= *true$/d'; need_only "$(tf_viol "$MUT" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:output-not-sensitive' "G3 m16: sensitive removed from the output -> RED"
  m="$SANDBOX/mut.g3m17"; cp "$TF_REAL" "$m"; printf '\nlocals {\n  k = jsonencode(doppler_service_token.inngest_flip_read)\n}\n' >> "$m"; MUTANTS_RUN=$((MUTANTS_RUN + 1))
  need_only "$(tf_viol "$m" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:token-ref-count' "G3 m17: a second, whole-resource reference in the token file itself -> RED"

  mutate "$TF_REAL" g3m28 1 '/^  access  *= *"read"$/a\  provisioner "local-exec" { command = "echo ${self.key} > /tmp/ro" }'; need_only "$(tf_viol "$MUT" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:token-self-reference' "G3 m28: a provisioner publishing self.key from the token's own resource -> RED"

  # A copy of every .tf and .tf.json under apps/ and infra/, subdirectories included, so the recursive scans have
  # something to walk; `im` is the copy's web-platform root.
  imroot="$SANDBOX/infra.mut"; assert_fixture_dir "$imroot"; mkdir -p "$imroot"
  ( cd "$ROOT" && find apps infra \( -name node_modules -o -name .terraform \) -prune -o -type f \( -name '*.tf' -o -name '*.tf.json' \) -print0 \
      | xargs -0 cp --parents -t "$imroot" ) || { printf 'FAIL HARNESS: could not copy the Terraform tree\n' >&2; exit 1; }
  im="$imroot/apps/web-platform/infra"
  im_viol() { tf_viol "$im/inngest-flip-read-token.tf" "$DRIFT_REAL" "$INVENTORY_REAL" "$im" "$imroot"; }
  # im_row <relative-path> <code> <label>: stdin is the file's text; the row's violation must be the only one.
  im_row() {
    local p="$imroot/$1"; assert_fixture_dir "$imroot"; mkdir -p "$(dirname "$p")"; cat > "$p"
    MUTANTS_RUN=$((MUTANTS_RUN + 1))
    if [ -n "$2" ]; then need_only "$(im_viol)" "$2" "$3"; else need_empty "$(im_viol)" "$3"; fi
    rm -f "$p"
  }
  need_empty "$(im_viol)" "G3 harness: the copied Terraform tree is clean before any row edits it"
  printf 'resource "github_actions_secret" "dup" {\n  repository      = "soleur"\n  secret_name     = "%s"\n  plaintext_value = doppler_service_token.inngest_arm_write.key\n}\n' "$SECRET_NAME" > "$im/zz-dup.tf"
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); g="$(tf_viol "$im/inngest-flip-read-token.tf" "$DRIFT_REAL" "$INVENTORY_REAL" "$im" "$imroot")"
  need "$g" 'VIOL:secret-name-elsewhere' "G3 m9: another file publishing the same secret name -> RED"
  need "$g" 'VIOL:arm-key-elsewhere' "G3 m10: the arm key referenced in any file -> RED"
  rm -f "$im/zz-dup.tf"
  printf 'locals {\n  k = jsonencode(doppler_service_token.inngest_arm_write)\n}\n' > "$im/zz-dup.tf"
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need "$(tf_viol "$im/inngest-flip-read-token.tf" "$DRIFT_REAL" "$INVENTORY_REAL" "$im" "$imroot")" 'VIOL:arm-key-elsewhere' "G3 m14: the whole arm token resource referenced in any file -> RED"
  rm -f "$im/zz-dup.tf"
  im_row apps/web-platform/infra/zz-low.tf 'VIOL:secret-name-elsewhere' "G3 m18: the secret name published in lower case -> RED" <<'EOF'
resource "github_actions_secret" "low" {
  secret_name     = "doppler_token_inngest_flip_read"
  plaintext_value = "x"
}
EOF
  im_row apps/web-platform/infra/zz-ro.tf $'VIOL:token-ref-elsewhere\nVIOL:opener-published' "G3 m12: the key published by another file under another name -> RED" <<'EOF'
resource "github_actions_secret" "ro" {
  secret_name     = "INNGEST_RO"
  plaintext_value = doppler_service_token.inngest_flip_read.key
}
EOF
  im_row apps/web-platform/infra/zz-whole.tf 'VIOL:token-ref-elsewhere' "G3 m19: a whole-resource reference, jsonencode(...), in another file -> RED" <<'EOF'
locals {
  k = jsonencode(doppler_service_token.inngest_flip_read)
}
EOF
  im_row apps/web-platform/infra/zz-sub/main.tf 'VIOL:token-ref-elsewhere' "G3 m20: a .tf file in a subdirectory naming the token resource -> RED" <<'EOF'
locals {
  k = doppler_service_token.inngest_flip_read.key
}
EOF
  im_row apps/web-platform/infra/zz-j.tf.json 'VIOL:token-ref-elsewhere' "G3 m21: a .tf.json file naming it after a URL on the same line -> RED" <<'EOF'
{"locals": {"u": "https://example.test/x", "k": "${doppler_service_token.inngest_flip_read.key}"}}
EOF
  im_row apps/web-platform/infra/zz-url.tf 'VIOL:token-ref-elsewhere' "G3 m22: a .tf line naming it after a URL in a string -> RED" <<'EOF'
locals { m = { u = "https://example.test/x", k = doppler_service_token.inngest_flip_read.key } }
EOF
  im_row apps/web-platform/infra/zz-heredoc.tf 'VIOL:token-ref-elsewhere' "G3 m23: an interpolation inside a heredoc's own # line -> RED" <<'EOF'
locals {
  h = <<-T
    # ${doppler_service_token.inngest_flip_read.key}
  T
}
EOF
  im_row infra/zz-other/main.tf 'VIOL:output-name-refs' "G3 m24: another root reading outputs.inngest_flip_read_token from remote state -> RED" <<'EOF'
locals {
  k = data.terraform_remote_state.web.outputs.inngest_flip_read_token
}
EOF
  im_row apps/zz-other/infra/main.tf 'VIOL:output-name-refs' "G3 m25: another root reading outputs[\"inngest_flip_read_token\"] -> RED" <<'EOF'
locals {
  k = data.terraform_remote_state.web.outputs["inngest_flip_read_token"]
}
EOF
  im_row tools/zz/main.tf 'VIOL:output-name-refs' "G3 m26: a Terraform root outside apps/ and infra/ reading the output -> RED" <<'EOF'
locals {
  k = data.terraform_remote_state.web.outputs.inngest_flip_read_token
}
EOF
  im_row apps/web-platform/infra/zz-join.tf 'VIOL:token-ref-elsewhere' "G3 m29: a reference after a # inside a string -> RED" <<'EOF'
locals {
  k = join("#", ["x", doppler_service_token.inngest_flip_read.key])
}
EOF
  im_row apps/web-platform/infra/zz-format.tf 'VIOL:token-ref-elsewhere' "G3 m30: a reference after nested quotes and a URL on the same line -> RED" <<'EOF'
locals { m = { a = "${lookup(var.m, "a#b")}", k = format("https://example.test/%s", doppler_service_token.inngest_flip_read.key) } }
EOF
  im_row infra/zz-other/main.tf 'VIOL:secret-name-elsewhere' "G3 m31: another root publishing the retired secret name -> RED" <<'EOF'
resource "github_actions_secret" "ro" {
  secret_name     = "DOPPLER_TOKEN_INNGEST_FLIP_READ"
  plaintext_value = var.x
}
EOF
  im_row apps/web-platform/infra/zz-cw.tf 'VIOL:opener-published' "G3 m32: the cutover-write token published as a repo secret -> RED" <<'EOF'
resource "github_actions_secret" "cw" {
  secret_name     = "INNGEST_CW"
  plaintext_value = doppler_service_token.inngest_cutover_write.key
}
EOF
  im_row apps/web-platform/infra/zz-new.tf 'VIOL:opener-published' "G3 m33: a NEW token on the same project published as a repo secret -> RED" <<'EOF'
resource "doppler_service_token" "zz_new" {
  project = doppler_project.inngest.name
  config  = "prd"
  name    = "zz-new"
}
resource "github_actions_secret" "zz_new" {
  secret_name     = "INNGEST_NEW"
  plaintext_value = doppler_service_token.zz_new.key
}
EOF
  im_row apps/web-platform/infra/zz-luks.tf 'VIOL:opener-published' "G3 m34: the generated Redis disk passphrase published as a repo secret -> RED" <<'EOF'
resource "github_actions_secret" "luks" {
  secret_name     = "INNGEST_DISK"
  plaintext_value = random_password.inngest_redis_luks.result
}
EOF
  im_row apps/web-platform/infra/zz-one.tf 'VIOL:opener-published' "G3 m36: a one-line resource above the publishing block does not hide it -> RED" <<'EOF'
resource "terraform_data" "zz" {}
resource "github_actions_secret" "zz" {
  repository      = "soleur"
  secret_name     = "ZZ"
  plaintext_value = doppler_service_token.inngest_cutover_write.key
}
EOF
  im_row apps/web-platform/infra/zz-note.tf 'VIOL:opener-published' "G3 m39: a one-line resource with a trailing comment does not hide the next block -> RED" <<'EOF'
resource "terraform_data" "zz" {} # note
resource "github_actions_secret" "zz" {
  secret_name     = "ZZ"
  plaintext_value = doppler_service_token.inngest_cutover_write.key
}
EOF
  im_row apps/web-platform/infra/zz-brace.tf 'VIOL:opener-published' "G3 m40: an opening line whose comment ends in a brace is not a one-line block -> RED" <<'EOF'
resource "github_actions_secret" "zz" { # see {x}
  secret_name     = "ZZ"
  plaintext_value = doppler_service_token.inngest_cutover_write.key
}
EOF
  im_row apps/zz/.claude/main.tf 'VIOL:output-name-refs' "G3 m37: a Terraform root under a nested .claude folder is scanned -> RED" <<'EOF'
output "zz" {
  value = data.terraform_remote_state.web.outputs.inngest_flip_read_token
}
EOF
  cp "$im/inngest-arm-write-token.tf" "$SANDBOX/arm.keep"
  cat >> "$im/inngest-arm-write-token.tf" <<'EOF'

resource "doppler_service_token" "inngest_arm_write" {
  project = doppler_project.inngest.name
  config  = doppler_environment.inngest_prd.slug
  name    = "inngest-cutover-arm"
  access  = "read/write"
}

resource "github_actions_secret" "doppler_token_inngest_arm" {
  repository      = "soleur"
  secret_name     = "DOPPLER_TOKEN_INNGEST_ARM"
  plaintext_value = doppler_service_token.inngest_arm_write.key
}
EOF
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); need_only "$(im_viol)" $'VIOL:opener-published\nVIOL:arm-key-elsewhere' "G3 m38: both removed blocks back in the file they came from -> RED"
  cp "$SANDBOX/arm.keep" "$im/inngest-arm-write-token.tf"
  im_row infra/zz-other/zz-arm.tf 'VIOL:arm-key-elsewhere' "G3 m61: the token block alone, by its label, in another Terraform root -> RED" <<'EOF'
resource "doppler_service_token" "inngest_arm_write" {
  project = doppler_project.inngest.name
  config  = doppler_environment.inngest_prd.slug
  name    = "zz"
  access  = "read/write"
}
EOF
  im_row apps/web-platform/infra/zz-sub/zz-arm.tf.json 'VIOL:arm-key-elsewhere' "G3 m62: the token block alone, in a .tf.json file of a subfolder -> RED" <<'EOF'
{"resource":{"doppler_service_token":{"inngest_arm_write":{"project":"x"}}}}
EOF
  im_row apps/web-platform/infra/zz-arm.tf 'VIOL:arm-key-elsewhere' "G3 m63: a removed block that would forget the secret instead of destroying it -> RED" <<'EOF'
removed {
  from = github_actions_secret.doppler_token_inngest_arm
  lifecycle { destroy = false }
}
EOF
  im_row apps/web-platform/infra/zz-arm.tf 'VIOL:arm-key-elsewhere' "G3 m64: the secret name published under another label -> RED" <<'EOF'
resource "github_actions_secret" "zz" {
  secret_name     = "DOPPLER_TOKEN_INNGEST_ARM"
  plaintext_value = var.zz
}
EOF
  im_row apps/web-platform/infra/zz-arm.tf 'VIOL:arm-key-elsewhere' "G3 m65: the Doppler token name under another label -> RED" <<'EOF'
resource "doppler_service_token" "zz" {
  project = doppler_project.inngest.name
  config  = doppler_environment.inngest_prd.slug
  name    = "inngest-cutover-arm"
  access  = "read/write"
}
EOF
  im_row apps/web-platform/infra/zz-bin.tf 'VIOL:tf-scan-failed' "G3 m35: a .tf file the scan cannot read -> RED, not silently clean" < <(printf '\377\376 not utf-8\n')
  im_row apps/web-platform/infra/zz-prose.tf '' "G3 harness: comments naming the token, the output and the secret stay GREEN" <<'EOF'
# doppler_service_token.inngest_flip_read is read by the relay through inngest_flip_read_token,
  // never published as DOPPLER_TOKEN_INNGEST_FLIP_READ
locals { u = "https://example.test/x" }
EOF
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); mkdir -p "$SANDBOX/empty.tree"
  need "$(tf_viol "$TF_REAL" "$DRIFT_REAL" "$INVENTORY_REAL" "$SANDBOX/empty.tree" "$ROOT")" 'VIOL:tf-scan-empty' "G3 m27: an empty web-platform root beside a full tree -> RED, not vacuous"
  MUTANTS_RUN=$((MUTANTS_RUN + 1))
  need_only "$(tf_viol "$im/inngest-flip-read-token.tf" "$DRIFT_REAL" "$INVENTORY_REAL" "$im" "$im")" 'VIOL:tf-scan-empty' "G3 m27b: a tree that holds no other Terraform root -> RED, not vacuous"
  mutate "$TF_REAL" g3m11 1 '/^  access  *= *"read"$/a\  lifecycle { ignore_changes = [name] }'; need "$(tf_viol "$MUT" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:lifecycle' "G3 m11: a lifecycle/ignore_changes block -> RED"
  mutate "$TF_REAL" g3m13 2 's/^  name  *= *"inngest-ci-flip-read"/  name    = "inngest-boot"/'; need "$(tf_viol "$MUT" "$DRIFT_REAL" "$INVENTORY_REAL")" 'VIOL:token-name' "G3 m13: the token name colliding with an existing token -> RED"
  # permitted spellings must stay GREEN
  m="$SANDBOX/ok.g3a"; sed 's/access *= *"read"/access   =\n    "read"/' "$TF_REAL" > "$m"
  if [ -z "$(tf_viol "$m" "$DRIFT_REAL" "$INVENTORY_REAL")" ]; then pass "G3 harness: access split across lines stays GREEN"; else fail "G3 harness: access split across lines went RED"; fi
  m="$SANDBOX/ok.g3b"; { cat "$TF_REAL"; printf '# read/write is NOT the access of this token\n'; } > "$m"
  if [ -z "$(tf_viol "$m" "$DRIFT_REAL" "$INVENTORY_REAL")" ]; then pass "G3 harness: a trailing comment saying read/write stays GREEN"; else fail "G3 harness: a comment containing read/write went RED"; fi
else
  fail "mutants skipped: the unmutated control is not clean (fix the control first)"
fi

TOTAL=$((passes + fails))
printf '\n== %d passed, %d failed (%d assertions, %d stubbed executions in the control, %d mutants)\n' "$passes" "$fails" "$TOTAL" "$CONTROL_ROWS" "$MUTANTS_RUN"
# Anti-vacuity floors, reported with printf + exit so a neutered pass()/fail() cannot hide them.
# Measured 2026-12-26 (#12158 revoke PR). Raise both in the edit that adds a row.
MIN_ASSERTIONS=128
if [ "$passes" -lt "$MIN_ASSERTIONS" ]; then
  printf 'FAIL: assertion floor: only %d assertions passed, floor %d\n' "$passes" "$MIN_ASSERTIONS" >&2
  exit 1
fi
MIN_MUTANTS=118
if [ "$fails" -eq 0 ] && [ "$MUTANTS_RUN" -lt "$MIN_MUTANTS" ]; then
  printf 'FAIL: assertion floor: only %d mutants ran, floor %d\n' "$MUTANTS_RUN" "$MIN_MUTANTS" >&2
  exit 1
fi
MIN_CONTROL_ROWS=19
if [ "$fails" -eq 0 ] && [ "$CONTROL_ROWS" -lt "$MIN_CONTROL_ROWS" ]; then
  printf 'FAIL: assertion floor: only %d control executions, floor %d\n' "$CONTROL_ROWS" "$MIN_CONTROL_ROWS" >&2
  exit 1
fi
if [ "${#FAILURES[@]}" -ne "$fails" ]; then printf 'FAIL INSTRUMENT: fail() ledger (%d) disagrees with the counter (%d)\n' "${#FAILURES[@]}" "$fails" >&2; exit 1; fi
[ "$fails" -eq 0 ]
