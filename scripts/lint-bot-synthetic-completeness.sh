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
# body capture, and command segmentation. Detection scans EVERY position in
# each segment for the forbidden chains (round-5: command-position-only
# anchoring was unsound — `if gh pr create ...; then`, function bodies,
# backticks, and wrapper paths all execute away from the segment head).
# The tradeoff is deliberate over-detection: echoing the literal chain
# byte-for-byte fails closed even though echo never executes its arguments —
# the alternative is the enumeration game the containment model exists to
# avoid. Command substitution spans ($(...) and `...`) are scanned
# recursively out of the command text — exactly the bytes the lexer proves
# are NOT quoted-heredoc bodies, which are inert — and nested
# `bash/sh` flag-cluster payloads (-c/-lc/-ec) plus single-word eval payloads
# recurse depth-capped. gh's global flags are skipped before and between
# subcommands (`gh --repo o/r pr create` parses). A standalone ${{ }}
# template expression word is a wildcard that can fill any single chain
# position — over-detection is always the safe direction under containment.
#
# THE CONTAINMENT BOUNDARY IS SHELL RUN-BLOCK TEXT ONLY (round-4 security
# review, finding 2 — architectural, honest rather than fixed): this lint
# cannot see capability exercised through
#   - `uses:` actions — actions/github-script carries a pre-authenticated
#     octokit client whose `with: script:` is JavaScript, and any pinned or
#     LOCAL composite action (`.github/actions/**`) can contain the very run
#     blocks this lint forbids in workflows — a PR can add caller and shadow
#     action in one change
#   - checked-in shell libraries and wrappers (scripts/lib/bearer-curl.sh is
#     the canonical credentialed HTTP abstraction — bc_curl reaches the same
#     API surface through a function name the scan does not know)
#   - embedded-language payloads (python3 -c, node -e, perl -e)
#   - curl --config FILE forms whose target URL lives in the file rather
#     than argv or a scannable stdin heredoc
# The control for those layers is NOT textual: it is CODEOWNERS review of
# .github/workflows/ and .github/actions/, the pinned-actions hygiene lint,
# and the ruleset/token architecture. Follow-up: #14018. The lint's threat
# model is mistakes and careless
# automation generating plausible shell shapes — it is a guardrail layer,
# not a security boundary, and the same PR can edit this lint.
#
# Further documented residuals:
#   - template expressions expanding to MULTIPLE shell words, or glued into
#     a larger word (g${{...}}h), carry tokens invisibly — no expression
#     evaluator exists in the scan. A wildcard in COMMAND position (e.g.
#     `${{ format('{0}rl','cu') }}` resolving to curl/bash) is the same
#     layer: the scan cannot distinguish command-position from argument-
#     position wildcards without separator-aware position tracking, and
#     treating all wildcards as command tokens false-reds the corpus
#     structurally (round-5 correctness P2, adjudicated as residual)
#   - brace expansion (`gh pr {,create}`) and pathname expansion (`[g]h`)
#     are not expanded — visible adversarial craft in review
#   - runtime argv construction (xargs, `env -S`, shell aliases,
#     printf-into-eval pipelines) is not modeled
#   - expansion indirection: tokens hidden behind $VAR or $(...) results
#   - heredoc bodies are scanned only when the segment command resolves to
#     bash/sh lexically; piped-to-shell and indirect feeds are not
#   - curl routing decoupling: --connect-to/--resolve plus Host-header or a
#     direct-IP URL can route an innocuous-looking literal URL to the real
#     api.github.com surface (round-5 correctness P2). Architectural —
#     textual URL matching cannot model HTTP routing authority.
#   - interactive-shell-only evaluated strings (PROMPT_COMMAND, shell rc
#     files) require `bash -i`; noninteractive workflow shells do not source
#     them. trap/eval/bash -c ARE scanned recursively.
#   - the composite accepts any ancestor of live main as its base (behind is
#     not a violation — the checkout/remote race would otherwise be
#     intolerable); a STALE main-line checkout therefore passes containment.
#     Accepted consciously: staleness bounds which scanner/composite vintage
#     runs, but the bytes that run are still the caller's own workflow ref,
#     and closing it requires pinning a freshness window the API cannot
#     attest.
#
# Refs: #826, #1468, #3543, #3548, #12885 round-4/round-5

