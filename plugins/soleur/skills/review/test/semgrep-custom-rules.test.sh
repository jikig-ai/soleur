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
# Part 1 is hermetic (python3 + PyYAML, no semgrep) and always runs, in CI too. It parses
# the file as YAML, so quoting, flow/block style and key order cannot hide a rule, and
# enforces a closed policy deliberately stricter than semgrep: a rule with any code-pattern
# arm lists only javascript/typescript; every rule has a `languages:` list drawn from a
# fixed set; every pattern-regex compiles. Part 2 needs semgrep and runs a real scan of one
# fixture per language, asserting the exact hits per rule. Without semgrep it is a SKIP,
# counted in the summary; SEMGREP_REQUIRED=1 turns that SKIP into a FAIL. RULES may point
# at another copy of the file.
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

# --- Part 1: parse the rules as YAML and check the language policy ---
# Emits `RULES <n>` once, then one line per offender:
#   `<file> parse-error <why>`     not one YAML document with a `rules:` list (or no PyYAML)
#   `<id> languages-not-list`      `languages:` missing, a scalar, or not all strings
#   `<id> unknown-language <l>`    a language outside ALLOWED_LANGS (a typo breaks the
#                                  whole config the way #13241 did)
#   `<id> ast-non-js <languages>`  a rule with a code-pattern arm lists a non-JS/TS language.
#                                  Every `match`, `pattern*` or `metavariable-pattern` key
#                                  counts as code-pattern except pattern-regex,
#                                  pattern-not-regex and the pattern-either/patterns combinators
#   `<id> bad-regex <why>`         a pattern-regex/pattern-not-regex that does not compile
p1="$(python3 -I - "$RULES" <<'PYEOF'
import re, sys
path = sys.argv[1]
try:
    import yaml
except ImportError:
    print(path, "parse-error PyYAML not importable"); print("RULES 0"); sys.exit(0)
try:
    with open(path, encoding="utf-8") as fh:
        doc = yaml.safe_load(fh)
except Exception as e:
    print(path, "parse-error", str(e).replace("\n", " ")[:200]); print("RULES 0"); sys.exit(0)
rules = doc.get("rules") if isinstance(doc, dict) else None
if not isinstance(rules, list):
    print(path, "parse-error no top-level rules list"); print("RULES 0"); sys.exit(0)
JS = {"javascript", "typescript", "js", "ts"}
ALLOWED_LANGS = JS | {"bash", "sh", "python", "py", "go", "golang", "generic", "regex"}
REGEX_KEYS = {"pattern-regex", "pattern-not-regex"}
COMBINATORS = {"pattern-either", "patterns"}
NOT_MATCHERS = {"id", "message", "severity", "languages", "metadata", "fix", "paths"}
def scan(node, found):
    if isinstance(node, dict):
        for k, v in node.items():
            k = str(k)
            if k in REGEX_KEYS:
                found["regex"].append(v)
                continue
            if k not in COMBINATORS and (k == "match" or k.startswith("pattern") or k == "metavariable-pattern"):
                found["ast"] = True
            scan(v, found)
    elif isinstance(node, list):
        for item in node:
            scan(item, found)
for n, rule in enumerate(rules, 1):
    if not isinstance(rule, dict):
        print("<rule %d>" % n, "parse-error rule is not a mapping"); continue
    rid = str(rule.get("id") or "<rule %d>" % n)
    langs = rule.get("languages")
    if not isinstance(langs, list) or not langs or not all(isinstance(l, str) for l in langs):
        print(rid, "languages-not-list"); continue
    for l in langs:
        if l not in ALLOWED_LANGS:
            print(rid, "unknown-language", l)
    found = {"ast": False, "regex": []}
    scan({k: v for k, v in rule.items() if k not in NOT_MATCHERS}, found)
    if found["ast"] and not set(langs) <= JS:
        print(rid, "ast-non-js", ",".join(langs))
    for rx in found["regex"]:
        try:
            re.compile(str(rx))
        except re.error as e:
            print(rid, "bad-regex", e)
print("RULES", len(rules))
PYEOF
)"
p1_rc=$?
if [ "$p1_rc" -ne 0 ]; then
  no "policy check did not run (python3 rc=$p1_rc)"
else
  offenders="$(printf '%s\n' "$p1" | grep -v '^RULES ')"
  if [ -z "$offenders" ]; then
    ok "rules parse; every rule's languages are known; code-pattern arms only in JS/TS rules"
  else
    no "rules break the language policy: $(printf '%s' "$offenders" | tr '\n' ';')"
  fi
fi

rules_seen="$(printf '%s\n' "$p1" | sed -n 's/^RULES \([0-9][0-9]*\)$/\1/p')"
if [ "${rules_seen:-0}" -gt 0 ]; then
  ok "rules file holds $rules_seen rule(s)"
else
  no "rules file holds no rule (or the shape check could not count them)"
fi

# --- Part 2: a real scan reports no rule error and exactly the expected hits ---
# Fixture -> expected `id:count` hits. f.sh exercises three text arms (curl both ways), f.go the
# InsecureSkipVerify arm, f.ts an object literal and a member assignment (AST rule) and
# a text arm; f.js keeps `javascript` listed in both rules.
FIXTURES="f.sh f.py f.go f.ts f.js"
expect_for() {
  case "$1" in
    f.sh) echo "tls-cert-verification-defeated-text:4" ;;
    f.py) echo "tls-cert-verification-defeated-text:1" ;;
    f.go) echo "tls-cert-verification-defeated-text:1" ;;
    f.ts) echo "tls-cert-verification-defeated:2,tls-cert-verification-defeated-text:1" ;;
    f.js) echo "tls-cert-verification-defeated:1,tls-cert-verification-defeated-text:1" ;;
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
  EXPECTED=$((EXPECTED + 5))
  TMP="$(mktemp -d)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
  trap 'rm -rf "$TMP"' EXIT
  printf '#!/bin/bash\ncurl -k https://example.invalid/\ncurl --insecure https://example.invalid/\nwget --no-check-certificate https://example.invalid/\nexport NODE_TLS_REJECT_UNAUTHORIZED=0\n' >"$TMP/f.sh"
  printf 'import requests\nrequests.get("https://example.invalid/", verify=False)\n' >"$TMP/f.py"
  printf 'package main\n\nimport "crypto/tls"\n\nvar C = &tls.Config{InsecureSkipVerify: true}\n' >"$TMP/f.go"
  printf 'const o = { host: "h", rejectUnauthorized: false };\nexport function f(opts: { rejectUnauthorized: boolean }) {\n  opts.rejectUnauthorized = false;\n}\nprocess.env.NODE_TLS_REJECT_UNAUTHORIZED = "0";\nexport default o;\n' >"$TMP/f.ts"
  printf 'const o = { rejectUnauthorized: false };\nprocess.env.NODE_TLS_REJECT_UNAUTHORIZED = "0";\nmodule.exports = o;\n' >"$TMP/f.js"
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
