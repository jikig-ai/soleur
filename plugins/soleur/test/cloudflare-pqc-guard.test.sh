#!/usr/bin/env bash
# Guard 1 (#13770, Epic #13780 Wave 1.3, ADR-343):
#   1. apps/web-platform/infra/cloudflare-settings.tf pins min_tls_version = "1.2",
#      tls_1_3 = "on", zero_rtt = "off", and always_use_https = "off" on active
#      (comment-stripped, brace-balanced) HCL lines of cloudflare_zone_settings_override.soleur_ai.
#   2. apps/web-platform/infra/variables.tf scope ledger for cf_api_token_zone_settings
#      names min_tls_version, tls_1_3, and zero_rtt.
#   3. Every .github/actions/cf-tunnel-*-bridge/action.yml (cardinality floor >= 2)
#      scrubs GODEBUG, SSLKEYLOGFILE, SSL_CERT_FILE, SSL_CERT_DIR, and TUNNEL_POST_QUANTUM
#      strictly before `cloudflared access tcp` inside the same step, passes neither
#      --post-quantum nor TUNNEL_POST_QUANTUM to `access tcp`, and passes an executed
#      sub-test with hostile env vars exported.
#   4. Zero files under .github/workflows/*.yml or .github/actions/**/*.{yml,sh}
#      (excluding *.test.sh) disable Go PQ KEX via (tlsmlkem|tlskyber)=0 in either
#      shell `=` or YAML `:` syntax.
#   5. apps/web-platform/infra/cloudflared.provenance.md documents Go >= 1.24 as a
#      co-invariant for access tcp X25519MLKEM768 and tunnel run TUNNEL_POST_QUANTUM=true.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
APT_LIB="$ROOT/apps/web-platform/infra/lib/apt-bounded.sh"

# shellcheck source=../../../apps/web-platform/infra/lib/apt-bounded.sh
source "$APT_LIB"

WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/cloudflare-pqc-guard.XXXXXXXX")"
assert_fixture_dir "$WORK"
cleanup() {
  assert_fixture_dir "$WORK"
  rm -rf -- "$WORK"
}
trap cleanup EXIT

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193): prove both pass() and fail() move their counters.
_p0="$PASS" _f0="$FAIL"
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS="$_p0"
FAIL="$_f0"

# Helper 1: check cloudflare-settings.tf HCL settings block (comment-stripped, brace-balanced).
check_cf_settings_hcl() {
  local tf_path="$1"
  python3 - "$tf_path" <<'PY'
import re, sys

src = open(sys.argv[1], "r", encoding="utf-8").read()

def strip_hcl_comments(text: str) -> str:
    out = []
    i, n = 0, len(text)
    in_str = False
    while i < n:
        ch = text[i]
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '"':
            in_str = True
            out.append(ch)
            i += 1
            continue
        if ch == "#":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                if text[i] == "\n":
                    out.append("\n")
                i += 1
            i = min(i + 2, n)
            continue
        out.append(ch)
        i += 1
    return "".join(out)

def find_balanced_brace(text: str, open_idx: int) -> int:
    depth = 0
    in_str = False
    i, n = open_idx, len(text)
    while i < n:
        ch = text[i]
        if in_str:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                in_str = False
        else:
            if ch == '"':
                in_str = True
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    return i
        i += 1
    return -1

clean = strip_hcl_comments(src)
m_res = re.search(r'resource\s+"cloudflare_zone_settings_override"\s+"soleur_ai"\s*\{', clean)
if not m_res:
    print("missing resource cloudflare_zone_settings_override.soleur_ai")
    sys.exit(1)
res_end = find_balanced_brace(clean, m_res.end() - 1)
if res_end < 0:
    print("unbalanced resource block")
    sys.exit(1)
res_body = clean[m_res.end():res_end]

m_set = re.search(r'\bsettings\s*\{', res_body)
if not m_set:
    print("missing settings {} block")
    sys.exit(1)
set_end = find_balanced_brace(res_body, m_set.end() - 1)
if set_end < 0:
    print("unbalanced settings block")
    sys.exit(1)
set_body = res_body[m_set.end():set_end]

# Remove nested blocks (e.g. security_header { ... }) so only direct settings attributes remain.
top_chars = []
depth = 0
in_str = False
i = 0
while i < len(set_body):
    ch = set_body[i]
    if in_str:
        if depth == 0:
            top_chars.append(ch)
        if ch == "\\" and i + 1 < len(set_body):
            if depth == 0:
                top_chars.append(set_body[i + 1])
            i += 2
            continue
        if ch == '"':
            in_str = False
    else:
        if ch == '"':
            in_str = True
            if depth == 0:
                top_chars.append(ch)
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        elif depth == 0:
            top_chars.append(ch)
    i += 1
top_body = "".join(top_chars)

expected = {
    "min_tls_version": "1.2",
    "tls_1_3": "on",
    "zero_rtt": "off",
    "always_use_https": "off",
}
errs = []
for key, want in expected.items():
    matches = re.findall(rf'(?m)^\s*{re.escape(key)}\s*=\s*"([^"]*)"\s*$', top_body)
    if len(matches) != 1:
        errs.append(f"{key}: expected 1 assignment, found {len(matches)} ({matches})")
    elif matches[0] != want:
        errs.append(f"{key}: got {matches[0]!r}, want {want!r}")

if errs:
    print("; ".join(errs))
    sys.exit(1)
print("OK")
PY
}

