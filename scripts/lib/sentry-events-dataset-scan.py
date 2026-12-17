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
(including `printf -v`, `read`, `mapfile`, and `readarray` write channels), non-exact
producer expansions such as parameter-editing substitutions cannot feed a sibling credentialed
request while an exact expansion witnesses only the first one, statically dead
control branches and unconditional `return`/`exit` paths cannot manufacture a witness,
selector keys are compared after the fixed ANSI-C/percent decoding curl and Sentry apply,
unrecognized curl options fail closed rather than consuming the next word as a phantom
operand, and curl config is limited to at most one exact stdin `-` operand backed by exactly
one process-substitution redirection. It is not a security boundary against deliberate
concealment through eval, aliases, indirect expansion, generated printf keys, or
runtime-computed control flow; those forms are residual rather than silently claimed as
covered.
"""

import re
import shlex
import sys
from urllib.parse import unquote

# A token inside an echo/printf argument is text, not a producer. The fixed corpus invokes curl
# and helpers at command position: logical start, after a shell separator, or inside command
# substitution. This is deliberately narrow rather than a general shell grammar.
INVOCATION_COMMAND_RE = re.compile(
    r"(?:^|[;|&]|\$\()\s*[\"']?\s*"
    r"(?:curl|bc_curl|_sentry_get|read_sentry)(?![A-Za-z0-9_])"
)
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
COMMAND_NAMES = ("curl", "bc_curl", "_sentry_get", "read_sentry", "fetch")
CURL_LIKE_NAMES = ("curl", "bc_curl")
SHELL_BOUNDARY_TOKENS = {
    ";", ";;", ";;&", ";&", "&&", "||", "|", "(", ")", "<", ">", "<<", ">>", "<(", ">(",
    "if", "then", "else", "elif", "fi", "while", "until", "do", "done", "!", "time",
}
CURL_VALUE_OPTIONS = {
    "--output", "-o", "--max-time", "--connect-timeout", "--retry", "--noproxy",
    "--config", "-K", "-H", "--header", "-w", "--write-out", "--data", "-d",
    "--data-binary", "--data-raw", "--data-ascii", "--data-urlencode", "--url-query",
    "--form", "-F", "--request", "-X", "--user-agent", "-A", "--referer", "-e",
    "--user", "-u", "--proxy", "-x", "--resolve", "--cookie", "-b", "--cert",
    "--key", "--cacert", "--upload-file", "-T", "--retry-max-time",
    "--dump-header", "-D", "--proto", "--url", "-m",
}
CURL_BODY_OPTIONS = {
    "--data", "-d", "--data-binary", "--data-raw", "--data-ascii", "--form", "-F", "--upload-file", "-T",
}
CURL_FLAG_OPTIONS = {
    "--disable", "--fail", "-s", "-S", "-sS", "--silent", "--show-error",
    "--include", "-i", "--verbose", "-v", "--location", "-L", "--insecure", "-k",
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


def _operator_continuation(stripped, state):
    if state["single"] or state["double"]:
        return False
    return re.search(r"(?:&&|\|\||\|)\s*$", stripped) is not None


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

        if continuation:
            continuing = True
            continue

        lines.append(buf)
        buf = ""
        continuing = False

        marker = _heredoc_marker(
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
    boundaries = {";", "&&", "||", "|", "(", ")"}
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
    boundaries = {";", "&&", "||", "|"}
    for index in range(command_index + 1, len(tokens)):
        token = tokens[index]
        if token in boundaries:
            break
        if token == "<":
            count += 1
            if index + 1 < len(tokens) and tokens[index + 1] == "<(":
                process_count += 1
    return {"stdin_redirect_count": count, "stdin_process_redirect_count": process_count}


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
        if re.match(r"^-[oHwAeuxbTDK].+", token):
            if token.startswith("-K"):
                config_values.append(token[2:])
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
    shape = {
        "get_count": get_count,
        "explicit_method": explicit_method,
        "body_write": body_write,
        "url_option_count": url_option_count,
        "args": args,
        "positional": positional,
        "command_index": command_index,
        "unknown_options": unknown_options,
        "config_values": config_values,
    }
    shape.update(_stdin_redirect_shape(tokens, command_index))
    return shape


def _curl_shape_escape_errors(shape, label):
    """Reject curl operation/config channels outside the fixed positional-URL subset."""
    errors = []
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
    starts = [i for i, line in enumerate(lines) if pattern.search(line)]
    if len(starts) != 1:
        return None
    start = starts[0]
    for i in range(start + 1, len(lines)):
        if lines[i].strip() == "}":
            return list(range(start + 1, i))
    return None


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
        expected_positional = [operand]
        if operand == "$2" and "${@:3}" in allowed:
            expected_positional = ["${@:3}", operand]
        if positional != expected_positional:
            errors.append(missing_message)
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


def _check_dataset_cardinality(lines, expected, wanted_count, errors, label, heredoc_bodies=None):
    values = _dataset_values(lines)
    if len(values) != wanted_count:
        errors.append("%s: executable lines carry dataset values %r; exactly %s selector(s) required" % (label, values, wanted_count))
    wrong = [value for value in values if value != expected]
    if wrong:
        errors.append("%s: executable lines carry dataset value(s) %r, wanted only %r" % (label, wrong, expected))
    errors.extend(_opaque_data_urlencode_errors(lines, label))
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


def _function_ranges(lines):
    """Return fixed-corpus simple-function ranges as (name, start, end)."""
    pattern = re.compile(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*\(\)\s*\{")
    ranges = []
    for start, line in enumerate(lines):
        match = pattern.match(line)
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


def _consumer_reference_index(lines, var, own_index):
    operands = {"$" + var, "${" + var + "}"}
    control_map = _control_conditional_map(lines)
    function_ranges = _function_ranges(lines)
    for i in range(own_index + 1, len(lines)):
        line = lines[i]
        for tokens, invocation in _line_invocations(line):
            if invocation["conditional"] or control_map[i].get(invocation["index"], False):
                continue
            if not _function_reference_is_valid(lines, function_ranges, i, var):
                continue
            args = _command_args(tokens, invocation["index"])
            if any(token in operands for token in args):
                return i
    return None


def _producer_consumer_references(lines, var, own_index):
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
        for tokens, invocation in _line_invocations(line):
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


def _producer_reference_errors(lines, var, assignment_index):
    references = _producer_consumer_references(lines, var, assignment_index)
    if not references:
        return []
    errors = []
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


def _executable_constructor(lines, index):
    line = lines[index]
    if not line.strip() or line.lstrip().startswith("#"):
        return False
    control_map = _control_conditional_map(lines)
    dead_map = _dead_control_conditional_map(lines)
    if _unconditional_terminal_before(lines, index, control_map):
        return False
    if INVOCATION_COMMAND_RE.search(line):
        invocations = _line_invocations(line)
        if invocations:
            return any(
                not invocation["conditional"] and not dead_map[index].get(invocation["index"], False)
                for _tokens, invocation in invocations
            )
        return False
    match = ASSIGN_RE.match(line)
    if match:
        if dead_map[index].get(0, False):
            return False
        return _consumer_reference_index(lines, match.group(1), index) is not None
    return False


def _array_assignment_re(var):
    return re.compile(
        r"^\s*(?:(?:local|readonly|declare|typeset|export)\s+(?:-[A-Za-z]+\s+)*)?"
        r"%s\[[^]]+\]\+?=" % re.escape(var)
    )




def _command_args_for(line, command):
    out = []
    for tokens, invocation in _line_invocations(line, (command,)):
        out.append(_command_args(tokens, invocation["index"]))
    return out


def _printf_assigns_variable(line, var):
    for args in _command_args_for(line, "printf"):
        if not args:
            continue
        if args[0] == "-v" and len(args) > 1 and args[1] == var:
            return True
        if args[0] == "-v" + var:
            return True
    return False


def _unset_assigns_variable(line, var):
    for args in _command_args_for(line, "unset"):
        rest = [token for token in args if not token.startswith("-")]
        if var in rest:
            return True
    return False


def _read_assigns_variable(line, var):
    for args in _command_args_for(line, "read"):
        if var in args:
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
    """
    events = []
    refs = set(_var_refs_in_text(line))
    for args in _command_args_for(line, "printf"):
        if len(args) > 1 and args[0] == "-v" and SHELL_NAME_RE.fullmatch(args[1]):
            events.append((args[1], False, refs))
        elif args and args[0].startswith("-v") and SHELL_NAME_RE.fullmatch(args[0][2:]):
            events.append((args[0][2:], False, refs))
    for args in _command_args_for(line, "read"):
        targets = [token for token in args if SHELL_NAME_RE.fullmatch(token)]
        for target in targets:
            events.append((target, False, refs))
    for command in ("mapfile", "readarray"):
        for args in _command_args_for(line, command):
            targets = [token for token in args if SHELL_NAME_RE.fullmatch(token)]
            if targets:
                events.append((targets[-1], False, refs))
    return events


