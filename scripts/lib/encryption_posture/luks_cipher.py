"""Guard 4: LUKS cipher/key-size detection (MB-P7 / MB-P7b) and cryptsetup argv parsing.

Static-Extractor Contract (#13767 / #13772 / ADR-343)
-----------------------------------------------------
Guarantees: inspects every non-test `cryptsetup ... luksFormat` invocation under
`apps/*/infra/` written as a direct command, backslash continuation, double-quoted
or unquoted `$(...)` / backtick substitution, subshell/process-substitution
segment, YAML sequence/mapping/block (`|`/`>`)/flow-array/multiline scalar, or
wrapped via modeled shell/process wrappers (`sudo`, `env`, `timeout`, `nice`,
`ionice`, `command`, `exec`, `nohup`, `setsid`, `stdbuf`, `flock`, `chroot`,
`xargs`, `systemd-run`, `doppler run`, `su`, `runuser`, `sh`/`bash`/`dash` `-c`/
`<<<`, `eval`), skipping exhaustive `cryptsetup 2.x` value-taking options.

Stated Residuals (outside this static extractor's scope):
  R1: Runtime-computed command names or indirect dispatch (`$CMD luksFormat`,
      shell functions defined elsewhere, Python/Node `subprocess` calls).
  R2: Unmodeled third-party/custom CLI wrappers outside the explicit table above
      or value-taking flags added in future wrapper releases.
  R3: Non-shell/non-YAML source files (`.tf`, `.py`, `.ts`) embedding
      `cryptsetup luksFormat` in string literals, and non-`luksFormat` actions
      such as `cryptsetup reencrypt --encrypt`.
  R4: Recursive shell-string indirection deeper than 5 nesting levels.
"""

from __future__ import annotations

import json
import posixpath
import re
import shlex
from pathlib import Path, PurePosixPath

try:
    import yaml as _yaml
except ImportError:  # pragma: no cover - stdlib-only fallback
    _yaml = None

from .infra import read_text

# cryptsetup luksOpen's ONLY value-taking flag in this repo's apparatus files.
# A trailing bare "-" after it (stdin) is its VALUE, not a positional operand.
_LUKSOPEN_VALUE_FLAGS = {"--key-file"}

# Shell redirections: `>f` `>>f` `2>f` `2>>f` `<f` `2>&1` (shlex strips the quotes, so
# `2>>"$LOG"` arrives as `2>>$LOG`). An operand never starts with a digit-then-angle or
# a bare angle bracket, so this cannot swallow a real device or mapper name.
_REDIRECT_RE = re.compile(r"^\d*(?:>>?|<<?)&?\d*")


def _luksopen_positionals(tail: str) -> list[str]:
    """Tokenize the text after `luksOpen` on one logical line and return its
    positional (non-flag) arguments in order. `cryptsetup luksOpen <device>
    [<name>]` — a real "open and NAME the mapper" call has 2 positionals; a
    `--test-passphrase` probe (device only, no mapper is opened) has 1 and is
    correctly excluded by the caller. A trailing shell line-continuation
    backslash (real cutover scripts wrap the command across lines) is
    stripped before tokenizing, since it is not itself an operand."""
    tail = tail.strip()
    if tail.endswith("\\"):
        tail = tail[:-1].rstrip()
    try:
        tokens = shlex.split(tail)
    except ValueError:
        return []
    # A SHELL REDIRECTION IS NOT AN OPERAND. `cryptsetup luksOpen ... "$DEV" git-data
    # 2>>"$LOG"` is a legal, and now shipped (#7204), way to capture the command's stderr
    # into a stage detail file — but shlex yields the redirect as a trailing token, so
    # positionals[-1] became `2>>$LOG` and the mapper stopped resolving. The failure mode is
    # a FALSE FAIL (the store looks unbacked by any luksFormat+luksOpen apparatus), which on
    # this linter means a red gate on a correctly-encrypted store. Same class as the
    # line-continuation strip above: a trailing token that is syntax, not an argument.
    tokens = [t for t in tokens if not _REDIRECT_RE.match(t)]
    positionals: list[str] = []
    i = 0
    n = len(tokens)
    while i < n:
        t = tokens[i]
        if t in _LUKSOPEN_VALUE_FLAGS:
            i += 2  # the flag AND its value (often "-" for stdin) — neither is an operand
            continue
        if t.startswith("-") and t != "-":
            i += 1  # a boolean flag (--test-passphrase, --allow-discards, ...)
            continue
        positionals.append(t)
        i += 1
    return positionals


_TEST_FILE_RE = re.compile(r"(?:\.(?:test|spec)\.[^/]+|_test\.[^/]+|^test_[^/]+)$", re.IGNORECASE)
_TEST_DIR_PARTS = frozenset({"test", "tests", "__tests__", "__mocks__", "fixtures"})
_ENV_ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=.*$")
_CMD_SEPS = frozenset({";", ";;", "|", "||", "|&", "&&", "&", "(", ")", "{", "}"})
_REDIR_OPS = frozenset({">", ">>", "<", "<<", "<<<", "<>", ">&", "<&", ">|", "&>", "&>>"})
_SHELL_LEAD_KEYWORDS = frozenset({"if", "then", "elif", "else", "do", "while", "until", "!", "time", "builtin"})
_PUNCT_CHARS = frozenset(";|&<>()")
_TWO_CHAR_PUNCT = frozenset({"&&", "||", "|&", ";;", ">>", "<<", ">&", "<&", "<>", ">|", "&>"})
_YAML_SEQ_BLOCK_RE = re.compile(
    r"^-\s+([>|])(?:[1-9]?[+-]?|[+-]?[1-9]?)\s*(?:#.*)?$"
)
_YAML_MAP_BLOCK_RE = re.compile(
    r"^(-\s+)?(?:[A-Za-z0-9_.-]+|\"[^\"]+\"|'[^']+')\s*:\s+([>|])(?:[1-9]?[+-]?|[+-]?[1-9]?)\s*(?:#.*)?$"
)
_YAML_MAP_KEY_RE = re.compile(
    r"^(?:-\s+)?(?:[A-Za-z0-9_.-]+|\"[^\"]+\"|'[^']+')\s*:(?:\s|$)"
)
_YAML_MAP_SCALAR_RE = re.compile(
    r"^(?:-\s+)?(?:[A-Za-z0-9_.-]+|\"[^\"]+\"|'[^']+')\s*:\s+(.+)$"
)
_TF_TEMPLATE_DIRECTIVE_RE = re.compile(r"^[ \t]*%\{[^}]*\}[ \t]*$", re.MULTILINE)
_DEQUOTE_TRANS = str.maketrans("", "", "\\\"'")