# Helper 2: check all cf-tunnel-*-bridge/action.yml files via yaml.safe_load (step-scoped).
check_bridge_actions() {
  local actions_root="$1"
  local extract_dir="$2"
  python3 - "$actions_root" "$extract_dir" <<'PY'
import glob, os, re, sys, yaml

actions_root = sys.argv[1]
extract_dir = sys.argv[2]
paths = sorted(glob.glob(os.path.join(actions_root, "cf-tunnel-*-bridge", "action.yml")))
if len(paths) < 2:
    print(f"bridge cardinality floor failed: found {len(paths)}, expected >= 2")
    sys.exit(1)

required_unset = {"GODEBUG", "SSLKEYLOGFILE", "SSL_CERT_FILE", "SSL_CERT_DIR", "TUNNEL_POST_QUANTUM"}
errs = []

for idx, path in enumerate(paths):
    data = yaml.safe_load(open(path, "r", encoding="utf-8"))
    steps = (data or {}).get("runs", {}).get("steps", [])
    found_access_step = 0
    for s_idx, step in enumerate(steps):
        run = step.get("run")
        if not isinstance(run, str):
            continue
        # Strip comment lines for code analysis
        code_lines = []
        for raw_line in run.splitlines():
            stripped = raw_line.strip()
            if not stripped or stripped.startswith("#"):
                continue
            code_lines.append(stripped)
        joined = "\n".join(code_lines)
        # Check for --post-quantum anywhere in a cloudflared access tcp command
        for m in re.finditer(r'cloudflared\s+access\s+tcp(?:[^\n]*\\\n)*[^\n]*', joined):
            cmd = m.group(0)
            if "--post-quantum" in cmd or "TUNNEL_POST_QUANTUM" in cmd:
                errs.append(f"{path}: step {s_idx} passes --post-quantum/TUNNEL_POST_QUANTUM to cloudflared access tcp")
        # Step-scoped check: if this step invokes `cloudflared access tcp`, it must `unset` all 5 vars strictly before it
        access_pos = None
        for li, line in enumerate(code_lines):
            if re.search(r'\bcloudflared\s+access\s+tcp\b', line):
                access_pos = li
                break
        if access_pos is None:
            continue
        found_access_step += 1
        unset_vars = set()
        unset_lines = []
        for li in range(access_pos):
            m_u = re.match(r'^unset\s+(.+)$', code_lines[li])
            if m_u:
                tokens = m_u.group(1).split()
                unset_vars.update(tokens)
                unset_lines.append(code_lines[li])
        missing = sorted(required_unset - unset_vars)
        if missing:
            errs.append(f"{path}: step {s_idx} missing pre-access-tcp unset for {missing}")
        if extract_dir:
            out_sh = os.path.join(extract_dir, f"bridge_{idx}_{s_idx}.sh")
            with open(out_sh, "w", encoding="utf-8") as fh:
                fh.write("#!/usr/bin/env bash\nset -euo pipefail\n")
                for ul in unset_lines:
                    fh.write(ul + "\n")
                fh.write("cloudflared access tcp --loglevel warn --hostname probe.soleur.ai --url 127.0.0.1:1\n")
            os.chmod(out_sh, 0o755)
    if found_access_step < 1:
        errs.append(f"{path}: no step invokes cloudflared access tcp")

if errs:
    print(" | ".join(errs))
    sys.exit(1)
print(f"OK ({len(paths)} bridges)")
PY
}

