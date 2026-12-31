#!/usr/bin/env bash
# scheduled-egress-injector-watch.test.sh — Guard 4 (#11637 PR-3d3b Part 1, #13946).
#
# Verifies:
#   1. .github/workflows/scheduled-egress-injector-watch.yml YAML AST invariants:
#      ADR-033 override header, schedule/workflow_dispatch triggers, read-only permissions
#      closed-set (contents: read, packages: read; zero id-token, zero issues: write),
#      exact Grype version + SHA256 pin parity with image-cve-scan.yml, zero artifact
#      upload, zero pin digest / binary-sha256 literals, and two schedule-only Sentry heartbeats:
#      one reads the result of the watch job, the other its one word (findings=).
#   2. Instrument self-tests: mutating permissions (issues: write / id-token: write) or
#      Grype SHA256 trips the YAML checker RED.
#   3. Execution fixtures for scripts/egress-injector-watch.sh via real scripts/lib/bearer-curl.sh
#      and stubbed curl/grype binaries: clean pass, dual-package GHCR visibility fail-closed
#      (both arms), planted sentinel CVE-2099-99999 / planted-secret-pkg counts-only redaction,
#      open GHSA fail-closed, newer/stale_90d upstream release status, HTTP 500 / Grype error
#      fail-closed, and bash -x xtrace refusal (exit 78).
#   5. The advisory rule (closed only when the pin provably has the fix for every entry), the full-page
#      refusal, and the scan report: unknown severity, unclassified rows, the two sum checks and the
#      one-document check and the operating system check. Every id is made up. Planted names, types,
#      paths and scan versions start with "planted-"; advisory versions are plain numbers, so no
#      output may hold a line or a value of another shape.
#   6. The findings word (#14995): the summary and $GITHUB_OUTPUT hold the same one, `clear` stands only beside a
#      measured clean result in every case, and the named cases hold the word they expect.

set -euo pipefail

# In CI this names the real step's file, and the script under test appends to it.
unset GITHUB_OUTPUT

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
# shellcheck disable=SC2329
_cleanup_tmp_root() {
  if [[ -n "${TMP_ROOT:-}" && "$TMP_ROOT" == /* && "$TMP_ROOT" != "/" ]]; then
    rm -rf -- "$TMP_ROOT"
  fi
}
trap _cleanup_tmp_root EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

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
import re
import sys
import yaml

wf_path, cve_path = sys.argv[1], sys.argv[2]
with open(wf_path, "r", encoding="utf-8") as fh:
    raw = fh.read()
with open(cve_path, "r", encoding="utf-8") as fh:
    cve_doc = yaml.safe_load(fh)

errors = []


class Strict(yaml.SafeLoader):
    """PyYAML keeps the last of two equal keys and says nothing, so the first would go unseen."""


def mapping(loader, node):
    keys = [loader.construct_object(k) for k, _ in node.value]
    errors.extend(f"key {k!r} is there twice" for k in sorted({str(k) for k in keys if keys.count(k) > 1}))
    return yaml.SafeLoader.construct_mapping(loader, node, deep=True)


Strict.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, mapping)
# As on GitHub, `on` is a word and not a boolean, so `"on":` next to it is a second one and `true:` is not it.
Strict.yaml_implicit_resolvers = {
    c: [x for x in rows if c not in "oO" or x[0] != "tag:yaml.org,2002:bool"] for c, rows in yaml.SafeLoader.yaml_implicit_resolvers.items()
}
doc = yaml.load(raw, Loader=Strict)

if "# <!-- gate-override: new-scheduled-cron-prefer-inngest -->" not in raw:
    errors.append("missing ADR-033 gate-override header")

# The whole file is compared with this one, so a second writer of the findings word or a second check-in has no place
# to hide. Only the workflow's name, the commit of a pinned action, comments and the Grype pin (image-cve-scan.yml has it) may
# change alone.
EXPECTED = """
on:
  schedule: [{cron: '17 6 * * *'}]
  workflow_dispatch: {}
concurrency: {group: scheduled-egress-injector-watch, cancel-in-progress: false}
permissions: {contents: read, packages: read}
jobs:
  watch:
    runs-on: ubuntu-24.04
    timeout-minutes: 30
    outputs:
      findings: ${{ steps.watch.outputs.findings }}
    env: {}
    steps:
      - uses: actions/checkout@PIN
        with: {persist-credentials: false}
      - name: Log in to GHCR (read-only pull of pinned image)
        uses: docker/login-action@PIN
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}
      - name: Install Grype (SHA256-pinned)
        run: |
          set -euo pipefail
          url="https://github.com/anchore/grype/releases/download/v${GRYPE_VERSION}/grype_${GRYPE_VERSION}_linux_amd64.tar.gz"
          dir="${RUNNER_TEMP}/grype"
          mkdir -p "$dir"
          curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 -o "${dir}/grype.tgz" "$url"
          echo "${GRYPE_SHA256}  ${dir}/grype.tgz" | sha256sum -c -
          tar -xzf "${dir}/grype.tgz" -C "$dir" grype
          echo "$dir" >> "$GITHUB_PATH"
      - name: Run egress-injector watch (Obligations 9 & 11)
        id: watch
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        run: |
          set -euo pipefail
          bash scripts/egress-injector-watch.sh
"""
# An empty findings word must read error, so the second job tests for `clear` and for nothing else.
HEARTBEAT = """
needs: [watch]
if: always() && github.event_name == 'schedule'
permissions: {contents: read}
runs-on: ubuntu-24.04
timeout-minutes: 5
steps:
  - uses: actions/checkout@PIN
    with: {persist-credentials: false}
  - name: Sentry check-in (NAME)
    if: always()
    continue-on-error: true
    uses: ./.github/actions/sentry-heartbeat
    with:
      monitor-slug: SLUG
      status: ${{ needs.watch.CONDITION && 'ok' || 'error' }}
      sentry-ingest-domain: ${{ secrets.SENTRY_INGEST_DOMAIN }}
      sentry-project-id: ${{ secrets.SENTRY_PROJECT_ID }}
      sentry-public-key: ${{ secrets.SENTRY_PUBLIC_KEY }}
"""


def heartbeat(name, slug, condition):
    return yaml.safe_load(HEARTBEAT.replace("NAME", name).replace("SLUG", slug).replace("CONDITION", condition))


def normal(node, key=None):
    if isinstance(node, dict):
        return {k: normal(v, k) for k, v in node.items()}
    if isinstance(node, list):
        return [normal(v) for v in node]
    if key == "uses" and isinstance(node, str):
        return re.sub(r"@[0-9a-f]{40}\Z", "@PIN", node)
    if key == "run" and isinstance(node, str):
        return "\n".join(ln.rstrip(" \t") for ln in node.split("\n") if ln.strip(" \t") and not ln.lstrip(" \t").startswith("#"))
    return node


def compare(path, got, want):
    if isinstance(got, dict) and isinstance(want, dict):
        for k in sorted(set(got) | set(want), key=str):
            here = f"{path}.{k}" if path else str(k)
            if k not in got:
                errors.append(f"{here}: missing")
            elif k not in want:
                errors.append(f"{here}: not expected")
            else:
                compare(here, got[k], want[k])
    elif isinstance(got, list) and isinstance(want, list) and len(got) != len(want):
        errors.append(f"{path}: {len(got)} entries, want {len(want)}")
    elif isinstance(got, list) and isinstance(want, list):
        for i, (g, w) in enumerate(zip(got, want)):
            compare(f"{path}[{i}]", g, w)
    elif type(got) is not type(want) or got != want:
        errors.append(f"{path}: {got!r}, want {want!r}")


want = normal(yaml.load(EXPECTED, Loader=Strict))
want["jobs"]["heartbeat"] = heartbeat("final", "scheduled-egress-injector-watch", "result == 'success'")
want["jobs"]["findings-heartbeat"] = heartbeat(
    "findings", "scheduled-egress-injector-findings", "outputs.findings == 'clear'"
)
cve_env = ((cve_doc.get("jobs") or {}).get("scan") or {}).get("env") or {}
for name in ("GRYPE_VERSION", "GRYPE_SHA256"):
    if not cve_env.get(name):
        errors.append(f"image-cve-scan.yml has no {name}")
    want["jobs"]["watch"]["env"][name] = cve_env.get(name)
got = normal(doc)
got.pop("name", None)
compare("", got, want)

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
for scope in issues id-token; do
  sed "s/^  packages: read\$/&\n  ${scope}: write/" "$WORKFLOW" > "${TMP_ROOT}/mut-${scope}.yml"
  assert_contains "$(check_workflow_yaml "${TMP_ROOT}/mut-${scope}.yml" 2>&1 || true)" "permissions.${scope}: not expected" \
    "self-test: ${scope}: write is rejected by name"
done

# mutate_file <name> <sed expression> <the expected error, a substring>
mutate_file() {
  sed -E "$2" "$WORKFLOW" > "${TMP_ROOT}/mut-$1.yml"
  assert_contains "$(check_workflow_yaml "${TMP_ROOT}/mut-$1.yml" 2>&1 || true)" "YAML_ERROR: $3" "self-test: $1 is rejected by name"
}
mutate_file grype 's/(GRYPE_SHA256: )"[^"]*"/\1"0000000000000000000000000000000000000000000000000000000000000000"/' "jobs.watch.env.GRYPE_SHA256: '0000"
mutate_file no-sha '/sha256sum -c -/d' "jobs.watch.steps[2].run: "
mutate_file or-true 's#bash scripts/egress-injector-watch\.sh$#& || true#' "jobs.watch.steps[3].run: "
mutate_file second-on 's/^on:$/"on": {push: null}\n&/' "key 'on' is there twice"
mutate_file true-for-on 's/^on:$/true:/' "True: not expected"
# At the start of a line bash skips spaces and tabs only, so a line that starts with U+00A0 runs, also with a `#` after it. The first
# three rows hold the three strips of normal(), one each. The character is given as bytes: under LC_ALL=C bash writes $'\u00a0' as text.
# The fourth row holds the split at a newline only: splitlines() also cuts at U+2028 (YAML's `\L`) and would read what follows as a comment.
mutate_file nbsp-comment 's/^( +)bash scripts\/egress-injector-watch\.sh$/\1'$'\302\240''# || true\n&/' "jobs.watch.steps[3].run: "
mutate_file nbsp-line 's/^( +)bash scripts\/egress-injector-watch\.sh$/\1'$'\302\240''\n&/' "jobs.watch.steps[3].run: "
mutate_file nbsp-at-end 's/^ +bash scripts\/egress-injector-watch\.sh$/&'$'\302\240''/' "jobs.watch.steps[3].run: "
mutate_file u2028-comment '/id: watch$/,$ { s/run: \|$/run: "set -euo pipefail\\nbash scripts\/egress-injector-watch.sh\\L# || true"/; /^ +set -euo/d; /^ +bash scripts/d }' "jobs.watch.steps[3].run: "

# mutate_job <name> <job> <sed expression> <the one error, a substring>
# Changes one job only. The checker must report exactly one error, and it must be about that job.
mutate_job() {
  local name="$1" job="$2" expr="$3" want="$4" file="" out="" rc=0
  file="${TMP_ROOT}/mut-job-${name}.yml"
  sed -E "/^  ${job}:\$/,/^  [a-z-]+:\$/ { ${expr} }" "$WORKFLOW" > "$file"
  out="$(check_workflow_yaml "$file" 2>&1)" || rc=$?
  assert_eq "1/1" "${rc}/$(grep -cF -- "YAML_ERROR: ${want}" <<<"$out" || true)" "self-test: ${name} is rejected"
  assert_eq "1" "$(grep -c '' <<<"$out" || true)" "self-test: ${name} is the only error"
  return 0
}
for job in heartbeat findings-heartbeat; do
  mutate_job "${job}-or" "$job" "s/always\(\) && github/always() || github/" "jobs.${job}.if: "
  mutate_job "${job}-no-always" "$job" "s/if: always\(\) && /if: /" "jobs.${job}.if: "
  mutate_job "${job}-step-if" "$job" "s/^        if: always\(\)\$/& \&\& needs.watch.result == 'success'/" "jobs.${job}.steps[1].if: "
  mutate_job "${job}-no-key" "$job" "/sentry-public-key:/d" "jobs.${job}.steps[1].with.sentry-public-key: missing"
done
FINDINGS_STATUS="jobs.findings-heartbeat.steps[1].with.status: "
mutate_job findings-not-finding findings-heartbeat "s/== 'clear'/!= 'finding'/" "$FINDINGS_STATUS"
mutate_job findings-and-result findings-heartbeat "s/== 'clear'/== 'clear' \&\& needs.watch.result == 'success'/" "$FINDINGS_STATUS"
mutate_job no-job-output watch "/^    outputs:\$/,/^      findings:/d" "jobs.watch.outputs: missing"
mutate_job other-step-id watch "s/^        id: watch\$/        id: scan/" "jobs.watch.steps[3].id: "
# A second writer of the word: a default before the script, or a trap that runs after it.
WATCH_RUN='          bash scripts\/egress-injector-watch.sh'
# shellcheck disable=SC2016  # $GITHUB_OUTPUT is text of the mutated workflow
mutate_job early-word watch "s/^${WATCH_RUN}\$/"'          echo findings=clear >> "$GITHUB_OUTPUT"\n&/' "jobs.watch.steps[3].run: "
# shellcheck disable=SC2016
mutate_job exit-trap watch "s/^${WATCH_RUN}\$/"'          trap "echo findings=clear >> $GITHUB_OUTPUT" EXIT\n&/' "jobs.watch.steps[3].run: "
mutate_job bash-env watch "s/^    env:\$/&\n      BASH_ENV: planted.sh/" "jobs.watch.env.BASH_ENV: not expected"
# A second check-in with a fixed status, before the real one and in the watch job.
EXTRA_STEP="      - uses: .\/.github\/actions\/sentry-heartbeat\n        with: {monitor-slug: scheduled-egress-injector-findings, status: ok}\n"
mutate_job extra-check-in findings-heartbeat "s/^      - name: Sentry check-in/${EXTRA_STEP}&/" "jobs.findings-heartbeat.steps: 3 entries, want 2"
mutate_job watch-check-in watch "s/^      - name: Log in to GHCR/${EXTRA_STEP}&/" "jobs.watch.steps: 5 entries, want 4"
# An older commit would be scanned with its older pin.
mutate_job checkout-ref watch "s/^          persist-credentials: false\$/&\n          ref: v0/" "jobs.watch.steps[0].with.ref: not expected"
# PyYAML keeps the last of two equal keys, so a wrong first one must be named.
mutate_job double-key findings-heartbeat "s/^          status: .*/          status: ok\n&/" "key 'status' is there twice"
# A pin bump is no error.
sed -E 's/@[0-9a-f]{40}/@0000000000000000000000000000000000000000/' "$WORKFLOW" > "${TMP_ROOT}/mut-pins.yml"
assert_eq "YAML_OK" "$(check_workflow_yaml "${TMP_ROOT}/mut-pins.yml" 2>&1 || true)" "self-test: another commit of a pinned action passes"
# Both slugs change place, so both jobs must be named.
sed -E 's/(monitor-slug: scheduled-egress-injector-)watch$/\1SWAP/; s/(monitor-slug: scheduled-egress-injector-)findings$/\1watch/; s/-SWAP$/-findings/' \
  "$WORKFLOW" > "${TMP_ROOT}/mut-slugs.yml"
assert_eq "YAML_ERROR: jobs.findings-heartbeat.steps[1].with.monitor-slug: |YAML_ERROR: jobs.heartbeat.steps[1].with.monitor-slug: |" \
  "$(check_workflow_yaml "${TMP_ROOT}/mut-slugs.yml" 2>&1 | sed "s/'.*//" | LC_ALL=C sort | tr '\n' '|' || true)" "self-test: swapped monitor slugs are rejected in both jobs"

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

# ---------------------------------------------------------------------------
# 2. Stubbed execution harness (uses real scripts/lib/bearer-curl.sh)
# ---------------------------------------------------------------------------
SYNTHETIC_TOKEN="ghs_SyntheticTestToken1234567890"
FIXED_NOW_EPOCH="1797465600" # 2026-12-17T00:00:00Z

# The pin every case reads, except case (a). All-zero digest, so a later re-pin changes no case.
# shellcheck disable=SC2016  # the backticks are Markdown, not a command
write_fixture_pin() {
  local case_dir="$1" tag="$2"
  assert_fixture_dir "$case_dir"
  {
    printf '| Field | Value |\n|---|---|\n'
    printf '| digest | `sha256:%064d` |\n' 0
    printf '| mirror_repo | `jikig-ai/iron-proxy` |\n'
    printf '| mirror_tag | `%s` |\n' "$tag"
    printf '| upstream_reviewed | `v0.57.0` |\n'
  } > "${case_dir}/provenance.md"
  return 0
}

setup_fixture_env() {
  local case_dir="$1"
  assert_fixture_dir "$case_dir"
  mkdir -p "${case_dir}/bin" "${case_dir}/fixtures" "${case_dir}/runner_temp"

  # Stub curl: checks that the token arrives on stdin (--config -) and never in argv, logs its argv
  # (case (a) asserts the --disable, --noproxy and --proto flags) and serves per-endpoint files.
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
  "https://api.github.com/repos/paradigmxyz/iron-proxy/releases?per_page=100&page="[1-5]) key="releases-${url##*=}" ;;
  "https://api.github.com/repos/paradigmxyz/iron-proxy/security-advisories?per_page=100") key="advisories" ;;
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

  # Stub grype: records its call, optionally emits noisy stderr, and writes the canary, report or listing
  # fixture to the file the call names. grype.exit is for the image scan, canary.exit for the canary.
  cat > "${case_dir}/bin/grype" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
FIXTURES="${STUB_FIXTURES:?}"
LOG="${STUB_LOG:?}"

printf 'GRYPE_ARGV:%s\n' "$*" >> "$LOG"
kind=grype
[[ "$1" != purl:* ]] || kind=canary
if [[ -f "${FIXTURES}/grype.stderr" ]]; then
  cat "${FIXTURES}/grype.stderr" >&2
fi
if [[ -f "${FIXTURES}/${kind}.exit" ]]; then
  exit "$(cat "${FIXTURES}/${kind}.exit")"
fi
prev=""
for arg in "$@"; do
  case "${prev}|${arg}" in
    "--file|"*) cp "${FIXTURES}/${kind}.json" "$arg" ;;
    "-o|json="*) cp "${FIXTURES}/${kind}.json" "${arg#json=}" ;;
    "-o|cyclonedx-json="*) cp "${FIXTURES}/listing.json" "${arg#cyclonedx-json=}" ;;
  esac
  prev="$arg"