# Exhaustive cryptsetup 2.x short/long options taking a required value (from
# `cryptsetup --help`, excluding `-c`/`--cipher` and `-s`/`--key-size` which are
# parsed as Guard 4 targets). Shared by `_is_luksformat_argv` and
# `_parse_cryptsetup_cipher_flags` so option arguments (e.g., `--label --`,
# `--volume-key-file --cipher=aes-xts-plain64`, `-I --cipher=aes-xts-plain64`)
# can never spoof flags or hide `luksFormat`.
_CRYPTSETUP_SHORT_ARG_OPTS = frozenset(
    {"B", "I", "M", "S", "T", "b", "d", "h", "i", "l", "o", "p", "t"}
)
_CRYPTSETUP_ALL_SHORT_ARG_OPTS = _CRYPTSETUP_SHORT_ARG_OPTS | frozenset({"c", "s"})
_CRYPTSETUP_LONG_ARG_OPTS = frozenset(
    {
        "--active-name", "--align-payload", "--block-size", "--device-size",
        "--external-tokens-path", "--hash", "--header", "--header-backup-file",
        "--hotzone-size", "--integrity", "--integrity-key-size", "--iter-time",
        "--json-file", "--key-description", "--key-file", "--key-slot",
        "--keyfile-offset", "--keyfile-size", "--keyslot-cipher", "--keyslot-key-size",
        "--label", "--link-vk-to-keyring", "--luks2-keyslots-size",
        "--luks2-metadata-size", "--master-key-file", "--new-key-description",
        "--new-key-size", "--new-key-slot", "--new-keyfile", "--new-keyfile-offset",
        "--new-keyfile-size", "--new-token-id", "--new-volume-key-file",
        "--new-volume-key-keyring", "--offset", "--pbkdf", "--pbkdf-force-iterations",
        "--pbkdf-memory", "--pbkdf-parallel", "--priority", "--progress-frequency",
        "--reduce-device-size", "--resilience", "--resilience-hash", "--sector-size",
        "--size", "--skip", "--subsystem", "--timeout", "--token-id", "--token-type",
        "--tries", "--type", "--uuid", "--veracrypt-pim", "--volume-key-file",
        "--volume-key-keyring",
    }
)
_CRYPTSETUP_ALL_LONG_ARG_OPTS = _CRYPTSETUP_LONG_ARG_OPTS | frozenset({"--cipher", "--key-size"})


def _maybe_has_cryptsetup(text: str) -> bool:
    if "cryptsetup" in text:
        return True
    if "crypt" not in text:
        return False
    return "cryptsetup" in text.translate(_DEQUOTE_TRANS)


def _maybe_has_cryptsetup_luksformat(text: str) -> bool:
    if "cryptsetup" in text and "luksFormat" in text:
        return True
    if "crypt" not in text or "luks" not in text:
        return False
    deq = text.translate(_DEQUOTE_TRANS)
    return "cryptsetup" in deq and "luksFormat" in deq


def _split_punct_tokens(tokens: list[str]) -> list[str]:
    """Split adjacent shell punctuation merged by shlex (e.g., `&&(`, `;(`, `|(`,
    `)|(`, `<(`, `((`) into atomic operators and parens so subshells and process
    substitutions segment cleanly."""
    out: list[str] = []
    for tok in tokens:
        if (
            len(tok) <= 1
            or tok in _CMD_SEPS
            or tok in _REDIR_OPS
            or not all(ch in _PUNCT_CHARS for ch in tok)
        ):
            out.append(tok)
            continue
        i, n = 0, len(tok)
        while i < n:
            if tok[i] in "()":
                out.append(tok[i])
                i += 1
            elif i + 3 <= n and tok[i : i + 3] in _REDIR_OPS:
                out.append(tok[i : i + 3])
                i += 3
            elif i + 2 <= n and tok[i : i + 2] in _TWO_CHAR_PUNCT:
                out.append(tok[i : i + 2])
                i += 2
            else:
                out.append(tok[i])
                i += 1
    return out


def _extract_cmd_substitutions(line: str) -> tuple[str, list[str]]:
    """Extract `$(...)` and backtick command-substitution bodies outside single
    quotes (including inside double-quoted strings like `out="$(cryptsetup ...)"`).
    Any substitution whose body contains a candidate `cryptsetup ... luksFormat`
    is returned for recursion and replaced with `""` in the outer line so
    unquoted `out=$(cryptsetup ...)` is never double-counted."""
    bodies: list[str] = []
    out: list[str] = []
    in_sq = False
    in_dq = False
    i, n = 0, len(line)
    while i < n:
        ch = line[i]
        if in_sq:
            out.append(ch)
            if ch == "'":
                in_sq = False
            i += 1
            continue
        if ch == "\\" and i + 1 < n:
            out.append(line[i : i + 2])
            i += 2
            continue
        if not in_dq and ch == "'":
            in_sq = True
            out.append(ch)
            i += 1
            continue
        if ch == '"':
            in_dq = not in_dq
            out.append(ch)
            i += 1
            continue
        if ch == "$" and i + 1 < n and line[i + 1] == "(":
            depth = 1
            j = i + 2
            sub_sq = False
            sub_dq = False
            while j < n and depth > 0:
                c = line[j]
                if sub_sq:
                    if c == "'":
                        sub_sq = False
                    j += 1
                    continue
                if c == "\\" and j + 1 < n:
                    j += 2
                    continue
                if sub_dq:
                    if c == '"':
                        sub_dq = False
                    j += 1
                    continue
                if c == "'":
                    sub_sq = True
                elif c == '"':
                    sub_dq = True
                elif c == "(":
                    depth += 1
                elif c == ")":
                    depth -= 1
                    if depth == 0:
                        break
                j += 1
            if depth == 0:
                body = line[i + 2 : j]
                if body and _maybe_has_cryptsetup_luksformat(body):
                    bodies.append(body)
                    out.append('""' if not in_dq else "")
                else:
                    out.append(line[i : j + 1])
                i = j + 1
                continue
        if ch == "`":
            j = i + 1
            buf: list[str] = []
            while j < n:
                c = line[j]
                if c == "\\" and j + 1 < n:
                    nxt = line[j + 1]
                    buf.append(nxt if nxt in ("`", "$", "\\", '"') else "\\" + nxt)
                    j += 2
                    continue
                if c == "`":
                    break
                buf.append(c)
                j += 1
            if j < n and line[j] == "`":
                body = "".join(buf)
                if body and _maybe_has_cryptsetup_luksformat(body):
                    bodies.append(body)
                    out.append('""' if not in_dq else "")
                else:
                    out.append(line[i : j + 1])
                i = j + 1
                continue
        out.append(ch)
        i += 1
    return "".join(out), bodies


