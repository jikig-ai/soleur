#!/usr/bin/env bash
set -euo pipefail

# Lint: synthetic-check fabrication and bot-PR creation capability is
# CONTAINED — it may exist only inside the byte-pinned, behaviorally-tested
# composite action .github/actions/bot-pr-with-synthetic-checks, never inline
# in a workflow's shell.
#
# Why containment rather than completeness-validation (the pre-#12885-round-4
# contract): no static scan can prove what bytes a shell will execute or what
# object a command name resolves to at runtime (shell functions, PATH, gh's
# own persisted alias config), and no token scan can validate posting
# semantics (one POST creates at most one check-run; names in loops are
# runtime variables). The evidence-validation layer was therefore unsound at
# a depth no patch converged on — and it certified a use case the corpus does
# not contain: no workflow posts synthetics inline by hand, because the
# composite exists precisely to do it right (#6049). Round-4 adjudication in
# knowledge-base/project/specs/feat-one-shot-12885-wallclock-parity/decision-challenges.md.
#
# The invariant has two halves:
#
#   (1) Inline bot-PR CREATION is forbidden: `gh pr create`, and POST-shaped
#       `gh api` calls to the `/pulls` endpoint. Bot PRs created via
#       GITHUB_TOKEN do not trigger CI, and the composite is the single
#       sanctioned creation path (it posts the synthetics its own PR needs,
#       byte-pinned to exactly that behavior).
#   (2) Inline FABRICATION capability is forbidden: POST-shaped `gh api`
#       calls to `check-runs` or `/statuses/`, and curl equivalents. A
#       synthetic check-run carries the same name as a real required check —
#       posted to the head sha of a PR that runs real CI it can green a
#       context real CI would have failed. This capability existing nowhere
#       outside pinned machinery is the security invariant.
#
# GET reads of either endpoint are fine and common; POST-shape is gh's
# method determination exactly (explicit -X/--method wins; otherwise any
# -f/-F/--field/--raw-field/--input implies POST).
#
# Exemptions are content-bound, not name-bound: the table below pins
# sha256 of each exempted file, so repurposing or editing an exempted
# workflow fails loud and forces conscious re-review of the exception
# rather than silently inheriting it. Each entry references its audit
# trail. New entries are a policy decision.
#
# Shell analysis is a hand-rolled linear lexer (shlex measured quadratic on
# adversarial inputs) implementing the lexical grammar detection depends on:
# quote removal with concatenation, $'...' ANSI-C expansion, in-machine
# continuations (comment-aware), redirection removal with fd digits and
# target words, process substitution not mislexed as redirection, heredoc
# body capture, and command segmentation. Detection anchors on command
# position (after assignment and transparent-wrapper stripping), reconstructs
# nested `bash -c`/`sh -c`/`eval` single-word payloads recursively, scans
# heredoc bodies attached to bash/sh segments, basename-matches `/usr/bin/gh`
# style invocations, and treats a standalone ${{ }} template expression word
# as a wildcard that can fill any single chain position — over-detection is
# always the safe direction under containment.
#
# Documented residuals (guardrail layer, not a security boundary — the same
# PR can edit this lint, so CODEOWNERS review of .github/workflows/ is the
# control for adversarial change; the lint's threat model is mistakes and
# careless automation):
#   - template expressions expanding to MULTIPLE shell words carry tokens
#     invisibly (no expression evaluator exists in the scan)
#   - brace expansion (`gh pr {,create}`) and pathname expansion (`[g]h`)
#     are not expanded — visible adversarial craft in review
#   - runtime argv construction (xargs, `env -S`, shell aliases,
#     printf-into-eval pipelines) is not modeled
#   - embedded-language payloads (python3 -c, node -e, perl -e) are arbitrary
#     computation no shell scan can model — visible adversarial craft in review
#   - expansion indirection: tokens hidden behind $VAR or $(...) results
#   - heredoc bodies are scanned only when the segment command resolves to
#     bash/sh lexically; piped-to-shell and indirect feeds are not
#
# Refs: #826, #1468, #3543, #3548, #12885 round-4