def _producer_invocation_var_expansions(line, names=COMMAND_NAMES):
    refs = set()
    nonexact_refs = set()
    for tokens, invocation in _line_invocations(line, names):
        args = _command_args(tokens, invocation["index"])
        for token in args:
            for name, nonexact in _var_expansions_in_text(token):
                refs.add(name)
                if nonexact:
                    nonexact_refs.add(name)
    return refs, nonexact_refs


def _producer_invocation_var_refs(line):
    return _producer_invocation_var_expansions(line)[0]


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
    return expansions


def _simple_assignment_events(line):
    """Extract simple shell assignment dataflow from one logical line.

    The returned events are (name, append, referenced-names) triples in token order. This is
    deliberately fixed-corpus lexical dataflow: unparseable lines and shell write builtins are
    handled by the conservative producer-mutation gates, while ordinary assignments here let
    the scanner distinguish independent variable reuse from derivation of the pinned producer.
    """
    tokens = _shell_tokens(line)
    if tokens is None:
        return []
    events = []
    for i, token in enumerate(tokens):
        parts = _assignment_token_parts(token)
        if not parts:
            continue
        name, op = parts
        rhs = token.split("=", 1)[1]
        refs = set(_var_refs_in_text(rhs))
        if rhs == "$" and i + 1 < len(tokens) and tokens[i + 1] == "(":
            depth = 1
            j = i + 2
            while j < len(tokens) and depth:
                if tokens[j] in ("$(", "<(", ">(", "("):
                    depth += 1
                elif tokens[j] == ")":
                    depth -= 1
                elif depth:
                    refs.update(_var_refs_in_text(tokens[j]))
                j += 1
        if rhs.startswith("`") and not (len(rhs) > 1 and rhs.endswith("`")):
            for token in tokens[i + 1 :]:
                refs.update(_var_refs_in_text(token))
                if "`" in token:
                    break
        events.append((name, op == "+", refs))
    return events


