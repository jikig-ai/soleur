#!/usr/bin/env bash
# RED-first per cq-write-failing-tests-before. Phase 5 + #13199 P6 Guard 4.
# TS17: RFC 3161 verify-replay against recorded FreeTSA .tsr fixture.
# Guard 4: Fail-closed Build manifest step in .github/workflows/cla-evidence-timestamp.yml.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
FIXTURES="$SCRIPT_DIR/fixtures"
FREETSA="$(cd "$SCRIPT_DIR/.." && pwd)/freetsa"
WORKFLOW="$REPO_ROOT/.github/workflows/cla-evidence-timestamp.yml"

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

work="$(mktemp -d)"
assert_fixture_dir "$work"
trap 'rm -rf "${work:?}"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

red()   { printf '\033[31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }

fail=0

# TS17.a: fixtures + FreeTSA certs exist.
for f in "$FIXTURES/manifest.jsonl" "$FIXTURES/response.tsr" \
         "$FREETSA/cacert.pem" "$FREETSA/tsa.crt"; do
  if [[ ! -s "$f" ]]; then
    red "FAIL: TS17.a missing or empty fixture: $f"
    fail=1
  fi
done
[[ "$fail" -eq 0 ]] && green "PASS: TS17.a fixtures + FreeTSA certs present"

# TS17.b: openssl ts -verify accepts the fixture.tsr against the fixture
# manifest + FreeTSA certs. Captures stdout+stderr and asserts the canonical
# "Verification: OK" line is present (exit 0 alone is not enough — openssl
# can emit warnings then exit 0 without verifying).
if [[ "$fail" -eq 0 ]]; then
  out=$(openssl ts -verify \
    -in "$FIXTURES/response.tsr" \
    -data "$FIXTURES/manifest.jsonl" \
    -CAfile "$FREETSA/cacert.pem" \
    -untrusted "$FREETSA/tsa.crt" 2>&1) || {
      red "FAIL: TS17.b openssl ts -verify exited non-zero"
      red "$out"
      fail=1
    }
  if [[ "$fail" -eq 0 ]] && grep -qE '^Verification: OK$' <<<"$out"; then
    green "PASS: TS17.b openssl ts -verify against fixture → Verification: OK"
  elif [[ "$fail" -eq 0 ]]; then
    red "FAIL: TS17.b openssl ts -verify did not emit 'Verification: OK'"
    red "$out"
    fail=1
  fi
fi

# TS17.c: tampering with the manifest invalidates the timestamp (the
# fixture .tsr binds the SHA-256 of the manifest bytes; any byte change
# must produce a verification failure or the chain is broken).
if [[ "$fail" -eq 0 ]]; then
  tmp_manifest="$work/tampered-manifest.jsonl"
  # Append one byte — alters SHA-256 deterministically.
  cat "$FIXTURES/manifest.jsonl" > "$tmp_manifest"
  printf 'x' >> "$tmp_manifest"
  if openssl ts -verify \
      -in "$FIXTURES/response.tsr" \
      -data "$tmp_manifest" \
      -CAfile "$FREETSA/cacert.pem" \
      -untrusted "$FREETSA/tsa.crt" >/dev/null 2>&1; then
    red "FAIL: TS17.c tampered manifest verified as OK — chain is not actually bound"
    fail=1
  else
    green "PASS: TS17.c tampered manifest fails verification"
  fi
fi

# TS17.d: cert-expiry silent-rot guard math (mirrors
# .github/workflows/cla-evidence-timestamp.yml "Verify FreeTSA cert expiry"
# step).
check_cert_expiry() {
  local enddate="$1" floor_seconds="$2"
  local end_epoch now_epoch remaining
  end_epoch=$(date -u -d "$enddate" +%s 2>/dev/null \
    || date -u -j -f "%b %d %H:%M:%S %Y %Z" "$enddate" +%s 2>/dev/null) \
    || return 2
  now_epoch=$(date -u +%s)
  remaining=$(( end_epoch - now_epoch ))
  [[ "$remaining" -ge "$floor_seconds" ]]
}

if [[ "$fail" -eq 0 ]]; then
  floor=$(( 180 * 86400 ))
  ok_d=true
  for cert in "$FREETSA/cacert.pem" "$FREETSA/tsa.crt"; do
    enddate=$(openssl x509 -in "$cert" -noout -enddate | sed 's/notAfter=//')
    if ! check_cert_expiry "$enddate" "$floor"; then
      red "FAIL: TS17.d bundled cert $cert is inside the 180-day expiry floor (enddate=$enddate); refresh apps/cla-evidence/freetsa/"
      ok_d=false
    fi
  done
  near_enddate=$(date -u -d "+30 days" +"%b %d %H:%M:%S %Y GMT" 2>/dev/null || date -u -v+30d +"%b %d %H:%M:%S %Y GMT")
  if check_cert_expiry "$near_enddate" "$floor"; then
    red "FAIL: TS17.d cert-expiry math accepted enddate=$near_enddate (30 days) against a 180-day floor"
    ok_d=false
  fi
  if $ok_d; then
    green "PASS: TS17.d cert-expiry guard math (real certs >180d; synthetic 30d rejected)"
  else
    fail=1
  fi
fi

# ── Guard 4 (#13199 P6): fail-closed Build manifest step in cla-evidence-timestamp.yml ──
# Extract the actual `Build manifest` run: block from the committed workflow YAML
# and run both static and stubbed behavioral checks against it.
build_script="$work/build-manifest.sh"
if [[ ! -r "$WORKFLOW" ]]; then
  red "FAIL: Guard 4 missing workflow at $WORKFLOW"
  fail=1
else
  python3 -c '
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text().splitlines()
in_step = False
in_run = False
run_indent = None
out = []
for line in text:
    if re.match(r"^\s*-\s*name:\s*Build manifest\s*$", line):
        in_step = True
        continue
    if in_step and not in_run:
        m = re.match(r"^(\s*)run:\s*\|\s*$", line)
        if m:
            in_run = True
            run_indent = len(m.group(1))
        continue
    if in_run:
        if line.strip() == "":
            out.append("")
            continue
        indent = len(line) - len(line.lstrip(" "))
        if indent <= run_indent:
            break
        out.append(line[run_indent + 2:])
pathlib.Path(sys.argv[2]).write_text("\n".join(out) + "\n")
' "$WORKFLOW" "$build_script"
  chmod +x "$build_script"

  # Guard 4.a: extraction validity + static prohibition on || true, 2>/dev/null, --max-items
  if ! grep -qF "list-objects-v2" "$build_script" || ! grep -qF "page_json" "$build_script"; then
    red "FAIL: Guard 4.a failed to extract Build manifest run block from $WORKFLOW"
    fail=1
  else
    non_comment="$(sed 's/#.*$//' "$build_script")"
    if grep -qE '\|\|[[:space:]]*true\b' <<<"$non_comment"; then
      red "FAIL: Guard 4.a Build manifest still contains '|| true'"
      fail=1
    elif grep -qF '2>/dev/null' <<<"$non_comment"; then
      red "FAIL: Guard 4.a Build manifest still contains '2>/dev/null'"
      fail=1
    elif grep -qF -- '--max-items' <<<"$non_comment"; then
      red "FAIL: Guard 4.a Build manifest must not pass --max-items (breaks AWS CLI auto-pagination)"
      fail=1
    else
      green "PASS: Guard 4.a Build manifest static checks (no || true, no 2>/dev/null, no --max-items)"
    fi
  fi

  # Stub aws binary under $work/bin
  stub_bin="$work/bin"
  assert_fixture_dir "$stub_bin"
  mkdir -p "$stub_bin"
  cat > "$stub_bin/aws" <<'EOF'
#!/usr/bin/env bash
prefix=""
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--prefix" ]]; then
    prefix="$2"; shift 2
  else
    shift
  fi
done
case "${STUB_AWS_MODE:?}:${prefix}" in
  populated:signatures/)
    printf '%s\n' '{"Contents":[{"Key":"signatures/b.json","ETag":"\"eb\"","Size":20,"LastModified":"2026-12-04T00:00:00Z"},{"Key":"signatures/a.json","ETag":"\"ea\"","Size":10,"LastModified":"2026-12-03T00:00:00Z"}]}'
    exit 0 ;;
  populated:allowlist/)
    printf '%s\n' '{"Contents":[{"Key":"allowlist/dependabot-bot/2026-q4.json","ETag":"\"ec\"","Size":30,"LastModified":"2026-10-01T00:00:00Z"}]}'
    exit 0 ;;
  populated:tombstones/)
    # AWS CLI v2 exits 0 with 0-byte stdout on legitimately empty prefix
    exit 0 ;;
  empty_objects:signatures/)
    printf '%s\n' '{}'; exit 0 ;;
  empty_objects:allowlist/)
    printf '%s\n' '{"Contents":[]}'; exit 0 ;;
  empty_objects:tombstones/)
    exit 0 ;;
  fail_allowlist:signatures/)
    printf '%s\n' '{"Contents":[{"Key":"signatures/a.json","ETag":"\"ea\"","Size":10,"LastModified":"2026-12-03T00:00:00Z"}]}'
    exit 0 ;;
  fail_allowlist:allowlist/)
    echo "An error occurred (AccessDenied) when calling the ListObjectsV2 operation" >&2
    exit 254 ;;
  malformed_json:signatures/)
    printf '{not-json\n'; exit 0 ;;
  bare_null:signatures/)
    printf 'null\n'; exit 0 ;;
  *)
    exit 0 ;;
