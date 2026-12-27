#!/usr/bin/env bash
# The web-platform root runs no code at plan time (CTO ruling R1, PR #13300 review; moved out of the deleted
# cf-account-migration scope suite's A9-plan-time-data check). A `data "http"` or `data "external"` block in
# apps/web-platform/infra/*.tf or modules/**/*.tf runs during `terraform plan`, before any destroy-guard HALT reads
# the plan, with the plan job's credentials in its environment. A `*.tf.json` file is RED because this line scan
# does not read JSON. Zero .tf files scanned is RED (a moved root must not pass vacuously).
# Comment lines pass by construction: DATA_RE is anchored at line start (only whitespace may precede `data`), so a
# `#` or `//` line cannot match; that anchor IS the comment strip, and row M4 reds if it is dropped. A heredoc or
# `/* */` line that starts with `data "http"` is a false positive and fails closed (accepted by the ruling).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INFRA="$REPO_ROOT/apps/web-platform/infra"
DATA_RE='^[[:space:]]*data[[:space:]]*"?(http|external)"?([[:space:]]|"|\{)'
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "[ok] $1"; }
bad() { fail=$((fail + 1)); echo "[FAIL] $1 ${2:-}" >&2; }

scan() { # <root>: prints "RED <why>" lines, then "FILES <n>"; one RED per hit
  local root="$1" f n=0
  local -a tfs=()
  while IFS= read -r -d '' f; do tfs+=("$f"); done < <(
    { find "$root" -maxdepth 1 -type f -name '*.tf' -print0
      [[ -d "$root/modules" ]] && find "$root/modules" -type f -name '*.tf' -print0; } | sort -z)
  while IFS= read -r -d '' f; do echo "RED ${f#"$root"/} is a .tf.json file (not scanned)"; done < <(
    { find "$root" -maxdepth 1 -type f -name '*.tf.json' -print0
      [[ -d "$root/modules" ]] && find "$root/modules" -type f -name '*.tf.json' -print0; } | sort -z)
  for f in "${tfs[@]}"; do
    n=$((n + 1))
    { grep -nE "$DATA_RE" "$f" || true; } \
      | sed "s|^|RED ${f#"$root"/}:|; s|\$| (runs during terraform plan)|"
  done
  [[ "$n" -gt 0 ]] || echo "RED zero .tf files scanned under $root"
  echo "FILES $n"
}

verdict() { # <root> -> RED|OK
  local out; out="$(scan "$1")"
  if grep -q '^RED ' <<<"$out"; then echo RED; else echo OK; fi
}

# T1: the real tree is clean and non-empty.
out="$(scan "$INFRA")"
nfiles="$(sed -n 's/^FILES //p' <<<"$out")"
if ! grep -q '^RED ' <<<"$out" && [[ "$nfiles" -gt 0 ]]; then
  ok "T1 apps/web-platform/infra: ${nfiles} .tf files, no data \"http\"/\"external\", no .tf.json"
else
  bad "T1 apps/web-platform/infra declares plan-time code or scanned nothing" "$(grep '^RED ' <<<"$out" | head -5)"
fi

# Mutation rows: each edits a scratch copy, asserts the edit landed (diff against a pristine copy), then grades it.
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/pristine"
cp "$INFRA"/*.tf "$TMP/pristine/"
cp -R "$INFRA/modules" "$TMP/pristine/modules"
modfile="$(find "$TMP/pristine/modules" -type f -name '*.tf' | sort | head -1)"
modrel="${modfile#"$TMP/pristine/"}"
if [[ -z "$modrel" ]]; then printf '[FATAL] no modules/**/*.tf file to mutate\n' >&2; exit 2; fi

mutant() { # <name> <want RED|OK> <edit command run inside the copy>
  local name="$1" want="$2" edit="$3" d got
  d="$(mktemp -d "$TMP/m.XXXXXX")"; rmdir "$d"; cp -R "$TMP/pristine" "$d"
  (cd "$d" && eval "$edit")
  if diff -rq "$TMP/pristine" "$d" >/dev/null; then bad "$name" "the mutation did not land"; return; fi
  got="$(verdict "$d")"
  if [[ "$got" == "$want" ]]; then ok "$name -> $want"; else bad "$name" "got $got want $want"; fi
}

[[ "$(verdict "$TMP/pristine")" == OK ]] && ok "T2 control: the pristine copy grades OK" || bad "T2 control: the pristine copy grades OK"
mutant "M1 data \"http\" in a root .tf" RED 'printf "\ndata \"http\" \"probe\" {\n  url = \"https://example.invalid\"\n}\n" >> dns.tf'
mutant "M2 data \"external\" in ${modrel}" RED "printf '\ndata \"external\" \"probe\" {\n  program = [\"true\"]\n}\n' >> '$modrel'"
mutant "M3 an x.tf.json beside the root" RED 'printf "{}\n" > x.tf.json'
mutant "M4 a # data \"http\" comment line" OK 'printf "\n# data \"http\" \"probe\" {}\n" >> dns.tf'
mutant "M5 unquoted data http{ (no space before the brace)" RED 'printf "\ndata http{\n}\n" >> dns.tf'
mkdir -p "$TMP/empty"
[[ "$(verdict "$TMP/empty")" == RED ]] && ok "M6 zero .tf files scanned -> RED" || bad "M6 zero .tf files scanned -> RED"

ran=$((pass + fail))
if [[ "$ran" -ne 8 ]]; then
  printf '  FAIL ANTI-VACUITY: %s assertions ran, want exactly 8\n' "$ran"; exit 1
fi
echo "=== $pass passed, $fail failed ==="
[[ "$fail" -eq 0 ]]
