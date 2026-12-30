#!/usr/bin/env bash
# RED-first test suite for apps/cla-evidence/scripts/cla-archival-anchor.sh (#13779, Pillar 1, Guard 2).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SUT="$SCRIPT_DIR/cla-archival-anchor.sh"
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

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

PASS=0
FAIL=0
CASES=0

pass() {
  PASS=$((PASS + 1))
  printf '  PASS: %s\n' "$1"
}

fail() {
  FAIL=$((FAIL + 1))
  printf '  FAIL: %s\n' "$1"
  if [[ -n "${2:-}" ]]; then
    printf '        %s\n' "$2"
  fi
}

# --- ADR-193 instrument self-test (before any test case runs) -------------------------------------
_p0=$PASS
_f0=$FAIL
pass "instrument-probe-ok" >/dev/null
fail "instrument-probe-bad" >/dev/null
if [[ $((PASS - _p0)) -ne 1 || $((FAIL - _f0)) -ne 1 ]]; then
  printf 'INSTRUMENT SELF-TEST FAILED: pass delta=%d fail delta=%d\n' "$((PASS - _p0))" "$((FAIL - _f0))" >&2
  exit 1
fi
PASS=$_p0
FAIL=$_f0

# --- Synthetic local RFC 3161 TSA (CA + TSA cert for offline openssl ts -reply / -verify) ---------
TSA_DIR="$WORK/tsa"
assert_fixture_dir "$TSA_DIR"
mkdir -p "$TSA_DIR"

cat > "$TSA_DIR/openssl.cnf" <<'EOF'
[ ca ]
default_ca = CA_default

[ CA_default ]
dir = .
database = $dir/index.txt
serial = $dir/serial
new_certs_dir = $dir
default_md = sha256
policy = policy_any

[ policy_any ]
commonName = supplied

[ req ]
distinguished_name = dn
prompt = no

[ dn ]
CN = Synthetic Test TSA

[ v3_ca ]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash

[ v3_tsa ]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,timeStamping
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid

[ tsa ]
default_tsa = tsa_config

[ tsa_config ]
dir = .
serial = $dir/tsaserial
signer_cert = $dir/tsa.crt
signer_key = $dir/tsa.key
signer_digest = sha256
default_policy = 1.2.3.4.1
digests = sha256, sha512
ess_cert_id_alg = sha256
EOF

printf '01\n' > "$TSA_DIR/tsaserial"
openssl genrsa -out "$TSA_DIR/ca.key" 2048 2>/dev/null
openssl req -x509 -new -key "$TSA_DIR/ca.key" -sha256 -days 30 \
  -subj "/CN=Synthetic CLA Test CA" \
  -config "$TSA_DIR/openssl.cnf" -extensions v3_ca \
  -out "$TSA_DIR/cacert.pem" 2>/dev/null
openssl genrsa -out "$TSA_DIR/tsa.key" 2048 2>/dev/null
openssl req -new -key "$TSA_DIR/tsa.key" \
  -subj "/CN=Synthetic CLA Test TSA" \
  -config "$TSA_DIR/openssl.cnf" \
  -out "$TSA_DIR/tsa.csr" 2>/dev/null
openssl x509 -req -in "$TSA_DIR/tsa.csr" \
  -CA "$TSA_DIR/cacert.pem" -CAkey "$TSA_DIR/ca.key" -CAcreateserial \
  -sha256 -days 30 \
  -extfile "$TSA_DIR/openssl.cnf" -extensions v3_tsa \
  -out "$TSA_DIR/tsa.crt" 2>/dev/null

# Helper: mint a valid FreeTSA-style (SHA-256) .tsr for a manifest file
mint_sha256_tsr() {
  local data_f="$1" out_tsr="$2" tsq_f="$WORK/tmp-mint.tsq"
  openssl ts -query -data "$data_f" -sha256 -cert -no_nonce -out "$tsq_f"
  ( cd "$TSA_DIR" && openssl ts -reply -config "$TSA_DIR/openssl.cnf" -queryfile "$tsq_f" -out "$out_tsr" 2>/dev/null )
}

# Helper: mint a SHA-512 .tsr for an anchor file
mint_sha512_tsr() {
  local data_f="$1" out_tsr="$2" tsq_f="$WORK/tmp-mint512.tsq"
  openssl ts -query -data "$data_f" -sha512 -cert -no_nonce -out "$tsq_f"
  ( cd "$TSA_DIR" && openssl ts -reply -config "$TSA_DIR/openssl.cnf" -queryfile "$tsq_f" -out "$out_tsr" 2>/dev/null )
}

