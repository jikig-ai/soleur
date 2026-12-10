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

# shellcheck disable=SC1091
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
# Closes conditional unset, inline `#` comments on unset, post-unset re-exports/assignments,
# inline leading env prefixes on cloudflared access tcp, pre-subcommand --post-quantum,
# and multiple cloudflared access tcp invocations per step.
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
reexport_pat = re.compile(r'\b(GODEBUG|SSLKEYLOGFILE|SSL_CERT_FILE|SSL_CERT_DIR|TUNNEL_POST_QUANTUM)=')
errs = []

def strip_inline_comment(line: str) -> str:
    in_s = False
    in_d = False
    i = 0
    while i < len(line):
        c = line[i]
        if c == "\\" and not in_s and i + 1 < len(line):
            i += 2
            continue
        if c == "'" and not in_d:
            in_s = not in_s
        elif c == '"' and not in_s:
            in_d = not in_d
        elif c == "#" and not in_s and not in_d and (i == 0 or line[i - 1].isspace()):
            return line[:i].rstrip()
        i += 1
    return line.rstrip()

for idx, path in enumerate(paths):
    data = yaml.safe_load(open(path, "r", encoding="utf-8"))
    steps = (data or {}).get("runs", {}).get("steps", [])
    found_access_step = 0
    for s_idx, step in enumerate(steps):
        run = step.get("run")
        if not isinstance(run, str):
            continue
        # Preserve indentation and reconstruct logical backslash-continued lines
        raw_lines = run.splitlines()
        logical = []
        buf = ""
        buf_indent = 0
        for rl in raw_lines:
            cleaned = strip_inline_comment(rl)
            if not cleaned.strip():
                continue
            if not buf:
                buf_indent = len(rl) - len(rl.lstrip(" \t"))
            if cleaned.endswith("\\"):
                buf += cleaned[:-1].rstrip() + " "
            else:
                buf += cleaned.strip()
                logical.append((buf_indent, buf))
                buf = ""
        if buf:
            logical.append((buf_indent, buf.strip()))

        # Find ALL cloudflared access tcp invocations in this step
        access_indices = [
            li for li, (_, ln) in enumerate(logical)
            if re.search(r'\bcloudflared\b.*\baccess\s+tcp\b', ln)
        ]
        if not access_indices:
            continue
        found_access_step += 1

        # Track top-level unconditional unset state chronologically across the step
        if_depth = 0
        currently_unset = set()
        for li, (indent, ln) in enumerate(logical):
            if re.match(r'^(if|while|until|for|case)\b', ln) and not re.search(r'\b(fi|done|esac)\b', ln):
                if_depth += 1
            if li in access_indices:
                # Check for --post-quantum or TUNNEL_POST_QUANTUM anywhere on the command line (including prefix/global flags)
                if "--post-quantum" in ln or "TUNNEL_POST_QUANTUM" in ln:
                    errs.append(f"{path}: step {s_idx} passes --post-quantum/TUNNEL_POST_QUANTUM on cloudflared access tcp line")
                if reexport_pat.search(ln):
                    errs.append(f"{path}: step {s_idx} sets scrubbed Go/TLS env var inline on cloudflared access tcp line")
                missing = sorted(required_unset - currently_unset)
                if missing:
                    errs.append(f"{path}: step {s_idx} missing unconditional pre-access-tcp unset for {missing}")
                if extract_dir:
                    # Include every line from earliest unset through this invocation
                    first_unset = next((i for i in range(li) if re.match(r'^unset\s+', logical[i][1])), li)
                    window = [logical[i][1] for i in range(first_unset, li)]
                    out_sh = os.path.join(extract_dir, f"bridge_{idx}_{s_idx}_{li}.sh")
                    with open(out_sh, "w", encoding="utf-8") as fh:
                        fh.write("#!/usr/bin/env bash\nset -euo pipefail\n")
                        for wln in window:
                            fh.write(wln + "\n")
                        fh.write("cloudflared access tcp --loglevel warn --hostname probe.soleur.ai --url 127.0.0.1:1\n")
                    os.chmod(out_sh, 0o755)
            else:
                m_u = re.match(r'^unset\s+(.+)$', ln)
                if m_u and if_depth == 0 and indent == 0 and not re.search(r'[;&|]', m_u.group(1)):
                    tokens = m_u.group(1).split()
                    currently_unset.update(tokens)
                # Any subsequent assignment/export of a scrubbed var invalidates its unset state
                for m_re in reexport_pat.finditer(ln):
                    currently_unset.discard(m_re.group(1))
            if re.search(r'\b(fi|done|esac)\b', ln) and if_depth > 0:
                if_depth -= 1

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