def _is_test_file(path: Path) -> bool:
    return bool(_TEST_FILE_RE.search(path.name))


def _is_test_path(rel_path: str) -> bool:
    pp = PurePosixPath(rel_path)
    if _TEST_FILE_RE.search(pp.name):
        return True
    return any(part.lower() in _TEST_DIR_PARTS for part in pp.parts[:-1])


def _strip_shell_comment_quote_aware(line: str) -> str:
    """Strip `#` comments ONLY outside single/double quotes (preserving `#`
    inside quoted strings so a quoted `#` before a weak `cryptsetup` flag can
    never hide the invocation)."""
    in_single = False
    in_double = False
    i = 0
    n = len(line)
    while i < n:
        ch = line[i]
        if in_single:
            if ch == "'":
                in_single = False
            i += 1
            continue
        if in_double:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                in_double = False
            i += 1
            continue
        if ch == "\\" and i + 1 < n:
            i += 2
            continue
        if ch == "'":
            in_single = True
            i += 1
            continue
        if ch == '"':
            in_double = True
            i += 1
            continue
        if ch == "#" and (i == 0 or line[i - 1] in " \t;|&()"):
            return line[:i]
        i += 1
    return line


def _unwrap_yaml_inline_array(s: str) -> list[str] | None:
    """Parse a YAML flow sequence like `[cryptsetup, luksFormat, --cipher, des]`."""
    inner = s[1:-1].strip()
    if not inner:
        return []
    items: list[str] = []
    buf: list[str] = []
    in_sq = False
    in_dq = False
    i = 0
    n = len(inner)
    while i < n:
        ch = inner[i]
        if in_sq:
            if ch == "'" and i + 1 < n and inner[i + 1] == "'":
                buf.append("'")
                i += 2
                continue
            if ch == "'":
                in_sq = False
                i += 1
                continue
            buf.append(ch)
            i += 1
            continue
        if in_dq:
            if ch == "\\" and i + 1 < n:
                buf.append(inner[i + 1])
                i += 2
                continue
            if ch == '"':
                in_dq = False
                i += 1
                continue
            buf.append(ch)
            i += 1
            continue
        if ch == "'":
            in_sq = True
            i += 1
            continue
        if ch == '"':
            in_dq = True
            i += 1
            continue
        if ch == ",":
            items.append("".join(buf).strip())
            buf = []
            i += 1
            continue
        buf.append(ch)
        i += 1
    if in_sq or in_dq:
        return None
    items.append("".join(buf).strip())
    return [it for it in items if it != ""]


def _strip_shell_fd_prefixes(line: str) -> str:
    """Remove unquoted numeric file-descriptor prefixes immediately adjacent to
    a redirection operator (`2>>"$LOG"` -> `>>"$LOG"`, `2>&1` -> `>&1`) BEFORE
    `shlex` tokenization so `512 >/dev/null` (space-separated integer arg) is
    never confused with `2>/dev/null` (fd-prefixed redirect)."""
    out: list[str] = []
    in_sq = False
    in_dq = False
    i, n = 0, len(line)
    while i < n:
        ch = line[i]
        if in_sq:
            out.append(ch)
            if ch == "'":
                in_sq = False
            i += 1
            continue
        if in_dq:
            if ch == "\\" and i + 1 < n:
                out.append(line[i : i + 2])
                i += 2
                continue
            out.append(ch)
            if ch == '"':
                in_dq = False
            i += 1
            continue
        if ch == "\\" and i + 1 < n:
            out.append(line[i : i + 2])
            i += 2
            continue
        if ch == "'":
            in_sq = True
            out.append(ch)
            i += 1
            continue
        if ch == '"':
            in_dq = True
            out.append(ch)
            i += 1
            continue
        if ch.isdigit() and (i == 0 or line[i - 1] in " \t;|&(){}"):
            j = i
            while j < n and line[j].isdigit():
                j += 1
            if j < n and line[j] in "<>":
                i = j
                continue
        out.append(ch)
        i += 1
    return "".join(out)


def _has_unquoted_close_bracket(s_clean: str, end_idx: int) -> bool:
    """Return True if an unquoted `]` appears at index `1 <= k < end_idx`
    (honoring `\\"`/`\\\\` inside double quotes and `''` inside single quotes)."""
    in_sq = in_dq = False
    k_idx = 0
    while k_idx < end_idx:
        ch = s_clean[k_idx]
        if in_sq:
            if ch == "'" and k_idx + 1 < end_idx and s_clean[k_idx + 1] == "'":
                k_idx += 2
                continue
            if ch == "'":
                in_sq = False
        elif in_dq:
            if ch == "\\" and k_idx + 1 < end_idx:
                k_idx += 2
                continue
            if ch == '"':
                in_dq = False
        elif ch == "'":
            in_sq = True
        elif ch == '"':
            in_dq = True
        elif ch == "]" and k_idx > 0:
            return True
        k_idx += 1
    return False


def _is_valid_yaml_single_quoted(s: str) -> bool:
    """Return True iff `s` is a single YAML single-quoted scalar (`'...'` where
    every interior `'` is escaped as `''`). Rejects shell lines like
    `'cryptsetup' luksFormat '/dev/sdb'` that merely start and end with `'`."""
    if len(s) < 2 or s[0] != "'" or s[-1] != "'":
        return False
    inner = s[1:-1]
    i, n = 0, len(inner)
    while i < n:
        if inner[i] == "'":
            if i + 1 < n and inner[i + 1] == "'":
                i += 2
                continue
            return False
        i += 1
    return True