# Helper: build a synthetic monthly manifest.jsonl
make_manifest() {
  local ym="$1" out_f="$2" extra="${3:-alpha}"
  assert_fixture_dir "$out_f"
  printf '{"manifest_yyyy_mm":"%s","schema_version":"1.0"}\n{"key":"signatures/%s.json","etag":"\\"deadbeef\\"","size":42,"last_modified":"%s-01T00:00:00Z"}\n' \
    "$ym" "$extra" "$ym" > "$out_f"
}

echo "=== cla-archival-anchor.test.sh ==="

# --------------------------------------------------------------------------------------------------
# 1. AP-025 unconditional statement-1 xtrace / BASH_XTRACEFD self-refusal (exit 78)
# --------------------------------------------------------------------------------------------------
CASES=$((CASES + 1))
rc=0
out="$(bash -x "$SUT" --help 2>&1)" || rc=$?
if [[ "$rc" -eq 78 ]]; then pass "AP-025: bash -x exits 78"; else fail "AP-025: bash -x exits 78" "got rc=$rc out=$out"; fi

CASES=$((CASES + 1))
rc=0
out="$(env SHELLOPTS=xtrace bash "$SUT" --help 2>&1)" || rc=$?
if [[ "$rc" -eq 78 ]]; then pass "AP-025: SHELLOPTS=xtrace exits 78"; else fail "AP-025: SHELLOPTS=xtrace exits 78" "got rc=$rc out=$out"; fi

CASES=$((CASES + 1))
rc=0
out="$(env BASH_XTRACEFD=9 bash "$SUT" --help 2>&1)" || rc=$?
if [[ "$rc" -eq 78 ]]; then pass "AP-025: BASH_XTRACEFD set exits 78"; else fail "AP-025: BASH_XTRACEFD set exits 78" "got rc=$rc out=$out"; fi

# --------------------------------------------------------------------------------------------------
# 2. Build live origin/cla-signatures-shaped fixture + 3-month chain + same-month retry
# --------------------------------------------------------------------------------------------------
CHAIN="$WORK/chain"
assert_fixture_dir "$CHAIN"
mkdir -p "$CHAIN/migration-13199-p6" "$CHAIN/2026-11" "$CHAIN/2026-12" "$CHAIN/2027-01" "$CHAIN/2027-02" "$CHAIN/2027-03"
printf '{"migration":"p6"}\n' > "$CHAIN/migration-13199-p6/provenance.jsonl"

# Pre-genesis months (like live origin/cla-signatures 2026-11 and 2026-12): manifest + tsr, NO chain-anchor.json
make_manifest "2026-11" "$CHAIN/2026-11/manifest.jsonl" "pre1"
mint_sha256_tsr "$CHAIN/2026-11/manifest.jsonl" "$CHAIN/2026-11/manifest.tsr"
make_manifest "2026-12" "$CHAIN/2026-12/manifest.jsonl" "pre2"
mint_sha256_tsr "$CHAIN/2026-12/manifest.jsonl" "$CHAIN/2026-12/manifest.tsr"

# Month 1 (2027-01): GENESIS
make_manifest "2027-01" "$CHAIN/2027-01/manifest.jsonl" "m1"
mint_sha256_tsr "$CHAIN/2027-01/manifest.jsonl" "$CHAIN/2027-01/manifest.tsr"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" build --yyyy-mm 2027-01 \
  --manifest "$CHAIN/2027-01/manifest.jsonl" \
  --tsr "$CHAIN/2027-01/manifest.tsr" \
  --timestamps-dir "$CHAIN" \
  --out "$CHAIN/2027-01/chain-anchor.json" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then pass "build: 2027-01 GENESIS exits 0"; else fail "build: 2027-01 GENESIS exits 0" "rc=$rc $out"; fi

CASES=$((CASES + 1))
if jq -e -s '
  length == 1 and (.[0] |
    (keys | sort) == ["anchor_yyyy_mm","chain_sha512","manifest_sha256","manifest_sha512","prev_chain_sha512","prev_yyyy_mm","schema_version","tsr_sha256","tsr_sha512"]
    and .schema_version == "1.0"
    and .anchor_yyyy_mm == "2027-01"
    and .prev_yyyy_mm == null
    and .prev_chain_sha512 == "GENESIS"
    and (.manifest_sha256 | test("^[0-9a-f]{64}$"))
    and (.manifest_sha512 | test("^[0-9a-f]{128}$"))
    and (.tsr_sha256 | test("^[0-9a-f]{64}$"))
    and (.tsr_sha512 | test("^[0-9a-f]{128}$"))
    and (.chain_sha512 | test("^[0-9a-f]{128}$"))
  )
' "$CHAIN/2027-01/chain-anchor.json" >/dev/null 2>&1; then
  pass "build: 2027-01 has exact closed 9-key schema and GENESIS fields"