WORKFLOW_DIR="${WORKFLOW_DIR:-.github/workflows}"

# --- Content-pinned exemptions ---
# Format per line: <sha256-of-file-bytes>  <basename>  # audit reference
# EXEMPTIONS_OVERRIDE replaces the table (test fixtures only — in CI the
# table is embedded here and a PR editing it is review-visible).
read -r -d '' EMBEDDED_EXEMPTIONS <<'EXEMPTION_TABLE' || true
8c10e3079015ea4a621a5b52ccbceb79208293e4d39f8cb21168d0b42b143193  cla-evidence-timestamp.yml  # creates PRs targeting the unprotected cla-signatures branch, merged directly not through auto-merge — synthetic invariant inapplicable. Audit: #14007, #13199 P6 (#14284, Build manifest fail-closed only), #13779 (sibling SHA-512 chain-anchor.json)
e7637436da00ca5c146ed9fdafe1e83e96dbc9ab317f5af563a01869c33c3ad8  fix-constraints-stage-b.yml  # creates draft PRs as recovery artifacts for human pickup; human interaction re-triggers real CI. Audit: #14007
52521799befcf3d2aeb6ae3571bd5f6fd6cbad43d3b5e9d999a755ec390e913c  merge-queue-cla-synthetics.yml  # re-posts VERIFIED cla-check/cla-evidence results onto merge-queue candidates (success or failure) — the merge_group event cannot re-run the PR-head verification, and the composite creates PRs rather than re-reporting on group shas. Audit: #5780, #9454
026c0b9c7e541106d4edcbe2e75366117ae6868a8ab8a4e06562540d840b6e3a  scheduled-provider-skills-sync.yml  # opens human-reviewed provider-lockfile bump PRs under the soleur-infra App token (real CI runs, never posts synthetic check-runs, never arms auto-merge). Audit: #14052, #14066, #14094, ADR-347
EXEMPTION_TABLE
# The override exists for test fixtures only. In CI it must be inert: a caller
# controlling the workflow environment could otherwise replace the exemption
# table wholesale and green any content (round-5 security finding 5). The CI
# invocation does not scrub the environment, so refuse here — the embedded
# table is the only table a GitHub Actions run may use.
if [[ -n "${EXEMPTIONS_OVERRIDE:-}" && "${GITHUB_ACTIONS:-}" == "true" ]]; then
  echo "FAIL: EXEMPTIONS_OVERRIDE is set in a GitHub Actions run — the override is test-only; the embedded exemption table is authoritative in CI" >&2
  exit 1
fi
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


def strip_expressions(r):
    """Replace each ${{ ... }} expression with the WILD sentinel in one linear
    pass. The regex form is quadratic on repeated unclosed openings (CPython
    rescans the tail from each opening — 40k openings of 120 KB input measured
    >15 s, against up to 2 MB of accepted run text), and lazy text matching
    does not know expression string literals: }} inside a quoted expression
    string is not the closer. Unclosed input degrades to WILD-to-end-of-text,
    the fail-closed direction."""
    out = []
    i = 0
    n = len(r)
    while i < n:
        if r.startswith("${{", i):
            j = i + 3
            in_str = None
            closed = False
            while j < n:
                ch = r[j]
                if in_str is not None:
                    if ch == in_str:
                        in_str = None
                elif ch in ("'", '"'):
                    in_str = ch
                elif r.startswith("}}", j):
                    closed = True
                    break
                j += 1
            out.append(WILD)
            if closed:
                i = j + 2
            else:
                break
        else:
            out.append(r[i])
            i += 1
    return "".join(out)


texts = [strip_expressions(r) for r in runs]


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
    body_spans = []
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
            body_start = pos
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
            # Record the exact byte span so the substitution scan can mask
            # heredoc bodies out of the main text: a QUOTED body is inert data
            # (no expansion whatsoever), and an unquoted body is scanned
            # through its own per-body path — either way its bytes must not
            # also be scanned as if they were command text.
            body_spans.append((body_start, pos, h["quoted"]))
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
    return tokens, body_spans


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
    # WILD is deliberately NOT a curl token: template expressions are ubiquitous
    # in workflow shell arguments, and anywhere-in-segment scanning cannot tell
    # a command-position wildcard from an argument-position one — treating every
    # wildcard as curl false-reds the corpus structurally. The command-position
    # template wildcard is documented adversarial craft alongside multiword
    # template expansion (round-5 correctness P2, adjudicated as residual).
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