def _unwrap_yaml_command_line(line: str) -> tuple[str | None, list[str] | None, str | None]:
    """For YAML files, unwrap `- "cmd..."`, `- 'cmd...'`, `- [cmd, arg, ...]`,
    single-line mapping scalars (`content: "cmd..."`), or unquoted `- cmd ...`.
    Returns (shell_line, execve_argv, error)."""
    s = line.strip()
    stripped_prefix = False
    if s.startswith("- ") or s.startswith("-\t"):
        s = s[1:].strip()
        stripped_prefix = True
    m_scalar = _YAML_MAP_SCALAR_RE.match(s)
    if m_scalar and _maybe_has_cryptsetup_luksformat(m_scalar.group(1)):
        s = m_scalar.group(1).strip()
        stripped_prefix = True
    s_clean = _strip_shell_comment_quote_aware(s).strip()
    if s.startswith("[") and s_clean.endswith("]"):
        # Distinguish YAML flow array `[a, b]` from shell `[ -b "$DEV" ] && ... && [ -e "$DEV" ]`
        # by confirming no unquoted `]` closes before the final character (honoring `\"` and `''`).
        if not _has_unquoted_close_bracket(s_clean, len(s_clean) - 1):
            arr = _unwrap_yaml_inline_array(s_clean)
            if arr is None:
                return None, None, "unclosed quote in YAML inline execve array"
            return None, arr, None
    if len(s_clean) >= 2 and s_clean[0] == '"' and s_clean.endswith('"'):
        try:
            unwrapped = json.loads(s_clean)
        except ValueError:
            # Not a single JSON/YAML double-quoted scalar (e.g. shell `"a" && "b"`):
            # fall back to raw shell parsing.
            return (s if stripped_prefix else line), None, None
        if isinstance(unwrapped, str):
            return unwrapped, None, None
    if _is_valid_yaml_single_quoted(s_clean):
        return s_clean[1:-1].replace("''", "'"), None, None
    return (s if stripped_prefix else line), None, None


_WRAPPER_ARG_OPTS = {
    "sudo": frozenset(
        {
            "-u", "-g", "-C", "-D", "-h", "-p", "-r", "-t", "-T", "-U",
            "--user", "--group", "--close-from", "--chdir", "--host", "--prompt",
            "--role", "--type", "--command-timeout", "--other-user",
        }
    ),
    "env": frozenset({"-u", "-C", "-a", "--unset", "--chdir", "--argv0"}),
    "timeout": frozenset({"-k", "-s", "--kill-after", "--signal"}),
    "nice": frozenset({"-n", "--adjustment"}),
    "ionice": frozenset({"-c", "-n", "-p", "-P", "-u", "--class", "--classdata"}),
    "command": frozenset(),
    "exec": frozenset({"-a"}),
    "nohup": frozenset(),
    "setsid": frozenset(),
    "stdbuf": frozenset({"-i", "-o", "-e", "--input", "--output", "--error"}),
    "flock": frozenset({"-w", "--wait", "--timeout", "-E", "--conflict-exit-code", "--start", "--length"}),
    "chroot": frozenset({"--userspec", "--groups"}),
    "xargs": frozenset(
        {
            "-a", "--arg-file", "-d", "--delimiter", "-E", "-I",
            "-L", "--max-lines", "-n", "--max-args", "-P", "--max-procs",
            "-s", "--max-chars", "--process-slot-var",
        }
    ),
    "systemd-run": frozenset(
        {
            "-u", "--unit", "-p", "--property", "--description", "--slice",
            "--uid", "--gid", "--working-directory", "-E", "--setenv",
            "-M", "--machine", "-H", "--host",
        }
    ),
    "su": frozenset({"-s", "--shell", "-g", "--group", "-G", "--supp-group", "-w", "--whitelist-environment"}),
    "runuser": frozenset({"-s", "--shell", "-g", "--group", "-G", "--supp-group", "-u", "--user", "-w", "--whitelist-environment"}),
}
# Value-taking `doppler run` options (boolean/equals-only flags such as
# `--silent` and `--preserve-env` are intentionally excluded).
_DOPPLER_RUN_ARG_OPTS = frozenset(
    {
        "-p", "--project", "-c", "--config", "-t", "--token", "--timeout",
        "--fallback", "--format", "--mount", "--mount-format",
        "--mount-max-reads", "--mount-template", "--name-transformer",
        "--only-secrets", "--passphrase", "--dynamic-ttl", "--api-host",
        "--attempts", "--config-dir", "--dashboard-host",
        "--dns-resolver-address", "--dns-resolver-proto",
        "--dns-resolver-timeout", "--scope",
    }
)


def _extract_herestrings(tokens: list[str]) -> list[str]:
    """Return every here-string (`<<< <payload>` or `<<<payload`) payload in `tokens`."""
    out: list[str] = []
    i, n = 0, len(tokens)
    while i < n:
        t = tokens[i]
        if t == "<<<" and i + 1 < n:
            out.append(tokens[i + 1])
            i += 2
            continue
        if t.startswith("<<<") and len(t) > 3:
            out.append(t[3:])
        i += 1
    return out


def _scan_wrapper_options(
    cmd: list[str],
    start: int,
    arg_opts: frozenset[str],
    *,
    allow_env_assign: bool = False,
    payload_short: str | None = None,
    payload_longs: frozenset[str] = frozenset(),
) -> tuple[int, str | None, bool, bool]:
    """Scan ONLY a wrapper's own options from `cmd[start:]` up to `--` or the
    first positional operand. Returns `(next_index, payload_or_None, saw_dashdash, saw_user_opt)`.
    Never scans past the wrapper's own options into the wrapped command's flags."""
    j = start
    n = len(cmd)
    saw_user_opt = False
    while j < n:
        tok = cmd[j]
        if tok == "--":
            return j + 1, None, True, saw_user_opt
        if payload_longs:
            if tok in payload_longs:
                return j + 2, (cmd[j + 1] if j + 1 < n else None), False, saw_user_opt
            for pl in payload_longs:
                if tok.startswith(pl + "="):
                    return j + 1, tok.split("=", 1)[1], False, saw_user_opt
        if payload_short is not None and tok == f"-{payload_short}":
            return j + 2, (cmd[j + 1] if j + 1 < n else None), False, saw_user_opt
        if tok in ("-u", "--user") or tok.startswith("--user="):
            saw_user_opt = True
        if tok in arg_opts:
            j += 2
            continue
        if tok.startswith("-") and not tok.startswith("--") and len(tok) > 2:
            step = 1
            for idx_c, ch in enumerate(tok[1:]):
                if ch == "u":
                    saw_user_opt = True
                if payload_short is not None and ch == payload_short:
                    rest = tok[idx_c + 2 :]
                    if rest:
                        return j + 1, rest, False, saw_user_opt
                    return j + 2, (cmd[j + 1] if j + 1 < n else None), False, saw_user_opt
                if f"-{ch}" in arg_opts:
                    if idx_c == len(tok) - 2:
                        step = 2
                    break
            j += step
            continue
        if tok.startswith("-") or (allow_env_assign and _ENV_ASSIGN_RE.match(tok)):
            j += 1
            continue
        break
    return j, None, False, saw_user_opt


