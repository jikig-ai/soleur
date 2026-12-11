#!/usr/bin/env bash
set -euo pipefail

# Lint: bot workflows that create PRs via GITHUB_TOKEN must post synthetic
# check-runs for ALL required checks.
#
# Bot PRs created via GITHUB_TOKEN do not trigger CI (GitHub prevents
# infinite loops). Without synthetic check-runs for every required check,
# auto-merge is permanently blocked.
#
# Scope is content-based (since #3548): the lint walks every workflow in
# .github/workflows/, exempts pr-quality-guards.yml (real CI,
# not a bot workflow), and applies a two-part predicate:
#
#   (1) `gh pr create` appears inside a shell `run:` block (not a prompt:
#       block, not a YAML-level comment). The YAML-aware scan_workflow_yaml
#       classifier handles this.
#   (2) `gh api .../check-runs` appears inside a shell `run:` block — i.e.,
#       the workflow posts synthetic check-runs inline rather than via the
#       shared bot-pr-with-synthetic-checks composite action. Composite-
#       action consumers are covered by the action's CHECK_NAMES list and
#       are intentionally exempt from this lint.
#
# Workflows where `gh pr create` only appears inside claude-code-action
# prompt blocks are exempt -- the App token (app/claude) triggers real CI.
# These print a `skip:` line for operator visibility.
#
# Refs: #826, #1468, #3543, #3548

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKFLOW_DIR="${WORKFLOW_DIR:-.github/workflows}"
CONFIG_FILE="${CONFIG_FILE:-${SCRIPT_DIR}/required-checks.txt}"

# --- Load required checks from config ---

if ! command -v python3 >/dev/null 2>&1; then
  echo "FAIL: python3 is required to validate and safely report required-check names" >&2
  exit 1
fi

# CI-log output must not re-emit workflow-command introducers or terminal/
# line-control bytes carried by committer-controlled file or check names.
sanitize_log() {
  printf '%s' "$1" | python3 -c 'import re, sys, unicodedata; raw = sys.stdin.buffer.read(); text = raw.decode("utf-8", "replace"); visible = "".join(" " if unicodedata.category(ch) in {"Cc", "Cf", "Zl", "Zp"} else ch for ch in text); visible = re.sub(r":(?=:)", ": ", visible); visible = re.sub(r"#(?=#\[)", "# ", visible); sys.stdout.buffer.write(visible.encode("utf-8"))'
}

if [[ ! -f "$CONFIG_FILE" ]]; then
  printf 'FAIL: Config file not found: %s\n' "$(sanitize_log "$CONFIG_FILE")" >&2
  exit 1
fi

input_rc=0
python3 - "$CONFIG_FILE" 2>/dev/null <<'PYEOF' || input_rc=$?
import sys
try:
    data = open(sys.argv[1], "rb").read()
except OSError:
    sys.exit(5)
if b"\0" in data:
    sys.exit(1)
if data and not data.endswith(b"\n"):
    sys.exit(2)
try:
    data.decode("utf-8")
except UnicodeDecodeError:
    sys.exit(4)
PYEOF
if [[ "$input_rc" -eq 1 ]]; then
  echo "FAIL: required-checks config contains a NUL byte" >&2
  exit 1
fi
if [[ "$input_rc" -eq 2 ]]; then
  echo "FAIL: required-checks config has an unterminated final line" >&2
  exit 1
fi
if [[ "$input_rc" -eq 4 ]]; then
  echo "FAIL: required-checks config is not valid UTF-8" >&2
  exit 1
fi
if [[ "$input_rc" -ne 0 ]]; then
  echo "FAIL: could not validate the required-checks config byte input" >&2
  exit 1
fi

