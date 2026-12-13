#!/usr/bin/env bash
# Guard 1 of #13199 P3 (PR #14068): the git-data root-key state endpoint notice. Runbook:
# knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md.
#
# PROPERTY. Every run of apply-git-data-root-key.yml whose init succeeds prints the endpoint host
# Terraform configured (`::notice::git_data_root_state_endpoint=<host>`), or a warning that it could
# not be read (`::warning::git_data_root_state_endpoint_unreadable`), and the notice never fails the
# step. A failing init is never masked. The workflow holds no account literal and no R2 host.
#
# HOW. The `run:` body of the step named exactly `Terraform init (root-key root, readonly lock)` is
# extracted with PyYAML (the git-data-root-key.test.sh technique) and executed under the runner's
# shell (`bash --noprofile --norc -eo pipefail`) in a scratch dir, with `env -i` and a PATH holding
# only a stub `terraform` (which, on `init`, writes a fixture `.terraform/terraform.tfstate`) and a
# tool dir holding `jq` (real, a failing stub, or absent, per row).
#
# FIXTURES ARE SYNTHESIZED. The 32-hex ids and the R2 host are built at run time from pieces: this
# file names `-backend-config`, so it is in the r2-legacy-endpoint-shrink census's opener class and
# must never hold a literal host or a literal 32-hex id.
#
# MUTATION MATRIX (Guard 1 rows; each mutant applied to a sandbox copy of the workflow, pointed at
# with GD_STATE_ACCOUNT_WORKFLOW, must make this suite exit 1):
#   1  notice removed / key renamed / scheme kept           C.notice-*
#   2  backend file or key absent; warning removed; exit≠0  C.absent-*, C.nokey-*
#   3  extraction empty or two bodies; floorless results    X.*, S.floor
#   4  malformed JSON; jq exits 5                           C.malformed-*, C.jq5-*
#   5  jq absent from PATH                                  C.nojq-*
#   6  notice moved above terraform init                    C.notice-*
#   7  init fails and the notice masks its exit             C.initfail-*
#   8  endpoints.s3 "" or null (and a scheme-only value)    C.empty-*, C.null-*, C.schemeonly-*
#   9  32-hex id or R2 host text anywhere in the workflow   F.*
#  10  `if:`, a new env key or `${{ inputs.` on the step    K.*
#  11  a canary credential beside endpoints.s3              C.notice-no-canary
#  12  host-shape regex weakened to -n (newline/space pass)  C.inject-*, C.space-*
#  13  path strip removed (trailing slash kept)              C.slash-host
#  14  a count helper that always answers 1 or 0            SELFTEST.count-*
#
# Auto-discovered by scripts/test-all.sh (`plugins/soleur/test/*.test.sh`).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${GD_STATE_ACCOUNT_REPO_ROOT:-$(cd "$SCRIPT_DIR/../../.." && pwd)}"
WF="${GD_STATE_ACCOUNT_WORKFLOW:-${REPO_ROOT}/.github/workflows/apply-git-data-root-key.yml}"
SELF="${BASH_SOURCE[0]}"
STEP_NAME='Terraform init (root-key root, readonly lock)'

# Owning trap installed BEFORE test-helpers.sh is sourced, so the helper composes its sandbox
# cleanup over it instead of being replaced by it (#8659).
WORK="$(mktemp -d -t gdstateacct.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
case "$WORK" in /?*) : ;; *) echo "FATAL: mktemp returned a non-absolute path" >&2; exit 2 ;; esac
trap 'rm -rf "$WORK"' EXIT

# shellcheck source=/dev/null
source "$REPO_ROOT/plugins/soleur/test/test-helpers.sh"
set +e