else
  fail "build: 2027-01 closed 9-key schema mismatch" "$(cat "$CHAIN/2027-01/chain-anchor.json" 2>/dev/null || true)"
fi

# Month 2 (2027-02): chained to 2027-01
make_manifest "2027-02" "$CHAIN/2027-02/manifest.jsonl" "m2"
mint_sha256_tsr "$CHAIN/2027-02/manifest.jsonl" "$CHAIN/2027-02/manifest.tsr"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" build --yyyy-mm 2027-02 \
  --manifest "$CHAIN/2027-02/manifest.jsonl" \
  --tsr "$CHAIN/2027-02/manifest.tsr" \
  --timestamps-dir "$CHAIN" \
  --out "$CHAIN/2027-02/chain-anchor.json" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then pass "build: 2027-02 chained exits 0"; else fail "build: 2027-02 chained exits 0" "rc=$rc $out"; fi

CASES=$((CASES + 1))
c1="$(jq -r '.chain_sha512' "$CHAIN/2027-01/chain-anchor.json" 2>/dev/null || echo "")"
p2="$(jq -r '.prev_chain_sha512' "$CHAIN/2027-02/chain-anchor.json" 2>/dev/null || echo "")"
ym2="$(jq -r '.prev_yyyy_mm' "$CHAIN/2027-02/chain-anchor.json" 2>/dev/null || echo "")"
if [[ -n "$c1" && "$c1" == "$p2" && "$ym2" == "2027-01" ]]; then
  pass "build: 2027-02 prev_chain_sha512 links to 2027-01 chain_sha512"
else
  fail "build: 2027-02 link mismatch" "c1=$c1 p2=$p2 ym2=$ym2"
fi

# Month 3 (2027-03): chained to 2027-02
make_manifest "2027-03" "$CHAIN/2027-03/manifest.jsonl" "m3"
mint_sha256_tsr "$CHAIN/2027-03/manifest.jsonl" "$CHAIN/2027-03/manifest.tsr"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" build --yyyy-mm 2027-03 \
  --manifest "$CHAIN/2027-03/manifest.jsonl" \
  --tsr "$CHAIN/2027-03/manifest.tsr" \
  --timestamps-dir "$CHAIN" \
  --out "$CHAIN/2027-03/chain-anchor.json" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then pass "build: 2027-03 chained exits 0"; else fail "build: 2027-03 chained exits 0" "rc=$rc $out"; fi

# Same-month re-run on latest month (2027-03) MUST succeed and still link to 2027-02
make_manifest "2027-03" "$CHAIN/2027-03/manifest.jsonl" "m3-retry"
mint_sha256_tsr "$CHAIN/2027-03/manifest.jsonl" "$CHAIN/2027-03/manifest.tsr"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" build --yyyy-mm 2027-03 \
  --manifest "$CHAIN/2027-03/manifest.jsonl" \
  --tsr "$CHAIN/2027-03/manifest.tsr" \
  --timestamps-dir "$CHAIN" \
  --out "$CHAIN/2027-03/chain-anchor.json" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then pass "build: same-month retry on latest month 2027-03 succeeds"; else fail "build: same-month retry failed" "rc=$rc $out"; fi

# Prior-month overwrite refusal: rebuilding 2027-01 when 2027-02/2027-03 are anchored MUST exit 1
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" build --yyyy-mm 2027-01 \
  --manifest "$CHAIN/2027-01/manifest.jsonl" \
  --tsr "$CHAIN/2027-01/manifest.tsr" \
  --timestamps-dir "$CHAIN" \
  --out "$WORK/refused-prior.json" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -e "$WORK/refused-prior.json" ]]; then
  pass "build: refuses prior-month overwrite when later anchored month exists"
else
  fail "build: must refuse prior-month overwrite" "rc=$rc $out"
fi

# Empty manifest refusal
: > "$WORK/empty.jsonl"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" build --yyyy-mm 2027-04 \
  --manifest "$WORK/empty.jsonl" \
  --tsr "$CHAIN/2027-03/manifest.tsr" \
  --timestamps-dir "$CHAIN" \
  --out "$WORK/refused-empty.json" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -e "$WORK/refused-empty.json" ]]; then
  pass "build: refuses empty manifest"
else
  fail "build: must refuse empty manifest" "rc=$rc $out"
fi

# Symlink refusal on build input
ln -s "$CHAIN/2027-03/manifest.jsonl" "$WORK/sym-manifest.jsonl"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" build --yyyy-mm 2027-04 \
  --manifest "$WORK/sym-manifest.jsonl" \
  --tsr "$CHAIN/2027-03/manifest.tsr" \
  --timestamps-dir "$CHAIN" \
  --out "$WORK/refused-sym.json" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -e "$WORK/refused-sym.json" ]]; then
  pass "build: refuses symlink manifest input"