def _strip_cmd_wrappers_and_payload(tokens: list[str]) -> tuple[list[str], str | None]:
    """Strip redirections, leading POSIX shell keywords, `VAR=val` env
    assignments, `doppler run [--]`, and standard command wrappers from one
    simple command, stopping strictly at each wrapper's own option boundary.
    Returns `(unwrapped_cmd, string_payload_or_None)` so payload wrappers
    (`env -S`, `flock -c`, `su`/`runuser -c`/`--session-command`,
    `doppler run --command`, `eval`, `sh`/`bash -c`) never collide with the
    wrapped command's own flags."""
    cleaned: list[str] = []
    i, n = 0, len(tokens)
    while i < n:
        t = tokens[i]
        if t in _REDIR_OPS:
            i += 2
            continue
        if _REDIRECT_RE.match(t):
            i += 1
            continue
        cleaned.append(t)
        i += 1
    cmd = cleaned
    while cmd:
        if cmd[0] in _SHELL_LEAD_KEYWORDS:
            cmd = cmd[1:]
            continue
        if _ENV_ASSIGN_RE.match(cmd[0]):
            cmd = cmd[1:]
            continue
        base = posixpath.basename(cmd[0])
        if base == "eval" and len(cmd) >= 2:
            return cmd, " ".join(cmd[1:])
        if base == "doppler" and len(cmd) >= 3 and cmd[1] == "run":
            j, payload, _, _ = _scan_wrapper_options(
                cmd, 2, _DOPPLER_RUN_ARG_OPTS, payload_longs=frozenset({"--command"})
            )
            if payload is not None:
                return cmd, payload
            if j < len(cmd):
                cmd = cmd[j:]
                continue
            break
        if base not in _WRAPPER_ARG_OPTS:
            break
        arg_opts = _WRAPPER_ARG_OPTS[base]
        if base == "env":
            j, payload, _, _ = _scan_wrapper_options(
                cmd, 1, arg_opts, allow_env_assign=True,
                payload_short="S", payload_longs=frozenset({"--split-string"}),
            )
            if payload is not None:
                if j < len(cmd):
                    payload = "env " + payload + " " + shlex.join(cmd[j:])
                else:
                    payload = "env " + payload
                return cmd, payload
            cmd = cmd[j:]
            continue
        if base == "flock":
            j, payload, saw_dd, _ = _scan_wrapper_options(
                cmd, 1, arg_opts, payload_short="c", payload_longs=frozenset({"--command"})
            )
            if payload is not None:
                return cmd, payload
            if j < len(cmd):
                j += 1  # skip lockfile/fd positional arg
            if not saw_dd and j < len(cmd):
                # Also accept `flock <lockfile> -c <payload>` / `--command <payload>`
                t = cmd[j]
                if t in ("-c", "--command"):
                    return cmd, (cmd[j + 1] if j + 1 < len(cmd) else None)
                if t.startswith("--command="):
                    return cmd, t.split("=", 1)[1]
                if t.startswith("-c") and len(t) > 2:
                    return cmd, t[2:]
            cmd = cmd[j:]
            continue
        if base in ("su", "runuser"):
            su_payload_longs = frozenset({"--command", "--session-command"})
            j, payload, saw_dd, saw_u = _scan_wrapper_options(
                cmd, 1, arg_opts, payload_short="c", payload_longs=su_payload_longs
            )
            if payload is not None:
                return cmd, payload
            if saw_dd or (base == "runuser" and saw_u):
                # `runuser -u <user> [--] <cmd...>` executes <cmd...> directly;
                # never re-scan <cmd...>'s flags as runuser options.
                cmd = cmd[j:]
                continue
            # Handle `su <user> -c <payload>` / `su <user> --session-command <payload>`
            if j + 1 < len(cmd):
                j2, payload2, saw_dd2, _ = _scan_wrapper_options(
                    cmd, j + 1, arg_opts, payload_short="c", payload_longs=su_payload_longs
                )
                if payload2 is not None:
                    return cmd, payload2
                if saw_dd2:
                    cmd = cmd[j2:]
                    continue
            break
        j, _, _, _ = _scan_wrapper_options(cmd, 1, arg_opts)
        if base in ("timeout", "chroot") and j < len(cmd):
            j += 1  # skip duration / NEWROOT positional arg
        cmd = cmd[j:]
    return cmd, None


def _strip_cmd_wrappers(tokens: list[str]) -> list[str]:
    cmd, _ = _strip_cmd_wrappers_and_payload(tokens)
    return cmd


def _join_shell_continuations(raw_text: str) -> list[str]:
    """Join trailing `\\` shell line continuations in O(N) time ONLY when the
    current line ends with an unescaped trailing backslash outside `#` comments
    and single quotes (in POSIX shell, `# comment \\` does NOT continue onto
    the next line)."""
    phys = raw_text.splitlines()
    out: list[str] = []
    i, n = 0, len(phys)
    while i < n:
        seg = phys[i]
        if i + 1 >= n or not seg.endswith("\\"):
            out.append(seg)
            i += 1
            continue
        parts: list[str] = []
        in_sq = in_dq = False
        prev_ch = ""
        while True:
            m = len(seg)
            k = 0
            comment_hit = False
            odd_trail_bs = False
            while k < m:
                ch = seg[k]
                if in_sq:
                    if ch == "'":
                        in_sq = False
                    prev_ch = ch
                    k += 1
                elif in_dq:
                    if ch == "\\":
                        if k + 1 < m:
                            prev_ch = seg[k + 1]
                            k += 2
                            continue
                        odd_trail_bs = True
                        break
                    if ch == '"':
                        in_dq = False
                    prev_ch = ch
                    k += 1
                else:
                    if ch == "\\":
                        if k + 1 < m:
                            prev_ch = seg[k + 1]
                            k += 2
                            continue
                        odd_trail_bs = True
                        break
                    if ch == "'":
                        in_sq = True
                    elif ch == '"':
                        in_dq = True
                    elif ch == "#" and (prev_ch == "" or prev_ch in " \t;|&()<>"):
                        comment_hit = True
                        break
                    prev_ch = ch
                    k += 1
            if not comment_hit and odd_trail_bs and i + 1 < n:
                parts.append(seg[:-1])
                i += 1
                seg = phys[i]
                continue
            parts.append(seg)
            break
        out.append("".join(parts))
        i += 1
    return out


def _fold_yaml_block(raw_block: list[str], base_indent: int) -> list[str]:
    """Fold a YAML `>`/`>-`/`>+` block scalar according to YAML 1.2 §8.1.3:
    blank lines, more-indented lines, and full-line `#` comments preserve line
    breaks instead of collapsing into adjacent commands."""
    non_empty_indents = [len(b) - len(b.lstrip(" ")) for b in raw_block if b.strip()]
    block_indent = min(non_empty_indents) if non_empty_indents else base_indent + 1
    folded: list[str] = []
    para: list[str] = []

    def _flush() -> None:
        if para:
            folded.append(" ".join(para))
            para.clear()

    for b in raw_block:
        bs = b.strip()
        if not bs:
            _flush()
            continue
        indent = len(b) - len(b.lstrip(" "))
        if bs.startswith("#") or indent > block_indent:
            _flush()
            folded.append(b)
            continue
        para.append(bs)
    _flush()
    return folded


