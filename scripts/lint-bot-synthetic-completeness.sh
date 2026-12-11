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
# .github/workflows/ (both .yml and .yaml — GitHub executes either),
# exempts pr-quality-guards.yml (real CI, not a bot workflow), and applies
# a two-part predicate:
#
#   (1) `gh pr create` appears inside a shell `run:` block (not a prompt:
#       block, not a YAML-level comment). The YAML-aware scan_workflow_yaml
#       classifier handles this.
#   (2) `gh api .../check-runs` appears inside a shell `run:` block — i.e.,
#       the workflow posts synthetic check-runs inline rather than via the
#       shared bot-pr-with-synthetic-checks composite action. Composite-
#       action consumers are exempt only when a step-level `uses:` key
#       positively references the composite path.
#
# Workflows where `gh pr create` only appears inside claude-code-action
# prompt blocks are exempt -- the App token (app/claude) triggers real CI.
# These print a `skip:` line for operator visibility.
#
# Shell analysis is a hand-rolled linear lexer (shlex measured quadratic on
# adversarial inputs) implementing the lexical grammar detection depends on:
# quote removal with concatenation, $'...' ANSI-C expansion, in-machine
# continuations (comment-aware), redirection removal with fd digits and
# target words, heredoc body skipping, and command segmentation. Detection
# is contiguous-token on reconstructed argv words. Completeness evidence is
# collected only from segments that are themselves check-runs postings, so
# comments, heredoc bodies, and echo data cannot forge coverage.
#
# Documented residuals (guardrail layer, not a proof):
#   - expansion indirection: tokens hidden behind $VAR or $(...) are not
#     resolved, in either direction
#   - reachability: evidence inside dead conditional branches still counts —
#     static reachability proof is unsound in shell (see the workflow-patterns
#     learning on byte-binding), so a sufficiently motivated committer can
#     forge coverage with visibly dead code; review remains the backstop
#   - heredoc bodies are skipped as data; a posting ENTIRELY inside a heredoc
#     piped to bash would evade detection — again visible in review
#   - command wrappers other than assignment prefixes (`env`, `sudo`,
#     `command`, `time`) hide command position: a posting through them fails
#     closed red rather than counting — bizarre-shaped in review either way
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
# concatenation reconstruct to the tokens the shell really executes. Expansion-based indirection (hiding tokens inside
# variables or command substitution) remains a documented residual — the lint
# is a guardrail layer, not a proof, and such a workflow is bizarre-shaped in
# review.
#
# Output contract: prints exactly `prcreate=<0|1> checkruns=<0|1> composite=<0|1>`
# on stdout, and writes base64-encoded coverage evidence values (one per line)
# to the path in $2.
# Exit 2 means PyYAML is missing; exit 3 means the workflow could not be
# parsed/classified — both must fail loud rather than silently skip a file.
scan_workflow_yaml() {
  python3 - "$1" "$2" <<'PYSCAN'
import base64
import os
import sys

# Import-shadowing hygiene: for `python3 -` the script directory entry is the
# empty string (cwd), and CI invokes this lint from the checkout root, so a
# checked-in yaml.py or yaml/ package would shadow PyYAML and control both the
# parse and any code the import executes. Strip cwd entries before importing.
sys.path[:] = [p for p in sys.path if p not in ("", os.getcwd())]

try:
    import yaml
except ImportError:
    sys.exit(2)

path, evidence_out = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding="utf-8") as fh:
        doc = yaml.safe_load(fh)
except (yaml.YAMLError, UnicodeDecodeError, OSError):
    sys.exit(3)

runs = []
composite = 0
if isinstance(doc, dict):
    jobs = doc.get("jobs")
    if isinstance(jobs, dict):
        for job in jobs.values():
            if not isinstance(job, dict):
                continue
            steps = job.get("steps")
            if isinstance(steps, list):
                for step in steps:
                    if not isinstance(step, dict):
                        continue
                    if "run" in step:
                        value = step["run"]
                        if not isinstance(value, str):
                            # PyYAML is YAML 1.1: plain `yes`/`on`/`off` type as
                            # bools, but GitHub's runner reads scalars with the
                            # YAML 1.2 core schema where they are strings and
                            # the step EXECUTES. A mistyped run value is a
                            # parser differential this lint cannot classify
                            # honestly, so it fails closed loud.
                            sys.exit(3)
                        runs.append(value)
                    uses = step.get("uses")
                    if isinstance(uses, str):
                        norm = uses.strip()
                        while norm.startswith("./"):
                            norm = norm[2:]
                        if norm == ".github/actions/bot-pr-with-synthetic-checks":
                            composite = 1

