#!/usr/bin/env python3
"""Constructor-bound scanner for the fixed Sentry organization-events dataset corpus (#14247).

This is not a general shell parser and not a future-caller lint. It is a deliberately small
lexical scanner for the finite manifest in scripts/sentry-events-dataset-pins.test.sh:
full-line and shell-style inline comments do not count as constructors, here-doc bodies do
not count as executable lines, only a backslash immediately before newline or a shell
list/pipeline operator at end-of-line is folded, and a URL assignment must be referenced by
a known curl/helper consumer before it counts.

Threat model: accidental regressions and ordinary, non-generated shell/curl edits in this
fixed corpus. The scanner deliberately confines the accepted subset: helper positional
parameters cannot be rewritten with `set`/`shift` or braced substitutions, `read_sentry` must
forward its exact positional URL to the fixed `fetch` call, query operands must expose
literal `key=` names, a credentialed producer must be exactly one unconditional positional
request URL (never a sibling or `--url` operand), function-body references count only for
declared-local producers, direct and intermediate producer dataflow rewrites are rejected
(including `printf -v`, `read`, `mapfile`, `readarray`, array-element, export-to-child
environment, and nameref write channels), arbitrary executable or shell-function handoff is
outside the tracked subset, producer-line and same-logical-line assignments are ordered
before their consumers, command substitution operands are scanned through shell parenthesis flattening,
concatenated or backtick substitutions that hide a credentialed command are opaque rather
than exact evidence, and a pipeline inside a substitution can rewrite an exact input before
the shell substitutes the output. Multiline shell quotes are folded before tokenization,
expanding heredoc bodies are untracked byte input rather than invisible text, shell command
lookup cannot be mutated through PATH/loader/trust/proxy assignments or hash/enable,
direct curl must carry first-option --disable and --noproxy '*', coproc byte
channels are outside the corpus, and the shell-managed `$_` and `BASH_REMATCH` copies are
tracked or refused. A producer variable is sealed by its constructor: a later ordinary assignment, conditional or not, is a rewrite rather than a fresh generation. Loop
bodies use a conservative fixed point because a later assignment executes before an earlier
consumer on the next iteration, and for/select loop variables remain lexical copies after
the loop. Non-exact producer expansions such as parameter-editing or subscript substitutions cannot feed a sibling credentialed request while an exact expansion
witnesses only the first one, statically dead control branches and unconditional
`return`/`exit` paths cannot manufacture a witness, constructor input variables are resolved through the fixed literal-assignment
subset to a pinned Sentry host unless the measured runtime destination guard is intact,
selector keys are compared after the
fixed ANSI-C/percent decoding curl and Sentry apply, unrecognized curl options fail closed
rather than consuming the next word as a phantom operand, proxy/resolution/trust-override,
redirect-following, credential-channel, and verbose spellings are outside the fixed curl
subset, and curl config is limited to at most one exact stdin `-` operand backed by exactly
one process-substitution redirection. It is not a security boundary against deliberate
concealment through eval, aliases, indirect expansion, generated printf keys,
runtime-computed control flow, or behavior hidden inside external sourced files; those
forms are residual rather than silently claimed as covered.
"""

import re
import shlex
import sys
from urllib.parse import unquote

# A token inside an echo/printf argument is text, not a producer. The fixed corpus invokes curl
# and helpers at command position: logical start, after a shell separator, or inside command
# substitution. This is deliberately narrow rather than a general shell grammar.
ASSIGN_RE = re.compile(
    r"^\s*(?:(?:local|readonly|declare|typeset|export)\s+(?:-[A-Za-z]+\s+)*)?"
    r"([A-Za-z_][A-Za-z0-9_]*)(\+?)="
)
HEREDOC_RE = re.compile(
    r"(?<!<)<<(-?)\s*(?:(['\"])([A-Za-z_][A-Za-z0-9_]*)\2|([A-Za-z_][A-Za-z0-9_]*))"
)
DATASET_RE = re.compile(r"[?&]dataset=")
ORG_EVENTS_URL_RE = re.compile(r"/organizations/[^/]+/events/(?:[?#]|$)")
URLENCODE_DATASET_RE = re.compile(
    r"--data-urlencode(?:\s+|=)([\"']?)dataset=([^\"'\s]+)\1"
)
DATASET_VALUE_RE = re.compile(r"dataset=([^\s&;`]+)")
COMMAND_NAMES = ("curl", "bc_curl", "_sentry_get")
DISPATCH_COMMAND_NAMES = COMMAND_NAMES + ("read_sentry", "fetch")
CURL_LIKE_NAMES = ("curl", "bc_curl")
SHELL_BOUNDARY_TOKENS = {
    ";", ";;", ";;&", ";&", "&&", "||", "|", "&", "(", ")", "{", "}", "<", ">", "<<", ">>", "<(", ">(",
    "if", "then", "else", "elif", "fi", "while", "until", "do", "done", "!", "time",
}
CURL_VALUE_OPTIONS = {
    "--output", "-o", "--max-time", "--connect-timeout", "--retry", "--noproxy",
    "--config", "-K", "-H", "--header", "-w", "--write-out", "--data", "-d",
    "--data-binary", "--data-raw", "--data-ascii", "--data-urlencode", "--url-query",
    "--form", "-F", "--request", "-X", "--user-agent", "-A", "--referer", "-e",
    "--upload-file", "-T", "--retry-max-time",
    "--dump-header", "-D", "--proto", "--url", "-m",
}
CURL_BODY_OPTIONS = {
    "--data", "-d", "--data-binary", "--data-raw", "--data-ascii", "--form", "-F", "--upload-file", "-T",
}
CURL_FLAG_OPTIONS = {
    "--disable", "--fail", "-s", "-S", "-sS", "--silent", "--show-error",
    "--include", "-i",
    "--compressed", "--http1.1", "--http2", "--http3", "--ipv4", "-4", "--ipv6", "-6",
    "-g", "--globoff",
}


class ScannerGrammarError(ValueError):
    pass



def _strip_comment(raw, state):
    out = []
    escaped = False
    for i, ch in enumerate(raw):
        if escaped:
            out.append(ch)
            escaped = False
            continue
        if ch == "\\" and not state["single"]:
            out.append(ch)
            escaped = True
            continue
        if ch == "'" and not state["double"]:
            state["single"] = not state["single"]
            out.append(ch)
            continue
        if ch == '"' and not state["single"]:
            state["double"] = not state["double"]
            out.append(ch)
            continue
        if (
            ch == "#"
            and not state["single"]
            and not state["double"]
            and (i == 0 or raw[i - 1].isspace() or raw[i - 1] in ";&|()")
        ):
            break
        out.append(ch)
    return "".join(out)


def _odd_trailing_backslashes(s):
    n = 0
    for ch in reversed(s):
        if ch != "\\":
            break
        n += 1
    return n % 2 == 1


def _heredoc_marker(line, initial_single=False, initial_double=False):
    """Return (delimiter, strip_tabs, recognized) for an UNQUOTED heredoc operator.

    The finite corpus uses identifier delimiters. A delimiter outside that grammar is
    reported as unrecognized so the scan fails closed instead of guessing whether the
    following lines are executable shell or heredoc data. `<<<` is a here-string, not a
    heredoc, and quoted text containing `<<EOF` is only text. The initial quote state is
    the state carried from prior physical lines; a quote opened on an earlier line makes a
    later `<<EOF` line text, not an operator.
    """
    single = initial_single
    double = initial_double
    escaped = False
    i = 0
    while i + 1 < len(line):
        ch = line[i]
        if escaped:
            escaped = False
            i += 1
            continue
        if ch == "\\" and not single:
            escaped = True
            i += 1
            continue
        if ch == "'" and not double:
            single = not single
            i += 1
            continue
        if ch == '"' and not single:
            double = not double
            i += 1
            continue
        if single or double or line[i : i + 2] != "<<":
            i += 1
            continue
        if i + 2 < len(line) and line[i + 2] == "<":
            i += 2
            continue

        j = i + 2
        strip_tabs = False
        if j < len(line) and line[j] == "-":
            strip_tabs = True
            j += 1
        while j < len(line) and line[j] in " \t":
            j += 1
        if j >= len(line):
            return (None, strip_tabs, False)
        if line[j] in "'\"":
            quote = line[j]
            end = line.find(quote, j + 1)
            if end < 0:
                return (None, strip_tabs, False)
            word = line[j + 1 : end]
        else:
            end = j
            while end < len(line) and line[end] not in " \t;&|()":
                end += 1
            word = line[j:end]
        recognized = re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", word) is not None
        return (word if recognized else None, strip_tabs, recognized)
    return None


def _unterminated_command_substitution(text):
    """Whether active command/process substitution or backtick text continues here.

    Python shlex has no shell command-substitution state, and a newline inside `$(...)`,
    `<(...)`/`>(...)`, or a backtick substitution is shell whitespace rather than the end of
    that command. This bounded lexer tracks only substitution-relevant state: backslash
    escapes, single/double quotes, backticks, and parenthesis nesting inside a substitution.
    Ordinary arrays and subshell groups are deliberately not folded: the fixed corpus's
    multiline probe tables are audited row-wise, and their element expansions remain visible
    as bare producer channels. The result folds physical lines before tokenization; it never
    evaluates the substituted output.
    """
    outer = {"type": "outer", "depth": 0, "single": False, "double": False}
    stack = [outer]
    escaped = False
    i = 0
    while i < len(text):
        ch = text[i]
        context = stack[-1]
        if escaped:
            escaped = False
            i += 1
            continue
        if ch == "\\" and not context["single"]:
            escaped = True
            i += 1
            continue
        if context["type"] == "backtick":
            if ch == "`":
                stack.pop()
            i += 1
            continue
        if ch == "'" and not context["double"]:
            context["single"] = not context["single"]
            i += 1
            continue
        if ch == '"' and not context["single"]:
            context["double"] = not context["double"]
            i += 1
            continue
        if context["single"]:
            i += 1
            continue
        if text.startswith("$(", i):
            stack.append({"type": "paren", "depth": 1, "single": False, "double": False})
            i += 2
            continue
        if ch == "`":
            stack.append({"type": "backtick", "depth": 0, "single": False, "double": False})
            i += 1
            continue
        if not context["double"] and context["type"] == "outer" and text.startswith(("<(", ">("), i):
            stack.append({"type": "paren", "depth": 1, "single": False, "double": False})
            i += 2
            continue
        if not context["double"] and context["type"] == "paren" and ch == "(":
            context["depth"] += 1
        elif not context["double"] and ch == ")" and context["type"] == "paren":
            context["depth"] -= 1
            if context["depth"] <= 0:
                stack.pop()
        i += 1
    return len(stack) > 1


def _operator_continuation(stripped, state):
    if state["single"] or state["double"]:
        return False
    return re.search(r"(?:&&|\|\||\|)\s*$", stripped) is not None


def _extract_embedded_heredoc(lines, heredoc_bodies):
    """Move heredoc body lines out of a substitution-folded logical line.

    Shell heredoc data is not command text even when the redirection belongs to a command
    substitution whose closing parenthesis appears after the delimiter. Physical-line folding
    therefore first sees the operator, the body, the delimiter, and the substitution remainder
    in one buffer. For the fixed single-heredoc shape, split at the first folded newline after
    the operator: lines through the delimiter are body data, and text after the delimiter is
    substitution shell text again. Multiple or irregular heredoc shapes remain unrecognized
    rather than being guessed at.
    """
    line = lines[-1]
    if "\n" not in line:
        return False
    marker = _heredoc_marker(line)
    if marker is None:
        return False
    delimiter, strip_tabs, recognized = marker
    if not recognized or delimiter is None:
        return False
    match = HEREDOC_RE.search(line)
    if match is None:
        return False
    body_start = line.find("\n", match.end())
    if body_start < 0:
        return False
    rest = line[body_start + 1 :]
    parts = rest.split("\n")
    delimiter_index = None
    for index, part in enumerate(parts):
        candidate = part.lstrip("\t") if strip_tabs else part
        if candidate == delimiter:
            delimiter_index = index
            break
    if delimiter_index is None:
        return False
    body = parts[:delimiter_index]
    remainder = "\n".join(parts[delimiter_index + 1 :])
    heredoc_bodies[len(lines) - 1] = body
    lines[-1] = line[:body_start] + ("\n" + remainder if remainder else "")
    return True


def _logical_lines_and_heredocs(path):
    """Return logical lines plus recognized heredoc bodies keyed by owner line index."""
    state = {"single": False, "double": False}
    lines = []
    buf = ""
    buf_initial = {"single": False, "double": False}
    continuing = False
    heredoc = None
    heredoc_bodies = {}

    with open(path, encoding="utf-8") as f:
        physical = f.read().splitlines()

    for raw in physical:
        if heredoc is not None:
            delimiter, strip_tabs, owner, body = heredoc
            candidate = raw.lstrip("\t") if strip_tabs else raw
            if candidate == delimiter:
                heredoc_bodies[owner] = body
                heredoc = None
            else:
                body.append(raw)
            continue

        line_initial = dict(state)
        stripped = _strip_comment(raw, state)
        backslash_continuation = (
            _odd_trailing_backslashes(raw)
            and not state["single"]
            and _odd_trailing_backslashes(stripped)
        )
        operator_continuation = (
            not backslash_continuation and _operator_continuation(stripped, state)
        )
        continuation = backslash_continuation or operator_continuation
        piece = stripped[:-1] if backslash_continuation else stripped
        if operator_continuation:
            piece += " "

        if continuing:
            buf += piece
        else:
            buf = piece
            buf_initial = line_initial

        command_substitution_continuation = _unterminated_command_substitution(buf)
        quote_continuation = state["single"] or state["double"]
        continuation = continuation or command_substitution_continuation or quote_continuation
        if continuation:
            if (command_substitution_continuation or quote_continuation) and not (backslash_continuation or operator_continuation):
                buf += "\n"
            continuing = True
            continue

        lines.append(buf)
        buf = ""
        continuing = False

        embedded_heredoc = _extract_embedded_heredoc(lines, heredoc_bodies)
        marker = None if embedded_heredoc else _heredoc_marker(
            lines[-1],
            initial_single=buf_initial["single"],
            initial_double=buf_initial["double"],
        )
        if marker is not None:
            delimiter, strip_tabs, recognized = marker
            if not recognized:
                raise ScannerGrammarError("%s: unrecognized here-doc delimiter at logical line %s" % (path, len(lines)))
            heredoc = (delimiter, strip_tabs, len(lines) - 1, [])

    if continuing:
        lines.append(buf)
    if heredoc is not None:
        raise ScannerGrammarError("%s: unterminated here-doc body" % path)
    return lines, heredoc_bodies


def logical_lines(path):
    """Return executable-ish logical lines with continuations folded shell-fashion.

    Shell fidelity boundary: quote tracking exists to keep comments/continuations honest;
    command substitution, alias expansion, and full shell grammar are outside scope. The
    fixed corpus uses simple assignments, arrays, curl invocations, and helper consumers.
    A trailing `&&`, `||`, or `|` is folded because shell treats the following newline as
    list/pipeline whitespace rather than the end of that command.
    """
    return _logical_lines_and_heredocs(path)[0]

def _var_ref_re(var):
    return re.compile(r"\$(?:\{%s\}|%s(?![A-Za-z0-9_]))" % (re.escape(var), re.escape(var)))



def _surface_command_substitution_quotes(line):
    """Remove quotes whose only shell role is to surround a command substitution.

    Python shlex does not parse shell command substitution inside double quotes. Bash does.
    For a fixed-corpus shape such as `CODE="$(curl ... )"`, surface the command text by
    dropping the opening quote before `"$(` and the matching quote after its closing paren.
    Quotes inside the command are left untouched.
    """
    out = []
    i = 0
    while i < len(line):
        if not line.startswith('"$(', i):
            out.append(line[i])
            i += 1
            continue
        out.append("$(")
        depth = 1
        j = i + 3
        single = double = False
        escaped = False
        while j < len(line) and depth:
            ch = line[j]
            if escaped:
                escaped = False
            elif ch == "\\" and not single:
                escaped = True
            elif ch == "'" and not double:
                single = not single
            elif ch == '"' and not single:
                double = not double
            elif not single and not double and ch == "(":
                depth += 1
            elif not single and not double and ch == ")":
                depth -= 1
            out.append(ch)
            j += 1
        if depth == 0 and j < len(line) and line[j] == '"':
            j += 1
        i = j
    return "".join(out)


def _decode_ansi_c_escape(text, index):
    """Decode one Bash ANSI-C escape at text[index] == backslash.

    Returns (decoded, next_index). Bash accepts hex, octal, unicode, control, and the
    ordinary one-letter escapes inside $'...'. Unknown escapes keep their backslash; this
    is only the fixed literal-selector normalization, not a shell evaluator.
    """
    simple = {
        "a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b", "f": "\f",
        "n": "\n", "r": "\r", "t": "\t", "v": "\v", "\\": "\\",
        "'": "'", '"': '"', "?": "?",
    }
    if index + 1 >= len(text):
        return ("\\", index + 1)
    ch = text[index + 1]
    if ch in simple:
        return (simple[ch], index + 2)
    if ch == "x":
        j = index + 2
        if j < len(text) and text[j] == "{":
            end = text.find("}", j + 1)
            if end != -1:
                digits = text[j + 1 : end]
                if 1 <= len(digits) <= 8 and re.fullmatch(r"[0-9a-fA-F]+", digits):
                    value = int(digits, 16)
                    if value <= sys.maxunicode:
                        return (chr(value), end + 1)
            return ("\\x", index + 2)
        digits = []
        while j < len(text) and len(digits) < 2 and text[j] in "0123456789abcdefABCDEF":
            digits.append(text[j])
            j += 1
        if digits:
            return (chr(int("".join(digits), 16)), j)
    if ch in "01234567":
        j = index + 1
        digits = []
        while j < len(text) and len(digits) < 3 and text[j] in "01234567":
            digits.append(text[j])
            j += 1
        return (chr(int("".join(digits), 8)), j)
    if ch in ("u", "U"):
        width = 4 if ch == "u" else 8
        digits = text[index + 2 : index + 2 + width]
        if len(digits) == width and re.fullmatch(r"[0-9a-fA-F]+", digits):
            value = int(digits, 16)
            if value <= sys.maxunicode:
                return (chr(value), index + 2 + width)
        return ("\\" + ch, index + 2)
    if ch == "c" and index + 2 < len(text):
        return (chr(ord(text[index + 2].upper()) & 0x1F), index + 3)
    return ("\\" + ch, index + 2)


