#!/usr/bin/env bash
# Every rule in semgrep-custom-rules.yaml must load for every language it lists (#13241).
#
# soleur.tls-cert-verification-defeated once listed [typescript, javascript, bash, python]
# while carrying TS object-literal `pattern:` arms. semgrep 1.188.0 rejected those arms for
# Bash (`Rule parse error ... Invalid pattern for Bash`), and that one error made it exit 2
# with zero results for the WHOLE custom config, so review-scan-gate.sh refused. Whether a
# given language list triggers the error depends on the semgrep version and on list order,
# and `semgrep --validate` reported the broken file valid, so neither is the check.
#
# Part 1 is hermetic (python3 + PyYAML, no semgrep) and always runs, in CI too; no CI job
# installs semgrep, so it is the only CI gate for this failure. It parses the file as YAML
# (duplicate and merge keys refused, as semgrep refuses them) and enforces a closed policy
# deliberately stricter than semgrep. Any value in a matcher position counts as a code
# pattern unless its key is a regex key or a known non-code key, so a rule that holds one
# may name only javascript/typescript, in `languages:` or in any nested `language:`. Every
# language comes from a fixed set, `mode` is search or taint, and every regex compiles under
# Python `re` without inline flags or `\N{`; that approximates semgrep's PCRE2, it does not
# prove it. Part 1 first runs the checker on built-in bad files, each of which must produce
# its exact offender token, so a checker edit that goes blind fails here too. Part 2 needs
# semgrep and runs a real scan of one fixture per language, asserting the exact hits per
# rule. Without semgrep it is a SKIP, counted in the summary; SEMGREP_REQUIRED=1 turns that
# SKIP into a FAIL. RULES may point at another copy of the file.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
RULES="${RULES:-$REPO_ROOT/plugins/soleur/skills/review/references/semgrep-custom-rules.yaml}"

PASS=0
FAIL=0
SKIP=0
EXPECTED=2
ok() { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1"; }

[ -f "$RULES" ] || { printf '[FATAL] rules file not found: %s\n' "$RULES" >&2; exit 1; }
# Part 2 scans from a temp dir, so a relative override must be made absolute first.
RULES="$(cd "$(dirname "$RULES")" && pwd)/$(basename "$RULES")"
TMP="$(mktemp -d)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

# --- Part 1: parse the rules as YAML and check the language policy ---
# Prints `RULES <n>` once, then one line per offender:
#   `<file> parse-error <why>`     not one YAML document holding a `rules:` list, a duplicate
#                                  or merge key, or no PyYAML
#   `<id> languages-not-list`      `languages:` missing, a scalar, or not all strings
#   `<id> unknown-language <l>`    a language (top-level or nested) outside ALLOWED_LANGS;
#                                  a typo breaks the whole config the way #13241 did
#   `<id> unknown-mode <m>`        a `mode:` other than search or taint
#   `<id> ast-non-js <languages>`  the rule holds a code pattern and names a non-JS/TS language
#   `<id> bad-regex <why>`         a regex that Python `re` rejects, or that uses inline flags
#                                  other than i/m/s/x or `\N{`, which PCRE2 rejects
PY_CHECK="$(cat <<'PYEOF'
import re, sys
path = sys.argv[1]
def done(*offence):
    if offence:
        print(*offence)
    print("RULES 0"); sys.exit(0)
try:
    import yaml
except ImportError:
    done(path, "parse-error PyYAML not importable")
class Loader(yaml.SafeLoader):
    pass
def mapping(loader, node, deep=False):
    seen = set()
    for knode, _ in node.value:
        key = loader.construct_object(knode, deep=deep)
        if key == "<<" or knode.tag == "tag:yaml.org,2002:merge":
            raise yaml.constructor.ConstructorError(None, None, "merge key", knode.start_mark)
        if key in seen:
            raise yaml.constructor.ConstructorError(None, None, "duplicate key %r" % (key,), knode.start_mark)
        seen.add(key)
    return yaml.SafeLoader.construct_mapping(loader, node, deep=deep)
Loader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, mapping)
try:
    with open(path, encoding="utf-8") as fh:
        doc = yaml.load(fh, Loader=Loader)