def extract_substitutions(body, quote_aware=False):
    """Extract $(...) and `...` command-substitution spans. With quote_aware,
    single-quoted regions are skipped (substitution never executes inside them)
    and double-quote state is tracked — an apostrophe inside double quotes is
    literal text, NOT a quote toggle, and vice versa (round-5 correctness P1).
    The paren balancing inside a substitution is always shell-aware in both
    modes: substitution content is parsed as shell wherever the substitution
    executes, so a quoted ')' does not close the span."""
    spans = []
    i = 0
    n = len(body)
    in_sq = False
    in_dq = False
    while i < n:
        ch = body[i]
        if quote_aware and ch == "\\":
            i += 2
            continue
        if quote_aware and ch == "'" and not in_dq:
            in_sq = not in_sq
            i += 1
            continue
        if quote_aware and ch == '"' and not in_sq:
            in_dq = not in_dq
            i += 1
            continue
        if in_sq:
            i += 1
            continue
        if ch == "$" and i + 1 < n and body[i + 1] == "(":
            depth_p = 1
            j = i + 2
            sq2 = False
            dq2 = False
            while j < n and depth_p > 0:
                cj = body[j]
                if cj == "\\" and not sq2:
                    j += 2
                    continue
                if cj == "'" and not dq2:
                    sq2 = not sq2
                    j += 1
                    continue
                if cj == '"' and not sq2:
                    dq2 = not dq2
                    j += 1
                    continue
                if sq2 or dq2:
                    j += 1
                    continue
                if cj == "(":
                    depth_p += 1
                elif cj == ")":
                    depth_p -= 1
                j += 1
            spans.append(body[i + 2:j - 1] if depth_p == 0 else body[i + 2:])
            i = j
        elif ch == "`":
            j = body.find("`", i + 1)
            if j == -1:
                spans.append(body[i + 1:])
                break
            spans.append(body[i + 1:j])
            i = j + 1
        else:
            i += 1
    return spans


GH_VALUE_FLAGS = {"--repo", "-R", "--hostname"}
C_CLUSTER = re.compile(r"^-[a-zA-Z]*c$|^-[a-zA-Z]*c[a-zA-Z]*$")
QUERY_STATIC = re.compile(r"^\s*(query\b|\{)")
MUTATION_RE = re.compile(r"(^|[^A-Za-z_])mutation([^A-Za-z_]|$)")


def shell_like(word):
    # No WILD — same argument-position explosion as curl_like (see above).
    return (word in ("bash", "sh") or word.endswith("/bash") or word.endswith("/sh"))


def skip_gh_flags(words, i):
    """gh accepts global flags before and between subcommands (gh --repo o/r
    pr create, gh pr --repo o/r create). Value-taking global flags skip their
    value; unknown flags skip one token. Over-skipping is the safe direction:
    a missed chain would be a containment hole, an extra match only reds."""
    while i < len(words):
        w = words[i]
        if w in GH_VALUE_FLAGS:
            i += 2
        elif w.startswith("--repo=") or w.startswith("--hostname="):
            i += 1
        elif w.startswith("-R") and len(w) > 2:
            i += 1
        elif w.startswith("-") and w != "-":
            i += 1
        else:
            break
    return i


def scan_chain(words, bodies=()):
    """Anywhere-in-segment forbidden-chain detection. Command-position-only
    matching is unsound for containment: shell compound commands (if/while/
    until/function bodies), backticks, and wrapper forms all place the
    invocation away from the segment head while still executing it.
    Over-detection is the fail-closed direction — echoing the literal chain
    is rare and legitimately suspicious in this corpus."""
    n = len(words)
    for i in range(n):
        w = words[i]

        # --- Forbidden shape 1: bot-PR creation ---
        if gh_like(w):
            j = skip_gh_flags(words, i + 1)
            if j < n and wm(words[j], "pr"):
                k = skip_gh_flags(words, j + 1)
                if k < n and wm(words[k], "create"):
                    violations.add("pr-create")
            if j < n and wm(words[j], "api"):
                scan_api_tail(words[j + 1:])

        # --- Forbidden shape 3: curl POST to the same API surface ---
        if curl_like(w):
            scan_curl_tail(words[i + 1:], bodies)