else
  fail "build: must refuse symlink input" "rc=$rc $out"
fi

# Existing .pq.tsr retry refusal on latest month
mint_sha512_tsr "$CHAIN/2027-03/chain-anchor.json" "$CHAIN/2027-03/chain-anchor.pq.tsr"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" build --yyyy-mm 2027-03 \
  --manifest "$CHAIN/2027-03/manifest.jsonl" \
  --tsr "$CHAIN/2027-03/manifest.tsr" \
  --timestamps-dir "$CHAIN" \
  --out "$WORK/refused-pqtsr.json" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -e "$WORK/refused-pqtsr.json" ]]; then
  pass "build: refuses same-month retry when chain-anchor.pq.tsr already exists"
else
  fail "build: must refuse retry when .pq.tsr exists" "rc=$rc $out"
fi

# --------------------------------------------------------------------------------------------------
# 3. verify-chain: must-PASS live-shaped chain (with pre-genesis, non-YYYY-MM dir, and valid .pq.tsr)
# --------------------------------------------------------------------------------------------------
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain \
  --timestamps-dir "$CHAIN" \
  --freetsa-ca "$TSA_DIR/cacert.pem" \
  --freetsa-tsa "$TSA_DIR/tsa.crt" \
  --pq-ca "$TSA_DIR/cacert.pem" \
  --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then
  pass "verify-chain: live-shaped fixture (migration-13199-p6 + pre-genesis + 3 anchored + SHA-512 pq.tsr) exits 0"
else
  fail "verify-chain: valid fixture failed" "rc=$rc $out"
fi

# --------------------------------------------------------------------------------------------------
# 4. verify-chain mutations (each mutates a fresh copy and confirms cmp differs before verifying)
# --------------------------------------------------------------------------------------------------
clone_chain() {
  local dst="$1"
  assert_fixture_dir "$dst"
  rm -rf "$dst"
  cp -a "$CHAIN" "$dst"
}

# M1: 1-byte tamper in month 1 manifest.jsonl
M1="$WORK/m1"
clone_chain "$M1"
printf ' ' >> "$M1/2027-01/manifest.jsonl"
CASES=$((CASES + 1))
if cmp -s "$CHAIN/2027-01/manifest.jsonl" "$M1/2027-01/manifest.jsonl"; then
  fail "M1: mutant did not modify manifest.jsonl"
else
  rc=0
  out="$(bash "$SUT" verify-chain --timestamps-dir "$M1" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" --pq-ca "$TSA_DIR/cacert.pem" --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
  if [[ "$rc" -eq 1 ]]; then pass "M1: 1-byte manifest.jsonl tamper exits 1"; else fail "M1: tamper must exit 1" "rc=$rc $out"; fi
fi

# M2: 1-byte tamper in month 1 manifest.tsr
M2="$WORK/m2"
clone_chain "$M2"
python3 -c '
import pathlib, sys
p = pathlib.Path(sys.argv[1])
b = bytearray(p.read_bytes())
b[-10] ^= 0xFF
p.write_bytes(bytes(b))
' "$M2/2027-01/manifest.tsr"
CASES=$((CASES + 1))
if cmp -s "$CHAIN/2027-01/manifest.tsr" "$M2/2027-01/manifest.tsr"; then
  fail "M2: mutant did not modify manifest.tsr"
else
  rc=0
  out="$(bash "$SUT" verify-chain --timestamps-dir "$M2" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" --pq-ca "$TSA_DIR/cacert.pem" --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
  if [[ "$rc" -eq 1 ]]; then pass "M2: 1-byte manifest.tsr tamper exits 1"; else fail "M2: tsr tamper must exit 1" "rc=$rc $out"; fi
fi

# M3: altered chain_sha512 in month 2
M3="$WORK/m3"
clone_chain "$M3"
jq '.chain_sha512 = ("0" * 128)' "$M3/2027-02/chain-anchor.json" > "$M3/2027-02/chain-anchor.json.tmp"
mv "$M3/2027-02/chain-anchor.json.tmp" "$M3/2027-02/chain-anchor.json"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain --timestamps-dir "$M3" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" --pq-ca "$TSA_DIR/cacert.pem" --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]]; then pass "M3: altered chain_sha512 exits 1"; else fail "M3: altered chain_sha512 must exit 1" "rc=$rc $out"; fi

