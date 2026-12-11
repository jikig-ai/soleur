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
#       block, not a YAML-level comment). The existing has_shell_pr_create
#       helper handles this.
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

# --- Helper: check if file has gh pr create in a shell run: block ---
# Returns 0 (true) if gh pr create appears in a YAML run: block,
# returns 1 (false) if it only appears in prompt: blocks or similar.

# scan_run_blocks walks the file once, calling a predicate function per
# line that lives inside a shell `run:` block. Returns 0 iff the predicate
# returns 0 for any in-run line; returns 1 otherwise. Used as the
# load-bearing distinguisher between header-comment mentions
# (e.g., "synthetic check-runs satisfy") and real inline calls
# (`gh api .../check-runs`). YAML-level `#` comments and `prompt:` blocks
# are excluded by construction.
#
# Known limitation: the `run:` regex also matches YAML keys named `run:`
# at the JOB level (`jobs:\n  run:\n    steps:...`). In practice this is
# benign — the inner step-level `run:` resets run_indent to a deeper level
# and the load-bearing predicates (`gh pr create`, `gh api ... check-runs`)
# are themselves uncommon outside shell contexts. Tracked in the follow-up
# scope-out issue for a future YAML-aware rewrite.
scan_run_blocks() {
  local file="$1" predicate="$2"
  local in_run=false
  local run_indent=0
  local run_joined=""

  while IFS= read -r wfline; do
    # Match `run:` followed by an optional YAML block-scalar style indicator
    # (`|`, `|-`, `|+`, `>`, `>-`, `>+`) and end-of-line — OR `run:` followed
    # by an inline scalar (not starting with a block-scalar indicator).
    # `run: |-` is the canonical idiom in many GitHub Actions style guides;
    # a regex that matches only `|` and bare scalars produces a silent false-
    # negative on every `|-` / `|+` / `>` block.
    if [[ "$wfline" =~ ^([[:space:]]*)run:[[:space:]]*([\|\>][-+]?)?[[:space:]]*$ ]]; then
      in_run=true
      run_joined=""
      local prefix="${BASH_REMATCH[1]}"
      run_indent=${#prefix}
      continue
    fi

    # An inline scalar (`run: gh pr create ...`) is shell content on the same
    # line, not merely a block header. Evaluate it before entering the block
    # scan state; otherwise the common one-line spelling is misclassified as a
    # comment-only/App-token workflow and silently skips the completeness gate.
    if [[ "$wfline" =~ ^([[:space:]]*)run:[[:space:]]+[^\|\>[:space:]] ]]; then
      in_run=true
      run_joined="$wfline"
      local prefix="${BASH_REMATCH[1]}"
      run_indent=${#prefix}
      if "$predicate" "$wfline"; then
        return 0
      fi
      continue
    fi

    if $in_run; then
      if [[ "$wfline" =~ ^([[:space:]]*)[a-zA-Z_-]+: ]]; then
        local key_prefix="${BASH_REMATCH[1]}"
        if [[ ${#key_prefix} -le $run_indent ]]; then
          in_run=false
          run_joined=""
          continue
        fi
      fi

      # Folding reconstruction: physical lines alone are not the scalar the
      # shell runner receives. A `>` block scalar folds newlines to spaces, a
      # plain or quoted inline scalar continues onto more-indented lines, and
      # a literal `|` block still joins lines at a trailing shell `\` —
      # every one of those can split `gh pr` / `create` (or `gh api` /
      # `check-runs`) across a line boundary the per-line predicates cannot
      # see. The join accumulator is a deliberate OVER-approximation: it also
      # joins across real newlines, so a line ending in `gh pr` adjacent to a
      # line starting with `create` matches even in a literal block where the
      # shell would treat them as separate commands. That direction is safe
      # for this lint — over-classification as shell-created means MORE
      # scrutiny (and a false positive still needs the inline-post predicate
      # before any row can fail), while the un-joined direction was a proven
      # false-skip.
      # Strip one trailing backslash per line before joining: in shell a
      # backslash immediately before the newline is a line continuation, so
      # `gh pr \` + `create` IS the token sequence `gh pr create`. Leaving the
      # backslash in the join would keep it interposed between the two words
      # and preserve the exact evasion this accumulator exists to close.
      run_joined="${run_joined} ${wfline%\\}"
      if "$predicate" "$wfline" || "$predicate" "$run_joined"; then
        return 0
      fi
    fi
  done < "$file"

  return 1
}

# Line-level predicate: `gh pr create` invocation. Whitespace-flexible so
# `gh  pr  create` (multiple spaces, tabs) does not silently escape.
_is_gh_pr_create_line() {
  [[ "$1" =~ gh[[:space:]]+pr[[:space:]]+create ]]
}

# Line-level predicate: same-line `gh api` + `check-runs` (the canonical
# inline synthetic-posting shape, e.g.,
# `gh api "repos/.../check-runs" \`). Both tokens required on the same
# line — a naive `check-runs` substring would false-positive on any header
# comment that merely NAMES the mechanism (prose such as "synthetic check-runs
# satisfy ..."), which is why both tokens are required together. The workflow
# that motivated this (rule-metrics-aggregate.yml) was deleted by #8377 and no
# current workflow carries such a comment, so the guard has no live example —
# it is kept because the false-positive class returns with the next one.
_is_inline_check_runs_post_line() {
  [[ "$1" == *"gh api"* && "$1" == *"check-runs"* ]]
}

has_shell_pr_create() {
  scan_run_blocks "$1" _is_gh_pr_create_line
}

has_inline_check_runs_post() {
  scan_run_blocks "$1" _is_inline_check_runs_post_line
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

for file in "$WORKFLOW_DIR"/*.yml; do
  [[ -f "$file" ]] || continue

  # Exclude pr-quality-guards.yml: real CI workflow on
  # pull_request_target, not a bot PR-creator. Matches the exclusion in
  # scripts/audit-bot-codeql-coverage.sh.
  is_excluded_workflow "$file" && continue

  # Only check files that create PRs (anywhere in the file). Whitespace-
  # flexible so `gh  pr  create` (extra spaces or tabs) does not bypass.
  # The pre-filter must be folding-aware like the scanner behind it: a YAML
  # folded scalar or a shell line continuation can split the tokens across a
  # physical line boundary, so the cheap gate folds newlines to spaces and
  # drops backslashes before matching. Over-matching here is safe — this is
  # only a pre-filter; scan_run_blocks below is the precise classifier.
  # grep reads the folded stream through process substitution rather than as
  # the last stage of a pipeline: with pipefail active, `grep -q` exiting on
  # its first match can SIGPIPE the upstream `tr` into a nonzero pipeline
  # status and silently skip a file the match should have kept (SC2337).
  if ! grep -qE "gh[[:space:]]+pr[[:space:]]+create" < <(tr -d '\\' < "$file" | tr '\n' ' '); then
    continue
  fi

  # Check if gh pr create appears in a shell run: block
  if ! has_shell_pr_create "$file"; then
    # gh pr create only in prompt: blocks (App token handles CI) or in
    # YAML-level comments (e.g., pr-auto-close-scanner.yml).
    skipped=$((skipped + 1))
    printf 'skip: %s (no shell-level PR creation — App token or comment-only)\n' "$(sanitize_log "$file")"
    continue
  fi

  # Composite-action consumers do not post synthetics inline — coverage is
  # provided by .github/actions/bot-pr-with-synthetic-checks/action.yml. This
  # remains an absence-of-inline-posting inference because correct positive
  # classification requires the YAML/shell-aware walker tracked in #3595.
  if ! has_inline_check_runs_post "$file"; then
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
    if ! grep -qE "\-f name=${escaped}([[:space:]]|$)" "$file" && \
       ! grep -qE "\-f name=\"${escaped}\"" "$file" && \
       ! grep -qE "\-f context=${escaped}([[:space:]]|$)" "$file" && \
       ! grep -qE "\-f context=\"${escaped}\"" "$file"; then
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