# Alias-amplification budget: PyYAML resolves aliases by reference, but the
# scan concatenates scalars, so a small hostile file can expand to unbounded
# work. The legitimate corpus is tens of KB; 2 MB is generous headroom.
total = sum(len(r) for r in runs)
if total > 2_000_000:
    sys.exit(3)


def lex_tokens(text):
    """Linear shell lexer for detection scanning. See the lint header for why
    this is a hand-rolled state machine (shlex measured quadratic). Implements
    the POSIX/bash lexical grammar detection depends on: quote removal with
    concatenation, backslash escapes, $'...' ANSI-C expansion, in-machine
    continuations (a trailing backslash inside a comment does NOT continue the
    comment — the preprocessing approach was a proven false-skip), redirection
    removal with fd digits and target words (redirections never reach argv,
    and interspersed redirections are legal inside simple commands), heredoc
    body skipping (bodies are data — they must not forge tokens or evidence),
    and command boundary emission for segment analysis."""
    tokens = []
    cur = []
    state = [0]  # 0 normal, 1 sq, 2 dq, 3 ansic
    at_start = True
    i = 0
    n = len(text)
    redir_expect = [None]
    heredocs = []

    def end_word():
        if not cur:
            return
        w = "".join(cur)
        del cur[:]
        if redir_expect[0] is not None:
            info = redir_expect[0]
            redir_expect[0] = None
            if info:
                for h in heredocs:
                    if h["delim"] is None:
                        h["delim"] = w
                        break
            return
        tokens.append(("word", w))

    def sep():
        end_word()
        if tokens and tokens[-1] != ("sep", None):
            tokens.append(("sep", None))
        elif not tokens:
            tokens.append(("sep", None))

    def consume_heredoc_bodies(pos):
        for h in heredocs:
            if h["delim"] is None:
                continue
            delim = h["delim"]
            while pos < n:
                nl = text.find("\n", pos)
                if nl == -1:
                    line = text[pos:]
                    next_pos = n
                else:
                    line = text[pos:nl]
                    next_pos = nl + 1
                check = line.lstrip("\t") if h["strip"] else line
                pos = next_pos
                if check == delim:
                    break
        heredocs[:] = []
        return pos

    while i < n:
        ch = text[i]
        st = state[0]
        if st == 1:
            if ch == "'":
                state[0] = 0
            else:
                cur.append(ch)
            at_start = False
            i += 1
            continue
        if st == 2:
            if ch == '"':
                state[0] = 0
                i += 1
            elif ch == "\\" and i + 1 < n and text[i + 1] == "\n":
                i += 2
            elif ch == "\\" and i + 1 < n and text[i + 1] in '$`"\\':
                cur.append(text[i + 1])
                i += 2
            else:
                cur.append(ch)
                i += 1
            at_start = False
            continue
        if st == 3:
            if ch == "'":
                state[0] = 0
                i += 1
            elif ch == "\\" and i + 1 < n:
                esc = text[i + 1]
                simple = {
                    "a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b",
                    "f": "\f", "n": "\n", "r": "\r", "t": "\t", "v": "\v",
                    "\\": "\\", "'": "'", '"': '"', "?": "?",
                }
                if esc in simple:
                    cur.append(simple[esc])
                    i += 2
                elif esc == "x":
                    j = i + 2
                    hexd = ""
                    while j < n and len(hexd) < 2 and text[j] in "0123456789abcdefABCDEF":
                        hexd += text[j]
                        j += 1
                    if hexd:
                        cur.append(chr(int(hexd, 16)))
                        i = j
                    else:
                        cur.append("x")
                        i += 2
                elif esc in "uU":
                    width = 4 if esc == "u" else 8
                    j = i + 2
                    hexd = ""
                    while j < n and len(hexd) < width and text[j] in "0123456789abcdefABCDEF":
                        hexd += text[j]
                        j += 1
                    if hexd:
                        cp = int(hexd, 16)
                        if cp <= 0x10FFFF:
                            try:
                                cur.append(chr(cp))
                            except ValueError:
                                pass
                        i = j
                    else:
                        cur.append(esc)
                        i += 2
                elif esc == "c" and i + 2 < n:
                    cur.append(chr(ord(text[i + 2].upper()) & 0x1F))
                    i += 3
                elif esc in "01234567":
                    j = i + 1
                    octd = ""
                    while j < n and len(octd) < 3 and text[j] in "01234567":
                        octd += text[j]
                        j += 1
                    cur.append(chr(int(octd, 8)))
                    i = j
                elif esc == "\n":
                    i += 2
                else:
                    cur.append(esc)
                    i += 2
            else:
                cur.append(ch)
                i += 1
            at_start = False
            continue

        if ch in " \t":
            end_word()
            at_start = True
            i += 1
            continue
        if ch == "\n":
            sep()
            at_start = True
            i += 1
            if heredocs:
                i = consume_heredoc_bodies(i)
            continue
        if ch == "#" and at_start and not cur:
            j = text.find("\n", i)
            if j == -1:
                break
            i = j
            continue
        if ch == "'":
            state[0] = 1
            at_start = False
            i += 1
            continue
        if ch == '"':
            state[0] = 2
            at_start = False
            i += 1
            continue
        if ch == "$" and i + 1 < n and text[i + 1] == "'":
            state[0] = 3
            at_start = False
            i += 2
            continue
        if ch == "$" and i + 1 < n and text[i + 1] == '"':
            state[0] = 2
            at_start = False
            i += 2
            continue
        if ch == "\\" and i + 1 < n:
            if text[i + 1] == "\n":
                i += 2
            else:
                cur.append(text[i + 1])
                i += 2
            at_start = False
            continue
        if ch in "<>":
            if cur:
                if "".join(cur).isdigit():
                    del cur[:]
                else:
                    end_word()
            j = i + 1
            opchars = ch
            while j < n and text[j] in "<>":
                opchars += text[j]
                j += 1
            if j < n and text[j] in "&|":
                opchars += text[j]
                j += 1
            if opchars == "<<":
                strip = False
                if j < n and text[j] == "-":
                    strip = True
                    j += 1
                heredocs.append({"delim": None, "strip": strip})
                redir_expect[0] = {"heredoc": True}
            else:
                redir_expect[0] = {"heredoc": False}
            i = j
            at_start = False
            continue
        if ch == "&":
            end_word()
            if i + 1 < n and text[i + 1] == ">":
                j = i + 2
                if j < n and text[j] == ">":
                    j += 1
                redir_expect[0] = {"heredoc": False}
                i = j
                at_start = False
                continue
            if i + 1 < n and text[i + 1] == "&":
                i += 2
            else:
                i += 1
            sep()
            at_start = True
            continue
        if ch == "|":
            end_word()
            if i + 1 < n and text[i + 1] in "|&":
                i += 2
            else:
                i += 1
            sep()
            at_start = True
            continue
        if ch == ";":
            sep()
            at_start = True
            i += 1
            continue
        if ch in "()":
            sep()
            at_start = True
            i += 1
            continue
        cur.append(ch)
        at_start = False
        i += 1

    end_word()
    return tokens