def _decode_ansi_c_quotes(text):
    """Decode Bash $'...' byte escapes while preserving the word as one shell token."""
    out = []
    i = 0
    while i < len(text):
        if not text.startswith("$'", i):
            out.append(text[i])
            i += 1
            continue
        j = i + 2
        decoded = []
        closed = False
        while j < len(text):
            if text[j] == "\\":
                piece, j = _decode_ansi_c_escape(text, j)
                decoded.append(piece)
                continue
            if text[j] == "'":
                closed = True
                j += 1
                break
            decoded.append(text[j])
            j += 1
        if not closed:
            out.append(text[i:])
            break
        word = "".join(decoded)
        word = word.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("`", "\\`")
        out.append('"' + word + '"')
        i = j
    return "".join(out)


def _shell_tokens(line):
    try:
        surfaced = _surface_command_substitution_quotes(_decode_ansi_c_quotes(line))
        lexer = shlex.shlex(surfaced, posix=True, punctuation_chars=True)
        lexer.whitespace_split = True
        lexer.commenters = ""
        return list(lexer)
    except ValueError:
        return None


def _assignment_token_parts(token):
    match = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)(?:\[[^]]+\])?(\+?)=", token)
    if not match:
        return None
    return (match.group(1), match.group(2))


def _assignment_token(token):
    return _assignment_token_parts(token) is not None


def _shell_boundaryish_token(token):
    # shlex punctuation_chars groups the closing parentheses of arithmetic commands and
    # array literals with a following semicolon (`));`, `);`). Those exact punctuation-only
    # words are shell command boundaries even though they are not in the one-operator table.
    return token in SHELL_BOUNDARY_TOKENS or re.fullmatch(r"\)+;", token) is not None


def _command_start_index(tokens, index):
    start = 0
    for k in range(index):
        if _shell_boundaryish_token(tokens[k]):
            start = k + 1
    prefix = list(tokens[start:index])
    j = 0
    while j < len(prefix):
        token = prefix[j]
        if _assignment_token(token) or token == "builtin":
            j += 1
            continue
        if token == "command":
            j += 1
            while j < len(prefix) and prefix[j] in ("-p", "--"):
                j += 1
            continue
        if token == "env":
            j += 1
            while j < len(prefix):
                env_token = prefix[j]
                if env_token in ("-i", "-0", "--ignore-environment", "--null"):
                    j += 1
                elif env_token in ("-u", "--unset", "-C", "--chdir"):
                    j += 2
                elif env_token.startswith("--unset=") or env_token.startswith("--chdir="):
                    j += 1
                elif _assignment_token(env_token):
                    j += 1
                else:
                    return None
            continue
        return None
    return start


def _invocations(tokens, names):
    wanted = set(names)
    out = []
    for i, token in enumerate(tokens):
        if token not in wanted:
            continue
        start = _command_start_index(tokens, i)
        if start is None:
            continue
        conditional = start > 0 and tokens[start - 1] in ("&&", "||")
        out.append({"index": i, "start": start, "conditional": conditional})
    return out


def _line_invocations(line, names=COMMAND_NAMES):
    tokens = _shell_tokens(line)
    if tokens is None:
        return []
    return [(tokens, invocation) for invocation in _invocations(tokens, names)]


def _command_args(tokens, command_index):
    """Return argv words before the next command boundary, skipping redirections.

    Redirections are not argument terminators in shell. The fixed corpus puts them after the
    curl arguments, but skipping their targets (including a process-substitution body) keeps a
    later positional URL visible instead of letting the redirection hide it from the prefilter.
    """
    args = []
    redirections = {"<", ">", "<<", ">>"}
    boundaries = {";", "&&", "||", "|", "&", "(", ")", "{", "}"}
    raw = tokens[command_index + 1 :]
    i = 0
    while i < len(raw):
        token = raw[i]
        if token in boundaries:
            break
        if re.fullmatch(r"[0-9]+", token) and i + 1 < len(raw) and raw[i + 1] in redirections:
            i += 1
            continue
        if token in redirections:
            if i + 1 < len(raw) and raw[i + 1] in ("<(", ">("):
                depth = 1
                i += 2
                while i < len(raw) and depth:
                    if raw[i] in ("<(", ">("):
                        depth += 1
                    elif raw[i] == "(":
                        depth += 1
                    elif raw[i] == ")":
                        depth -= 1
                    i += 1
                continue
            i += 2
            continue
        args.append(token)
        i += 1
    return args


def _stdin_redirect_shape(tokens, command_index):
    """Count shell stdin redirections attached to one fixed-corpus command.

    Redirection words are deliberately absent from _command_args so they cannot hide curl
    operands. For --config -, however, the redirection itself is the credential channel:
    exactly one `< <(printf ...)` is the accepted shape. A later `< file` replaces that
    stdin even though the earlier bearer process substitution is still present as text.
    Parentheses are not terminators here because process substitution is flattened into the
    same token stream; list operators still terminate the command.
    """
    count = 0
    process_count = 0
    boundaries = {";", "&&", "||", "|", "&"}

    # Shell redirections may precede the command word as well as follow it. Count the
    # current command segment's top-level leading redirections first; command/process
    # substitution depth keeps redirections inside substituted commands out of the outer
    # command's shape.
    depth = 0
    for index in range(0, command_index):
        token = tokens[index]
        closes = _paren_close_count(token)
        if depth == 0 and token in boundaries:
            count = 0
            process_count = 0
        elif depth == 0 and token == "<":
            count += 1
            if index + 1 < len(tokens) and tokens[index + 1] == "<(":
                process_count += 1
        depth += _paren_open_count(token)
        if closes:
            depth = max(0, depth - closes)

    depth = 0
    for index in range(command_index + 1, len(tokens)):
        token = tokens[index]
        closes = _paren_close_count(token)
        if depth == 0 and token in boundaries:
            break
        if depth == 0 and token == "<":
            count += 1
            if index + 1 < len(tokens) and tokens[index + 1] == "<(":
                process_count += 1
        depth += _paren_open_count(token)
        if closes:
            depth = max(0, depth - closes)
    return {"stdin_redirect_count": count, "stdin_process_redirect_count": process_count}


def _fixed_writeout_format(value):
    """Whether a curl write-out format is confined to status output.

    `%{url_effective}` and related write-out variables make curl itself a producer-copy
    channel: the request URL can be written to stdout or a file without any later shell
    expansion naming the producer. The fixed corpus uses write-out only to recover the HTTP
    status, so literal text and `%%` are accepted around `%{http_code}`; every other percent
    expansion and every opaque shell-derived format is outside the subset.
    """
    saw_status = False
    i = 0
    while i < len(value):
        if value[i] != "%":
            i += 1
            continue
        if value.startswith("%%", i):
            i += 2
            continue
        if value.startswith("%{http_code}", i):
            saw_status = True
            i += len("%{http_code}")
            continue
        return False
    return saw_status


def _curl_shape(tokens, command_index):
    args = _command_args(tokens, command_index)
    if tokens[command_index] == "bc_curl" and "--" in args:
        args = args[args.index("--") + 1 :]
    get_count = 0
    explicit_method = False
    body_write = False
    url_option_count = 0
    positional = []
    unknown_options = []
    config_values = []
    writeout_values = []
    noproxy_values = []
    i = 0
    long_value_prefixes = tuple(opt + "=" for opt in CURL_VALUE_OPTIONS if opt.startswith("--"))
    while i < len(args):
        token = args[i]
        if token == "--":
            positional.extend(args[i + 1 :])
            break
        if token in CURL_VALUE_OPTIONS:
            value = args[i + 1] if i + 1 < len(args) else ""
            if token in ("--config", "-K"):
                config_values.append(value)
            if token in ("-w", "--write-out"):
                writeout_values.append(value)
            if token == "--noproxy":
                noproxy_values.append(value)
            if token in CURL_BODY_OPTIONS:
                body_write = True
            if token == "--url":
                url_option_count += 1
            if token in ("-X", "--request"):
                explicit_method = True
            i += 2
            continue
        if token.startswith(long_value_prefixes):
            option, value = token.split("=", 1)
            if option == "--config":
                config_values.append(value)
            if option == "--write-out":
                writeout_values.append(value)
            if option == "--noproxy":
                noproxy_values.append(value)
            if option in CURL_BODY_OPTIONS:
                body_write = True
            if option == "--url":
                url_option_count += 1
            if option == "--request":
                explicit_method = True
            i += 1
            continue
        if token in ("-G", "--get"):
            get_count += 1
            i += 1
            continue
        if token in ("-I", "--head"):
            explicit_method = True
            i += 1
            continue
        if re.match(r"^-X.+", token):
            explicit_method = True
            i += 1
            continue
        if re.match(r"^-[dFT].+", token):
            body_write = True
            i += 1
            continue
        if re.match(r"^-[oHwAeTdFDXK].+", token):
            if token.startswith("-K"):
                config_values.append(token[2:])
            if token.startswith("-w"):
                writeout_values.append(token[2:])
            i += 1
            continue
        if token in CURL_FLAG_OPTIONS:
            i += 1
            continue
        if token.startswith("-"):
            # The fixed corpus uses a finite curl subset. An unrecognized spelling is not
            # optimistically value-taking: valid boolean flags and operation separators such
            # as --next would otherwise swallow the following URL as a phantom operand and
            # hide a second request from the positional-URL count.
            unknown_options.append(token)
            i += 1
            continue
        positional.append(token)
        i += 1
    command_start = _command_start_index(tokens, command_index)
    shape = {
        "get_count": get_count,
        "explicit_method": explicit_method,
        "body_write": body_write,
        "url_option_count": url_option_count,
        "args": args,
        "positional": positional,
        "command_index": command_index,
        "command_prefix": tokens[command_start:command_index] if command_start is not None else ["<unparseable>"],
        "unknown_options": unknown_options,
        "config_values": config_values,
        "writeout_values": writeout_values,
        "noproxy_values": noproxy_values,
        "command_name": tokens[command_index],
    }
    shape.update(_stdin_redirect_shape(tokens, command_index))
    return shape


def _curl_shape_escape_errors(shape, label):
    """Reject curl operation/config channels outside the fixed positional-URL subset."""
    errors = []
    prefix = shape.get("command_prefix", [])
    if prefix not in ([], ["env", "-u", "SSLKEYLOGFILE"]):
        errors.append(
            "%s carries command prefix %s outside the fixed curl wrapper subset"
            % (label, " ".join(prefix) or "<empty>")
        )
    if shape.get("command_name") == "curl":
        args = shape.get("args", [])
        if not args or args[0] != "--disable" or args.count("--disable") != 1:
            errors.append(
                "%s does not carry exactly one --disable as the first curl option; curl config loading is outside the fixed subset"
                % label
            )
        if shape.get("noproxy_values", []) != ["*"]:
            errors.append(
                "%s does not carry exactly one --noproxy '*' operand; proxy environment routing is outside the fixed subset"
                % label
            )
    unknown = shape.get("unknown_options", [])
    if unknown:
        errors.append(
            "%s carries unrecognized curl option(s) %s outside the fixed curl subset"
            % (label, ", ".join(sorted(set(unknown))))
        )
    config_values = shape.get("config_values", [])
    if config_values:
        if len(config_values) != 1:
            errors.append(
                "%s carries %d curl config operands; at most one stdin config is in the fixed curl subset"
                % (label, len(config_values))
            )
        file_values = [value for value in config_values if value != "-"]
        if file_values:
            errors.append(
                "%s carries curl config operand(s) outside the fixed stdin '-' subset"
                % label
            )
        elif (
            shape.get("stdin_redirect_count") != 1
            or shape.get("stdin_process_redirect_count") != 1
        ):
            errors.append(
                "%s uses --config - without exactly one stdin process-substitution redirection"
                % label
            )
    writeout_values = shape.get("writeout_values", [])
    if any(not _fixed_writeout_format(value) for value in writeout_values):
        errors.append(
            "%s carries a curl write-out format outside the fixed HTTP-status-only subset"
            % label
        )
    return errors

def _curl_shapes_on_line(line):
    out = []
    for tokens, invocation in _line_invocations(line, CURL_LIKE_NAMES):
        shape = _curl_shape(tokens, invocation["index"])
        shape["conditional"] = invocation["conditional"]
        out.append(shape)
    return out


def _function_body_indexes(lines, name):
    pattern = re.compile(r"^\s*" + re.escape(name) + r"\s*\(\)\s*\{")
    keyword_pattern = re.compile(r"^\s*function\s+" + re.escape(name) + r"(?![A-Za-z0-9_])")
    simple_starts = [i for i, line in enumerate(lines) if pattern.search(line)]
    keyword_starts = [i for i, line in enumerate(lines) if keyword_pattern.search(line)]
    if len(simple_starts) + len(keyword_starts) != 1 or len(simple_starts) != 1:
        return None
    start = simple_starts[0]
    for i in range(start + 1, len(lines)):
        if lines[i].strip() == "}":
            return list(range(start + 1, i))
    return None


def _positional_escape_lines(lines, body, curl_lines, expected_positional, credential_tokens=()):
    """Reject fixed-helper positional uses outside the sole curl/fetch argv shape.

    Positional parameters are not lexical producer variables, so the ordinary dataflow pass
    cannot follow `$1`/`$@` once a helper receives the pinned URL. In the accepted helper shape
    those parameters therefore occur only as the exact argv tokens already required on the
    request invocation. Any extra copy, concatenation, redirection, or use on another line is
    outside the fixed subset even when it does not rewrite the positional parameter itself.
    """
    escapes = []
    expected = sorted(list(expected_positional) + list(credential_tokens))
    for i in body:
        tokens = _shell_tokens(lines[i])
        if tokens is None:
            escapes.append(i)
            continue
        positional_tokens = [token for token in tokens if POSITIONAL_EXPANSION_RE.search(token)]
        if not positional_tokens:
            continue
        if i not in curl_lines or sorted(positional_tokens) != expected:
            escapes.append(i)
    return escapes


def _helper_positional_errors(lines, name, operand, missing_message, allowed_braced=()):
    """Confine the fixed credential helpers' positional-parameter channel."""
    errors = []
    body = _function_body_indexes(lines, name)
    if body is None:
        return ["%s helper body is not present exactly once in the fixed simple-function shape" % name]
    allowed = set(allowed_braced)
    braced_operand = "${" + operand[1:] + "}" if operand.startswith("$") else None
    if braced_operand:
        allowed.add(braced_operand)
    rewrite_lines = []
    set_lines = []
    shift_lines = []
    for i in body:
        line = lines[i]
        if _line_invocations(line, ("set",)):
            set_lines.append(i)
        if _line_invocations(line, ("shift",)):
            shift_lines.append(i)
        for ref in re.findall(r"\$\{(?:[0-9]+|@)[^}]*\}", line):
            if ref not in allowed:
                rewrite_lines.append(i)
                break
    if set_lines:
        errors.append(
            "%s helper rewrites positional parameters with set at logical line(s) %s"
            % (name, ", ".join(str(i + 1) for i in sorted(set(set_lines))))
        )
    if shift_lines:
        errors.append(
            "%s helper rewrites positional parameters with shift at logical line(s) %s"
            % (name, ", ".join(str(i + 1) for i in sorted(set(shift_lines))))
        )
    if rewrite_lines:
        errors.append(
            "%s helper carries an unsupported braced positional rewrite at logical line(s) %s"
            % (name, ", ".join(str(i + 1) for i in sorted(set(rewrite_lines))))
        )
    curl_lines = []
    conditional_curl_lines = []
    shapes = []
    control_map = _control_conditional_map(lines)
    for i in body:
        line_shapes = _curl_shapes_on_line(lines[i])
        if line_shapes:
            curl_lines.append(i)
        invocations = _line_invocations(lines[i], CURL_LIKE_NAMES)
        nested_by_command = {
            invocation["index"]: control_map[i].get(invocation["index"], False)
            for _tokens, invocation in invocations
        }
        for shape in line_shapes:
            command_index = shape.get("command_index")
            if shape["conditional"] or nested_by_command.get(command_index, False):
                conditional_curl_lines.append(i)
            else:
                shapes.append(shape)
    if conditional_curl_lines:
        errors.append(
            "%s helper carries a conditional curl outside the fixed simple shape at logical line(s) %s"
            % (name, ", ".join(str(i + 1) for i in sorted(set(conditional_curl_lines))))
        )
    terminal_lines = []
    if curl_lines:
        first_curl = min(curl_lines)
        for i in body:
            if i >= first_curl:
                break
            if _line_invocations(lines[i], ("return", "exit")):
                terminal_lines.append(i)
    if terminal_lines:
        errors.append(
            "%s helper carries return/exit before its sole curl outside the fixed simple shape at logical line(s) %s"
            % (name, ", ".join(str(i + 1) for i in sorted(set(terminal_lines))))
        )
    expected_positional = [operand]
    if operand == "$2" and "${@:3}" in allowed:
        expected_positional = ["${@:3}", operand]
    if len(shapes) != 1:
        errors.append(
            "%s helper carries %d unconditional curl shapes instead of exactly one at logical line(s) %s"
            % (name, len(shapes), ", ".join(str(i + 1) for i in sorted(set(curl_lines))))
        )
    else:
        shape = shapes[0]
        errors.extend(_curl_shape_escape_errors(shape, "%s helper" % name))
        positional = shape.get("positional", [])
        if shape.get("url_option_count"):
            errors.append("%s helper carries --url; the fixed corpus uses exactly one positional URL operand" % name)
        if positional != expected_positional:
            errors.append(missing_message)
    credential_tokens = ["$1"] if operand == "$2" else []
    positional_escapes = _positional_escape_lines(lines, body, curl_lines, expected_positional, credential_tokens)
    if positional_escapes:
        errors.append(
            "%s helper carries positional parameter use outside its exact curl argv at logical line(s) %s"
            % (name, ", ".join(str(i + 1) for i in sorted(set(positional_escapes))))
        )
    return errors