def _collect_yaml_multiline_commands(lines: list[str]) -> list[str]:
    """Normalize multi-line YAML flow arrays (`- [\\n ...\\n]`), block scalars
    (`- >-`, `- |`, `content: >-`, `content: |`, `- content: >-`), and
    multi-line sequence scalar items (`- cryptsetup\\n  luksFormat ...`) into
    logical lines for `_extract_luksformat_invocations`. Literal (`|`) blocks
    emit their raw lines verbatim without entering YAML flow-array scanning, and
    folded (`>`) blocks preserve YAML 1.2 §8.1.3 paragraph/comment boundaries."""
    out: list[str] = []
    i, n = 0, len(lines)
    while i < n:
        ln = lines[i]
        s = ln.strip()
        if not s:
            out.append(ln)
            i += 1
            continue
        m_seq = _YAML_SEQ_BLOCK_RE.match(s)
        m_map = None if m_seq else _YAML_MAP_BLOCK_RE.match(s)
        if m_seq or m_map:
            if m_seq:
                indicator = m_seq.group(1)
                base_indent = len(ln) - len(ln.lstrip(" "))
            else:
                assert m_map is not None
                indicator = m_map.group(2)
                lead = len(ln) - len(ln.lstrip(" "))
                base_indent = lead + (len(m_map.group(1)) if m_map.group(1) else 0)
            raw_block: list[str] = []
            j = i + 1
            while j < n:
                nxt = lines[j]
                if nxt.strip() and (len(nxt) - len(nxt.lstrip(" "))) <= base_indent:
                    break
                raw_block.append(nxt)
                j += 1
            if indicator == ">":
                out.extend(_fold_yaml_block(raw_block, base_indent))
            else:
                out.extend(raw_block)
            i = j
            continue
        if s.startswith("[") or s.startswith("- ") or s.startswith("-\t") or _YAML_MAP_SCALAR_RE.match(s):
            s_clean = _strip_shell_comment_quote_aware(s).strip()
            m_map_clean = _YAML_MAP_SCALAR_RE.match(s_clean)
            if m_map_clean:
                item = m_map_clean.group(1).strip()
            elif s_clean == "-":
                item = ""
            elif s_clean.startswith("- ") or s_clean.startswith("-\t"):
                item = s_clean[1:].strip()
            else:
                item = s_clean
            if item.startswith("[") and not _has_unquoted_close_bracket(item, len(item)):
                buf = [item]
                j = i + 1
                closed = False
                while j < n:
                    part = _strip_shell_comment_quote_aware(lines[j]).strip()
                    buf.append(part)
                    if part.endswith("]") and not _has_unquoted_close_bracket(
                        part, len(part) - 1
                    ):
                        closed = True
                        break
                    j += 1
                if closed:
                    merged = " ".join(buf)
                    if _unwrap_yaml_inline_array(merged) is not None:
                        out.append(merged)
                        i = j + 1
                        continue
            # Multi-line YAML plain/quoted scalar under a sequence item
            # (e.g., `- cryptsetup\n  luksFormat ...`), skipping comment-only or
            # YAML node-property (`&anchor`/`!!tag`) headers so indented children
            # are never swallowed into a comment or property token.
            if (
                (s.startswith("- ") or s.startswith("-\t"))
                and not _YAML_MAP_KEY_RE.match(s)
                and item
                and not item.startswith(("[", "#", "&", "!"))
            ):
                base_indent = len(ln) - len(ln.lstrip(" "))
                j = i + 1
                cont: list[str] = []
                while j < n:
                    nxt = lines[j]
                    ns = nxt.strip()
                    if not ns:
                        break
                    n_indent = len(nxt) - len(nxt.lstrip(" "))
                    if n_indent <= base_indent or ns.startswith(("- ", "-\t", "#")) or _YAML_MAP_KEY_RE.match(ns):
                        break
                    cont.append(ns)
                    j += 1
                if cont:
                    out.append(ln + " " + " ".join(cont))
                    i = j
                    continue
        # Multi-line YAML mapping-key plain/quoted scalar
        # (e.g., `content: cryptsetup\n  luksFormat ...`), skipping comment-only
        # or YAML node-property (`&anchor`/`!!tag`) headers.
        m_map_sc = _YAML_MAP_SCALAR_RE.match(s)
        if m_map_sc:
            val_clean = _strip_shell_comment_quote_aware(m_map_sc.group(1)).strip()
            if val_clean and not val_clean.startswith(("[", "#", "&", "!")):
                lead = len(ln) - len(ln.lstrip(" "))
                key_indent = lead + (len(s) - len(s[1:].lstrip(" ")) if s.startswith(("- ", "-\t")) else 0)
                j = i + 1
                cont_m: list[str] = []
                while j < n:
                    nxt = lines[j]
                    ns = nxt.strip()
                    if not ns:
                        break
                    n_indent = len(nxt) - len(nxt.lstrip(" "))
                    if n_indent <= key_indent or ns.startswith(("- ", "-\t", "#")) or _YAML_MAP_KEY_RE.match(ns):
                        break
                    cont_m.append(ns)
                    j += 1
                if cont_m:
                    out.append(ln + " " + " ".join(cont_m))
                    i = j
                    continue
        out.append(ln)
        i += 1
    return out


def _is_luksformat_argv(cmd: list[str]) -> bool:
    if not cmd or posixpath.basename(cmd[0]) != "cryptsetup":
        return False
    i, n = 1, len(cmd)
    while i < n:
        tok = cmd[i]
        if tok == "--":
            return i + 1 < n and cmd[i + 1] == "luksFormat"
        if tok == "luksFormat":
            return True
        if tok in _CRYPTSETUP_ALL_LONG_ARG_OPTS:
            i += 2
            continue
        if tok.startswith("--"):
            i += 1
            continue
        if tok.startswith("-") and len(tok) > 1:
            j = 1
            while j < len(tok):
                if tok[j] in _CRYPTSETUP_ALL_SHORT_ARG_OPTS:
                    if j + 1 >= len(tok):
                        i += 1
                    break
                j += 1
            i += 1
            continue
        i += 1
    return False


