#!/usr/bin/env bash
# Every rule in semgrep-custom-rules.yaml must parse for every language it lists (#13241).
#
# semgrep parses each `pattern:` (AST) arm once per listed language. A TS object-literal
# pattern in a rule that also lists bash raised `Rule parse error ... Invalid pattern for
# Bash`; that single error made semgrep exit 2 with zero results for the WHOLE custom
# config, so review-scan-gate.sh refused on every PR and no custom rule ran.
# `semgrep --validate` did not catch it (it reported the file valid), so this suite checks
# the shape statically and, where semgrep is installed, by a real scan of one fixture per
# language.
#
# Part 1 is hermetic (awk only) and always runs. Part 2 needs semgrep and is reported as one
# SKIP line without it. RULES may point at another copy of the rules file.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
RULES="${RULES:-$REPO_ROOT/plugins/soleur/skills/review/references/semgrep-custom-rules.yaml}"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1"; }

[ -f "$RULES" ] || { printf '[FATAL] rules file not found: %s\n' "$RULES" >&2; exit 1; }

# --- Part 1: an AST-pattern rule lists one parse family only ---
# Prints `<id> <languages>` for every rule that has a `pattern:`/`pattern-inside:`/
# `pattern-not:`/`pattern-not-inside:` arm (an AST arm) and lists a language outside the
# JS/TS family together with any other language. pattern-regex arms parse for any language.
mixed="$(awk '
  function flush() {
    if (id != "" && ast && langs != "") {
      n = split(langs, L, /[ ,]+/); other = 0; cnt = 0
      for (i = 1; i <= n; i++) {
        if (L[i] == "") continue
        cnt++
        if (L[i] !~ /^(javascript|typescript|js|ts)$/) other = 1
      }
      if (other && cnt > 1) print id, langs
    }
    id = ""; ast = 0; langs = ""
  }
  /^  - id:[ ]/ { flush(); id = $3; next }
  /^[ ]+(- )?(pattern|pattern-inside|pattern-not|pattern-not-inside):([ ]|$)/ { ast = 1 }
  /^    languages:[ ]*\[/ {
    s = $0; sub(/.*\[/, "", s); sub(/\].*/, "", s); langs = s
  }
  END { flush() }
' "$RULES")"
if [ -z "$mixed" ]; then
  ok "no rule mixes AST patterns with a non-JS/TS language"
else
  no "AST patterns must not be parsed for another language family: $mixed"
fi

rules_seen="$(grep -c '^  - id: ' "$RULES")"
if [ "$rules_seen" -gt 0 ]; then
  ok "rules file holds $rules_seen rule(s)"
else
  no "rules file holds no rule"
fi

# --- Part 2: a real scan reports no rule error and the TLS defeat in each language ---
if ! command -v semgrep >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
  printf '  SKIP: real-semgrep arms (semgrep or python3 not installed)\n'
else
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  printf '#!/bin/bash\ncurl -k https://example.invalid/\n' >"$TMP/f.sh"
  printf 'import requests\nrequests.get("https://example.invalid/", verify=False)\n' >"$TMP/f.py"
  printf 'const o = { rejectUnauthorized: false };\nexport default o;\n' >"$TMP/f.ts"
  for f in f.sh f.py f.ts; do
    # semgrep-core crashes under a finite soft stack limit (#10082); the gate raises it the same way.
    out="$( (ulimit -S -s unlimited 2>/dev/null || true
      cd "$TMP" && semgrep --config "$RULES" --metrics=off --json --disable-version-check "$f" 2>/dev/null) )"
    verdict="$(printf '%s' "$out" | python3 -I -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    print("unreadable"); sys.exit(0)
errs = [e.get("type") for e in d.get("errors") or []]
ids = sorted({r.get("check_id", "").rsplit(".", 1)[-1] for r in d.get("results") or []})
print("errors=%d hits=%s" % (len(errs), ",".join(ids) or "-"))
')"
    case "$f" in
      f.ts) want="tls-cert-verification-defeated" ;;
      *) want="tls-cert-verification-defeated-script" ;;
    esac
    case "$verdict" in
      "errors=0 hits="*"$want"*) ok "$f: no rule error, flagged by $want" ;;
      *) no "$f: want errors=0 and a $want hit, got: $verdict" ;;
    esac
  done
fi

printf '\n=== semgrep-custom-rules.test.sh: %s passed, %s failed ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
