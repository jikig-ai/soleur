#!/usr/bin/env bash
# Tests for apps/web-platform/infra/scripts/host-image-coherence-preflight.sh — the
# LOAD-BEARING coherence preflight (AC10b, spec-flow P1-2/P1-4). Drives the script
# through its test seams (HOST_SCRIPTS_SEED_DIR + HOST_SCRIPTS_WANT_HASH) so a
# mismatching-digest scenario asserts a non-zero exit WITHOUT any prod write /
# docker / network. Synthesized fixtures only (cq-test-fixtures-synthesized-only).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PREFLIGHT="$REPO_ROOT/apps/web-platform/infra/scripts/host-image-coherence-preflight.sh"
pass=0; fail=0
VALID_DIGEST="sha256:$(printf 'a%.0s' {1..64})"
VALID_PINNED="ghcr.io/jikig-ai/soleur-web-platform@${VALID_DIGEST}"

_report() {
  local label="$1" status="$2" detail="${3:-}"
  if [[ "$status" == "ok" ]]; then
    pass=$((pass + 1)); echo "[ok] $label"
  else
    fail=$((fail + 1)); echo "[FAIL] $label $detail" >&2
  fi
}

if [[ ! -f "$PREFLIGHT" ]]; then
  echo "ERROR: $PREFLIGHT does not exist — RED phase expected this." >&2
  exit 1
fi

# A synthesized "baked host-scripts" seed dir + its BOOT-IDENTICAL recomputed hash
# (same pipeline as the `GOT=$(cd "$SEED"` line in cloud-init.yml and the script
# under test).
make_seed() {
  local d; d="$(mktemp -d)"
  printf 'ci-deploy stub\n' > "$d/ci-deploy.sh"
  printf 'bootstrap stub\n' > "$d/soleur-host-bootstrap.sh"
  printf 'hooks tmpl stub\n' > "$d/hooks.json.tmpl"
  echo "$d"
}
seed_hash() {
  ( cd "$1" && find . -type f -exec sha256sum {} + | awk '{print $1}' | LC_ALL=C sort | tr -d '\n' | sha256sum | awk '{print $1}' )
}

SEED="$(make_seed)"
MATCH_HASH="$(seed_hash "$SEED")"
# A different-but-well-formed 64-hex hash (drift/mismatch).
MISMATCH_HASH="$(printf 'deadbeef%.0s' {1..8})"
# T8 fixtures: an empty INFRA_DIR and a strict stub `terraform`. The stub is a child
# process, so the hash and log paths are baked into its body here; it logs argv, stdin
# and $PWD, and exits 64 unless asked exactly `console -input=false` for
# local.host_scripts_content_hash.
STUB_DIR="$(mktemp -d)"
EMPTY_INFRA="$(mktemp -d)"
trap 'rm -rf "$SEED" "$STUB_DIR" "$EMPTY_INFRA"' EXIT
{
  printf '#!/usr/bin/env bash\n'
  printf 'HASH=%q\nLOG_DIR=%q\n' "$MATCH_HASH" "$STUB_DIR"
  cat <<'STUB'
printf '%s\n' "$*" > "$LOG_DIR/argv.log"
in="$(cat)"
printf '%s\n' "$in" > "$LOG_DIR/stdin.log"
printf '%s' "$PWD" > "$LOG_DIR/pwd.log"
[[ "$#" -eq 2 && "$1" == "console" && "$2" == "-input=false" ]] || exit 64
[[ "$in" == "local.host_scripts_content_hash" ]] || exit 64
printf '"%s"\n' "$HASH"
STUB
} > "$STUB_DIR/terraform"
chmod +x "$STUB_DIR/terraform"

# T1: coherent digest (WANT == recomputed GOT) → exit 0.
t_coherent_passes() {
  if PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" \
      bash "$PREFLIGHT" >/dev/null 2>&1; then
    _report "T1 coherent digest (GOT==WANT) exits 0" ok
  else
    _report "T1 coherent digest (GOT==WANT) exits 0" fail "expected exit 0"
  fi
}

# T2 (core AC10b): mismatching applied hash → non-zero exit BEFORE any -replace.
# Assert the DISCRIMINATING reason (COHERENCE MISMATCH), not just rc≠0 — otherwise
# the test stays green if the script exits non-zero for an unrelated reason (e.g.
# format-validation firing first), masking a regression in the load-bearing check.
t_mismatch_aborts() {
  local rc=0 err
  err=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$MISMATCH_HASH" \
    bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  if [[ "$rc" -ne 0 && "$err" == *"COHERENCE MISMATCH"* ]]; then
    _report "T2 hash mismatch aborts on COHERENCE MISMATCH (the durable :latest fix, pre-destruction)" ok
  else
    _report "T2 hash mismatch aborts on COHERENCE MISMATCH" fail "rc=$rc err='$err'"
  fi
}