def _producer_dataflow_rewrite_errors(lines, var, assignment_index, names=COMMAND_NAMES):
    """Reject direct or intermediate dataflow rewrites of a pinned producer.

    Independent reuse of a short shell variable is legitimate in this corpus. The first
    assignment that derives from the producer (including through an intermediate variable),
    appends to it, or writes it through printf/read/mapfile/unset is therefore outside the
    accepted subset. An independent overwrite ends the producer variable's own pinned
    generation, but intermediates derived before that overwrite remain tainted if they are
    reintroduced. A tainted intermediate may not be consumed by curl or one of the curl
    facades at all: the dataset-only probe is a rewrite to spans, but the same primitive can
    rewrite the host and carry the pinned bearer credential off-domain.
    """
    tainted = {var}
    for i in range(assignment_index + 1, len(lines)):
        line = lines[i]
        invocation_refs, invocation_nonexact_refs = _producer_invocation_var_expansions(line, names)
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
        events = _simple_assignment_events(line) + _shell_write_assignment_events(line)
        for name, append, refs in events:
            derives = bool(refs & tainted)
            if name == var:
                if append or derives:
                    return [
                        "producer variable %s is rewritten through its own expansion or fixed-corpus dataflow at logical line %d"
                        % (var, i + 1)
                    ]
                # An independent overwrite ends the pinned generation of the producer variable
                # itself, but it does not launder intermediates already derived from that
                # generation. Keep scanning so T=rewrite; URL=static; URL="$T" stays outside.
                tainted.discard(var)
            elif derives:
                tainted.add(name)
            elif name in tainted and not append:
                tainted.remove(name)
    return []

def _producer_binding_errors(lines, constructor_index):
    errors = []
    match = ASSIGN_RE.match(lines[constructor_index])
    if not match:
        return errors
    var = match.group(1)
    errors.extend(_producer_reference_errors(lines, var, constructor_index))
    errors.extend(_producer_dataflow_rewrite_errors(lines, var, constructor_index))
    consumer = _consumer_reference_index(lines, var, constructor_index)
    if consumer is None:
        return errors
    mutations = _producer_mutations(lines, var, constructor_index, consumer)
    if mutations:
        errors.append(
            "producer variable %s is reassigned before consumption at logical line(s) %s"
            % (var, ", ".join(str(j + 1) for j in mutations))
        )
    return errors


def _org_events_constructors(lines, require_consumer=True):
    indexes = []
    for i, line in enumerate(lines):
        if "/organizations/" not in line or "/events/" not in line:
            continue
        if require_consumer and not _executable_constructor(lines, i):
            continue
        if not require_consumer and (not line.strip() or line.lstrip().startswith("#")):
            continue
        indexes.append(i)
    return indexes


def _dataset_key_count(line):
    return len(DATASET_RE.findall(_selector_text(line)))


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
    return []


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
        errors.extend(_producer_binding_errors(lines, i))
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
    constructors = _org_events_constructors(lines)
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
        errors.extend(_producer_binding_errors(lines, i))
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
        errors.extend(_producer_dataflow_rewrite_errors(lines, "u", loop_index, COMMAND_NAMES + ("get",)))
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
        for url_index in sorted(i for i, _line in url_entries):
            errors.extend(_producer_dataflow_rewrite_errors(lines, "URL", url_index))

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