GH_API_VALUE_LONG = {"--method", "--raw-field", "--field", "--input", "--header",
                     "--jq", "--template", "--cache", "--hostname", "--preview"}
GH_API_BOOL_LONG = {"--include", "--paginate", "--slurp", "--verbose", "--silent",
                    "--allow-escape-sequences"}
# pflag shorthand arity: i/v boolean; X/f/F/H/q value-taking (the cluster
# remainder or the next argument). Unknown shorthand chars are treated as
# boolean — the wrong direction consumes a positional endpoint as a flag
# value and misses detection, while treating them as boolean only risks a
# false-red on the flag's value, which is the safe direction.
GH_SHORT_BOOL = set("iv")
GH_SHORT_VALUE = set("XfFHqpt")


def parse_cli_args(args, long_value, long_bool, short_bool, short_value):
    """Small pflag-style parser shared by the gh and curl tails. Returns
    (positionals, pairs) where pairs is a list of (flag, value-or-None) in
    occurrence order, long flags canonicalized with their dashes stripped."""
    positionals = []
    pairs = []
    k = 0
    n = len(args)
    while k < n:
        w = args[k]
        if w == "--":
            positionals.extend(args[k + 1:])
            break
        if w.startswith("--") and len(w) > 2:
            if "=" in w:
                name, val = w[2:].split("=", 1)
                pairs.append(("--" + name, val))
            elif w in long_value:
                if k + 1 < n:
                    pairs.append((w, args[k + 1]))
                    k += 1
                else:
                    pairs.append((w, None))
            elif w in long_bool:
                pairs.append((w, None))
            else:
                pairs.append((w, None))
            k += 1
            continue
        if w.startswith("-") and len(w) > 1 and w != "-":
            cluster = w[1:]
            ci = 0
            while ci < len(cluster):
                c = cluster[ci]
                if c in short_bool:
                    pairs.append(("-" + c, None))
                    ci += 1
                    continue
                if c in short_value:
                    rest_of = cluster[ci + 1:]
                    if rest_of.startswith("="):
                        rest_of = rest_of[1:]
                    if rest_of:
                        pairs.append(("-" + c, rest_of))
                    elif k + 1 < n:
                        pairs.append(("-" + c, args[k + 1]))
                        k += 1
                    else:
                        pairs.append(("-" + c, None))
                    ci = len(cluster)
                    continue
                # unknown shorthand: boolean assumption, safe direction
                pairs.append(("-" + c, None))
                ci += 1
            k += 1
            continue
        positionals.append(w)
        k += 1
    return positionals, pairs


def strip_query(word):
    """Endpoint comparison is path semantics: the query string does not change
    the route (probe-verified: /pulls?per_page=1 reaches the pulls route)."""
    for sep in ("?", "#"):
        cut = word.find(sep)
        if cut != -1:
            word = word[:cut]
    return word