except Exception as e:
    done(path, "parse-error", str(e).replace("\n", " ")[:200])
rules = doc.get("rules") if isinstance(doc, dict) else None
if not isinstance(rules, list):
    done(path, "parse-error no top-level rules list")
JS = {"javascript", "typescript", "js", "ts"}
ALLOWED_LANGS = JS | {"bash", "sh", "python", "py", "go", "golang", "ruby", "rb", "generic", "regex"}
# Rule-level keys that hold no matcher. Everything else is walked.
NOT_MATCHERS = {"id", "message", "severity", "languages", "metadata", "fix", "fix-regex",
                "paths", "options", "min-version", "max-version", "mode"}
REGEX_KEYS = {"pattern-regex", "pattern-not-regex", "regex"}
LANG_KEYS = {"language", "dest-language"}
# String values under these keys are names, labels or expressions, not code patterns.
INERT_KEYS = {"metavariable", "focus-metavariable", "comparison", "label", "requires",
              "by-side-effect", "strip", "base", "transform", "reduce", "json"}
def walk(node, key, found):
    if isinstance(node, dict):
        for k, v in node.items():
            walk(v, str(k), found)
    elif isinstance(node, list):
        for item in node:
            walk(item, key, found)
    else:  # any scalar; an unquoted `{k: v, ...}` pattern parses as a mapping of them
        if key in REGEX_KEYS:
            found["regex"].append(str(node))
        elif key in LANG_KEYS:
            found["langs"].append(str(node))
        elif key not in INERT_KEYS:
            found["code"] = True
for n, rule in enumerate(rules, 1):
    if not isinstance(rule, dict):
        print("<rule %d>" % n, "parse-error rule is not a mapping"); continue
    rid = str(rule.get("id") or "<rule %d>" % n)
    langs = rule.get("languages")
    if not isinstance(langs, list) or not langs or not all(isinstance(l, str) for l in langs):
        print(rid, "languages-not-list"); continue
    mode = rule.get("mode", "search")
    if mode not in ("search", "taint"):
        print(rid, "unknown-mode", mode)
    found = {"code": False, "regex": [], "langs": []}
    walk({k: v for k, v in rule.items() if k not in NOT_MATCHERS}, None, found)
    named = list(langs) + found["langs"]
    for l in named:
        if l not in ALLOWED_LANGS:
            print(rid, "unknown-language", l)
    if found["code"] and not set(named) <= JS:
        print(rid, "ast-non-js", ",".join(named))
    for rx in found["regex"]:
        flags = [f for f in re.findall(r"\(\?([a-zA-Z-]+)[:)]", rx) if set(f) - set("imsx-")]
        if flags or "\\N{" in rx:
            print(rid, "bad-regex", "PCRE2-incompatible", flags or "\\N{"); continue
        try:
            re.compile(rx)
        except re.error as e:
            print(rid, "bad-regex", e)
print("RULES", len(rules))
PYEOF
)"
policy() { python3 -I -c "$PY_CHECK" "$1"; }

# The checker is itself under test: each built-in bad file must produce exactly its token.
selftest() {  # <name> <expected offender token, or "none"> <yaml body>
  printf '%s\n' "$3" >"$TMP/self-$1.yaml"
  local got
  got="$(policy "$TMP/self-$1.yaml" | grep -v '^RULES ' | awk '{print $2}' | sort -u | tr '\n' ' ')"
  got="${got% }"
  if [ "${got:-none}" = "$2" ]; then
    ok "checker self-test $1: ${2}"
  else
    no "checker self-test $1: want '$2', got '${got:-none}'"
  fi
}
R='rules:
  - id: t
    message: m
    severity: ERROR'
EXPECTED=$((EXPECTED + 13))
selftest control none "$R
    languages: [typescript, javascript]
    pattern: |
      {rejectUnauthorized: false, ...}
  - id: t2
    message: m
    severity: ERROR
    languages: [typescript, bash, python, go, ruby]
    pattern-regex: 'curl\s[^\n]*-k\b'"
selftest issue-13241 ast-non-js "$R
    languages: [typescript, javascript, bash, python]
    pattern-either:
      - pattern: '{rejectUnauthorized: false, ...}'
      - pattern-regex: 'verify=False'"