def _read_sentry_positional_errors(lines):
    """Confine dispatch's read_sentry facade to its one fixed fetch call."""
    errors = []
    body = _function_body_indexes(lines, "read_sentry")
    if body is None:
        return ["read_sentry helper body is not present exactly once in the fixed simple-function shape"]
    rewrite_lines = []
    set_lines = []
    shift_lines = []
    fetch_refs = []
    nested_control = _nested_control_conditional_map(lines, min(body), max(body) + 1, ("fetch",))
    for i in body:
        line = lines[i]
        if _line_invocations(line, ("set",)):
            set_lines.append(i)
        if _line_invocations(line, ("shift",)):
            shift_lines.append(i)
        for ref in re.findall(r"\$\{(?:[0-9]+|@)[^}]*\}", line):
            if ref != "${1}":
                rewrite_lines.append(i)
                break
        for tokens, invocation in _line_invocations(line, ("fetch",)):
            conditional = invocation["conditional"] or nested_control.get(i, {}).get(invocation["index"], False)
            fetch_refs.append((i, _command_args(tokens, invocation["index"]), conditional))
    for label, lines_found in (("set", set_lines), ("shift", shift_lines)):
        if lines_found:
            errors.append(
                "read_sentry helper rewrites positional parameters with %s at logical line(s) %s"
                % (label, ", ".join(str(i + 1) for i in sorted(set(lines_found))))
            )
    if rewrite_lines:
        errors.append(
            "read_sentry helper carries an unsupported braced positional rewrite at logical line(s) %s"
            % ", ".join(str(i + 1) for i in sorted(set(rewrite_lines)))
        )
    terminal_lines = []
    if fetch_refs:
        first_fetch = min(i for i, _args, _conditional in fetch_refs)
        for i in body:
            if i >= first_fetch:
                break
            if _line_invocations(lines[i], ("return", "exit")):
                terminal_lines.append(i)
    if terminal_lines:
        errors.append(
            "read_sentry helper carries return/exit before its sole fetch outside the fixed simple shape at logical line(s) %s"
            % ", ".join(str(i + 1) for i in sorted(set(terminal_lines)))
        )
    if len(fetch_refs) != 1:
        errors.append("read_sentry helper carries %d fetch invocations instead of exactly one" % len(fetch_refs))
    else:
        i, args, conditional = fetch_refs[0]
        if conditional:
            errors.append("read_sentry helper fetch invocation is conditional")
        if args != ["$SENTRY_ACTIONS_RO_TOKEN", "$1", "-H", "Accept: application/json"]:
            errors.append(
                "read_sentry helper does not pass the exact positional URL as fetch's second argument in the fixed shape at logical line %d"
                % (i + 1)
            )
    fetch_lines = sorted({i for i, _args, _conditional in fetch_refs})
    positional_escapes = _positional_escape_lines(lines, body, fetch_lines, ["$1"])
    if positional_escapes:
        errors.append(
            "read_sentry helper carries positional parameter use outside its exact fetch argv at logical line(s) %s"
            % ", ".join(str(i + 1) for i in sorted(set(positional_escapes)))
        )
    return errors


def _shellish_text(line):
    # Deliberately lossy shell-word normalization for fixed literal selectors: remove ANSI-C
    # quote markers, quote characters, and backslash escapes so concatenated shell words are
    # counted as the bytes Bash concatenates. This is not used as a general shell parser.
    normalized = _decode_ansi_c_quotes(line)
    normalized = re.sub(r"\\(.)", r"\1", normalized)
    return normalized.replace('"', "").replace("'", "")



def _selector_text(line):
    """Normalize fixed literal selector text before dataset-key accounting.

    curl/Sentry query parsing percent-decodes keys before matching them. The scanner is still
    not a general shell evaluator; this only applies the request layer's own percent decoding
    after the deliberately lossy shell-word normalization above.
    """
    return unquote(_shellish_text(line), errors="replace")


def _dataset_values(lines):
    values = []
    for line in lines:
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        values.extend(DATASET_VALUE_RE.findall(_selector_text(line)))
    return values


CONFIG_QUERY_WRITE_RE = re.compile(r"(?:^|\s)(?:data[-_]?urlencode|url[-_]?query)\s*=")
CONFIG_BEARER_PROCESS_SUB_RE = re.compile(
    r"<\s*<\(\s*printf\s+'header\s*=\s*\"Authorization: Bearer %s\"\\n'\s+[^;|&()\s]+\s*\)\s*"
)
DATA_URLENCODE_KEY_RE = re.compile(r"^[A-Za-z0-9_.-]+=")


def _opaque_data_urlencode_errors(lines, label):
    """Fail closed on query operands whose key is not literal shell text.

    The fixed corpus uses literal `key=value` operands. Opaque whole-pair variables and
    curl's `key@file` form are valid shell/curl syntax but outside that subset: the scanner
    cannot know which selector byte stream they produce without executing the caller.
    """
    errors = []
    opaque_lines = []
    for i, line in enumerate(lines):
        tokens = _shell_tokens(line)
        if tokens is None:
            continue
        for j, token in enumerate(tokens):
            value = None
            if token in ("--data-urlencode", "--url-query") and j + 1 < len(tokens):
                value = tokens[j + 1]
            elif token.startswith("--data-urlencode=") or token.startswith("--url-query="):
                value = token.split("=", 1)[1]
            if value is not None and DATA_URLENCODE_KEY_RE.match(value) is None:
                opaque_lines.append(i)
                break
    if opaque_lines:
        errors.append(
            "%s: --data-urlencode/--url-query operand has no literal key=value shape at logical line(s) %s"
            % (label, ", ".join(str(i + 1) for i in sorted(set(opaque_lines))))
        )
    return errors


def _line_uses_stdin_config(line):
    for tokens, invocation in _line_invocations(line, CURL_LIKE_NAMES):
        args = _command_args(tokens, invocation["index"])
        for i, token in enumerate(args):
            if token in ("--config", "-K") and i + 1 < len(args) and args[i + 1] == "-":
                return True
            if token in ("--config=-", "-K-"):
                return True
    return False


def _config_query_write_errors(lines, heredoc_bodies, label):
    """Reject query-producing curl config directives in the fixed corpus.

    The corpus's stdin configs carry only the bearer header. A `data-urlencode` or
    `url-query` config directive is therefore outside the audited subset whether it is in
    a process substitution on the logical line or in a here-doc body consumed by curl.
    """
    errors = []
    inline_lines = [
        i
        for i, line in enumerate(lines)
        if _line_uses_stdin_config(line) and CONFIG_QUERY_WRITE_RE.search(_shellish_text(line))
    ]
    if inline_lines:
        errors.append(
            "%s: curl stdin config carries a query-producing directive at logical line(s) %s"
            % (label, ", ".join(str(i + 1) for i in inline_lines))
        )
    opaque_lines = [
        i
        for i, line in enumerate(lines)
        if _line_uses_stdin_config(line)
        and i not in heredoc_bodies
        and CONFIG_BEARER_PROCESS_SUB_RE.search(line) is None
    ]
    if opaque_lines:
        errors.append(
            "%s: curl stdin config producer is outside the fixed literal bearer-header printf subset at logical line(s) %s"
            % (label, ", ".join(str(i + 1) for i in sorted(set(opaque_lines))))
        )
    heredoc_lines = []
    for owner, body in heredoc_bodies.items():
        if owner >= len(lines) or not _line_uses_stdin_config(lines[owner]):
            continue
        # The fixed corpus does not use here-doc curl configs at all. Heredoc bodies are not
        # shell tokens, and curl's config grammar admits spelling variants (whitespace, colons,
        # dashed aliases, and url-producing directives) outside the scanner's accepted subset.
        # Reject the channel wholesale rather than recognizing one directive spelling.
        heredoc_lines.append(owner)
    if heredoc_lines:
        errors.append(
            "%s: curl stdin here-doc config is outside the fixed literal bearer-header process-substitution subset at logical line(s) %s"
            % (label, ", ".join(str(i + 1) for i in sorted(heredoc_lines)))
        )
    return errors


def _active_underscore_expansion(line):
    """Whether shell text expands the special last-argument parameter `$_`.

    `$_` is a shell-managed copy channel rather than lexical dataflow: an otherwise benign
    inspection command can make the producer its last argument and a later fixed curl can
    consume `$_` without ever naming the producer. The fixed corpus does not use the
    parameter, so even braced parameter-editing forms are outside the accepted subset.
    """
    single = False
    double = False
    escaped = False
    i = 0
    while i < len(line):
        ch = line[i]
        if escaped:
            escaped = False
            i += 1
            continue
        if ch == "\\" and not single:
            escaped = True
            i += 1
            continue
        if ch == "'" and not double:
            single = not single
            i += 1
            continue
        if ch == '"' and not single:
            double = not double
            i += 1
            continue
        if single or ch != "$":
            i += 1
            continue
        if i + 1 < len(line) and line[i + 1] == "_":
            after = line[i + 2] if i + 2 < len(line) else ""
            if not re.match(r"[A-Za-z0-9_]", after):
                return True
        if line.startswith("${", i):
            end = line.find("}", i + 2)
            if end > i + 2:
                root = re.match(r"[A-Za-z_][A-Za-z0-9_]*", line[i + 2 : end])
                if root and root.group(0) == "_":
                    return True
        i += 1
    return False


def _special_parameter_escape_errors(lines, label):
    lines_found = [i for i, line in enumerate(lines) if _active_underscore_expansion(line)]
    if not lines_found:
        return []
    return [
        "%s: special last-argument parameter $_ is an untracked shell copy channel outside the fixed corpus at logical line(s) %s"
        % (label, ", ".join(str(i + 1) for i in lines_found))
    ]


def _command_lookup_escape_errors(lines, label):
    """Reject shell command-lookup mutation channels in the fixed corpus.

    A same-named shell function is only one way to replace curl. A PATH or loader
    environment assignment can select a different executable, and Bash's hash/enable
    builtins can install a lookup or builtin that wins before the fixed binary. The fixed
    corpus never mutates those channels, so any use is outside the audited subset.
    """
    errors = []
    sensitive = {
        "PATH",
        "LD_PRELOAD",
        "LD_LIBRARY_PATH",
        "LD_AUDIT",
        "LD_PROFILE",
        "DYLD_INSERT_LIBRARIES",
        "DYLD_LIBRARY_PATH",
        "HOME",
        "CURL_HOME",
        "CURL_CA_BUNDLE",
        "SSL_CERT_FILE",
        "SSL_CERT_DIR",
        "SSLKEYLOGFILE",
        "http_proxy",
        "https_proxy",
        "all_proxy",
        "no_proxy",
        "HTTP_PROXY",
        "HTTPS_PROXY",
        "ALL_PROXY",
        "NO_PROXY",
    }
    assignment_lines = []
    lookup_lines = []
    for i, line in enumerate(lines):
        tokens = _shell_tokens(line)
        if tokens is None:
            for name in sensitive:
                if re.search(r"(?<![A-Za-z0-9_])" + name + r"\+?=", line):
                    assignment_lines.append((i, name))
                    break
        else:
            for token in tokens:
                parts = _assignment_token_parts(token)
                if parts and parts[0] in sensitive:
                    assignment_lines.append((i, parts[0]))
                    break
        for command in ("hash", "enable"):
            if _line_invocations(line, (command,)):
                lookup_lines.append((i, command))
                break
    if assignment_lines:
        errors.append(
            "%s: command lookup, loader, trust, or proxy environment is mutable outside the fixed curl subset at logical line(s) %s"
            % (
                label,
                ", ".join(
                    "%d(%s)" % (i + 1, name)
                    for i, name in sorted(assignment_lines)
                ),
            )
        )
    if lookup_lines:
        errors.append(
            "%s: shell command lookup is mutable outside the fixed curl subset at logical line(s) %s"
            % (
                label,
                ", ".join(
                    "%d(%s)" % (i + 1, command)
                    for i, command in sorted(lookup_lines)
                ),
            )
        )
    coproc_lines = [
        i
        for i, line in enumerate(lines)
        if _line_invocations(line, ("coproc",))
    ]
    if coproc_lines:
        errors.append(
            "%s: coproc creates an untracked shell byte channel outside the fixed corpus at logical line(s) %s"
            % (label, ", ".join(str(i + 1) for i in coproc_lines))
        )
    return errors


def _fixed_curl_override_errors(lines, label):
    """Reject shell functions that replace the fixed curl executables.

    A command-position `curl`/`bc_curl` is request evidence only when it is the real fixed
    executable or facade. Shell function lookup would otherwise let a same-named wrapper receive
    the exact producer positionally and rewrite it invisibly inside the body. Expected shell
    helpers (`_sentry_get`, `fetch`, `read_sentry`, `get`) are not blanket-rejected here; their
    own fixed simple bodies are validated by the scan types that use them.
    """
    overrides = {name for name, _start, _end in _function_ranges(lines) if name in CURL_LIKE_NAMES + ("env",)}
    keyword_override_re = re.compile(r"^\s*function\s+(curl|bc_curl|env)(?![A-Za-z0-9_])")
    overrides.update(
        match.group(1)
        for line in lines
        for match in [keyword_override_re.match(line)]
        if match
    )
    overrides = sorted(overrides)
    if overrides:
        return [
            "%s: fixed curl command(s) %s are replaced by shell functions outside the audited subset"
            % (label, ", ".join(overrides))
        ]
    return []


def _check_dataset_cardinality(lines, expected, wanted_count, errors, label, heredoc_bodies=None):
    values = _dataset_values(lines)
    if len(values) != wanted_count:
        errors.append("%s: executable lines carry dataset values %r; exactly %s selector(s) required" % (label, values, wanted_count))
    wrong = [value for value in values if value != expected]
    if wrong:
        errors.append("%s: executable lines carry dataset value(s) %r, wanted only %r" % (label, wrong, expected))
    errors.extend(_opaque_data_urlencode_errors(lines, label))
    errors.extend(_fixed_curl_override_errors(lines, label))
    errors.extend(_command_lookup_escape_errors(lines, label))
    errors.extend(_special_parameter_escape_errors(lines, label))
    if heredoc_bodies is not None:
        errors.extend(_config_query_write_errors(lines, heredoc_bodies, label))


def _control_conditional_map(lines):
    """Return {(line_index, token_index): inside-control} for invocation tokens.

    This is a bounded fixed-corpus control-stack model, not a shell proof engine: ordinary
    `if`/`while`/`until`/`for`/`case` nesting is recognized. A consumer inside one of those
    bodies or conditions is not unconditional evidence, because the body may run zero times.
    Generated control flow, eval, aliases, and indirect expansions remain outside the
    declared accidental-regression threat model.
    """
    openers = {"if": "if", "while": "loop", "until": "loop", "for": "loop", "case": "case"}
    closers = {"fi": "if", "done": "loop", "esac": "case"}
    out = []
    stack = []
    for line_index, line in enumerate(lines):
        tokens = _shell_tokens(line)
        if tokens is None:
            out.append({})
            continue
        invocation_indexes = {
            invocation["index"] for _tokens, invocation in _line_invocations(line)
        }
        invocation_indexes.update(
            token_index
            for token_index in range(len(tokens))
            if _command_start_index(tokens, token_index) == token_index
        )
        line_map = {}
        for token_index, token in enumerate(tokens):
            # Control keywords count only in command position. A plain word such as `fi`
            # inside printf arguments is text; treating it as a closer empties the stack
            # and makes a dead witness look unconditional.
            keyword_command = _command_start_index(tokens, token_index) == token_index
            if keyword_command and token in openers:
                stack.append(openers[token])
            elif keyword_command and token in closers:
                wanted = closers[token]
                for depth in range(len(stack) - 1, -1, -1):
                    if stack[depth] == wanted:
                        del stack[depth]
                        break
            if token_index in invocation_indexes:
                line_map[token_index] = bool(stack)
        out.append(line_map)
    return out


def _statically_dead_control_opener(tokens, opener_index):
    """Whether one if/while/until opener has a constant never-entering condition.

    This intentionally recognizes only the exact fixed idioms `false`, `! true` (never enter
    if/while bodies) and `true`, `! false` (never enter until bodies). It is not a shell
    evaluator; ordinary runtime conditions remain executable evidence in this corpus because
    several fixed probes intentionally run their credentialed read inside a guarded branch.
    """
    opener = tokens[opener_index]
    condition = []
    for index in range(opener_index + 1, len(tokens)):
        token = tokens[index]
        if token in ("then", "do", ";"):
            break
        if token in ("&&", "||"):
            # A short-circuit operator makes the value of the whole condition depend on the
            # right-hand command (`false || true` enters; `false && true` does not). The
            # accepted proof is only the simple one-command condition, not list algebra.
            return False
        condition.append(token)
    if opener in ("if", "while"):
        return condition in (["false"], ["!", "true"])
    if opener == "until":
        return condition in (["true"], ["!", "false"])
    return False


def _dead_control_conditional_map(lines):
    """Return command positions enclosed in a statically dead control body."""
    openers = {"if": "if", "while": "loop", "until": "loop", "for": "loop", "case": "case"}
    closers = {"fi": "if", "done": "loop", "esac": "case"}
    out = []
    stack = []
    for line_index, line in enumerate(lines):
        tokens = _shell_tokens(line)
        if tokens is None:
            out.append({})
            continue
        command_indexes = {
            token_index
            for token_index in range(len(tokens))
            if _command_start_index(tokens, token_index) == token_index
        }
        line_map = {}
        for token_index, token in enumerate(tokens):
            keyword_command = token_index in command_indexes
            inherited_dead = any(entry["dead"] for entry in stack)
            if keyword_command and token in openers:
                dead = inherited_dead or _statically_dead_control_opener(tokens, token_index)
                stack.append({"kind": openers[token], "dead": dead})
            elif keyword_command and token in closers:
                wanted = closers[token]
                for depth in range(len(stack) - 1, -1, -1):
                    if stack[depth]["kind"] == wanted:
                        del stack[depth]
                        break
            if token_index in command_indexes:
                line_map[token_index] = any(entry["dead"] for entry in stack)
        out.append(line_map)
    return out


