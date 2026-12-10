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
# Part 1 is hermetic (awk only) and always runs: it enforces a closed policy that is
# deliberately stricter than semgrep. Any rule with an AST arm lists only javascript/
# typescript, and every rule's `languages:` must be read (flow or block style), so a
# spelling the check cannot read fails instead of passing. Part 2 needs semgrep and runs a
# real scan of one fixture per language, asserting the exact hits; without semgrep it is
# reported as SKIP and counted in the summary. RULES may point at another copy of the file.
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

# --- Part 1: AST arms are JS/TS-only, and every rule's languages are readable ---
# Emits `RULES <n>` once, then one line per offender:
#   `<id> languages-unread`        no `languages:` list could be read for the rule
#   `<id> ast-non-js <languages>`  a rule with a code-pattern arm lists a non-JS/TS language.
#                                  Every `match:`/`pattern*:`/`metavariable-pattern:` key
#                                  counts as code-pattern except pattern-regex,
#                                  pattern-not-regex and the pattern-either/patterns combinators.
# A rule starts at any `  - <key>:` item under `rules:`, so key order inside it does not matter.
p1="$(awk '
  function add(tok) {
    gsub(/["\047 ]/, "", tok)
    if (tok != "") { langs = langs (langs == "" ? "" : ",") tok; got = 1 }
  }
  function addlist(s,   n, i, L) {
    n = split(s, L, ",")
    for (i = 1; i <= n; i++) add(L[i])
  }
  function flush(   n, i, L, bad) {
    if (!inrule) return
    total++
    if (id == "") id = "<rule " total ">"
    if (!got) print id, "languages-unread"
    else if (ast) {
      n = split(langs, L, ","); bad = 0
      for (i = 1; i <= n; i++) if (L[i] !~ /^(javascript|typescript|js|ts)$/) bad = 1
      if (bad) print id, "ast-non-js", langs
    }
    inrule = 0; id = ""; ast = 0; langs = ""; got = 0; inflow = 0; inblock = 0
  }
  /^rules:/ { inrules = 1; next }
  !inrules { next }
  /^[ ]*(#.*)?$/ { next }
  inflow {
    s = $0; sub(/#.*/, "", s)
    if (s ~ /\]/) { sub(/\].*/, "", s); inflow = 0 }
    addlist(s); next
  }
  inblock {
    if ($0 ~ /^      - /) { s = $0; sub(/^      - /, "", s); sub(/#.*/, "", s); add(s); next }
    inblock = 0
  }
  /^  - / { flush(); inrule = 1 }
  /^(  - |    )id:[ ]/ { s = $0; sub(/^[ -]*id:[ ]*/, "", s); sub(/[ ]*(#.*)?$/, "", s); id = s }
  /^[ ]+(- )?(match|pattern[a-z-]*|metavariable-pattern):([ ]|$)/ {
    k = $0; sub(/^[ ]+(- )?/, "", k); sub(/:.*/, "", k)
    if (k !~ /^(pattern-regex|pattern-not-regex|pattern-either|patterns)$/) ast = 1
  }
  /^(  - |    )languages:/ {
    s = $0; sub(/^[ -]*languages:[ ]*/, "", s); sub(/#.*/, "", s)
    if (s ~ /^\[/) {
      sub(/^\[/, "", s)
      if (s ~ /\]/) sub(/\].*/, "", s); else inflow = 1
      addlist(s)
    } else if (s ~ /^[ ]*$/) inblock = 1
    else add(s)
  }
  END { flush(); print "RULES", total + 0 }
' "$RULES")"
p1_rc=$?
if [ "$p1_rc" -ne 0 ]; then
  no "shape check did not run (awk rc=$p1_rc)"
else
  offenders="$(printf '%s\n' "$p1" | grep -v '^RULES ')"
  if [ -z "$offenders" ]; then
    ok "every rule's languages read; AST arms appear only in JS/TS rules"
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
# Fixture -> expected `id:count` hits. f.sh exercises three text arms, f.go the
# InsecureSkipVerify arm, f.ts an object literal and a member assignment (AST rule) and
# a text arm.
FIXTURES="f.sh f.py f.go f.ts"
expect_for() {
  case "$1" in
    f.sh) echo "tls-cert-verification-defeated-text:3" ;;
    f.py) echo "tls-cert-verification-defeated-text:1" ;;
    f.go) echo "tls-cert-verification-defeated-text:1" ;;
    f.ts) echo "tls-cert-verification-defeated:2,tls-cert-verification-defeated-text:1" ;;
  esac
}

if ! command -v semgrep >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
  SKIP=$((SKIP + 1))
  printf '  SKIP: real-semgrep arms (semgrep or python3 not installed)\n'
else
  EXPECTED=$((EXPECTED + 4))
  TMP="$(mktemp -d)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
  trap 'rm -rf "$TMP"' EXIT
  printf '#!/bin/bash\ncurl -k https://example.invalid/\nwget --no-check-certificate https://example.invalid/\nexport NODE_TLS_REJECT_UNAUTHORIZED=0\n' >"$TMP/f.sh"
  printf 'import requests\nrequests.get("https://example.invalid/", verify=False)\n' >"$TMP/f.py"
  printf 'package main\n\nimport "crypto/tls"\n\nvar C = &tls.Config{InsecureSkipVerify: true}\n' >"$TMP/f.go"
  printf 'const o = { host: "h", rejectUnauthorized: false };\nexport function f(opts: { rejectUnauthorized: boolean }) {\n  opts.rejectUnauthorized = false;\n}\nprocess.env.NODE_TLS_REJECT_UNAUTHORIZED = "0";\nexport default o;\n' >"$TMP/f.ts"
  for f in $FIXTURES; do
    # semgrep-core crashes under a finite soft stack limit (#10082). Raise it the way
    # review-scan-gate.sh does: unlimited, else up to the hard limit.
    out="$( (ulimit -S -s unlimited 2>/dev/null || ulimit -S -s "$(ulimit -H -s)" 2>/dev/null || true
      cd "$TMP" && semgrep --config "$RULES" --metrics=off --json --disable-version-check "$f" 2>"$TMP/$f.err") )"
    verdict="$(printf '%s' "$out" | python3 -I -c '
import collections, json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    print("unreadable"); sys.exit(0)
c = collections.Counter(r.get("check_id", "").rsplit(".", 1)[-1] for r in d.get("results") or [])
print("errors=%d hits=%s" % (len(d.get("errors") or []), ",".join("%s:%d" % kv for kv in sorted(c.items())) or "-"))
')"
    want="errors=0 hits=$(expect_for "$f")"
    if [ "$verdict" = "$want" ]; then
      ok "$f: $want"
    else
      no "$f: want '$want', got '$verdict' (semgrep stderr: $(tail -n 1 "$TMP/$f.err" 2>/dev/null))"
    fi
  done
fi

printf '\n=== semgrep-custom-rules.test.sh: %s passed, %s failed, %s skipped ===\n' "$PASS" "$FAIL" "$SKIP"
# Assertion-count floor, reported directly (not through ok/no) so neutering those helpers
# cannot hide it.
if [ $((PASS + FAIL)) -ne "$EXPECTED" ]; then
  printf '[FATAL] ran %s assertions, expected %s\n' "$((PASS + FAIL))" "$EXPECTED"
  exit 1
fi
[ "$FAIL" -eq 0 ]