pass() { PASS=$((PASS + 1)); echo "  ok   $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; return 0; }

echo "=== git-data-root-key state account (Guard 1, #13199 P3) ==="

# ── 0. INSTRUMENT SELF-TEST ────────────────────────────────────────────────────────────────
# Each verdict helper must move its own counter by exactly one; reported directly, never through
# the helpers under test.
_st_p=$PASS; _st_f=$FAIL
pass "SELFTEST pass helper" >/dev/null
fail "SELFTEST fail helper" >/dev/null
if [[ "$PASS" -ne $((_st_p + 1)) || "$FAIL" -ne $((_st_f + 1)) ]]; then
  printf 'FATAL: instrument self-test: pass()/fail() did not each move their counter by one\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

# ── synthesized fixture values (never literal in this file) ─────────────────────────────────
_hex16="$(printf '%x' 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15)"
SYN32="${_hex16}${_hex16}"
SYN32B="$(printf '%s' "$SYN32" | rev)"
_r2=r2; _cf=cloudflarestorage
R2_SUFFIX="${_r2}.${_cf}.com"
HOST_A="${SYN32}.${R2_SUFFIX}"
HOST_B="${SYN32B}.${R2_SUFFIX}"
CANARY="fixture-credential-canary-${SYN32B:0:12}"
NOTICE_KEY='::notice::git_data_root_state_endpoint='
WARN_TOKEN='::warning::git_data_root_state_endpoint_unreadable'

count_exact() {  # <text> <line> -> number of lines equal to <line>
  _CE_LINE="$2" awk '$0 == ENVIRON["_CE_LINE"] { n++ } END { print n + 0 }' <<<"$1"
}
count_prefix() {  # <text> <prefix> -> number of lines starting with <prefix>
  _CP_PRE="$2" awk 'index($0, ENVIRON["_CP_PRE"]) == 1 { n++ } END { print n + 0 }' <<<"$1"
}
count_warn() {  # <text> -> lines that are the warning token, alone or followed by a space
  _CW_TOK="$WARN_TOKEN" awk '$0 == ENVIRON["_CW_TOK"] || index($0, ENVIRON["_CW_TOK"] " ") == 1 { n++ } END { print n + 0 }' <<<"$1"
}

# Each count helper is calibrated on a known-positive and a known-negative input, reported directly.
_ct_text=$'abc\nabc def\nxyz\n'"$WARN_TOKEN"$'\n'"$WARN_TOKEN extra"$'\n'"${WARN_TOKEN}x"
if [[ "$(count_exact "$_ct_text" abc)" == 1 && "$(count_exact "$_ct_text" ab)" == 0 \
   && "$(count_prefix "$_ct_text" abc)" == 2 && "$(count_prefix "$_ct_text" q)" == 0 \
   && "$(count_warn "$_ct_text")" == 2 && "$(count_warn $'abc\nxyz')" == 0 ]]; then
  PASS=$((PASS + 1)); echo "  ok   SELFTEST.count-helpers: count_exact, count_prefix and count_warn discriminate"
else
  printf 'FATAL: instrument self-test: a count helper does not discriminate\n' >&2
  exit 1
fi

# ── PRE: tools. A missing tool FAILS, never skips; the floor below then trips as well. ──────
TOOLS_OK=1
for t in python3 jq rev awk; do
  if ! command -v "$t" >/dev/null 2>&1; then TOOLS_OK=0; fi
done
if [[ "$TOOLS_OK" -eq 1 ]] && python3 -c 'import yaml' 2>/dev/null; then
  pass "PRE.tools: python3 + PyYAML + jq available"
else
  TOOLS_OK=0
  fail "PRE.tools: python3 with PyYAML, jq, rev and awk are required; the rows below cannot run and must not read as green"
fi
if [[ -f "$WF" ]]; then pass "PRE.workflow present"; else TOOLS_OK=0; fail "PRE.workflow missing: $WF"; fi

# ── S. the floor is fixed in this file's own source (row 3) ───────────────────────────────────
_floor_calls="$(awk '/^print_results [0-9]+$/ { n++ } END { print n + 0 }' "$SELF")"
_bare_calls="$(awk '/^[[:space:]]*print_results[[:space:]]*$/ { n++ } END { print n + 0 }' "$SELF")"
if [[ "$_floor_calls" == 1 && "$_bare_calls" == 0 ]]; then
  pass "S.floor: exactly one print_results call, carrying a numeric floor"
else
  fail "S.floor: print_results must be called once with a numeric floor (floored=$_floor_calls, bare=$_bare_calls)"
fi

if [[ "$TOOLS_OK" -eq 1 ]]; then
  BASH_BIN="$(command -v bash)"
  ENV_BIN="$(command -v env)"
  JQ_BIN="$(command -v jq)"
  MKDIR_BIN="$(command -v mkdir)"
  CP_BIN="$(command -v cp)"
  BODY="$WORK/init.sh"

  # ── X. extraction (row 3) and K. step keys (row 10) and F. whole-file scan (row 9) ──────
  FACTS="$(python3 - "$WF" "$STEP_NAME" "$BODY" "$_cf" <<'PY' 2>&1
import json, re, sys, yaml
wf_path, name, out, cf = sys.argv[1:5]
raw = open(wf_path).read()
doc = yaml.safe_load(raw) or {}
hits = [s for j in (doc.get("jobs") or {}).values() for s in (j.get("steps") or []) if s.get("name") == name]
print("COUNT=%d" % len(hits))
if len(hits) == 1:
    s = hits[0]
    body = str(s.get("run") or "")
    open(out, "w").write(body)
    print("BODY_LEN=%d" % len(body.strip()))
    print("KEYS=%s" % ",".join(sorted(s.keys())))
    env = s.get("env") or {}
    print("ENV_KEYS=%s" % (",".join(sorted(env.keys())) if isinstance(env, dict) else "!non-mapping"))
    print("INPUTS_REF=%d" % len(re.findall(r"\$\{\{[^}]*\binputs\.", json.dumps(s))))
print("HEX32=%d" % len(re.findall(r"(?:^|[^0-9a-fA-F])[0-9a-fA-F]{32}(?=[^0-9a-fA-F]|$)", raw, re.M)))
print("R2HOST=%d" % len(re.findall(r"r2\." + re.escape(cf), raw, re.I)))
PY
)"
  fact() { awk -v k="$1=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit }' <<<"$FACTS"; }

  if [[ "$(fact COUNT)" == 1 ]]; then pass "X.one-body: exactly one step named '$STEP_NAME'"
  else fail "X.one-body: expected exactly one step named '$STEP_NAME', got '$(fact COUNT)'" "$FACTS"; fi
  if [[ -s "$BODY" && "$(fact BODY_LEN)" -gt 0 ]]; then pass "X.non-empty: the extracted run: body is non-empty"
  else fail "X.non-empty: the extracted run: body is empty or was not written"; fi
  if [[ -s "$BODY" ]] && grep -qE '(^|[[:space:]])terraform init( |$)' "$BODY"; then
    pass "X.is-init: the extracted body runs terraform init"
  else
    fail "X.is-init: the extracted body does not run terraform init"
  fi
  if [[ "$(fact KEYS)" == "env,name,run,working-directory" ]]; then pass "K.keys: step keys are exactly name, working-directory, env, run"
  else fail "K.keys: step keys changed: '$(fact KEYS)' (no if:, no new key)"; fi
  if [[ "$(fact ENV_KEYS)" == "STATE_BUCKET" ]]; then pass "K.env: the step env holds STATE_BUCKET only"
  else fail "K.env: the step env changed: '$(fact ENV_KEYS)'"; fi
  if [[ "$(fact INPUTS_REF)" == 0 ]]; then pass "K.inputs: the step names no \${{ inputs.* }} expression"
  else fail "K.inputs: the step interpolates an inputs.* expression"; fi
  if [[ "$(fact HEX32)" == 0 ]]; then pass "F.hex32: no bounded 32-hex id anywhere in the workflow"
  else fail "F.hex32: the workflow holds $(fact HEX32) bounded 32-hex id(s)"; fi
  if [[ "$(fact R2HOST)" == 0 ]]; then pass "F.r2host: no R2 host text anywhere in the workflow"
  else fail "F.r2host: the workflow holds $(fact R2HOST) R2 host mention(s)"; fi

  # ── C. the body, executed ─────────────────────────────────────────────────────────────────
  # write_fixture <case-dir> <endpoint-json-value|ABSENT_KEY|MALFORMED>
  write_fixture() {
    local d="$1" v="$2"
    assert_fixture_dir "$d"
    case "$v" in
      MALFORMED) printf '{"version": 3, "backend": {"type": "s3", "config": {"endpoints": ' >"$d/fixture.json" ;;
      ABSENT_KEY)
        jq -n --arg c "$CANARY" \
          '{version: 3, backend: {type: "s3", config: {bucket: "fixture-bucket", key: "fixture/terraform.tfstate",
            region: "auto", access_key: $c, secret_key: $c, endpoints: {iam: null}}}}' >"$d/fixture.json" ;;
      *)
        jq -n --arg c "$CANARY" --argjson ep "$v" \
          '{version: 3, backend: {type: "s3", config: {bucket: "fixture-bucket", key: "fixture/terraform.tfstate",
            region: "auto", access_key: $c, secret_key: $c, token: $c, endpoints: {s3: $ep, sts: null}}}}' >"$d/fixture.json" ;;
    esac
  }

  # run_case <case> <fixture: json-value|ABSENT_KEY|MALFORMED|NOFILE> <jq: real|exit5|absent> <init-rc>
  # Sets OUT and RC; the stub terraform logs its argv to <case>/tf.log.
  run_case() {
    local name="$1" fx="$2" jqmode="$3" initrc="$4"
    local d="$WORK/case-$name"
    assert_fixture_dir "$d"
    "$MKDIR_BIN" -p "$d/bin" "$d/tools" "$d/wd"
    local fixture_path=""
    if [[ "$fx" != NOFILE ]]; then write_fixture "$d" "$fx"; fixture_path="$d/fixture.json"; fi
    {
      printf '#!%s\n' "$BASH_BIN"
      cat <<'STUB'
printf '%s\n' "$*" >>"$TF_STUB_LOG"
if [[ "${1:-}" == init ]]; then
  if [[ -n "${TF_STUB_FIXTURE:-}" ]]; then
    "$TF_STUB_MKDIR" -p "$PWD/.terraform"
    "$TF_STUB_CP" "$TF_STUB_FIXTURE" "$PWD/.terraform/terraform.tfstate"
  fi
  exit "${TF_STUB_INIT_RC:-0}"
fi
exit 0
STUB
    } >"$d/bin/terraform"
    chmod +x "$d/bin/terraform"
    case "$jqmode" in
      real) ln -s "$JQ_BIN" "$d/tools/jq" ;;
      exit5) { printf '#!%s\n' "$BASH_BIN"; echo 'exit 5'; } >"$d/tools/jq"; chmod +x "$d/tools/jq" ;;
      absent) : ;;
    esac
    RC=0
    OUT="$(cd "$d/wd" && "$ENV_BIN" -i PATH="$d/bin:$d/tools" STATE_BUCKET=fixture-bucket \
      TF_STUB_LOG="$d/tf.log" TF_STUB_FIXTURE="$fixture_path" TF_STUB_INIT_RC="$initrc" \
      TF_STUB_MKDIR="$MKDIR_BIN" TF_STUB_CP="$CP_BIN" \
      "$BASH_BIN" --noprofile --norc -eo pipefail "$BODY" 2>&1)" || RC=$?
    TFLOG="$(cat "$d/tf.log" 2>/dev/null)"
  }

  # Assertions shared by every row whose init succeeds and whose endpoint is unreadable.
  expect_warning() {  # <case>
    if [[ "$RC" -eq 0 ]]; then pass "C.$1-exit0: the step exits 0"
    else fail "C.$1-exit0: the step exited $RC" "$OUT"; fi
    if [[ "$(count_warn "$OUT")" == 1 ]]; then pass "C.$1-warning: exactly one $WARN_TOKEN line"
    else fail "C.$1-warning: expected exactly one $WARN_TOKEN line" "$OUT"; fi
    if [[ "$(count_prefix "$OUT" "$NOTICE_KEY")" == 0 ]]; then pass "C.$1-no-notice: no endpoint notice, empty or otherwise"
    else fail "C.$1-no-notice: an endpoint notice printed although the endpoint is unreadable" "$OUT"; fi
  }

  # Rows 1, 6, 11: a readable https endpoint, with canary credentials beside it.
  run_case notice "\"https://$HOST_A\"" real 0
  if [[ "$RC" -eq 0 ]]; then pass "C.notice-exit0: the step exits 0"; else fail "C.notice-exit0: the step exited $RC" "$OUT"; fi
  if [[ "$(count_exact "$OUT" "${NOTICE_KEY}${HOST_A}")" == 1 ]]; then
    pass "C.notice-host: exactly one notice with the scheme-stripped host"
  else
    fail "C.notice-host: expected exactly one '${NOTICE_KEY}<synth32>.<r2 host>' line" "$OUT"
  fi
  if [[ "$(count_prefix "$OUT" "$NOTICE_KEY")" == 1 ]]; then pass "C.notice-single: one endpoint notice line in all"
  else fail "C.notice-single: expected one endpoint notice line in all" "$OUT"; fi
  if [[ "$(count_warn "$OUT")" == 0 ]]; then pass "C.notice-no-warning: no unreadable warning on a readable endpoint"
  else fail "C.notice-no-warning: the unreadable warning printed on a readable endpoint" "$OUT"; fi
  if [[ "$OUT" != *"$CANARY"* ]]; then pass "C.notice-no-canary: no other backend config field reaches the output"
  else fail "C.notice-no-canary: a credential field from the backend file reached the output" "$OUT"; fi
  if [[ "$(count_exact "$OUT" '::notice::git_data_root_state_bucket=fixture-bucket')" == 1 ]]; then
    pass "C.notice-bucket: the existing bucket notice is unchanged"
  else
    fail "C.notice-bucket: the bucket notice is gone or changed" "$OUT"
  fi
  if [[ "$(count_prefix "$TFLOG" 'init ')" == 1 ]]; then pass "C.notice-init-ran: the stub saw exactly one terraform init"
  else fail "C.notice-init-ran: the stub did not see exactly one terraform init" "$TFLOG"; fi

  # Row 1: a bare host (no scheme), a different synthesized id, so the value is read, not fixed.
  run_case bare "\"$HOST_B\"" real 0
  if [[ "$RC" -eq 0 && "$(count_exact "$OUT" "${NOTICE_KEY}${HOST_B}")" == 1 ]]; then
    pass "C.bare-host: a scheme-less endpoint prints as-is"
  else
    fail "C.bare-host: expected exactly one notice for the scheme-less endpoint, rc 0 (rc=$RC)" "$OUT"
  fi

  # Row 2: no backend file; the key missing.
  run_case absent NOFILE real 0;        expect_warning absent
  run_case nokey ABSENT_KEY real 0;     expect_warning nokey
  if [[ "$OUT" != *"$CANARY"* ]]; then pass "C.nokey-no-canary: the warning path prints no backend field"
  else fail "C.nokey-no-canary: a credential field reached the output on the warning path" "$OUT"; fi

  # Row 4: malformed JSON; jq exits 5.
  run_case malformed MALFORMED real 0;  expect_warning malformed
  run_case jq5 "\"https://$HOST_A\"" exit5 0; expect_warning jq5

  # Row 5: jq absent. The instrument check proves the case's own PATH really has no jq.
  run_case nojq "\"https://$HOST_A\"" absent 0; expect_warning nojq
  if "$ENV_BIN" -i PATH="$WORK/case-nojq/bin:$WORK/case-nojq/tools" "$BASH_BIN" --noprofile --norc -c 'command -v jq' >/dev/null 2>&1; then
    fail "C.nojq-instrument: jq resolves on the row's sealed PATH; row 5 was not measured"
  else
    pass "C.nojq-instrument: jq does not resolve on the row's sealed PATH"
  fi

  # Row 7: init writes the file, then fails. The step must fail and print no endpoint line.
  run_case initfail "\"https://$HOST_A\"" real 1
  if [[ "$RC" -ne 0 ]]; then pass "C.initfail-exit: a failing terraform init still fails the step"
  else fail "C.initfail-exit: the step exited 0 although terraform init failed" "$OUT"; fi
  if [[ "$OUT" != *git_data_root_state_endpoint* ]]; then pass "C.initfail-silent: no endpoint notice or warning after a failed init"
  else fail "C.initfail-silent: an endpoint line printed after a failed init" "$OUT"; fi

  # Row 12: values that are not a host must never print as one (a newline would smuggle a second
  # workflow command). Row 13: a trailing path is stripped.
  run_case inject "\"https://$HOST_A\\n::error::x\"" real 0; expect_warning inject
  if [[ "$(count_prefix "$OUT" '::error::')" == 0 ]]; then pass "C.inject-no-command: no smuggled workflow command line"
  else fail "C.inject-no-command: a second workflow command reached the output" "$OUT"; fi
  run_case space '"https://bad host"' real 0; expect_warning space
  run_case slash "\"https://$HOST_A/\"" real 0
  if [[ "$RC" -eq 0 && "$(count_exact "$OUT" "${NOTICE_KEY}${HOST_A}")" == 1 ]]; then
    pass "C.slash-host: a trailing slash is stripped from the notice host"
  else
    fail "C.slash-host: expected exactly one notice for the host without its trailing slash (rc=$RC)" "$OUT"
  fi

  # Row 8: empty string, null, and a scheme with no host.
  run_case empty '""' real 0;           expect_warning empty
  run_case null 'null' real 0;          expect_warning null
  run_case schemeonly '"https://"' real 0; expect_warning schemeonly
fi

print_results 56