def _nested_control_conditional_map(lines, start, end, names=COMMAND_NAMES):
    """Return invocation conditionality for control nesting inside [start, end).

    Unlike _control_conditional_map, the enclosing fixed loop is the evidence context rather
    than a conditional opener. This lets rotate require its one get witness inside the probe
    loop while still rejecting a witness hidden inside an additional if/loop/case body.
    """
    openers = {"if": "if", "while": "loop", "until": "loop", "for": "loop", "case": "case"}
    closers = {"fi": "if", "done": "loop", "esac": "case"}
    out = {}
    stack = []
    for line_index in range(start, end):
        tokens = _shell_tokens(lines[line_index])
        if tokens is None:
            continue
        invocation_indexes = {
            invocation["index"] for _tokens, invocation in _line_invocations(lines[line_index], names)
        }
        invocation_indexes.update(
            token_index
            for token_index in range(len(tokens))
            if _command_start_index(tokens, token_index) == token_index
        )
        line_map = {}
        for token_index, token in enumerate(tokens):
            # Control keywords count only in command position. A plain word such as `fi`
            # inside printf arguments is text; treating it as a closer empties the stack
            # and makes a dead witness look unconditional.
            keyword_command = _command_start_index(tokens, token_index) == token_index
            if keyword_command and token in openers:
                stack.append(openers[token])
            elif keyword_command and token in closers:
                wanted = closers[token]
                for depth in range(len(stack) - 1, -1, -1):
                    if stack[depth] == wanted:
                        del stack[depth]
                        break
            if token_index in invocation_indexes:
                line_map[token_index] = bool(stack)
        out[line_index] = line_map
    return out


def _loop_intervals(lines):
    """Return simple fixed-corpus loop intervals as (id, start-line, end-line)."""
    openers = {"for", "select", "while", "until"}
    intervals = []
    stack = []
    next_id = 0
    for line_index, line in enumerate(lines):
        tokens = _shell_tokens(line)
        if tokens is None:
            continue
        for token_index, token in enumerate(tokens):
            if _command_start_index(tokens, token_index) != token_index:
                continue
            if token in openers:
                stack.append((next_id, line_index))
                next_id += 1
            elif token == "done":
                for depth in range(len(stack) - 1, -1, -1):
                    loop_id, start = stack[depth]
                    intervals.append((loop_id, start, line_index))
                    del stack[depth]
                    break
    return intervals


def _loop_variable_bindings(tokens):
    """Extract fixed-corpus `for/select NAME in WORDS` producer dependencies."""
    bindings = []
    for index, token in enumerate(tokens):
        if token not in ("for", "select") or _command_start_index(tokens, index) != index:
            continue
        if index + 1 >= len(tokens) or not SHELL_NAME_RE.fullmatch(tokens[index + 1]):
            continue
        refs = set()
        if index + 2 < len(tokens) and tokens[index + 2] == "in":
            for word in tokens[index + 3 :]:
                if word in (";", "do"):
                    break
                refs.update(_var_refs_in_text(word))
        bindings.append((tokens[index + 1], refs, index + 1))
    return bindings


def _loop_dataflow_rewrite_errors(lines, var, assignment_index, names, seed_vars, heredoc_bodies=None):
    """Reject producer-derived request values consumed inside a repeating loop.

    Ordered line dataflow is sound for straight-line shell, but a loop rotates the order:
    textually later assignments execute before textually earlier consumers on the next
    iteration. For each simple loop, therefore, take a conservative fixed point of loop
    assignments (including for-loop variables and shell write builtins) rooted at the
    producer seeds, reject any later assignment to the sealed producer, and then reject
    consumption of any derived intermediate anywhere in that loop. Exact consumption of an
    unrewritten producer itself remains the accepted witness shape.
    """
    seeds = {var}
    seeds.update(seed_vars)
    for _loop_id, start, end in _loop_intervals(lines):
        assignments = []
        loop_bindings = []
        invocations = []
        channels = []
        for line_index in range(start, end + 1):
            line = lines[line_index]
            tokens = _shell_tokens(line)
            if tokens is not None:
                for name, refs, token_index in _loop_variable_bindings(tokens):
                    loop_bindings.append((name, refs, line_index, token_index))
            for name, append, refs, token_index, subscript in (
                _simple_assignment_events(line) + _shell_write_assignment_events(line)
            ):
                assignments.append((name, append, refs, line_index, token_index, subscript))
            for token_index, refs, nonexact_refs in _producer_invocation_var_expansion_events(line, names):
                invocations.append((line_index, token_index, refs, nonexact_refs))
            for token_index, refs, channel in _untracked_shell_channel_events(line, names):
                channels.append((line_index, token_index, refs, channel))
            heredoc_refs = set()
            for body_line in (heredoc_bodies or {}).get(line_index, []):
                heredoc_refs.update(_var_refs_in_text(body_line))
            if heredoc_refs:
                channels.append((line_index, 10**6, heredoc_refs, "here-doc body"))

        # A for-loop variable is assigned before every iteration even when the binding
        # word list is independent text. Unlike an ordinary independent overwrite inside
        # the loop body (which the fixed corpus uses for guarded pagination), that binding
        # is itself a rewrite of the producer and is outside the accepted subset.
        for name, _refs, line_index, _binding_token_index in loop_bindings:
            if name == var and line_index != assignment_index:
                return "producer variable %s is rewritten through its own expansion or fixed-corpus dataflow at logical line %d" % (
                    var,
                    line_index + 1,
                )

        closure = set(seeds)
        changed = True
        while changed:
            changed = False
            for name, refs, _line_index, _binding_token_index in loop_bindings:
                if name not in closure and (refs & closure):
                    closure.add(name)
                    changed = True
            for name, _append, refs, _line_index, _token_index, _subscript in assignments:
                if name not in closure and (refs & closure):
                    closure.add(name)
                    changed = True

        copy_closure = set(seeds)
        changed = True
        while changed:
            changed = False
            for name, refs, _line_index, _binding_token_index in loop_bindings:
                if name not in copy_closure and (refs & copy_closure):
                    copy_closure.add(name)
                    changed = True
            for name, _append, refs, line_index, token_index, _subscript in assignments:
                copy_refs = _assignment_event_copy_refs(lines[line_index], name, token_index, refs, names)
                if name not in copy_closure and (copy_refs & copy_closure):
                    copy_closure.add(name)
                    changed = True

        for line_index, _token_index, refs, channel in channels:
            channel_tainted = sorted(refs & copy_closure)
            if channel_tainted:
                return "producer-derived value(s) %s from %s leave fixed shell dataflow through an untracked shell channel at logical line %d" % (
                    ", ".join(channel_tainted),
                    var,
                    line_index + 1,
                )

        for name, append, refs, line_index, token_index, subscript in assignments:
            if name == var and line_index != assignment_index:
                return "producer variable %s is rewritten through its own expansion or fixed-corpus dataflow at logical line %d" % (
                    var,
                    line_index + 1,
                )

        for line_index, token_index, refs, nonexact_refs in invocations:
            if refs & closure:
                shape_errors = _producer_invocation_shape_errors(
                    lines[line_index],
                    token_index,
                    "producer-consuming curl at logical line %d" % (line_index + 1),
                )
                if shape_errors:
                    return shape_errors[0]
            nonexact_tainted = sorted(nonexact_refs & closure)
            if nonexact_tainted:
                return "producer variable(s) %s derived from %s are consumed through non-exact shell expansion(s) at logical line %d" % (
                    ", ".join(nonexact_tainted),
                    var,
                    line_index + 1,
                )
            tainted_consumed = sorted((refs & closure) - {var})
            if tainted_consumed:
                return "producer-derived intermediate variable(s) %s from %s are consumed by a fixed-corpus request at logical line %d" % (
                    ", ".join(tainted_consumed),
                    var,
                    line_index + 1,
                )
    return None