selftest quoted-message ast-non-js "$R
    pattern: '{a: 1, ...}'
    languages: [typescript, bash]
  - id: t2
    message: \"x
    languages: [javascript]\"
    severity: ERROR
    languages: [typescript]
    pattern-regex: x"
selftest unquoted-mapping ast-non-js "$R
    languages: [typescript, bash]
    pattern: {rejectUnauthorized: false, ...}"
selftest taint-bare-strings ast-non-js "$R
    languages: [bash, typescript]
    mode: taint
    pattern-sources: ['{a: 1, ...}']
    pattern-sinks: ['sink(...)']"
selftest match-syntax ast-non-js "$R
    languages: [typescript, bash]
    match:
      any:
        - '{a: 1, ...}'"
selftest nested-language ast-non-js "$R
    languages: [typescript]
    patterns:
      - pattern: f(\$X)
      - metavariable-pattern:
          metavariable: \$X
          language: bash
          pattern: echo"
selftest language-typo unknown-language "$R
    languages: [typescript]
    patterns:
      - pattern-regex: x
      - metavariable-pattern:
          metavariable: \$X
          language: bassh
          pattern-regex: echo"
selftest scalar-languages languages-not-list "$R
    languages: typescript
    pattern-regex: x"
selftest duplicate-key parse-error "$R
    languages: [typescript, bash]
    pattern: '{a: 1, ...}'
    languages: [typescript]"
selftest unknown-mode unknown-mode "$R
    languages: [typescript]
    mode: joinn
    pattern-regex: x"
selftest unbalanced-regex bad-regex "$R
    languages: [bash]
    pattern-regex: 'verify\s*=\s*(False'"
selftest pcre-flag bad-regex "$R
    languages: [bash]
    pattern-regex: '(?a)\w+'"

p1="$(policy "$RULES")"
p1_rc=$?
if [ "$p1_rc" -ne 0 ]; then
  no "policy check did not run (python3 rc=$p1_rc)"
else
  offenders="$(printf '%s\n' "$p1" | grep -v '^RULES ')"
  if [ -z "$offenders" ]; then
    ok "rules parse; every language is known; code patterns appear only in JS/TS-only rules"
  else
    no "rules break the language policy: $(printf '%s' "$offenders" | tr '\n' ';')"
  fi
fi

rules_seen="$(printf '%s\n' "$p1" | sed -n 's/^RULES \([0-9][0-9]*\)$/\1/p')"
if [ "${rules_seen:-0}" -gt 0 ]; then
  ok "rules file holds $rules_seen rule(s)"
else
  no "rules file holds no rule (or the policy check could not count them)"
fi

# Guard 2 CI floor (runs even when semgrep binary is absent in CI): all 5 PQC rule IDs must exist.
EXPECTED=$((EXPECTED + 1))
missing_pqc="$(python3 -I - "$RULES" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8")) or {}
ids = {r.get("id") for r in (doc.get("rules") or []) if isinstance(r, dict)}
req = [
    "soleur.pqc-legacy-tls-or-tls13-cap",
    "soleur.pqc-weak-symmetric-cipher",
    "soleur.pqc-weak-crypto-hash",
    "soleur.pqc-classical-only-kex",
    "soleur.pqc-unversioned-key-wrapping",
]
missing = [r for r in req if r not in ids]
print("OK" if not missing else ",".join(missing))
PY
)"
pqc_rc=$?
if [ "$pqc_rc" -eq 0 ] && [ "$missing_pqc" = "OK" ]; then
  ok "all 5 PQC custom rule IDs are present in semgrep-custom-rules.yaml"
else
  no "PQC rule ID check failed (rc=$pqc_rc missing=${missing_pqc:-unreadable})"
fi