# T3: malformed PINNED (a bare tag, no @digest) → non-zero, on the digest-shape reason.
t_bare_tag_aborts() {
  local rc=0 err
  err=$(PINNED="ghcr.io/jikig-ai/soleur-web-platform:latest" HOST_SCRIPTS_SEED_DIR="$SEED" \
    HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  if [[ "$rc" -ne 0 && "$err" == *"immutable digest ref"* ]]; then
    _report "T3 bare tag (no @sha256 digest) aborts on 'immutable digest ref'" ok
  else
    _report "T3 bare tag aborts on 'immutable digest ref'" fail "rc=$rc err='$err'"
  fi
}

# T4: malformed digest hex (not 64 hex) → non-zero, on the hex-shape reason.
t_bad_digest_hex_aborts() {
  local rc=0 err
  err=$(PINNED="ghcr.io/jikig-ai/soleur-web-platform@sha256:notahex" HOST_SCRIPTS_SEED_DIR="$SEED" \
    HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  if [[ "$rc" -ne 0 && "$err" == *"refusing to proceed"* ]]; then
    _report "T4 malformed digest hex aborts on 'refusing to proceed'" ok
  else
    _report "T4 malformed digest hex aborts on 'refusing to proceed'" fail "rc=$rc err='$err'"
  fi
}

# T5: malformed WANT hash (terraform-console-failure shape) → non-zero, on the WANT reason.
t_bad_want_aborts() {
  local rc=0 err
  err=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="not-a-hash" \
    bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  if [[ "$rc" -ne 0 && "$err" == *"applied hash WANT"* ]]; then
    _report "T5 malformed applied-hash WANT aborts on 'applied hash WANT'" ok
  else
    _report "T5 malformed applied-hash WANT aborts on 'applied hash WANT'" fail "rc=$rc err='$err'"
  fi
}

# T6: missing PINNED → non-zero (required input), on the ':?' required-var reason.
t_missing_pinned_aborts() {
  local rc=0 err
  err=$(HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" \
    bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  if [[ "$rc" -ne 0 && "$err" == *"is required"* ]]; then
    _report "T6 missing PINNED aborts on 'is required'" ok
  else
    _report "T6 missing PINNED aborts on 'is required'" fail "rc=$rc err='$err'"
  fi
}

# T7: every image boots against the tree hash. Line-exact, not substring (review of #13708).
#  - server.tf: user_data renders cloud-init.yml through one fixed templatefile() call whose
#    argument is exactly `host_scripts_content_hash = local.host_scripts_content_hash`; the local
#    is exactly the three-line tree hash; the file list it hashes is string literals only; no
#    image-keyed exception identifiers remain.
#  - cloud-init.yml: `STAGE=verify`, the boot-identical recompute and the compare are three
#    adjacent lines; SEED, GOT and the rendered hash are each assigned once; HOST_SCRIPTS_HASH is touched
#    by its assignment and the compare only.
# Contract limits (not guarded here): a second .tf file rendering cloud-init.yml, and shell
# control flow wrapped around the adjacent block from outside it. Tracked in #13737.
t_boot_hash_is_tree_hash() {
  local detail rc=0
  detail=$(python3 - "$REPO_ROOT" 2>&1 <<'PY'
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
failures = []

def check(name, condition):
    if not condition:
        failures.append(name)

# Instrument self-test: check() must record a failure, or every verdict below is vacuous.
check("self-test", False)
if failures != ["self-test"]:
    print("instrument self-test: check() did not record a failure")
    sys.exit(2)
failures.clear()

def code_lines(path):
    return [l.strip() for l in (root / path).read_text().splitlines()]

def is_comment(line):
    return line.startswith("#") or line.startswith("//")

def exact(lines, want):
    return [i for i, l in enumerate(lines) if l == want]

server = code_lines("apps/web-platform/infra/server.tf")
code = [l for l in server if not is_comment(l)]
check("templatefile arg is exactly `host_scripts_content_hash = local.host_scripts_content_hash`",
      len([l for l in code if re.fullmatch(r"host_scripts_content_hash\s*=\s*local\.host_scripts_content_hash", l)]) == 1)
check("host_scripts_content_hash appears on exactly 2 code lines (definition + templatefile arg)",
      len([l for l in code if "host_scripts_content_hash" in l]) == 2)
d = exact(server, 'host_scripts_content_hash = sha256(join("", sort([')
check("tree-hash definition is the exact three-line form",
      len(d) == 1 and server[d[0] + 1:d[0] + 3] == [
          'for f in local.host_script_files : filesha256("${path.module}/${f}")', '])))'])
check("user_data renders cloud-init.yml through the one fixed templatefile() call",
      len(exact(server, 'user_data = base64gzip(templatefile("${path.module}/cloud-init.yml", {')) == 1
      and len([l for l in code if "templatefile(" in l and "cloud-init.yml" in l]) == 1)
lst = exact(server, "host_script_files = [")
items_ok = len(lst) == 1
if items_ok:
    i = lst[0] + 1
    while i < len(server) and server[i] != "]":
        l = server[i]
        if l and not is_comment(l) and not re.fullmatch(r'"[A-Za-z0-9@._/-]+",?(\s+#.*)?', l):
            items_ok = False
        i += 1
    items_ok = items_ok and i < len(server)
check("host_script_files is a literal list of file names", items_ok)
for ident in ("host_scripts_boot_hash", "zot_bridge_recovery"):
    check(f"identifier {ident} absent from server.tf", not any(ident in l for l in server))

ci = code_lines("apps/web-platform/infra/cloud-init.yml")
assign = exact(ci, "HOST_SCRIPTS_HASH='${host_scripts_content_hash}'")
got = exact(ci, "GOT=$(cd \"$SEED\" && find . -type f -exec sha256sum {} + | awk '{print $1}' | LC_ALL=C sort | tr -d '\\n' | sha256sum | awk '{print $1}')")
cmp = exact(ci, '[ "$GOT" = "$HOST_SCRIPTS_HASH" ] || exit 1')
for label, hits in (("rendered-hash assignment", assign), ("recompute", got), ("compare", cmp)):
    check(f"cloud-init: {label} line present exactly once (found {len(hits)})", len(hits) == 1)
check("cloud-init: rendered hash, then recompute, then compare",
      len(assign) == len(got) == len(cmp) == 1 and assign[0] < got[0] < cmp[0])
check("cloud-init: `STAGE=verify`, recompute and compare are three adjacent lines",
      len(got) == 1 and got[0] >= 1 and ci[got[0] - 1] == "STAGE=verify"
      and got[0] + 1 < len(ci) and ci[got[0] + 1] == '[ "$GOT" = "$HOST_SCRIPTS_HASH" ] || exit 1')
ci_code = [l for l in ci if not is_comment(l)]
check("cloud-init: SEED assigned on exactly 1 code line",
      len([l for l in ci_code if re.search(r"\bSEED=", l)]) == 1)
check("cloud-init: GOT assigned on exactly 1 code line",
      len([l for l in ci_code if re.search(r"\bGOT=", l)]) == 1)
check("cloud-init: HOST_SCRIPTS_HASH on exactly 2 code lines (assignment + compare)",
      len([l for l in ci_code if "HOST_SCRIPTS_HASH" in l]) == 2)
check("cloud-init: host_scripts_content_hash on exactly 1 code line",
      len([l for l in ci_code if "host_scripts_content_hash" in l]) == 1)

if failures:
    print("; ".join(failures))
    sys.exit(1)
print("ok")
PY
) || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    _report "T7 boot hash is the image-independent tree hash (server.tf + cloud-init, line-exact)" ok
  else
    _report "T7 boot hash is the image-independent tree hash (server.tf + cloud-init, line-exact)" fail "$detail"
  fi
}

# T8: the standalone preflight, with no injected WANT, asks Terraform for the tree hash
# from INFRA_DIR and passes no image_name. The stub terraform (built above) exits 64 on
# any other argv or stdin, so a re-added `-var image_name=...` or a different local is RED.
t_preflight_asks_for_tree_hash() {
  local rc=0 out got_pwd
  out=$(env -u HOST_SCRIPTS_WANT_HASH -u TF_VAR_image_name PATH="$STUB_DIR:$PATH" \
    PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" INFRA_DIR="$EMPTY_INFRA" \
    bash "$PREFLIGHT" 2>&1) || rc=$?
  got_pwd="$(cat "$STUB_DIR/pwd.log" 2>/dev/null || true)"
  if [[ "$rc" -eq 0 && -s "$STUB_DIR/argv.log" && -s "$STUB_DIR/stdin.log" && "$got_pwd" == "$EMPTY_INFRA" ]]; then
    _report "T8 preflight evaluates local.host_scripts_content_hash in INFRA_DIR with no image_name" ok
  else
    _report "T8 preflight evaluates local.host_scripts_content_hash in INFRA_DIR with no image_name" fail \
      "rc=$rc argv='$(cat "$STUB_DIR/argv.log" 2>/dev/null)' stdin='$(cat "$STUB_DIR/stdin.log" 2>/dev/null)' pwd='$got_pwd' out='$out'"
  fi
}

# T9: each dispatch job (web_host_create, web_host_replace) boots the digest the preflight
# verified, and the preflight cannot be skipped:
#  - the preflight step: its whole run block pinned line for line (the console read of
#    local.host_scripts_content_hash, the empty-WANT refusal, the hand-off and the call), and no
#    `if:` or `continue-on-error:` on the step;
#  - PINNED assigned once and written to GITHUB_ENV once, both in the pin step, never set through
#    a step env:; the plan's image_name is exactly `${PINNED}`, once;
#  - steps in the order pin, preflight, plan, apply; the apply's `if:` is absent or plan_only only.
# The preflight script's own console call is T8's, by execution.
# Contract limits (not guarded here): a third job that creates web hosts, and an image_name
# injected through step `env:` (TF_VAR_image_name). Tracked in #13737.
t_dispatch_jobs_wire_preflight() {
  local detail rc=0
  detail=$(python3 - "$REPO_ROOT" 2>&1 <<'PY'
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
wf = (root / ".github/workflows/apply-web-platform-infra.yml").read_text().splitlines()
failures = []
job_key = re.compile(r"^  [A-Za-z0-9_-]+:")

def job_block(name):
    start = next((i for i, l in enumerate(wf) if l == f"  {name}:"), None)
    if start is None:
        return []
    end = next((i for i in range(start + 1, len(wf)) if job_key.match(wf[i])), len(wf))
    return wf[start:end]

PREFLIGHT_RUN = [
    "set -euo pipefail",
    "WANT=$(doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\",
    "terraform console -input=false <<<'local.host_scripts_content_hash' | tr -d '\"')",
    'if [[ -z "$WANT" ]]; then',
    'echo "::error::terraform console returned an empty local.host_scripts_content_hash \u2014 the preflight cannot compare against nothing. Fail-closed: an unknown WANT hash is not a match."',
    "exit 1",
    "fi",
    'HOST_SCRIPTS_WANT_HASH="$WANT" PINNED="$PINNED" INFRA_DIR="$PWD" \\',
    'bash "${GITHUB_WORKSPACE}/apps/web-platform/infra/scripts/host-image-coherence-preflight.sh"',
]
console_line = "terraform console -input=false <<<'local.host_scripts_content_hash' | tr -d '\"')"
handoff = 'HOST_SCRIPTS_WANT_HASH="$WANT" PINNED="$PINNED" INFRA_DIR="$PWD" \\'
call = 'bash "${GITHUB_WORKSPACE}/apps/web-platform/infra/scripts/host-image-coherence-preflight.sh"'
for job in ("web_host_create", "web_host_replace"):
    block = job_block(job)
    if not block:
        failures.append(f"{job}: job block not found")
        continue
    code = [l.strip() for l in block if not l.strip().startswith("#")]
    live = [l for l in code if not l.startswith("echo")]
    for label, want in (("console read", console_line), ("WANT hand-off", handoff), ("preflight call", call)):
        n = code.count(want)
        if n != 1:
            failures.append(f"{job}: {n} exact {label} lines (want 1)")
    n = len([l for l in live if re.search(r"\bconsole\b", l)])
    if n != 1:
        failures.append(f"{job}: {n} console invocations (want 1)")
    n = len([l for l in live if "host-image-coherence-preflight.sh" in l])
    if n != 1:
        failures.append(f"{job}: {n} preflight references (want 1)")
    n = sum(l.count("image_name=") for l in live)
    if n != 1:
        failures.append(f"{job}: {n} image_name= occurrences (want 1, the plan's -var)")
    # Steps: any `      - ` line starts one; a key may follow the dash (`- if: …`).
    starts = [i for i, l in enumerate(block) if l.startswith("      - ")]
    steps = [block[s:e] for s, e in zip(starts, starts[1:] + [len(block)])]
    def keys(step):
        return [re.sub(r'^"([A-Za-z-]+)":', r"\1:", re.sub(r"^- ", "", l.strip())) for l in step
                if re.match(r'^      (- |  )"?[A-Za-z-]+"?:', l)]
    def find(pred):
        return [n for n, st in enumerate(steps) if pred(st)]
    pin = find(lambda st: any(l.strip().startswith("PINNED=") for l in st))
    pre = find(lambda st: any(l.strip() == console_line for l in st))
    plan = find(lambda st: any(l.strip().startswith('-var="image_name=') for l in st))
    apply_ = find(lambda st: any(k.startswith("name: Terraform apply") for k in keys(st)))
    if [len(pin), len(pre), len(plan), len(apply_)] != [1, 1, 1, 1]:
        failures.append(f"{job}: steps pin/preflight/plan/apply found {len(pin)}/{len(pre)}/{len(plan)}/{len(apply_)} (want 1 each)")
        continue
    if not pin[0] < pre[0] < plan[0] < apply_[0]:
        failures.append(f"{job}: step order is not pin, preflight, plan, apply")
    n = sum(1 for st in steps for l in st if re.match(r"\s*(export\s+)?PINNED=", l))
    if n != 1:
        failures.append(f"{job}: PINNED assigned on {n} lines (want 1, in the pin step)")
    if [l.strip() for l in steps[plan[0]] if "image_name=" in l] != ['-var="image_name=${PINNED}" 2>&1 | tf_redact_random_ids']:
        failures.append(f"{job}: plan's image_name is not exactly ${{PINNED}}")
    pk = keys(steps[pre[0]])
    if any(k.startswith(("if:", "continue-on-error:")) for k in pk):
        failures.append(f"{job}: preflight step carries if: or continue-on-error:")
    # The whole run block is pinned line for line: any inserted exit, trap, guard or
    # re-sourced WANT is a diff, whatever its spelling (the class, not its shapes).
    body = [l.strip() for l in steps[pre[0]]]
    run_at = next((i for i, l in enumerate(body) if l.startswith("run:")), None)
    run = [l for l in body[run_at + 1:] if l and not l.startswith("#")] if run_at is not None else []
    if run_at is None or body[run_at] != "run: |" or run != PREFLIGHT_RUN:
        diff = next((f"line {i + 1}: {a!r} (want {b!r})" for i, (a, b) in
                     enumerate(zip(run + [None] * 9, PREFLIGHT_RUN + [None] * 9)) if a != b), "header")
        failures.append(f"{job}: preflight run block differs from the pinned block at {diff}")
    if sum(1 for st in steps for l in st if "PINNED=" in l and "GITHUB_ENV" in l) != 1:
        failures.append(f"{job}: PINNED written to GITHUB_ENV other than by the pin step")
    if any(re.match(r"\s*PINNED:", l) for st in steps for l in st):
        failures.append(f"{job}: PINNED set through a step env:")
    ak = [k for k in keys(steps[apply_[0]]) if k.startswith("if:")]
    if ak not in ([], ["if: inputs.plan_only != true"]):
        failures.append(f"{job}: apply step if: is {ak} (want none or plan_only only)")

if failures:
    print("; ".join(failures))
    sys.exit(1)
print("ok")
PY
) || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    _report "T9 both dispatch jobs wire the preflight to local.host_scripts_content_hash" ok
  else
    _report "T9 both dispatch jobs wire the preflight to local.host_scripts_content_hash" fail "$detail"
  fi
}

# Instrument self-test (ADR-193): _report must move both counters, or "0 failed" means nothing.
_report "instrument self-test (ok arm)" ok >/dev/null
_report "instrument self-test (fail arm)" fail >/dev/null 2>&1
if [[ "$pass" -ne 1 || "$fail" -ne 1 ]]; then
  printf 'instrument self-test: _report did not count (pass=%s fail=%s)\n' "$pass" "$fail" >&2
  exit 2
fi
pass=0; fail=0

t_coherent_passes
t_mismatch_aborts
t_bare_tag_aborts
t_bad_digest_hex_aborts
t_bad_want_aborts
t_missing_pinned_aborts
t_boot_hash_is_tree_hash
t_preflight_asks_for_tree_hash
t_dispatch_jobs_wire_preflight

echo "=== $pass passed, $fail failed ==="
# Case-count floor: reported through printf + exit, never through _report, so a
# deleted case call cannot pass as "0 failed" (a gutted _report is the self-test's).
expected=9
if [[ $((pass + fail)) -ne "$expected" ]]; then
  printf 'case-count floor: ran %s of %s\n' "$((pass + fail))" "$expected" >&2
  exit 1
fi
[[ "$fail" -eq 0 ]]