def segments(tokens):
    segs = []
    cur = []
    for kind, val in tokens:
        if kind == "sep":
            if cur:
                segs.append(cur)
                cur = []
        else:
            cur.append(val)
    if cur:
        segs.append(cur)
    return segs


def scan_run(text):
    """Returns (prcreate, checkruns, evidence_values). Detection is per
    command segment: contiguous [gh, pr, create] after redirection stripping
    (over-detection here moves toward scrutiny, the safe direction). Posting
    detection and evidence are stricter: the gh invocation must be in COMMAND
    position — the first word after leading VAR=value assignments — because a
    segment merely CONTAINING the tokens (`echo gh api check-runs -f name=x`)
    is one simple command whose argv never reaches gh, and anchoring evidence
    on token presence alone makes that echo a complete forgery. Evidence is
    collected only inside posting segments: `-f`/`--field`/`-F` followed by a
    `name=`/`context=` word, or the glued `--field=name=`/`--field=context=`
    form. Comments, heredoc bodies, echo data, and non-posting segments cannot
    forge evidence because none of them reconstruct to posting argv."""
    prcreate = 0
    checkruns = 0
    evidence = []
    import re as _re
    assign = _re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
    for words in segments(lex_tokens(text)):
        for k in range(len(words) - 2):
            if words[k] == "gh" and words[k + 1] == "pr" and words[k + 2] == "create":
                prcreate = 1
                break
        argv = list(words)
        while argv and assign.match(argv[0]):
            argv.pop(0)
        is_post = (
            len(argv) > 1
            and argv[0] == "gh"
            and argv[1] == "api"
            and any("check-runs" in w for w in argv[2:])
        )
        if is_post:
            checkruns = 1
        if is_post:
            for k, w in enumerate(words):
                if w in ("-f", "--field", "-F") and k + 1 < len(words):
                    kv = words[k + 1]
                    if kv.startswith("name="):
                        evidence.append(kv[5:])
                    elif kv.startswith("context="):
                        evidence.append(kv[8:])
                elif w.startswith("--field=name="):
                    evidence.append(w[len("--field=name="):])
                elif w.startswith("--field=context="):
                    evidence.append(w[len("--field=context="):])
    return prcreate, checkruns, evidence