# --- Part 2: a real scan reports no rule error and exactly the expected hits ---
# Fixture -> expected `id:count` hits. f.sh exercises three text arms (curl both ways), f.go the
# InsecureSkipVerify arm, f.ts an object literal and a member assignment (AST rule) and
# a text arm; f.js keeps `javascript` listed in both rules.
FIXTURES="f.sh f.py f.go f.ts f.js pqc-pos.ts pqc-pos.py pqc-pos.go pqc-pos.sh pqc-pos.rb pqc-neg.ts pqc-neg.py pqc-neg.go pqc-neg.sh pqc-neg.rb"
expect_for() {
  case "$1" in
    f.sh) echo "tls-cert-verification-defeated-text:4" ;;
    f.py) echo "tls-cert-verification-defeated-text:1" ;;
    f.go) echo "tls-cert-verification-defeated-text:1" ;;
    f.ts) echo "tls-cert-verification-defeated:2,tls-cert-verification-defeated-text:1" ;;
    f.js) echo "tls-cert-verification-defeated:1,tls-cert-verification-defeated-text:1" ;;
    pqc-pos.ts) echo "pqc-classical-only-kex:1,pqc-legacy-tls-or-tls13-cap:2,pqc-unversioned-key-wrapping:5,pqc-weak-crypto-hash:5,pqc-weak-symmetric-cipher:2" ;;
    pqc-pos.py) echo "pqc-legacy-tls-or-tls13-cap:3,pqc-weak-crypto-hash:4,pqc-weak-symmetric-cipher:1" ;;
    pqc-pos.go) echo "pqc-legacy-tls-or-tls13-cap:3,pqc-weak-crypto-hash:1,pqc-weak-symmetric-cipher:1" ;;
    pqc-pos.sh) echo "pqc-classical-only-kex:3,pqc-weak-symmetric-cipher:1" ;;
    pqc-pos.rb) echo "pqc-weak-crypto-hash:1" ;;
    pqc-neg.ts) echo "-" ;;
    pqc-neg.py) echo "-" ;;
    pqc-neg.go) echo "-" ;;
    pqc-neg.sh) echo "-" ;;
    pqc-neg.rb) echo "-" ;;
  esac
}

if ! command -v semgrep >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
  if [ "${SEMGREP_REQUIRED:-0}" = 1 ]; then
    EXPECTED=$((EXPECTED + 1))
    no "real-semgrep arms: SEMGREP_REQUIRED=1 but semgrep is not installed"
  else
    SKIP=$((SKIP + 1))
    printf '  SKIP: real-semgrep arms (semgrep not installed; SEMGREP_REQUIRED=1 makes this a FAIL)\n'
  fi
else
  EXPECTED=$((EXPECTED + 15))
  printf '#!/bin/bash\ncurl -k https://example.invalid/\ncurl --insecure https://example.invalid/\nwget --no-check-certificate https://example.invalid/\nexport NODE_TLS_REJECT_UNAUTHORIZED=0\n' >"$TMP/f.sh"
  printf 'import requests\nrequests.get("https://example.invalid/", verify=False)\n' >"$TMP/f.py"
  printf 'package main\n\nimport "crypto/tls"\n\nvar C = &tls.Config{InsecureSkipVerify: true}\n' >"$TMP/f.go"
  printf 'const o = { host: "h", rejectUnauthorized: false };\nexport function f(opts: { rejectUnauthorized: boolean }) {\n  opts.rejectUnauthorized = false;\n}\nprocess.env.NODE_TLS_REJECT_UNAUTHORIZED = "0";\nexport default o;\n' >"$TMP/f.ts"
  printf 'const o = { rejectUnauthorized: false };\nprocess.env.NODE_TLS_REJECT_UNAUTHORIZED = "0";\nmodule.exports = o;\n' >"$TMP/f.js"
  cat >"$TMP/pqc-pos.ts" <<'EOF'