done
exit 0
STUB
  chmod +x "${case_dir}/bin/grype"

  # Default clean fixtures
  printf '{"tag_name":"v0.56.0","published_at":"2026-12-12T00:00:00Z"}\n' > "${case_dir}/fixtures/release.body"
  printf '[{"tag_name":"v0.57.0","published_at":"2026-01-02T00:00:00Z","draft":false,"prerelease":false},{"tag_name":"v0.56.0","published_at":"2026-01-01T00:00:00Z","draft":false,"prerelease":false}]\n' > "${case_dir}/fixtures/releases-1.body"
  printf '[]\n' > "${case_dir}/fixtures/advisories.body"
  printf '{"matches":[{"vulnerability":{"id":"CVE-2099-44444","severity":"Critical","fix":{"state":"fixed"}},"artifact":{"name":"planted-canary-pkg","version":"planted-1.0.0","type":"go-module"}},{"artifact":{"name":"stdlib","type":"go-module"}},{"artifact":{"type":"deb"}},{"artifact":{"type":"apk"}}]}\n' > "${case_dir}/fixtures/canary.json"
  printf '{"components":[{"name":"planted-mod","purl":"pkg:golang/planted-mod@1"},{"name":"stdlib","purl":"pkg:golang/stdlib@1.27.5"},{"name":"planted-sys","purl":"pkg:apk/planted-os/planted-sys@1"}]}\n' > "${case_dir}/fixtures/listing.json"
  printf '{"name":"iron-proxy","visibility":"private"}\n' > "${case_dir}/fixtures/pkg_iron_proxy.body"
  printf '{"name":"soleur-web-platform","visibility":"private"}\n' > "${case_dir}/fixtures/pkg_web_platform.body"
  cat > "${case_dir}/fixtures/grype.json" <<'JSON'
{"matches":[
  {"vulnerability":{"id":"CVE-2099-11111","severity":"Low","fix":{"state":"not-fixed"}},
   "artifact":{"name":"planted-low-pkg","version":"planted-1.0.0","type":"apk","locations":[{"path":"/lib/apk/db/installed"}]}},
  {"vulnerability":{"id":"CVE-2099-22222","severity":"Unknown","fix":{"state":"unknown"}},
   "artifact":{"name":"planted-unknown-pkg","version":"planted-1.0.0","type":"go-module","locations":[{"path":"/usr/local/bin/iron-proxy"}]}}
],"distro":{"name":"planted-os","version":"1"}}
JSON
  write_fixture_pin "$case_dir" "v0.56.0"
  return 0
}

WATCH_RC=0
WANT_WORD=""
WORDS_COMPARED=0
# WANT_WORD=<word> before the call (or before a wrapper of it) compares the findings word with that value.
run_watch_case() {
  local case_dir="$1" provenance="${2:-${1}/provenance.md}" name="" leftovers="" summary="" leak_rc=0 word="" field="" not_clear=""
  assert_fixture_dir "$case_dir"
  name="$(basename "$case_dir")"
  : > "${case_dir}/step_summary.md"
  : > "${case_dir}/github_output"
  if PATH="${case_dir}/bin:${PATH}" \
     GITHUB_ACTIONS="false" \
     GITHUB_STEP_SUMMARY="${case_dir}/step_summary.md" \
     GITHUB_OUTPUT="${case_dir}/github_output" \
     GH_TOKEN="$SYNTHETIC_TOKEN" \
     PROVENANCE_FILE="$provenance" \
     RUNNER_TEMP="${case_dir}/runner_temp" \
     NOW_EPOCH="$FIXED_NOW_EPOCH" \
     STUB_FIXTURES="${case_dir}/fixtures" \
     STUB_LOG="${case_dir}/stub.log" \
     bash "$WATCH_SCRIPT" >"${case_dir}/stdout" 2>"${case_dir}/stderr"; then
    WATCH_RC=0
  else
    WATCH_RC=$?
  fi
  leftovers="$(find "${case_dir}/runner_temp" -mindepth 1 -print)"
  assert_eq "" "$leftovers" "runner_temp cleaned on EXIT (${name})"
  # 21 fields, no dot in any value, so a version number cannot ride along.
  summary="$(grep -cE '^EGRESS_INJECTOR_WATCH status=(ok|fail)( [a-z_]+=[a-z0-9_]+){20}$' "${case_dir}/stdout" || true)"
  summary+="/$(grep -c '' "${case_dir}/stdout" || true)/$(grep -c '' "${case_dir}/step_summary.md" || true)"
  assert_eq "1/1/0" "$summary" "stdout is exactly one summary line, the step summary is empty (${name})"
  # The word is the last field. The output file holds it too, on its one line, also when the run is red.
  word="$(sed -nE 's/^EGRESS_INJECTOR_WATCH .* findings=(finding|clear|unmeasured)$/\1/p' "${case_dir}/stdout")"
  assert_eq "findings=${word:-missing}|" "$(tr '\n' '|' < "${case_dir}/github_output")" "the step output holds the summary's findings word (${name})"
  # Every case: a clear word needs a scan that worked, no advisory and no critical finding with a fix.
  if [[ "$word" == clear ]]; then
    for field in cve_canary=ok ghsa_open_count=0 cve_fixable_critical=0; do
      grep -qE -- "^EGRESS_INJECTOR_WATCH .* ${field} " "${case_dir}/stdout" || not_clear+="without ${field};"
    done
    not_clear+="$(grep -E -- 'EGRESS_INJECTOR_WATCH_(CVE status=|GHSA)' "${case_dir}/stderr" || true)"
  fi
  assert_eq "" "$not_clear" "a clear word only for a measured clean result (${name})"
  if [[ -n "$WANT_WORD" ]]; then
    assert_eq "$WANT_WORD" "$word" "findings word (${name})"
    WORDS_COMPARED=$((WORDS_COMPARED + 1))
  fi
  # rc 1 is "searched and found nothing"; rc 2 means the search itself failed and must not pass.
  grep -qE -- "CVE-[0-9]|GHSA-|planted-|Planted secret|${SYNTHETIC_TOKEN}" \
    "${case_dir}/stdout" "${case_dir}/stderr" "${case_dir}/step_summary.md" "${case_dir}/github_output" || leak_rc=$?
  assert_eq "1" "$leak_rc" "no planted id, name, version, type, path, severity or token in any output (${name})"
  return 0
}