# Helper 4: comment-stripped HCL variables.tf scope ledger check
check_variables_ledger() {
  python3 - "$1" <<'PY'
import re, sys
raw = open(sys.argv[1], "r", encoding="utf-8").read()
# Strip line comments (# and //) outside quoted strings
out = []
in_str = False
i = 0
n = len(raw)
while i < n:
    c = raw[i]
    if in_str:
        out.append(c)
        if c == "\\" and i + 1 < n:
            out.append(raw[i + 1]); i += 2; continue
        if c == '"':
            in_str = False
        i += 1
    else:
        if c == '"':
            in_str = True; out.append(c); i += 1
        elif c == "#" or (c == "/" and i + 1 < n and raw[i + 1] == "/"):
            while i < n and raw[i] != "\n":
                i += 1
        elif c == "/" and i + 1 < n and raw[i + 1] == "*":
            i += 2
            while i + 1 < n and not (raw[i] == "*" and raw[i + 1] == "/"):
                i += 1
            i += 2
        else:
            out.append(c); i += 1
src = "".join(out)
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
}

# Helper 5: cloudflared.provenance.md Go >= 1.24 co-invariant check (HTML-comment-stripped, negation-proof)
check_provenance_doc() {
  python3 - "$1" <<'PY'
import re, sys
raw = open(sys.argv[1], "r", encoding="utf-8").read()
# Strip HTML comments
stripped = re.sub(r'<!--.*?-->', '', raw, flags=re.S)
active_lines = [ln.strip() for ln in stripped.splitlines() if ln.strip()]
neg_re = re.compile(r'\b(not\s+required|no\s+longer\s+required|deprecated|do\s+not\s+use)\b', re.I)
matched_go = [ln for ln in active_lines if re.search(r'Go\s*>=\s*1\.24', ln) and not neg_re.search(ln)]
matched_kex = [ln for ln in active_lines if 'X25519MLKEM768' in ln and not neg_re.search(ln)]
matched_pq = [ln for ln in active_lines if 'TUNNEL_POST_QUANTUM=true' in ln and not neg_re.search(ln)]
if not (matched_go and matched_kex and matched_pq):
    print("missing positive Go >= 1.24 / X25519MLKEM768 / TUNNEL_POST_QUANTUM=true co-invariant")
    sys.exit(1)
print("OK")
PY
}

# 2. variables.tf scope ledger for cf_api_token_zone_settings names min_tls_version, tls_1_3, zero_rtt
CASES=$((CASES + 1))
vars_ok="$(check_variables_ledger "$ROOT/apps/web-platform/infra/variables.tf" 2>&1)"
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
  pass "G1-4a: executed scrub snippets across $exec_count bridges cleared all 5 hostile Go/TLS env vars before cloudflared access tcp"
else
  fail "G1-4a: executed scrub check failed (count=$exec_count ok=$exec_ok)"
fi

# G1-4b negative control: executing without unset leaks hostile GODEBUG into stub cloudflared
CASES=$((CASES + 1))
neg_out="$(
  PATH="$STUB_BIN:$PATH" \
  GODEBUG="tlsmlkem=0" \
  TUNNEL_POST_QUANTUM="true" \
  cloudflared access tcp --hostname probe.soleur.ai 2>&1
)"
if [[ "$neg_out" == *"GODEBUG=tlsmlkem=0"* && "$neg_out" == *"TUNNEL_POST_QUANTUM=true"* ]]; then
  pass "G1-4b: negative control proves stub cloudflared observes hostile env when unset is absent"
else
  fail "G1-4b: negative control did not observe hostile env ($neg_out)"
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
prov_out="$(check_provenance_doc "$prov" 2>&1)"
rc=$?
if [[ "$rc" -eq 0 && "$prov_out" == "OK" ]]; then
  pass "G1-6: cloudflared.provenance.md documents Go >= 1.24 co-invariant (X25519MLKEM768 + TUNNEL_POST_QUANTUM=true)"
else
  fail "G1-6: cloudflared.provenance.md check failed (rc=$rc out=$prov_out)"
fi

# --- Mutation Matrix (cmp-verified landing + rc==1 + expected error reason) ---
assert_mutant_fails() {
  local label="$1" orig="$2" mut="$3" expected_err="$4"; shift 4
  CASES=$((CASES + 1))
  if [[ -n "$orig" && -f "$orig" && -f "$mut" ]] && cmp -s "$orig" "$mut"; then
    fail "$label: mutant did not modify target file"
    return
  fi
  local mrc=0 mout=""
  mout="$("$@" 2>&1)" || mrc=$?
  if [[ "$mrc" -eq 1 && "$mout" == *"$expected_err"* ]]; then
    pass "$label"
  else
    fail "$label: expected rc=1 + '$expected_err', got rc=$mrc out=$mout"
  fi
}