# M4: extra / PII key smuggled into chain-anchor.json
M4="$WORK/m4"
clone_chain "$M4"
jq '. + {contributor_email: "alice@example.com"}' "$M4/2027-01/chain-anchor.json" > "$M4/2027-01/chain-anchor.json.tmp"
mv "$M4/2027-01/chain-anchor.json.tmp" "$M4/2027-01/chain-anchor.json"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain --timestamps-dir "$M4" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" --pq-ca "$TSA_DIR/cacert.pem" --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]]; then pass "M4: extra/PII key in chain-anchor.json exits 1"; else fail "M4: extra key must exit 1" "rc=$rc $out"; fi

# M5: duplicate GENESIS at month 2
M5="$WORK/m5"
clone_chain "$M5"
jq '.prev_yyyy_mm = null | .prev_chain_sha512 = "GENESIS"' "$M5/2027-02/chain-anchor.json" > "$M5/2027-02/chain-anchor.json.tmp"
mv "$M5/2027-02/chain-anchor.json.tmp" "$M5/2027-02/chain-anchor.json"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain --timestamps-dir "$M5" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" --pq-ca "$TSA_DIR/cacert.pem" --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]]; then pass "M5: duplicate GENESIS exits 1"; else fail "M5: duplicate GENESIS must exit 1" "rc=$rc $out"; fi

# M6: post-genesis month missing chain-anchor.json
M6="$WORK/m6"
clone_chain "$M6"
rm -f "$M6/2027-02/chain-anchor.json"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain --timestamps-dir "$M6" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" --pq-ca "$TSA_DIR/cacert.pem" --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]]; then pass "M6: post-genesis missing chain-anchor.json exits 1"; else fail "M6: missing anchor must exit 1" "rc=$rc $out"; fi

# M7: empty timestamps-dir (0 anchored months) fails closed
M7="$WORK/m7"
assert_fixture_dir "$M7"
mkdir -p "$M7"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain --timestamps-dir "$M7" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]]; then pass "M7: empty timestamps-dir exits 1 (anti-vacuity)"; else fail "M7: empty dir must exit 1" "rc=$rc $out"; fi

# M8: schema_version != "1.0" exits 3
M8="$WORK/m8"
clone_chain "$M8"
jq '.schema_version = "2.0"' "$M8/2027-01/chain-anchor.json" > "$M8/2027-01/chain-anchor.json.tmp"
mv "$M8/2027-01/chain-anchor.json.tmp" "$M8/2027-01/chain-anchor.json"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain --timestamps-dir "$M8" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" --pq-ca "$TSA_DIR/cacert.pem" --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 3 ]]; then pass "M8: schema_version != 1.0 exits 3"; else fail "M8: schema mismatch must exit 3" "rc=$rc $out"; fi

# M9: symlink inside timestamps-dir refused
M9="$WORK/m9"
clone_chain "$M9"
ln -s "$TSA_DIR/cacert.pem" "$M9/2027-01/evil-link"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain --timestamps-dir "$M9" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" --pq-ca "$TSA_DIR/cacert.pem" --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]]; then pass "M9: symlink inside timestamps-dir exits 1"; else fail "M9: symlink must exit 1" "rc=$rc $out"; fi

# M10: SHA-256-downgraded chain-anchor.pq.tsr rejected by verify-chain
M10="$WORK/m10"
clone_chain "$M10"
mint_sha256_tsr "$M10/2027-03/chain-anchor.json" "$M10/2027-03/chain-anchor.pq.tsr"
CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain --timestamps-dir "$M10" --freetsa-ca "$TSA_DIR/cacert.pem" --freetsa-tsa "$TSA_DIR/tsa.crt" --pq-ca "$TSA_DIR/cacert.pem" --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]]; then pass "M10: SHA-256-downgraded chain-anchor.pq.tsr rejected"; else fail "M10: SHA-256 downgrade must exit 1" "rc=$rc $out"; fi

# --------------------------------------------------------------------------------------------------
# 5. re-timestamp-pq: closed-schema pre-validation, curl hardening flags, SHA-512 binding, atomic write
# --------------------------------------------------------------------------------------------------
FAKE_BIN="$WORK/fake-bin"
assert_fixture_dir "$FAKE_BIN"
mkdir -p "$FAKE_BIN"
CURL_LOG="$WORK/curl-calls.log"
: > "$CURL_LOG"

cat > "$FAKE_BIN/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'CALL %s\n' "$*" >> "$FAKE_CURL_LOG"
# Verify hardened curl flags (no -L, no -k, no --aws-sigv4, no -u/--user; must include --disable, --globoff, --proto =https, --tlsv1.2)
args=" $* "
for forbidden in " -L " " --location " " -k " " --insecure " " --aws-sigv4 " " -u " " --user "; do
  if [[ "$args" == *"$forbidden"* ]]; then
    echo "FORBIDDEN_FLAG:$forbidden" >&2
    exit 64
  fi