import crypto from "node:crypto";
export const compliantFirst = { minVersion: "TLSv1.2", maxVersion: "TLSv1.3", ecdhCurve: "X25519MLKEM768:X25519" };
export const legacyTls = { minVersion: "TLSv1.1" };
export const cappedTls = { maxVersion: "TLSv1.2" };
export const badCurve = { ecdhCurve: "prime256v1:secp384r1" };
export const c1 = crypto.createCipheriv("AES-128-GCM", k, iv);
export const c2 = crypto.createCipheriv("des-ede3", k, iv);
export const h1 = crypto.createHash("MD5").update("x").digest("hex");
export const h2 = crypto.createHmac("sha1", "k").update("x").digest("hex");
export const h3 = crypto.pbkdf2Sync("pw", "salt", 100000, 32, "sha1");
export const h3b = crypto.pbkdf2Sync(Buffer.from("pw"), "salt", 100000, 32, "sha1");
export const h4 = crypto.createSign("RSA-SHA1");
export const w1 = crypto.publicEncrypt(pub, raw);
export const w2 = crypto.diffieHellman({ privateKey: priv, publicKey: pub });
export async function w3(sub: SubtleCrypto, key: CryptoKey, data: ArrayBuffer, pubKey: CryptoKey) {
  await sub.wrapKey("raw", key, pubKey, { name: "RSA-OAEP" });
  await sub.deriveBits({ name: "X25519", public: pubKey }, key, 256);
  return sub.encrypt({ name: "RSA-OAEP" }, key, data);
}
EOF
  cat >"$TMP/pqc-pos.py" <<'EOF'
import hashlib, hmac, ssl
from ssl import TLSVersion
from Crypto.Cipher import DES3
ctx = ssl.create_default_context()
ctx.minimum_version = ssl.TLSVersion.TLSv1_1
ctx.maximum_version = TLSVersion.TLSv1_2
ctx2 = ssl.SSLContext(ssl.PROTOCOL_TLSv1)
d = hashlib.md5(b"x").hexdigest()
m = hmac.new(b"k", b"v", hashlib.sha1).hexdigest()
m2 = hmac.new(key.encode(), val.encode(), hashlib.sha1).hexdigest()
p = hashlib.pbkdf2_hmac("sha1", b"pw", b"salt", 100000)
c = DES3.new(b"0" * 24, 1)
EOF
  cat >"$TMP/pqc-pos.go" <<'EOF'
package main

import (
	"crypto/des"
	"crypto/md5"
	"crypto/tls"
)

var (
	_ = md5.New
	_, _ = des.NewCipher(make([]byte, 8))
	a = &tls.Config{MinVersion: tls.VersionTLS10}
	b = &tls.Config{MaxVersion: tls.VersionTLS12}
)

func capTls(c *tls.Config) {
	c.MaxVersion = tls.VersionTLS12
}
EOF
  cat >"$TMP/pqc-pos.sh" <<'EOF'
#!/usr/bin/env bash
ssh -o KexAlgorithms=curve25519-sha256 user@example.invalid
ssh -o KexAlgorithms=-mlkem768x25519-sha256 user@example.invalid
ssh -o KexAlgorithms=-mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com user@example.invalid
openssl enc -aes-128-cbc -in in.bin -out out.bin
EOF
  cat >"$TMP/pqc-pos.rb" <<'EOF'
require "digest"
sig = Digest::MD5.hexdigest("hello")
EOF
  cat >"$TMP/pqc-neg.ts" <<'EOF'
import crypto from "node:crypto";
export const autoTls = { minVersion: "TLSv1.2", maxVersion: "TLSv1.3", ecdhCurve: "auto" };
export const hybridTls = { minVersion: "TLSv1.2", maxVersion: "TLSv1.3", ecdhCurve: "X25519MLKEM768:X25519" };
export const aes256 = crypto.createCipheriv("aes-256-gcm", k, iv);
export const sha256 = crypto.createHash("sha256").update("x").digest("hex");
export const gitBlobSha1 = crypto.createHash("sha1").update("blob 0\0").digest("hex");
const resolveSshKexAlgorithms = () => "mlkem768x25519-sha256,curve25519-sha256";
export const dynamicSsh = `-o KexAlgorithms=${resolveSshKexAlgorithms()}`;
export function wrapVersioned(pub: string, dek: Buffer) {
  return { envelopeVersion: "v1", ct: crypto.publicEncrypt(pub, dek) };
}
export async function encryptAesGcm(sub: SubtleCrypto, key: CryptoKey, iv: Uint8Array, data: ArrayBuffer) {
  return sub.encrypt({ name: "AES-GCM", iv }, key, data);
}
export async function wrapSymmetricAndKms(sub: SubtleCrypto, key: CryptoKey, kek: CryptoKey, kmsClient: { wrapKey: (d: Buffer) => Promise<Buffer> }, dek: Buffer) {
  await kmsClient.wrapKey(dek);
  return sub.wrapKey("raw", key, kek, "AES-KW");
}
EOF
  cat >"$TMP/pqc-neg.py" <<'EOF'