CF_TF="$ROOT/apps/web-platform/infra/cloudflare-settings.tf"
m1a="$WORK/m1a.tf"
sed 's/tls_1_3[[:space:]]*=[[:space:]]*"on"/tls_1_3 = "zrt"/' "$CF_TF" > "$m1a"
assert_mutant_fails "M1a: mutant tls_1_3=\"zrt\" rejected" "$CF_TF" "$m1a" "tls_1_3" check_cf_settings_hcl "$m1a"

m1b="$WORK/m1b.tf"
sed 's/^\([[:space:]]*\)tls_1_3/\1# tls_1_3/' "$CF_TF" > "$m1b"
assert_mutant_fails "M1b: mutant commented # tls_1_3 decoy rejected" "$CF_TF" "$m1b" "tls_1_3" check_cf_settings_hcl "$m1b"

m1c="$WORK/m1c.tf"
sed 's/zero_rtt[[:space:]]*=[[:space:]]*"off"/zero_rtt = "on"/' "$CF_TF" > "$m1c"
assert_mutant_fails "M1c: mutant zero_rtt=\"on\" rejected" "$CF_TF" "$m1c" "zero_rtt" check_cf_settings_hcl "$m1c"

m2a="$WORK/m2a.tf"
sed 's/min_tls_version[[:space:]]*=[[:space:]]*"1\.2"/min_tls_version = "1.3"/' "$CF_TF" > "$m2a"
assert_mutant_fails "M2a: mutant min_tls_version=\"1.3\" rejected" "$CF_TF" "$m2a" "min_tls_version" check_cf_settings_hcl "$m2a"

m2b="$WORK/m2b.tf"
sed 's/min_tls_version[[:space:]]*=[[:space:]]*"1\.2"/min_tls_version = "1.1"/' "$CF_TF" > "$m2b"
assert_mutant_fails "M2b: mutant min_tls_version=\"1.1\" rejected" "$CF_TF" "$m2b" "min_tls_version" check_cf_settings_hcl "$m2b"

# M2c: variables.tf missing zero_rtt token
VARS_TF="$ROOT/apps/web-platform/infra/variables.tf"
m2c="$WORK/m2c-vars.tf"
sed 's/zero_rtt/removed_setting/g' "$VARS_TF" > "$m2c"
assert_mutant_fails "M2c: mutant variables.tf dropping zero_rtt rejected" "$VARS_TF" "$m2c" "zero_rtt" check_variables_ledger "$m2c"

# M2d: provenance.md negated Go >= 1.24 claim
m2d="$WORK/m2d-prov.md"
sed 's/Go >= 1.24/Go >= 1.24 is NOT required/' "$prov" > "$m2d"
assert_mutant_fails "M2d: mutant negated Go >= 1.24 provenance rejected" "$prov" "$m2d" "missing positive Go >= 1.24" check_provenance_doc "$m2d"

# M3: --post-quantum added to SECOND bridge (cf-tunnel-registry-bridge)
m3_root="$WORK/m3-actions"
mkdir -p "$m3_root/cf-tunnel-ssh-bridge" "$m3_root/cf-tunnel-registry-bridge"
cp "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$m3_root/cf-tunnel-ssh-bridge/action.yml"
sed 's/cloudflared access tcp/cloudflared access tcp --post-quantum/' \
  "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" > "$m3_root/cf-tunnel-registry-bridge/action.yml"
assert_mutant_fails "M3: mutant --post-quantum on second bridge rejected" \
  "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" "$m3_root/cf-tunnel-registry-bridge/action.yml" \
  "--post-quantum" check_bridge_actions "$m3_root" ""

# M4a: unset GODEBUG removed from cf-tunnel-ssh-bridge
m4a_root="$WORK/m4a-actions"
mkdir -p "$m4a_root/cf-tunnel-ssh-bridge" "$m4a_root/cf-tunnel-registry-bridge"
sed '/unset GODEBUG/d' "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" > "$m4a_root/cf-tunnel-ssh-bridge/action.yml"
cp "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" "$m4a_root/cf-tunnel-registry-bridge/action.yml"
assert_mutant_fails "M4a: mutant removing unset GODEBUG from cf-tunnel-ssh-bridge rejected" \
  "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$m4a_root/cf-tunnel-ssh-bridge/action.yml" \
  "missing unconditional pre-access-tcp unset" check_bridge_actions "$m4a_root" ""