# Check names are byte-oriented measurement keys. Pin the parser to the C
# locale so Unicode whitespace stays exact data here just as it does in the
# wallclock watch/parity comparator; otherwise C.UTF-8 trims it away.
export LC_ALL=C
required_checks=()
while IFS= read -r line; do
  # Full-line comments only: a line is a comment iff it starts with optional
  # whitespace then '#'. Do NOT strip inline '#'-suffixes — a check name may
  # legitimately contain '#' (e.g. "waiver discipline (issue:#NNN trailer)").
  # The old inline `${line%%#*}` strip truncated such names, breaking the bot's
  # synthetic post AND the required-checks↔canonical parity test. (#6049)
  [[ "$line" =~ ^[[:space:]]*# ]] && continue
  # Trim surrounding whitespace, but PRESERVE internal whitespace -- check names
  # may contain spaces (e.g. "skill-security-scan PR gate" is one check, not
  # three).
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  # Strip a single matching pair of surrounding double quotes — operators
  # may write `"foo bar"` to make the spaces explicit; the grep patterns
  # below match the workflow's `-f name="foo bar"` form independently.
  if [[ "$line" == \"*\" ]]; then
    line="${line#\"}"
    line="${line%\"}"
  fi
  [[ -z "$line" ]] && continue
  required_checks+=("$line")
done < "$CONFIG_FILE"

if [[ ${#required_checks[@]} -eq 0 ]]; then
  printf 'FAIL: No required checks found in %s\n' "$(sanitize_log "$CONFIG_FILE")" >&2
  exit 1
fi

duplicate_checks=()
while IFS= read -r duplicate_name; do
  [[ -n "$duplicate_name" ]] && duplicate_checks+=("$duplicate_name")
done < <(printf '%s\n' "${required_checks[@]}" | sort | uniq -d)
if [[ ${#duplicate_checks[@]} -gt 0 ]]; then
  echo "FAIL: duplicate required check name(s):" >&2
  for duplicate_name in "${duplicate_checks[@]}"; do
    printf '  %s\n' "$(sanitize_log "$duplicate_name")" >&2
  done
  exit 1
fi

printf 'Required synthetic checks:'
for check_name in "${required_checks[@]}"; do
  printf ' %s' "$(sanitize_log "$check_name")"
done
printf '\n'
echo "---"

# scan_workflow_yaml extracts every step-level `run` scalar with a real YAML
# parser and scans the shell text the runner actually receives. This replaced
# the line-oriented scanner: a regex over physical lines cannot reconstruct
# YAML's scalar layer (folded/plain/quoted multiline forms, chomping and
# indentation indicators, anchors/aliases, CRLF/NEL normalization — the
# round-2 review demonstrated false-skips through every one of them, plus
# valid non-adversarial spellings like `run: >2` or `run :`) and its string
# accumulator was quadratic on long inputs. Shell-layer token reconstruction
# uses a single-pass linear tokenizer (shlex posix was measured quadratic on
# long inputs — 59s for a 1MB line, a CI denial-of-service surface — and
# mishandles continuation deletion), so line continuations and quote
# concatenation (`gh pr cr'rea'te`) reconstruct to the tokens the shell really
# executes. Expansion-based indirection (hiding tokens inside
# variables or command substitution) remains a documented residual — the lint
# is a guardrail layer, not a proof, and such a workflow is bizarre-shaped in
# review.
#
# Output contract: prints exactly `prcreate=<0|1> checkruns=<0|1>` on stdout.
# Exit 2 means PyYAML is missing; exit 3 means the workflow could not be
# parsed/classified — both must fail loud rather than silently skip a file.
scan_workflow_yaml() {
  python3 - "$1" "$2" <<'PYSCAN'
import shlex
import sys

try:
    import yaml
except ImportError:
    sys.exit(2)

path, text_out = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding="utf-8") as fh:
        doc = yaml.safe_load(fh)
except (yaml.YAMLError, UnicodeDecodeError, OSError):
    sys.exit(3)

runs = []
if isinstance(doc, dict):
    jobs = doc.get("jobs")
    if isinstance(jobs, dict):
        for job in jobs.values():
            if not isinstance(job, dict):
                continue
            steps = job.get("steps")
            if isinstance(steps, list):
                for step in steps:
                    if isinstance(step, dict) and isinstance(step.get("run"), str):
                        runs.append(step["run"])

PUNCT = set(";&|<>()")


def shell_words(text):
    """Linear shell word tokenizer for detection scanning. shlex posix is
    quadratic on long inputs (measured: 10KB in 15ms, 1MB in 59s) and a
    hostile workflow is exactly where long inputs come from, so the scan uses
    this single-pass state machine instead. It implements the subset of POSIX
    tokenization that detection depends on: whitespace and operator word
    breaks, single/double quote removal with concatenation, backslash escapes,
    and `#` comments only at word start. Word content fidelity does not matter
    beyond token identity — an approximation error here moves in the
    over-detection (scrutiny) direction, never the silent-skip direction,
    because reconstructed-extra tokens can only add matches."""
    words = []
    cur = []
    state = 0  # 0 = normal, 1 = single-quote, 2 = double-quote
    at_start = True
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if state == 1:
            if ch == "'":
                state = 0
            else:
                cur.append(ch)
            i += 1
            continue
        if state == 2:
            if ch == '"':
                state = 0
                i += 1
            elif ch == "\\" and i + 1 < n and text[i + 1] in '$`"\\':
                cur.append(text[i + 1])
                i += 2
            else:
                cur.append(ch)
                i += 1
            continue
        if ch in " \t\n":
            if cur:
                words.append("".join(cur))
                cur = []
            at_start = True
        elif ch in ";&|<>()":
            if cur:
                words.append("".join(cur))
                cur = []
            at_start = True
        elif ch == "#" and at_start and not cur:
            j = text.find("\n", i)
            if j == -1:
                break
            i = j
            continue
        elif ch == "'":
            state = 1
            at_start = False
        elif ch == '"':
            state = 2
            at_start = False
        elif ch == "\\" and i + 1 < n:
            cur.append(text[i + 1])
            at_start = False
            i += 2
            continue
        else:
            cur.append(ch)
            at_start = False
        i += 1
    if cur:
        words.append("".join(cur))
    return words


def scan_tokens(text):
    import re
    # Continuations are normalized before tokenizing: `\\`-newline joins with
    # NO replacement whitespace, exactly the shell rule. This also reaches
    # inside quoted strings (where the backslash would be literal), an
    # accepted over-approximation in the scrutiny direction — the inverse
    # direction was the proven false-skip.
    text = re.sub(r"\\\n", "", text)
    words = shell_words(text)
    prcreate = 0
    checkruns = 0
    for i in range(len(words) - 2):
        if words[i] == "gh" and words[i + 1] == "pr" and words[i + 2] == "create":
            prcreate = 1
            break
    for i, word in enumerate(words[:-1]):
        if word == "gh" and words[i + 1] == "api":
            if any("check-runs" in w for w in words[i + 2:]):
                checkruns = 1
            break
    return (prcreate, checkruns)


prcreate = 0
checkruns = 0
for text in runs:
    result = scan_tokens(text)
    prcreate |= result[0]
    checkruns |= result[1]

# Continuation-normalized concatenation of all run scalars, for the
# completeness grep below: a token split by a shell continuation is rejoined,
# so the per-name `-f name=...` patterns cannot be evaded across the join.
import re as _re
with open(text_out, "w", encoding="utf-8") as tf:
    tf.write(_re.sub(r"\\\n", "", "\n".join(runs)))

sys.stdout.write("prcreate=%d checkruns=%d\n" % (prcreate, checkruns))
PYSCAN
}


# Exact-basename match for the CI-not-bot exclusion. Substring matching
# (`*pr-quality-guards*`) would silently exclude attacker- or
# typo-introduced files like `evil-pr-quality-guards.yml` or
# `pr-quality-guards-v2.yml`.
is_excluded_workflow() {
  [[ "$(basename "$1")" == "pr-quality-guards.yml" ]]
}

# --- Scan workflows ---

failures=0
checked=0
skipped=0
TMPDIR_SCAN=$(mktemp -d)
trap 'rm -rf "$TMPDIR_SCAN"' EXIT

for file in "$WORKFLOW_DIR"/*.yml; do
  [[ -f "$file" ]] || continue

  # Exclude pr-quality-guards.yml: real CI workflow on
  # pull_request_target, not a bot PR-creator. Matches the exclusion in
  # scripts/audit-bot-codeql-coverage.sh.
  is_excluded_workflow "$file" && continue

  # One YAML-aware scan per file. There is no line-oriented pre-filter: the
  # round-1 prefilter was itself a false-skip class, and the PyYAML/shlex
  # classifier is fast enough over the whole corpus that the cheap gate only
  # added a second divergent approximation of the same grammar.
  scan_text="$TMPDIR_SCAN/$(basename "$file").shelltext"
  scan_rc=0
  scan_out=$(scan_workflow_yaml "$file" "$scan_text") || scan_rc=$?
  if [[ "$scan_rc" -eq 2 ]]; then
    echo "FAIL: PyYAML is required to parse workflow YAML (python3 -c 'import yaml' failed)" >&2
    exit 1
  fi
  if [[ "$scan_rc" -ne 0 ]]; then
    printf 'FAIL: %s could not be parsed as workflow YAML — cannot classify inline synthetic posting\n' "$(sanitize_log "$file")"
    failures=$((failures + 1))
    checked=$((checked + 1))
    continue
  fi

  # Check if gh pr create appears in a shell run: block
  if [[ "$scan_out" != *prcreate=1* ]]; then
    # gh pr create only in prompt: blocks (App token handles CI) or in
    # YAML-level comments (e.g., pr-auto-close-scanner.yml). The raw grep is
    # noise classification ONLY — it decides whether the skip line prints, never
    # whether the file is scrutinized: every file already went through the
    # YAML-aware scan above, so a token hidden from the raw grep by YAML folding
    # is still reconstructed and classified by the scanner.
    if grep -qE "gh[[:space:]]+pr[[:space:]]+create" "$file"; then
      skipped=$((skipped + 1))
      printf 'skip: %s (no shell-level PR creation — App token or comment-only)\n' "$(sanitize_log "$file")"
    fi
    continue
  fi

  # Composite-action consumers do not post synthetics inline — coverage is
  # provided by .github/actions/bot-pr-with-synthetic-checks/action.yml. This
  # remains an absence-of-inline-posting inference because correct positive
  # classification requires the YAML/shell-aware walker tracked in #3595.
  if [[ "$scan_out" != *checkruns=1* ]]; then
    continue
  fi

  checked=$((checked + 1))
  file_failures=()

  for check_name in "${required_checks[@]}"; do
    # Look for synthetic check-run creation patterns:
    # 1. Checks API:   -f name=<bareword> or -f name="<quoted>"  (multi-word
    #    names like "skill-security-scan PR gate" require quoting in shell)
    # 2. Statuses API: -f context=<bareword> or -f context="<quoted>"
    # ERE-escape any regex meta in the check name (rare, but conservative).
    escaped=$(printf '%s' "$check_name" | sed 's/[][\.^$*+?(){}|/\\]/\\&/g')
    if ! grep -qE "\-f name=${escaped}([[:space:]]|$)" "$scan_text" && \
       ! grep -qE "\-f name=\"${escaped}\"" "$scan_text" && \
       ! grep -qE "\-f context=${escaped}([[:space:]]|$)" "$scan_text" && \
       ! grep -qE "\-f context=\"${escaped}\"" "$scan_text"; then
      file_failures+=("$check_name")
    fi
  done

  if [[ ${#file_failures[@]} -gt 0 ]]; then
    printf 'FAIL: %s is missing synthetic check-runs for:' "$(sanitize_log "$file")"
    for check_name in "${file_failures[@]}"; do
      printf ' %s' "$(sanitize_log "$check_name")"
    done
    printf '\n'
    failures=$((failures + 1))
  else
    printf 'ok: %s (all %s synthetics present)\n' "$(sanitize_log "$file")" "${#required_checks[@]}"
  fi
done

echo "---"

if [[ "$checked" -eq 0 && "$skipped" -gt 0 ]]; then
  echo "All $skipped PR-creating workflow(s) use App tokens (no synthetics needed)."
  exit 0
fi

if [[ "$checked" -eq 0 ]]; then
  echo "No bot workflows with inline synthetic check-runs posting found."
  exit 0
fi

if [[ "$failures" -gt 0 ]]; then
  echo ""
  echo "$failures of $checked workflow(s) are missing synthetic check-runs."
  echo "Bot PRs from these workflows will deadlock on the CI Required ruleset."
  echo ""
  echo "Fix: add synthetic check-run posts for all required checks after 'gh pr create'."
  echo "See scheduled-weekly-analytics.yml for the correct pattern."
  printf 'Required checks are defined in: %s\n' "$(sanitize_log "$CONFIG_FILE")"
  echo "Ref: #1468"
  exit 1
fi

echo "All $checked GITHUB_TOKEN workflow(s) post complete synthetic check-runs."
if [[ "$skipped" -gt 0 ]]; then
  echo "($skipped additional workflow(s) skipped -- PR creation via App token)"
fi
exit 0