WORKFLOW_DIR="${WORKFLOW_DIR:-.github/workflows}"

# --- Content-pinned exemptions ---
# Format per line: <sha256-of-file-bytes>  <basename>  # audit reference
# EXEMPTIONS_OVERRIDE replaces the table (test fixtures only — in CI the
# table is embedded here and a PR editing it is review-visible).
read -r -d '' EMBEDDED_EXEMPTIONS <<'EXEMPTION_TABLE' || true
6eaaa2914719718a043904226f61f0a2560b0db504fc223aeee5a30f6f0ce137  cla-evidence-timestamp.yml  # creates PRs targeting the unprotected cla-signatures branch, merged directly not through auto-merge — synthetic invariant inapplicable. Audit: #14007
e7637436da00ca5c146ed9fdafe1e83e96dbc9ab317f5af563a01869c33c3ad8  fix-constraints-stage-b.yml  # creates draft PRs as recovery artifacts for human pickup; human interaction re-triggers real CI. Audit: #14007
52521799befcf3d2aeb6ae3571bd5f6fd6cbad43d3b5e9d999a755ec390e913c  merge-queue-cla-synthetics.yml  # re-posts VERIFIED cla-check/cla-evidence results onto merge-queue candidates (success or failure) — the merge_group event cannot re-run the PR-head verification, and the composite creates PRs rather than re-reporting on group shas. Audit: #5780, #9454
EXEMPTION_TABLE
EXEMPTIONS="${EXEMPTIONS_OVERRIDE:-$EMBEDDED_EXEMPTIONS}"
# --- CI-log sanitization ---
# CI-log output must not re-emit workflow-command introducers or terminal/
# line-control bytes carried by committer-controlled file names.
if ! command -v python3 >/dev/null 2>&1; then
  echo "FAIL: python3 is required for workflow scanning" >&2
  exit 1
fi
sanitize_log() {
  printf '%s' "$1" | python3 -c 'import re, sys, unicodedata; raw = sys.stdin.buffer.read(); text = raw.decode("utf-8", "replace"); visible = "".join(" " if unicodedata.category(ch) in {"Cc", "Cf", "Zl", "Zp"} else ch for ch in text); visible = re.sub(r":(?=:)", ": ", visible); visible = re.sub(r"#(?=#\[)", "# ", visible); sys.stdout.buffer.write(visible.encode("utf-8"))'
}