# M4c: conditional `if false; then unset ...; fi` + post-unset re-export + inline env prefix bypasses rejected
m4c_root="$WORK/m4c-actions"
mkdir -p "$m4c_root/cf-tunnel-ssh-bridge" "$m4c_root/cf-tunnel-registry-bridge"
cp "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" "$m4c_root/cf-tunnel-registry-bridge/action.yml"
sed 's/unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM/if false; then\n            unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM\n          fi/' \
  "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" > "$m4c_root/cf-tunnel-ssh-bridge/action.yml"
assert_mutant_fails "M4c: mutant conditional if-false unset rejected" \
  "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$m4c_root/cf-tunnel-ssh-bridge/action.yml" \
  "missing unconditional pre-access-tcp unset" check_bridge_actions "$m4c_root" ""

m4d_root="$WORK/m4d-actions"
mkdir -p "$m4d_root/cf-tunnel-ssh-bridge" "$m4d_root/cf-tunnel-registry-bridge"
cp "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" "$m4d_root/cf-tunnel-registry-bridge/action.yml"
sed 's/cloudflared access tcp/TUNNEL_POST_QUANTUM=true cloudflared access tcp/' \
  "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" > "$m4d_root/cf-tunnel-ssh-bridge/action.yml"
assert_mutant_fails "M4d: mutant inline TUNNEL_POST_QUANTUM=true prefix on access tcp rejected" \
  "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$m4d_root/cf-tunnel-ssh-bridge/action.yml" \
  "TUNNEL_POST_QUANTUM" check_bridge_actions "$m4d_root" ""

m4e_root="$WORK/m4e-actions"
mkdir -p "$m4e_root/cf-tunnel-ssh-bridge" "$m4e_root/cf-tunnel-registry-bridge"
cp "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" "$m4e_root/cf-tunnel-registry-bridge/action.yml"
sed 's/unset GODEBUG SSLKEYLOGFILE/unset GODEBUG # SSLKEYLOGFILE/' \
  "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" > "$m4e_root/cf-tunnel-ssh-bridge/action.yml"
assert_mutant_fails "M4e: mutant inline # comment on unset rejected" \
  "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$m4e_root/cf-tunnel-ssh-bridge/action.yml" \
  "missing unconditional pre-access-tcp unset" check_bridge_actions "$m4e_root" ""

# M4f: post-unset re-export before cloudflared access tcp rejected
m4f_root="$WORK/m4f-actions"
mkdir -p "$m4f_root/cf-tunnel-ssh-bridge" "$m4f_root/cf-tunnel-registry-bridge"
cp "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" "$m4f_root/cf-tunnel-registry-bridge/action.yml"
sed 's/unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM/unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM\n          export GODEBUG=tlsmlkem=0/' \
  "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" > "$m4f_root/cf-tunnel-ssh-bridge/action.yml"
assert_mutant_fails "M4f: mutant post-unset export GODEBUG=tlsmlkem=0 rejected" \
  "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$m4f_root/cf-tunnel-ssh-bridge/action.yml" \
  "missing unconditional pre-access-tcp unset" check_bridge_actions "$m4f_root" ""

# M4g: pre-subcommand global flag cloudflared --post-quantum access tcp rejected
m4g_root="$WORK/m4g-actions"
mkdir -p "$m4g_root/cf-tunnel-ssh-bridge" "$m4g_root/cf-tunnel-registry-bridge"
cp "$ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$m4g_root/cf-tunnel-ssh-bridge/action.yml"
sed 's/cloudflared access tcp/cloudflared --post-quantum access tcp/' \
  "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" > "$m4g_root/cf-tunnel-registry-bridge/action.yml"
assert_mutant_fails "M4g: mutant pre-subcommand cloudflared --post-quantum access tcp rejected" \
  "$ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml" "$m4g_root/cf-tunnel-registry-bridge/action.yml" \
  "--post-quantum" check_bridge_actions "$m4g_root" ""

# M4b: YAML colon syntax GODEBUG: tlsmlkem=0 in a synthetic workflow
m4b_root="$WORK/m4b-gh"
mkdir -p "$m4b_root/workflows" "$m4b_root/actions"
for i in $(seq 1 10); do
  printf 'name: ok-%s\n' "$i" > "$m4b_root/workflows/ok-${i}.yml"
done
printf 'env:\n  GODEBUG: tlsmlkem=0\n' > "$m4b_root/workflows/bad.yml"
assert_mutant_fails "M4b: mutant YAML colon GODEBUG: tlsmlkem=0 rejected" "" "" "tlsmlkem=0" check_github_pq_downgrade_ban "$m4b_root"

echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="

MIN_CASES=22
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