def scan_api_tail(rest):
    positionals, pairs = parse_cli_args(
        rest, GH_API_VALUE_LONG, GH_API_BOOL_LONG, GH_SHORT_BOOL, GH_SHORT_VALUE)
    explicit = None
    field = False
    input_body = False
    for flag, val in pairs:
        if flag in ("-X", "--method"):
            if val:
                explicit = val.upper()
        elif flag in ("-f", "-F", "--raw-field", "--field"):
            field = True
        elif flag == "--input":
            input_body = True
    post = explicit == "POST" or (explicit is None and (field or input_body))
    endpoint = strip_query(positionals[0]) if positionals else ""
    # gh api accepts absolute URLs verbatim — https://api.github.com/graphql
    # must normalize to the same route logic as the relative form, and any
    # absolute URL whose host is not statically api.github.com is opaque
    # (round-5 security P1: the exact-match graphql gate missed absolute forms).
    if endpoint.lower().startswith("https://api.github.com/"):
        endpoint = endpoint[len("https://api.github.com/"):]
    elif endpoint.lower().startswith("http://") or endpoint.lower().startswith("https://"):
        if post or endpoint:
            violations.add("api-endpoint-opaque")
        return
    if endpoint == WILD:
        # The endpoint position is a template wildcard — the target is not
        # statically knowable, so POST-shaped intent cannot be excluded.
        violations.add("api-endpoint-opaque")
    elif post:
        el = endpoint.lower()
        if "check-runs" in el:
            violations.add("api-checkruns-post")
        if "/statuses/" in el:
            violations.add("api-statuses-post")
        if el.endswith("/pulls") or el == "pulls":
            violations.add("api-pulls-post")
    # The graphql endpoint is POST-only and reaches the same object graph:
    # mutation { createCheckRun / createPullRequest / ... }. A statically
    # visible read-only query (inline -f query= value starting with the query
    # keyword or a selection brace, free of the mutation keyword and template
    # wildcards) stays green; EVERY other shape fails closed — --input files,
    # @- stdin indirection, piped stdin, missing or non-static query text —
    # because the operation document is then opaque to the scan.
    if endpoint == "graphql" or any(w == "graphql" for w in positionals):
        if input_body:
            violations.add("api-graphql-opaque")
            return
        query_vals = []
        for flag, val in pairs:
            if flag in ("-f", "-F", "--raw-field", "--field") and val is not None:
                if val.startswith("query="):
                    query_vals.append(val[len("query="):])
        if not query_vals:
            violations.add("api-graphql-opaque")
            return
        for qv in query_vals:
            # Redundant with the QUERY_STATIC provability check below (an @-file value
            # never matches the static prefix) — kept as independent defense-in-depth so
            # indirection fails closed even if the provability check is weakened.
            if qv.startswith("@") or qv == WILD or WILD in qv:
                # @-/@file indirection: the document lives outside the scanned
                # bytes (stdin or a file) — opaque.
                violations.add("api-graphql-opaque")
                return
            if MUTATION_RE.search(qv):
                violations.add("api-graphql-mutation")
                return
        provable = any(QUERY_STATIC.match(qv) for qv in query_vals)
        if not provable:
            violations.add("api-graphql-opaque")