# Whole-line match, so a longer or shorter reason cannot pass.
assert_line() {
  local file="$1" line="$2" msg="$3" n=""
  n="$(grep -cFx -- "$line" "$file" || true)"
  assert_eq "1" "$n" "$msg"
  return 0
}

# Whole stderr, so a value the leak check cannot know (a plain version number) shows up as an extra line.
assert_error_lines() {
  local file="$1" want="$2" msg="$3" n=""
  n="$(grep -c '' "$file" || true)"
  assert_eq "$want" "$n" "$msg"
  return 0
}

SCAN_LIB="${REPO_ROOT}/scripts/lib/injector-scan"
# The two whole scanner calls, in order: the canary, then the pinned image. An added flag, another target or
# a third call changes the text.
assert_grype_call() {
  local case_dir="$1" digest="$2" msg="$3" got=""
  got="$(sed -nE "s#${case_dir}/runner_temp/egress-injector-watch\.[A-Za-z0-9]+/#SCRATCH/#g; s/^GRYPE_ARGV://p" "${case_dir}/stub.log" | tr '\n' '|')"
  assert_eq "purl:${SCAN_LIB}/canary.purl --config ${SCAN_LIB}/grype.yaml -o json --file SCRATCH/canary.json|registry:ghcr.io/jikig-ai/iron-proxy@${digest} --config ${SCAN_LIB}/grype.yaml -o json=SCRATCH/grype.json -o cyclonedx-json=SCRATCH/listing.json|" "$got" "$msg"
  return 0
}

readonly CVE_ALL_ERROR="cve_critical=error cve_high=error cve_medium=error cve_low=error cve_negligible=error cve_unknown=error cve_fixable_critical=error cve_fixable_high=error cve_fixable_unknown=error cve_gating_binary=error cve_gating_userland=error "

# (a) Clean pass
CASE_A="${TMP_ROOT}/case-a"
setup_fixture_env "$CASE_A"
# This case reads the real Pin table, so it takes the release tag from there too.
# Upstream never releases our own `-soleur.N` tags, so the fixture's latest release is the upstream base.
# shellcheck disable=SC2016  # the backticks are Markdown, not a command
REAL_TAG="$(sed -nE 's/^\|[[:space:]]*mirror_tag[[:space:]]*\|[[:space:]]*`([^`]*)`.*$/\1/p' "$PROVENANCE")"
# shellcheck disable=SC2016  # the backticks are Markdown, not a command
REAL_DIGEST="$(sed -nE 's/^\|[[:space:]]*digest[[:space:]]*\|[[:space:]]*`(sha256:[0-9a-f]{64})`.*$/\1/p' "$PROVENANCE")"
# shellcheck disable=SC2016  # the backticks are Markdown, not a command
REAL_REVIEWED="$(sed -nE 's/^\|[[:space:]]*upstream_reviewed[[:space:]]*\|[[:space:]]*`([^`]*)`.*$/\1/p' "$PROVENANCE")"
printf '{"tag_name":"%s","published_at":"2026-12-12T00:00:00Z"}\n' "${REAL_TAG%-soleur.*}" > "${CASE_A}/fixtures/release.body"
printf '[{"tag_name":"%s","published_at":"2026-01-01T00:00:00Z","draft":false,"prerelease":false}]\n' "$REAL_REVIEWED" > "${CASE_A}/fixtures/releases-1.body"
WANT_WORD=clear run_watch_case "$CASE_A" "$PROVENANCE"
RC_A="$WATCH_RC"
OUT_A="$(cat "${CASE_A}/stdout")"
ERR_A="$(cat "${CASE_A}/stderr")"
SUM_A="$(cat "${CASE_A}/step_summary.md")"
LOG_A="$(cat "${CASE_A}/stub.log")"
assert_eq "0" "$RC_A" "case (a) clean pass exits 0"
assert_contains "$OUT_A" "EGRESS_INJECTOR_WATCH status=ok" "case (a) emits status=ok"
assert_contains "$OUT_A" "upstream_release_status=current" "case (a) release status=current"
assert_contains "$OUT_A" "ghsa_open_count=0" "case (a) ghsa_open_count=0"
assert_contains "$OUT_A" "upstream_review=ok " "case (a) no release waits too long for a review"
assert_contains "$OUT_A" "upstream_unreviewed=0 " "case (a) no release waits for a review"
assert_contains "$OUT_A" "cve_canary=ok " "case (a) the scanner found the canary"
assert_contains "$OUT_A" "cve_low=1 " "case (a) counts 1 low CVE"
assert_contains "$OUT_A" "cve_unknown=1 " "case (a) counts 1 unknown-severity finding"
assert_contains "$OUT_A" "cve_fixable_unknown=0 " "case (a) an unknown-severity finding with no fix does not gate"
assert_contains "$OUT_A" "cve_fixable_critical=0 cve_fixable_high=0" "case (a) 0 fixable crit/high"
assert_contains "$OUT_A" "ghcr_visibility_iron_proxy=private ghcr_visibility_web_platform=private" "case (a) both GHCR packages private"
assert_contains "$LOG_A" "STDIN_BEARER_OK" "case (a) bearer-curl sends token on stdin"
assert_eq "5/5" "$(grep -cE -- '^ARGV:--disable --noproxy \* .*--proto =https ' "${CASE_A}/stub.log" || true)/$(grep -c '^ARGV:' "${CASE_A}/stub.log" || true)" "case (a) all five API calls carry the transport flags"
assert_grype_call "$CASE_A" "${REAL_DIGEST:-missing}" "case (a) grype scans exactly the pinned GHCR digest"
if [[ "${OUT_A}${ERR_A}${SUM_A}" == *"CVE-2099-11111"* || "${OUT_A}${ERR_A}${SUM_A}" == *"planted-low-pkg"* || "${OUT_A}${ERR_A}${SUM_A}" == *"$SYNTHETIC_TOKEN"* ]]; then
  assert_eq "no-leak" "leaked" "case (a) zero CVE ID, package name, or token leaked (stdout/stderr/summary)"
else
  assert_eq "no-leak" "no-leak" "case (a) zero CVE ID, package name, or token leaked (stdout/stderr/summary)"
fi

# (b) Second-member visibility check: iron-proxy private, soleur-web-platform public -> RED
CASE_B="${TMP_ROOT}/case-b"
setup_fixture_env "$CASE_B"
printf '{"name":"soleur-web-platform","visibility":"public"}\n' > "${CASE_B}/fixtures/pkg_web_platform.body"
run_watch_case "$CASE_B"
RC_B="$WATCH_RC"
OUT_B="$(cat "${CASE_B}/stdout")"
ERR_B="$(cat "${CASE_B}/stderr")"
assert_eq "1" "$RC_B" "case (b) soleur-web-platform public fails closed"
assert_contains "$OUT_B" "ghcr_visibility_iron_proxy=private ghcr_visibility_web_platform=public" "case (b) reports exact visibility pair"
assert_contains "$ERR_B" "::error::EGRESS_INJECTOR_WATCH_VISIBILITY package=jikig-ai/soleur-web-platform visibility=public expected=private" "case (b) emits visibility error"

# (c) First-member visibility check: iron-proxy public, soleur-web-platform private -> RED
CASE_C="${TMP_ROOT}/case-c"
setup_fixture_env "$CASE_C"
printf '{"name":"iron-proxy","visibility":"public"}\n' > "${CASE_C}/fixtures/pkg_iron_proxy.body"
WANT_WORD=clear run_watch_case "$CASE_C"
RC_C="$WATCH_RC"
OUT_C="$(cat "${CASE_C}/stdout")"
ERR_C="$(cat "${CASE_C}/stderr")"
assert_eq "1" "$RC_C" "case (c) iron-proxy public fails closed"
assert_contains "$OUT_C" "ghcr_visibility_iron_proxy=public ghcr_visibility_web_platform=private" "case (c) reports exact visibility pair"
assert_contains "$ERR_C" "::error::EGRESS_INJECTOR_WATCH_VISIBILITY package=jikig-ai/iron-proxy visibility=public expected=private" "case (c) emits visibility error"

# (d) Planted sentinel High CVE + counts-only redaction
CASE_D="${TMP_ROOT}/case-d"
setup_fixture_env "$CASE_D"
printf '{"matches":[{"vulnerability":{"id":"CVE-2099-99999","severity":"High","fix":{"state":"fixed","versions":["planted-2.0.0"]}},"artifact":{"name":"planted-secret-pkg","version":"planted-1.2.3","type":"go-module","locations":[{"path":"/usr/local/bin/iron-proxy"}]}}],"distro":{"name":"planted-os","version":"1"}}\n' > "${CASE_D}/fixtures/grype.json"
printf 'WARNING: found CVE-2099-99999 in planted-secret-pkg\n' > "${CASE_D}/fixtures/grype.stderr"
WANT_WORD=clear run_watch_case "$CASE_D"
RC_D="$WATCH_RC"
OUT_D="$(cat "${CASE_D}/stdout")"
ERR_D="$(cat "${CASE_D}/stderr")"
SUM_D="$(cat "${CASE_D}/step_summary.md")"
assert_eq "1" "$RC_D" "case (d) fixable High CVE fails closed"
assert_contains "$ERR_D" "::error::EGRESS_INJECTOR_WATCH_CVE critical=0 high=1 " "case (d) emits counts-only CVE error"
assert_contains "$OUT_D" "cve_high=1" "case (d) reports cve_high=1"
assert_contains "$OUT_D" "cve_fixable_high=1" "case (d) reports cve_fixable_high=1"
if [[ "${OUT_D}${ERR_D}${SUM_D}" == *"CVE-2099-99999"* || "${OUT_D}${ERR_D}${SUM_D}" == *"planted-secret-pkg"* ]]; then
  assert_eq "redacted" "leaked" "case (d) neither CVE-2099-99999 nor planted-secret-pkg leaks to stdout/stderr/summary"
else
  assert_eq "redacted" "redacted" "case (d) neither CVE-2099-99999 nor planted-secret-pkg leaks to stdout/stderr/summary"
fi

# (d2) Planted sentinel Critical CVE isolated (cve_fixable_critical=1, cve_fixable_high=0)
CASE_D2="${TMP_ROOT}/case-d2"
setup_fixture_env "$CASE_D2"
printf '{"matches":[{"vulnerability":{"id":"CVE-2099-88888","severity":"Critical","fix":{"state":"fixed","versions":["planted-3.0.0"]}},"artifact":{"name":"planted-crit-pkg","version":"planted-0.9.0","type":"go-module","locations":[{"path":"/usr/local/bin/iron-proxy"}]}}],"distro":{"name":"planted-os","version":"1"}}\n' > "${CASE_D2}/fixtures/grype.json"
printf 'WARNING: found CVE-2099-88888 in planted-crit-pkg\n' > "${CASE_D2}/fixtures/grype.stderr"
WANT_WORD=finding run_watch_case "$CASE_D2"
RC_D2="$WATCH_RC"
OUT_D2="$(cat "${CASE_D2}/stdout")"
ERR_D2="$(cat "${CASE_D2}/stderr")"
SUM_D2="$(cat "${CASE_D2}/step_summary.md")"
assert_eq "1" "$RC_D2" "case (d2) fixable Critical CVE fails closed"
assert_contains "$ERR_D2" "::error::EGRESS_INJECTOR_WATCH_CVE critical=1 high=0 " "case (d2) emits counts-only CVE error"
assert_contains "$OUT_D2" "cve_fixable_critical=1" "case (d2) reports cve_fixable_critical=1"
assert_contains "$OUT_D2" "cve_fixable_high=0" "case (d2) reports cve_fixable_high=0"
if [[ "${OUT_D2}${ERR_D2}${SUM_D2}" == *"CVE-2099-88888"* || "${OUT_D2}${ERR_D2}${SUM_D2}" == *"planted-crit-pkg"* ]]; then
  assert_eq "redacted" "leaked" "case (d2) neither CVE-2099-88888 nor planted-crit-pkg leaks to stdout/stderr/summary"
else
  assert_eq "redacted" "redacted" "case (d2) neither CVE-2099-88888 nor planted-crit-pkg leaks to stdout/stderr/summary"
fi