def _function_ranges(lines):
    """Return fixed-corpus simple-function ranges as (name, start, end)."""
    pattern = re.compile(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*\(\)\s*\{")
    keyword_pattern = re.compile(
        r"^\s*function\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?:\(\s*\))?\s*\{"
    )
    ranges = []
    for start, line in enumerate(lines):
        match = pattern.match(line) or keyword_pattern.match(line)
        if not match:
            continue
        end = start if line.rstrip().endswith("}") else None
        if end is None:
            for j in range(start + 1, len(lines)):
                if lines[j].strip() == "}":
                    end = j
                    break
        if end is not None:
            ranges.append((match.group(1), start, end))
    return ranges


def _containing_function(ranges, index):
    for name, start, end in ranges:
        if start <= index <= end:
            return (name, start, end)
    return None


def _function_declares_local(lines, function_range, var):
    _name, start, end = function_range
    for i in range(start, end + 1):
        for args in _command_args_for(lines[i], "local"):
            positional = [token for token in args if not token.startswith("-")]
            if var in positional or any(token.startswith(var + "=") for token in positional):
                return True
    return False


def _function_reference_is_valid(lines, ranges, index, var):
    """A producer reference inside a function is evidence only for a local producer.

    Bash reaches function bodies only when the function is invoked, and a nonlocal global
    reference inside a dead or never-reached body cannot bind a producer. The fixed corpus's
    in-function producers (zot/accounted sentry_count) declare the URL local; global-producer
    consumers are top-level in this corpus. Dynamic invocation analysis is outside the subset.
    """
    function_range = _containing_function(ranges, index)
    if function_range is None:
        return True
    return _function_declares_local(lines, function_range, var)


def _consumer_reference_index(lines, var, own_index, names=COMMAND_NAMES):
    operands = {"$" + var, "${" + var + "}"}
    control_map = _control_conditional_map(lines)
    function_ranges = _function_ranges(lines)
    for i in range(own_index + 1, len(lines)):
        line = lines[i]
        for tokens, invocation in _line_invocations(line, names):
            if invocation["conditional"] or control_map[i].get(invocation["index"], False):
                continue
            if not _function_reference_is_valid(lines, function_ranges, i, var):
                continue
            args = _command_args(tokens, invocation["index"])
            if any(token in operands for token in args):
                return i
    return None


def _producer_consumer_references(lines, var, own_index, names=COMMAND_NAMES):
    """Return every fixed-corpus curl/helper argv reference to a producer variable.

    This is intentionally more stringent than evidence lookup: conditional references count as
    references even though they cannot count as evidence. The accepted subset permits exactly
    one unconditional reference, as the sole positional URL operand of the consuming request.
    """
    operands = {"$" + var, "${" + var + "}"}
    ref_re = _var_ref_re(var)
    control_map = _control_conditional_map(lines)
    function_ranges = _function_ranges(lines)
    references = []
    for i in range(own_index + 1, len(lines)):
        line = lines[i]
        for tokens, invocation in _line_invocations(line, names):
            if not _function_reference_is_valid(lines, function_ranges, i, var):
                continue
            args = _command_args(tokens, invocation["index"])
            ref_indexes = [j for j, token in enumerate(args) if ref_re.search(token)]
            if not ref_indexes:
                continue
            exact_indexes = [j for j, token in enumerate(args) if token in operands]
            shape = _curl_shape(tokens, invocation["index"])
            references.append(
                {
                    "line": i,
                    "command": tokens[invocation["index"]],
                    "args": args,
                    "ref_count": len(ref_indexes),
                    "exact_count": len(exact_indexes),
                    "exact": operands,
                    "conditional": invocation["conditional"] or control_map[i].get(invocation["index"], False),
                    "positional": shape["positional"],
                    "url_option_count": shape["url_option_count"],
                    "shape": shape,
                }
            )
        if _is_variable_mutation(line, var):
            break
    return references



def _exact_expansion_quote_errors(lines, var):
    """Reject exact producer expansions outside double quotes.

    shlex intentionally removes the quoting information that decides whether `$VAR` expands
    at all and whether the expanded word can split or glob. The fixed producer-consumption
    subset therefore accepts only the canonical double-quoted `"$VAR"`/`"${VAR}"` word. A
    single-quoted spelling is a literal that never becomes the producer, and an unquoted
    spelling enters shell splitting/pathname expansion even when the usual value happens to
    survive it.
    """
    pattern = re.compile(
        r"\$(?:\{" + re.escape(var) + r"\}|" + re.escape(var) + r"(?![A-Za-z0-9_]))"
    )
    bad_lines = []
    for line_index, line in enumerate(lines):
        state = "normal"
        escaped = False
        i = 0
        bad = False
        while i < len(line):
            ch = line[i]
            if escaped:
                escaped = False
                i += 1
                continue
            if ch == "\\" and state != "single":
                if i + 1 < len(line) and line[i + 1] == "$" and pattern.match(line, i + 1):
                    bad = True
                    break
                escaped = True
                i += 1
                continue
            if ch == "'" and state == "normal":
                state = "single"
                i += 1
                continue
            if ch == "'" and state == "single":
                state = "normal"
                i += 1
                continue
            if ch == '"' and state == "normal":
                state = "double"
                i += 1
                continue
            if ch == '"' and state == "double":
                state = "normal"
                i += 1
                continue
            if ch == "$":
                match = pattern.match(line, i)
                if match and state != "double":
                    bad = True
                    break
                if match:
                    i = match.end()
                    continue
            i += 1
        if bad:
            bad_lines.append(line_index)
    if not bad_lines:
        return []
    return [
        "producer variable %s is expanded outside a double-quoted word at logical line(s) %s; the exact producer must be quoted against shell splitting, globbing, and literal single quotes"
        % (var, ", ".join(str(i + 1) for i in bad_lines))
    ]


def _producer_reference_errors(lines, var, assignment_index, names=COMMAND_NAMES):
    references = _producer_consumer_references(lines, var, assignment_index, names)
    if not references:
        return []
    errors = _exact_expansion_quote_errors(lines, var)
    if len(references) != 1:
        errors.append(
            "producer variable %s has %d curl/helper argv references; exactly one unconditional exact consumption is required (logical line(s) %s)"
            % (var, len(references), ", ".join(str(ref["line"] + 1) for ref in references))
        )
        return errors
    ref = references[0]
    exact = next((token for token in ref["args"] if token in ref["exact"]), sorted(ref["exact"])[0])
    if ref["conditional"]:
        errors.append(
            "producer variable %s is consumed only conditionally at logical line %d; the exact producer must be the sole unconditional fetched URL"
            % (var, ref["line"] + 1)
        )
    errors.extend(
        _curl_shape_escape_errors(
            ref["shape"],
            "producer variable %s consumer at logical line %d" % (var, ref["line"] + 1),
        )
    )
    if ref["ref_count"] != 1 or ref["exact_count"] != 1:
        errors.append(
            "producer variable %s is referenced through a rewritten or repeated shell expansion at logical line %d"
            % (var, ref["line"] + 1)
        )
    if ref["command"] == "read_sentry":
        if ref["args"] != [exact]:
            errors.append(
                "producer variable %s is not the sole argument of its read_sentry consumption at logical line %d"
                % (var, ref["line"] + 1)
            )
    else:
        if ref["url_option_count"]:
            errors.append(
                "producer variable %s consumption carries --url at logical line %d; the fixed corpus uses exactly one positional URL"
                % (var, ref["line"] + 1)
            )
        if ref["positional"] != [exact]:
            errors.append(
                "producer variable %s is not the sole positional URL operand of its credentialed consumer at logical line %d"
                % (var, ref["line"] + 1)
            )
    return errors


def _inside_conditional_brace_group(tokens, index):
    """Whether token index is inside a `{ ...; }` group guarded by `||`.

    The fixed corpus uses that shape for error guards (`test || { ...; return 2; }`). Such a
    return is not unconditional evidence that the following constructor is dead. An
    unconditional group, or one guarded by `&&`, is not given that benefit: both are outside
    the simple reachability subset this scanner accepts.
    """
    active = []
    for token_index in range(index):
        token = tokens[token_index]
        if token == "{":
            active.append(token_index > 0 and tokens[token_index - 1] == "||")
        elif token == "}" and active:
            active.pop()
    return any(active)


def _unconditional_terminal_before(lines, index, control_map):
    """Whether an unconditional return/exit precedes this constructor in its scope."""
    ranges = _function_ranges(lines)
    function_range = _containing_function(ranges, index)
    start = function_range[1] + 1 if function_range else 0
    for line_index in range(start, index):
        if function_range is None and any(start_line <= line_index <= end_line for _name, start_line, end_line in ranges):
            continue
        for tokens, invocation in _line_invocations(lines[line_index], ("return", "exit")):
            if invocation["conditional"] or control_map[line_index].get(invocation["index"], False):
                continue
            if _inside_conditional_brace_group(tokens, invocation["index"]):
                continue
            return True
    return False


def _executable_constructor(lines, index, names=COMMAND_NAMES):
    line = lines[index]
    if not line.strip() or line.lstrip().startswith("#"):
        return False
    control_map = _control_conditional_map(lines)
    dead_map = _dead_control_conditional_map(lines)
    if _unconditional_terminal_before(lines, index, control_map):
        return False
    invocations = _line_invocations(line, names)
    if invocations:
        return any(
            not invocation["conditional"] and not dead_map[index].get(invocation["index"], False)
            for _tokens, invocation in invocations
        )
    match = ASSIGN_RE.match(line)
    if match:
        if dead_map[index].get(0, False):
            return False
        return _consumer_reference_index(lines, match.group(1), index, names) is not None
    return False


def _array_assignment_re(var):
    return re.compile(
        r"^\s*(?:(?:local|readonly|declare|typeset|export)\s+(?:-[A-Za-z]+\s+)*)?"
        r"%s\[[^]]+\]\+?=" % re.escape(var)
    )




def _line_command_candidates(line, command):
    """Return recognized command invocations plus conservative command-word candidates.

    Redirections may precede a simple command in shell even though the fixed corpus writes
    them after the argv. _command_start_index deliberately does not model that full grammar;
    for mutation/write builtins and producer expansions, an unrecognized command word is
    still safer to treat as a candidate than to skip. Exact-producer evidence uses the
    stricter _line_invocations path, so this broadening can only reject, never manufacture
    acceptance.
    """
    tokens = _shell_tokens(line)
    if tokens is None:
        return []
    invocations = _line_invocations(line, (command,))
    recognized = {invocation["index"] for _tokens, invocation in invocations}
    indexes = sorted(recognized | {i for i, token in enumerate(tokens) if token == command})
    return [(tokens, {"index": i}) for i in indexes]


def _command_args_for(line, command):
    out = []
    for tokens, invocation in _line_command_candidates(line, command):
        out.append(_command_args(tokens, invocation["index"]))
    return out


def _shell_target_base(token):
    match = re.fullmatch(r"([A-Za-z_][A-Za-z0-9_]*)(\[[^]]+\])?", token)
    if not match:
        return (None, False)
    return (match.group(1), bool(match.group(2)))


def _shell_target_is_variable(token, var):
    name, _subscript = _shell_target_base(token)
    return name == var


def _printf_assigns_variable(line, var):
    for args in _command_args_for(line, "printf"):
        if not args:
            continue
        if args[0] == "-v" and len(args) > 1 and _shell_target_is_variable(args[1], var):
            return True
        if args[0].startswith("-v") and _shell_target_is_variable(args[0][2:], var):
            return True
    return False


def _unset_assigns_variable(line, var):
    for args in _command_args_for(line, "unset"):
        rest = [token for token in args if not token.startswith("-")]
        if any(_shell_target_is_variable(token, var) for token in rest):
            return True
    return False


def _read_assigns_variable(line, var):
    for args in _command_args_for(line, "read"):
        if any(_shell_target_is_variable(token, var) for token in args):
            return True
    return False


def _mapfile_assigns_variable(line, var):
    for command in ("mapfile", "readarray"):
        for args in _command_args_for(line, command):
            if var in args:
                return True
    return False


SHELL_NAME_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


def _shell_write_assignment_events(line):
    """Approximate writes performed by shell input/output builtins.

    Ordinary assignments are parsed by _simple_assignment_events. printf -v, read, mapfile
    and readarray write variables without an `=` token, so they need a separate fixed-corpus
    dataflow projection. The parser is intentionally conservative: variable-shaped operands
    are treated as targets even when an obscure option would make one a value instead.
    Events carry the command token index so dataflow can order them against assignments and
    request invocations on the same logical line.
    """
    events = []
    refs = set(_var_refs_in_text(line))
    for tokens, invocation in _line_command_candidates(line, "printf"):
        args = _command_args(tokens, invocation["index"])
        if len(args) > 1 and args[0] == "-v":
            target, subscript = _shell_target_base(args[1])
            if target:
                events.append((target, False, refs, invocation["index"], subscript))
        elif args and args[0].startswith("-v"):
            target, subscript = _shell_target_base(args[0][2:])
            if target:
                events.append((target, False, refs, invocation["index"], subscript))
    for tokens, invocation in _line_command_candidates(line, "read"):
        args = _command_args(tokens, invocation["index"])
        targets = [_shell_target_base(token) for token in args]
        for target, subscript in targets:
            if target:
                events.append((target, False, refs, invocation["index"], subscript))
    for command in ("mapfile", "readarray"):
        for tokens, invocation in _line_command_candidates(line, command):
            args = _command_args(tokens, invocation["index"])
            targets = [token for token in args if SHELL_NAME_RE.fullmatch(token)]
            if targets:
                events.append((targets[-1], False, refs, invocation["index"], False))
    for tokens, invocation in _line_command_candidates(line, "[["):
        if "=~" in tokens[invocation["index"] + 1 :]:
            events.append(("BASH_REMATCH", False, refs, invocation["index"], True))
    return events


def _paren_close_count(token):
    if re.fullmatch(r"\)+(?:;+|[&|]+)?", token):
        return token.count(")")
    return 0


def _paren_open_count(token):
    if token in ("<(", ">("):
        return 1
    if re.fullmatch(r"\(+", token):
        return len(token)
    return 0


def _producer_invocation_expansion_token_indexes(tokens, command_index):
    """Return token indexes consumed by one invocation's expansion projection.

    shlex flattens `$(...)` into separate `$`, `(`, body, and `)` tokens. Treating every
    parenthesis as an argv terminator hides URL expressions inside command substitution,
    while treating none of them as structure would leak the following shell command into
    this one. Track the fixed-corpus parenthesis nesting just far enough to scan the whole
    substitution operand, then stop at the list operator or outer close that ends the
    invocation. This is deliberately conservative for redirection and process-substitution
    text too: a producer rewrite anywhere in the credentialed invocation is outside the
    accepted subset even when the exact host operand is also present.
    """
    indexes = []
    depth = 0
    index = command_index + 1
    list_boundaries = {";", ";;", ";;&", ";&", "&&", "||", "|", "&"}
    while index < len(tokens):
        token = tokens[index]
        if depth == 0 and token in list_boundaries:
            break
        closes = _paren_close_count(token)
        if depth == 0 and closes:
            break
        indexes.append(index)
        depth += _paren_open_count(token)
        if closes:
            depth = max(0, depth - closes)
            if depth == 0 and re.search(r"[;&|]", token):
                break
        index += 1
    return indexes


def _producer_invocation_expansion_tokens(tokens, command_index):
    return [
        tokens[index]
        for index in _producer_invocation_expansion_token_indexes(tokens, command_index)
    ]


def _words_carry_command_substitution(words):
    for index, token in enumerate(words):
        if "`" in token or "$(" in token:
            return True
        if token.endswith("$") and index + 1 < len(words) and words[index + 1] == "(":
            return True
    return False


def _command_substitution_spans(line):
    """Return (character-index, content) pairs for active shell command substitutions.

    shlex does not understand shell command substitution. This small lexer exists only to
    find substitution bodies whose quoting is active shell syntax (not single-quoted prose);
    the body is then scanned by the same fixed-corpus invocation projection. It deliberately
    treats unterminated or deeply irregular text as opaque rather than trying to evaluate it.
    """
    spans = []
    i = 0
    single = False
    double = False
    escaped = False
    while i < len(line):
        ch = line[i]
        if escaped:
            escaped = False
            i += 1
            continue
        if ch == "\\" and not single:
            escaped = True
            i += 1
            continue
        if ch == "'" and not double:
            single = not single
            i += 1
            continue
        if ch == '"' and not single:
            double = not double
            i += 1
            continue
        if single:
            i += 1
            continue
        if line.startswith("$(", i):
            start = i
            depth = 1
            j = i + 2
            inner_single = inner_double = inner_escaped = False
            while j < len(line) and depth:
                inner = line[j]
                if inner_escaped:
                    inner_escaped = False
                elif inner == "\\" and not inner_single:
                    inner_escaped = True
                elif inner == "'" and not inner_double:
                    inner_single = not inner_single
                elif inner == '"' and not inner_single:
                    inner_double = not inner_double
                elif not inner_single and not inner_double:
                    if inner == "(":
                        depth += 1
                    elif inner == ")":
                        depth -= 1
                j += 1
            if depth == 0:
                spans.append((start, line[start + 2 : j - 1]))
                i = j
                continue
            spans.append((start, line[start + 2 :]))
            break
        if ch == "`":
            start = i
            j = i + 1
            inner_escaped = False
            while j < len(line):
                if inner_escaped:
                    inner_escaped = False
                elif line[j] == "\\":
                    inner_escaped = True
                elif line[j] == "`":
                    break
                j += 1
            if j < len(line):
                spans.append((start, line[start + 1 : j]))
                i = j + 1
                continue
            spans.append((start, line[start + 1 :]))
            break
        i += 1
    return spans


def _producer_command_substitution_events(line, names):
    """Scan producer use hidden inside non-flattened command substitutions.

    `_surface_command_substitution_quotes` flattens the fixed whole-word shape, so rotate's
    exact `code="$(get "$u")"` is already visible as an ordinary invocation. Concatenated or
    backtick substitutions remain embedded in shlex tokens. Their command text still executes,
    but the fixed-corpus token projection cannot prove which words are the inner request's
    argv; any producer expansion in a substitution that also names a credentialed command is
    therefore opaque evidence and is rejected rather than read as exact.
    """
    tokens = _shell_tokens(line)
    if tokens is not None and not any("`" in token or "$(" in token for token in tokens):
        return []
    command_re = re.compile(
        r"(?<![A-Za-z0-9_])(?:" + "|".join(re.escape(name) for name in names) + r")(?![A-Za-z0-9_])"
    )
    events = []
    for start, content in _command_substitution_spans(line):
        if not content.strip() or command_re.search(content) is None:
            continue
        refs = set()
        for name, _nonexact in _var_expansions_in_text(content):
            refs.add(name)
        if refs:
            events.append((10**6 + start, refs, set(refs)))
    return events


def _producer_invocation_var_expansion_events(line, names=COMMAND_NAMES):
    events = []
    tokens = _shell_tokens(line)
    if tokens is None:
        command_re = re.compile(r"(?:^|[\s;|&{}()])(?:" + "|".join(re.escape(name) for name in names) + r")(?:\s|$)")
        if command_re.search(line):
            refs = set()
            nonexact_refs = set()
            for name, nonexact in _var_expansions_in_text(line):
                refs.add(name)
                if nonexact:
                    nonexact_refs.add(name)
            if "$(" in line or "`" in line:
                nonexact_refs.update(refs)
            events.append((10**6, refs, nonexact_refs))
        return events
    invocations = _line_invocations(line, names)
    recognized = {invocation["index"] for _tokens, invocation in invocations}
    candidate_indexes = sorted(recognized | {i for i, token in enumerate(tokens) if token in names})
    for index in candidate_indexes:
        refs = set()
        nonexact_refs = set()
        words = _producer_invocation_expansion_tokens(tokens, index)
        for token in words:
            for name, nonexact in _var_expansions_in_text(token):
                refs.add(name)
                if nonexact:
                    nonexact_refs.add(name)
        if _words_carry_command_substitution(words):
            nonexact_refs.update(refs)
        events.append((index, refs, nonexact_refs))
    events.extend(_producer_command_substitution_events(line, names))
    return events


def _producer_invocation_var_expansions(line, names=COMMAND_NAMES):
    refs = set()
    nonexact_refs = set()
    for _index, event_refs, event_nonexact_refs in _producer_invocation_var_expansion_events(line, names):
        refs.update(event_refs)
        nonexact_refs.update(event_nonexact_refs)
    return refs, nonexact_refs


def _producer_invocation_var_refs(line):
    return _producer_invocation_var_expansions(line)[0]


def _nameref_target_events(line):
    """Project declare/local/typeset -n targets in token order.

    A nameref is not a rewrite by itself, but once it points at a producer or a
    producer-derived variable an ordinary assignment to the reference writes through to
    that variable invisibly to lexical dataflow. The accepted fixed corpus therefore does
    not permit nameref declarations in producer-carrying files at all, whether their target
    is static, dynamic, or dependent on the reference's prior value.
    """
    if _shell_tokens(line) is None:
        if re.search(r"\b(?:declare|local|typeset)\b[^;\n]*\s-[^\s;]*n", line):
            return [(10**6, set(), set(), True)]
        return []
    events = []
    for command in ("declare", "local", "typeset"):
        for tokens, invocation in _line_command_candidates(line, command):
            args = _command_args(tokens, invocation["index"])
            nameref = any(
                token == "-n" or (token.startswith("-") and not token.startswith("--") and "n" in token[1:])
                for token in args
            )
            if not nameref:
                continue
            refs = set()
            literals = set()
            bare = False
            for token in args:
                parts = _assignment_token_parts(token)
                if parts:
                    rhs = token.split("=", 1)[1]
                    refs.update(_var_refs_in_text(rhs))
                    literals.add(rhs)
                elif SHELL_NAME_RE.fullmatch(token):
                    bare = True
            events.append((invocation["index"], refs, literals, bare))
    return events


def _shell_export_events(line):
    """Return variables marked for environment inheritance by export-like builtins."""
    tokens = _shell_tokens(line)
    if tokens is None:
        return []
    events = []
    for command in ("export", "declare", "typeset", "local"):
        for invocation_tokens, invocation in _line_command_candidates(line, command):
            args = _command_args(invocation_tokens, invocation["index"])
            exportish = command == "export" or any(
                token.startswith("-") and not token.startswith("--") and "x" in token[1:]
                for token in args
            )
            if not exportish:
                continue
            names = set()
            for token in args:
                parts = _assignment_token_parts(token)
                if parts:
                    names.add(parts[0])
                    continue
                name, _subscript = _shell_target_base(token)
                if name:
                    names.add(name)
            if names:
                events.append((invocation["index"], names, command))
    return events


def _producer_copy_closure(lines, var, assignment_index, seed_vars=(), names=COMMAND_NAMES):
    """Conservative closure of variables that may carry a copy of the producer.

    Unlike consumption ordering, export is a persistent shell attribute: `export T` before a
    later producer-derived assignment still puts that later value in child environments. The
    export check therefore uses an order-insensitive closure rooted at the constructor seeds.
    Request-output assignments are excluded by _assignment_event_copy_refs; a direct executable
    handoff inside their substitution is still rejected as its own untracked-channel event.
    """
    closure = {var}
    closure.update(seed_vars)
    changed = True
    while changed:
        changed = False
        for line_index in range(assignment_index, len(lines)):
            line = lines[line_index]
            for name, _append, refs, token_index, _subscript in (
                _simple_assignment_events(line) + _shell_write_assignment_events(line)
            ):
                if name in closure:
                    continue
                copy_refs = _assignment_event_copy_refs(line, name, token_index, refs, names)
                if copy_refs & closure:
                    closure.add(name)
                    changed = True
    return closure


def _builtin_assignment_mutates(line, var, allow_append=False):
    for command in ("export", "readonly", "declare", "local", "typeset"):
        for args in _command_args_for(line, command):
            for token in args:
                parts = _assignment_token_parts(token)
                if parts and parts[0] == var and not (allow_append and parts[1] == "+"):
                    return True
    return False


def _midline_assignment_mutates(line, var, allow_append=False, skip_first=False):
    tokens = _shell_tokens(line)
    if tokens is None:
        return True
    start = 0
    skipped_initial = False
    for i, token in enumerate(tokens):
        if token in SHELL_BOUNDARY_TOKENS:
            start = i + 1
            continue
        parts = _assignment_token_parts(token)
        if not parts or parts[0] != var or i < start:
            continue
        if skip_first and not skipped_initial:
            skipped_initial = True
            continue
        prefix = tokens[start:i]
        if all(_assignment_token(prev) or prev in ("command", "builtin") for prev in prefix):
            if not (allow_append and parts[1] == "+"):
                return True
    return False


def _post_assignment_mutates(line, var, allow_append=False):
    return (
        _midline_assignment_mutates(line, var, allow_append=allow_append, skip_first=True)
        or _printf_assigns_variable(line, var)
        or _unset_assigns_variable(line, var)
        or _read_assigns_variable(line, var)
        or _mapfile_assigns_variable(line, var)
        or _builtin_assignment_mutates(line, var, allow_append=allow_append)
    )


def _is_variable_mutation(line, var, allow_append=False):
    if var not in line:
        return False
    match = ASSIGN_RE.match(line)
    if match and match.group(1) == var:
        return not (allow_append and match.group(2) == "+")
    return (
        _array_assignment_re(var).match(line) is not None
        or _midline_assignment_mutates(line, var, allow_append=allow_append)
        or _printf_assigns_variable(line, var)
        or _unset_assigns_variable(line, var)
        or _read_assigns_variable(line, var)
        or _mapfile_assigns_variable(line, var)
        or _builtin_assignment_mutates(line, var, allow_append=allow_append)
    )


def _producer_mutations(lines, var, assignment_index, consumer_index, allow_append=False):
    mutations = []
    if _post_assignment_mutates(lines[assignment_index], var, allow_append=allow_append):
        mutations.append(assignment_index)
    for i in range(assignment_index + 1, consumer_index):
        if _is_variable_mutation(lines[i], var, allow_append=allow_append):
            mutations.append(i)
    if consumer_index != assignment_index and _is_variable_mutation(lines[consumer_index], var, allow_append=allow_append):
        mutations.append(consumer_index)
    return mutations


GENERAL_VAR_EXPANSION_RE = re.compile(
    r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)(?=[^A-Za-z0-9_])|([A-Za-z_][A-Za-z0-9_]*))"
)
SHELL_EXPANSION_RE = re.compile(
    r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)([^}]*)\}|([A-Za-z_][A-Za-z0-9_]*))"
)
POSITIONAL_EXPANSION_RE = re.compile(r"\$(?:\{[0-9@*][^}]*\}|[0-9@*])")


def _var_refs_in_text(text):
    return {plain or braced for braced, plain in GENERAL_VAR_EXPANSION_RE.findall(text)}


def _var_expansions_in_text(text):
    """Return (name, nonexact) pairs for plain and braced shell expansions.

    Only `$NAME` and exactly `${NAME}` are the fixed-corpus exact producer reference.
    Parameter-editing, substring, defaulting, case-editing, and subscript expansions all
    arrive here with non-empty text between the name and the closing brace and are a
    rewrite of the producer word even when the same primitive is only used to alter the
    dataset in a test fixture.
    """
    expansions = []
    for braced, suffix, plain in SHELL_EXPANSION_RE.findall(text):
        if plain:
            expansions.append((plain, False))
        else:
            expansions.append((braced, suffix != ""))
            if suffix:
                for nested in _var_refs_in_text(suffix):
                    expansions.append((nested, True))
    return expansions


def _assignment_token_has_subscript(token):
    return re.match(r"^[A-Za-z_][A-Za-z0-9_]*\[", token) is not None


def _simple_assignment_events(line):
    """Extract simple shell assignment dataflow from one logical line.

    The returned events are (name, append, referenced-names, token-index, subscript)
    quintuples in token order. This is deliberately fixed-corpus lexical dataflow:
    unparseable lines and shell write builtins are handled by conservative projections,
    while ordinary assignments here let the scanner identify derivation from the pinned
    producer; assignment-shaped text is never allowed to clear that derivation. Command
    substitution can carry a prefix or
    suffix (`x$(...)`, `$(...)x`); because shlex flattens substitution parentheses, the
    projection scans the substitution body and the remainder of that shell command rather
    than only the exact `VAR=$(` shape.
    """
    tokens = _shell_tokens(line)
    if tokens is None:
        events = []
        assignment_re = re.compile(
            r"(?<![A-Za-z0-9_])([A-Za-z_][A-Za-z0-9_]*)(\[[^]]+\])?(\+?)="
        )
        for match in assignment_re.finditer(line):
            refs = set(_var_refs_in_text(line[match.end() :]))
            events.append((match.group(1), match.group(3) == "+", refs, match.start(), bool(match.group(2))))
        return events

    events = []
    list_boundaries = {";", ";;", ";;&", ";&", "&&", "||", "|", "&"}
    for i, token in enumerate(tokens):
        parts = _assignment_token_parts(token)
        if not parts:
            continue
        name, op = parts
        rhs = token.split("=", 1)[1]
        refs = set(_var_refs_in_text(rhs))
        if rhs.endswith("$") and i + 1 < len(tokens) and tokens[i + 1] == "(":
            depth = 1
            j = i + 2
            while j < len(tokens) and depth:
                refs.update(_var_refs_in_text(tokens[j]))
                depth += _paren_open_count(tokens[j])
                depth -= _paren_close_count(tokens[j])
                j += 1
            while j < len(tokens) and tokens[j] not in list_boundaries:
                refs.update(_var_refs_in_text(tokens[j]))
                if tokens[j] in ("then", "do", "done", "fi", "else", "elif"):
                    break
                j += 1
        elif rhs == "" and i + 1 < len(tokens) and tokens[i + 1] == "(":
            depth = 1
            j = i + 2
            while j < len(tokens) and depth:
                refs.update(_var_refs_in_text(tokens[j]))
                depth += _paren_open_count(tokens[j])
                depth -= _paren_close_count(tokens[j])
                j += 1
        if "`" in rhs and not (len(rhs) > 1 and rhs.endswith("`")):
            for token in tokens[i + 1 :]:
                refs.update(_var_refs_in_text(token))
                if "`" in token:
                    break
        events.append((name, op == "+", refs, i, _assignment_token_has_subscript(token)))
    return events