# Curl option arity scraped from `curl --help all` (round-5 correctness P1):
# an incomplete table inverts the unknown-as-boolean safety assumption — a real
# value-taking option treated as boolean leaves its value to be consumed as the
# positional endpoint or swallows the endpoint as data. Keep this table complete
# when curl versions bump; the unknown-as-boolean fallback is then truly safe.
CURL_VALUE_LONG = {
    "--abstract-unix-socket", "--alt-svc", "--aws-sigv4", "--cacert",
    "--capath", "--cert", "--cert-type", "--ciphers",
    "--config", "--connect-timeout", "--connect-to", "--continue-at",
    "--cookie", "--cookie-jar", "--create-file-mode", "--crlfile",
    "--curves", "--data", "--data-ascii", "--data-binary",
    "--data-raw", "--data-urlencode", "--delegation", "--dns-interface",
    "--dns-ipv4-addr", "--dns-ipv6-addr", "--dns-servers", "--doh-url",
    "--dump-header", "--ech", "--egd-file", "--engine",
    "--etag-compare", "--etag-save", "--expect100-timeout", "--form",
    "--form-string", "--ftp-account", "--ftp-alternative-to-user", "--ftp-method",
    "--ftp-port", "--ftp-ssl-ccc-mode", "--happy-eyeballs-timeout-ms", "--haproxy-clientip",
    "--header", "--help", "--hostpubmd5", "--hostpubsha256",
    "--hsts", "--interface", "--ip-tos", "--ipfs-gateway",
    "--json", "--keepalive-cnt", "--keepalive-time", "--key",
    "--key-type", "--knownhosts", "--krb", "--libcurl",
    "--limit-rate", "--local-port", "--login-options", "--mail-auth",
    "--mail-from", "--mail-rcpt", "--max-filesize", "--max-redirs",
    "--max-time", "--netrc-file", "--noproxy", "--oauth2-bearer",
    "--output", "--output-dir", "--parallel-max", "--parallel-max-host",
    "--pass", "--pinnedpubkey", "--preproxy", "--proto",
    "--proto-default", "--proto-redir", "--proxy", "--proxy-cacert",
    "--proxy-capath", "--proxy-cert", "--proxy-cert-type", "--proxy-ciphers",
    "--proxy-crlfile", "--proxy-header", "--proxy-key", "--proxy-key-type",
    "--proxy-pass", "--proxy-pinnedpubkey", "--proxy-service-name", "--proxy-tls13-ciphers",
    "--proxy-tlsauthtype", "--proxy-tlspassword", "--proxy-tlsuser", "--proxy-user",
    "--pubkey", "--quote", "--random-file", "--range",
    "--rate", "--referer", "--request", "--request-target",
    "--resolve", "--retry", "--retry-delay", "--retry-max-time",
    "--sasl-authzid", "--service-name", "--sigalgs", "--socks4",
    "--socks4a", "--socks5", "--socks5-gssapi-service", "--socks5-hostname",
    "--speed-limit", "--speed-time", "--ssl-sessions", "--stderr",
    "--telnet-option", "--tftp-blksize", "--time-cond", "--tls-max",
    "--tls13-ciphers", "--tlsauthtype", "--tlspassword", "--tlsuser",
    "--trace", "--trace-ascii", "--trace-config", "--unix-socket",
    "--upload-file", "--upload-flags", "--url", "--url-query",
    "--user", "--user-agent", "--variable", "--vlan-priority",
    "--write-out"
}
CURL_BOOL_LONG = {
    "--anyauth", "--append", "--basic", "--ca-native",
    "--cert-status", "--compressed", "--compressed-ssh", "--create-dirs",
    "--crlf", "--digest", "--disable", "--disable-eprt",
    "--disable-epsv", "--disallow-username-in-url", "--doh-cert-status", "--doh-insecure",
    "--dump-ca-embed", "--fail", "--fail-early", "--fail-with-body",
    "--false-start", "--follow", "--form-escape", "--ftp-create-dirs",
    "--ftp-pasv", "--ftp-pret", "--ftp-skip-pasv-ip", "--ftp-ssl-ccc",
    "--ftp-ssl-control", "--get", "--globoff", "--haproxy-protocol",
    "--head", "--http2", "--http2-prior-knowledge", "--http3",
    "--http3-only", "--ignore-content-length", "--insecure", "--junk-session-cookies",
    "--list-only", "--location", "--location-trusted", "--mail-rcpt-allowfails",
    "--manual", "--metalink", "--mptcp", "--negotiate",
    "--netrc", "--netrc-optional", "--no-alpn", "--no-buffer",
    "--no-clobber", "--no-keepalive", "--no-npn", "--no-progress-meter",
    "--no-sessionid", "--ntlm", "--ntlm-wb", "--out-null",
    "--parallel", "--parallel-immediate", "--path-as-is", "--post301",
    "--post302", "--post303", "--proxy-anyauth", "--proxy-basic",
    "--proxy-ca-native", "--proxy-digest", "--proxy-http2", "--proxy-http3",
    "--proxy-insecure", "--proxy-negotiate", "--proxy-ntlm", "--proxy-ssl-allow-beast",
    "--proxy-ssl-auto-client-cert", "--proxy-tlsv1", "--proxytunnel", "--raw",
    "--remote-header-name", "--remote-name", "--remote-name-all", "--remote-time",
    "--remove-on-error", "--retry-all-errors", "--retry-connrefused", "--sasl-ir",
    "--show-error", "--show-headers", "--silent", "--skip-existing",
    "--socks5-basic", "--socks5-gssapi", "--socks5-gssapi-nec", "--ssl",
    "--ssl-allow-beast", "--ssl-auto-client-cert", "--ssl-no-revoke", "--ssl-reqd",
    "--ssl-revoke-best-effort", "--styled-output", "--suppress-connect-headers", "--tcp-fastopen",
    "--tcp-nodelay", "--tftp-no-options", "--tls-earlydata", "--tr-encoding",
    "--trace-ids", "--trace-time", "--use-ascii", "--verbose",
    "--version", "--xattr"
}
CURL_SHORT_BOOL = set("BGIJLMNORSVZafgijklnpqsv")
CURL_SHORT_VALUE = set("ACDEFHKPQTUXYbcdehmortuwxyz")