esac
EOF
  chmod +x "$stub_bin/aws"

  run_manifest_step() {
    local mode="$1"
    local run_dir="$work/run-$mode"
    assert_fixture_dir "$run_dir"
    rm -rf "$run_dir"
    mkdir -p "$run_dir"
    local gh_out="$run_dir/gh.out"
    : > "$gh_out"
    (
      cd "$run_dir"
      PATH="$stub_bin:$PATH" \
      STUB_AWS_MODE="$mode" \
      R2_ENDPOINT="https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" \
      R2_BUCKET="soleur-cla-evidence" \
      YYYY_MM="2026-12" \
      GITHUB_OUTPUT="$gh_out" \
      bash "$build_script"
    ) >"$run_dir/stdout" 2>"$run_dir/stderr"
  }

  # Guard 4.b: populated signatures/ (2) + allowlist/ (1) + 0-byte empty tombstones/ -> 4 JSONL lines (sorted)
  if run_manifest_step populated; then
    lines="$(wc -l < "$work/run-populated/out/manifest.jsonl" | tr -d ' ')"
    k2="$(sed -n '2p' "$work/run-populated/out/manifest.jsonl" | jq -r '.key')"
    if [[ "$lines" == "4" && "$k2" == "signatures/a.json" ]]; then
      green "PASS: Guard 4.b populated prefixes + 0-byte empty tombstones/ -> 4 sorted JSONL lines"
    else
      red "FAIL: Guard 4.b unexpected manifest output (lines=$lines k2=$k2)"
      fail=1
    fi
  else
    red "FAIL: Guard 4.b populated run exited non-zero"
    fail=1
  fi

  # Guard 4.c: {} and {"Contents":[]} empty object shapes -> 1 header line
  if run_manifest_step empty_objects; then
    lines="$(wc -l < "$work/run-empty_objects/out/manifest.jsonl" | tr -d ' ')"
    if [[ "$lines" == "1" ]]; then
      green "PASS: Guard 4.c {} and {\"Contents\":[]} empty prefixes -> 1 header line"
    else
      red "FAIL: Guard 4.c expected 1 line, got $lines"
      fail=1
    fi
  else
    red "FAIL: Guard 4.c empty_objects run exited non-zero"
    fail=1
  fi

  # Guard 4.d: aws exit 254 on prefix 2 (allowlist/) fails closed
  if run_manifest_step fail_allowlist; then
    red "FAIL: Guard 4.d aws exit 254 on allowlist/ silently succeeded"
    fail=1
  else
    green "PASS: Guard 4.d aws exit 254 on allowlist/ fails closed"
  fi

  # Guard 4.e: malformed JSON fails closed
  if run_manifest_step malformed_json; then
    red "FAIL: Guard 4.e malformed JSON silently succeeded"
    fail=1
  else
    green "PASS: Guard 4.e malformed JSON fails closed"
  fi

  # Guard 4.f: bare null JSON fails closed
  if run_manifest_step bare_null; then
    red "FAIL: Guard 4.f bare null JSON silently succeeded"
    fail=1
  else
    green "PASS: Guard 4.f bare null JSON fails closed"
  fi
fi

if [[ "$fail" -eq 0 ]]; then
  green "ALL Phase 5 + Guard 4 timestamp.test.sh tests passed."
fi
exit "$fail"