def _extract_shell_c_payload(cmd: list[str]) -> str | None:
    """If `cmd` is `sh|bash|dash ... -c ... <payload>`, return the first
    non-option positional operand `<payload>` (matching POSIX sh/bash where `-c`
    is a boolean flag that may appear before `-o`/`-O`/`--`/`-` options)."""
    if not cmd or posixpath.basename(cmd[0]) not in {"sh", "bash", "dash"}:
        return None
    seen_c = False
    j = 1
    while j < len(cmd):
        t = cmd[j]
        if t in ("--", "-"):
            j += 1
            break
        if t in ("-o", "+o", "-O", "+O", "--rcfile", "--init-file"):
            j += 2
            continue
        if t.startswith(("-", "+")) and not t.startswith("--") and len(t) > 1:
            flags = t[1:]
            if t.startswith("-") and "c" in flags:
                seen_c = True
            j += 1 + flags.count("o") + flags.count("O")
            continue
        if t.startswith("--"):
            j += 1
            continue
        break
    return cmd[j] if (seen_c and j < len(cmd)) else None


def _extract_luksformat_invocations(
    raw_text: str, is_yaml: bool = False, _depth: int = 0
) -> tuple[list[list[str]], list[str]]:
    """Shared quote-aware command extractor used by BOTH `apparatus_mappers()`
    (router) and `check_luks_cipher_flags()` (arm). Joins non-comment backslash
    continuations, unwraps YAML list-item strings/inline arrays/multiline blocks,
    strips `#` comments outside quotes, recurses into double-quoted/unquoted
    `$(...)` and backtick command substitutions, splits simple commands on shell
    separators (including adjacent-punctuation subshells), strips env/keyword/wrapper
    prefixes (and recurses into `sh`/`bash -c`, `env -S`, `su`/`flock -c`, `eval`,
    and `<<<` here-strings), and returns `(invocations, parse_errors)`."""
    if not _maybe_has_cryptsetup(raw_text):
        if (
            ("\\\n" not in raw_text and "\\\r\n" not in raw_text)
            or not _maybe_has_cryptsetup(raw_text.replace("\\\r\n", "").replace("\\\n", ""))
        ):
            return [], []
    invocations: list[list[str]] = []
    parse_errors: list[str] = []

    def _recurse_payload(payload: str) -> None:
        if payload and _depth < 5:
            sub_inv, sub_err = _extract_luksformat_invocations(
                payload, is_yaml=False, _depth=_depth + 1
            )
            invocations.extend(sub_inv)
            parse_errors.extend(sub_err)

    def _dispatch(argv: list[str]) -> None:
        herestrings = _extract_herestrings(argv)
        cmd, wrapper_payload = _strip_cmd_wrappers_and_payload(argv)
        if wrapper_payload is not None:
            if herestrings:
                wrapper_payload = wrapper_payload + "".join(
                    f" <<< {shlex.quote(hs)}" for hs in herestrings
                )
            _recurse_payload(wrapper_payload)
            return
        if herestrings and cmd and posixpath.basename(cmd[0]) in {"sh", "bash", "dash"}:
            for hs in herestrings:
                _recurse_payload(hs)
        if _is_luksformat_argv(cmd):
            invocations.append(cmd)
        elif _depth < 5:
            payload = _extract_shell_c_payload(cmd)
            if payload:
                _recurse_payload(payload)

    # Real YAML 1.2 judge via PyYAML `compose_all(..., Loader=BaseLoader)`:
    # keeps every scalar as `str`, handles multi-doc `---`, never constructs
    # arbitrary tags, AND preserves duplicate mapping keys (`MappingNode.value`
    # pairs — critical for Terraform `%{ if }/%{ else }` branches repeating
    # `runcmd:`/`content:` keys). Falls back to line-based normalizer on errors.
    if is_yaml and _yaml is not None and _depth == 0:
        nodes: list[object] | None = None
        try:
            nodes = list(_yaml.compose_all(raw_text, Loader=_yaml.BaseLoader))
        except Exception:  # noqa: BLE001
            if "%{" in raw_text:
                try:
                    cleaned_tf = _TF_TEMPLATE_DIRECTIVE_RE.sub("", raw_text)
                    nodes = list(_yaml.compose_all(cleaned_tf, Loader=_yaml.BaseLoader))
                except Exception:  # noqa: BLE001
                    nodes = None
        if nodes is not None and any(nd is not None for nd in nodes):
            def _walk_node(nd: object) -> None:
                if isinstance(nd, _yaml.ScalarNode):
                    sub_inv, sub_err = _extract_luksformat_invocations(
                        nd.value, is_yaml=False, _depth=_depth + 1
                    )
                    invocations.extend(sub_inv)
                    parse_errors.extend(sub_err)
                elif isinstance(nd, _yaml.MappingNode):
                    for _k, v in nd.value:
                        _walk_node(v)
                elif isinstance(nd, _yaml.SequenceNode):
                    items = nd.value
                    if (
                        len(items) >= 2
                        and all(isinstance(c, _yaml.ScalarNode) for c in items)
                        and items[0].value
                        and not any(c in items[0].value for c in " \t\n\r")
                    ):
                        before_i = len(invocations)
                        before_e = len(parse_errors)
                        _dispatch([c.value for c in items])
                        if len(invocations) > before_i or len(parse_errors) > before_e:
                            return
                    for child in items:
                        _walk_node(child)

            for nd in nodes:
                if nd is not None:
                    _walk_node(nd)
            return invocations, parse_errors

    lines = _join_shell_continuations(raw_text)
    if is_yaml:
        lines = _collect_yaml_multiline_commands(lines)

    for raw_line in lines:
        if not _maybe_has_cryptsetup_luksformat(raw_line):
            continue
        line_to_parse: str | None = raw_line
        if is_yaml:
            line_to_parse, execve_argv, yerr = _unwrap_yaml_command_line(raw_line)
            if yerr is not None:
                parse_errors.append(yerr)
                continue
            if execve_argv is not None:
                _dispatch(execve_argv)
                continue
            assert line_to_parse is not None
            if "\n" in line_to_parse and _depth < 5:
                _recurse_payload(line_to_parse)
                continue
        assert line_to_parse is not None
        stripped = _strip_shell_comment_quote_aware(line_to_parse)
        if not _maybe_has_cryptsetup_luksformat(stripped):
            continue
        if _depth < 5:
            stripped, substs = _extract_cmd_substitutions(stripped)
            for subst in substs:
                _recurse_payload(subst)
        if not _maybe_has_cryptsetup_luksformat(stripped):
            continue
        stripped = _strip_shell_fd_prefixes(stripped)
        try:
            lex = shlex.shlex(stripped, posix=True, punctuation_chars=";|&<>()")
            lex.whitespace_split = True
            tokens = _split_punct_tokens(list(lex))
        except ValueError as exc:
            parse_errors.append(str(exc))
            continue
        segment: list[str] = []
        for tok in tokens + [";"]:
            if tok in _CMD_SEPS:
                if segment:
                    _dispatch(segment)
                    segment = []
            else:
                segment.append(tok)
    return invocations, parse_errors