# Helper 3: scan .github/workflows/*.yml and .github/actions/**/*.{yml,sh} (excluding *.test.sh)
# for (tlsmlkem|tlskyber)=0 in both shell `=` and YAML `:` forms.
check_github_pq_downgrade_ban() {
  local gh_root="$1"
  python3 - "$gh_root" <<'PY'
import glob, os, re, sys

gh_root = sys.argv[1]
files = []
files.extend(glob.glob(os.path.join(gh_root, "workflows", "*.yml")))
files.extend(glob.glob(os.path.join(gh_root, "workflows", "*.yaml")))
for dirpath, _, filenames in os.walk(os.path.join(gh_root, "actions")):
    for fn in filenames:
        if fn.endswith(".test.sh"):
            continue
        if fn.endswith((".yml", ".yaml", ".sh")):
            files.append(os.path.join(dirpath, fn))
files = sorted(set(files))
if len(files) < 10:
    print(f"scan cardinality floor failed: only {len(files)} files under {gh_root}")
    sys.exit(1)

pat = re.compile(r'(tlsmlkem|tlskyber)\s*=\s*0', re.IGNORECASE)
hits = []
for f in files:
    for lineno, line in enumerate(open(f, "r", encoding="utf-8"), 1):
        stripped = line.lstrip()
        if stripped.startswith("#"):
            continue
        if pat.search(line):
            hits.append(f"{f}:{lineno}: {stripped.strip()[:120]}")
if hits:
    print(" | ".join(hits))
    sys.exit(1)
print(f"OK ({len(files)} files)")
PY
}

echo "=== cloudflare-pqc-guard.test.sh (#13770 Guard 1) ==="

# 1. Real cloudflare-settings.tf passes
CASES=$((CASES + 1))
out="$(check_cf_settings_hcl "$ROOT/apps/web-platform/infra/cloudflare-settings.tf" 2>&1)"
rc=$?
if [[ "$rc" -eq 0 && "$out" == "OK" ]]; then
  pass "G1-1: apps/web-platform/infra/cloudflare-settings.tf pins min_tls_version=1.2, tls_1_3=on, zero_rtt=off, always_use_https=off"
else
  fail "G1-1: cloudflare-settings.tf check failed (rc=$rc out=$out)"
fi

# 2. variables.tf scope ledger for cf_api_token_zone_settings names min_tls_version, tls_1_3, zero_rtt
CASES=$((CASES + 1))
vars_ok="$(python3 - "$ROOT/apps/web-platform/infra/variables.tf" <<'PY'
import re, sys
src = open(sys.argv[1], "r", encoding="utf-8").read()
m = re.search(r'variable\s+"cf_api_token_zone_settings"\s*\{([^}]*)\}', src, re.S)
if not m:
    print("missing variable cf_api_token_zone_settings")
    sys.exit(1)
desc_m = re.search(r'description\s*=\s*"([^"]*)"', m.group(1))
if not desc_m:
    print("missing description")
    sys.exit(1)
desc = desc_m.group(1)
missing = [tok for tok in ("min_tls_version", "tls_1_3", "zero_rtt") if tok not in desc]
if missing:
    print(f"missing scope ledger tokens: {missing}")
    sys.exit(1)
print("OK")
PY
)"
rc=$?
if [[ "$rc" -eq 0 && "$vars_ok" == "OK" ]]; then
  pass "G1-2: variables.tf cf_api_token_zone_settings scope ledger lists min_tls_version, tls_1_3, zero_rtt"
else
  fail "G1-2: variables.tf scope ledger check failed ($vars_ok)"
fi

# 3. Real CI bridges pass static check + extract executable unset+cloudflared snippets
EXTRACT_DIR="$WORK/bridges"
mkdir -p "$EXTRACT_DIR"
CASES=$((CASES + 1))
out="$(check_bridge_actions "$ROOT/.github/actions" "$EXTRACT_DIR" 2>&1)"
rc=$?
if [[ "$rc" -eq 0 && "$out" == OK* ]]; then
  pass "G1-3: all cf-tunnel-*-bridge/action.yml pass step-scoped env scrub and no --post-quantum ($out)"
else
  fail "G1-3: CI bridge action check failed (rc=$rc out=$out)"
fi

