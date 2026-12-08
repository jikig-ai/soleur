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

# T7: every image boots against the tree hash. The templatefile() argument that becomes
# the host's boot-check value is local.host_scripts_content_hash itself, and that local
# is the plain tree hash closing the locals block — no image-keyed exception (#13134).
# Comments are stripped as whole `#` lines only: a `#.*$` strip would cut `${#x}`.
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

def strip_comment_lines(text):
    return re.sub(r"(?m)^[ \t]*#.*$", "", text)

def squash(text):
    return re.sub(r"\s+", " ", text)

server = squash(strip_comment_lines((root / "apps/web-platform/infra/server.tf").read_text()))
check("user_data hash arg is local.host_scripts_content_hash, bounded by tunnel_token",
      "host_scripts_content_hash = local.host_scripts_content_hash tunnel_token =" in server)
definition = (
    'host_scripts_content_hash = sha256(join("", sort([ '
    'for f in local.host_script_files : filesha256("${path.module}/${f}") '
    ']))) }'
)
check("tree-hash local is the exact definition and closes the locals block", definition in server)
for ident in ("host_scripts_boot_hash", "zot_bridge_recovery"):
    check(f"identifier {ident} absent", ident not in server)

cloud_init = squash((root / "apps/web-platform/infra/cloud-init.yml").read_text())
check("cloud-init receives the rendered hash", "HOST_SCRIPTS_HASH='${host_scripts_content_hash}'" in cloud_init)
got_pipeline = "GOT=$(cd \"$SEED\" && find . -type f -exec sha256sum {} + | awk '{print $1}' | LC_ALL=C sort | tr -d '\\n' | sha256sum | awk '{print $1}')"
check("cloud-init boot-identical recompute", got_pipeline in cloud_init)
check("cloud-init compares before installer", '[ "$GOT" = "$HOST_SCRIPTS_HASH" ] || exit 1' in cloud_init)

if failures:
    print("; ".join(failures))
    sys.exit(1)
print("ok")
PY
) || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    _report "T7 boot hash is the image-independent tree hash (server.tf + cloud-init)" ok
  else
    _report "T7 boot hash is the image-independent tree hash (server.tf + cloud-init)" fail "$detail"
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

# T9: every tracked `terraform console` site that evaluates a host_scripts local asks for
# local.host_scripts_content_hash and passes no image_name; the two dispatch jobs each
# evaluate it exactly once (one executable `<<<` site, one non-echo console line).
t_console_sites_evaluate_tree_hash() {
  local detail rc=0
  detail=$(python3 - "$REPO_ROOT" 2>&1 <<'PY'
import re
import subprocess
import sys
from pathlib import Path

root = Path(sys.argv[1])
self_path = "tests/scripts/test-host-image-coherence-preflight.sh"
failures = []

def join_continued(lines):
    out, buf = [], ""
    for line in lines:
        if line.endswith("\\"):
            buf += line[:-1] + " "
            continue
        out.append(buf + line)
        buf = ""
    if buf:
        out.append(buf)
    return out

def site_ok(line):
    locals_named = set(re.findall(r"host_scripts_[A-Za-z0-9_]+", line))
    return locals_named == {"host_scripts_content_hash"} and "image_name" not in line

files = subprocess.run(
    ["git", "-C", str(root), "ls-files",
     ":(glob).github/**/*.yml", ":(glob).github/**/*.sh",
     ":(glob)apps/**/*.sh", ":(glob)scripts/**/*.sh"],
    check=True, capture_output=True, text=True).stdout.split()
if len(files) < 50:
    failures.append(f"sweep enumerated only {len(files)} files")
swept = 0
for rel in files:
    if rel == self_path:
        continue
    swept += 1
    for line in join_continued((root / rel).read_text(errors="replace").splitlines()):
        if "terraform console" in line and "local.host_scripts_" in line and not site_ok(line):
            failures.append(f"{rel}: {line.strip()[:160]}")

wf = (root / ".github/workflows/apply-web-platform-infra.yml").read_text().splitlines()
job_key = re.compile(r"^  [A-Za-z0-9_-]+:")
def job_block(name):
    start = next((i for i, l in enumerate(wf) if l == f"  {name}:"), None)
    if start is None:
        return []
    end = next((i for i in range(start + 1, len(wf)) if job_key.match(wf[i])), len(wf))
    return join_continued(wf[start:end])

heredoc = re.compile(r"<<<\s*(['\"])local\.([A-Za-z0-9_]+)\1")
for job in ("web_host_create", "web_host_replace"):
    block = job_block(job)
    if not block:
        failures.append(f"{job}: job block not found")
        continue
    execs = [l for l in block if "terraform console" in l and "<<<" in l]
    if len(execs) != 1:
        failures.append(f"{job}: {len(execs)} executable console sites (want 1)")
    for l in execs:
        m = heredoc.search(l)
        if not m or m.group(2) != "host_scripts_content_hash":
            failures.append(f"{job}: console evaluates {m.group(2) if m else '<unparsed>'}")
    live = [l for l in block if "terraform console" in l
            and not re.match(r"^\s*#", l) and not re.match(r"^\s*echo\b", l)]
    if len(live) != 1:
        failures.append(f"{job}: {len(live)} non-echo terraform console lines (want 1)")

if failures:
    print(f"swept={swept}; " + "; ".join(failures))
    sys.exit(1)
print(f"ok swept={swept}")
PY
) || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    _report "T9 every console site evaluates local.host_scripts_content_hash with no image_name ($detail)" ok
  else
    _report "T9 every console site evaluates local.host_scripts_content_hash with no image_name" fail "$detail"
  fi
}

t_coherent_passes
t_mismatch_aborts
t_bare_tag_aborts
t_bad_digest_hex_aborts
t_bad_want_aborts
t_missing_pinned_aborts
t_boot_hash_is_tree_hash
t_preflight_asks_for_tree_hash
t_console_sites_evaluate_tree_hash

echo "=== $pass passed, $fail failed ==="
# Case-count floor: reported through printf + exit, never through _report, so a
# deleted case call (or a gutted _report) cannot pass as "0 failed".
expected=9
if [[ $((pass + fail)) -ne "$expected" ]]; then
  printf 'case-count floor: ran %s of %s\n' "$((pass + fail))" "$expected" >&2
  exit 1
fi
[[ "$fail" -eq 0 ]]