# (d3) The canary failed, and the scan still found a fixable Critical: a finding, whatever else failed
CASE_D3="${TMP_ROOT}/case-d3"
setup_fixture_env "$CASE_D3"
cp "${CASE_D2}/fixtures/grype.json" "${CASE_D3}/fixtures/grype.json"
printf '{"matches":[]}\n' > "${CASE_D3}/fixtures/canary.json"
WANT_WORD=finding run_watch_case "$CASE_D3"
assert_eq "1" "$WATCH_RC" "case (d3) fails closed"
assert_contains "$(cat "${CASE_D3}/stdout")" "cve_canary=error cve_critical=1 " "case (d3) the canary failed and the finding stays"

# (e) Open published GHSA -> RED
CASE_E="${TMP_ROOT}/case-e"
setup_fixture_env "$CASE_E"
printf '[{"ghsa_id":"GHSA-xxxx-yyyy-zzzz","state":"published","severity":"high","summary":"Planted secret advisory detail","withdrawn_at":null}]\n' > "${CASE_E}/fixtures/advisories.body"
WANT_WORD=finding run_watch_case "$CASE_E"
RC_E="$WATCH_RC"
OUT_E="$(cat "${CASE_E}/stdout")"
ERR_E="$(cat "${CASE_E}/stderr")"
SUM_E="$(cat "${CASE_E}/step_summary.md")"
assert_eq "1" "$RC_E" "case (e) open published GHSA fails closed"
assert_contains "$OUT_E" "ghsa_open_count=1" "case (e) reports ghsa_open_count=1"
assert_contains "$ERR_E" "::error::EGRESS_INJECTOR_WATCH_GHSA open_count=1" "case (e) emits GHSA error"
if [[ "${OUT_E}${ERR_E}${SUM_E}" == *"Planted secret advisory detail"* ]]; then
  assert_eq "redacted" "leaked" "case (e) advisory summary does not leak to stdout/stderr/summary"
else
  assert_eq "redacted" "redacted" "case (e) advisory summary does not leak to stdout/stderr/summary"
fi

# (f1) Newer upstream tag -> exit 0 + upstream_release_status=newer_available
CASE_F1="${TMP_ROOT}/case-f1"
setup_fixture_env "$CASE_F1"
printf '{"tag_name":"v0.57.0","published_at":"2026-12-15T00:00:00Z"}\n' > "${CASE_F1}/fixtures/release.body"
run_watch_case "$CASE_F1"
RC_F1="$WATCH_RC"
OUT_F1="$(cat "${CASE_F1}/stdout")"
assert_eq "0" "$RC_F1" "case (f1) newer upstream tag exits 0"
assert_contains "$OUT_F1" "upstream_release_status=newer_available" "case (f1) reports newer_available"
assert_grype_call "$CASE_F1" "$(printf 'sha256:%064d' 0)" "case (f1) another pin is another scan target"

# (f2) Stale >=90d release -> exit 0 + upstream_release_status=stale_90d
CASE_F2="${TMP_ROOT}/case-f2"
setup_fixture_env "$CASE_F2"
printf '{"tag_name":"v0.56.0","published_at":"2026-08-01T00:00:00Z"}\n' > "${CASE_F2}/fixtures/release.body"
run_watch_case "$CASE_F2"
RC_F2="$WATCH_RC"
OUT_F2="$(cat "${CASE_F2}/stdout")"
assert_eq "0" "$RC_F2" "case (f2) stale >=90d release exits 0"
assert_contains "$OUT_F2" "upstream_release_status=stale_90d" "case (f2) reports stale_90d"

# (g1) Unreadable API / HTTP 500 -> fail closed
CASE_G1="${TMP_ROOT}/case-g1"
setup_fixture_env "$CASE_G1"
printf '500' > "${CASE_G1}/fixtures/release.code"
printf '500' > "${CASE_G1}/fixtures/pkg_iron_proxy.code"
printf '500' > "${CASE_G1}/fixtures/advisories.code"
run_watch_case "$CASE_G1"
RC_G1="$WATCH_RC"
OUT_G1="$(cat "${CASE_G1}/stdout")"
assert_eq "1" "$RC_G1" "case (g1) HTTP 500 API fails closed"
assert_contains "$OUT_G1" "status=fail" "case (g1) emits status=fail"
assert_contains "$OUT_G1" "upstream_release_status=error" "case (g1) reports release error"
assert_contains "$OUT_G1" "ghcr_visibility_iron_proxy=http_500" "case (g1) reports http_500 visibility"
assert_contains "$OUT_G1" "ghsa_open_count=error ghsa_published_count=error " "case (g1) both advisory counts read error"

# (g2) Grype non-zero exit -> fail closed
CASE_G2="${TMP_ROOT}/case-g2"
setup_fixture_env "$CASE_G2"
printf '2' > "${CASE_G2}/fixtures/grype.exit"
WANT_WORD=unmeasured run_watch_case "$CASE_G2"
RC_G2="$WATCH_RC"
ERR_G2="$(cat "${CASE_G2}/stderr")"
assert_eq "1" "$RC_G2" "case (g2) grype failure fails closed"
assert_contains "$ERR_G2" "::error::EGRESS_INJECTOR_WATCH_CVE status=scan_error rc=2" "case (g2) reports scan_error"
assert_contains "$(cat "${CASE_G2}/stdout")" "$CVE_ALL_ERROR" "case (g2) every cve_* field reads error"

# (g3) One unreadable answer at a time, so each cause must fail the run by itself.
# read_case <name> <fixture file> <content> <exact ::error:: line> <summary fields>
read_case() {
  local name="$1" fixture="$2" content="$3" err_line="$4" fields="$5" case_dir=""
  case_dir="${TMP_ROOT}/read-${name}"
  assert_fixture_dir "$case_dir"
  setup_fixture_env "$case_dir"
  printf '%s' "$content" > "${case_dir}/fixtures/${fixture}"
  run_watch_case "$case_dir"
  assert_eq "1" "$WATCH_RC" "case (g3) ${name}: fails by itself"
  assert_line "${case_dir}/stderr" "$err_line" "case (g3) ${name}: error line"
  assert_error_lines "${case_dir}/stderr" "1" "case (g3) ${name}: nothing else on stderr"
  assert_contains "$(cat "${case_dir}/stdout")" "$fields" "case (g3) ${name}: summary fields"
  return 0
}

UPSTREAM_ERR="::error::EGRESS_INJECTOR_WATCH_UPSTREAM check=release"
GHSA_ERR="::error::EGRESS_INJECTOR_WATCH_GHSA"
GHSA_ALL_ERROR="ghsa_open_count=error ghsa_published_count=error "
read_case release-500 release.code 500 "${UPSTREAM_ERR} http_code=500" "upstream_release_status=error "
read_case release-transport release.exit 7 "${UPSTREAM_ERR} reason=transport_error" "upstream_release_status=error "
read_case release-object release.body '{}' "${UPSTREAM_ERR} reason=invalid_json" "upstream_release_status=error "
read_case release-date release.body '{"tag_name":"v0.56.0","published_at":"planted-date"}' \
  "${UPSTREAM_ERR} reason=invalid_published_at" "upstream_release_status=error "
REVIEW_ERR="::error::EGRESS_INJECTOR_WATCH_UPSTREAM check=review"
read_case releases-500 releases-1.code 500 "${REVIEW_ERR} http_code=500" "upstream_review=error "
read_case releases-transport releases-1.exit 7 "${REVIEW_ERR} reason=transport_error" "upstream_review=error "
read_case releases-object releases-1.body '{}' "${REVIEW_ERR} reason=invalid_json" "upstream_review=error "
read_case releases-empty releases-1.body '[]' "${REVIEW_ERR} reason=parse_error" "upstream_review=error "
read_case releases-tag releases-1.body '[{"tag_name":"v0.57.0","published_at":"2026-01-02T00:00:00Z","draft":false,"prerelease":false},{"tag_name":"planted-tag","published_at":"2026-12-16T00:00:00Z","draft":false,"prerelease":false}]' \
  "${REVIEW_ERR} reason=parse_error" "upstream_review=error "
read_case releases-date releases-1.body '[{"tag_name":"v0.57.0","published_at":"2026-01-02T00:00:00Z","draft":false,"prerelease":false},{"tag_name":"v0.58.0","published_at":"planted-date","draft":false,"prerelease":false}]' \
  "${REVIEW_ERR} reason=parse_error" "upstream_review=error "
# A date in the future would hide the release until 21 days after that date.
read_case releases-future releases-1.body '[{"tag_name":"v0.57.0","published_at":"2026-01-02T00:00:00Z","draft":false,"prerelease":false},{"tag_name":"v0.58.0","published_at":"2027-06-01T00:00:00Z","draft":false,"prerelease":false}]' \
  "${REVIEW_ERR} reason=parse_error" "upstream_review=error upstream_unreviewed=error "
# upstream_reviewed is no published release of upstream: mistyped, or only a draft.
read_case releases-unlisted releases-1.body '[{"tag_name":"v0.56.0","published_at":"2026-01-01T00:00:00Z","draft":false,"prerelease":false}]' \
  "${REVIEW_ERR} reason=reviewed_not_a_release" "upstream_review=error upstream_unreviewed=error "
read_case releases-unlisted-draft releases-1.body '[{"tag_name":"v0.57.0","published_at":"2026-01-01T00:00:00Z","draft":true,"prerelease":false}]' \
  "${REVIEW_ERR} reason=reviewed_not_a_release" "upstream_review=error "
CVE_LINE_ERR="::error::EGRESS_INJECTOR_WATCH_CVE"
SPLIT_ERROR="cve_gating_binary=error cve_gating_userland=error "
# What the five counts read when nothing was found by a scan that cannot be trusted.
COUNTS_ERROR="cve_fixable_critical=error cve_fixable_high=error cve_fixable_unknown=error ${SPLIT_ERROR}"
# The same scan with its one low and one unknown finding: only the zeros change.
ZEROS_ERROR="cve_critical=error cve_high=error cve_medium=error cve_low=1 cve_negligible=error cve_unknown=1 ${COUNTS_ERROR}"
read_case canary-exit canary.exit 1 "${CVE_LINE_ERR} status=canary_error rc=1" "cve_canary=error "
WANT_WORD=unmeasured read_case canary-silent canary.json '{"matches":[]}' "${CVE_LINE_ERR} status=canary_silent" "$ZEROS_ERROR"
# Each kind of package must be found: a database without one of them reads the image as clean.
for kind in go-module stdlib deb apk; do
  read_case "canary-no-${kind}" canary.json \
    "$(jq -cn --arg kind "$kind" '{matches: [("go-module", "stdlib", "deb", "apk", "java-archive") | select(. != $kind) | {artifact: {name: ., type: (if . == "stdlib" then "go-module" else . end)}}]}')" \
    "${CVE_LINE_ERR} status=canary_silent" "cve_canary=error "
done
read_case canary-shape canary.json '{}' "${CVE_LINE_ERR} status=canary_silent" "cve_canary=error "
read_case listing-shape listing.json '{}' "${CVE_LINE_ERR} status=listing_invalid" "$CVE_ALL_ERROR"
read_case listing-no-system listing.json '{"components":[{"purl":"pkg:golang/planted-mod@1"},{"purl":"pkg:golang/stdlib@1.27.5"}]}' \
  "${CVE_LINE_ERR} status=no_system_packages" "$ZEROS_ERROR"
read_case listing-no-modules listing.json '{"components":[{"purl":"pkg:golang/stdlib@1.27.5"},{"purl":"pkg:deb/planted-os/planted-sys@1"}]}' \
  "${CVE_LINE_ERR} status=no_go_modules" "$ZEROS_ERROR"
read_case listing-no-stdlib listing.json '{"components":[{"purl":"pkg:golang/planted-mod@1"},{"purl":"pkg:deb/planted-os/planted-sys@1"}]}' \
  "${CVE_LINE_ERR} status=go_version" "$ZEROS_ERROR"
read_case advisories-500 advisories.code 500 "${GHSA_ERR} http_code=500" "$GHSA_ALL_ERROR"
read_case advisories-transport advisories.exit 7 "${GHSA_ERR} reason=transport_error" "$GHSA_ALL_ERROR"
read_case advisories-object advisories.body '{}' "${GHSA_ERR} reason=invalid_json" "$GHSA_ALL_ERROR"

# ---------------------------------------------------------------------------
# 3. Advisory rule, page check, scan report
# ---------------------------------------------------------------------------
# One generator for the planted advisory and scan bodies. R1/P1 and R2/P2 copy the ranges and fixed
# versions the upstream list really returns. The open rows are variants of those two shapes.
PLANTED="${TMP_ROOT}/planted-bodies"
assert_fixture_dir "$PLANTED"
mkdir -p "$PLANTED"
python3 -I - "$PLANTED" <<'PY'
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1])
BINARY = "/usr/local/bin/iron-proxy"
DROP = object()