prcreate = 0
checkruns = 0
all_evidence = []
for text in runs:
    pc, cr, ev = scan_run(text)
    prcreate |= pc
    checkruns |= cr
    all_evidence.extend(ev)

try:
    with open(evidence_out, "w", encoding="ascii") as ef:
        for value in all_evidence:
            try:
                encoded = base64.b64encode(value.encode("utf-8")).decode("ascii")
            except UnicodeEncodeError:
                # Lone-surrogate evidence cannot represent real argv bytes;
                # dropping it under-collects, which fails closed red.
                continue
            ef.write(encoded + "\n")
except OSError:
    sys.exit(3)

sys.stdout.write("prcreate=%d checkruns=%d composite=%d\n" % (prcreate, checkruns, composite))

PYSCAN
}


# Exact-basename match for the CI-not-bot exclusion. Substring matching
# (`*pr-quality-guards*`) would silently exclude attacker- or
# typo-introduced files like `evil-pr-quality-guards.yml` or
# `pr-quality-guards-v2.yml`.
is_excluded_workflow() {
  [[ "$(basename "$1")" == "pr-quality-guards.yml" ]]
}

# Exact-basename exemptions from the positive composite/inline-posting
# requirement, each carrying its justification inline. New entries are a
# policy decision — they must reference the audit trail in #14007.
is_exempt_noninline() {
  case "$(basename "$1")" in
    # Targets the cla-signatures branch, which has no required checks; the
    # PR is merged directly rather than through auto-merge, so the synthetic
    # invariant does not apply. Audit: #14007.
    cla-evidence-timestamp.yml) return 0 ;;
    # Creates draft PRs as recovery artifacts for human pickup; human
    # interaction re-triggers the real CI the token-created PR cannot.
    # Audit: #14007.
    fix-constraints-stage-b.yml) return 0 ;;
    *) return 1 ;;
  esac
}

# --- Scan workflows ---

failures=0
checked=0
skipped=0
TMPDIR_SCAN=$(mktemp -d)
trap 'rm -rf "$TMPDIR_SCAN"' EXIT

for file in "$WORKFLOW_DIR"/*.yml "$WORKFLOW_DIR"/*.yaml; do
  [[ -f "$file" ]] || continue

  # Exclude pr-quality-guards.yml: real CI workflow on
  # pull_request_target, not a bot PR-creator. Matches the exclusion in
  # scripts/audit-bot-codeql-coverage.sh.
  is_excluded_workflow "$file" && continue

  # One YAML-aware scan per file. There is no line-oriented pre-filter: the
  # round-1 prefilter was itself a false-skip class, and the PyYAML/shlex
  # classifier is fast enough over the whole corpus that the cheap gate only
  # added a second divergent approximation of the same grammar.
  evidence_file="$TMPDIR_SCAN/$(basename "$file").evidence"
  scan_rc=0
  scan_out=$(scan_workflow_yaml "$file" "$evidence_file") || scan_rc=$?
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
  # provided by .github/actions/bot-pr-with-synthetic-checks/action.yml. The
  # exemption is a POSITIVE detection: the scan inventories step-level `uses:`
  # keys and only the composite's exact path (leading ./ normalized) exempts.
  # A workflow with shell-level PR creation but neither inline posting nor the
  # composite fails closed.
  if [[ "$scan_out" != *checkruns=1* ]]; then
    if [[ "$scan_out" == *composite=1* ]]; then
      continue
    fi
    if is_exempt_noninline "$file"; then
      continue
    fi
    printf 'FAIL: %s creates PRs in a shell run block but posts no synthetic check-runs inline and does not use the bot-pr-with-synthetic-checks composite action\n' "$(sanitize_log "$file")"
    failures=$((failures + 1))
    checked=$((checked + 1))
    continue
  fi

  checked=$((checked + 1))
  file_failures=()

  for check_name in "${required_checks[@]}"; do
    # Evidence is token-level argv reconstructed by the scanner from segments
    # that are themselves check-runs postings — comments, heredoc bodies, and
    # echo data cannot forge it — emitted as one base64-encoded value per
    # line. Comparison is exact whole-line equality of the name's own base64,
    # byte-exact for every valid UTF-8 name without regex escaping hazards.
    name_b64=$(printf '%s' "$check_name" | base64 --wrap=0)
    if ! grep -qxF "$name_b64" "$evidence_file"; then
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