def scan_curl_tail(rest, bodies=()):
    positionals, pairs = parse_cli_args(
        rest, CURL_VALUE_LONG, CURL_BOOL_LONG, CURL_SHORT_BOOL, CURL_SHORT_VALUE)
    explicit = None
    data = False
    config = False
    url_vals = []
    for flag, val in pairs:
        if flag in ("-X", "--request"):
            if val:
                explicit = val.upper()
        elif flag in ("-d", "-F", "-T", "--data", "--data-raw", "--data-binary",
                      "--data-ascii", "--data-urlencode", "--json", "--form",
                      "--form-string", "--upload-file"):
            data = True
        elif flag in ("-K", "--config"):
            config = True
        elif flag == "--url" and val is not None:
            url_vals.append(val)
    post = explicit == "POST" or (explicit is None and data)
    sensitive = ("check-runs", "/statuses/", "/pulls", "/graphql")
    candidates = [strip_query(w) for w in positionals + url_vals]

    def sensitive_hit(word):
        wl = word.lower()
        if "api.github.com" not in wl:
            return None
        for s in sensitive:
            if s in wl:
                return s
        return None

    if config:
        # Config-driven curl carries method/data in the config rather than
        # argv. The corpus's canonical credential-hygiene pattern (ADR-280)
        # feeds that config on stdin — usually a heredoc the scan can read —
        # while the URL stays on argv. Rule: red when a sensitive endpoint is
        # visible in the arguments, or when the feeding heredoc body itself
        # targets the sensitive surface. A config carried in a FILE (or a
        # piped/composed stdin) with the URL inside it is invisible — the
        # documented config-file residual alongside embedded-language payloads.
        for w in candidates:
            if sensitive_hit(w):
                violations.add("curl-post")
                return
        for _kind, body in bodies:
            bl = body.lower()
            if "api.github.com" in bl and any(s in bl for s in sensitive):
                violations.add("curl-post")
                return
        return
    if not post:
        return
    # Shell parameter expansion (${VAR}) never reaches curl as a literal brace —
    # strip it before the glob test or every templated URL false-reds (the corpus
    # credential pattern interpolates host/project into URLs). A bare { or [ that
    # ISN'T expansion output is curl globbing syntax.
    def glob_bytes(word):
        stripped = re.sub(r"\$\{[^}]*\}", "", word)
        return "{" in stripped or "[" in stripped
    globbed = any(glob_bytes(w) for w in candidates)
    # Arity-correct: only a parsed -g/--globoff flag counts — a "-g" byte string
    # sitting in some other flag's VALUE never reaches curl as a flag and must
    # not disarm the fail-closed check.
    globbing_off = any(f in ("-g", "--globoff") for f, _v in pairs)
    for w in candidates:
        hit = sensitive_hit(w)
        if hit:
            violations.add("curl-post")
            return
        if globbed and not globbing_off:
            # curl URL globbing ([x-y] ranges, {a,b} alternation) rewrites the
            # route bytes at runtime — the literal endpoint test above cannot
            # see check-run[s-s] for what it is. A globbed POST URL is not
            # statically attributable; fail closed (round-5 correctness P2).
            violations.add("curl-globbed-url")
            return
        if w == WILD or (w != WILD and WILD in w):
            # The URL position is template-wildcarded — the target is not
            # statically knowable, POST-shaped intent cannot be excluded.
            violations.add("curl-endpoint-opaque")
            return