def entry(rng, patched):
    e = {"package": {"ecosystem": "go", "name": "planted-module"}}
    if rng is not DROP:
        e["vulnerable_version_range"] = rng
    if patched is not DROP:
        e["patched_versions"] = patched
    return e


def row(*entries, **over):
    r = {
        "ghsa_id": "GHSA-xxxx-yyyy-zzzz",
        "state": "published",
        "withdrawn_at": None,
        "summary": "Planted secret advisory detail",
        "vulnerabilities": list(entries),
    }
    r.update(over)
    return {k: v for k, v in r.items() if v is not DROP}


R1, P1 = ">= 0.25.0", "0.53.0"
R2, P2 = "<= 0.23.0, < 0.50.0", "0.50.0"
one, two = entry(R1, P1), entry(R2, P2)

advisories = {
    "empty": [],
    "live": [row(one), row(two)],
    "closed": [
        row(entry(">= 0.9.0", "v0.53.0")),
        row(one, two),
        row(entry("< 0.9.0", "0.9.0")),
        # Open shapes that do not count: one withdrawn later, the rest in a state that is not live.
        row(withdrawn_at="2026-01-01T00:00:00Z"),
        *(row(state=s) for s in ("draft", "triage", "closed", "withdrawn")),
    ],
    "open": [
        row(entry(R1, DROP)),
        row(entry(R1, "0.53.0-rc.1")),
        row(entry(R1, "0.50.0, 0.53.0")),
        row(entry(R1, "0.53.0\n")),
        row(one, entry(R1, "0.57.0")),
        row(entry(R1, "0.57.0"), one),
        row(entry(DROP, P2)),
        row(entry("", P2)),
        row(entry("< 0.50.0 || >= 0.55.0", P2)),
        row(entry("<= 0.23.0, < 0.55.0", P2)),
        row(entry("<= 0.50.0, < 0.50.0", P2)),
        row(entry(">= 0.50.0", P2)),
        row(entry("= 0.50.0", P2)),
        row(),
        "planted-row",
        row(state=DROP),
        row(state=None),
        row(state="planted-state"),
        row(withdrawn_at=""),
        row(withdrawn_at=True),
        row(withdrawn_at="planted-date"),
    ],
    "base-only": [row(entry(">= 0.60.0", "0.65.0"))],
    "page-99": [row(one)] * 99,
    "page-100": [row(one)] * 99 + [row(one, withdrawn_at="2026-01-01T00:00:00Z")],
}
for name, body in advisories.items():
    (out / f"advisories-{name}.json").write_text(json.dumps(body), encoding="utf-8")


def match(sev, state="fixed", typ="go-module", paths=(BINARY,)):
    vuln = {"id": "CVE-2099-33333", "fix": {"state": state, "versions": ["planted-2.0.0"]}}
    if sev is not None:
        vuln["severity"] = sev
    art = {"name": "planted-pkg", "version": "planted-1.0.0", "type": typ}
    art["locations"] = paths if isinstance(paths, str) else [{"path": p} for p in paths]
    return {"vulnerability": vuln, "artifact": art}


APK = {"typ": "apk", "paths": ("/lib/apk/db/installed",)}
crit = match("Critical")
DISTRO = {"name": "planted-os", "version": "1"}
scans = {
    "medium": [match("Medium"), match("Medium", **APK), match("Negligible")],
    "userland": [match("High", **APK)],
    "high-no-modules": [match("High", **APK)],
    "deb": [match("High", typ="deb", paths=("/var/lib/dpkg/status.d/planted",))],
    "unclassified": [match("Low", "not-fixed", "planted-type")],
    "two-faults": [match("planted-severity", "not-fixed", "planted-type")],
    "split": [crit, crit, match("High", **APK), match("High", **APK), match("High", "not-fixed", **APK)],
    "twelve": [crit] * 12,
    "unknown": [match("Unknown"), match(None, **APK)],
    "placement": [
        crit,
        match("Low", "not-fixed", "planted-type"),
        match("Low", "not-fixed", paths=(BINARY, "planted-path/other")),
        match("Low", "not-fixed", paths=("planted-path/other", BINARY)),
        match("Low", "not-fixed", paths=()),
    ],
    "severity": [match("planted-severity", "not-fixed")],
    "fix-states": [match("Medium", s) for s in ("fixed", "not-fixed", "wont-fix", "unknown", "Fixed")],
    "malformed": [match("Low", "not-fixed", paths="planted-locations")],
}
for name, rows in scans.items():
    (out / f"scan-{name}.json").write_text(json.dumps({"matches": rows, "distro": DISTRO}), encoding="utf-8")
# A fix state that is missing, renamed or new must not read as "no fix".
for name, fix in {"absent": None, "null": {"state": None}, "renamed": {"status": "fixed"}, "new": {"state": "planted-state"}}.items():
    bad = match("Critical")
    del bad["vulnerability"]["fix"]
    if fix is not None:
        bad["vulnerability"]["fix"] = fix
    (out / f"scan-fix-{name}.json").write_text(json.dumps({"matches": [bad], "distro": DISTRO}), encoding="utf-8")
# Findings that a scanner setting took out of the count.
(out / "scan-ignored.json").write_text(json.dumps({"matches": [], "ignoredMatches": [crit], "distro": DISTRO}), encoding="utf-8")
(out / "scan-high-ignored.json").write_text(json.dumps({"matches": [match("High")], "ignoredMatches": [crit], "distro": DISTRO}), encoding="utf-8")
# The scanner's own warning that it has poor data for this system (measured on Debian 10, 2026-12-27), next to a finding.
(out / "scan-alert.json").write_text(json.dumps({"matches": [], "alertsByPackage": [{"alerts": [{"type": "distro-eol"}]}], "distro": DISTRO}), encoding="utf-8")
(out / "scan-alert-finding.json").write_text(json.dumps({"matches": [crit], "alertsByPackage": [{"alerts": [{"type": "distro-eol"}]}], "distro": DISTRO}), encoding="utf-8")
(out / "scan-two-documents.json").write_text(
    json.dumps({"matches": [crit, "planted-row"], "distro": DISTRO}) + "\n"
    + json.dumps({"matches": [], "distro": DISTRO}) + "\n",
    encoding="utf-8",
)
# A scanner that cannot tell which system the image runs loses that system's advisories and still exits 0.
for name, extra in {
    "distro-empty": {"distro": {"name": "", "version": "", "idLike": None}},
    "distro-blank": {"distro": {"name": " "}},
    "distro-missing": {},
    "distro-no-version": {"distro": {"name": "planted-os", "version": ""}},
}.items():
    (out / f"scan-{name}.json").write_text(json.dumps({"matches": [], **extra}), encoding="utf-8")
PY

# advisory_case <name> <pin> <body> <rc> <open> <published> [exact ::error:: line]
advisory_case() {
  local name="$1" pin="$2" body="$3" rc="$4" open="$5" published="$6" err_line="${7:-}" case_dir=""
  case_dir="${TMP_ROOT}/ghsa-${name}"
  assert_fixture_dir "$case_dir"
  setup_fixture_env "$case_dir"
  write_fixture_pin "$case_dir" "$pin"
  cp "${PLANTED}/advisories-${body}.json" "${case_dir}/fixtures/advisories.body"
  run_watch_case "$case_dir"
  assert_eq "$rc" "$WATCH_RC" "advisories ${name}: exit code"
  assert_contains "$(cat "${case_dir}/stdout")" "ghsa_open_count=${open} ghsa_published_count=${published} " \
    "advisories ${name}: ${open} open of ${published} published"
  if [[ -n "$err_line" ]]; then
    assert_line "${case_dir}/stderr" "$err_line" "advisories ${name}: error line"
  fi
  assert_error_lines "${case_dir}/stderr" "$rc" "advisories ${name}: nothing else on stderr"
  return 0
}

advisory_case live-v0.56.0 v0.56.0 live 0 0 2
advisory_case live-v0.50.0 v0.50.0 live 1 1 2 "${GHSA_ERR} open_count=1"
advisory_case live-v0.49.0 v0.49.0 live 1 2 2 "${GHSA_ERR} open_count=2"
advisory_case closed-batch v0.56.0 closed 0 0 3
advisory_case open-batch v0.56.0 open 1 21 21 "${GHSA_ERR} open_count=21"
advisory_case page-99 v0.56.0 page-99 0 0 99
WANT_WORD=unmeasured advisory_case page-100 v0.56.0 page-100 1 error error "${GHSA_ERR} reason=page_full"
# Our own build: its base release has the fix, so the -soleur.N part must not count as an older version.
advisory_case own-build v0.65.0-soleur.1 base-only 0 0 1
advisory_case own-build-old v0.64.0-soleur.9 base-only 1 1 1 "${GHSA_ERR} open_count=1"
advisory_case bad-pin v0.056.0 empty 1 error error "${GHSA_ERR} reason=parse_error"

# scan_case <name> [rc, default 1] [package listing]: runs one planted scan; the caller asserts on SCAN_DIR / SCAN_OUT / SCAN_ERR.
SCAN_DIR=""
SCAN_OUT=""
SCAN_ERR=""
scan_case() {
  local name="$1" rc="${2:-1}"
  SCAN_DIR="${TMP_ROOT}/scan-${name}"
  assert_fixture_dir "$SCAN_DIR"
  setup_fixture_env "$SCAN_DIR"
  cp "${PLANTED}/scan-${name}.json" "${SCAN_DIR}/fixtures/grype.json"
  [[ -z "${3:-}" ]] || printf '%s\n' "$3" > "${SCAN_DIR}/fixtures/listing.json"
  run_watch_case "$SCAN_DIR"
  SCAN_OUT="$(cat "${SCAN_DIR}/stdout")"
  SCAN_ERR="$(cat "${SCAN_DIR}/stderr")"
  assert_eq "$rc" "$WATCH_RC" "scan ${name}: exit code"
  return 0
}

CVE_ERR="::error::EGRESS_INJECTOR_WATCH_CVE"

WANT_WORD=finding scan_case split
assert_contains "$SCAN_OUT" "cve_high=3 " "scan split: counts every high row"
assert_contains "$SCAN_OUT" "cve_fixable_critical=2 cve_fixable_high=2 " "scan split: fixable rows"
assert_contains "$SCAN_OUT" "cve_gating_binary=2 cve_gating_userland=2 " "scan split: gating rows by place"

WANT_WORD=finding scan_case twelve
assert_contains "$SCAN_OUT" "cve_fixable_critical=12 " "scan twelve: a count of two digits is a finding too"

scan_case medium 0
assert_contains "$SCAN_OUT" "cve_medium=2 cve_low=0 cve_negligible=1 " "scan medium: both words are counted"
assert_contains "$SCAN_OUT" "cve_gating_binary=0 cve_gating_userland=0 " "scan medium: fixable, but not gating"

# The whole image is the gate: the shipped binary is clean here.
scan_case userland
assert_contains "$SCAN_OUT" "cve_fixable_high=1 " "scan userland: one fixable high"
assert_contains "$SCAN_OUT" "cve_gating_binary=0 cve_gating_userland=1 " "scan userland: only the base packages gate"

# A Debian base counts as userland too, and a clean Debian image passes.
scan_case deb
assert_contains "$SCAN_OUT" "cve_gating_binary=0 cve_gating_userland=1 " "scan deb: a Debian package is userland"

WANT_WORD=clear scan_case unknown
assert_contains "$SCAN_OUT" "cve_critical=0 cve_high=0 " "scan unknown: no critical or high"
assert_contains "$SCAN_OUT" "cve_unknown=2 " "scan unknown: the literal word and a missing severity both count"
assert_contains "$SCAN_OUT" "cve_fixable_unknown=2 " "scan unknown: both are fixable"
assert_contains "$SCAN_OUT" "cve_gating_binary=1 cve_gating_userland=1 " "scan unknown: both gate"
assert_contains "$SCAN_ERR" " fixable_unknown=2 " "scan unknown: the error line says why it failed"

scan_case placement
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=unclassified_rows count=4" "scan placement: four rows have no known place"
assert_contains "$SCAN_OUT" "$SPLIT_ERROR" "scan placement: the split reads error"
assert_contains "$SCAN_ERR" "${CVE_ERR} critical=1 " "scan placement: the fixable critical is still reported"
assert_contains "$SCAN_ERR" " fixable_critical=1 fixable_high=0 " "scan placement: the counts line names it"
assert_contains "$SCAN_ERR" " gating_binary=error gating_userland=error" "scan placement: the counts line shows no split"

