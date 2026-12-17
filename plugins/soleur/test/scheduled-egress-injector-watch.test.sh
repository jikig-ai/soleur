#!/usr/bin/env bash
# scheduled-egress-injector-watch.test.sh — Guard 4 (#11637 PR-3d3b Part 1, #13946).
#
# Verifies:
#   1. .github/workflows/scheduled-egress-injector-watch.yml YAML AST invariants:
#      ADR-033 override header, schedule/workflow_dispatch triggers, read-only permissions
#      closed-set (contents: read, packages: read; zero id-token, zero issues: write),
#      exact Grype version + SHA256 pin parity with image-cve-scan.yml, zero artifact
#      upload, schedule-only Sentry heartbeat, and zero pin digest / binary-sha256 literals.
#   2. TR4 two-PR boundary: zero workflow files in PR 1 reference `environment: fr-s2-probe`.
#   3. Instrument self-tests: mutating permissions (issues: write / id-token: write) or
#      Grype SHA256 trips the YAML checker RED.
#   4. Execution fixtures for scripts/egress-injector-watch.sh via real scripts/lib/bearer-curl.sh
#      and stubbed curl/grype binaries: clean pass, dual-package GHCR visibility fail-closed
#      (both arms), planted sentinel CVE-2099-99999 / planted-secret-pkg counts-only redaction,
#      open GHSA fail-closed, newer/stale_90d upstream release status, HTTP 500 / Grype error
#      fail-closed, and bash -x xtrace refusal (exit 78).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$SCRIPT_DIR" in
  ""|/|//|/.|*/../*|*/..) printf 'FATAL: unsafe SCRIPT_DIR: %s\n' "$SCRIPT_DIR" >&2; exit 2 ;;
  /*) ;;
  *) printf 'FATAL: relative SCRIPT_DIR: %s\n' "$SCRIPT_DIR" >&2; exit 2 ;;
esac

REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
case "$REPO_ROOT" in
  ""|/|//|/.|*/../*|*/..) printf 'FATAL: unsafe REPO_ROOT: %s\n' "$REPO_ROOT" >&2; exit 2 ;;
  /*) ;;
  *) printf 'FATAL: relative REPO_ROOT: %s\n' "$REPO_ROOT" >&2; exit 2 ;;
esac

# Install owning EXIT trap BEFORE sourcing test-helpers.sh so its incident-sandbox
# cleanup composes cleanly over ours (#8659).
TMP_ROOT="$(mktemp -d -t egress-injector-watch-test.XXXXXXXX)"
case "$TMP_ROOT" in
  ""|/|//|/.|*/../*|*/..|/proc/*|/sys/*|/dev/*) printf 'FATAL: unsafe TMP_ROOT\n' >&2; exit 2 ;;
  /*) [[ -d "$TMP_ROOT" ]] || { printf 'FATAL: missing TMP_ROOT\n' >&2; exit 2; } ;;
  *) printf 'FATAL: relative TMP_ROOT\n' >&2; exit 2 ;;
esac
readonly TMP_ROOT
trap 'if [[ -n "${TMP_ROOT:-}" && "$TMP_ROOT" == /* && "$TMP_ROOT" != "/" ]]; then rm -rf -- "$TMP_ROOT"; fi' EXIT INT TERM

# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$SCRIPT_DIR/test-helpers.sh"

WORKFLOW="$REPO_ROOT/.github/workflows/scheduled-egress-injector-watch.yml"
CVE_WORKFLOW="$REPO_ROOT/.github/workflows/image-cve-scan.yml"
WATCH_SCRIPT="$REPO_ROOT/scripts/egress-injector-watch.sh"
PROVENANCE="$REPO_ROOT/apps/web-platform/infra/iron-proxy-image.provenance.md"

echo "=== Guard 4: scheduled-egress-injector-watch contract & fixtures ==="
echo ""

assert_file_exists "$WORKFLOW" "workflow file exists"
assert_file_exists "$WATCH_SCRIPT" "watch script exists"
if [[ -x "$WATCH_SCRIPT" ]]; then
  assert_eq "executable" "executable" "watch script is executable"
else
  assert_eq "executable" "not-executable" "watch script is executable"
fi

# ---------------------------------------------------------------------------
# 1. YAML AST checker (reused for both real workflow and mutation self-tests)
# ---------------------------------------------------------------------------
check_workflow_yaml() {
  local wf_path="$1"
  python3 -I - "$wf_path" "$CVE_WORKFLOW" <<'PY'
import sys
import yaml

wf_path, cve_path = sys.argv[1], sys.argv[2]
with open(wf_path, "r", encoding="utf-8") as fh:
    raw = fh.read()
with open(cve_path, "r", encoding="utf-8") as fh:
    cve_doc = yaml.safe_load(fh)

doc = yaml.safe_load(raw)
errors = []

if "# <!-- gate-override: new-scheduled-cron-prefer-inngest -->" not in raw:
    errors.append("missing ADR-033 gate-override header")

on = doc.get("on", doc.get(True))
if not isinstance(on, dict) or sorted(on.keys()) != ["schedule", "workflow_dispatch"]:
    errors.append(f"unexpected triggers: {on!r}")
else:
    sched = on.get("schedule") or []
    crons = [s.get("cron") for s in sched if isinstance(s, dict)]
    if crons != ["17 6 * * *"]:
        errors.append(f"unexpected schedule crons: {crons!r}")

conc = doc.get("concurrency") or {}
if conc.get("group") != "scheduled-egress-injector-watch" or conc.get("cancel-in-progress") is not False:
    errors.append(f"unexpected concurrency: {conc!r}")

top_perms = doc.get("permissions")
if top_perms != {"contents": "read", "packages": "read"}:
    errors.append(f"top-level permissions must be exactly contents:read + packages:read, got {top_perms!r}")

jobs = doc.get("jobs") or {}
if sorted(jobs.keys()) != ["heartbeat", "watch"]:
    errors.append(f"unexpected jobs: {sorted(jobs.keys())!r}")

allowed_perm_keys = {"contents", "packages"}
for jname, jdef in jobs.items():
    jperms = jdef.get("permissions")
    if jperms is not None:
        if not isinstance(jperms, dict):
            errors.append(f"job {jname} permissions not a dict: {jperms!r}")
        else:
            for k, v in jperms.items():
                if k not in allowed_perm_keys or v != "read":
                    errors.append(f"job {jname} disallowed permission {k}:{v}")

if "id-token" in raw:
    # Ensure no permission key named id-token appears in parsed dicts (prose comment may say "zero `id-token`")
    for scope_name, perms in [("top", top_perms)] + [(f"job.{k}", v.get("permissions")) for k, v in jobs.items()]:
        if isinstance(perms, dict) and "id-token" in perms:
            errors.append(f"{scope_name} declares id-token")

if "upload-artifact" in raw:
    errors.append("workflow must not upload artifacts on public repo")

watch_job = jobs.get("watch") or {}
watch_env = watch_job.get("env") or {}
cve_env = ((cve_doc.get("jobs") or {}).get("scan") or {}).get("env") or {}
if str(watch_env.get("GRYPE_VERSION", "")) != str(cve_env.get("GRYPE_VERSION", "")) or not watch_env.get("GRYPE_VERSION"):
    errors.append(f"GRYPE_VERSION mismatch: {watch_env.get('GRYPE_VERSION')!r} vs {cve_env.get('GRYPE_VERSION')!r}")
if str(watch_env.get("GRYPE_SHA256", "")) != str(cve_env.get("GRYPE_SHA256", "")) or not watch_env.get("GRYPE_SHA256"):
    errors.append(f"GRYPE_SHA256 mismatch: {watch_env.get('GRYPE_SHA256')!r} vs {cve_env.get('GRYPE_SHA256')!r}")

hb_job = jobs.get("heartbeat") or {}
if hb_job.get("needs") != ["watch"]:
    errors.append(f"heartbeat needs must be ['watch'], got {hb_job.get('needs')!r}")
hb_if = str(hb_job.get("if", ""))
if "always()" not in hb_if or "github.event_name == 'schedule'" not in hb_if:
    errors.append(f"heartbeat job if must gate on always() && github.event_name == 'schedule', got {hb_if!r}")
if hb_job.get("permissions") != {"contents": "read"}:
    errors.append(f"heartbeat permissions must be contents:read only, got {hb_job.get('permissions')!r}")
hb_steps = hb_job.get("steps") or []
if not hb_steps or hb_steps[-1].get("uses") != "./.github/actions/sentry-heartbeat":
    errors.append("heartbeat terminal step must be ./.github/actions/sentry-heartbeat")
else:
    last = hb_steps[-1]
    if last.get("continue-on-error") is not True:
        errors.append("heartbeat step must set continue-on-error: true")
    if "always()" not in str(last.get("if", "")):
        errors.append("heartbeat step if must contain always()")
    w = last.get("with") or {}
    if w.get("monitor-slug") != "scheduled-egress-injector-watch":
        errors.append(f"unexpected monitor-slug: {w.get('monitor-slug')!r}")
    st = str(w.get("status", ""))
    if "needs.watch.result == 'success'" not in st or "'ok'" not in st or "'error'" not in st or "!=" in st:
        errors.append(f"unexpected heartbeat status expression: {st!r}")

if errors:
    for e in errors:
        print(f"YAML_ERROR: {e}", file=sys.stderr)
    sys.exit(1)
print("YAML_OK")
PY
}

if yaml_out="$(check_workflow_yaml "$WORKFLOW" 2>&1)"; then
  assert_contains "$yaml_out" "YAML_OK" "real workflow passes YAML AST contract"
else
  assert_eq "YAML_OK" "$yaml_out" "real workflow passes YAML AST contract"
fi

# Instrument self-tests: prove mutations trip check_workflow_yaml RED.
MUT_ISSUES="${TMP_ROOT}/mut-issues.yml"
sed 's/packages: read/packages: read\n  issues: write/' "$WORKFLOW" > "$MUT_ISSUES"
if check_workflow_yaml "$MUT_ISSUES" >/dev/null 2>&1; then
  assert_eq "rejected" "accepted" "self-test: issues: write mutation is rejected"
else
  assert_eq "rejected" "rejected" "self-test: issues: write mutation is rejected"
fi

MUT_IDTOKEN="${TMP_ROOT}/mut-idtoken.yml"
sed 's/packages: read/packages: read\n  id-token: write/' "$WORKFLOW" > "$MUT_IDTOKEN"
if check_workflow_yaml "$MUT_IDTOKEN" >/dev/null 2>&1; then
  assert_eq "rejected" "accepted" "self-test: id-token: write mutation is rejected"
else
  assert_eq "rejected" "rejected" "self-test: id-token: write mutation is rejected"
fi

MUT_GRYPE="${TMP_ROOT}/mut-grype.yml"
sed 's/GRYPE_SHA256: "[^"]*"/GRYPE_SHA256: "0000000000000000000000000000000000000000000000000000000000000000"/' "$WORKFLOW" > "$MUT_GRYPE"
if check_workflow_yaml "$MUT_GRYPE" >/dev/null 2>&1; then
  assert_eq "rejected" "accepted" "self-test: mismatched GRYPE_SHA256 mutation is rejected"
else
  assert_eq "rejected" "rejected" "self-test: mismatched GRYPE_SHA256 mutation is rejected"
fi

# Guard 5 check: zero pin digest hex or binary-sha256 literals in workflow, watch script, or this test.
if g5_out="$(python3 -I - "$PROVENANCE" "$WORKFLOW" "$WATCH_SCRIPT" "$SCRIPT_DIR/scheduled-egress-injector-watch.test.sh" <<'PY'
import re, sys
prov, *targets = sys.argv[1:]
text = open(prov, "r", encoding="utf-8").read()
m_dig = re.search(r"^\|\s*digest\s*\|\s*`sha256:([0-9a-f]{64})`\s*\|", text, re.M)
m_bin = re.search(r"^\|\s*binary_sha256\s*\|\s*`([0-9a-f]{64})`\s*\|", text, re.M)
assert m_dig and m_bin, "failed to parse provenance literals"
needles = [m_dig.group(1), m_bin.group(1)]
hits = []
for path in targets:
    body = open(path, "r", encoding="utf-8").read().lower()
    for n in needles:
        if n in body:
            hits.append(path)
if hits:
    print("LEAKED:" + ",".join(hits))
    sys.exit(1)
print("GUARD5_OK")
PY
)"; then
  assert_contains "$g5_out" "GUARD5_OK" "Guard 5: zero digest or binary-sha256 literals in watcher files"
else
  assert_eq "GUARD5_OK" "$g5_out" "Guard 5: zero digest or binary-sha256 literals in watcher files"
fi

# TR4 check: zero workflows reference environment: fr-s2-probe in PR 1.
if tr4_out="$(python3 -I - "$REPO_ROOT/.github/workflows" <<'PY'
import os, re, sys
wf_dir = sys.argv[1]
hits = []
for name in sorted(os.listdir(wf_dir)):
    if not name.endswith((".yml", ".yaml")):
        continue
    text = open(os.path.join(wf_dir, name), "r", encoding="utf-8").read()
    if re.search(r"^\s*environment\s*:\s*[\"']?fr-s2-probe[\"']?\s*(?:#.*)?$", text, re.M):
        hits.append(name)
if hits:
    print("FR_S2_LEAK:" + ",".join(hits))
    sys.exit(1)
print("TR4_OK")
PY
)"; then
  assert_contains "$tr4_out" "TR4_OK" "TR4: zero workflow files reference environment: fr-s2-probe"
else
  assert_eq "TR4_OK" "$tr4_out" "TR4: zero workflow files reference environment: fr-s2-probe"
fi

# ---------------------------------------------------------------------------
# 2. Stubbed execution harness (uses real scripts/lib/bearer-curl.sh)
# ---------------------------------------------------------------------------
SYNTHETIC_TOKEN="ghs_SyntheticTestToken1234567890"
FIXED_NOW_EPOCH="1797465600" # 2026-12-17T00:00:00Z

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

setup_fixture_env() {
  local case_dir="$1"
  assert_fixture_dir "$case_dir"
  mkdir -p "${case_dir}/bin" "${case_dir}/fixtures" "${case_dir}/runner_temp"

  # Stub curl: validates real bearer-curl.sh contract (--disable, --noproxy, --proto =https,
  # --config - stdin carrying Authorization: Bearer, NEVER token in argv) and serves per-endpoint files.
  cat > "${case_dir}/bin/curl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
FIXTURES="${STUB_FIXTURES:?}"
LOG="${STUB_LOG:?}"

printf 'ARGV:%s\n' "$*" >> "$LOG"
# Verify credential never reaches argv.
for arg in "$@"; do
  case "$arg" in
    *Authorization*|*ghs_SyntheticTestToken*)
      printf 'CREDENTIAL_IN_ARGV\n' >> "$LOG"
      exit 99 ;;
  esac
done

# Read stdin config (bearer-curl.sh passes header via --config -).
stdin_cfg="$(cat || true)"
if [[ "$stdin_cfg" == *'header = "Authorization: Bearer '* ]]; then
  printf 'STDIN_BEARER_OK\n' >> "$LOG"
else
  printf 'STDIN_BEARER_MISSING\n' >> "$LOG"
  exit 98
fi

outfile=""
write_fmt=""
url=""
args=("$@")
i=0
while (( i < ${#args[@]} )); do
  case "${args[$i]}" in
    -o|--output) outfile="${args[$((i + 1))]}"; i=$((i + 2)) ;;
    -w|--write-out) write_fmt="${args[$((i + 1))]}"; i=$((i + 2)) ;;
    -H|--header|--proto|--connect-timeout|--max-time|--retry|--retry-delay|--noproxy|--config)
      i=$((i + 2)) ;;
    -*) i=$((i + 1)) ;;
    *) url="${args[$i]}"; i=$((i + 1)) ;;
  esac
done

key=""
case "$url" in
  "https://api.github.com/repos/paradigmxyz/iron-proxy/releases/latest") key="release" ;;
  "https://api.github.com/repos/paradigmxyz/iron-proxy/security-advisories") key="advisories" ;;
  "https://api.github.com/orgs/jikig-ai/packages/container/iron-proxy") key="pkg_iron_proxy" ;;
  "https://api.github.com/orgs/jikig-ai/packages/container/soleur-web-platform") key="pkg_web_platform" ;;
  *)
    printf 'UNEXPECTED_URL:%s\n' "$url" >> "$LOG"
    exit 22 ;;
esac

printf 'URL:%s\n' "$url" >> "$LOG"

if [[ -f "${FIXTURES}/${key}.exit" ]]; then
  exit "$(cat "${FIXTURES}/${key}.exit")"
fi

if [[ -n "$outfile" && -f "${FIXTURES}/${key}.body" ]]; then
  cp "${FIXTURES}/${key}.body" "$outfile"
fi

code="200"
if [[ -f "${FIXTURES}/${key}.code" ]]; then
  code="$(cat "${FIXTURES}/${key}.code")"
fi

if [[ "$write_fmt" == "%{http_code}" ]]; then
  printf '%s' "$code"
fi
exit 0
STUB
  chmod +x "${case_dir}/bin/curl"

  # Stub grype: records target ref, optionally emits noisy stderr, writes fixture JSON to --file.
  cat > "${case_dir}/bin/grype" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
FIXTURES="${STUB_FIXTURES:?}"
LOG="${STUB_LOG:?}"

printf 'GRYPE_ARGV:%s\n' "$*" >> "$LOG"
outfile=""
args=("$@")
i=0
while (( i < ${#args[@]} )); do
  case "${args[$i]}" in
    --file) outfile="${args[$((i + 1))]}"; i=$((i + 2)) ;;
    *) i=$((i + 1)) ;;
  esac
done

if [[ -f "${FIXTURES}/grype.stderr" ]]; then
  cat "${FIXTURES}/grype.stderr" >&2
fi
if [[ -f "${FIXTURES}/grype.exit" ]]; then
  exit "$(cat "${FIXTURES}/grype.exit")"
fi
if [[ -n "$outfile" && -f "${FIXTURES}/grype.json" ]]; then
  cp "${FIXTURES}/grype.json" "$outfile"
fi
exit 0
STUB
  chmod +x "${case_dir}/bin/grype"

  # Default clean fixtures
  printf '{"tag_name":"v0.56.0","published_at":"2026-12-12T00:00:00Z"}\n' > "${case_dir}/fixtures/release.body"
  printf '[]\n' > "${case_dir}/fixtures/advisories.body"
  printf '{"name":"iron-proxy","visibility":"private"}\n' > "${case_dir}/fixtures/pkg_iron_proxy.body"
  printf '{"name":"soleur-web-platform","visibility":"private"}\n' > "${case_dir}/fixtures/pkg_web_platform.body"
  printf '{"matches":[{"vulnerability":{"id":"CVE-2099-11111","severity":"Low","fix":{"state":"not-fixed"}},"artifact":{"name":"planted-low-pkg","version":"1.0.0"}}]}\n' > "${case_dir}/fixtures/grype.json"
  return 0
}

run_watch_case() {
  local case_dir="$1" rc=0
  assert_fixture_dir "$case_dir"
  if PATH="${case_dir}/bin:${PATH}" \
     GITHUB_ACTIONS="false" \
     GH_TOKEN="$SYNTHETIC_TOKEN" \
     RUNNER_TEMP="${case_dir}/runner_temp" \
     NOW_EPOCH="$FIXED_NOW_EPOCH" \
     STUB_FIXTURES="${case_dir}/fixtures" \
     STUB_LOG="${case_dir}/stub.log" \
     bash "$WATCH_SCRIPT" >"${case_dir}/stdout" 2>"${case_dir}/stderr"; then
    rc=0
  else
    rc=$?
  fi
  printf '%s' "$rc"
  return 0
}

# (a) Clean pass
CASE_A="${TMP_ROOT}/case-a"
setup_fixture_env "$CASE_A"
RC_A="$(run_watch_case "$CASE_A")"
OUT_A="$(cat "${CASE_A}/stdout")"
ERR_A="$(cat "${CASE_A}/stderr")"
LOG_A="$(cat "${CASE_A}/stub.log")"
assert_eq "0" "$RC_A" "case (a) clean pass exits 0"
assert_contains "$OUT_A" "EGRESS_INJECTOR_WATCH status=ok" "case (a) emits status=ok"
assert_contains "$OUT_A" "upstream_release_status=current" "case (a) release status=current"
assert_contains "$OUT_A" "ghsa_open_count=0" "case (a) ghsa_open_count=0"
assert_contains "$OUT_A" "cve_low=1" "case (a) counts 1 low CVE"
assert_contains "$OUT_A" "cve_fixable_critical=0 cve_fixable_high=0" "case (a) 0 fixable crit/high"
assert_contains "$OUT_A" "ghcr_visibility_iron_proxy=private ghcr_visibility_web_platform=private" "case (a) both GHCR packages private"
assert_contains "$LOG_A" "STDIN_BEARER_OK" "case (a) bearer-curl sends token on stdin"
assert_contains "$LOG_A" "GRYPE_ARGV:registry:ghcr.io/jikig-ai/iron-proxy@sha256:" "case (a) grype targets pinned GHCR digest"
if [[ "${OUT_A}${ERR_A}" == *"CVE-2099-11111"* || "${OUT_A}${ERR_A}" == *"planted-low-pkg"* || "${OUT_A}${ERR_A}" == *"$SYNTHETIC_TOKEN"* ]]; then
  assert_eq "no-leak" "leaked" "case (a) zero CVE ID, package name, or token leaked"
else
  assert_eq "no-leak" "no-leak" "case (a) zero CVE ID, package name, or token leaked"
fi

# (b) Second-member visibility check: iron-proxy private, soleur-web-platform public -> RED
CASE_B="${TMP_ROOT}/case-b"
setup_fixture_env "$CASE_B"
printf '{"name":"soleur-web-platform","visibility":"public"}\n' > "${CASE_B}/fixtures/pkg_web_platform.body"
RC_B="$(run_watch_case "$CASE_B")"
OUT_B="$(cat "${CASE_B}/stdout")"
ERR_B="$(cat "${CASE_B}/stderr")"
assert_eq "1" "$RC_B" "case (b) soleur-web-platform public fails closed"
assert_contains "$OUT_B" "ghcr_visibility_iron_proxy=private ghcr_visibility_web_platform=public" "case (b) reports exact visibility pair"
assert_contains "$ERR_B" "::error::EGRESS_INJECTOR_WATCH_VISIBILITY package=jikig-ai/soleur-web-platform visibility=public expected=private" "case (b) emits visibility error"

# (c) First-member visibility check: iron-proxy public, soleur-web-platform private -> RED
CASE_C="${TMP_ROOT}/case-c"
setup_fixture_env "$CASE_C"
printf '{"name":"iron-proxy","visibility":"public"}\n' > "${CASE_C}/fixtures/pkg_iron_proxy.body"
RC_C="$(run_watch_case "$CASE_C")"
OUT_C="$(cat "${CASE_C}/stdout")"
ERR_C="$(cat "${CASE_C}/stderr")"
assert_eq "1" "$RC_C" "case (c) iron-proxy public fails closed"
assert_contains "$OUT_C" "ghcr_visibility_iron_proxy=public ghcr_visibility_web_platform=private" "case (c) reports exact visibility pair"
assert_contains "$ERR_C" "::error::EGRESS_INJECTOR_WATCH_VISIBILITY package=jikig-ai/iron-proxy visibility=public expected=private" "case (c) emits visibility error"

# (d) Planted sentinel CVE + counts-only redaction
CASE_D="${TMP_ROOT}/case-d"
setup_fixture_env "$CASE_D"
printf '{"matches":[{"vulnerability":{"id":"CVE-2099-99999","severity":"High","fix":{"state":"fixed","versions":["2.0.0"]}},"artifact":{"name":"planted-secret-pkg","version":"1.2.3"}}]}\n' > "${CASE_D}/fixtures/grype.json"
printf 'WARNING: found CVE-2099-99999 in planted-secret-pkg\n' > "${CASE_D}/fixtures/grype.stderr"
RC_D="$(run_watch_case "$CASE_D")"
OUT_D="$(cat "${CASE_D}/stdout")"
ERR_D="$(cat "${CASE_D}/stderr")"
assert_eq "1" "$RC_D" "case (d) fixable High CVE fails closed"
assert_contains "$ERR_D" "::error::EGRESS_INJECTOR_WATCH_CVE" "case (d) emits counts-only CVE error"
assert_contains "$OUT_D" "cve_high=1" "case (d) reports cve_high=1"
assert_contains "$OUT_D" "cve_fixable_high=1" "case (d) reports cve_fixable_high=1"
if [[ "${OUT_D}${ERR_D}" == *"CVE-2099-99999"* || "${OUT_D}${ERR_D}" == *"planted-secret-pkg"* ]]; then
  assert_eq "redacted" "leaked" "case (d) neither CVE-2099-99999 nor planted-secret-pkg leaks to stdout/stderr"
else
  assert_eq "redacted" "redacted" "case (d) neither CVE-2099-99999 nor planted-secret-pkg leaks to stdout/stderr"
fi

# (e) Open published GHSA -> RED
CASE_E="${TMP_ROOT}/case-e"
setup_fixture_env "$CASE_E"
printf '[{"ghsa_id":"GHSA-xxxx-yyyy-zzzz","state":"published","severity":"high","summary":"Planted secret advisory detail","withdrawn_at":null}]\n' > "${CASE_E}/fixtures/advisories.body"
RC_E="$(run_watch_case "$CASE_E")"
OUT_E="$(cat "${CASE_E}/stdout")"
ERR_E="$(cat "${CASE_E}/stderr")"
assert_eq "1" "$RC_E" "case (e) open published GHSA fails closed"
assert_contains "$OUT_E" "ghsa_open_count=1" "case (e) reports ghsa_open_count=1"
assert_contains "$ERR_E" "::error::EGRESS_INJECTOR_WATCH_GHSA open_count=1" "case (e) emits GHSA error"
if [[ "${OUT_E}${ERR_E}" == *"Planted secret advisory detail"* ]]; then
  assert_eq "redacted" "leaked" "case (e) advisory summary does not leak"
else
  assert_eq "redacted" "redacted" "case (e) advisory summary does not leak"
fi

# (f1) Newer upstream tag -> exit 0 + upstream_release_status=newer_available
CASE_F1="${TMP_ROOT}/case-f1"
setup_fixture_env "$CASE_F1"
printf '{"tag_name":"v0.57.0","published_at":"2026-12-15T00:00:00Z"}\n' > "${CASE_F1}/fixtures/release.body"
RC_F1="$(run_watch_case "$CASE_F1")"
OUT_F1="$(cat "${CASE_F1}/stdout")"
assert_eq "0" "$RC_F1" "case (f1) newer upstream tag exits 0"
assert_contains "$OUT_F1" "upstream_release_status=newer_available" "case (f1) reports newer_available"

# (f2) Stale >=90d release -> exit 0 + upstream_release_status=stale_90d
CASE_F2="${TMP_ROOT}/case-f2"
setup_fixture_env "$CASE_F2"
printf '{"tag_name":"v0.56.0","published_at":"2026-08-01T00:00:00Z"}\n' > "${CASE_F2}/fixtures/release.body"
RC_F2="$(run_watch_case "$CASE_F2")"
OUT_F2="$(cat "${CASE_F2}/stdout")"
assert_eq "0" "$RC_F2" "case (f2) stale >=90d release exits 0"
assert_contains "$OUT_F2" "upstream_release_status=stale_90d" "case (f2) reports stale_90d"

# (g1) Unreadable API / HTTP 500 -> fail closed
CASE_G1="${TMP_ROOT}/case-g1"
setup_fixture_env "$CASE_G1"
printf '500' > "${CASE_G1}/fixtures/release.code"
printf '500' > "${CASE_G1}/fixtures/pkg_iron_proxy.code"
RC_G1="$(run_watch_case "$CASE_G1")"
OUT_G1="$(cat "${CASE_G1}/stdout")"
assert_eq "1" "$RC_G1" "case (g1) HTTP 500 API fails closed"
assert_contains "$OUT_G1" "status=fail" "case (g1) emits status=fail"
assert_contains "$OUT_G1" "upstream_release_status=error" "case (g1) reports release error"
assert_contains "$OUT_G1" "ghcr_visibility_iron_proxy=http_500" "case (g1) reports http_500 visibility"

# (g2) Grype non-zero exit -> fail closed
CASE_G2="${TMP_ROOT}/case-g2"
setup_fixture_env "$CASE_G2"
printf '2' > "${CASE_G2}/fixtures/grype.exit"
RC_G2="$(run_watch_case "$CASE_G2")"
ERR_G2="$(cat "${CASE_G2}/stderr")"
assert_eq "1" "$RC_G2" "case (g2) grype failure fails closed"
assert_contains "$ERR_G2" "::error::EGRESS_INJECTOR_WATCH_CVE status=scan_error rc=2" "case (g2) reports scan_error"

# (h) Xtrace refusal (bash -x -> exit 78, zero API calls, zero token leak)
CASE_H="${TMP_ROOT}/case-h"
setup_fixture_env "$CASE_H"
RC_H=0
if PATH="${CASE_H}/bin:${PATH}" \
   GITHUB_ACTIONS="false" \
   GH_TOKEN="$SYNTHETIC_TOKEN" \
   RUNNER_TEMP="${CASE_H}/runner_temp" \
   NOW_EPOCH="$FIXED_NOW_EPOCH" \
   STUB_FIXTURES="${CASE_H}/fixtures" \
   STUB_LOG="${CASE_H}/stub.log" \
   bash -x "$WATCH_SCRIPT" >"${CASE_H}/stdout" 2>"${CASE_H}/stderr"; then
  RC_H=0
else
  RC_H=$?
fi
ERR_H="$(cat "${CASE_H}/stderr")"
assert_eq "78" "$RC_H" "case (h) bash -x refuses with exit 78"
assert_file_not_exists "${CASE_H}/stub.log" "case (h) xtrace refusal runs before any API call"
if [[ "$ERR_H" == *"$SYNTHETIC_TOKEN"* ]]; then
  assert_eq "no-token" "leaked" "case (h) xtrace refusal does not leak token"
else
  assert_eq "no-token" "no-token" "case (h) xtrace refusal does not leak token"
fi

MIN_TESTS=47
print_results "$MIN_TESTS"