import hashlib, hmac, ssl
ctx = ssl.create_default_context()
ctx.minimum_version = ssl.TLSVersion.TLSv1_2
d = hashlib.md5(b"x", usedforsecurity=False).hexdigest()
d2 = hashlib.md5(val.encode("utf-8"), usedforsecurity=False).hexdigest()
h = hashlib.sha256(b"x").hexdigest()
m = hmac.new(b"k", b"v", hashlib.sha256).hexdigest()
EOF
  cat >"$TMP/pqc-neg.go" <<'EOF'
package main

import (
	"crypto/sha256"
	"crypto/tls"
)

var (
	_ = sha256.New
	c = &tls.Config{MinVersion: tls.VersionTLS12}
)
EOF
  cat >"$TMP/pqc-neg.sh" <<'EOF'
#!/usr/bin/env bash
ssh -o KexAlgorithms=mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256 user@example.invalid
ssh -o KexAlgorithms=curve25519-sha256,mlkem768x25519-sha256 user@example.invalid
ssh -o KexAlgorithms=curve25519-sha256,${EXTRA_KEX} user@example.invalid
openssl enc -aes-256-cbc -in my-des-file.bin -out out.bin
EOF
  cat >"$TMP/pqc-neg.rb" <<'EOF'
require "digest"
sig = Digest::SHA256.hexdigest("hello")
EOF
  for f in $FIXTURES; do
    # semgrep-core crashes under a finite soft stack limit (#10082). Raise it the way
    # review-scan-gate.sh does: unlimited, else up to the hard limit.
    out="$( (ulimit -S -s unlimited 2>/dev/null || ulimit -S -s "$(ulimit -H -s)" 2>/dev/null || true
      cd "$TMP" && semgrep --config "$RULES" --metrics=off --json --disable-version-check "$f" 2>"$TMP/$f.err") )"
    # Line 1 is the verdict compared below; line 2 names semgrep's first error, if any.
    report="$(printf '%s' "$out" | python3 -I -c '
import collections, json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    print("unreadable"); print("semgrep printed no JSON"); sys.exit(0)
errs = d.get("errors") or []
c = collections.Counter(r.get("check_id", "").rsplit(".", 1)[-1] for r in d.get("results") or [])
print("errors=%d hits=%s" % (len(errs), ",".join("%s:%d" % kv for kv in sorted(c.items())) or "-"))
e = errs[0] if errs else {}
print(" ".join(str(e.get(k, "")) for k in ("level", "type", "rule_id", "message")).replace("\n", " ")[:300] or "no error")
')"
    verdict="$(printf '%s\n' "$report" | sed -n 1p)"
    want="errors=0 hits=$(expect_for "$f")"
    if [ "$verdict" = "$want" ]; then
      ok "$f: $want"
    else
      no "$f: want '$want', got '$verdict' (first semgrep error: $(printf '%s\n' "$report" | sed -n 2p); stderr tail: $(tail -n 1 "$TMP/$f.err" 2>/dev/null))"
    fi
  done
fi

printf '\n=== semgrep-custom-rules.test.sh: %s passed, %s failed, %s skipped ===\n' "$PASS" "$FAIL" "$SKIP"
# Both guards below report directly, not through ok/no, so a helper that stops counting
# trips the first. They do not catch a no() rewritten to count as a pass.
if [ "$SKIP" -gt 0 ] && command -v semgrep >/dev/null 2>&1; then
  printf '[FATAL] Part 2 was skipped although semgrep is installed\n'
  exit 1
fi
if [ $((PASS + FAIL)) -ne "$EXPECTED" ]; then
  printf '[FATAL] ran %s assertions, expected %s\n' "$((PASS + FAIL))" "$EXPECTED"
  exit 1
fi
[ "$FAIL" -eq 0 ]