# 4. Executed sub-test: hostile env exported -> stub cloudflared observes all 5 vars UNSET
STUB_BIN="$WORK/stub-bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/cloudflared" <<'EOF'
#!/usr/bin/env bash
printf 'GODEBUG=%s SSLKEYLOGFILE=%s SSL_CERT_FILE=%s SSL_CERT_DIR=%s TUNNEL_POST_QUANTUM=%s ARGS=%s\n' \
  "${GODEBUG-UNSET}" "${SSLKEYLOGFILE-UNSET}" "${SSL_CERT_FILE-UNSET}" "${SSL_CERT_DIR-UNSET}" "${TUNNEL_POST_QUANTUM-UNSET}" "$*"
EOF
chmod 0755 "$STUB_BIN/cloudflared"

CASES=$((CASES + 1))
exec_ok=1
exec_count=0
for bsh in "$EXTRACT_DIR"/bridge_*.sh; do
  [[ -e "$bsh" ]] || continue
  exec_count=$((exec_count + 1))
  run_out="$(
    PATH="$STUB_BIN:$PATH" \
    GODEBUG="tlsmlkem=0" \
    SSLKEYLOGFILE="/tmp/leak.log" \
    SSL_CERT_FILE="/tmp/evil.pem" \
    SSL_CERT_DIR="/tmp/evil-ca" \
    TUNNEL_POST_QUANTUM="true" \
    bash "$bsh" 2>&1
  )" || exec_ok=0
  if [[ "$run_out" != *"GODEBUG=UNSET SSLKEYLOGFILE=UNSET SSL_CERT_FILE=UNSET SSL_CERT_DIR=UNSET TUNNEL_POST_QUANTUM=UNSET"* ]]; then
    exec_ok=0
    echo "    exec mismatch in $bsh: $run_out"
  fi
done
if [[ "$exec_count" -ge 2 && "$exec_ok" -eq 1 ]]; then
  pass "G1-4: executed scrub snippets across $exec_count bridges cleared all 5 hostile Go/TLS env vars before cloudflared access tcp"
else
  fail "G1-4: executed scrub check failed (count=$exec_count ok=$exec_ok)"
fi

# 5. Real .github/ tree has zero (tlsmlkem|tlskyber)=0 downgrades
CASES=$((CASES + 1))
out="$(check_github_pq_downgrade_ban "$ROOT/.github" 2>&1)"
rc=$?
if [[ "$rc" -eq 0 && "$out" == OK* ]]; then
  pass "G1-5: .github/ workflows and actions contain zero (tlsmlkem|tlskyber)=0 downgrades ($out)"
else
  fail "G1-5: .github/ PQ downgrade scan failed (rc=$rc out=$out)"
fi

# 6. cloudflared.provenance.md documents Go >= 1.24 co-invariant
CASES=$((CASES + 1))
prov="$ROOT/apps/web-platform/infra/cloudflared.provenance.md"
if grep -qE 'Go[[:space:]]*>=[[:space:]]*1\.24' "$prov" \
   && grep -qF 'X25519MLKEM768' "$prov" \
   && grep -qF 'TUNNEL_POST_QUANTUM=true' "$prov"; then
  pass "G1-6: cloudflared.provenance.md documents Go >= 1.24 co-invariant (X25519MLKEM768 + TUNNEL_POST_QUANTUM=true)"
else
  fail "G1-6: cloudflared.provenance.md missing Go >= 1.24 / X25519MLKEM768 / TUNNEL_POST_QUANTUM=true co-invariant"
fi

# --- Mutation Matrix (prove every guard discriminates) ---

# Mutant 1a: tls_1_3 = "zrt"
CASES=$((CASES + 1))
m1a="$WORK/m1a.tf"
sed 's/tls_1_3[[:space:]]*=[[:space:]]*"on"/tls_1_3 = "zrt"/' "$ROOT/apps/web-platform/infra/cloudflare-settings.tf" > "$m1a"
if ! check_cf_settings_hcl "$m1a" >/dev/null 2>&1; then
  pass "M1a: mutant tls_1_3=\"zrt\" rejected"
else
  fail "M1a: mutant tls_1_3=\"zrt\" passed unexpectedly"
fi

# Mutant 1b: commented-out tls_1_3 decoy
CASES=$((CASES + 1))
m1b="$WORK/m1b.tf"
sed 's/^\([[:space:]]*\)tls_1_3/\1# tls_1_3/' "$ROOT/apps/web-platform/infra/cloudflare-settings.tf" > "$m1b"
if ! check_cf_settings_hcl "$m1b" >/dev/null 2>&1; then
  pass "M1b: mutant commented # tls_1_3 decoy rejected"