def _untracked_shell_channel_events(line, names=COMMAND_NAMES):
    """Return expansions that leave the scanner's fixed shell dataflow channel.

    Lexical dataflow can follow assignments and the fixed curl facade argv. It cannot follow a
    value once that value is handed to an arbitrary executable or shell function: the receiver
    may copy it through positional parameters, write it to a file, or transform it in a child
    process and return a laundered string with no later producer expansion in the parent. In
    the accepted fixed subset a producer or producer-derived value therefore appears only in
    assignments, fixed request invocations, non-copying case/test inspection, loop bindings,
    array literals, and terminal stdout/stderr reporting. Events are (token-index,
    referenced-names, command) triples so ordering with assignments is preserved.
    """
    tokens = _shell_tokens(line)
    if tokens is None:
        return []

    segments = []
    current = []
    current_start = 0
    context_stack = []

    def flush(end_depth_context):
        nonlocal current, current_start
        if current:
            segments.append((current_start, end_depth_context, current))
            current = []

    for index, token in enumerate(tokens):
        if _shell_boundaryish_token(token) or token in ("(", ")"):
            flush(context_stack[-1] if context_stack else None)
            closes = _paren_close_count(token)
            for _ in range(closes):
                if context_stack:
                    context_stack.pop()
            opens = _paren_open_count(token)
            for _ in range(opens):
                if token in ("<(", ">("):
                    context_stack.append("process")
                elif token == "(":
                    previous = tokens[index - 1] if index else ""
                    previous_parts = _assignment_token_parts(previous)
                    if previous_parts and previous.split("=", 1)[1] == "":
                        context_stack.append("array")
                    elif previous == "$" or previous.endswith("$"):
                        context_stack.append("command")
                    else:
                        context_stack.append("group")
                else:
                    context_stack.append("group")
            continue
        if not current:
            current_start = index
        current.append((index, token))
    flush(context_stack[-1] if context_stack else None)

    inspection_commands = {"case", "for", "[", "test", "[["}
    output_builtins = {"printf", "echo"}
    pipe_or_file_output = False
    for index, token in enumerate(tokens):
        if token in {"|", ">", ">>", "&>", "&>>", "<(", ">("}:
            pipe_or_file_output = True
        elif token == ">&" and index + 1 < len(tokens) and tokens[index + 1] not in {"1", "2"}:
            pipe_or_file_output = True
    events = []
    for segment_start, segment_context, segment in segments:
        refs = set()
        first_ref_index = None
        for token_index, token in segment:
            token_refs = _var_refs_in_text(token)
            if token_refs and first_ref_index is None:
                first_ref_index = token_index
            refs.update(token_refs)
        if not refs:
            continue
        if segment_context == "array":
            continue

        command = None
        for _token_index, token in segment:
            if _assignment_token(token) or token == "builtin":
                continue
            if token == "command":
                continue
            command = token
            break
        if command is None:
            if all(_assignment_token(token) for _token_index, token in segment):
                continue
            events.append((first_ref_index if first_ref_index is not None else segment_start, refs, "bare expansion"))
            continue
        if command in names or command in inspection_commands:
            continue
        # echo/printf are terminal sinks at top level, and their output is already tracked when
        # a command substitution assignment captures it. Once piped, redirected to a file, or
        # nested in process substitution, that output becomes an invisible channel instead.
        if command in output_builtins and segment_context != "process" and not pipe_or_file_output:
            continue
        events.append((first_ref_index if first_ref_index is not None else segment_start, refs, command))
    return events


def _producer_invocation_shape_errors(line, token_index, label):
    """Apply the fixed curl channel shape to a producer-consuming invocation."""
    tokens = _shell_tokens(line)
    if tokens is None or token_index >= len(tokens) or tokens[token_index] not in CURL_LIKE_NAMES:
        return []
    shape = _curl_shape(tokens, token_index)
    return _curl_shape_escape_errors(shape, label)


def _assignment_event_copy_refs(line, name, token_index, fallback_refs, names=COMMAND_NAMES):
    """Producer-copy references in one assignment event, excluding request output.

    A command-substitution assignment such as `RESP=$(curl ... "$URL")` references the
    producer because the request does, but the value assigned to RESP is the response body,
    not a copy of the producer. The ordinary dataflow pass still treats that value as
    sensitive for request consumption. For untracked-copy channels, however, only literal
    assignment text (including array literals) propagates the producer-copy relation; any
    executable inside the substitution that receives the producer is rejected as its own
    untracked channel event.
    """
    tokens = _shell_tokens(line)
    if tokens is None or token_index >= len(tokens):
        return set(fallback_refs)
    token = tokens[token_index]
    parts = _assignment_token_parts(token)
    if not parts or parts[0] != name:
        return set(fallback_refs)
    rhs = token.split("=", 1)[1]
    if rhs.endswith("$") and token_index + 2 < len(tokens) and tokens[token_index + 1] == "(":
        depth = 1
        body_start = token_index + 2
        body_end = body_start
        while body_end < len(tokens) and depth:
            depth += _paren_open_count(tokens[body_end])
            depth -= _paren_close_count(tokens[body_end])
            body_end += 1
        body_limit = max(body_start, body_end - 1)
        covered = set()
        for _invocation_tokens, invocation in _line_invocations(line, names):
            if body_start <= invocation["index"] < body_limit:
                covered.update(
                    index
                    for index in _producer_invocation_expansion_token_indexes(tokens, invocation["index"])
                    if body_start <= index < body_limit
                )
        refs = set(_var_refs_in_text(rhs))
        for index in range(body_start, body_limit):
            if index not in covered:
                refs.update(_var_refs_in_text(tokens[index]))
        return refs
    if "`" in rhs:
        return set(fallback_refs)
    if rhs == "" and token_index + 1 < len(tokens) and tokens[token_index + 1] == "(":
        refs = set()
        depth = 1
        index = token_index + 2
        while index < len(tokens) and depth:
            refs.update(_var_refs_in_text(tokens[index]))
            depth += _paren_open_count(tokens[index])
            depth -= _paren_close_count(tokens[index])
            index += 1
        return refs
    return _var_refs_in_text(rhs)


def _nonlocal_function_reference_line(lines, var):
    """First nonlocal function-body reference to var, if any.

    Function bodies are reached at invocation time, not in file order. A global producer or
    producer-derived variable referenced in a body defined before the constructor can therefore
    carry the pinned value once the function is invoked later, even though straight-line
    dataflow has not reached the constructor yet. The fixed corpus declares in-function
    producers local, so nonlocal function-body references are outside the accepted subset.
    """
    for function_range in _function_ranges(lines):
        if _function_declares_local(lines, function_range, var):
            continue
        _name, start, end = function_range
        for line_index in range(start, end + 1):
            if var in _var_refs_in_text(lines[line_index]):
                return line_index
    return None


def _producer_dataflow_rewrite_errors(lines, var, assignment_index, names=COMMAND_NAMES, seed_vars=(), heredoc_bodies=None):
    """Reject direct or intermediate dataflow rewrites of a pinned producer.

    The constructor seals the producer variable: a later ordinary assignment, append,
    subscript write, self-derived write, export-to-child-environment mark, or
    printf/read/mapfile/unset write is outside the
    accepted subset even when the new text is independent and even when it sits inside a
    conditional branch. A producer-derived intermediate is likewise sticky: an independent
    later assignment may be a legitimate ordinary variable reuse in shell, but this fixed
    corpus does not use that shape after tainting and the scanner cannot prove the overwrite
    dominates every path. A tainted intermediate may not be consumed by curl or one of the
    curl facades at all: the dataset-only probe is a rewrite to spans, but the same primitive
    can rewrite the host and carry the pinned bearer credential off-domain. Handing any tainted
    value to an arbitrary executable or shell function is likewise outside the tracked subset:
    positional parameters, child-process output, and files are not lexical shell dataflow.

    Dataflow is ordered inside each logical line. Folding `&&` or backslash continuations
    must not make an assignment invisible merely because its consumer shares the line, and
    the constructor line itself is in scope after its initial producer assignment. Only the
    first non-append assignment to the constructor variable on that first line is skipped;
    later assignments and invocations are processed in shell token order.
    """
    nonlocal_function_line = _nonlocal_function_reference_line(lines, var)
    if nonlocal_function_line is not None:
        return [
            "producer variable %s leaves fixed shell dataflow through a nonlocal function body at logical line %d"
            % (var, nonlocal_function_line + 1)
        ]

    for nameref_line_index, nameref_line in enumerate(lines):
        if _nameref_target_events(nameref_line):
            return [
                "producer variable %s is rewritten through a shell nameref or fixed-corpus dataflow at logical line %d"
                % (var, nameref_line_index + 1)
            ]

    tainted = {var}
    tainted.update(seed_vars)
    copy_tainted = set(tainted)
    exported_copy_closure = _producer_copy_closure(lines, var, assignment_index, seed_vars, names)
    for export_line_index in range(len(lines)):
        for _token_index, exported_names, export_command in _shell_export_events(lines[export_line_index]):
            exported_tainted = sorted(exported_names & exported_copy_closure)
            if exported_tainted:
                return [
                    "producer-derived value(s) %s from %s leave fixed shell dataflow through %s at logical line %d"
                    % (", ".join(exported_tainted), var, export_command, export_line_index + 1)
                ]

    for i in range(assignment_index, len(lines)):
        line = lines[i]
        if (
            _printf_assigns_variable(line, var)
            or _unset_assigns_variable(line, var)
            or _read_assigns_variable(line, var)
            or _mapfile_assigns_variable(line, var)
        ):
            return [
                "producer variable %s is rewritten through its own expansion or fixed-corpus dataflow at logical line %d"
                % (var, i + 1)
            ]

        actions = []
        for name, append, refs, token_index, subscript in _simple_assignment_events(line) + _shell_write_assignment_events(line):
            actions.append((token_index, "assignment", name, append, refs, subscript))
        tokens = _shell_tokens(line)
        if tokens is not None:
            for name, refs, token_index in _loop_variable_bindings(tokens):
                actions.append((token_index, "assignment", name, False, refs, False))
        for token_index, refs, nonexact_refs in _producer_invocation_var_expansion_events(line, names):
            actions.append((token_index, "invocation", refs, nonexact_refs, None, None))
        for token_index, refs, channel in _untracked_shell_channel_events(line, names):
            actions.append((token_index, "channel", refs, channel, None, None))
        heredoc_refs = set()
        for body_line in (heredoc_bodies or {}).get(i, []):
            heredoc_refs.update(_var_refs_in_text(body_line))
        if heredoc_refs:
            actions.append((10**6, "channel", heredoc_refs, "here-doc body", None, None))
        actions.sort(key=lambda action: action[0])

        skipped_constructor = i != assignment_index
        for action in actions:
            if action[1] == "channel":
                _token_index, _kind, channel_refs, channel, _unused, _unused2 = action
                channel_tainted = sorted(channel_refs & copy_tainted)
                if channel_tainted:
                    return [
                        "producer-derived value(s) %s from %s leave fixed shell dataflow through an untracked shell channel at logical line %d"
                        % (", ".join(channel_tainted), var, i + 1)
                    ]
                continue
            if action[1] == "invocation":
                _token_index, _kind, invocation_refs, invocation_nonexact_refs, _unused, _unused2 = action
                producer_refs = invocation_refs & tainted
                if producer_refs:
                    shape_errors = _producer_invocation_shape_errors(
                        line,
                        action[0],
                        "producer-consuming curl at logical line %d" % (i + 1),
                    )
                    if shape_errors:
                        return shape_errors
                nonexact_tainted = sorted(invocation_nonexact_refs & tainted)
                if nonexact_tainted:
                    return [
                        "producer variable(s) %s derived from %s are consumed through non-exact shell expansion(s) at logical line %d"
                        % (", ".join(nonexact_tainted), var, i + 1)
                    ]
                tainted_consumed = sorted((invocation_refs & tainted) - {var})
                if tainted_consumed:
                    return [
                        "producer-derived intermediate variable(s) %s from %s are consumed by a fixed-corpus request at logical line %d"
                        % (", ".join(tainted_consumed), var, i + 1)
                    ]
                continue

            _token_index, _kind, name, append, refs, subscript = action
            if not skipped_constructor and name == var and not append:
                skipped_constructor = True
                continue
            derives = bool(refs & tainted)
            if name == var:
                return [
                    "producer variable %s is rewritten through its own expansion or fixed-corpus dataflow at logical line %d"
                    % (var, i + 1)
                ]
            if derives:
                was_tainted = name in tainted
                tainted.add(name)
                if not was_tainted:
                    function_line = _nonlocal_function_reference_line(lines, name)
                    if function_line is not None:
                        return [
                            "producer-derived intermediate variable %s from %s leaves fixed shell dataflow through a nonlocal function body at logical line %d"
                            % (name, var, function_line + 1)
                        ]
                copy_refs = _assignment_event_copy_refs(line, name, action[0], refs, names)
                if copy_refs & copy_tainted:
                    copy_tainted.add(name)
    loop_error = _loop_dataflow_rewrite_errors(lines, var, assignment_index, names, seed_vars, heredoc_bodies)
    if loop_error:
        return [loop_error]
    return []

def _assignment_rhs_is_command_substitution(tokens, var):
    if tokens is None:
        return False
    for index, token in enumerate(tokens):
        parts = _assignment_token_parts(token)
        if not parts or parts[0] != var:
            continue
        rhs = token.split("=", 1)[1]
        if "`" in rhs or "$(" in rhs:
            return True
        if index + 1 < len(tokens) and tokens[index + 1] == "(" and (rhs == "" or rhs.endswith("$")):
            return True
        return False
    return False


def _producer_binding_errors(lines, constructor_index, names=COMMAND_NAMES, heredoc_bodies=None):
    errors = []
    match = ASSIGN_RE.match(lines[constructor_index])
    if not match:
        return errors
    var = match.group(1)
    if _assignment_rhs_is_command_substitution(_shell_tokens(lines[constructor_index]), var):
        return errors
    errors.extend(_producer_reference_errors(lines, var, constructor_index, names))
    errors.extend(_producer_dataflow_rewrite_errors(lines, var, constructor_index, names, heredoc_bodies=heredoc_bodies))
    consumer = _consumer_reference_index(lines, var, constructor_index, names)
    if consumer is None:
        return errors
    mutations = _producer_mutations(lines, var, constructor_index, consumer)
    if mutations:
        errors.append(
            "producer variable %s is reassigned before consumption at logical line(s) %s"
            % (var, ", ".join(str(j + 1) for j in mutations))
        )
    return errors


def _org_events_constructors(lines, require_consumer=True, names=COMMAND_NAMES):
    indexes = []
    for i, line in enumerate(lines):
        if "/organizations/" not in line or "/events/" not in line:
            continue
        if require_consumer and not _executable_constructor(lines, i, names):
            continue
        if not require_consumer and (not line.strip() or line.lstrip().startswith("#")):
            continue
        indexes.append(i)
    return indexes


def _dataset_key_count(line):
    return len(DATASET_RE.findall(_selector_text(line)))



ALLOWED_SENTRY_HOSTS = {"sentry.io", "de.sentry.io", "jikigai-eu.sentry.io"}
LITERAL_VAR_RE = re.compile(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))")


def _literal_assignment_values(lines):
    """Unique literal simple-assignment values visible to the fixed-corpus resolver."""
    assignments = {}
    for line in lines:
        tokens = _shell_tokens(line)
        if tokens is None:
            continue
        for token in tokens:
            parts = _assignment_token_parts(token)
            if not parts:
                continue
            name, _op = parts
            rhs = token.split("=", 1)[1]
            assignments.setdefault(name, []).append(rhs)
    literals = {}
    for name, values in assignments.items():
        if len(values) == 1 and values[0] and "$" not in values[0] and "`" not in values[0]:
            literals[name] = values[0]
    return literals


def _resolve_literal_shell_vars(expression, literals):
    """Resolve unique literal variables, leaving dynamic/defaulted expressions opaque."""
    resolved = expression
    for _ in range(8):
        changed = False

        def replace(match):
            nonlocal changed
            name = match.group(1) or match.group(2)
            if name not in literals:
                return match.group(0)
            changed = True
            return literals[name]

        resolved = LITERAL_VAR_RE.sub(replace, resolved)
        if not changed:
            break
    return resolved


def _first_line_containing(lines, fragment, start=0):
    for index in range(start, len(lines)):
        stripped = lines[index].strip()
        if not stripped or stripped.startswith("#"):
            continue
        if fragment in lines[index]:
            return index
    return None


def _first_line_with_exact_text(lines, text, start=0):
    for index in range(start, len(lines)):
        if lines[index].strip() == text:
            return index
    return None



def _mutations_after_assignment(lines, var, assignment_index, end_index):
    return [
        i
        for i in range(assignment_index + 1, end_index + 1)
        if _is_variable_mutation(lines[i], var)
    ]



def _control_stack_at(lines, target_index):
    """Control frames and branch choices enclosing target_line in the fixed subset."""
    openers = {"if": "if", "while": "loop", "until": "loop", "for": "loop", "select": "loop", "case": "case"}
    closers = {"fi": "if", "done": "loop", "esac": "case"}
    stack = []
    for line_index in range(target_index):
        tokens = _shell_tokens(lines[line_index])
        if tokens is None:
            continue
        for token_index, token in enumerate(tokens):
            if _command_start_index(tokens, token_index) != token_index:
                continue
            if token in openers:
                stack.append((openers[token], line_index, 0))
            elif token in ("else", "elif"):
                for depth in range(len(stack) - 1, -1, -1):
                    if stack[depth][0] == "if":
                        kind, opener, branch = stack[depth]
                        stack[depth] = (kind, opener, branch + 1)
                        break
            elif token in closers:
                wanted = closers[token]
                for depth in range(len(stack) - 1, -1, -1):
                    if stack[depth][0] == wanted:
                        del stack[depth]
                        break
    return tuple(stack)