def _cached_luksformat(
    f: Path, raw: str, cache: dict
) -> tuple[list[list[str]], list[str]]:
    key = (f, "luksformat")
    res = cache.get(key)
    if res is None:
        is_yaml = f.suffix.lower() in (".yml", ".yaml")
        res = _extract_luksformat_invocations(raw, is_yaml=is_yaml)
        cache[key] = res
    return res


def _parse_cryptsetup_cipher_flags(
    argv: list[str],
) -> tuple[list[str], list[str], list[str]]:
    """Parse `--cipher`/`-c` and `--key-size`/`-s` flags (including `=value`,
    attached short-flag clusters like `-caes-cbc`/`-qs256`, `--` stop boundary,
    and dangling flag detection) from a `cryptsetup ... luksFormat` argv."""
    ciphers: list[str] = []
    key_sizes: list[str] = []
    errors: list[str] = []
    long_targets = {"--cipher": ciphers, "--key-size": key_sizes}
    short_arg_opts = _CRYPTSETUP_SHORT_ARG_OPTS
    long_arg_opts = _CRYPTSETUP_LONG_ARG_OPTS
    i = 1
    n = len(argv)
    while i < n:
        tok = argv[i]
        if tok == "--":
            break
        if tok == "luksFormat":
            i += 1
            continue
        if tok in long_arg_opts:
            i += 2
            continue
        if tok in long_targets:
            if i + 1 >= n:
                errors.append(f"dangling {tok} flag with no value")
                break
            long_targets[tok].append(argv[i + 1])
            i += 2
            continue
        if tok.startswith(("--cipher=", "--key-size=")):
            flag, val = tok.split("=", 1)
            if not val:
                errors.append(f"empty {flag}= value")
            else:
                long_targets[flag].append(val)
            i += 1
            continue
        if tok.startswith("-") and not tok.startswith("--") and len(tok) > 1:
            j = 1
            while j < len(tok):
                ch = tok[j]
                if ch in ("c", "s"):
                    target = ciphers if ch == "c" else key_sizes
                    rest = tok[j + 1 :]
                    if rest.startswith("="):
                        val = rest[1:]
                        if not val:
                            errors.append(f"empty -{ch}= value")
                        else:
                            target.append(val)
                    elif rest:
                        target.append(rest)
                    else:
                        if i + 1 >= n:
                            errors.append(f"dangling -{ch} flag with no value")
                            break
                        i += 1
                        target.append(argv[i])
                    break
                if ch in short_arg_opts:
                    if j + 1 >= len(tok) and i + 1 < n:
                        i += 1
                    break
                j += 1
            i += 1
            continue
        i += 1
    return ciphers, key_sizes, errors


def check_luks_cipher_flags(
    label: str,
    files: list[Path],
    repo_root: Path,
    cache: dict,
    fails: list[str],
    *,
    require_non_empty: bool = False,
    checked_files: set[Path] | None = None,
) -> None:
    """Guard 4 (#13767 / #13772 / ADR-343, MB-P7 / MB-P7b): unconditionally
    reject any explicit weak `--cipher`/`-c` (other than `aes-xts-plain64`) or
    `--key-size`/`-s` (other than `512`) AND require explicit `--cipher` +
    `--key-size` pinning on every non-test `cryptsetup ... luksFormat` site."""
    prod_files = [f for f in files if not _is_test_file(f)]
    if require_non_empty and files and not prod_files:
        fails.append(
            f"FAIL: {label} resolved LUKS apparatus contains only test files -> "
            "provide or pin a non-test LUKS apparatus file under apps/*/infra/"
        )
        return
    # MUTATION-TARGET: MB-P7 start (unconditional rejection of explicit weak LUKS cipher/key-size flags)
    for f in prod_files:
        if checked_files is not None:
            if f in checked_files:
                continue
            checked_files.add(f)
        raw = cache.get(f)
        if raw is None:
            raw = read_text(f)
            cache[f] = raw
        rel = f.relative_to(repo_root).as_posix() if f.is_relative_to(repo_root) else str(f)
        invocations, p_errs = _cached_luksformat(f, raw, cache)
        for pe in p_errs:
            fails.append(
                f"FAIL: {label} ({rel}) unparseable cryptsetup luksFormat line ({pe}) -> "
                "fix shell quoting so Layer A can inspect --cipher/--key-size flags"
            )
        for argv in invocations:
            ciphers, key_sizes, f_errs = _parse_cryptsetup_cipher_flags(argv)
            for fe in f_errs:
                fails.append(
                    f"FAIL: {label} ({rel}) invalid cryptsetup luksFormat flag ({fe}) -> "
                    "pass valid --cipher aes-xts-plain64 --key-size 512"
                )
            for c in ciphers:
                if c != "aes-xts-plain64":
                    fails.append(
                        f"FAIL: {label} ({rel}) cryptsetup luksFormat passes weak cipher "
                        f"'{c}' (expected 'aes-xts-plain64') -> pin --cipher aes-xts-plain64"
                    )
            for ks in key_sizes:
                if ks != "512":
                    fails.append(
                        f"FAIL: {label} ({rel}) cryptsetup luksFormat passes weak key-size "
                        f"'{ks}' (expected '512' for 256-bit effective XTS) -> pin --key-size 512"
                    )
            # MUTATION-TARGET: MB-P7b start (mandatory explicit --cipher and --key-size pinning on every luksFormat)
            if not ciphers and not any(k in e for e in f_errs for k in ("--cipher", "-c")):
                fails.append(
                    f"FAIL: {label} ({rel}) cryptsetup luksFormat omits explicit --cipher "
                    "(expected 'aes-xts-plain64') -> pin --cipher aes-xts-plain64"
                )
            if not key_sizes and not any(k in e for e in f_errs for k in ("--key-size", "-s")):
                fails.append(
                    f"FAIL: {label} ({rel}) cryptsetup luksFormat omits explicit --key-size "
                    "(expected '512' for 256-bit effective XTS) -> pin --key-size 512"
                )
            # MUTATION-TARGET: MB-P7b end
    # MUTATION-TARGET: MB-P7 end