done
for req in " --disable " " --globoff " " --tlsv1.2 " " --proto =https " " --proto-redir =https "; do
  if [[ "$args" != *"$req"* ]]; then
    echo "MISSING_FLAG:$req" >&2
    exit 64
  fi
done
tsq=""
out_f=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --data-binary) tsq="${2#@}"; shift 2 ;;
    -o) out_f="$2"; shift 2 ;;
    *) shift ;;
  esac
done
case "${FAKE_TSA_MODE:-valid}" in
  valid)
    ( cd "$FAKE_TSA_DIR" && openssl ts -reply -config "$FAKE_TSA_DIR/openssl.cnf" -queryfile "$tsq" -out "$out_f" 2>/dev/null )
    ;;
  downgrade-sha256)
    openssl ts -query -data "$FAKE_ANCHOR_PATH" -sha256 -cert -no_nonce -out "$FAKE_TSA_DIR/down.tsq"
    ( cd "$FAKE_TSA_DIR" && openssl ts -reply -config "$FAKE_TSA_DIR/openssl.cnf" -queryfile "$FAKE_TSA_DIR/down.tsq" -out "$out_f" 2>/dev/null )
    ;;
  wrong-bytes)
    printf 'not-a-valid-tsr-payload' > "$out_f"
    ;;
esac
EOF
chmod 755 "$FAKE_BIN/curl"

# R1: non-anchor JSON rejected with 0 curl calls (DT-EU-CB)
printf '{"hello":"world"}\n' > "$WORK/non-anchor.json"
: > "$CURL_LOG"
CASES=$((CASES + 1))
rc=0
out="$(PATH="$FAKE_BIN:$PATH" FAKE_CURL_LOG="$CURL_LOG" FAKE_TSA_DIR="$TSA_DIR" FAKE_TSA_MODE=valid \
  bash "$SUT" re-timestamp-pq \
    --anchor "$WORK/non-anchor.json" \
    --tsa-url "https://pq-tsa.example/tsr" \
    --ca-file "$TSA_DIR/cacert.pem" \
    --tsa-cert "$TSA_DIR/tsa.crt" \
    --out-tsr "$WORK/r1.pq.tsr" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -s "$CURL_LOG" && ! -e "$WORK/r1.pq.tsr" ]]; then
  pass "re-timestamp-pq: non-anchor JSON rejected with 0 curl calls (DT-EU-CB)"
else
  fail "re-timestamp-pq: must reject non-anchor JSON before network" "rc=$rc log=$(cat "$CURL_LOG") out=$out"
fi

# R2: extra-key JSON rejected with 0 curl calls
jq '. + {pii: "leak"}' "$CHAIN/2027-03/chain-anchor.json" > "$WORK/extra-anchor.json"
: > "$CURL_LOG"
CASES=$((CASES + 1))
rc=0
out="$(PATH="$FAKE_BIN:$PATH" FAKE_CURL_LOG="$CURL_LOG" FAKE_TSA_DIR="$TSA_DIR" FAKE_TSA_MODE=valid \
  bash "$SUT" re-timestamp-pq \
    --anchor "$WORK/extra-anchor.json" \
    --tsa-url "https://pq-tsa.example/tsr" \
    --ca-file "$TSA_DIR/cacert.pem" \
    --tsa-cert "$TSA_DIR/tsa.crt" \
    --out-tsr "$WORK/r2.pq.tsr" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -s "$CURL_LOG" && ! -e "$WORK/r2.pq.tsr" ]]; then
  pass "re-timestamp-pq: extra-key JSON rejected with 0 curl calls"
else
  fail "re-timestamp-pq: must reject extra-key JSON before network" "rc=$rc log=$(cat "$CURL_LOG") out=$out"
fi

# R3: http:// URL rejected with 0 curl calls
: > "$CURL_LOG"
CASES=$((CASES + 1))
rc=0
out="$(PATH="$FAKE_BIN:$PATH" FAKE_CURL_LOG="$CURL_LOG" FAKE_TSA_DIR="$TSA_DIR" FAKE_TSA_MODE=valid \
  bash "$SUT" re-timestamp-pq \
    --anchor "$CHAIN/2027-03/chain-anchor.json" \
    --tsa-url "http://pq-tsa.example/tsr" \
    --ca-file "$TSA_DIR/cacert.pem" \
    --tsa-cert "$TSA_DIR/tsa.crt" \
    --out-tsr "$WORK/r3.pq.tsr" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -s "$CURL_LOG" && ! -e "$WORK/r3.pq.tsr" ]]; then
  pass "re-timestamp-pq: http:// URL rejected with 0 curl calls"