def _guard_dominates(lines, guard_index, constructor_index):
    """Whether a guard executes on every fixed-subset path to a constructor.

    The guard may share the constructor's enclosing branches (the anthropic cross-check is
    inside the token-usable else branch), but it may not be in a sibling branch, and the
    constructor may not sit inside the guard's own rejecting if/case body.
    """
    guard_stack = _control_stack_at(lines, guard_index)
    constructor_stack = _control_stack_at(lines, constructor_index)
    if any(opener == guard_index for _kind, opener, _branch in constructor_stack):
        return False
    return constructor_stack[: len(guard_stack)] == guard_stack


def _runtime_pinned_destination_guard(lines):
    """The finite ordered runtime guard used by env-overridable regional-host callers."""
    pin_index = _first_line_with_exact_text(lines, 'readonly API_HOST_PINNED="de.sentry.io"')
    equality_index = _first_line_with_exact_text(
        lines, 'if [[ "$ORG" != "$ORG_PINNED" || "$API_HOST" != "$API_HOST_PINNED" ]]; then'
    )
    constructor_index = _first_line_containing(lines, 'URL="https://${API_HOST}/api/0/organizations/')
    if pin_index is None or equality_index is None or constructor_index is None:
        return False
    if not _guard_dominates(lines, equality_index, constructor_index):
        return False
    case_index = _first_line_with_exact_text(lines, 'case "$URL" in', constructor_index + 1)
    if case_index is None:
        return False
    pattern_index = _first_line_with_exact_text(
        lines, '"https://de.sentry.io/api/0/organizations/jikigai-eu/"*) ;;', case_index + 1
    )
    consumer_index = _first_line_containing(lines, '_sentry_get', case_index + 1)
    if consumer_index is not None and not _guard_dominates(lines, case_index, consumer_index):
        return False
    ordered = (
        pin_index < equality_index < constructor_index < case_index
        and pattern_index is not None
        and consumer_index is not None
        and pattern_index < consumer_index
    )
    if not ordered:
        return False
    for var, start in (("ORG_PINNED", pin_index), ("API_HOST_PINNED", pin_index)):
        if _mutations_after_assignment(lines, var, start, equality_index):
            return False
    for var in ("ORG", "API_HOST"):
        if any(_is_variable_mutation(lines[i], var) for i in range(equality_index + 1, constructor_index + 1)):
            return False
    return True


def _runtime_pinned_org_host_guard(lines):
    """The finite ordered upfront guard used by env-overridable org-subdomain callers."""
    host_pin = _first_line_with_exact_text(lines, 'readonly SENTRY_HOST_PINNED="jikigai-eu.sentry.io"')
    org_pin = _first_line_with_exact_text(lines, 'readonly SENTRY_ORG_PINNED="jikigai-eu"')
    assignment = _first_line_with_exact_text(lines, 'SENTRY_HOST="${SENTRY_API_HOST:-$SENTRY_HOST_PINNED}"')
    guard = _first_line_with_exact_text(
        lines, 'if [[ "$SENTRY_HOST" != "$SENTRY_HOST_PINNED" || "$SENTRY_ORG" != "$SENTRY_ORG_PINNED" ]]; then'
    )
    constructor = _first_line_containing(lines, 'https://${SENTRY_HOST}/api/0/organizations/')
    ordered = (
        host_pin is not None
        and org_pin is not None
        and assignment is not None
        and guard is not None
        and constructor is not None
        and host_pin < assignment < guard < constructor
        and org_pin < guard
    )
    if not ordered or not _guard_dominates(lines, guard, constructor):
        return False
    if _mutations_after_assignment(lines, "SENTRY_HOST_PINNED", host_pin, guard):
        return False
    if _mutations_after_assignment(lines, "SENTRY_ORG_PINNED", org_pin, guard):
        return False
    return not any(
        _is_variable_mutation(lines[i], "SENTRY_HOST") or _is_variable_mutation(lines[i], "SENTRY_ORG")
        for i in range(guard + 1, constructor + 1)
    )

def _constructor_host_input_refs(expression):
    """Exact variables that can contribute to the scheme/host portion of a constructor."""
    cuts = [
        index
        for marker in ("/api/0/", "/organizations/", "/projects/")
        for index in [expression.find(marker)]
        if index >= 0
    ]
    prefix = expression[: min(cuts)] if cuts else expression
    return set(_var_refs_in_text(prefix))


def _variable_assignment_entries(lines, var):
    entries = []
    for index, line in enumerate(lines):
        tokens = _shell_tokens(line)
        if tokens is None:
            continue
        for token in tokens:
            parts = _assignment_token_parts(token)
            if parts is not None and parts[0] == var:
                entries.append((index, token))
    return entries


def _line_marks_variable_readonly(line, var):
    tokens = _shell_tokens(line)
    if not tokens or tokens[0] != "readonly":
        return False
    return any(
        (parts := _assignment_token_parts(token)) is not None and parts[0] == var
        for token in tokens[1:]
    )


def _constructor_host_input_seal_errors(lines, expression, constructor_index, label):
    """Seal literal host-input variables against fixed-shell rewrite channels."""
    errors = []
    nameref_lines = []
    if constructor_index is not None:
        nameref_lines = [
            i
            for i in range(constructor_index + 1)
            if _nameref_target_events(lines[i])
        ]
    for var in sorted(_constructor_host_input_refs(expression)):
        entries = _variable_assignment_entries(lines, var)
        if len(entries) != 1:
            errors.append(
                "%s: constructor host input %s is assigned %d time(s); exactly one fixed literal assignment is required"
                % (label, var, len(entries))
            )
            continue
        assignment_index = entries[0][0]
        if nameref_lines and not _line_marks_variable_readonly(lines[assignment_index], var):
            errors.append(
                "%s: constructor host input %s leaves fixed shell dataflow through a shell nameref at logical line(s) %s"
                % (label, var, ", ".join(str(i + 1) for i in nameref_lines))
            )
            continue
        if constructor_index is not None:
            if not assignment_index < constructor_index:
                errors.append(
                    "%s: constructor host input %s is not assigned before its credentialed constructor"
                    % (label, var)
                )
                continue
            mutations = _mutations_after_assignment(lines, var, assignment_index, constructor_index)
            if mutations:
                errors.append(
                    "%s: constructor host input %s is rewritten before the credentialed constructor at logical line(s) %s"
                    % (label, var, ", ".join(str(i + 1) for i in mutations))
                )
    return errors


def _constructor_host_errors(lines, expression, label, constructor_index=None):
    """Require the credentialed constructor origin to remain on a pinned Sentry host.

    The endpoint needle begins at `/organizations/`, so without resolving constructor inputs
    a mutation of `API`/`ORG_HOST`/an inline scheme-host can move the bearer off-domain while
    leaving every dataset and endpoint assertion green. The fixed corpus uses exactly three
    Sentry origins; env-overridable regional callers are accepted only with their measured
    runtime pin guard intact.
    """
    literals = _literal_assignment_values(lines)
    resolved = _resolve_literal_shell_vars(expression, literals)
    match = re.match(r"https://([^/]+)", resolved)
    if (
        expression.startswith(("https://${API_HOST}/", "https://$API_HOST/"))
        and _runtime_pinned_destination_guard(lines)
    ):
        return []
    if (
        expression.startswith(("https://${SENTRY_HOST}/", "https://$SENTRY_HOST/"))
        and _runtime_pinned_org_host_guard(lines)
    ):
        return []
    seal_errors = _constructor_host_input_seal_errors(lines, expression, constructor_index, label)
    if match and match.group(1) in ALLOWED_SENTRY_HOSTS:
        return seal_errors
    return seal_errors + [
        "%s: credentialed constructor host expression %r does not resolve to a pinned Sentry host"
        % (label, expression[:120])
    ]


def _producer_assignment_endpoint_errors(lines, constructor_index, label, needle):
    """Require an assignment-only producer constructor to carry the needle in its own RHS.

    Command-output assignments such as code=$(curl ...) are inline constructors and are
    checked against their positional curl operand instead. Without this distinction, text in
    a sibling echo/printf argument on the assignment line could masquerade as the producer's
    endpoint while the variable consumed by curl carried a different URL.
    """
    match = ASSIGN_RE.match(lines[constructor_index])
    if not match or _curl_shapes_on_line(lines[constructor_index]):
        return []
    var = match.group(1)
    tokens = _shell_tokens(lines[constructor_index])
    if tokens is None:
        return ["%s: producer assignment is outside the fixed shell token subset" % label]
    assignments = [
        token
        for token in tokens
        if (_assignment_token_parts(token) or (None, None))[0] == var
    ]
    if len(assignments) != 1:
        return [
            "%s: producer variable %s is assigned %d time(s) on its constructor line; exactly one fixed assignment is required"
            % (label, var, len(assignments))
        ]
    rhs = assignments[0].split("=", 1)[1]
    if needle not in rhs:
        return [
            "%s: producer variable %s does not carry the pinned organization-events endpoint in its assignment RHS"
            % (label, var)
        ]
    return _constructor_host_errors(lines, rhs, label, constructor_index)


def _inline_constructor_shape_errors(lines, constructor_index, label, needle):
    """Confine an inline constructor invocation to one positional request URL.

    Variable producers are bound by _producer_reference_errors. Inline constructors need the
    analogous check on their own line: --url and additional positional URL operands are both
    request-producing channels in curl, so neither is part of the fixed accepted subset.
    """
    errors = []
    shapes = _curl_shapes_on_line(lines[constructor_index])
    if not shapes:
        return errors
    if len(shapes) != 1:
        errors.append(
            "%s: inline constructor carries %d curl/helper invocations; exactly one is required"
            % (label, len(shapes))
        )
        return errors
    shape = shapes[0]
    if shape["conditional"]:
        errors.append("%s: inline constructor curl invocation is conditional" % label)
    errors.extend(_curl_shape_escape_errors(shape, "%s: inline constructor" % label))
    if shape["explicit_method"] or shape["body_write"]:
        errors.append("%s: inline constructor carries an explicit method/body-write mode" % label)
    if shape["url_option_count"]:
        errors.append("%s: inline constructor carries --url outside the fixed positional-URL subset" % label)
    if len(shape["positional"]) != 1:
        errors.append(
            "%s: inline constructor carries %d positional URL operand(s); exactly one is required"
            % (label, len(shape["positional"]))
        )
    elif needle not in shape["positional"][0]:
        errors.append(
            "%s: inline constructor's sole positional operand is not the pinned organization-events URL"
            % label
        )
    else:
        errors.extend(_constructor_host_errors(lines, shape["positional"][0], label, constructor_index))
    return errors


def _scan_direct(path, needle, want):
    lines, heredoc_bodies = _logical_lines_and_heredocs(path)
    errors = []
    expected_match = re.search(r"[?&]dataset=([^&\s]+)", needle)
    if expected_match:
        _check_dataset_cardinality(lines, expected_match.group(1), int(want), errors, path, heredoc_bodies)
    constructors = _org_events_constructors(lines)
    matches = [i for i in constructors if needle in lines[i]]
    exact_count = sum(lines[i].count(needle) for i in matches)
    if exact_count != want:
        errors.append(
            "wanted %s executable constructor occurrence(s) of exact endpoint fragment %s, found %s"
            % (want, needle, exact_count)
        )
    if len(constructors) != want:
        errors.append(
            "wanted exactly %s executable organization /events/ constructor(s), found %s"
            % (want, len(constructors))
        )
    for i in constructors:
        count = _dataset_key_count(lines[i])
        if count != 1:
            errors.append(
                "constructor line %s has %s dataset query keys; exactly one is required"
                % (i + 1, count)
            )
        errors.extend(_producer_binding_errors(lines, i, heredoc_bodies=heredoc_bodies))
        errors.extend(_producer_assignment_endpoint_errors(lines, i, path, needle))
        errors.extend(_inline_constructor_shape_errors(lines, i, path, needle))
    if any(re.search(r"_sentry_get\s*\(\)\s*\{", line) for line in lines):
        errors.extend(
            _helper_positional_errors(
                lines,
                "_sentry_get",
                "$@",
                "_sentry_get does not forward its variadic arguments to curl as exact $@",
            )
        )
    return errors


def scan_direct(path, needle, want):
    return _scan_direct(path, needle, int(want))


def scan_control(path, needle, want):
    base = path.rsplit("/", 1)[-1]
    if base != "dispatch-recovery-sweeper-11211.sh":
        return _scan_direct(path, needle, int(want))

    lines, heredoc_bodies = _logical_lines_and_heredocs(path)
    errors = []
    _check_dataset_cardinality(lines, "errors", 2, errors, path, heredoc_bodies)
    constructors = _org_events_constructors(lines, names=DISPATCH_COMMAND_NAMES)
    if len(constructors) != 2:
        errors.append(
            "dispatch control wanted exactly 2 executable organization /events/ constructors, found %s"
            % len(constructors)
        )
    exact = [
        "/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent%20op%3Ainngest-enqueue&start=2026-10-26T00%3A00%3A00&end=${END_ISO}&dataset=errors&per_page=100&field=id&field=timestamp",
        "/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent%20op%3Ainngest-replay-stale&start=2026-10-26T00%3A00%3A00&end=${END_ISO}&dataset=errors&per_page=100&field=id&field=timestamp",
    ]
    for fragment in exact:
        count = sum(1 for i in constructors if fragment in lines[i])
        if count != 1:
            errors.append("dispatch control wanted exactly one constructor carrying %s, found %s" % (fragment, count))
    for i in constructors:
        count = _dataset_key_count(lines[i])
        if count != 1:
            errors.append("dispatch constructor line %s has %s dataset query keys" % (i + 1, count))
        errors.extend(_producer_binding_errors(lines, i, DISPATCH_COMMAND_NAMES, heredoc_bodies=heredoc_bodies))
        errors.extend(_producer_assignment_endpoint_errors(lines, i, "dispatch control", needle))
        errors.extend(_inline_constructor_shape_errors(lines, i, "dispatch control", needle))
    errors.extend(
        _helper_positional_errors(
            lines,
            "fetch",
            "$2",
            "dispatch fetch does not pass its positional URL to curl as exact $2",
            allowed_braced=("${@:3}",),
        )
    )
    errors.extend(_read_sentry_positional_errors(lines))
    return errors


def scan_fresh(path, needle, want):
    errors = _scan_direct(path, needle, int(want))
    lines, heredoc_bodies = _logical_lines_and_heredocs(path)
    project = [
        i
        for i, line in enumerate(lines)
        if "/api/0/projects/${SENTRY_ORG}/${SENTRY_PROJECT}/events/" in line
        and _executable_constructor(lines, i)
    ]
    if len(project) != 1:
        errors.append(
            "fresh-host project-events negative control: wanted exactly one executable project-scoped constructor, found %s"
            % len(project)
        )
    elif "dataset=" in _selector_text(lines[project[0]]):
        errors.append("fresh-host project-events negative control: project-scoped constructor gained dataset=")
    return errors


def _array_assignment_bodies(lines, var):
    """Return the fixed-corpus logical contents of each simple multiline array assignment.

    Shell arrays in the rotate probe table use `probes=(` on one line and `)` on a later
    line. This is deliberately not a general array grammar; it binds exactly that audited
    table shape so inert text outside the array cannot pose as a probe row.
    """
    bodies = []
    for i, line in enumerate(lines):
        match = ASSIGN_RE.match(line)
        if not match or match.group(1) != var:
            continue
        body = [line]
        if re.search(r"=\s*\(\s*$", line):
            for j in range(i + 1, len(lines)):
                body.append(lines[j])
                if lines[j].strip() == ")":
                    break
        bodies.append((i, body))
    return bodies


