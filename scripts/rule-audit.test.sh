#!/usr/bin/env bash
# Write gate for rule-audit.sh (#13331).
#
# rule-audit.sh files or comments on a GitHub issue whenever GH_TOKEN is set. Before #13331 a bare
# invocation did that, so a report-only review seat that executed every path listed in a baseline
# file could write to the issue tracker with the operator's token. The property under test: the
# script writes ONLY under `--apply`; `--dry-run` prints the same report and never calls gh even
# with GH_TOKEN set; every other argv exits 64 (or 0 for --help) having called nothing.
#
# rc alone is never the verdict for a refusal: the gh stub appends its argv to a calls file, and a
# refusal row requires that file to be empty.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/rule-audit.sh"
[[ -r "$SUT" ]] || { echo "FATAL: SUT not found at $SUT" >&2; exit 2; }

export TMPDIR="${TMPDIR:-/var/tmp}"
ROOT="$(mktemp -d)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$ROOT"' EXIT INT TERM

PASS=0; FAIL=0; CASES=0
ok()  { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1"; }

# Canonical fixture-dir guard (byte-identical to plugins/soleur/test/test-helpers.sh); the relative-path
# ratchet recognises only this executed statement before a write into a fixture root.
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

# run_case <label> <want-rc> <gh: none|writes> <token: set|unset> [args...]
run_case() {
  local label="$1" want="$2" gh="$3" token="$4" d rc=0; shift 4
  CASES=$((CASES + 1))
  d="$(mktemp -d "$ROOT/case.XXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
  assert_fixture_dir "$d"
  mkdir -p "$d/bin" "$d/repo/knowledge-base/project" "$d/repo/.claude/hooks"
  printf '# Agents\n\n- Always read a file before editing it\n' > "$d/repo/AGENTS.md"
  printf '# Constitution\n\n- Prefer small focused changes\n' > "$d/repo/knowledge-base/project/constitution.md"
  cat > "$d/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$STUB_CALLS"
exit 0
EOF
  chmod +x "$d/bin/gh"
  local tok=()
  [[ "$token" == set ]] && tok=(GH_TOKEN=fixture-not-a-token GH_REPO=fixture/repo)
  env -u GH_TOKEN -u GH_REPO STUB_CALLS="$d/calls" PATH="$d/bin:$PATH" REPO_ROOT="$d/repo" \
    ${tok[@]+"${tok[@]}"} bash ${XFLAG:-} "$SUT" "$@" >"$d/out" 2>"$d/err" || rc=$?
  if [[ "$rc" -ne "$want" ]]; then bad "$label: rc=$rc, want $want"; return; fi
  case "$gh" in
    none)   if [[ -s "$d/calls" ]]; then bad "$label: called $(head -1 "$d/calls")"; return; fi ;;
    writes) if ! grep -qE '^gh issue (create|comment)' "$d/calls" 2>/dev/null; then bad "$label: no gh issue write"; return; fi ;;
  esac
  case "$want:$*" in
    64:*)       grep -qi usage "$d/err" || { bad "$label: no usage on stderr"; return; } ;;
    0:--help|0:-h) grep -qi usage "$d/out" || { bad "$label: no usage on stdout"; return; } ;;
    0:--dry-run)
      # A positive report check on the preview itself: `Issue body written to …` prints before
      # the preview, so it cannot stand in for it.
      grep -qF -- '--- Issue body preview ---' "$d/out" \
        || { bad "$label: printed no issue-body preview"; return; } ;;
    0:--apply)
      grep -qF 'Rule Audit' "$d/out" || grep -qF 'Issue body' "$d/out" \
        || { bad "$label: printed no audit report"; return; } ;;
  esac
  ok "$label"
}

echo "rule-audit.test.sh"

( _p="$PASS"; _f="$FAIL"; ok x >/dev/null; bad x >/dev/null; [[ "$PASS" -eq $((_p + 1)) && "$FAIL" -eq $((_f + 1)) ]] ) \
  || { printf 'FATAL: harness self-test: ok()/bad() do not record verdicts\n' >&2; exit 1; }

run_case "no args refuses with 64 and calls no gh (token set)" 64 none set
run_case "unknown arg refuses with 64 and calls no gh" 64 none set --bogus
run_case "--apply plus --dry-run refuses with 64" 64 none set --apply --dry-run
run_case "--help prints usage and calls no gh" 0 none set --help
run_case "--dry-run with GH_TOKEN set prints the report and calls no gh" 0 none set --dry-run
run_case "--apply with GH_TOKEN set files or comments on the issue" 0 writes set --apply
run_case "--apply without GH_TOKEN prints the report and calls no gh" 0 none unset --apply
XFLAG=-x run_case "--apply under xtrace refuses with 78 and calls no gh" 78 none set --apply

RULE_AUDIT_GATE_MIN_CASES=8
if [[ "$CASES" -lt "$RULE_AUDIT_GATE_MIN_CASES" ]]; then
  printf '[FATAL] anti-vacuity floor: only %d case(s) ran, expected >= %d.\n' "$CASES" "$RULE_AUDIT_GATE_MIN_CASES" >&2
  exit 1
fi

echo "=== rule-audit-test: $PASS passed, $FAIL failed ($CASES cases) ==="
[[ "$FAIL" -eq 0 ]]