else
  fail "re-timestamp-pq: must reject http:// URL" "rc=$rc $out"
fi

# R4: SHA-256 downgrade rejected by -queryfile verification; out-tsr not written
: > "$CURL_LOG"
CASES=$((CASES + 1))
rc=0
out="$(PATH="$FAKE_BIN:$PATH" FAKE_CURL_LOG="$CURL_LOG" FAKE_TSA_DIR="$TSA_DIR" FAKE_TSA_MODE=downgrade-sha256 FAKE_ANCHOR_PATH="$CHAIN/2027-03/chain-anchor.json" \
  bash "$SUT" re-timestamp-pq \
    --anchor "$CHAIN/2027-03/chain-anchor.json" \
    --tsa-url "https://pq-tsa.example/tsr" \
    --ca-file "$TSA_DIR/cacert.pem" \
    --tsa-cert "$TSA_DIR/tsa.crt" \
    --out-tsr "$WORK/r4.pq.tsr" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -e "$WORK/r4.pq.tsr" ]]; then
  pass "re-timestamp-pq: SHA-256-downgraded .tsr rejected and no output written"
else
  fail "re-timestamp-pq: must reject SHA-256 downgrade" "rc=$rc $out"
fi

# R5: wrong-bytes .tsr rejected; out-tsr not written
: > "$CURL_LOG"
CASES=$((CASES + 1))
rc=0
out="$(PATH="$FAKE_BIN:$PATH" FAKE_CURL_LOG="$CURL_LOG" FAKE_TSA_DIR="$TSA_DIR" FAKE_TSA_MODE=wrong-bytes \
  bash "$SUT" re-timestamp-pq \
    --anchor "$CHAIN/2027-03/chain-anchor.json" \
    --tsa-url "https://pq-tsa.example/tsr" \
    --ca-file "$TSA_DIR/cacert.pem" \
    --tsa-cert "$TSA_DIR/tsa.crt" \
    --out-tsr "$WORK/r5.pq.tsr" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -e "$WORK/r5.pq.tsr" ]]; then
  pass "re-timestamp-pq: wrong-bytes .tsr rejected and no output written"
else
  fail "re-timestamp-pq: must reject wrong-bytes .tsr" "rc=$rc $out"
fi

# R6: symlink anchor rejected
ln -s "$CHAIN/2027-03/chain-anchor.json" "$WORK/sym-anchor.json"
: > "$CURL_LOG"
CASES=$((CASES + 1))
rc=0
out="$(PATH="$FAKE_BIN:$PATH" FAKE_CURL_LOG="$CURL_LOG" FAKE_TSA_DIR="$TSA_DIR" FAKE_TSA_MODE=valid \
  bash "$SUT" re-timestamp-pq \
    --anchor "$WORK/sym-anchor.json" \
    --tsa-url "https://pq-tsa.example/tsr" \
    --ca-file "$TSA_DIR/cacert.pem" \
    --tsa-cert "$TSA_DIR/tsa.crt" \
    --out-tsr "$WORK/r6.pq.tsr" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && ! -s "$CURL_LOG" && ! -e "$WORK/r6.pq.tsr" ]]; then
  pass "re-timestamp-pq: symlink anchor rejected with 0 curl calls"
else
  fail "re-timestamp-pq: must reject symlink anchor" "rc=$rc $out"
fi

# R7: valid synthetic SHA-512 TSA writes output atomically and passes verify-chain
: > "$CURL_LOG"
R7_DIR="$WORK/r7"
clone_chain "$R7_DIR"
rm -f "$R7_DIR/2027-03/chain-anchor.pq.tsr"
CASES=$((CASES + 1))
rc=0
out="$(PATH="$FAKE_BIN:$PATH" FAKE_CURL_LOG="$CURL_LOG" FAKE_TSA_DIR="$TSA_DIR" FAKE_TSA_MODE=valid \
  bash "$SUT" re-timestamp-pq \
    --anchor "$R7_DIR/2027-03/chain-anchor.json" \
    --tsa-url "https://pq-tsa.example/tsr" \
    --ca-file "$TSA_DIR/cacert.pem" \
    --tsa-cert "$TSA_DIR/tsa.crt" \
    --out-tsr "$R7_DIR/2027-03/chain-anchor.pq.tsr" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 && -s "$R7_DIR/2027-03/chain-anchor.pq.tsr" ]]; then
  pass "re-timestamp-pq: valid synthetic SHA-512 TSA writes .pq.tsr atomically"
else
  fail "re-timestamp-pq: valid TSA failed" "rc=$rc $out"