def scan_rotate(path):
    lines, heredoc_bodies = _logical_lines_and_heredocs(path)
    errors = []
    _check_dataset_cardinality(lines, "errors", 2, errors, path, heredoc_bodies)
    org_lines = [
        line
        for line in lines
        if "/organizations/${ORG}/events/" in line and line.strip() and not line.lstrip().startswith("#")
    ]
    expected = [
        "${CONTROL_HOST}/api/0/organizations/${ORG}/events/?dataset=errors&per_page=1&field=title&field=timestamp",
        "${ORG_HOST}/api/0/organizations/${ORG}/events/?dataset=errors&field=count()&statsPeriod=1h",
    ]
    if len(org_lines) != 2:
        errors.append("rotate org rows: wanted exactly 2 organization /events/ probe rows, found %s" % len(org_lines))
    for fragment in expected:
        count = sum(line.count(fragment) for line in org_lines)
        if count != 1:
            errors.append("rotate org rows: wanted exactly one distinct probe %s, found %s" % (fragment, count))
    for line in org_lines:
        count = _dataset_key_count(line)
        if count != 1:
            errors.append("rotate org probe row has %s dataset query keys; exactly one is required" % count)

    project = [
        line
        for line in lines
        if "/projects/${ORG}/${PROJECT}/events/?per_page=1" in line and line.strip() and not line.lstrip().startswith("#")
    ]
    if len(project) != 1:
        errors.append("rotate project row: wanted exactly one project-scoped /events/ probe, found %s" % len(project))
    elif "dataset=" in _selector_text(project[0]):
        errors.append("rotate project row: project-scoped /events/ probe gained dataset=")

    loop_indexes = [
        i for i, line in enumerate(lines) if re.search(r"\bfor\s+u\s+in\s+\"\$\{probes\[@\]\}\"", line)
    ]
    if len(loop_indexes) != 1:
        errors.append('rotate probes array is not iterated exactly once as for u in "${probes[@]}"')

    readonly_literal = "readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes"
    readonly_indexes = [i for i, line in enumerate(lines) if line.strip() == readonly_literal]
    if len(readonly_indexes) != 1:
        errors.append("rotate probe table is not sealed exactly once by readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes")
    probe_assignments = _assignment_entries(lines, "probes")
    if len(probe_assignments) != 2:
        errors.append("rotate probe table does not contain exactly the ro and iac probes array assignments (found %s)" % len(probe_assignments))
    probe_text = "\n".join(
        line
        for _index, body in _array_assignment_bodies(lines, "probes")
        for line in body
    )
    for fragment in expected:
        count = probe_text.count(fragment)
        if count != 1:
            errors.append("rotate probe table carries %s inside probes array assignments exactly %s time(s), wanted 1" % (fragment, count))
    project_in_table = probe_text.count("/projects/${ORG}/${PROJECT}/events/?per_page=1")
    if project_in_table != 1:
        errors.append("rotate project probe is not carried inside probes array assignments exactly once (found %s)" % project_in_table)
    for _start, body in _array_assignment_bodies(lines, "probes"):
        for probe_line in body:
            if "/api/0/" not in probe_line:
                continue
            probe_tokens = _shell_tokens(probe_line)
            if probe_tokens:
                errors.extend(_constructor_host_errors(lines, probe_tokens[0], "rotate probe table", _start))
    if len(readonly_indexes) == 1 and len(loop_indexes) == 1:
        readonly_index = readonly_indexes[0]
        loop_index = loop_indexes[0]
        if not readonly_index < loop_index:
            errors.append("rotate readonly probe-table seal does not precede the probe loop")
        late = [
            i
            for i in range(readonly_index + 1, loop_index)
            if _is_variable_mutation(lines[i], "probes")
        ]
        if late:
            errors.append("rotate probes array is reassigned after its readonly seal at logical line(s) %s" % ", ".join(str(i + 1) for i in late))
        body_indexes = {
            i
            for _start, body in _array_assignment_bodies(lines, "probes")
            for i in range(_start, _start + len(body))
        }
        early_mutations = [
            i
            for i in range(0, readonly_index)
            if i not in body_indexes and _is_variable_mutation(lines[i], "probes", allow_append=True)
        ]
        if early_mutations:
            errors.append("rotate probes array is overwritten outside its ro/iac table assignments at logical line(s) %s" % ", ".join(str(i + 1) for i in early_mutations))
    errors.extend(
        _helper_positional_errors(
            lines,
            "get",
            "$1",
            "rotate get helper does not pass its positional URL to curl as exact $1",
        )
    )
    if len(loop_indexes) == 1:
        loop_index = loop_indexes[0]
        done_index = next((i for i in range(loop_index + 1, len(lines)) if lines[i].strip() == "done"), None)
        if done_index is None:
            errors.append("rotate probe loop has no done terminator")
        else:
            get_refs = []
            nested_control = _nested_control_conditional_map(lines, loop_index + 1, done_index, ("get",))
            for i in range(loop_index + 1, done_index):
                for tokens, invocation in _line_invocations(lines[i], ("get",)):
                    conditional = invocation["conditional"] or nested_control.get(i, {}).get(invocation["index"], False)
                    get_refs.append((i, _command_args(tokens, invocation["index"]), conditional))
            if len(get_refs) != 1:
                errors.append('rotate probe loop carries %d get invocations; exactly one get "$u" is required' % len(get_refs))
            else:
                i, args, conditional = get_refs[0]
                if conditional or args != ["$u"]:
                    errors.append('rotate probe loop variable is not consumed exactly once as unconditional get "$u" inside the probe loop')
            loop_mutations = [
                i
                for i in range(loop_index + 1, done_index)
                if _is_variable_mutation(lines[i], "u")
            ]
            if loop_mutations:
                errors.append("rotate loop variable u is rewritten inside the probe loop at logical line(s) %s" % ", ".join(str(i + 1) for i in loop_mutations))
        errors.extend(
            _producer_dataflow_rewrite_errors(
                lines,
                "u",
                loop_index,
                COMMAND_NAMES + ("get",),
                seed_vars=("probes",),
                heredoc_bodies=heredoc_bodies,
            )
        )
    return errors


def scan_builder(path, dataset):
    lines, heredoc_bodies = _logical_lines_and_heredocs(path)
    errors = []
    _check_dataset_cardinality(lines, dataset, 1, errors, path, heredoc_bodies)
    constructors = _org_events_constructors(lines)
    if len(constructors) != 1:
        return [
            "%s: wanted exactly one executable curl -G organization /events/ constructor, found %s"
            % (path, len(constructors))
        ]
    line = lines[constructors[0]]
    if not re.search(r"(?:^|[;|&]|\$\()\s*[\"']?\s*(?:curl|bc_curl)(?![A-Za-z0-9_])", line):
        errors.append("%s: organization /events/ --data-urlencode constructor is not a command-position curl/helper invocation" % path)
    shapes = [shape for shape in _curl_shapes_on_line(line) if not shape["conditional"]]
    if len(shapes) != 1:
        errors.append("%s: organization /events/ constructor does not have exactly one executable curl/helper invocation (found %s)" % (path, len(shapes)))
    else:
        errors.extend(_curl_shape_escape_errors(shapes[0], "%s: organization /events/ constructor" % path))
        g_count = shapes[0]["get_count"]
        if g_count != 1:
            errors.append("%s: organization /events/ --data-urlencode constructor carries curl -G/--get %s time(s), wanted exactly one" % (path, g_count))
        if shapes[0]["explicit_method"] or shapes[0]["body_write"]:
            errors.append("%s: organization /events/ constructor carries an explicit method/body-write mode" % path)
        if shapes[0]["url_option_count"]:
            errors.append("%s: organization /events/ constructor carries --url outside the fixed positional-URL subset" % path)
        if len(shapes[0]["positional"]) != 1:
            errors.append("%s: organization /events/ constructor carries %d positional URL operand(s), wanted exactly one" % (path, len(shapes[0]["positional"])))
        elif not ORG_EVENTS_URL_RE.search(shapes[0]["positional"][0]):
            errors.append("%s: organization /events/ constructor's sole positional operand is not an organization-events URL" % path)
        else:
            errors.extend(_constructor_host_errors(lines, shapes[0]["positional"][0], path, constructors[0]))
    entries = URLENCODE_DATASET_RE.findall(line)
    if len(entries) != 1:
        errors.append(
            "%s: constructor carries %s dataset entries; exactly one is required" % (path, len(entries))
        )
    elif entries[0][1] != dataset:
        errors.append(
            "%s: constructor dataset is %r, wanted %r" % (path, entries[0][1], dataset)
        )
    return errors


def scan_sentry(path):
    lines, heredoc_bodies = _logical_lines_and_heredocs(path)
    text = "\n".join(lines)
    errors = []
    _check_dataset_cardinality(lines, "errors", 1, errors, path, heredoc_bodies)

    path_literal = 'PATH_PART="/api/0/organizations/${PINNED_ORG}/events/"'
    if text.count(path_literal) != 1:
        errors.append("wanted exactly one pinned organization-events PATH_PART, found %s" % text.count(path_literal))

    entries = URLENCODE_DATASET_RE.findall(text)
    if len(entries) != 1 or entries[0][1] != "errors":
        values = [value for _quote, value in entries]
        errors.append("wanted exactly one dataset=errors QARGS entry, found values %r" % values)

    outer = 'if [[ "$MODE" == "host-events" || "$MODE" == "liveness" ]]; then'
    first = text.find(outer)
    second = text.find(outer, first + len(outer)) if first >= 0 else -1
    if second < 0:
        errors.append("could not find the second outer host-events|liveness mode gate")
    else:
        inner = text.find('if [[ "$MODE" == "host-events" ]]; then', second)
        qpos = text.find("QARGS=(--data-urlencode", second)
        if qpos < 0 or inner < 0 or not second < qpos < inner:
            errors.append("initial QARGS assignment is not inside the outer mode gate before the inner host-events split")
        else:
            line = text[qpos:text.find("\n", qpos)]
            correct = [value for _quote, value in URLENCODE_DATASET_RE.findall(line) if value == "errors"]
            if len(correct) != 1:
                errors.append("dataset=errors is not the sole dataset entry on the initial shared QARGS assignment")
            if 'dataset=errors' not in line.split('--data-urlencode "project=', 1)[0]:
                errors.append("dataset=errors is not ahead of the project entry on the shared QARGS assignment")

    pinned_url_literal = 'URL="https://${PINNED_HOST}${PATH_PART}"'
    unpinned_url_literal = 'URL="https://${HOST}${PATH_PART}"'
    if text.count(pinned_url_literal) != 1:
        errors.append("organization-events URL is not built exactly once from the pinned host and PATH_PART")
    url_entries = _assignment_entries(lines, "URL")
    if len(url_entries) != 2 or text.count(pinned_url_literal) != 1 or text.count(unpinned_url_literal) != 1:
        errors.append("organization-events URL producer shape is not exactly the pinned/unpinned host alternatives")

    case_path_re = re.compile(r"^\s*(?:issue|latest-event|tag-values|host-events\|liveness)\)\s+PATH_PART=")
    path_entries = []
    for i, line in enumerate(lines):
        match = ASSIGN_RE.match(line)
        if case_path_re.search(line) or (match and match.group(1) == "PATH_PART"):
            path_entries.append((i, line))
    if len(path_entries) != 4:
        errors.append("wanted exactly four mode-case PATH_PART assignments, found %s" % len(path_entries))
    if path_entries and url_entries:
        path_assignment_indexes = {i for i, _line in path_entries}
        first_path_index = min(path_assignment_indexes)
        first_url_index = min(i for i, _line in url_entries)
        path_mutations = [
            i
            for i in range(first_path_index + 1, first_url_index)
            if i not in path_assignment_indexes and _is_variable_mutation(lines[i], "PATH_PART")
        ]
        if path_mutations:
            errors.append("PATH_PART producer is overwritten before URL construction at logical line(s) %s" % ", ".join(str(i + 1) for i in path_mutations))

    curl_indexed = [
        (i, line) for i, line in enumerate(lines) if "curl" in line and "${QARGS[@]}" in line and '"$URL"' in line
    ]
    if len(curl_indexed) != 1:
        errors.append("wanted exactly one curl invocation consuming QARGS and URL, found %s" % len(curl_indexed))
    else:
        shapes = [shape for shape in _curl_shapes_on_line(curl_indexed[0][1]) if not shape["conditional"]]
        if len(shapes) != 1:
            errors.append("sentry-issue organization-events curl invocation shape is not exactly one executable curl command")
        else:
            errors.extend(_curl_shape_escape_errors(shapes[0], "sentry-issue organization-events curl invocation"))
            if shapes[0]["get_count"] != 1:
                errors.append("sentry-issue organization-events curl invocation does not carry exactly one curl -G/--get option")
            elif shapes[0]["explicit_method"] or shapes[0]["body_write"]:
                errors.append("sentry-issue organization-events curl invocation carries an explicit method/body-write mode")
            elif shapes[0]["url_option_count"]:
                errors.append("sentry-issue organization-events curl invocation carries --url outside the fixed positional-URL subset")
            elif shapes[0]["positional"] != ["${QARGS[@]}", "$URL"]:
                errors.append("sentry-issue organization-events curl invocation does not carry exactly the QARGS expansion and sole positional $URL")

    qargs_entries = _assignment_entries(lines, "QARGS")
    nonappend_qargs = []
    for i, line in qargs_entries:
        match = ASSIGN_RE.match(line)
        if match and match.group(2) != "+":
            nonappend_qargs.append(i)
    if len(nonappend_qargs) != 1:
        errors.append("wanted exactly one non-append initial QARGS assignment, found %s" % len(nonappend_qargs))
    if len(curl_indexed) == 1:
        curl_index = curl_indexed[0][0]
        after_curl = [i for i, _line in qargs_entries if i > curl_index]
        if after_curl:
            errors.append("QARGS assignment after its curl consumption at logical line(s) %s" % ", ".join(str(i + 1) for i in after_curl))
        if len(nonappend_qargs) == 1:
            qargs_mutations = _producer_mutations(
                lines,
                "QARGS",
                nonappend_qargs[0],
                curl_index,
                allow_append=True,
            )
            if qargs_mutations:
                errors.append(
                    "QARGS producer is overwritten or unset before curl consumption at logical line(s) %s"
                    % ", ".join(str(i + 1) for i in qargs_mutations)
                )

    if len(curl_indexed) == 1 and url_entries:
        curl_index = curl_indexed[0][0]
        url_assignment_indexes = {i for i, _line in url_entries}
        first_url_index = min(url_assignment_indexes)
        late_url = [
            i
            for i in range(first_url_index + 1, curl_index)
            if i not in url_assignment_indexes and _is_variable_mutation(lines[i], "URL")
        ]
        if late_url:
            errors.append("URL producer is overwritten after the pinned/unpinned host selection before curl at logical line(s) %s" % ", ".join(str(i + 1) for i in late_url))

    if url_entries:
        url_assignment_indexes = {i for i, _line in url_entries}
        for url_index in sorted(url_assignment_indexes):
            isolated = list(lines)
            for other_index in url_assignment_indexes - {url_index}:
                isolated[other_index] = ":"
            errors.extend(_producer_dataflow_rewrite_errors(isolated, "URL", url_index, heredoc_bodies=heredoc_bodies))

    modes = {
        "issue": re.compile(r"^\s*issue\)\s+PATH_PART="),
        "latest-event": re.compile(r"^\s*latest-event\)\s+PATH_PART="),
        "tag-values": re.compile(r"^\s*tag-values\)\s+PATH_PART="),
    }
    for mode, pattern in modes.items():
        rows = [line for line in lines if pattern.search(line)]
        if len(rows) != 1:
            errors.append("%s mode PATH_PART control is not present exactly once (found %s)" % (mode, len(rows)))
        elif "dataset=" in rows[0]:
            errors.append("%s mode PATH_PART gained dataset=" % mode)
    return errors


def _assignment_entries(lines, var):
    out = []
    for i, line in enumerate(lines):
        match = ASSIGN_RE.match(line)
        if match and match.group(1) == var:
            out.append((i, line))
    return out


def _bound_query_assignment(lines, errors, constructor_index):
    query_entries = _assignment_entries(lines, "QUERY")
    if len(query_entries) != 1:
        errors.append("wanted exactly one executable QUERY assignment, found %s" % len(query_entries))
    elif "is_transaction:true" not in query_entries[0][1]:
        errors.append("the sole QUERY assignment does not carry is_transaction:true")

    query_ref = _var_ref_re("QUERY")
    enc_entries = _assignment_entries(lines, "QUERY_ENC")
    if len(enc_entries) != 1:
        errors.append("wanted exactly one QUERY_ENC derivation, found %s" % len(enc_entries))
    elif not query_ref.search(enc_entries[0][1]):
        errors.append("the sole QUERY_ENC derivation does not reference QUERY")

    if len(query_entries) == 1 and len(enc_entries) == 1:
        query_index = query_entries[0][0]
        enc_index = enc_entries[0][0]
        if not query_index < enc_index:
            errors.append("QUERY_ENC is not derived after the sole QUERY assignment")
        else:
            query_mutations = _producer_mutations(lines, "QUERY", query_index, enc_index)
            if query_mutations:
                errors.append("QUERY is overwritten before the QUERY_ENC derivation at logical line(s) %s" % ", ".join(str(i + 1) for i in query_mutations))
        if constructor_index is not None and not enc_index < constructor_index:
            errors.append("QUERY_ENC is not derived before the organization /events/ constructor")
        elif constructor_index is not None:
            enc_mutations = _producer_mutations(lines, "QUERY_ENC", enc_index, constructor_index)
            if enc_mutations:
                errors.append("QUERY_ENC is overwritten before the organization /events/ constructor at logical line(s) %s" % ", ".join(str(i + 1) for i in enc_mutations))


def scan_spans(path, needle, want):
    errors = _scan_direct(path, needle, int(want))
    lines, heredoc_bodies = _logical_lines_and_heredocs(path)
    base = path.rsplit("/", 1)[-1]
    executable_text = "\n".join(
        _selector_text(line) for line in lines if line.strip() and not line.lstrip().startswith("#")
    )

    constructors = _org_events_constructors(lines)
    constructor_index = constructors[0] if len(constructors) == 1 else None
    constructor_text = _selector_text(lines[constructor_index]) if constructor_index is not None else ""
    _bound_query_assignment(lines, errors, constructor_index)

    count = executable_text.count("is_transaction:true")
    if count != 1:
        errors.append("%s: wanted exactly one executable is_transaction:true query term, found %s" % (base, count))
    count = executable_text.count("field=title")
    if count != 0:
        errors.append("%s: retired field=title remains (%s occurrence(s))" % (base, count))

    if base == "cwv-field-rum-9178.sh":
        fragment = "field=transaction&field=timestamp&field=transaction.op"
        if constructor_text.count(fragment) != 1:
            errors.append("%s: transaction field shape is not present exactly once on the organization-events constructor" % base)
        for field in ("measurements.lcp", "measurements.fcp", "measurements.cls", "measurements.inp", "measurements.ttfb"):
            token = "field=" + field
            if constructor_text.count(token) != 1:
                errors.append("%s: measurement %s is not present exactly once on the organization-events constructor" % (base, field))
    elif base == "dashboard-cold-tiers-8978.sh":
        fragment = "field=transaction&field=timestamp&field=span.duration"
        if constructor_text.count(fragment) != 1:
            errors.append("%s: transaction/duration field shape is not present exactly once on the organization-events constructor" % base)
        count = executable_text.count("transaction.duration")
        if count != 0:
            errors.append("%s: retired transaction.duration remains (%s occurrence(s))" % (base, count))
    else:
        errors.append("%s: unknown spans manifest file" % base)
    return errors


SCANNERS = {
    "direct": scan_direct,
    "control": scan_control,
    "fresh": scan_fresh,
    "rotate": scan_rotate,
    "builder": scan_builder,
    "sentry": scan_sentry,
    "spans": scan_spans,
}


def main(argv):
    if len(argv) < 3:
        print("usage: sentry-events-dataset-scan.py <type> <file> [needle] [want]", file=sys.stderr)
        return 2
    kind, path = argv[1], argv[2]
    if kind not in SCANNERS:
        print("unknown scan type %s" % kind, file=sys.stderr)
        return 2
    args = argv[3:]
    if kind in ("direct", "control", "fresh", "spans"):
        if len(args) != 2:
            print("%s scan requires <needle> <want>" % kind, file=sys.stderr)
            return 2
    elif kind == "builder":
        if len(args) != 1:
            print("builder scan requires <dataset>", file=sys.stderr)
            return 2
    elif args:
        print("%s scan takes no needle arguments" % kind, file=sys.stderr)
        return 2

    try:
        errors = SCANNERS[kind](path, *args)
    except ScannerGrammarError as exc:
        print(str(exc), file=sys.stderr)
        return 1
    if errors:
        print("\n".join(errors))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