def scan_text(text, depth=0):
    if depth > 4:
        # A finite recursion budget is reasonable, but exhausting it must fail
        # closed: nesting deeper than the budget really executes, so silent
        # return is a false-skip. Loud and distinct rather than a chain kind.
        violations.add("recursion-budget-exhausted")
        return
    # Command substitution executes regardless of where it sits in the
    # command text (arguments, assignments, inside double quotes), so scan
    # substitution spans recursively before the segment analysis. The exact
    # heredoc body spans are masked out first: a quoted-delimiter body is
    # inert data (no expansion at all — scanning it would false-red the
    # corpus's script-generating heredocs), and an unquoted body is scanned
    # through its own per-body path below. Single-quoted regions are inert
    # and skipped; over-extraction elsewhere is the safe direction.
    toks, body_spans = lex_tokens(text)
    if body_spans:
        masked = list(text)
        for span_start, span_end, _quoted in body_spans:
            for ci in range(span_start, min(span_end, len(masked))):
                if masked[ci] != "\n":
                    masked[ci] = " "
        masked = "".join(masked)
    else:
        masked = text
    for span in extract_substitutions(masked, quote_aware=True):
        scan_text(span, depth + 1)
    for words, bodies in segments(toks):
        # Nested-shell recursion: bash/sh carrying a -c-style flag cluster
        # (-c, -lc, -ec, ...) re-parse the following word as shell, and eval
        # joins its payload. Scanning recursively closes the plausible nested
        # shapes; deeper composition is the documented runtime residual.
        for i, w in enumerate(words):
            if shell_like(w):
                # Bash/sh value-taking options consume the NEXT word: without the
                # arity the scan stops at the value, and a later -c executes
                # unscanned (`bash -o posix -c '...'`, round-5 security P1).
                shell_value_opts = ("-o", "-O", "--init-file", "--rcfile")
                k = i + 1
                payload_idx = -1
                opaque = False
                while k < len(words):
                    wk = words[k]
                    if wk == "-c" or C_CLUSTER.match(wk):
                        payload_idx = k + 1
                        break
                    if wk in shell_value_opts or any(wk.startswith(o + "=") for o in ("--init-file", "--rcfile")):
                        k += 1 if "=" in wk else 2
                        continue
                    if wk.startswith("-"):
                        k += 1
                        continue
                    # A non-flag word before any -c: for bash this is a script
                    # file argument — no -c payload follows on this invocation,
                    # but if a -c appears LATER anyway the parse is ambiguous;
                    # fail closed rather than guess (containment direction).
                    opaque = any(x == "-c" or C_CLUSTER.match(x) for x in words[k + 1:])
                    break
                if opaque:
                    violations.add("nested-shell-opaque")
                elif 0 <= payload_idx < len(words):
                    scan_text(words[payload_idx], depth + 1)
                for _kind, body in bodies:
                    scan_text(body, depth + 1)
                break
        for i, w in enumerate(words):
            if w == "eval" and i + 1 < len(words):
                scan_text(" ".join(words[i + 1:]), depth + 1)
                break
        # trap's first non-flag argument is shell source the shell evaluates when
        # the signal fires — including EXIT in a noninteractive workflow shell —
        # invisible to chain scanning (round-5 correctness review P1). Scan it
        # recursively; over-scanning the args of `trap -p`/`trap -l` is the safe
        # direction under containment.
        for i, w in enumerate(words):
            if w == "trap" and i + 1 < len(words):
                for k in range(i + 1, len(words)):
                    if not words[k].startswith("-"):
                        scan_text(words[k], depth + 1)
                        break
                break

        # Unquoted heredoc bodies undergo command substitution regardless of
        # the command they feed — scan substitution spans recursively. The
        # whole-body scan for shell consumers above already covers those.
        if not any(shell_like(w) for w in words):
            for body_kind, body in bodies:
                if body_kind == "heredoc_body_u":
                    for span in extract_substitutions(body):
                        scan_text(span, depth + 1)

        scan_chain(words, bodies)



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

shopt -s dotglob nullglob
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
      curl-globbed-url)
        printf 'FAIL: %s POSTs through a curl URL containing glob bytes ([x-y]/{a,b} expand at runtime unless --globoff) — the route is not statically attributable, fails closed\n' "$(sanitize_log "$file")" ;;
      api-endpoint-opaque|curl-endpoint-opaque)
        printf 'FAIL: %s POST-shaped API access with a template-wildcarded endpoint — the target is not statically knowable, fails closed\n' "$(sanitize_log "$file")" ;;
      nested-shell-opaque)
        printf 'FAIL: %s invokes a nested shell whose -c payload position is ambiguous (non-flag word before -c) — fails closed rather than guessing reachability\n' "$(sanitize_log "$file")" ;;
      recursion-budget-exhausted)
        printf 'FAIL: %s nests shell execution deeper than the scan recursion budget — fails closed rather than skipping classification\n' "$(sanitize_log "$file")" ;;
      api-graphql-opaque)
        printf 'FAIL: %s carries a graphql call whose operation document is not statically provable read-only (--input, piped stdin, missing or non-static query) — fails closed; fabrication capability is contained to pinned machinery\n' "$(sanitize_log "$file")" ;;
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