fi

CASES=$((CASES + 1))
rc=0
out="$(bash "$SUT" verify-chain \
  --timestamps-dir "$R7_DIR" \
  --freetsa-ca "$TSA_DIR/cacert.pem" \
  --freetsa-tsa "$TSA_DIR/tsa.crt" \
  --pq-ca "$TSA_DIR/cacert.pem" \
  --pq-tsa "$TSA_DIR/tsa.crt" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then
  pass "re-timestamp-pq: produced .pq.tsr passes verify-chain"
else
  fail "re-timestamp-pq: verify-chain failed on produced .pq.tsr" "rc=$rc $out"
fi

# --------------------------------------------------------------------------------------------------
# 6. Guard-4-style workflow step ordering & least-privilege check (+ mutation proving it catches drift)
# --------------------------------------------------------------------------------------------------
check_workflow_wiring() {
  python3 - "$1" <<'PY'
import sys, re, yaml
with open(sys.argv[1], encoding="utf-8") as fh:
    doc = yaml.safe_load(fh)
steps = doc["jobs"]["timestamp"]["steps"]
names = [s.get("name", "") for s in steps]
try:
    idx_verify = names.index("Verify .tsr against bundled FreeTSA certs")
    idx_anchor = names.index("Build and verify SHA-512 archival chain anchor")
    idx_upload = names.index("Upload manifest + .tsr to R2")
except ValueError as e:
    print(f"MISSING_STEP: {e}", file=sys.stderr)
    sys.exit(1)
if not (idx_verify < idx_anchor < idx_upload):
    print(f"BAD_ORDER: verify={idx_verify} anchor={idx_anchor} upload={idx_upload}", file=sys.stderr)
    sys.exit(1)
step = steps[idx_anchor]
env = step.get("env") or {}
for k in env:
    if any(tok in k.upper() for tok in ("AWS_", "R2_", "SECRET", "ACCESS_KEY", "DOPPLER")):
        print(f"CREDENTIAL_IN_ENV: {k}", file=sys.stderr)
        sys.exit(1)
run_body = step.get("run", "")
non_comment = "\n".join(re.sub(r"#.*$", "", ln) for ln in run_body.splitlines())
if re.search(r"\|\|\s*true\b", non_comment):
    print("FORBIDDEN_OR_TRUE", file=sys.stderr)
    sys.exit(1)
if "cla-archival-anchor.sh" not in non_comment or "verify-chain" not in non_comment or "build" not in non_comment:
    print("MISSING_CLI_CALLS", file=sys.stderr)
    sys.exit(1)
if "git ls-tree" not in non_comment or "120000" not in non_comment:
    print("MISSING_SYMLINK_CHECK", file=sys.stderr)
    sys.exit(1)
upload_run = steps[idx_upload].get("run", "")
if "chain-anchor-" not in upload_run:
    print("MISSING_R2_ANCHOR_UPLOAD", file=sys.stderr)
    sys.exit(1)
PY
}

CASES=$((CASES + 1))
rc=0
out="$(check_workflow_wiring "$WORKFLOW" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then
  pass "workflow: cla-evidence-timestamp.yml orders anchor build+verify before R2 upload with zero R2 creds"
else
  fail "workflow: cla-evidence-timestamp.yml wiring check failed" "rc=$rc $out"
fi

# Mutation on workflow copy: removing the anchor step must turn check_workflow_wiring RED
MUT_WF="$WORK/mut-wf.yml"
python3 - "$WORKFLOW" "$MUT_WF" <<'PY'
import sys, yaml
with open(sys.argv[1], encoding="utf-8") as fh:
    doc = yaml.safe_load(fh)
doc["jobs"]["timestamp"]["steps"] = [
    s for s in doc["jobs"]["timestamp"]["steps"]
    if s.get("name") != "Build and verify SHA-512 archival chain anchor"
]
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    yaml.safe_dump(doc, fh)
PY
CASES=$((CASES + 1))
rc=0
out="$(check_workflow_wiring "$MUT_WF" 2>&1)" || rc=$?
if [[ "$rc" -ne 0 ]]; then
  pass "workflow mutation: deleting anchor step turns wiring guard RED"
else
  fail "workflow mutation: deleting anchor step stayed green"
fi

# --- Summary & anti-vacuity floor -----------------------------------------------------------------
printf '\ncla-archival-anchor.test.sh: pass=%d fail=%d cases=%d\n' "$PASS" "$FAIL" "$CASES"
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf 'CONSERVATION MISMATCH: pass(%d) + fail(%d) != cases(%d)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
MIN_CASES=34
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf 'FLOOR TRIPPED: only %d cases ran, expected at least %d\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
exit 0