# Table hygiene: a basename appearing twice would make exemption semantics
# order-dependent (a stale duplicate pin quietly exempting drifted content),
# so duplicates are a loud config error rather than first-match-wins.
seen_bases=""
dup_base=""
while IFS= read -r line; do
  [[ "$line" =~ ^[[:space:]]*# ]] && continue
  [[ -z "${line//[[:space:]]/}" ]] && continue
  _esha=""
  _ebase=""
  read -r _esha _ebase _ <<< "$line"
  [[ -z "$_ebase" ]] && continue
  if [[ " $seen_bases " == *" $_ebase "* ]]; then
    dup_base="$_ebase"
    break
  fi
  seen_bases="$seen_bases $_ebase"
done <<< "$EXEMPTIONS"
if [[ -n "$dup_base" ]]; then
  printf 'FAIL: exemption table carries a duplicate basename (%s) — order-dependent exemption semantics are a config error
' "$(sanitize_log "$dup_base")" >&2
  exit 1
fi

# --- YAML-aware scanner ---
# Output contract: prints one `violation:<kind>` line per detected forbidden
# shape (deduplicated by kind), nothing when clean.
# Exit 2 means PyYAML is missing; exit 3 means the workflow could not be
# parsed/classified — both must fail loud rather than silently skip a file.
scan_workflow_yaml() {
  python3 - "$1" <<'PYSCAN'
import os
import re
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

path = sys.argv[1]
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

# Alias-amplification budget: PyYAML resolves aliases by reference, but the
# scan concatenates scalars, so a small hostile file can expand to unbounded
# work. The legitimate corpus is tens of KB; 2 MB is generous headroom.
if sum(len(r) for r in runs) > 2_000_000:
    sys.exit(3)

# GitHub evaluates ${{ }} expressions before invoking the shell, so the bytes
# the shell parses are not the bytes in the file. No expression evaluator
# exists here, but a STANDALONE expression word is a wildcard that can fill
# any single chain position — `${{ format('{0}h','g') }} pr create` really
# executes `gh pr create`. Substituting each expression span with a NUL
# marker preserves word structure: a standalone expression lexes to a lone
# marker word (wildcard), an expression glued to other characters makes the
# word inert for exact-token matching either way. Expressions expanding to
# MULTIPLE words are the documented irreducible residual.
WILD = "\x00"
texts = [re.sub(r"\$\{\{.*?\}\}", WILD, r, flags=re.S) for r in runs]


def lex_tokens(text):
    """Linear shell lexer for detection scanning. Implements the lexical
    grammar detection depends on: quote removal with concatenation, backslash
    escapes, $'...' ANSI-C expansion, in-machine continuations (a trailing
    backslash inside a comment does NOT continue the comment), redirection
    removal with fd digits and target words (redirections never reach argv,
    and interspersed redirections are legal inside simple commands), process
    substitution NOT consumed as a redirection target (the inner command
    really executes, so its words join the token stream), heredoc body
    capture as data tokens attributed to the preceding segment, and command
    boundary emission for segment analysis."""
    tokens = []
    cur = []
    # `started` tracks whether a word was begun even when it reconstructs to
    # zero characters: bash treats a present-but-empty quoted word ('' / "")
    # as a real word, so `cat <<''` really does assign the empty heredoc
    # delimiter. Without this the pending redirection consumes the next
    # command's first word and the body scan never terminates correctly.
    started = [False]
    # `truncated` implements bash's NUL semantics: argv strings are C strings,
    # so once an ANSI-C escape contributes a NUL byte the word ends there —
    # gh$'\\0junk' really is the two-letter word `gh` in bash argv.
    truncated = [False]
    # `quoted` tracks whether any quote state was entered while building the
    # current word — heredoc delimiter quoting decides whether the body
    # undergoes expansion in bash.
    was_quoted = [False]
    state = [0]  # 0 normal, 1 sq, 2 dq, 3 ansic
    at_start = True
    i = 0
    n = len(text)
    redir_expect = [None]
    heredocs = []

    def end_word():
        if not cur and not started[0]:
            return
        w = "".join(cur)
        del cur[:]
        started[0] = False
        truncated[0] = False
        if redir_expect[0] is not None:
            info = redir_expect[0]
            redir_expect[0] = None
            if info:
                for h in heredocs:
                    if h["delim"] is None:
                        h["delim"] = w
                        h["quoted"] = was_quoted[0]
                        break
            was_quoted[0] = False
            return
        was_quoted[0] = False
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
            body_lines = []
            while pos < n:
                nl = text.find("\n", pos)
                if nl == -1:
                    line = text[pos:]
                    next_pos = n
                else:
                    line = text[pos:nl]
                    next_pos = nl + 1
                pos = next_pos
                check = line.lstrip("\t") if h["strip"] else line
                if check == delim:
                    break
                body_lines.append(line)
            tokens.append((("heredoc_body_q" if h["quoted"] else "heredoc_body_u"), "\n".join(body_lines)))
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
                produced = None
                advance = 2
                if esc in simple:
                    produced = simple[esc]
                elif esc == "x":
                    j = i + 2
                    hexd = ""
                    while j < n and len(hexd) < 2 and text[j] in "0123456789abcdefABCDEF":
                        hexd += text[j]
                        j += 1
                    if hexd:
                        produced = chr(int(hexd, 16))
                        advance = j - i
                    else:
                        # bash preserves the backslash when no hex digits follow
                        produced = "\\x"
                elif esc in "uU":
                    width = 4 if esc == "u" else 8
                    j = i + 2
                    hexd = ""
                    while j < n and len(hexd) < width and text[j] in "0123456789abcdefABCDEF":
                        hexd += text[j]
                        j += 1
                    if hexd:
                        cp = int(hexd, 16)
                        produced = ""
                        if cp <= 0x10FFFF:
                            try:
                                produced = chr(cp)
                            except ValueError:
                                produced = ""
                        advance = j - i
                    else:
                        produced = "\\" + esc
                elif esc == "c" and i + 2 < n:
                    # control chars: \c? is DEL (0x7f) in bash, others mask 0x1f
                    if text[i + 2] == "?":
                        produced = "\x7f"
                    else:
                        produced = chr(ord(text[i + 2].upper()) & 0x1F)
                    advance = 3
                elif esc in "01234567":
                    j = i + 1
                    octd = ""
                    while j < n and len(octd) < 3 and text[j] in "01234567":
                        octd += text[j]
                        j += 1
                    produced = chr(int(octd, 8))
                    advance = j - i
                elif esc == "\n":
                    # backslash-newline is LITERAL inside ANSI-C quoting in
                    # bash (no continuation processing) — od-verified
                    produced = "\\\n"
                else:
                    # unknown escapes keep the backslash in bash (\q -> \q)
                    produced = "\\" + esc
                if produced is not None and "\x00" in produced:
                    # NUL truncates the ANSI-C FRAGMENT in bash: the fragment's
                    # contribution ends at the first NUL byte, but concatenation
                    # OUTSIDE the fragment continues — bash verifies gh$'\0'x
                    # reconstructs to `ghx` while gh$'\0junk' is `gh`. Consume
                    # the remainder of the fragment without appending.
                    cur.append(produced[:produced.index("\x00")])
                    state[0] = 4
                elif produced is not None:
                    cur.append(produced)
                i += advance
            else:
                cur.append(ch)
                i += 1
            at_start = False
            continue
        if st == 4:
            # dead ANSI-C fragment: a NUL escape ended this fragment's
            # contribution — consume without appending until the closing quote
            if ch == "'":
                state[0] = 0
            i += 1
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
            started[0] = True
            was_quoted[0] = True
            at_start = False
            i += 1
            continue
        if ch == '"':
            state[0] = 2
            started[0] = True
            was_quoted[0] = True
            at_start = False
            i += 1
            continue
        if ch == "$" and i + 1 < n and text[i + 1] == "'":
            state[0] = 3
            started[0] = True
            was_quoted[0] = True
            at_start = False
            i += 2
            continue
        if ch == "$" and i + 1 < n and text[i + 1] == '"':
            state[0] = 2
            started[0] = True
            was_quoted[0] = True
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
            # Process substitution <( / >( is not redirection: the inner
            # command really executes, so do not consume a target word —
            # treat both characters as separators and let the inner words
            # join the token stream (over-detection is the safe direction).
            nxt = text[i + 1] if i + 1 < n else ""
            if nxt == "(" and not cur:
                sep()
                i += 1
                at_start = True
                continue
            if cur:
                joined = "".join(cur)
                # fd-specifying prefixes never reach argv: all-digit IO
                # numbers and bash dynamic-fd brace forms {fd}>file — the
                # brace word allocates the descriptor at runtime, so leaving
                # it in the token stream breaks adjacency of the real argv.
                if joined.isdigit() or (
                    len(joined) > 2
                    and joined.startswith("{")
                    and joined.endswith("}")
                    and re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", joined[1:-1])
                ):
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
                heredocs.append({"delim": None, "strip": strip, "quoted": False})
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
    """Split the token stream into command segments. Heredoc body tokens are
    data captured where the body appears in the stream — immediately AFTER
    the newline terminating the command that declared the heredoc — so they
    attribute backwards to the segment that sep just closed, not forwards to
    the next command."""
    segs = []
    cur = []
    cur_bodies = []
    last_bodies = None
    for kind, val in tokens:
        if kind == "sep":
            if cur:
                segs.append((cur, cur_bodies))
                last_bodies = cur_bodies
                cur = []
                cur_bodies = []
        elif kind in ("heredoc_body_u", "heredoc_body_q"):
            if cur:
                cur_bodies.append((kind, val))
            elif last_bodies is not None:
                last_bodies.append((kind, val))
        else:
            cur.append(val)
    if cur:
        segs.append((cur, cur_bodies))
    return segs


ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
TRANSPARENT_WRAPPERS = {"env", "command", "sudo", "time", "builtin",
                        "stdbuf", "nice", "nohup"}
FIELD_FLAGS = {"-f", "--raw-field", "-F", "--field", "--input"}
CURL_DATA_FLAGS = {"-d", "--data", "--data-raw", "--data-binary",
                   "--data-ascii", "--data-urlencode", "-T", "--upload-file"}

violations = set()


def wm(word, token):
    """Chain-position match: exact token or a standalone template-expression
    wildcard, which can evaluate to any single word."""
    return word == token or word == WILD


def gh_like(word):
    return word == "gh" or word.endswith("/gh") or word == WILD


def curl_like(word):
    return word == "curl" or word.endswith("/curl")


def method_and_fields(args):
    """gh api method determination: explicit -X/--method wins; otherwise any
    field/input flag implies POST. Returns (explicit_method, field_present)."""
    explicit = None
    field = False
    for k, w in enumerate(args):
        if w in ("-X", "--method") and k + 1 < len(args):
            explicit = args[k + 1].upper()
        elif w.startswith("--method="):
            explicit = w[len("--method="):].upper()
        elif w.startswith("-X") and len(w) > 2:
            explicit = w[2:].upper()
        elif w in FIELD_FLAGS or w.startswith("--field=") or w.startswith("--raw-field="):
            field = True
        elif w.startswith("-f") and len(w) > 2:
            # pflag glued shorthand (-fname=value)
            field = True
    return explicit, field


def extract_substitutions(body):
    """Unquoted heredoc bodies are NOT inert data in bash: the shell performs
    command substitution inside them, so $(...) and `...` spans really execute
    even when the body feeds a pure-data command like cat. Quoting is not
    special inside heredoc bodies, so extraction is a balanced-paren/backtick
    scan — over-extraction is the safe direction under containment."""
    spans = []
    i = 0
    n = len(body)
    while i < n:
        if body[i] == "$" and i + 1 < n and body[i + 1] == "(":
            depth_p = 1
            j = i + 2
            while j < n and depth_p > 0:
                if body[j] == "(":
                    depth_p += 1
                elif body[j] == ")":
                    depth_p -= 1
                j += 1
            spans.append(body[i + 2:j - 1] if depth_p == 0 else body[i + 2:])
            i = j
        elif body[i] == "`":
            j = body.find("`", i + 1)
            if j == -1:
                spans.append(body[i + 1:])
                break
            spans.append(body[i + 1:j])
            i = j + 1
        else:
            i += 1
    return spans


def scan_text(text, depth=0):
    if depth > 4:
        return
    for words, bodies in segments(lex_tokens(text)):
        argv = list(words)
        while argv and ASSIGN.match(argv[0]):
            argv.pop(0)
        # Transparent wrapper stripping: a wrapper in command position does
        # not change what the inner command does. Only the plain forms are
        # transparent — flag-carrying wrappers (`env -i`, `sudo -u`) are the
        # documented runtime-argv residual.
        while argv and argv[0] in TRANSPARENT_WRAPPERS:
            argv.pop(0)
            if argv and argv[0] in TRANSPARENT_WRAPPERS:
                continue
            while argv and ASSIGN.match(argv[0]):
                argv.pop(0)
            break
        if not argv:
            continue

        a0 = argv[0]

        # Nested-shell recursion: bash/sh carrying `-c <word>` and eval with
        # a single payload word re-parse their payload as shell. Scanning it
        # recursively closes the plausible nested shapes; deeper composition
        # is the documented runtime-construction residual.
        if a0 in ("bash", "sh") or a0.endswith("/bash") or a0.endswith("/sh"):
            for k, w in enumerate(argv[1:], 1):
                if w == "-c" and k + 1 < len(argv):
                    scan_text(argv[k + 1], depth + 1)
                    break
            for _kind, body in bodies:
                scan_text(body, depth + 1)
            # A bare bash/sh segment is itself a shell consumer — its heredoc
            # bodies were scanned above; nothing further matches below.
        if a0 == "eval" and len(argv) > 1:
            scan_text(" ".join(argv[1:]), depth + 1)

        # Unquoted heredoc bodies undergo command substitution regardless of
        # the command they feed — scan substitution spans recursively. The
        # whole-body scan for bash/sh segments above already covers those.
        if not (a0 in ("bash", "sh") or a0.endswith("/bash") or a0.endswith("/sh")):
            for body_kind, body in bodies:
                if body_kind == "heredoc_body_u":
                    for span in extract_substitutions(body):
                        scan_text(span, depth + 1)

        # --- Forbidden shape 1: bot-PR creation ---
        if (
            len(argv) >= 3
            and gh_like(argv[0])
            and wm(argv[1], "pr")
            and wm(argv[2], "create")
        ):
            violations.add("pr-create")

        # --- Forbidden shape 2: POST-shaped gh api to sensitive endpoints ---
        if len(argv) >= 2 and gh_like(argv[0]) and wm(argv[1], "api"):
            rest = argv[2:]
            explicit, field = method_and_fields(rest)
            post = explicit == "POST" or (explicit is None and field)
            if post:
                for w in rest:
                    if "check-runs" in w:
                        violations.add("api-checkruns-post")
                    if "/statuses/" in w:
                        violations.add("api-statuses-post")
                    if w.endswith("/pulls") or w == "pulls":
                        violations.add("api-pulls-post")
            # The graphql endpoint is POST-only and reaches the same object
            # graph: mutation { createCheckRun / createPullRequest / ... }.
            # Operation documents are static in graphql — the mutation keyword
            # cannot hide behind variables — so its presence in any argument
            # word is an exact signal. Read-only queries stay green.
            if any(w == "graphql" for w in rest):
                for w in rest:
                    if re.search(r"(^|[^A-Za-z_])mutation([^A-Za-z_]|$)", w):
                        violations.add("api-graphql-mutation")
                        break

        # --- Forbidden shape 3: curl POST to the same API surface ---
        if curl_like(argv[0]):
            rest = argv[1:]
            explicit = None
            data = False
            for k, w in enumerate(rest):
                if w in ("-X", "--request") and k + 1 < len(rest):
                    explicit = rest[k + 1].upper()
                elif w.startswith("-X") and len(w) > 2:
                    explicit = w[2:].upper()
                elif w in CURL_DATA_FLAGS or w.startswith("--data"):
                    data = True
            post = explicit == "POST" or (explicit is None and data)
            if post:
                for w in rest:
                    if "api.github.com" not in w:
                        continue
                    if "check-runs" in w or "/statuses/" in w or w.endswith("/pulls"):
                        violations.add("curl-post")


for text in texts:
    scan_text(text)

for kind in sorted(violations):
    sys.stdout.write("violation:%s\n" % kind)

PYSCAN
}

# --- Scan workflows ---

failures=0
checked=0
skipped=0

for file in "$WORKFLOW_DIR"/*.yml "$WORKFLOW_DIR"/*.yaml; do
  [[ -f "$file" ]] || continue

  scan_rc=0
  scan_out=$(scan_workflow_yaml "$file") || scan_rc=$?
  if [[ "$scan_rc" -eq 2 ]]; then
    echo "FAIL: PyYAML is required to parse workflow YAML (python3 -c 'import yaml' failed)" >&2
    exit 1
  fi
  if [[ "$scan_rc" -ne 0 ]]; then
    printf 'FAIL: %s could not be parsed as workflow YAML — cannot classify inline capability\n' "$(sanitize_log "$file")"
    failures=$((failures + 1))
    checked=$((checked + 1))
    continue
  fi

  checked=$((checked + 1))

  if [[ -z "$scan_out" ]]; then
    continue
  fi

  # Violations found — check the content-pinned exemption table.
  base="$(basename "$file")"
  file_sha="$(sha256sum "$file" | cut -d' ' -f1)"
  exempted=0
  pin_mismatch=0
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ -z "${line//[[:space:]]/}" ]] && continue
    entry_sha=""
    entry_base=""
    read -r entry_sha entry_base _ <<< "$line"
    if [[ "$entry_base" == "$base" ]]; then
      if [[ "$entry_sha" == "$file_sha" ]]; then
        exempted=1
      else
        pin_mismatch=1
      fi
    fi
  done <<< "$EXEMPTIONS"

  if [[ "$exempted" -eq 1 ]]; then
    skipped=$((skipped + 1))
    printf 'skip: %s (content-pinned exemption — capabilities present but sanctioned, see lint header)\n' "$(sanitize_log "$file")"
    continue
  fi

  while IFS= read -r vline; do
    [[ -z "$vline" ]] && continue
    kind="${vline#violation:}"
    case "$kind" in
      pr-create)
        printf 'FAIL: %s creates PRs inline — bot-PR creation is contained to the bot-pr-with-synthetic-checks composite action\n' "$(sanitize_log "$file")" ;;
      api-pulls-post)
        printf 'FAIL: %s POSTs to the /pulls endpoint inline — bot-PR creation is contained to the composite action\n' "$(sanitize_log "$file")" ;;
      api-checkruns-post)
        printf 'FAIL: %s POSTs check-runs inline — synthetic check fabrication capability is contained to pinned machinery\n' "$(sanitize_log "$file")" ;;
      api-statuses-post)
        printf 'FAIL: %s POSTs commit statuses inline — synthetic status fabrication capability is contained to pinned machinery\n' "$(sanitize_log "$file")" ;;
      curl-post)
        printf 'FAIL: %s POSTs to the GitHub checks/pulls API via curl inline — fabrication capability is contained to pinned machinery\n' "$(sanitize_log "$file")" ;;
      api-graphql-mutation)
        printf 'FAIL: %s carries a graphql mutation inline — mutations reach createCheckRun/createPullRequest through the same object graph; fabrication capability is contained to pinned machinery\n' "$(sanitize_log "$file")" ;;
      *)
        printf 'FAIL: %s has unclassified inline capability (%s)\n' "$(sanitize_log "$file")" "$(sanitize_log "$kind")" ;;
    esac
    failures=$((failures + 1))
  done <<< "$scan_out"

  if [[ "$pin_mismatch" -eq 1 ]]; then
    printf 'FAIL: %s is named in the exemption table but its content diverges from the pin — the exemption does not transfer to edited content; re-review the exemption and update the pin deliberately\n' "$(sanitize_log "$file")"
    failures=$((failures + 1))
  fi
done

echo "---"

if [[ "$failures" -gt 0 ]]; then
  echo ""
  echo "$failures violation(s) across $checked workflow(s)."
  echo "Bot-PR creation and synthetic check fabrication are contained to the"
  echo "byte-pinned composite action .github/actions/bot-pr-with-synthetic-checks."
  echo "Use it, or seek a content-pinned exemption with an audit reference (#14007)."
  echo "Ref: #826, #1468, #12885 round-4"
  exit 1
fi

echo "All $checked workflow(s) clean of inline creation/fabrication capability."
if [[ "$skipped" -gt 0 ]]; then
  echo "($skipped workflow(s) skipped via content-pinned exemptions)"
fi
exit 0