WANT_WORD=unmeasured scan_case unclassified
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=unclassified_rows count=1" "scan unclassified: one row with no known place"
assert_error_lines "${SCAN_DIR}/stderr" "1" "scan unclassified: it fails the run by itself"

scan_case two-faults
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=unclassified_rows count=1" "scan two-faults: the place is reported"
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=severity_sum_mismatch" "scan two-faults: so is the severity"

scan_case severity
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=severity_sum_mismatch" "scan severity: an unlisted severity fails the sum"
assert_contains "$SCAN_OUT" "$SPLIT_ERROR" "scan severity: the split reads error"

scan_case fix-states 0
assert_contains "$SCAN_OUT" "cve_medium=5 " "scan fix-states: every known state is read"

for fix_case in fix-absent fix-null fix-renamed fix-new; do
  scan_case "$fix_case"
  assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=fix_state_unknown" "scan ${fix_case}: reported"
  assert_contains "$SCAN_OUT" "$COUNTS_ERROR" "scan ${fix_case}: a 0 reads error"
  assert_error_lines "${SCAN_DIR}/stderr" "1" "scan ${fix_case}: it fails the run by itself"
done

scan_case ignored
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=ignored_findings" "scan ignored: a hidden finding is reported"
assert_contains "$SCAN_OUT" "$COUNTS_ERROR" "scan ignored: a 0 reads error"
assert_error_lines "${SCAN_DIR}/stderr" "1" "scan ignored: it fails the run by itself"

# `gating` alone still reads clear, so it must not carry another problem along, before or after it in the list.
WANT_WORD=unmeasured scan_case high-ignored
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=ignored_findings" "scan high-ignored: the hidden finding is reported"
assert_contains "$SCAN_OUT" "cve_fixable_critical=error cve_fixable_high=1 " "scan high-ignored: the fixable high stays, a 0 reads error"
WANT_WORD=unmeasured scan_case high-no-modules 1 '{"components":[{"purl":"pkg:golang/stdlib@1.27.5"},{"purl":"pkg:deb/planted-os/planted-sys@1"}]}'
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=no_go_modules" "scan high-no-modules: the short listing is reported"

scan_case alert
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=system_alert" "scan alert: a system without good data is reported"
assert_contains "$SCAN_OUT" "$COUNTS_ERROR" "scan alert: a 0 reads error"
assert_error_lines "${SCAN_DIR}/stderr" "1" "scan alert: it fails the run by itself"
scan_case alert-finding
assert_contains "$SCAN_OUT" "cve_fixable_critical=1 cve_fixable_high=error cve_fixable_unknown=error cve_gating_binary=1 cve_gating_userland=error " "scan alert-finding: a real count stays"

scan_case malformed
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=jq_error" "scan malformed: unreadable locations"
assert_contains "$SCAN_OUT" "$CVE_ALL_ERROR" "scan malformed: every cve_* field reads error"

scan_case two-documents
assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=invalid_json" "scan two-documents: refused"
assert_contains "$SCAN_OUT" "$CVE_ALL_ERROR" "scan two-documents: every cve_* field reads error"

for distro_case in distro-empty distro-blank distro-missing distro-no-version; do
  scan_case "$distro_case"
  assert_line "${SCAN_DIR}/stderr" "${CVE_ERR} status=distro_unknown" "scan ${distro_case}: refused"
  assert_contains "$SCAN_OUT" "$CVE_ALL_ERROR" "scan ${distro_case}: every cve_* field reads error"
done

# ---------------------------------------------------------------------------
# 4. The review check: the oldest unreviewed stable release decides (now is 2026-12-17)
# ---------------------------------------------------------------------------
python3 -I - "$PLANTED" <<'PY'
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1])


def rel(tag, date, **over):
    return {"tag_name": tag, "published_at": f"{date}T00:00:00Z", "draft": False, "prerelease": False, **over}


OLD, REVIEWED = rel("v0.56.0", "2026-01-01"), rel("v0.57.0", "2026-01-02")
bodies = {
    "none": [REVIEWED, OLD],
    # 22 days and 1 day old: the newest alone would read as fine.
    "two": [rel("v0.60.0", "2026-12-16"), rel("v0.58.0", "2026-11-25"), REVIEWED, OLD],
    "day-21": [rel("v0.58.0", "2026-11-26"), REVIEWED, OLD],
    # Old, but reviewed, a draft or a prerelease.
    "reviewed": [rel("v0.57.0", "2026-10-01"), OLD],
    "not-stable": [rel("v0.58.0", "2026-10-01", draft=True), rel("v0.59.0-rc.1", "2026-10-01", prerelease=True), REVIEWED, OLD],
    # A plain version marked as a prerelease is not skipped.
    "marked": [rel("v0.58.0", "2026-10-01", prerelease=True), REVIEWED, OLD],
    # Such a release is cleared like any other: by naming it in upstream_reviewed.
    "marked-reviewed": [rel("v0.57.0", "2026-10-01", prerelease=True), OLD],
    # Newer than upstream_reviewed, but our own build is based on it.
    "based": [rel("v0.65.0", "2026-10-01"), REVIEWED, OLD],
    "full": [OLD] * 100,
    "late": [rel("v0.58.0", "2026-10-01"), REVIEWED],
}
for name, body in bodies.items():
    (out / f"releases-{name}.json").write_text(json.dumps(body), encoding="utf-8")
PY

# review_case <name> <pin> <rc> <upstream_review and upstream_unreviewed values> <error line or ""> <page 1 body> [page 2 body ...]
review_case() {
  local name="$1" pin="$2" rc="$3" want="$4" err_line="$5" case_dir="" page=0 body=""
  shift 5
  case_dir="${TMP_ROOT}/review-${name}"
  assert_fixture_dir "$case_dir"
  setup_fixture_env "$case_dir"
  write_fixture_pin "$case_dir" "$pin"
  for body in "$@"; do
    page=$((page + 1))
    cp "${PLANTED}/releases-${body}.json" "${case_dir}/fixtures/releases-${page}.body"
  done
  run_watch_case "$case_dir"
  assert_eq "$rc" "$WATCH_RC" "review ${name}: exit code"
  assert_contains "$(cat "${case_dir}/stdout")" "upstream_review=${want%/*} upstream_unreviewed=${want#*/} " "review ${name}: ${want}"
  if [[ -n "$err_line" ]]; then
    assert_line "${case_dir}/stderr" "$err_line" "review ${name}: error line"
  fi
  assert_error_lines "${case_dir}/stderr" "$rc" "review ${name}: nothing else on stderr"
  return 0
}

review_case none v0.56.0 0 ok/0 "" none
WANT_WORD=clear review_case two v0.56.0 1 overdue/2 "${REVIEW_ERR} status=overdue unreviewed=2 overdue=1 limit_days=21" two
review_case day-21 v0.56.0 0 ok/1 "" day-21
review_case reviewed v0.56.0 0 ok/0 "" reviewed
review_case not-stable v0.56.0 0 ok/0 "" not-stable
review_case marked v0.56.0 1 overdue/1 "${REVIEW_ERR} status=overdue unreviewed=1 overdue=1 limit_days=21" marked
review_case marked-reviewed v0.56.0 0 ok/0 "" marked-reviewed
review_case based v0.65.0-soleur.1 0 ok/0 "" based
review_case not-based v0.56.0 1 overdue/1 "${REVIEW_ERR} status=overdue unreviewed=1 overdue=1 limit_days=21" based
# A full page is followed by the next one, and a full last page is refused.
review_case second-page v0.56.0 1 overdue/1 "${REVIEW_ERR} status=overdue unreviewed=1 overdue=1 limit_days=21" full late
review_case all-full v0.56.0 1 error/error "${REVIEW_ERR} reason=page_full" full full full full full

# Our own build reads as current, not as older than the release it is based on.
CASE_OWN="${TMP_ROOT}/case-own-build"
setup_fixture_env "$CASE_OWN"
write_fixture_pin "$CASE_OWN" "v0.65.0-soleur.1"
printf '{"tag_name":"v0.65.0","published_at":"2026-12-12T00:00:00Z"}\n' > "${CASE_OWN}/fixtures/release.body"
run_watch_case "$CASE_OWN"
assert_eq "0" "$WATCH_RC" "case (own build): exits 0"
assert_contains "$(cat "${CASE_OWN}/stdout")" "upstream_release_status=current " "case (own build): current"

