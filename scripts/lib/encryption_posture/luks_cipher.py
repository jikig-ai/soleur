"""Guard 4: LUKS weak cipher/key-size detection and cryptsetup argv parsing."""

from __future__ import annotations

import json
import posixpath
import re
import shlex
from pathlib import Path, PurePosixPath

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


def _unwrap_yaml_command_line(line: str) -> tuple[str | None, list[str] | None, str | None]:
    """For YAML files, unwrap `- "cmd..."`, `- 'cmd...'`, `- [cmd, arg, ...]`,
    or unquoted `- cmd ...`. Returns (shell_line, execve_argv, error)."""
    s = line.strip()
    stripped_dash = False
    if s.startswith("- ") or s.startswith("-\t"):
        s = s[1:].strip()
        stripped_dash = True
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
            return (s if stripped_dash else line), None, None
        if isinstance(unwrapped, str):
            return unwrapped, None, None
    if len(s_clean) >= 2 and s_clean[0] == "'" and s_clean.endswith("'"):
        return s_clean[1:-1].replace("''", "'"), None, None
    return (s if stripped_dash else line), None, None


_WRAPPER_ARG_OPTS = {
    "sudo": frozenset(
        {
            "-u", "-g", "-C", "-D", "-h", "-p", "-r", "-t", "-T", "-U",
            "--user", "--group", "--close-from", "--chdir", "--host", "--prompt",
            "--role", "--type", "--command-timeout", "--other-user",
        }
    ),
    "env": frozenset({"-u", "-C", "-S", "--unset", "--chdir", "--split-string"}),
    "timeout": frozenset({"-k", "-s", "--kill-after", "--signal"}),
    "nice": frozenset({"-n", "--adjustment"}),
    "ionice": frozenset({"-c", "-n", "-p", "-P", "-u", "--class", "--classdata"}),
    "command": frozenset(),
    "exec": frozenset({"-a"}),
    "nohup": frozenset(),
    "setsid": frozenset(),
    "stdbuf": frozenset({"-i", "-o", "-e", "--input", "--output", "--error"}),
}


def _strip_cmd_wrappers(tokens: list[str]) -> list[str]:
    """Strip redirections (including fd-prefixed `2>>"$LOG"` / `&>` / `<<<`),
    leading POSIX shell control keywords (`if`, `!`, `{`, `then`, `do`, `time`),
    `VAR=val` env assignments, `doppler run --`, and standard command wrappers
    (`sudo`, `env`, `timeout`, `command`, `exec`, `nice`, `ionice`, `nohup`,
    `setsid`, `stdbuf`) from one simple command."""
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
        if base == "doppler" and len(cmd) >= 3 and cmd[1] == "run":
            if "--" in cmd[2:]:
                cmd = cmd[cmd.index("--", 2) + 1 :]
                continue
            break
        if base not in _WRAPPER_ARG_OPTS:
            break
        arg_opts = _WRAPPER_ARG_OPTS[base]
        j = 1
        while j < len(cmd):
            tok = cmd[j]
            if tok == "--":
                j += 1
                break
            if tok in arg_opts:
                j += 2
            elif tok.startswith("-") and not tok.startswith("--") and len(tok) > 2:
                # Scan short-option cluster left-to-right: if an earlier char
                # takes an argument (`-uroot`), it consumes the rest of `tok`
                # (`j += 1`); only consume the next token (`j += 2`) when the
                # first arg-taking char sits at the very end (`-Eu root`).
                step = 1
                for idx_c, ch in enumerate(tok[1:]):
                    if f"-{ch}" in arg_opts:
                        if idx_c == len(tok) - 2:
                            step = 2
                        break
                j += step
            elif tok.startswith("-") or (base == "env" and _ENV_ASSIGN_RE.match(tok)):
                j += 1
            else:
                break
        if base == "timeout" and j < len(cmd):
            j += 1  # skip duration positional arg
        cmd = cmd[j:]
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