else
  fail "M1b: mutant commented # tls_1_3 decoy passed unexpectedly"
fi

# Mutant 1c: zero_rtt = "on"
CASES=$((CASES + 1))
m1c="$WORK/m1c.tf"
sed 's/zero_rtt[[:space:]]*=[[:space:]]*"off"/zero_rtt = "on"/' "$ROOT/apps/web-platform/infra/cloudflare-settings.tf" > "$m1c"
if ! check_cf_settings_hcl "$m1c" >/dev/null 2>&1; then
  pass "M1c: mutant zero_rtt=\"on\" rejected"
else
  fail "M1c: mutant zero_rtt=\"on\" passed unexpectedly"
fi

# Mutant 2a: min_tls_version = "1.3"
CASES=$((CASES + 1))
m2a="$WORK/m2a.tf"
sed 's/min_tls_version[[:space:]]*=[[:space:]]*"1\.2"/min_tls_version = "1.3"/' "$ROOT/apps/web-platform/infra/cloudflare-settings.tf" > "$m2a"
if ! check_cf_settings_hcl "$m2a" >/dev/null 2>&1; then
  pass "M2a: mutant min_tls_version=\"1.3\" rejected"
else
  fail "M2a: mutant min_tls_version=\"1.3\" passed unexpectedly"
fi

# Mutant 2b: min_tls_version = "1.1"
CASES=$((CASES + 1))
m2b="$WORK/m2b.tf"
sed 's/min_tls_version[[:space:]]*=[[:space:]]*"1\.2"/min_tls_version = "1.1"/' "$ROOT/apps/web-platform/infra/cloudflare-settings.tf" > "$m2b"
if ! check_cf_settings_hcl "$m2b" >/dev/null 2>&1; then
  pass "M2b: mutant min_tls_version=\"1.1\" rejected"
else
  fail "M2b: mutant min_tls_version=\"1.1\" passed unexpectedly"
fi

# Mutant 3: --post-quantum added to SECOND bridge (cf-tunnel-registry-bridge)
CASES=$((CASES + 1))
m3_root="$WORK/m3-actions"
mkdir -p "$m3_root/cf-tunnel-ssh-bridge" "$m3_root/cf-tunnel-registry-bridge"
cp "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$m3_root/cf-tunnel-ssh-bridge/action.yml"
sed 's/cloudflared access tcp/cloudflared access tcp --post-quantum/' \
  "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" > "$m3_root/cf-tunnel-registry-bridge/action.yml"
if ! check_bridge_actions "$m3_root" "" >/dev/null 2>&1; then
  pass "M3: mutant --post-quantum on second bridge (cf-tunnel-registry-bridge) rejected"
else
  fail "M3: mutant --post-quantum on second bridge passed unexpectedly"
fi

# Mutant 4a: unset GODEBUG removed from cf-tunnel-ssh-bridge
CASES=$((CASES + 1))
m4a_root="$WORK/m4a-actions"
mkdir -p "$m4a_root/cf-tunnel-ssh-bridge" "$m4a_root/cf-tunnel-registry-bridge"
sed '/unset GODEBUG/d' "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" > "$m4a_root/cf-tunnel-ssh-bridge/action.yml"
cp "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" "$m4a_root/cf-tunnel-registry-bridge/action.yml"
if ! check_bridge_actions "$m4a_root" "" >/dev/null 2>&1; then
  pass "M4a: mutant removing unset GODEBUG from cf-tunnel-ssh-bridge rejected"
else
  fail "M4a: mutant removing unset GODEBUG passed unexpectedly"
fi

# Mutant 4b: YAML colon syntax GODEBUG: tlsmlkem=0 in a synthetic workflow
CASES=$((CASES + 1))
m4b_root="$WORK/m4b-gh"
mkdir -p "$m4b_root/workflows" "$m4b_root/actions"
for i in $(seq 1 10); do
  printf 'name: ok-%s\n' "$i" > "$m4b_root/workflows/ok-${i}.yml"
done
printf 'env:\n  GODEBUG: tlsmlkem=0\n' > "$m4b_root/workflows/bad.yml"
if ! check_github_pq_downgrade_ban "$m4b_root" >/dev/null 2>&1; then
  pass "M4b: mutant YAML colon GODEBUG: tlsmlkem=0 rejected"
else
  fail "M4b: mutant YAML colon GODEBUG: tlsmlkem=0 passed unexpectedly"
fi

echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="

MIN_CASES=14
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