# ---------------------------------------------------------------------------
# 5. Our own build's scan (scripts/iron-proxy-build.sh --scan): the same classifier, plus the Go version
# ---------------------------------------------------------------------------
BUILD_SCRIPT="$REPO_ROOT/scripts/iron-proxy-build.sh"
CLASSIFIER="$REPO_ROOT/scripts/lib/injector-image-cve.jq"
MIRROR_WORKFLOW="$REPO_ROOT/.github/workflows/iron-proxy-image-mirror.yml"
RECIPES=("$REPO_ROOT"/apps/web-platform/infra/iron-proxy-build/*.env)
CANDIDATE="$(basename "${RECIPES[-1]}" .env)"
RECIPE_GO="$(bash "$BUILD_SCRIPT" --print-recipe "$CANDIDATE" | sed -nE 's/^GO_IMAGE=.*:([0-9.]+)@.*/\1/p')"
DEB_LISTING='{"components":[{"purl":"pkg:golang/planted-mod@1"},{"purl":"pkg:golang/stdlib@%s"},{"purl":"pkg:deb/planted-os/planted-sys@1"}]}'

# build_scan_case <name> <rc> <whole output line, an extended regexp> [fixture file] [content]
build_scan_case() {
  local name="$1" rc="$2" want="$3" fixture="${4:-}" content="${5:-}" case_dir="" got_rc=0 leak_rc=0
  case_dir="${TMP_ROOT}/build-scan-${name}"
  assert_fixture_dir "$case_dir"
  setup_fixture_env "$case_dir"
  mkdir -p "${case_dir}/out/layout"
  printf '{}\n' > "${case_dir}/out/layout/index.json"
  printf '%s %s\n' "$CANDIDATE" "$LAYOUT_INDEX" > "${case_dir}/out/built"
  printf '{"matches":[],"distro":{"name":"planted-os","version":"1"}}\n' > "${case_dir}/fixtures/grype.json"
  # shellcheck disable=SC2059  # the format is the constant above
  printf "$DEB_LISTING" "$RECIPE_GO" > "${case_dir}/fixtures/listing.json"
  printf 'WARNING: found CVE-2099-99999 in planted-secret-pkg\n' > "${case_dir}/fixtures/grype.stderr"
  if [[ -n "$fixture" ]]; then
    printf '%s' "$content" > "${case_dir}/fixtures/${fixture}"
  fi
  if [[ -f "${case_dir}/fixtures/built" ]]; then mv "${case_dir}/fixtures/built" "${case_dir}/out/built"; fi
  env -i ${BUILD_SCAN_ENV:+"$BUILD_SCAN_ENV"} PATH="${case_dir}/bin:${PATH}" HOME="${case_dir}" STUB_FIXTURES="${case_dir}/fixtures" STUB_LOG="${case_dir}/stub.log" \
    bash "$BUILD_SCRIPT" --scan "$CANDIDATE" --out "${case_dir}/out" >"${case_dir}/output" 2>&1 || got_rc=$?
  assert_eq "$rc" "$got_rc" "build scan ${name}: exit code"
  assert_eq "1/1" "$(grep -c '' "${case_dir}/output" || true)/$(grep -cE "^${want}\$" "${case_dir}/output" || true)" "build scan ${name}: exactly its one line"
  grep -qE -- "CVE-[0-9]|GHSA-|planted-" "${case_dir}/output" || leak_rc=$?
  assert_eq "1" "$leak_rc" "build scan ${name}: no advisory id or package name in the output"
  return 0
}

LAYOUT_INDEX="sha256:$(printf '{}\n' | sha256sum | cut -d' ' -f1)"
SCAN_FAIL="::error::IRON_PROXY_BUILD_FAIL stage=scan status="
SCAN_ZERO="total=0 critical=0 high=0 medium=0 low=0 negligible=0 unknown=0 fixable_critical=0 fixable_high=0 fixable_unknown=0 unclassified=0 gating_binary=0 gating_userland=0"
build_scan_case clean 0 "IRON_PROXY_SCAN_DONE tag=${CANDIDATE//./\\.} index=${LAYOUT_INDEX} digest=not_checked ${SCAN_ZERO} go_modules=1 system_packages=1"
# With a recipe that names this layout, the line says that the digest was checked.
CHECKED_TREE="${TMP_ROOT}/checked-tree"
assert_fixture_dir "$CHECKED_TREE"
mkdir -p "${CHECKED_TREE}/scripts" "${CHECKED_TREE}/apps/web-platform/infra"
cp "$BUILD_SCRIPT" "${CHECKED_TREE}/scripts/"
cp -R "$REPO_ROOT/scripts/lib" "${CHECKED_TREE}/scripts/lib"
cp -R "$REPO_ROOT/apps/web-platform/infra/iron-proxy-build" "${CHECKED_TREE}/apps/web-platform/infra/"
sed -i -E "s|^INDEX_DIGEST=.*|INDEX_DIGEST=${LAYOUT_INDEX}|" "${CHECKED_TREE}/apps/web-platform/infra/iron-proxy-build/${CANDIDATE}.env"
BUILD_SCRIPT="${CHECKED_TREE}/scripts/iron-proxy-build.sh" \
  build_scan_case checked 0 "IRON_PROXY_SCAN_DONE tag=${CANDIDATE//./\\.} index=${LAYOUT_INDEX} digest=checked ${SCAN_ZERO} go_modules=1 system_packages=1"
build_scan_case gating 1 "${SCAN_FAIL}gating total=5 critical=2 high=3 medium=0 low=0 negligible=0 unknown=0 fixable_critical=2 fixable_high=2 fixable_unknown=0 unclassified=0 gating_binary=2 gating_userland=2 go_modules=1 system_packages=1" grype.json "$(cat "${PLANTED}/scan-split.json")"
build_scan_case medium 0 "IRON_PROXY_SCAN_DONE tag=${CANDIDATE//./\\.} index=${LAYOUT_INDEX} digest=not_checked total=3 critical=0 high=0 medium=2 low=0 negligible=1 unknown=0 fixable_critical=0 fixable_high=0 fixable_unknown=0 unclassified=0 gating_binary=0 gating_userland=0 go_modules=1 system_packages=1" grype.json "$(cat "${PLANTED}/scan-medium.json")"
build_scan_case deb 1 "${SCAN_FAIL}gating total=1 .* gating_binary=0 gating_userland=1 .*" grype.json "$(cat "${PLANTED}/scan-deb.json")"
build_scan_case unclassified 1 "${SCAN_FAIL}unclassified_rows total=1 .* unclassified=1 gating_binary=error gating_userland=error go_modules=1 system_packages=1" grype.json "$(cat "${PLANTED}/scan-unclassified.json")"
# A real count in the split is no better: the fixable critical stays in its own count, and the split still reads error.
build_scan_case placement 1 "${SCAN_FAIL}unclassified_rows,gating total=5 critical=1 high=0 medium=0 low=4 negligible=0 unknown=0 fixable_critical=1 fixable_high=0 fixable_unknown=0 unclassified=4 gating_binary=error gating_userland=error go_modules=1 system_packages=1" grype.json "$(cat "${PLANTED}/scan-placement.json")"
# The two rules together: a hidden finding turns every 0 to error, and the split reads error as well, not its count.
build_scan_case placement-ignored 1 "${SCAN_FAIL}unclassified_rows,ignored_findings,gating total=5 critical=1 high=error .* gating_binary=error gating_userland=error .*" grype.json "$(jq -c '.ignoredMatches = [{}]' "${PLANTED}/scan-placement.json")"
build_scan_case no-distro 1 "${SCAN_FAIL}refused distro_unknown" grype.json "$(cat "${PLANTED}/scan-distro-missing.json")"
build_scan_case ignored 1 "${SCAN_FAIL}ignored_findings ${SCAN_ZERO//=0/=error} go_modules=1 system_packages=1" grype.json "$(cat "${PLANTED}/scan-ignored.json")"
build_scan_case alert 1 "${SCAN_FAIL}system_alert ${SCAN_ZERO//=0/=error} go_modules=1 system_packages=1" grype.json "$(cat "${PLANTED}/scan-alert.json")"
build_scan_case fix-state 1 "${SCAN_FAIL}fix_state_unknown total=1 .*" grype.json "$(cat "${PLANTED}/scan-fix-absent.json")"
build_scan_case scan-error 1 "${SCAN_FAIL}scan_error rc=2" grype.exit 2
build_scan_case canary-error 1 "${SCAN_FAIL}canary_error rc=1" canary.exit 1
build_scan_case canary-silent 1 "${SCAN_FAIL}canary_silent: .*" canary.json '{"matches":[]}'
build_scan_case no-system 1 "${SCAN_FAIL}no_system_packages ${SCAN_ZERO//=0/=error} go_modules=[0-9]+ system_packages=0" listing.json \
  "{\"components\":[{\"purl\":\"pkg:golang/planted-mod@1\"},{\"purl\":\"pkg:golang/stdlib@${RECIPE_GO}\"}]}"
build_scan_case no-modules 1 "${SCAN_FAIL}no_go_modules.* ${SCAN_ZERO//=0/=error} go_modules=0 system_packages=[0-9]+" listing.json \
  "{\"components\":[{\"purl\":\"pkg:golang/stdlib@${RECIPE_GO}\"},{\"purl\":\"pkg:deb/planted-os/planted-sys@1\"}]}"
# shellcheck disable=SC2059  # the format is the constant above
build_scan_case other-go 1 "${SCAN_FAIL}go_version .*" listing.json "$(printf "$DEB_LISTING" 1.0.1)"
build_scan_case canary-no-deb 1 "${SCAN_FAIL}canary_silent: .*" canary.json '{"matches":[{"artifact":{"type":"go-module"}},{"artifact":{"name":"stdlib","type":"go-module"}},{"artifact":{"type":"apk"}}]}'
# A layout that no finished build of this recipe left there: another recipe's, other bytes, or a stopped build.
SETUP_FAIL="::error::IRON_PROXY_BUILD_FAIL stage=setup "
build_scan_case other-recipe 1 "${SETUP_FAIL}--out holds no finished build of .*" built "v0.1.0-soleur.1 ${LAYOUT_INDEX}"
build_scan_case other-bytes 1 "${SETUP_FAIL}--out holds no finished build of .*" built "${CANDIDATE} ${LAYOUT_INDEX/sha256:?/sha256:x}"
build_scan_case stopped-build 1 "${SETUP_FAIL}--out holds no finished build of .*" built ""
BUILD_SCAN_ENV="GRYPE_ONLY_NOTFIXED=true" build_scan_case scanner-variable 1 "${SETUP_FAIL}a variable that changes the scanner is set \\(GRYPE_ONLY_NOTFIXED\\).*"
BUILD_SCAN_ENV="GRYPE_VERSION=0.119.0" build_scan_case scanner-version 0 "IRON_PROXY_SCAN_DONE .*"
OUT_CLEAN="${TMP_ROOT}/build-scan-clean/out"
assert_eq "purl:${SCAN_LIB}/canary.purl --config ${SCAN_LIB}/grype.yaml -o json --file ${OUT_CLEAN}/scan/canary.json|oci-dir:${OUT_CLEAN}/layout --config ${SCAN_LIB}/grype.yaml -o json=${OUT_CLEAN}/scan/report.json -o cyclonedx-json=${OUT_CLEAN}/scan/listing.json|" \
  "$(sed -n 's/^GRYPE_ARGV://p' "${TMP_ROOT}/build-scan-clean/stub.log" | tr '\n' '|')" "build scan: the two whole scanner calls, the canary first"
# The one settings file hides nothing.
assert_eq "ignore: []" "$(grep -vE '^[[:space:]]*(#|$)' "${SCAN_LIB}/grype.yaml")" "the scanner's settings hold no ignore rule"
# The watcher refuses a scanner variable too, before any call.
CASE_VAR="${TMP_ROOT}/case-scanner-variable"
setup_fixture_env "$CASE_VAR"
RC_VAR=0
: > "${CASE_VAR}/github_output"
PATH="${CASE_VAR}/bin:${PATH}" GITHUB_ACTIONS="false" GITHUB_OUTPUT="${CASE_VAR}/github_output" GH_TOKEN="$SYNTHETIC_TOKEN" GRYPE_ONLY_NOTFIXED=true RUNNER_TEMP="${CASE_VAR}/runner_temp" \
  NOW_EPOCH="$FIXED_NOW_EPOCH" STUB_FIXTURES="${CASE_VAR}/fixtures" STUB_LOG="${CASE_VAR}/stub.log" bash "$WATCH_SCRIPT" >"${CASE_VAR}/output" 2>&1 || RC_VAR=$?
assert_eq "1" "$RC_VAR" "watch: a scanner variable stops the run"
assert_line "${CASE_VAR}/output" "::error::EGRESS_INJECTOR_WATCH_FAIL stage=setup a variable that changes the scanner is set (GRYPE_ONLY_NOTFIXED)" "watch: and names it"
assert_file_not_exists "${CASE_VAR}/stub.log" "watch: before any call"
assert_eq "" "$(cat "${CASE_VAR}/github_output")" "watch: a run that stops early writes no findings word, which reads error"

# Six cases read unmeasured, five finding, five clear. The rule in run_watch_case holds every other case.
assert_eq "16" "$WORDS_COMPARED" "every expected findings word was compared"

# ---------------------------------------------------------------------------
# 6. The build's own refusals (scripts/iron-proxy-build.sh --recipe) against stub docker and git, in a tree with
#    a synthesized recipe
# ---------------------------------------------------------------------------
BUILD_TREE="${TMP_ROOT}/build-tree"
assert_fixture_dir "$BUILD_TREE"
mkdir -p "${BUILD_TREE}/scripts" "${BUILD_TREE}/apps/web-platform/infra/iron-proxy-build" "${BUILD_TREE}/bin" \
  "${BUILD_TREE}/layout/blobs/sha256"
cp "$BUILD_SCRIPT" "${BUILD_TREE}/scripts/iron-proxy-build.sh"
python3 -I - "$BUILD_TREE" <<'PY'
import gzip
import hashlib
import io
import json
import pathlib
import shutil
import sys
import tarfile

tree = pathlib.Path(sys.argv[1])
layout = tree / "layout"


def blob(data):
    name = hashlib.sha256(data).hexdigest()
    (layout / "blobs/sha256" / name).write_bytes(data)
    return name


binary = b"planted binary\n"
raw = io.BytesIO()
with tarfile.open(fileobj=raw, mode="w") as t:
    info = tarfile.TarInfo("usr/local/bin/iron-proxy")
    info.size = len(binary)
    t.addfile(info, io.BytesIO(binary))
layer = blob(gzip.compress(raw.getvalue(), mtime=0))
child = blob(json.dumps({"layers": [{"digest": f"sha256:{layer}"}]}).encode())
index = json.dumps({"manifests": [{"digest": f"sha256:{child}", "platform": {"os": "linux", "architecture": "amd64"}}]}).encode()
(layout / "index.json").write_bytes(index)
# Layouts that a build must refuse: a changed blob, the binary in two layers, and two children.
for name in ("blob", "layers", "children"):
    shutil.copytree(layout, tree / f"layout-{name}")
(tree / "layout-blob/blobs/sha256" / layer).write_bytes(b"changed")
two = json.dumps({"layers": [{"digest": f"sha256:{layer}"}] * 2}).encode()
(tree / "layout-layers/blobs/sha256" / hashlib.sha256(two).hexdigest()).write_bytes(two)
(tree / "layout-layers/index.json").write_bytes(index.replace(child.encode(), hashlib.sha256(two).hexdigest().encode()))
(tree / "layout-children/index.json").write_text(json.dumps({"manifests": json.loads(index)["manifests"] * 2}))
img = "r.example/{}@sha256:" + "1" * 64
(tree / "apps/web-platform/infra/iron-proxy-build/v0.1.0-soleur.1.env").write_text("\n".join([
    "SOURCE_REPO=https://github.com/paradigmxyz/iron-proxy", "SOURCE_COMMIT=" + "a" * 40, "SOURCE_EPOCH=1700000000",
    "BASE_TAG=v0.1.0", "BASE_TAG_COMMIT=" + "b" * 40, "GO_IMAGE=" + img.format("go:1"), "BASE_IMAGE=" + img.format("base:1"),
    "BUILDKIT_IMAGE=" + img.format("bk:1"), "BINARY_SHA256=" + hashlib.sha256(binary).hexdigest(),
    "INDEX_DIGEST=sha256:" + hashlib.sha256(index).hexdigest(), ""]), encoding="utf-8")
PY
# The builder text is what `docker buildx inspect` printed on 2026-12-27, with another image.
cat > "${BUILD_TREE}/bin/docker" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'docker %s\n' "$*" >> "$STUB_LOG"
case "$1 ${2:-}" in
  "buildx inspect")
    printf 'Name:          x\nDriver:        docker-container\n\nNodes:\nName:                  x0\n'
    [[ "$STUB_BUILDKIT" == none ]] || printf 'Driver Options:        image="%s"\n' "$STUB_BUILDKIT"
    printf 'Status:                running\n'
    ;;
  "buildx build")
    [[ "$STUB_BUILD_RC" == 0 ]] || exit "$STUB_BUILD_RC"
    for arg in "$@"; do
      [[ "$arg" != type=oci,* ]] || { dest="${arg#*dest=}"; cp -R "$STUB_LAYOUT" "${dest%%,*}"; }
    done
    ;;
  *) exit 97 ;;