def _collect_yaml_multiline_commands(lines: list[str]) -> list[str]:
    """Normalize multi-line YAML flow arrays (`- [\\n ...\\n]`) and folded/literal
    scalar items (`- >-\\n ...` / `content: >-\\n ...` / `- |\\n ...`) into
    logical lines for `_extract_luksformat_invocations`. Folded (`>`) blocks
    replace their raw indented lines so split compliant invocations are not
    double-scanned or false-flagged."""
    out: list[str] = []
    i, n = 0, len(lines)
    while i < n:
        ln = lines[i]
        s = ln.strip()
        s_clean = _strip_shell_comment_quote_aware(s).strip()
        item = (
            s_clean[1:].strip()
            if (s_clean.startswith("- ") or s_clean.startswith("-\t"))
            else s_clean
        )
        if item.startswith("[") and not _has_unquoted_close_bracket(item, len(item)):
            buf = [item]
            j = i + 1
            while j < n:
                part = _strip_shell_comment_quote_aware(lines[j]).strip()
                buf.append(part)
                if part.endswith("]") and not _has_unquoted_close_bracket(
                    part, len(part) - 1
                ):
                    break
                j += 1
            merged = " ".join(buf)
            if "cryptsetup" in merged and "luksFormat" in merged:
                out.append(merged)
            i = j + 1
            continue
        m_block = re.match(
            r"^(?:-\s+([>|])|[A-Za-z0-9_.-]+:\s+(>))(?:[1-9]?[+-]?|[+-]?[1-9]?)\s*(?:#.*)?$",
            s,
        )
        if m_block:
            indicator = m_block.group(1) or m_block.group(2)
            base_indent = len(ln) - len(ln.lstrip(" "))
            raw_block: list[str] = []
            j = i + 1
            while j < n:
                nxt = lines[j]
                if nxt.strip() and (len(nxt) - len(nxt.lstrip(" "))) <= base_indent:
                    break
                raw_block.append(nxt)
                j += 1
            if indicator == ">":
                merged = " ".join(b.strip() for b in raw_block if b.strip())
                if "cryptsetup" in merged and "luksFormat" in merged:
                    out.append(merged)
            else:
                out.extend(raw_block)
            i = j
            continue
        out.append(ln)
        i += 1
    return out


def _is_luksformat_argv(cmd: list[str]) -> bool:
    if not cmd or posixpath.basename(cmd[0]) != "cryptsetup":
        return False
    for idx, tok in enumerate(cmd[1:], start=1):
        if tok == "--":
            return idx + 1 < len(cmd) and cmd[idx + 1] == "luksFormat"
        if tok == "luksFormat":
            return True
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
    strips `#` comments outside quotes, splits simple commands on shell
    separators, strips env/keyword/wrapper prefixes (and recurses into
    `sh`/`bash -c`), and returns `(invocations, parse_errors)`."""
    if "cryptsetup" not in raw_text:
        if (
            ("\\\n" not in raw_text and "\\\r\n" not in raw_text)
            or "cryptsetup" not in raw_text.replace("\\\r\n", "").replace("\\\n", "")
        ):
            return [], []
    lines = _join_shell_continuations(raw_text)
    if is_yaml:
        lines = _collect_yaml_multiline_commands(lines)
    invocations: list[list[str]] = []
    parse_errors: list[str] = []

    def _dispatch(argv: list[str]) -> None:
        cmd = _strip_cmd_wrappers(argv)
        if _is_luksformat_argv(cmd):
            invocations.append(cmd)
        elif _depth < 2:
            payload = _extract_shell_c_payload(cmd)
            if payload:
                sub_inv, sub_err = _extract_luksformat_invocations(
                    payload, is_yaml=False, _depth=_depth + 1
                )
                invocations.extend(sub_inv)
                parse_errors.extend(sub_err)

    for raw_line in lines:
        if "cryptsetup" not in raw_line or "luksFormat" not in raw_line:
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
            if "\n" in line_to_parse and _depth < 2:
                sub_inv, sub_err = _extract_luksformat_invocations(
                    line_to_parse, is_yaml=False, _depth=_depth + 1
                )
                invocations.extend(sub_inv)
                parse_errors.extend(sub_err)
                continue
        assert line_to_parse is not None
        stripped = _strip_shell_comment_quote_aware(line_to_parse)
        if "cryptsetup" not in stripped or "luksFormat" not in stripped:
            continue
        stripped = _strip_shell_fd_prefixes(stripped)
        try:
            lex = shlex.shlex(stripped, posix=True, punctuation_chars=";|&<>()")
            lex.whitespace_split = True
            tokens = list(lex)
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
    # Other cryptsetup short/long options that take a required argument
    short_arg_opts = frozenset({"d", "h", "i", "l", "o", "S", "t", "T", "M", "p", "b"})
    long_arg_opts = frozenset(
        {
            "--type", "--label", "--subsystem", "--uuid", "--key-file", "--header",
            "--hash", "--pbkdf", "--iter-time", "--pbkdf-memory", "--pbkdf-parallel",
            "--pbkdf-force-iterations", "--sector-size", "--key-slot", "--keyfile-offset",
            "--keyfile-size", "--offset", "--skip", "--align-payload", "--integrity",
            "--master-key-file", "--luks2-metadata-size", "--luks2-keyslots-size",
            "--timeout", "--tries", "--device-size",
        }
    )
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
    """Guard 4 (#13767 / ADR-343): unconditionally reject any explicit weak
    `--cipher`/`-c` (other than `aes-xts-plain64`) or `--key-size`/`-s` (other
    than `512`) on non-test `cryptsetup ... luksFormat` invocations."""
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