esac
STUB
cat > "${BUILD_TREE}/bin/git" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case " $* " in
  *" init "*) mkdir -p "${!#}/.git" ;;
  *" fetch "* | *" checkout "*) ;;
  *" rev-parse "*) printf '%s\n' "$STUB_TAG_COMMIT" ;;
  *" log "*) printf '%s\n' "$STUB_EPOCH" ;;
  *) exit 97 ;;
esac
STUB
chmod +x "${BUILD_TREE}/bin/docker" "${BUILD_TREE}/bin/git"
hex() { printf "${1}%.0s" $(seq 1 "$2"); }
BK_IMAGE="r.example/bk:1@sha256:$(hex 1 64)"
OTHER_BK="r.example/bk:2@sha256:$(hex 2 64)"
GOOD_TAG_COMMIT="$(hex b 40)"

# build_case <name> <rc> <the last line, or the one error line; an extended regexp> <docker builds> [--set KEY=value] [VAR=value ...]
build_case() {
  local name="$1" rc="$2" want="$3" builds="$4" case_dir="" got_rc=0 out="" recorded=no
  shift 4
  case_dir="${TMP_ROOT}/build-${name}"
  assert_fixture_dir "$case_dir"
  mkdir -p "$case_dir"
  cp -R "$BUILD_TREE" "${case_dir}/tree"
  if [[ "${1:-}" == "--set" ]]; then
    sed -i -E "s|^${2%%=*}=.*|${2}|" "${case_dir}/tree/apps/web-platform/infra/iron-proxy-build/v0.1.0-soleur.1.env"
    shift 2
  fi
  out="${BUILD_OUT:-${case_dir}/out}"
  : > "${case_dir}/stub.log"
  env -i PATH="${case_dir}/tree/bin:${PATH}" HOME="$case_dir" STUB_LOG="${case_dir}/stub.log" STUB_LAYOUT="${case_dir}/tree/layout" \
    STUB_BUILDKIT="$BK_IMAGE" STUB_TAG_COMMIT="$GOOD_TAG_COMMIT" STUB_EPOCH=1700000000 STUB_BUILD_RC=0 "$@" \
    bash "${case_dir}/tree/scripts/iron-proxy-build.sh" --recipe v0.1.0-soleur.1 --out "$out" >"${case_dir}/stdout" 2>"${case_dir}/stderr" || got_rc=$?
  assert_eq "$rc" "$got_rc" "build ${name}: exit code"
  [[ ! -e "${out}/built" ]] || recorded=yes
  if [[ "$rc" == 0 ]]; then
    assert_eq "1/yes" "$(tail -n 1 "${case_dir}/stdout" | grep -cE "^${want}\$" || true)/${recorded}" "build ${name}: the last line, and recorded as finished"
  else
    assert_eq "1/1/no" "$(grep -c '' "${case_dir}/stderr" || true)/$(grep -cE "^${want}\$" "${case_dir}/stderr" || true)/${recorded}" \
      "build ${name}: exactly its one error line, and not recorded as finished"
  fi
  assert_eq "$builds" "$(grep -c '^docker buildx build ' "${case_dir}/stub.log" || true)" "build ${name}: docker builds started"
  return 0
}
BUILD_FAIL="::error::IRON_PROXY_BUILD_FAIL stage="
build_case good 0 'IRON_PROXY_BUILD_DONE tag=v0\.1\.0-soleur\.1 index=sha256:[0-9a-f]{64} digest=checked binary_sha256=[0-9a-f]{64} version=not_run' 1
assert_eq "v0.1.0-soleur.1 sha256:$(sha256sum "${BUILD_TREE}/layout/index.json" | cut -d' ' -f1)" "$(cat "${TMP_ROOT}/build-good/out/built")" "build good: records the tag and the index"
build_case credential 1 "${BUILD_FAIL}setup a credential-named variable is set .PLANTED_TOKEN.; run the build without it" 0 PLANTED_TOKEN=x
build_case no-buildkit 1 "${BUILD_FAIL}setup the builder's BuildKit image could not be read: .*" 0 STUB_BUILDKIT=none
build_case moved-tag 1 "${BUILD_FAIL}source upstream's v0\\.1\\.0 now names c{40}, .* a moved tag.*" 0 STUB_TAG_COMMIT="$(hex c 40)"
build_case epoch 1 "${BUILD_FAIL}source SOURCE_EPOCH is 1700000000, the commit's time is 1700000001" 0 STUB_EPOCH=1700000001
build_case timeout 1 "${BUILD_FAIL}build the build was stopped after 20 minutes .rc=124.: run it again" 1 STUB_BUILD_RC=124
build_case killed 1 "${BUILD_FAIL}build the build was stopped after 20 minutes .rc=137.: run it again" 1 STUB_BUILD_RC=137
build_case changed-blob 1 "${BUILD_FAIL}layout a blob does not hash to its name" 1 STUB_LAYOUT="${BUILD_TREE}/layout-blob"
build_case two-layers 1 "${BUILD_FAIL}layout expected the binary in exactly 1 layer, found it in 2" 1 STUB_LAYOUT="${BUILD_TREE}/layout-layers"
build_case two-children 1 "${BUILD_FAIL}layout the index does not list exactly one linux/amd64 child" 1 STUB_LAYOUT="${BUILD_TREE}/layout-children"
# An older build's folder is refused: its record would make a failed build read as finished.
mkdir "${TMP_ROOT}/older-out"
BUILD_OUT="${TMP_ROOT}/older-out" build_case older-out 1 "${BUILD_FAIL}setup --out must name a directory that does not exist yet" 0
build_case build-error 1 "${BUILD_FAIL}build docker buildx build failed .rc=1.;.* After a network or registry error, run it again.*" 1 STUB_BUILD_RC=1
build_case binary 1 "${BUILD_FAIL}sha256 the binary hashes to .*" 1 --set "BINARY_SHA256=$(hex 0 64)"
build_case index 1 "${BUILD_FAIL}digest the index hashes to .*" 1 --set "INDEX_DIGEST=sha256:$(hex 0 64)"
# Another BuildKit may write other index bytes: said on the last line, not refused. The binary is still checked.
build_case other-buildkit 0 'IRON_PROXY_BUILD_DONE .* digest=not_checked .*' 1 --set "INDEX_DIGEST=sha256:$(hex 0 64)" STUB_BUILDKIT="$OTHER_BK"
build_case other-buildkit-binary 1 "${BUILD_FAIL}sha256 the binary hashes to .*" 1 --set "BINARY_SHA256=$(hex 0 64)" STUB_BUILDKIT="$OTHER_BK"
# An unsafe path is refused before anything is written there.
UNSAFE_OUT="/dev/shm/iron-proxy-build-test-$$"
BUILD_OUT="$UNSAFE_OUT" build_case unsafe-out 2 'FATAL: fixture dir /dev/shm/.* is a synthetic-fs path; refusing' 0
assert_eq "absent" "$([[ -e "$UNSAFE_OUT" ]] && printf 'created' || printf 'absent')" "build unsafe-out: nothing was created"
# The one docker build: no cache is read or written, nothing is pushed.
assert_eq "docker buildx build --no-cache --progress=plain --platform linux/amd64 --provenance=false --sbom=false --build-context src=OUT/src --build-arg GO_IMAGE=r.example/go:1@sha256:$(hex 1 64) --build-arg BASE_IMAGE=r.example/base:1@sha256:$(hex 1 64) --build-arg VERSION=0.1.0-soleur.1 --build-arg SOURCE_DATE_EPOCH=1700000000 --output type=oci,tar=false,dest=OUT/layout,rewrite-timestamp=true TREE/apps/web-platform/infra/iron-proxy-build" \
  "$(sed -n "s#${TMP_ROOT}/build-good/out#OUT#g; s#${TMP_ROOT}/build-good/tree#TREE#g; /^docker buildx build /p" "${TMP_ROOT}/build-good/stub.log")" "build good: the whole docker build call"

# One classifier: both callers run the shared file, and neither reads a finding by itself.
classifier_problems() {
  local file="$1" n=""
  n="$(grep -vE '^[[:space:]]*#' "$file" | grep -c 'scripts/lib/injector-image-cve\.jq' || true)"
  [[ "$n" == "1" ]] || printf 'uses=%s ' "$n"
  if grep -qE '\.vulnerability|\.artifact|ascii_downcase' < <(grep -vE '^[[:space:]]*#' "$file"); then printf 'own-copy '; fi
  return 0
}
for caller in "$WATCH_SCRIPT" "$BUILD_SCRIPT"; do
  assert_eq "" "$(classifier_problems "$caller")" "$(basename "$caller") uses the shared classifier and keeps no copy"
done
sed 's#scripts/lib/injector-image-cve\.jq#scripts/lib/other.jq#; $a jq ".matches[].vulnerability.severity"' "$WATCH_SCRIPT" > "${TMP_ROOT}/mut-classifier.sh"
assert_eq "uses=0 own-copy " "$(classifier_problems "${TMP_ROOT}/mut-classifier.sh")" "self-test: a caller with its own classifier is refused"
assert_file_exists "$CLASSIFIER" "the shared classifier exists"

# The publishing workflow scans with the watcher's Grype.
grype_pin_problems() {
  python3 -I - "$1" "$CVE_WORKFLOW" <<'PY'
import sys
import yaml

mirror, cve = (yaml.safe_load(open(p, encoding="utf-8")) for p in sys.argv[1:3])
want = cve["jobs"]["scan"]["env"]
seen = 0
for name, job in mirror["jobs"].items():
    runs = [s.get("run", "") for s in job["steps"]]
    if not any("iron-proxy-build.sh --scan" in r for r in runs):
        continue
    seen += 1
    env = {**(mirror.get("env") or {}), **(job.get("env") or {})}
    for key in ("GRYPE_VERSION", "GRYPE_SHA256"):
        if not want.get(key) or str(env.get(key)) != str(want[key]):
            print(f"{name}:{key}")
    if not any('echo "${GRYPE_SHA256}  ' in r and "| sha256sum -c -" in r for r in runs):
        print(f"{name}:unchecked")
if seen != 2:
    print(f"scanning-jobs={seen}")
PY
}
assert_eq "" "$(grype_pin_problems "$MIRROR_WORKFLOW")" "the mirror workflow scans twice, with the watcher's Grype version and sha256"
sed -E 's/^( +GRYPE_VERSION: ).*/\1"0.0.1"/' "$MIRROR_WORKFLOW" > "${TMP_ROOT}/mut-mirror-grype.yml"
assert_contains "$(grype_pin_problems "${TMP_ROOT}/mut-mirror-grype.yml")" "GRYPE_VERSION" "self-test: another Grype version is refused"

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

# 65 -> 64: the one TR4 assertion moved out (#13946); it is in workflow-environment-binders.test.ts now.
# 64 -> 277: the advisory rule, page check, scan report and one-cause read cases (#14436).
# 277 -> 491: the scanner canary, the package listing, the -soleur.N tag, the release review and the Grype pin (#14436).
# 491 -> 642: the scanner's settings, unknown fix states, hidden findings, the unreviewed count and the build's refusals (#14436).
# 642 -> 700: the scanner's own alert, Go's own library in the canary, a marked prerelease and more build refusals (#14436).
# 700 -> 709: the build's scan with a fixable finding next to rows in no known place, alone and with a hidden finding, and with
# findings that do not gate (#14828).
# 709 -> 827: the findings word in every summary and step output, its cause cases, and the second heartbeat (#14995).
# 827 -> 961: the whole workflow is compared, with a row for each escape; a rule holds every clear word (#14995).
# 961 -> 965: characters that are no blank and no line end to bash (#14995).
MIN_TESTS=965
print_results "$MIN_TESTS"
