#!/usr/bin/env python3
"""Layer A encryption-posture detector (ADR-140).

Loads `scripts/encryption-posture-ledger.json` (schema:
`scripts/encryption-posture-ledger.schema.json`) and mechanically resolves every
claim it makes against real code. This is a SECURITY GATE, not a documentation
lint: the headline failure mode it exists to catch is a ledger row asserting
`mechanism: luks` for a volume that is actually plaintext, citing a SIBLING
volume's LUKS apparatus by name-similarity (the `#6588` class — `hcloud_volume.
workspaces` sits beside `hcloud_volume.workspaces_luks`, and any name/mount-path
join lets the plaintext row cite the encrypted sibling's evidence and PASS).
See ADR-140 and `knowledge-base/project/plans/
2026-07-23-feat-encryption-posture-design-time-default-plan.md` (Plan Review
Revisions R1-R11) for the full design rationale.

Modes
-----
--repo-sweep (default)  Load + schema-validate the ledger, run every check below.
                        Exit 0 = PASS, non-zero = FAIL. One `FAIL: <what> -> <fix>`
                        line per violation (stderr) + a summary line (stdout).
--report                Same as --repo-sweep, plus always prints a parity table
                        (*.tf resource-type inventory vs. ledgered rows).
--check-templates       Validates the (not-yet-landed) `## Encryption Posture`
                        blocks in plan-issue-templates.md against this schema's
                        field set. SKIPs gracefully (exit 0) until Phase 5 lands
                        the heading.
--json                  Emits the schema-validated ledger as JSON to stdout (the
                        single-parser contract Layer B shells out to).

Checks implemented (each independently mutation-testable; see
lint-encryption-posture.test.sh's `--mutation`-style battery MB-1..MB-16, MB-P1..MB-P7)
--------------------------------------------------------------------------------------
  a. Three-way *.tf resource-type partition (R7): every `resource "<type>"`
     found under apps/*/infra/**/*.tf (and top-level infra/**/*.tf, if present)
     must be classified in ledger.store_classes or ledger.non_store_types, else
     FAIL fail-closed. A store_classes instance absent from ledger.stores FAILs
     "unledgered store".
  b. Volume-identity binding for mechanism:luks (R1 — the headline check):
     resolved ONLY via the row's device_binding (volume + attachment + mapper
     addresses), never by name similarity. See check_luks_row().
  c. provider-managed:<attestation> requires a named attestation + URL +
     retrieved_on; boilerplate ("the provider handles it" etc.) and staleness
     (>365 days, R9) both FAIL.
  d. plaintext-exception / cert_verification:off / owned classical-exception
     require an exception/pqc_exception block with justification, tracking_issue
     (^#\\d+$), reevaluate_when, expires_on; an expired exception FAILs, and so
     does an expires_on more than EXCEPTION_MAX_DAYS (90) after the sweep date
     (R3's horizon cap, #8620; offline date arithmetic only), or one that is not
     a real calendar date. An exception/pqc_exception block on a row that needs
     none (including vendor-blocked connections) FAILs too (#8620, #13767).
  e. disclosed_as (R5): every value other than not-publicly-claimed, on every
     store mechanism, connection, and asymmetric primitive carrying the key,
     must be a docs/legal/<file>:<anchor> citation (relative, normalised, no
     symlink in the path, anchor >= 8 characters) that resolves in the canonical
     file AND in its published mirror plugins/soleur/docs/pages/legal/<file>; a
     missing mirror file FAILs whenever that mirror directory exists (#8620). A
     plaintext-exception row whose anchor (any occurrence, canonical or mirror)
     sits in text asserting encryption FAILs (the exact `#6588` join gap); so
     does a cert_verification:off connection whose anchor asserts secure
     transport.
  f. does_not_defend is mandatory and rejected when empty/none/n/a (NOT a
     verbatim-restatement regex — R10 deleted that as a vacuous semantic check).
  g. Positive-work floor (R8): expected store count is computed from a *.tf
     scan + the committed non_iac_stores catalog, NEVER from the ledger's own
     row count (so deleting a row cannot silently lower the floor).
  h. Hermeticity: no network calls, no `gh`/`curl`, no reads outside --repo-root.
  i. Guard 1 — PQC anti-overclaim & pqc_exception polarity (ADR-343, MB-P1/MB-P1b/MB-P2):
     fails if any unverified row cites PQC wording in docs/legal/ or its mirror,
     if any unlinked legal doc passage matches PQC wording (including multi-line
     wraps, HTML comments/tags, CommonMark escapes, NFKC/ZWSP), or if owned vs.
     vendor-blocked pqc_exception / min_tls_version / completeness rules fail.
  j. Guard 2 — Provider DPA & expenses parity (ADR-343, MB-P3/MB-P4/MB-P4b):
     cross-checks providers[] against Vendor DPA Status (preventing cross-vendor
     laundering, not-in-dpa-table dodges, and omitted open DPAs), Tier-1
     Recurring expenses (active-status allowlist + not-in-expenses dodge guard),
     and 180-day retrieved_on freshness with 14-day advance warnings.
  k. Guard 3 — Code resolution (ADR-343, MB-P5/MB-P6): resolves every explicit
     repo-relative code path in connections[].enforced_at and
     asymmetric_primitives[].enforced_at (blocking self-certification/docs/tests)
     and verifies app-layer-envelope:<scheme> evidence anchor(s) in
     comment-stripped non-test application code.
  l. Guard 4 — LUKS weak cipher/key-size guard (ADR-343, MB-P7): unconditionally
     rejects explicit weak --cipher/-c (other than aes-xts-plain64) or
     --key-size/-s (other than 512) across non-test cryptsetup luksFormat sites.

Exit codes: 0 PASS (or a graceful skip), 1 one or more FAIL, 2 argument/IO error.
"""

from __future__ import annotations

import argparse
import html
import json
import os
import posixpath
import re
import shlex
import sys
import unicodedata
from datetime import date, datetime, timezone
from pathlib import Path, PurePosixPath

# --- Shared constants --------------------------------------------------------

STORE_KIND_ENUM = {
    "guest-luks-volume",
    "provider-bucket",
    "provider-db",
    "log-sink",
    "secret-store",
}
STORE_CLASS_KIND_ENUM = {"guest-luks-volume", "provider-bucket", "provider-db"}
CERT_VERIFICATION_VALUES = {"on", "off"}
AT_REST_PQC_STATUS_VALUES = {
    "symmetric-256-grover-safe",
    "hybrid-pqc",
    "classical-only",
    "unverified",
    "plaintext-exception",
}
MIN_TLS_VERSION_VALUES = {"1.2", "1.3", "ssh-2", "none"}
PQC_KEX_VALUES = {
    "hybrid-mlkem",
    "hybrid-sntrup",
    "classical-exception",
    "vendor-blocked",
    "n/a-plaintext-exception",
}
ASYM_CLASS_VALUES = {"class-b-kex-escrow", "class-c-signature-pki"}
ASYM_PQC_STATUS_VALUES = {
    "hybrid-pqc",
    "pqc-only",
    "classical-only",
    "vendor-blocked",
    "disabled",
}
PROVIDER_TIER_VALUES = {"tier-1", "tier-2"}
PROVIDER_DPA_STATUS_VALUES = {
    "signed",
    "auto",
    "auto-verification-pending",
    "pending",
    "not-executed",
    "not-in-dpa-table",
}
PROVIDER_STALE_DAYS = 180

TRACKING_ISSUE_RE = re.compile(r"^#[0-9]+$")
DATE_RE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
LIVE_VERIFICATION_RE = re.compile(r"^(available|unavailable:.+)$")


def iso_date(value) -> date | None:
    """A real calendar date in exact YYYY-MM-DD form, else None. fullmatch, not `^...$`
    (`$` also matches before a trailing newline); an impossible date such as 2027-02-30
    is None, so the caller reports a FAIL line instead of the sweep dying on a traceback."""
    if not isinstance(value, str) or not DATE_RE.fullmatch(value):
        return None
    try:
        return date.fromisoformat(value)
    except ValueError:
        return None


# Bare "the provider handles it" boilerplate — never a valid attestation, no
# matter how it's worded. Substring match on the lower-cased attestation name
# + evidence string.
BOILERPLATE_PHRASES = (
    "the provider handles it",
    "provider handles",
    "encrypted by default",
)

# does_not_defend must be a real, concrete sentence — not a placeholder.
DENY_DOES_NOT_DEFEND = {"", "none", "n/a", "na", "not applicable"}

STALE_ATTESTATION_DAYS = 365

RESOURCE_RE = re.compile(r'resource\s+"([A-Za-z0-9_]+)"\s+"([A-Za-z0-9_]+)"\s*\{')


# --- Generic .tf / infra-file parsing helpers --------------------------------


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def find_tf_files(repo_root: Path) -> list[Path]:
    """apps/**/*.tf + (top-level) infra/**/*.tf — the R7 scan scope (pruning
    vendored/generated directories via `_PKG_SKIP_DIRS`)."""
    files: list[Path] = []
    for base in ("apps", "infra"):
        root = repo_root / base
        if not root.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if d not in _PKG_SKIP_DIRS)
            for fn in sorted(filenames):
                if fn.endswith(".tf"):
                    p = Path(dirpath) / fn
                    if p.is_file():
                        files.append(p)
    return files


def find_infra_files(repo_root: Path) -> list[Path]:
    """Every file under apps/*/infra/ — the R1 clause-(a) LUKS apparatus scope
    (cloud-init, bootstrap, OR cutover; any file, not just *.tf)."""
    files: list[Path] = []
    apps_dir = repo_root / "apps"
    if apps_dir.is_dir():
        for app_dir in sorted(p for p in apps_dir.iterdir() if p.is_dir()):
            infra_dir = app_dir / "infra"
            if infra_dir.is_dir():
                files.extend(sorted(p for p in infra_dir.rglob("*") if p.is_file()))
    return files


def extract_resource_blocks(text: str) -> list[tuple[str, str, str]]:
    """Return [(type, name, block_text_including_braces), ...] via a simple
    brace-depth scan (good enough for the flat HCL these infra files use)."""
    blocks: list[tuple[str, str, str]] = []
    for m in RESOURCE_RE.finditer(text):
        type_, name = m.group(1), m.group(2)
        start = m.end() - 1  # index of the opening '{'
        depth = 0
        i = start
        n = len(text)
        while i < n:
            ch = text[i]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    break
            i += 1
        blocks.append((type_, name, text[start : i + 1]))
    return blocks


def parse_address(addr: str) -> tuple[str, str] | None:
    if not addr or "." not in addr:
        return None
    type_, name = addr.split(".", 1)
    return type_, name


def scan_tf_inventory(
    tf_files: list[Path], cache: dict[Path, str]
) -> dict[str, list[str]]:
    """type -> [resource addresses] across the whole R7 scan scope."""
    inventory: dict[str, list[str]] = {}
    for f in tf_files:
        text = cache.get(f)
        if text is None:
            text = read_text(f)
            cache[f] = text
        for t, n, _block in extract_resource_blocks(text):
            inventory.setdefault(t, []).append(f"{t}.{n}")
    return inventory


# --- R1: guest-side LUKS apparatus resolution --------------------------------


def attachment_binds_volume(attach_code: str, attach_skel: str, volume_addr: str) -> bool:
    """Structural check: does this attachment's ONE top-level `volume_id` argument literally reference
    the claimed volume resource? (Not name-similarity - a literal HCL ref; a string or a nested map
    key spelling `volume_id = <volume>.id` is not an argument.)"""
    parsed = parse_address(volume_addr)
    if not parsed:
        return False
    vtype, vname = parsed
    vid = [v for d, v in attr_sites(attach_code, attach_skel, "volume_id") if d == 1]
    return len(vid) == 1 and bool(re.fullmatch(rf"{re.escape(vtype)}\.{re.escape(vname)}\.id", vid[0]))


def file_has_secret_pair(text: str) -> bool:
    return bool(re.search(r'resource\s+"random_password"', text)) and bool(
        re.search(r'resource\s+"doppler_secret"', text)
    )


def resolve_mapper_operand(file_text: str, raw_token: str) -> str | None:
    """A literal token resolves to itself. A `$VAR` / `${VAR}` token resolves
    ONE level via a same-file `VAR="${OTHER:-default}"` or `VAR="literal"`
    assignment, taking the `:-` default literal (R1). Anything requiring a
    second level, or with no assignment found, is unresolved (None)."""
    tok = raw_token.strip()
    # Defensive: shlex.split (the caller's tokenizer) already strips a
    # balanced pair of surrounding double-quotes, but strip again here so this
    # function is correct even if a caller ever hands it a raw, un-tokenized
    # operand like `"$MAPPER_NAME"`.
    if len(tok) >= 2 and tok.startswith('"') and tok.endswith('"'):
        tok = tok[1:-1]
    if not tok.startswith("$"):
        return tok
    varname = tok[1:].strip("{}")
    m = re.search(
        rf'\b{re.escape(varname)}\s*=\s*"\$\{{[A-Za-z_][A-Za-z0-9_]*:-([^}}"]*)\}}"',
        file_text,
    )
    if m:
        return m.group(1)
    m2 = re.search(rf'\b{re.escape(varname)}\s*=\s*"([^"$]+)"', file_text)
    if m2:
        return m2.group(1)
    return None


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
    """Extract multi-line YAML flow arrays (`- [\\n ...\\n]`) and folded/literal
    scalar items (`- >-\\n ...` / `- |\\n ...`) that mention `cryptsetup` and
    `luksFormat` into single-line forms for `_extract_luksformat_invocations`."""
    extra: list[str] = []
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
                extra.append(merged)
            i = j + 1
            continue
        if re.match(r"^-\s+[>|][+-]?\s*(?:#.*)?$", s):
            base_indent = len(ln) - len(ln.lstrip(" "))
            buf = []
            j = i + 1
            while j < n:
                nxt = lines[j]
                if nxt.strip() and (len(nxt) - len(nxt.lstrip(" "))) <= base_indent:
                    break
                buf.append(nxt.strip())
                j += 1
            merged = " ".join(b for b in buf if b)
            if "cryptsetup" in merged and "luksFormat" in merged:
                extra.append(merged)
            i = j
            continue
        i += 1
    return extra


def _is_luksformat_argv(cmd: list[str]) -> bool:
    if not cmd or posixpath.basename(cmd[0]) != "cryptsetup":
        return False
    for tok in cmd[1:]:
        if tok == "--":
            return False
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
        lines = lines + _collect_yaml_multiline_commands(lines)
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
    # Other cryptsetup short options that take a required argument
    short_arg_opts = frozenset({"d", "h", "i", "l", "o", "S", "t", "T", "M", "p", "b"})
    i = 1
    n = len(argv)
    while i < n:
        tok = argv[i]
        if tok == "--":
            break
        if tok == "luksFormat":
            i += 1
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
    # MUTATION-TARGET: MB-P7 end


def apparatus_mappers(
    text: str,
    resolve,
    raw_text: str | None = None,
    is_yaml: bool = False,
    invocations: list[list[str]] | None = None,
) -> set[str]:
    """Every mapper a `cryptsetup luksOpen ... <device> <mapper>` site in `text` resolves to, for a
    text that ALSO carries a `cryptsetup ... luksFormat` (parsed via the shared quote-aware
    `_extract_luksformat_invocations` extractor used by Guard 4). Scans EVERY luksOpen occurrence
    (re.finditer): a file may carry a second, mapper-less luksOpen (a `--test-passphrase` escrow
    probe) ahead of or behind the real one. `resolve(text, operand)` is the operand resolver."""
    mappers: set[str] = set()
    if invocations is None:
        invocations, _errs = _extract_luksformat_invocations(
            raw_text if raw_text is not None else text, is_yaml=is_yaml
        )
    if not invocations:
        return mappers
    for m in re.finditer(r"cryptsetup\s+luksOpen\b([^\n]*)", text):
        positionals = _luksopen_positionals(m.group(1))
        if len(positionals) < 2:
            continue  # no mapper operand at this site (e.g. --test-passphrase)
        mapper = resolve(text, positionals[-1])
        if mapper is not None:
            mappers.add(mapper)
    return mappers


def scan_apparatus(
    infra_files: list[Path], cache: dict
) -> dict[str, list[Path]]:
    """resolved_mapper -> [files] having BOTH a `cryptsetup ... luksFormat` AND a
    `cryptsetup luksOpen ... <device> <mapper>` site, keyed by the resolved mapper. Cached per
    `infra_files` tuple (mirroring `scan_mount_evidence`)."""
    key = ("apparatus", tuple(infra_files))
    if key not in cache:
        result: dict[str, list[Path]] = {}
        for f in infra_files:
            raw = cache.get(f)
            if raw is None:
                raw = read_text(f)
                cache[f] = raw
            invocations, _errs = _cached_luksformat(f, raw, cache)
            if not invocations:
                continue
            for mapper in apparatus_mappers(
                _infra_view(f, cache), resolve_mapper_operand, invocations=invocations
            ):
                result.setdefault(mapper, []).append(f)
        cache[key] = result
    return cache[key]


_MAPPER_PATH_RE = re.compile(r"/dev/mapper/([\w-]+)")
_MOUNT_LINE_RE = re.compile(r"[ \t]*MOUNT=")
_MAPPER_LINE_RE = re.compile(r"[ \t]*MAPPER=/dev/mapper/")


def mount_evidence(text: str, fstab_shaped: bool = False) -> list[tuple[str, str]]:
    """[(mapper name, 'fstab'|'gate')]: an fstab-context `/dev/mapper/<name>` line, OR a
    `MAPPER=/dev/mapper/<name>` line paired with a `MOUNT=` line in the same text. `fstab_shaped` adds
    the arm only a PINNED file is read with: an fstab-shaped line held in a variable assignment."""
    found: list[tuple[str, str]] = []
    lines = text.splitlines()
    has_mount_line = any(_MOUNT_LINE_RE.match(ln) for ln in lines)
    for ln in lines:
        fstab_ctx = "fstab" in ln
        for m in _MAPPER_PATH_RE.finditer(ln):
            if fstab_ctx:
                found.append((m.group(1), "fstab"))
            elif has_mount_line and _MAPPER_LINE_RE.match(ln):
                found.append((m.group(1), "gate"))
        # MUTATION-TARGET: MB-L2 start (fstab-shaped mount evidence in a variable assignment)
        if fstab_shaped:
            fm = _FSTAB_SHAPED.match(ln)
            if fm:
                found.append((fm.group(2), "fstab"))
        # MUTATION-TARGET: MB-L2 end
    return found


def _infra_view(f: Path, cache: dict) -> str:
    """The comment-stripped (shell/YAML) text of one infra file, read once."""
    key = (f, "view")
    if key not in cache:
        text = cache.get(f)
        if text is None:
            text = read_text(f)
            cache[f] = text
        cache[key] = line_comment_view(text)
    return cache[key]


def scan_mount_evidence(
    infra_files: list[Path], cache: dict
) -> dict[str, list[tuple[Path, str]]]:
    """mapper_name -> [(file, 'fstab'|'gate')] over the comment-stripped infra files."""
    key = ("mount-evidence", tuple(infra_files))
    if key not in cache:
        result: dict[str, list[tuple[Path, str]]] = {}
        for f in infra_files:
            for name, kind in mount_evidence(_infra_view(f, cache)):
                result.setdefault(name, []).append((f, kind))
        cache[key] = result
    return cache[key]


def check_singleton_binding(
    store_addr: str,
    db: dict,
    attach_code: str,
    attach_skel: str,
    attach_file_text: str,
    fails: list[str],
) -> bool:
    vol_addr = db["volume"]
    attach_addr = db["attachment"]
    # MUTATION-TARGET: MB-8 start (R1 volume-identity binding — the false-PASS
    # blocker. Both sub-checks below are what stops a plaintext row from
    # citing a sibling volume's LUKS apparatus.)
    if not attachment_binds_volume(attach_code, attach_skel, vol_addr):
        fails.append(
            f"FAIL: {store_addr} device_binding.attachment {attach_addr} does "
            f"not attach device_binding.volume {vol_addr} -> fix device_binding "
            "to a real, matching volume/attachment pair"
        )
        return False
    if not file_has_secret_pair(attach_file_text):
        fails.append(
            f"FAIL: {store_addr} device_binding.attachment {attach_addr} has no "
            "co-located random_password+doppler_secret pair -> citation belongs "
            f"to a different volume; fix device_binding or provision the LUKS "
            f"apparatus for {vol_addr}"
        )
        return False
    # MUTATION-TARGET: MB-8 end
    return True


def check_global_apparatus(
    store_addr: str,
    mapper: str,
    infra_files: list[Path],
    cache: dict[Path, str],
    fails: list[str],
) -> bool:
    """The generic citation resolution: any file under apps/*/infra/ that opens the mapper, and any
    file that mounts it. Used for rows that pin no apparatus (every singleton row today)."""
    # MUTATION-TARGET: MB-2 start (citation resolution: apparatus + mount
    # evidence — accepting the row's word instead of resolving it.)
    apparatus = scan_apparatus(infra_files, cache)
    if mapper not in apparatus:
        fails.append(
            f"FAIL: {store_addr} device_binding.mapper '{mapper}' does not "
            "resolve to any cryptsetup luksFormat+luksOpen apparatus under "
            "apps/*/infra/ -> verify the luksOpen operand (after <=1 level of "
            "${VAR:-default} resolution) equals device_binding.mapper"
        )
        return False

    evidence = scan_mount_evidence(infra_files, cache)
    if mapper not in evidence:
        if evidence:
            found_mappers = sorted(evidence.keys())
            fails.append(
                f"FAIL: {store_addr} mapper mismatch: luksOpen resolves to "
                f"'{mapper}' but mount/fstab evidence names {found_mappers} -> "
                "make the mapper in the mount/fstab evidence match "
                "device_binding.mapper"
            )
        else:
            fails.append(
                f"FAIL: {store_addr} device_binding.mapper '{mapper}' has no "
                "/etc/fstab or MAPPER=/MOUNT= gate evidence under "
                "apps/*/infra/ -> add an fstab line or a "
                f"MAPPER=/dev/mapper/{mapper} + MOUNT=<path> gate pair"
            )
        return False
    # MUTATION-TARGET: MB-2 end
    return True


def check_luks_row(
    row: dict,
    tf_files: list[Path],
    infra_files: list[Path],
    cache: dict[Path, str],
    fails: list[str],
    repo_root: Path,
    checked_luks_cipher_files: set[Path] | None = None,
) -> None:
    store_addr = row["store"]
    db = row.get("device_binding")
    if not db:
        fails.append(
            f"FAIL: {store_addr} mechanism:luks requires device_binding"
            "{volume,attachment,mapper} -> add device_binding to the stores[] row"
        )
        return
    vol_addr = db["volume"]
    attach_addr = db["attachment"]
    mapper = db["mapper"]

    # The row's volume IS the store it ledgers: a row for one volume cannot cite a sibling volume's
    # binding (the #6588 shape, one level up). No mutation row: with the sibling's own luks row in the
    # ledger the password-claim guard (MB-L5) fires on the same input, so deleting this check is an
    # equivalent mutant on every fixture that can reach it; WC-25 pins the message.
    if vol_addr != store_addr:
        fails.append(
            f"FAIL: {store_addr} device_binding.volume {vol_addr} must equal the store "
            f"{store_addr} -> a luks row binds its own volume, never a sibling's"
        )
        return

    # Both addresses must resolve to ONE declaration on the comment-free code view: routing between the
    # indexed and singleton arms reads that declaration, so a decoy (a singleton-shaped copy in an
    # earlier-sorted root, a ghost block) must not be able to choose the arm.
    vol_decls = find_declarations(tf_files, vol_addr, cache)
    att_decls = find_declarations(tf_files, attach_addr, cache)
    if not vol_decls or not att_decls:
        fails.append(
            f"FAIL: {store_addr} device_binding volume/attachment "
            f"({vol_addr}/{attach_addr}) does not resolve to a real Terraform "
            "resource -> fix device_binding to reference real resources"
        )
        return
    # MUTATION-TARGET: MB-L11 start (routing reads ONE declaration; a decoy cannot choose the arm)
    if len(vol_decls) != 1 or len(att_decls) != 1:
        fails.append(
            f"FAIL: {store_addr} device_binding volume {vol_addr} ({len(vol_decls)} declaration(s)) "
            f"or attachment {attach_addr} ({len(att_decls)}) is declared more than once across the "
            "scan scope -> an address must resolve exactly once, or the binding is ambiguous"
        )
        return
    # MUTATION-TARGET: MB-L11 end
    attach_file, attach_code, attach_skel = att_decls[0]

    vparsed = parse_address(vol_addr) or ("", "")
    indexed = any(
        d == 1 and re.match(rf"{re.escape(vparsed[0])}\.{re.escape(vparsed[1])}\s*\[", v)
        for d, v in attr_sites(attach_code, attach_skel, "volume_id")
    )
    ctx: dict | None = None
    if indexed:
        ctx = check_indexed_binding(store_addr, db, tf_files, cache, fails)
        if ctx is None:
            return
        missing = False
        # MUTATION-TARGET: MB-L8a start (an indexed row names the apparatus it relies on)
        if not db.get("apparatus"):
            fails.append(
                f"FAIL: {store_addr} indexed binding (the attachment's volume_id is "
                f"{vol_addr}[...]) requires apparatus -> pin the file that holds this volume's "
                "cryptsetup luksFormat and luksOpen"
            )
            missing = True
        # MUTATION-TARGET: MB-L8a end
        # MUTATION-TARGET: MB-L8b start (an indexed row names its passphrase custody)
        if not db.get("key_chain"):
            fails.append(
                f"FAIL: {store_addr} indexed binding (the attachment's volume_id is "
                f"{vol_addr}[...]) requires key_chain -> name the consumer, token, secret and "
                "password the host reads the key through"
            )
            missing = True
        # MUTATION-TARGET: MB-L8b end
        if missing:
            return
    else:
        if db.get("apparatus") or db.get("key_chain"):
            fails.append(
                f"FAIL: {store_addr} device_binding.apparatus and key_chain apply to an indexed "
                f"binding only, and the attachment's volume_id is not {vol_addr}[...] (read from "
                f"the one declaration of {attach_addr}) -> remove them from a singleton row, or "
                "fix the attachment"
            )
            return
        # The binding is read from the CODE view: a commented-out `volume_id = <volume>.id` must not
        # satisfy it while the live line is something else (an indexed or wrapped form).
        if not check_singleton_binding(
            store_addr, db, attach_code, attach_skel, hcl_views(cache[attach_file])[0], fails
        ):
            return

    # An indexed row cannot reach here without both keys (MB-L8a/b refuse it above); the `.get`s keep
    # this block total, so removing a mandatory-key check degrades to the name join instead of crashing.
    kc_ctx: dict | None = None
    if ctx is not None and db.get("key_chain"):
        kc_ctx = check_key_chain(store_addr, db, ctx, tf_files, cache, fails)
        if kc_ctx is None:
            return
    if db.get("apparatus"):
        if not check_pinned_apparatus(
            store_addr, db, kc_ctx, infra_files, repo_root, cache, fails
        ):
            return
        apparatus_files = [repo_root / db["apparatus"]]
    else:
        if not check_global_apparatus(store_addr, mapper, infra_files, cache, fails):
            return
        apparatus_files = scan_apparatus(infra_files, cache).get(mapper, [])
    check_luks_cipher_flags(
        store_addr,
        apparatus_files,
        repo_root,
        cache,
        fails,
        require_non_empty=True,
        checked_files=checked_luks_cipher_files,
    )


# --- #9372 / #9572: web-class (indexed) luks rows ----------------------------
#
# A row whose volume is a `for_each` set (the web hosts' /workspaces) cannot be proven by the
# singleton checks above: its attachment is indexed by [each.key], its passphrase reaches the host
# through a fresh-boot token rather than a same-file pair, and its apparatus is a file the generic
# scan would otherwise resolve through a SIBLING volume's cutover script (the #6588 class). The checks
# below run for a row only when its attachment is indexed, or when the row carries the optional keys
# `device_binding.key_chain` / `device_binding.apparatus`. Every structural check reads a code view
# (comments, and for the skeleton the string contents, removed), including the singleton arm, whose
# scanners read comment-stripped text since #9941 (a commented-out apparatus no longer certifies a row).


def _skip_hcl_string(text: str, i: int) -> int:
    """text[i] is a double quote; return the index just past its closing quote.
    Interpolations `${...}` / directives `%{...}` may nest quotes and braces."""
    n = len(text)
    j = i + 1
    depth = 0
    while j < n:
        c = text[j]
        if depth == 0:
            if c == "\\":
                j += 2
                continue
            if c == '"':
                return j + 1
            if text.startswith("$${", j) or text.startswith("%%{", j):
                j += 3
                continue
            if text.startswith("${", j) or text.startswith("%{", j):
                depth = 1
                j += 2
                continue
            j += 1
        else:
            if c == '"':
                j = _skip_hcl_string(text, j)
                continue
            if c == "{":
                depth += 1
            elif c == "}":
                depth -= 1
            j += 1
    return n


def hcl_views(text: str) -> tuple[str, str]:
    """(code, skeleton), both exactly as long as `text`. `code` has `#` `//` and `/* */` comments
    and heredoc bodies blanked and keeps strings; `skeleton` additionally blanks string contents
    (interpolations included), so brace matching and attribute counting never read a string."""
    n = len(text)
    code = list(text)
    skel = list(text)

    def blank(lo: int, hi: int, arrs: tuple) -> None:
        for a in arrs:
            for k in range(lo, hi):
                if text[k] != "\n":
                    a[k] = " "

    heredoc = re.compile(r"<<-?[ \t]*([A-Za-z_][A-Za-z0-9_]*)[ \t]*\n")
    i = 0
    while i < n:
        c = text[i]
        if c == "#" or text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            blank(i, j, (code, skel))
            i = j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            blank(i, j, (code, skel))
            i = j
            continue
        if c == "<":
            m = heredoc.match(text, i)
            if m:
                tag = m.group(1)
                pos = m.end()
                body_end = n
                resume = n
                for lm in re.finditer(r"^[ \t]*" + re.escape(tag) + r"[ \t]*$", text[pos:], re.M):
                    body_end = pos + lm.start()
                    resume = pos + lm.end()
                    break
                blank(pos, body_end, (code, skel))
                i = resume
                continue
        if c == '"':
            j = _skip_hcl_string(text, i)
            blank(i + 1, max(i + 1, j - 1), (skel,))
            i = j
            continue
        i += 1
    return "".join(code), "".join(skel)


def line_comment_view(text: str) -> str:
    """Shell / YAML code view for POSITIVE-evidence scans: a `#` at the start of a word (after
    whitespace, `;`, `&`, `|`, `(` or `)`) comments the rest of the line. Over-stripping (a `#` after
    whitespace inside a quoted string) can only HIDE evidence, which fails the row closed; the
    command separators are included so `true;#cryptsetup luksOpen ...` is not shown as code."""
    return re.sub(r"(?m)(^|[\s;&|()])#.*$", r"\1", text)


_C_COMMENT_EXTS = frozenset({".ts", ".tsx", ".mts", ".cts", ".js", ".mjs", ".cjs", ".go", ".rs"})


def _skip_js_quoted(text: str, i: int, quote: str) -> int:
    """text[i] is `'` or `"`; return the index just past its closing quote (or
    at an unescaped newline, since JS single/double-quoted strings cannot cross
    unescaped newlines)."""
    n = len(text)
    j = i + 1
    while j < n:
        c = text[j]
        if c == "\\":
            j += 2
            continue
        if c == "\n":
            return j
        if c == quote:
            return j + 1
        j += 1
    return n


def _scan_js_template(text: str, i: int, out: list[str]) -> int:
    """text[i] is `` ` ``; preserve template text while blanking `//` and
    `/* */` comments inside `${ ... }` interpolations."""
    n = len(text)
    j = i + 1
    while j < n:
        c = text[j]
        if c == "\\":
            j += 2
            continue
        if c == "`":
            return j + 1
        if text.startswith("${", j):
            j = _scan_js_code(text, j + 2, out, stop_on_rbrace=True)
            continue
        j += 1
    return n


_JS_REGEX_PREFIX_PUNCT = frozenset("=(,[!&|?:;{}\n~^+-*%<>")
_JS_REGEX_PREFIX_KEYWORDS = frozenset(
    {
        "return",
        "throw",
        "case",
        "in",
        "of",
        "typeof",
        "void",
        "delete",
        "new",
        "yield",
        "await",
        "else",
        "do",
    }
)


def _skip_js_regex(text: str, i: int) -> int:
    """text[i] is `/` starting a JS/TS regex literal; return the index just past
    its closing `/` and optional flags (or at an unescaped newline, preserving
    line structure), respecting `\\` escapes and `[...]` character classes."""
    n = len(text)
    j = i + 1
    in_class = False
    while j < n:
        c = text[j]
        if c == "\\":
            if j + 1 < n and text[j + 1] != "\n":
                j += 2
                continue
            return j
        if c == "\n":
            return j
        if in_class:
            if c == "]":
                in_class = False
        else:
            if c == "[":
                in_class = True
            elif c == "/":
                j += 1
                while j < n and text[j].isalpha():
                    j += 1
                return j
        j += 1
    return n


_JS_CTRL_PAREN_KEYWORDS = frozenset({"if", "while", "for", "with"})


def _scan_js_code(
    text: str, start: int, out: list[str], stop_on_rbrace: bool = False
) -> int:
    n = len(text)
    i = start
    depth = 0
    regex_allowed = True
    prev_kw: str | None = None
    paren_is_ctrl: list[bool] = []
    while i < n:
        c = text[i]
        if stop_on_rbrace:
            if c == "{":
                depth += 1
                regex_allowed = True
                prev_kw = None
                i += 1
                continue
            if c == "}":
                if depth == 0:
                    return i + 1
                depth -= 1
                regex_allowed = True
                prev_kw = None
                i += 1
                continue
        if text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            for k in range(i, j):
                out[k] = " "
            i = j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            for k in range(i, j):
                if text[k] != "\n":
                    out[k] = " "
            if "\n" in text[i:j]:
                regex_allowed = True
            i = j
            continue
        if c in ('"', "'"):
            i = _skip_js_quoted(text, i, c)
            regex_allowed = False
            prev_kw = None
            continue
        if c == "`":
            i = _scan_js_template(text, i, out)
            regex_allowed = False
            prev_kw = None
            continue
        if c == "/":
            if regex_allowed:
                i = _skip_js_regex(text, i)
                regex_allowed = False
            else:
                regex_allowed = True
                i += 1
            prev_kw = None
            continue
        if c in ("+", "-") and i + 1 < n and text[i + 1] == c:
            # Postfix `x++ / 2` leaves `regex_allowed=False`; prefix `++x` keeps `regex_allowed`
            prev_kw = None
            i += 2
            continue
        if c == "(":
            paren_is_ctrl.append(prev_kw in _JS_CTRL_PAREN_KEYWORDS)
            regex_allowed = True
            prev_kw = None
            i += 1
            continue
        if c == ")":
            is_ctrl = paren_is_ctrl.pop() if paren_is_ctrl else False
            regex_allowed = is_ctrl
            prev_kw = None
            i += 1
            continue
        if c.isalpha() or c in ("_", "$"):
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] in ("_", "$")):
                j += 1
            word = text[i:j]
            regex_allowed = word in _JS_REGEX_PREFIX_KEYWORDS
            prev_kw = word
            i = j
            continue
        if c.isdigit():
            regex_allowed = False
            prev_kw = None
            i += 1
            continue
        if c in (" ", "\t", "\r"):
            i += 1
            continue
        regex_allowed = c in _JS_REGEX_PREFIX_PUNCT
        prev_kw = None
        i += 1
    return n


def js_comment_view(text: str) -> str:
    """JS/TS code view for POSITIVE-evidence scans (.ts/.tsx/.js/.mjs/.cjs):
    blanks `//` and `/* */` comments outside string, template, and regex
    literals (including comments inside `${...}` template interpolations),
    while preserving string literals so URLs like `"https://..."` are not
    corrupted."""
    out = list(text)
    _scan_js_code(text, 0, out, stop_on_rbrace=False)
    return "".join(out)


def _enforcement_view(f: Path, cache: dict) -> str:
    """Language-appropriate comment-stripped view of an enforcement file."""
    if f.suffix.lower() in _C_COMMENT_EXTS:
        key = (f, "js-view")
        if key not in cache:
            text = cache.get(f)
            if text is None:
                text = read_text(f)
                cache[f] = text
            cache[key] = js_comment_view(text)
        return cache[key]
    return _infra_view(f, cache)


def _resolve_confined_path(
    path: str,
    repo_root: Path,
    *,
    infra_file_set: set[Path] | None = None,
    require_apps: bool = False,
) -> Path | None:
    """Canonical hermetic path confinement: relative POSIX spelling with no
    `.`, `..`, or `//`, regular file under `repo_root`, no symlink at any
    depth. Optionally requires membership in `infra_file_set` (`apps/*/infra/`)
    or placement under `apps/<app>/<file>` (`len(parts) >= 3`)."""
    if "\x00" in path:
        return None
    pp = PurePosixPath(path)
    if pp.as_posix() != path or pp.is_absolute() or ".." in pp.parts or not pp.parts:
        return None
    if require_apps and (pp.parts[0] != "apps" or len(pp.parts) < 3):
        return None
    target = repo_root / path
    try:
        resolved = target.resolve()
        if resolved != target or not target.is_file():
            return None
    except (OSError, ValueError):
        return None
    if infra_file_set is not None and target not in infra_file_set:
        return None
    return target


def check_bind_mounted_luks_row(
    row: dict,
    stores_by_name: dict[str, list[dict]],
    ledger: dict,
    tf_inventory: dict[str, list[str]],
    infra_files: list[Path],
    cache: dict,
    fails: list[str],
    repo_root: Path,
) -> None:
    """R-PR3C-LEDGER-LUKS (#13365): verify a non-IaC mechanism:luks row backed
    by bind mounts onto one or more IaC device_binding LUKS volumes."""
    store_addr = row["store"]
    bmo = row["bind_mounted_onto"]
    mapper = bmo["mapper"]

    parsed = parse_address(store_addr)
    store_type = parsed[0] if parsed else ""
    tf_addrs = {addr for addrs in tf_inventory.values() for addr in addrs}
    # MUTATION-TARGET: MB-B1 start (hard IaC partition — no Terraform store_classes type or inventoried resource may use bind_mounted_onto)
    if store_type in ledger["store_classes"] or store_addr in tf_addrs:
        fails.append(
            f"FAIL: {store_addr} is an IaC-managed resource and cannot use "
            "bind_mounted_onto -> use device_binding for IaC store_classes / "
            "Terraform-inventoried resources"
        )
        return
    # MUTATION-TARGET: MB-B1 end

    # MUTATION-TARGET: MB-B2 start (direct LUKS backing-store and mapper join — rejects plaintext, missing/dup/self, transitive bind_mounted_onto, and mapper mismatch)
    for target_store in bmo["stores"]:
        if target_store == store_addr:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.stores cannot reference itself "
                f"({target_store}) -> reference the backing host device_binding luks store(s)"
            )
            return
        matches = stores_by_name.get(target_store, [])
        if len(matches) != 1:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.stores target '{target_store}' "
                f"resolved to {len(matches)} ledger row(s) (expected 1) -> reference an "
                "existing unique device_binding luks row"
            )
            return
        t_row = matches[0]
        t_mech = t_row["at_rest"]["mechanism"]
        t_db = t_row.get("device_binding")
        if t_mech != "luks" or not t_db:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.stores target '{target_store}' "
                f"is not a direct device_binding luks row (mechanism={t_mech!r}, "
                f"has_device_binding={bool(t_db)}) -> a bind-mounted row must be backed "
                "directly by mechanism:luks store(s) carrying device_binding"
            )
            return
        if t_db["mapper"] != mapper:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.mapper '{mapper}' does not match "
                f"backing store '{target_store}' device_binding.mapper '{t_db['mapper']}' "
                "-> make bind_mounted_onto.mapper match every backing store's device_binding.mapper"
            )
            return
    # MUTATION-TARGET: MB-B2 end

    infra_file_set = set(infra_files)
    for mp in bmo["mount_points"]:
        mp_path = mp["file"]
        target = _resolve_confined_path(
            mp_path, repo_root, infra_file_set=infra_file_set
        )
        if target is None:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.mount_points file '{mp_path}' "
                "must be a canonical relative path to a regular file under apps/*/infra/ "
                "(no '..', '.', '//' or symlink) -> fix the mount_points path"
            )
            continue
        view = _infra_view(target, cache)
        min_occ = mp["min_occurrences"]
        # MUTATION-TARGET: MB-B3 start (comment-stripped -v bind-mount verification)
        for cpath in mp["container_paths"]:
            pat = re.compile(
                rf"(?:^|[ \t])-v[ \t]+[\"']?(?=[/$])(?!(?:/|\$)[\"']?:)(?:\$\{{[^}}\s\"']+\}}|[^\s\"':$]|\$(?!\{{))+[\"']?:{re.escape(cpath)}(?::[^\s\"']+)?[\"']?(?=[ \t]|\\|$)",
                re.MULTILINE,
            )
            count = len(pat.findall(view))
            if count < min_occ:
                fails.append(
                    f"FAIL: {store_addr} bind_mounted_onto mount_points {mp_path} has "
                    f"{count} '-v ...:{cpath}' bind-mount(s) (expected >= {min_occ}) -> "
                    f"verify the container bind mount for {cpath} is present and uncommented"
                )
        # MUTATION-TARGET: MB-B3 end
        # MUTATION-TARGET: MB-B4 start (host-side LUKS mapper pin in every mount_points file)
        mapper_dev = f"/dev/mapper/{mapper}"
        if not re.search(rf"/dev/mapper/{re.escape(mapper)}(?![\w.-])", view):
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto mount_points {mp_path} does not "
                f"reference '{mapper_dev}' (comment-stripped) -> verify the host-side "
                f"LUKS mapper pin '{mapper_dev}' is present and uncommented in {mp_path}"
            )
        # MUTATION-TARGET: MB-B4 end

    for eb in bmo["enforced_by"]:
        eb_path = eb["file"]
        target = _resolve_confined_path(eb_path, repo_root, require_apps=True)
        if target is None:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.enforced_by file '{eb_path}' "
                "must be a canonical relative path to a regular file under apps/ "
                "(at least apps/<app>/<file>, no '..', '.', '//' or symlink) -> "
                "fix the enforced_by path"
            )
            continue
        view = _enforcement_view(target, cache)
        # MUTATION-TARGET: MB-B5 start (comment-stripped enforcement anchor verification)
        for anchor in eb["anchors"]:
            if anchor not in view:
                fails.append(
                    f"FAIL: {store_addr} bind_mounted_onto enforced_by {eb_path} is "
                    f"missing anchor '{anchor}' (comment-stripped) -> restore the "
                    f"enforcement anchor in {eb_path} or update the ledger"
                )
        # MUTATION-TARGET: MB-B5 end


def decl_blocks(f: Path, cache: dict) -> list[tuple[str, str, str, str]]:
    """[(type, name, code_block, skeleton_block)] for one .tf file; headers are matched on the
    comment-free code view and braces on the string-free skeleton."""
    key = (f, "decl")
    if key in cache:
        return cache[key]
    text = cache.get(f)
    if text is None:
        text = read_text(f)
        cache[f] = text
    code, skel = hcl_views(text)
    blocks: list[tuple[str, str, str, str]] = []
    for m in RESOURCE_RE.finditer(code):
        start = m.end() - 1
        depth = 0
        i = start
        n = len(skel)
        while i < n:
            if skel[i] == "{":
                depth += 1
            elif skel[i] == "}":
                depth -= 1
                if depth == 0:
                    break
            i += 1
        blocks.append((m.group(1), m.group(2), code[start : i + 1], skel[start : i + 1]))
    cache[key] = blocks
    return blocks


def find_declarations(
    tf_files: list[Path], addr: str, cache: dict
) -> list[tuple[Path, str, str]]:
    """EVERY declaration of an address across the scan scope, on the comment-free code view (a
    first-match lookup would let a decoy in an earlier directory, or a commented-out block, win)."""
    parsed = parse_address(addr)
    if not parsed:
        return []
    type_, name = parsed
    found: list[tuple[Path, str, str]] = []
    for f in tf_files:
        for t2, n2, code, skel in decl_blocks(f, cache):
            if t2 == type_ and n2 == name:
                found.append((f, code, skel))
    return found


def attr_sites(code: str, skel: str, attr: str, collapse: bool = True) -> list[tuple[int, str]]:
    """[(brace depth, value text)] for every `attr =` assignment of a block. Depth 1 is a top-level
    argument; anything deeper sits in a nested block. The value runs to the end of its line, and on
    past it while a `(`, `[` or `{` opened in the value is still unclosed (counted on the skeleton, so
    a bracket in a string never counts; a top-level comma ends it, a trailing `?` `:` `&` `|` `+` continues it), whitespace collapsed unless `collapse` is False - a multi-line `for_each = {` is read
    whole, so two different comprehensions never compare equal on their first line."""
    sites: list[tuple[int, str]] = []
    for m in re.finditer(rf"(?<![\w.]){attr}\s*=(?!=)", skel):
        depth = skel.count("{", 0, m.start()) - skel.count("}", 0, m.start())
        end = m.end()
        open_ = 0
        while end < len(skel):
            ch = skel[end]
            if ch in "([{":
                open_ += 1
            elif ch in ")]}":
                if open_ == 0:
                    break  # the enclosing block's own closing brace
                open_ -= 1
            elif ch == "," and open_ == 0:
                break
            elif ch == "\n" and open_ == 0 and skel[m.end() : end].rstrip()[-1:] not in ("?", ":", "&", "|", "+"):
                break  # a value that ends in an operator continues on the next line
            end += 1
        value = code[m.end() : end]
        sites.append((depth, " ".join(value.split()) if collapse else value.strip("\n")))
    return sites


def _unique_decl(
    store: str, what: str, addr: str, tf_files: list[Path], cache: dict, fails: list[str]
) -> tuple[Path, str, str] | None:
    found = find_declarations(tf_files, addr, cache)
    if len(found) != 1:
        fails.append(
            f"FAIL: {store} {what} {addr} is declared more than once or not at all across the "
            f"scan scope ({len(found)} declaration(s)) -> an address must resolve exactly once"
        )
        return None
    return found[0]


def check_indexed_binding(
    store: str, db: dict, tf_files: list[Path], cache: dict, fails: list[str]
) -> dict | None:
    """The indexed arm of the volume binding: `volume_id = <vtype>.<vname>[each.key].id`, accepted
    only when the volume and the attachment each carry exactly one `for_each` and the two
    expressions are identical. Returns what later checks need, or None after appending a FAIL."""
    vol_addr, att_addr = db["volume"], db["attachment"]
    vtype, vname = parse_address(vol_addr) or ("", "")
    vol = _unique_decl(store, "indexed binding: volume", vol_addr, tf_files, cache, fails)
    att = _unique_decl(store, "indexed binding: attachment", att_addr, tf_files, cache, fails)
    if not vol or not att:
        return None
    (_vf, vcode, vskel), (_af, acode, askel) = vol, att
    exprs: dict[str, str] = {}
    for label, code, skel in (("volume", vcode, vskel), ("attachment", acode, askel)):
        sites = attr_sites(code, skel, "for_each")
        nested = any(d > 1 for d, _ in sites)
        if label == "attachment":
            nested = nested or any(d > 1 for d, _ in attr_sites(code, skel, "volume_id"))
        if nested:
            fails.append(
                f"FAIL: {store} indexed binding: for_each or volume_id inside a nested block of "
                f"the {label} -> the extractor cannot read it, so the row fails closed"
            )
            return None
        if len(sites) != 1:
            fails.append(
                f"FAIL: {store} indexed binding requires one identical for_each on the volume and "
                f"the attachment; the {label} carries {len(sites)} -> declare exactly one"
            )
            return None
        exprs[label] = sites[0][1]
    # MUTATION-TARGET: MB-L1 start (the two for_each expressions must be the same set)
    if exprs["volume"] != exprs["attachment"]:
        fails.append(
            f"FAIL: {store} indexed binding requires one identical for_each on the volume and the "
            f"attachment: {exprs['volume']!r} vs {exprs['attachment']!r} -> make them the same "
            "expression"
        )
        return None
    # MUTATION-TARGET: MB-L1 end
    vid = attr_sites(acode, askel, "volume_id")
    if len(vid) != 1 or not re.fullmatch(
        rf"{re.escape(vtype)}\.{re.escape(vname)}\[each\.key\]\.id", vid[0][1]
    ):
        fails.append(
            f"FAIL: {store} device_binding.attachment {att_addr} does not attach "
            f"device_binding.volume {vol_addr} -> the only indexed form accepted is "
            f"volume_id = {vol_addr}[each.key].id"
        )
        return None
    return {"attach_code": acode, "attach_skel": askel}


def _top_attr(code: str, skel: str, attr: str, collapse: bool = True) -> str | None:
    sites = [v for d, v in attr_sites(code, skel, attr, collapse) if d == 1]
    return sites[0] if len(sites) == 1 else None


def _template_map(code: str | None, skel: str | None) -> tuple[str, str] | None:
    """(code, skeleton) of the object literal passed to a `templatefile(path, { ... })` call: the text
    between the first top-level `{` of the argument and its matching `}`."""
    if code is None or skel is None:
        return None
    i = skel.find("{")
    if i < 0:
        return None
    depth = 0
    for j in range(i, len(skel)):
        depth += (skel[j] == "{") - (skel[j] == "}")
        if depth == 0:
            return code[i + 1 : j], skel[i + 1 : j]
    return None


def _map_attr(m: tuple[str, str] | None, name: str) -> str | None:
    """The one top-level value (skeleton text, whitespace collapsed) of `name` in a template map."""
    if m is None:
        return None
    sites = [v for d, v in attr_sites(m[1], m[1], name) if d == 0]
    return sites[0] if len(sites) == 1 else None


def check_key_chain(
    store: str, db: dict, ctx: dict, tf_files: list[Path], cache: dict, fails: list[str]
) -> dict | None:
    """Passphrase custody for an indexed row whose host reads the key through a fresh-boot token: the
    attachment binds the consumer host, the consumer's user_data carries the volume id and the token,
    the token and the secret sit on one Doppler config, and the secret's value is the named password.
    Each hop is a literal reference matched on the code view. Returns the consumer's declaration for
    the install hop."""
    kc = db["key_chain"]
    pw_addr = kc[KEY_CHAIN_FIELDS[3]]  # a random_password resource ADDRESS, never a credential value
    consumer = _unique_decl(store, "key_chain consumer", kc["consumer"], tf_files, cache, fails)
    token = _unique_decl(store, "key_chain token", kc["token"], tf_files, cache, fails)
    sec_decl = _unique_decl(store, "key_chain secret", kc[KEY_CHAIN_FIELDS[2]], tf_files, cache, fails)
    if not consumer or not token or not sec_decl:
        return None
    vtype, vname = parse_address(db["volume"]) or ("", "")
    # MUTATION-TARGET: MB-L10 start (the attachment binds the host whose user_data carries the key)
    sid = attr_sites(ctx["attach_code"], ctx["attach_skel"], "server_id")
    if len(sid) != 1 or not re.fullmatch(rf"{re.escape(kc['consumer'])}\[each\.key\]\.id", sid[0][1]):
        fails.append(
            f"FAIL: {store} key_chain consumer {kc['consumer']} is not the host the attachment binds "
            f"(server_id must be {kc['consumer']}[each.key].id) -> the host that reads the key must be "
            "the host the volume is attached to"
        )
        return None
    # MUTATION-TARGET: MB-L10 end
    # The volume id and the token reach the host through the consumer's `user_data` argument only; a
    # line elsewhere in the block (another attribute, a string) is not the host's input. The volume line
    # is matched on the skeleton, so a string literal cannot stand in for the reference, and the
    # reference must be the value or the true branch of a ternary (`cond ? <ref> : "retired"`).
    # Each template argument is read as ONE attribute of the templatefile map (top level of the map
    # only, value balanced across lines, a top-level comma ends it), on the skeleton so a string
    # literal can stand in for neither reference. The volume reference must be the whole value or
    # the true branch of a single ternary.
    ud_code = _top_attr(consumer[1], consumer[2], "user_data", collapse=False)
    ud_skel = _top_attr(consumer[2], consumer[2], "user_data", collapse=False)
    ud_map = _template_map(ud_code, ud_skel)
    ref = rf"{re.escape(vtype)}\.{re.escape(vname)}\[each\.key\]\.id"
    vol_val = _map_attr(ud_map, "workspaces_volume_id")
    tok_val = _map_attr(ud_map, "workspaces_luks_fresh_boot_token")
    if (
        ud_code is None
        or ud_map is None
        or vol_val is None
        or tok_val is None
        or not re.fullmatch(rf"(?:[^?]*\?\s*)?{ref}(?:\s*:[^?]*)?", vol_val)
        or tok_val != f"{kc['token']}.key"
    ):
        fails.append(
            f"FAIL: {store} key_chain consumer {kc['consumer']} user_data does not carry the volume id "
            f"line (workspaces_volume_id referencing {db['volume']}[each.key].id) and the token line "
            f"(workspaces_luks_fresh_boot_token = {kc['token']}.key) the row names -> the host that "
            "reads the key does not get this volume's id and token (both must sit inside the "
            "consumer's user_data argument)"
        )
        return None
    # MUTATION-TARGET: MB-L3 start (the token reads the config the secret is written to)
    tok_cfg = _top_attr(token[1], token[2], "config")
    sec_cfg = _top_attr(sec_decl[1], sec_decl[2], "config")
    if not tok_cfg or tok_cfg != sec_cfg:
        fails.append(
            f"FAIL: {store} key_chain token config {tok_cfg!r} differs from the secret config "
            f"{sec_cfg!r} -> the token must read the Doppler config the passphrase is written to"
        )
        return None
    # MUTATION-TARGET: MB-L3 end
    # MUTATION-TARGET: MB-L4 start (the secret's value is the named password)
    if _top_attr(sec_decl[1], sec_decl[2], "value") != f"{pw_addr}.result":
        fails.append(
            f"FAIL: {store} key_chain secret value is not {pw_addr}.result -> the secret "
            "must be written from the password the row claims"
        )
        return None
    # MUTATION-TARGET: MB-L4 end
    return {"consumer_file": consumer[0], "user_data": ud_code}


def check_password_claims(
    ledger: dict, tf_files: list[Path], cache: dict, fails: list[str]
) -> None:
    """No random_password may be claimed by two luks rows. A row's claim is its key_chain.password,
    or - for a row with no key_chain - every random_password declared in its attachment's own file.
    Keyed by (Terraform root, address): two roots may reuse a name."""
    claims: dict[tuple[Path, str], list[str]] = {}
    for row in ledger["stores"]:
        if row["at_rest"]["mechanism"] != "luks" or not row.get("device_binding"):
            continue
        db = row["device_binding"]
        att = find_declarations(tf_files, db["attachment"], cache)
        if not att:
            continue
        root = att[0][0].parent
        if db.get("key_chain"):
            addrs = [db["key_chain"][KEY_CHAIN_FIELDS[3]]]
        else:
            addrs = [
                f"random_password.{n}"
                for t, n, _c, _s in decl_blocks(att[0][0], cache)
                if t == "random_password"
            ]
        for a in addrs:
            claims.setdefault((root, a), []).append(row["store"])
    conflicts = {k: v for k, v in claims.items() if len(set(v)) > 1}
    # MUTATION-TARGET: MB-L5 start (one passphrase, one luks row)
    for (_root, addr), rows in conflicts.items():
        fails.append(
            f"FAIL: {addr} is claimed by more than one luks row ({', '.join(sorted(set(rows)))}) "
            "-> each luks row needs its own passphrase"
        )
    # MUTATION-TARGET: MB-L5 end


def check_apparatus_pins(ledger: dict, fails: list[str]) -> None:
    pins: dict[str, list[str]] = {}
    for row in ledger["stores"]:
        db = row.get("device_binding") or {}
        if row["at_rest"]["mechanism"] == "luks" and db.get("apparatus"):
            pins.setdefault(db["apparatus"], []).append(row["store"])
    for path, rows in sorted(pins.items()):
        if len(rows) > 1:
            fails.append(
                f"FAIL: apparatus {path} is pinned by more than one row ({', '.join(rows)}) -> a "
                "file with one luksOpen cannot serve two volumes"
            )


_UNQUOTED_ASSIGN = r"^[ \t]*(?:export[ \t]+)?{var}=([A-Za-z0-9_.-]+)[ \t]*$"
_FSTAB_SHAPED = re.compile(
    r"^\s*[A-Za-z_][A-Za-z0-9_]*=(['\"])/dev/mapper/([\w-]+)\s+/\S+\s+\S+\s+\S+(?:\s+\d+\s+\d+)?\1\s*$"
)


def _pinned_mapper(view: str, raw_token: str) -> str | None:
    """resolve_mapper_operand, then - for a PINNED file only - one unquoted `VAR=literal`
    assignment (exactly one of that name, no `:=`)."""
    got = resolve_mapper_operand(view, raw_token)
    tok = raw_token.strip().strip('"')
    if got is not None or not tok.startswith("$"):
        return got
    var = tok[1:].strip("{}")
    # MUTATION-TARGET: MB-L6 start (the provisioner's own unquoted MAPPER_NAME=literal)
    hits = re.findall(_UNQUOTED_ASSIGN.format(var=re.escape(var)), view, re.M)
    if len(hits) == 1:
        return hits[0]
    # MUTATION-TARGET: MB-L6 end
    return None


def scan_pinned_apparatus(
    view: str, raw_text: str | None = None, is_yaml: bool = False
) -> set[str]:
    return apparatus_mappers(view, _pinned_mapper, raw_text=raw_text, is_yaml=is_yaml)


def scan_pinned_mount_evidence(view: str) -> set[str]:
    return {name for name, _kind in mount_evidence(view, fstab_shaped=True)}


def check_pinned_apparatus(
    store: str,
    db: dict,
    kc_ctx: dict | None,
    infra_files: list[Path],
    repo_root: Path,
    cache: dict,
    fails: list[str],
) -> bool:
    path = db["apparatus"]
    mapper = db["mapper"]
    pp = PurePosixPath(path)
    target = repo_root / path
    # The path must be spelled canonically (so two spellings of one file cannot dodge the one-row-per-
    # file rule), stay relative with no '..', be a regular file under apps/*/infra/ (the infra_files
    # set), and not resolve through a symlink at any depth.
    if (
        pp.as_posix() != path
        or pp.is_absolute()
        or ".." in pp.parts
        or target not in set(infra_files)
        or target.resolve() != target
    ):
        fails.append(
            f"FAIL: {store} device_binding.apparatus '{path}' must be a canonical relative path to a "
            "regular file under apps/*/infra/ (no '..', '.', '//' or symlink) -> fix the pin"
        )
        return False
    base = pp.name
    # The install hop needs the consumer that only key_chain names; an indexed row always has it.
    if kc_ctx is not None:
        consumer_file: Path = kc_ctx["consumer_file"]
        # The pin must be the module-root script the host installs: the host-script list and the
        # cloud-init line name a BASENAME resolved against the consumer's own directory, so the same
        # basename in another directory is a different file the host never reads.
        same_dir = target.parent == consumer_file.parent
        ci = re.search(r'templatefile\(\s*"\$\{path\.module\}/([^"]+)"', kc_ctx["user_data"])
        list_ok = bool(
            re.search(
                rf'^[ \t]*"{re.escape(base)}",?[ \t]*$',
                hcl_views(cache.get(consumer_file) or read_text(consumer_file))[0],
                re.M,
            )
        )
        init_ok = False
        ci_path = consumer_file.parent / ci.group(1) if ci else None
        if ci_path is not None and ci_path.is_file():
            init_text = line_comment_view(read_text(ci_path))
            run_at = re.search(r"(?m)^runcmd:[ \t]*$", init_text)
            # The runcmd section ends at the next column-0 line that is not a list item (any other top-level key).
            section = init_text[run_at.end() :] if run_at else ""
            section = re.split(r"(?m)^[^\s\-].*$", section, maxsplit=1)[0]
            init_ok = bool(
                re.search(rf"(?m)^[ \t]*-[ \t]*/usr/local/bin/{re.escape(base)}[ \t]*$", section)
            )
        if not (same_dir and list_ok and init_ok):
            fails.append(
                f"FAIL: {store} apparatus {path} is not installed by the consumer "
                f"{db['key_chain']['consumer']} -> a file no host installs proves nothing about the "
                f"volume. Checked: pinned file in the consumer's directory "
                f"({consumer_file.parent.relative_to(repo_root).as_posix()}/): {same_dir}; "
                f'host-script list entry `"{base}",` in {consumer_file.name}: {list_ok}; '
                f"`- /usr/local/bin/{base}` under runcmd: in "
                f"{ci_path.name if ci_path else '(no templatefile in user_data)'}: {init_ok}"
            )
            return False
    view = _infra_view(target, cache)
    raw = cache.get(target)
    if raw is None:
        raw = read_text(target)
        cache[target] = raw
    opened = scan_pinned_apparatus(
        view, raw_text=raw, is_yaml=target.suffix.lower() in (".yml", ".yaml")
    )
    if mapper not in opened:
        fails.append(
            f"FAIL: {store} pinned apparatus {path} does not resolve a cryptsetup "
            f"luksFormat+luksOpen site for mapper '{mapper}' (mappers found: {sorted(opened) or 'none'}) "
            "-> the file the row pins must hold a `cryptsetup luksFormat` and a `cryptsetup luksOpen "
            "[flags] <device> <mapper>` whose mapper is a literal, a `$VAR` assigned once as `VAR=literal` "
            'or `VAR="${X:-literal}"`; comments and text after a command separator `#` do not count'
        )
        return False
    if mapper not in scan_pinned_mount_evidence(view):
        fails.append(
            f"FAIL: {store} has no mount evidence in the pinned apparatus {path} for mapper "
            f"'{mapper}' -> the pinned file must carry its own fstab line or MAPPER=/MOUNT= pair"
        )
        return False
    return True


def check_resource_partition(
    ledger: dict, tf_inventory: dict[str, list[str]], fails: list[str]
) -> int:
    store_classes = ledger["store_classes"]
    non_store_types = set(ledger["non_store_types"])
    ledgered_store_addrs = {s["store"] for s in ledger["stores"]}
    tf_store_count = 0
    for type_, addrs in tf_inventory.items():
        # MUTATION-TARGET: MB-5 start (unknown resource type -> FAIL, fail-closed)
        if type_ not in store_classes and type_ not in non_store_types:
            for addr in addrs:
                fails.append(
                    f"FAIL: unknown resource type {type_} (at {addr}) -> add "
                    f"{type_} to store_classes or non_store_types"
                )
            continue
        # MUTATION-TARGET: MB-5 end
        if type_ in store_classes:
            tf_store_count += len(addrs)
            # MUTATION-TARGET: MB-1 start (unledgered-store detection)
            for addr in addrs:
                if addr not in ledgered_store_addrs:
                    fails.append(
                        f"FAIL: unledgered store {addr} -> add a stores[] row "
                        f"to the ledger for {addr}"
                    )
            # MUTATION-TARGET: MB-1 end
    return tf_store_count


# Redis client packages whose presence means the app talks to a Redis the ledger
# must account for. Exact names only: `@opentelemetry/instrumentation-ioredis`
# is instrumentation, not a client.
REDIS_CLIENT_PACKAGES = frozenset(
    {
        "redis",
        "ioredis",
        "iovalkey",
        "@redis/client",
        "@valkey/client",
        "@upstash/redis",
        "@keyv/redis",
        "connect-redis",
        "bullmq",
    }
)
_PKG_DEP_SECTIONS = (
    "dependencies",
    "devDependencies",
    "optionalDependencies",
    "peerDependencies",
)
_PKG_SKIP_DIRS = frozenset(
    {"node_modules", ".git", ".next", ".worktrees", ".claude", ".terraform", "dist", "build"}
)


def find_package_json_files(repo_root: Path) -> list[Path]:
    """Every package.json in the tree (any app or package), skipping vendored and
    generated directories."""
    found: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(repo_root):
        dirnames[:] = sorted(d for d in dirnames if d not in _PKG_SKIP_DIRS)
        if "package.json" in filenames:
            found.append(Path(dirpath) / "package.json")
    return found


def _redis_clients_in(deps: dict) -> list[str]:
    """Names (or `npm:` alias targets) in a dependency map that are Redis clients."""
    hits: list[str] = []
    for name, spec in deps.items():
        if name in REDIS_CLIENT_PACKAGES:
            hits.append(name)
        elif isinstance(spec, str) and spec.startswith("npm:"):
            target = spec[len("npm:") :]
            if "@" in target[1:]:  # drop a version suffix; keep a leading @scope
                target = target[: target.index("@", 1)]
            if target in REDIS_CLIENT_PACKAGES:
                hits.append(f"{name} (alias of {target})")
    return hits


def check_redis_client_dependency(
    ledger: dict, repo_root: Path, fails: list[str]
) -> None:
    """A Redis client dependency in any package.json with no `redis.*` ledger row means
    a session/replay Redis (ADR-068 Phase 4a) is being added without an encryption-posture
    row: a store with no *.tf anchor is invisible to the resource partition."""
    clients: list[str] = []
    for pkg in find_package_json_files(repo_root):
        rel = pkg.relative_to(repo_root)
        try:
            data = json.loads(read_text(pkg))
        except ValueError:
            data = None
        if not isinstance(data, dict):
            fails.append(
                f"FAIL: {rel} is not a valid JSON object -> cannot check for a Redis "
                "client dependency"
            )
            continue
        for key in _PKG_DEP_SECTIONS:
            section = data.get(key)
            if isinstance(section, dict):
                clients.extend(f"{c} ({rel})" for c in _redis_clients_in(section))
    has_row = any(s["store"].startswith("redis.") for s in ledger["stores"])
    # MUTATION-TARGET: MB-R1 start (redis client dependency without a redis.* row -> FAIL)
    if clients and not has_row:
        fails.append(
            f"FAIL: Redis client dependency {', '.join(sorted(clients))} but no redis.* "
            "stores[] row -> add a stores[] row (and a non_iac_stores entry if it has no "
            "*.tf anchor) for the Redis this client talks to"
        )
    # MUTATION-TARGET: MB-R1 end



def check_positive_work_floor(
    ledger: dict, tf_store_count: int, fails: list[str]
) -> None:
    """R8: expected is computed from the *.tf scan + the committed
    non_iac_stores catalog — NEVER from the ledger's own stores[] length, so a
    deleted row cannot silently lower the floor it's measured against."""
    non_iac_count = len(ledger["non_iac_stores"])
    expected = tf_store_count + non_iac_count
    actual = len(ledger["stores"])
    if actual < expected:
        fails.append(
            f"FAIL: positive-work floor: expected >= {expected} stores "
            f"({tf_store_count} from *.tf + {non_iac_count} non-IaC) but "
            f"ledger has {actual} -> restore the missing stores[] row(s)"
        )


def check_live_coverage_floor(ledger: dict, fails: list[str]) -> None:
    """R8b (#6902 / ADR-141): the ledger must retain at least
    `live_coverage_floor` stores whose at_rest.live_verification == "available"
    (Layer A, PR-time, hermetic — reads only the committed ledger). The floor is
    self-declared and OPTIONAL: absent or 0 => inactive (no-op), so synthesized
    fixtures that omit it are unaffected. It is a COUNT floor keyed on the
    ledger's own declared value, NOT an identity pin on any specific store — an
    honest individual re-ledgering (available -> unavailable, with a tracking
    issue) does not false-fail; only dropping the available count BELOW the
    declared floor does, i.e. zeroing out all live-measurable at-rest coverage.

    Known weakness (recorded in ADR-141): unlike check_positive_work_floor, the
    required count is self-declared, so a commit zeroing coverage can also lower
    the integer in the same diff. Acceptable for this measure-then-scope DEFER
    (the change is visible in review); the derive-from-host-probe hardening is
    the tracking issue's follow-up.
    """
    floor = ledger.get("live_coverage_floor", 0)
    # validate_ledger (run first in run_sweep, early-returns on any schema error)
    # guarantees every store carries an at_rest.live_verification, so subscript
    # directly — matching the sibling floor + the run_sweep loop below.
    available = sum(
        1
        for s in ledger["stores"]
        if s["at_rest"]["live_verification"] == "available"
    )
    # MUTATION-TARGET: MB-13 start (live-coverage floor — the coverage-zeroing guard)
    if available < floor:
        fails.append(
            f"FAIL: live-coverage floor: expected >= {floor} store(s) with "
            f"at_rest.live_verification 'available' but ledger has {available} "
            "-> the ledger has lost live-measurable at-rest coverage; restore a "
            "store's live_verification to 'available' once a host emitter "
            "re-establishes a runner-reachable signal, or lower "
            "live_coverage_floor with justification (see ADR-141)"
        )
    # MUTATION-TARGET: MB-13 end


# --- Shared does_not_defend / provider-managed / exception / disclosed_as ---


def does_not_defend_check(label: str, value: str | None, fails: list[str]) -> None:
    norm = (value or "").strip().lower()
    if norm in DENY_DOES_NOT_DEFEND:
        fails.append(
            f"FAIL: {label} does_not_defend is empty/boilerplate ('{value}') -> "
            "state concretely what this mechanism does NOT defend against"
        )


def check_retrieved_on_age(
    label: str,
    retrieved_on,
    today: date,
    max_days: int,
    fails: list[str],
    *,
    warn_days: int = 0,
    remediation: str = "re-fetch the attestation and update retrieved_on",
) -> None:
    """Shared offline freshness check for `retrieved_on` (provider-managed stores
    365d, providers[] 180d with 14-day advance `::warning::`). Rejects future dates
    (`> today`) and keeps FAIL vs. warning mutually exclusive via `elif`."""
    retrieved = iso_date(retrieved_on)
    if retrieved is None:
        fails.append(
            f"FAIL: {label} is missing a valid retrieved_on date -> "
            "add an ISO retrieved_on date"
        )
        return
    age = (today - retrieved).days
    if age < 0:
        fails.append(
            f"FAIL: {label} retrieved_on {retrieved_on} is in the future "
            f"(as of {today.isoformat()}) -> set retrieved_on to a date on or "
            f"before {today.isoformat()}"
        )
    elif age > max_days:
        fails.append(
            f"FAIL: {label} retrieved_on {retrieved_on} is {age} days old "
            f"(>{max_days}, as of {today.isoformat()}) -> {remediation}"
        )
    elif warn_days and (max_days - age) <= warn_days:
        days_left = max_days - age
        print(
            f"::warning::encryption-posture: {label} retrieved_on ({retrieved_on}) "
            f"is {age} days old ({days_left} day(s) until {max_days}-day limit) -> "
            f"{remediation}"
        )


def check_provider_managed(
    store: str, ar: dict, today: date, fails: list[str]
) -> None:
    mech = ar["mechanism"]
    attestation = mech.split(":", 1)[1].strip() if ":" in mech else ""
    evidence = ar.get("evidence") or ""
    combined = f"{attestation} {evidence}".lower()
    # MUTATION-TARGET: MB-3 start (boilerplate ban-list)
    if not attestation or any(p in combined for p in BOILERPLATE_PHRASES):
        fails.append(
            f"FAIL: {store} at_rest.mechanism/evidence is boilerplate "
            f"('{attestation or evidence}') -> name the real attestation (e.g. "
            "provider-managed:<Provider>-<Standard>) with attestation_url and "
            "retrieved_on"
        )
        return
    # MUTATION-TARGET: MB-3 end
    if not ar.get("attestation_url"):
        fails.append(
            f"FAIL: {store} mechanism provider-managed:{attestation} is missing "
            "attestation_url -> add the attestation URL"
        )
    check_retrieved_on_age(
        store,
        ar.get("retrieved_on"),
        today,
        STALE_ATTESTATION_DAYS,
        fails,
    )


def check_exception_block(
    label: str,
    container: dict,
    today: date,
    fails: list[str],
    key: str = "exception",
) -> None:
    exc = container.get(key)
    article = "an" if key == "exception" else "a"
    if not exc:
        fails.append(
            f"FAIL: {label} requires {article} {key} block -> add {key}"
            "{justification,tracking_issue,reevaluate_when,expires_on}"
        )
        return
    # MUTATION-TARGET: MB-4 start (tracking_issue requirement — never silence)
    ti = exc.get("tracking_issue", "")
    if not isinstance(ti, str) or not TRACKING_ISSUE_RE.fullmatch(ti):
        fails.append(
            f"FAIL: {label} {key}.tracking_issue is missing or invalid "
            "(must match ^#[0-9]+$) -> add a tracking_issue like #1234"
        )
    # MUTATION-TARGET: MB-4 end
    justification = exc.get("justification", "")
    if not isinstance(justification, str) or len(justification.strip()) < 8:
        fails.append(
            f"FAIL: {label} {key}.justification is missing or too short -> "
            "add a one-sentence justification"
        )
    reevaluate_when = exc.get("reevaluate_when", "")
    if not isinstance(reevaluate_when, str) or len(reevaluate_when.strip()) < 8:
        fails.append(
            f"FAIL: {label} {key}.reevaluate_when is missing or too short "
            "-> add the concrete condition that reopens the decision"
        )
    # MUTATION-TARGET: MB-9 start (expires_on requirement + expiry — R3's hard clock)
    expires_on = exc.get("expires_on")
    expires = iso_date(expires_on)
    latest = date.fromordinal(today.toordinal() + EXCEPTION_MAX_DAYS)
    if expires is None:
        fails.append(
            f"FAIL: {label} {key}.expires_on {expires_on!r} is missing or not a real "
            f"YYYY-MM-DD date -> set an expires_on on or before {latest.isoformat()}"
        )
    elif expires < today:
        close_out = (
            "update pqc_kex (with pqc_evidence) and remove pqc_exception"
            if key == "pqc_exception"
            else "change the mechanism (or cert_verification) and remove the exception"
        )
        fails.append(
            f"FAIL: {label} {key}.expires_on {expires_on} is in the past "
            f"(as of {today.isoformat()}) -> renew the {key} with an expires_on "
            f"on or before {latest.isoformat()}, or, once the residual is actually closed, "
            f"{close_out}"
        )
    else:
        # Advance notice, not a failure (#6907). The sweep blocks merge through
        # `test`, so an expiry is a repo-wide merge freeze on the day it lands;
        # this line is the only warning an operator gets before that day.
        days_left = (expires - today).days
        # MUTATION-TARGET: MB-15 start (ADR-140 R3 horizon cap: <=90 days out)
        if days_left > EXCEPTION_MAX_DAYS:
            fails.append(
                f"FAIL: {label} {key}.expires_on {expires_on} is {days_left} days out "
                f"(> {EXCEPTION_MAX_DAYS} from this sweep's date; ADR-140 R3 horizon cap) "
                f"-> set expires_on on or before {latest.isoformat()}"
            )
        # MUTATION-TARGET: MB-15 end
        if days_left <= EXPIRY_WARN_DAYS:
            print(
                f"::warning::encryption-posture: {label} {key} expires in "
                f"{days_left} day(s) ({expires_on}); tracking {exc.get('tracking_issue', '?')} "
                f"-> renew it (new expires_on on or before {latest.isoformat()}) or remove it "
                "before then, or every PR goes red on that date"
            )
    # MUTATION-TARGET: MB-9 end


# Days before an exception's expires_on at which the sweep starts warning.
EXPIRY_WARN_DAYS = 14

# ADR-140 R3: an exception's expires_on sits at most 90 days from acceptance. The schema
# has no acceptance-date field (R3 deleted accepted_by), so the sweep's own date stands in
# for acceptance: this caps how far out a date may sit (a horizon), not how long a residual
# has been accepted in total. Rolling renewals pass by design; each is a reviewed PR. The
# sweep date is date.today() on the runner (UTC on GitHub-hosted runners) unless --today
# or EP_TODAY is given. (#8620)
EXCEPTION_MAX_DAYS = 90

# Canonical legal docs and their published mirror (#8620, CLO 2026-12-06): readers see
# the mirror, so a docs/legal/<file> citation must resolve in both; a missing mirror file
# FAILs whenever the mirror directory exists.
LEGAL_CANONICAL_PREFIX = "docs/legal/"
LEGAL_MIRROR_PREFIX = "plugins/soleur/docs/pages/legal/"
# An anchor shorter than this matches almost anywhere ("" matches at offset 0), so it
# proves nothing about the claim. Same floor as the ledger's other free-text fields.
MIN_ANCHOR_LEN = 8


def _no_symlink(repo_root: Path, rel: str) -> bool:
    """True when no component of repo_root/rel is a symlink (a symlinked
    directory inside docs/legal/ would otherwise cite a file outside it)."""
    if "\x00" in rel:
        return False
    try:
        return (repo_root / rel).resolve() == repo_root.resolve() / rel
    except (OSError, ValueError):
        return False


def _read_cached(path: Path, cache: dict | None) -> str:
    if cache is None:
        return read_text(path)
    text = cache.get(path)
    if text is None:
        text = read_text(path)
        cache[path] = text
    return text


def resolve_disclosed_as(
    value: str,
    repo_root: Path,
    *,
    cache: dict | None = None,
    out_lines: list[str] | None = None,
    out_spans: set[tuple[int, int]] | None = None,
) -> tuple[str | None, str | None]:
    """`path:anchor` -> (text around EVERY occurrence of the anchor, path) or
    (None, None) if unresolvable. Hermetic: refuses to escape repo_root (h).
    When `out_lines`/`out_spans` are supplied, also collects every exact
    `\\n`-delimited enclosing line and its `(line_start, line_end)` char span."""
    if ":" not in value:
        return None, None
    path_str, anchor = value.split(":", 1)
    if not anchor.strip():
        return None, None
    try:
        path = (repo_root / path_str).resolve()
        path.relative_to(repo_root.resolve())
    except (ValueError, OSError):
        return None, None
    if not path.is_file():
        return None, None
    text = _read_cached(path, cache)
    windows = []
    idx = text.find(anchor)
    while idx != -1:
        windows.append(text[max(0, idx - 300):min(len(text), idx + len(anchor) + 300)])
        if out_lines is not None or out_spans is not None:
            line_start = text.rfind("\n", 0, idx) + 1
            nl = text.find("\n", idx + len(anchor))
            line_end = len(text) if nl == -1 else nl
            line_text = text[line_start:line_end].rstrip("\r")
            if out_lines is not None:
                out_lines.append(line_text)
                # Also inspect soft/hyphen-wrapped continuation lines inside
                # the same markdown paragraph (without crossing blank lines or
                # sibling bullet items starting with `- ` / `* ` / `+ ` / `#` / `|`).
                line_l = line_text.lstrip()
                prev_joined: str | None = None
                nxt_joined: str | None = None
                if line_start > 0 and not line_l.startswith(
                    ("- ", "* ", "+ ", "#", "|")
                ):
                    prev_end = line_start - 1
                    prev_start = text.rfind("\n", 0, prev_end) + 1
                    prev_text = text[prev_start:prev_end].rstrip("\r")
                    prev_l = prev_text.lstrip()
                    if prev_l and not prev_l.startswith(("#", "|")):
                        prev_joined = prev_text
                        out_lines.append(_join_wrapped_lines([prev_text, line_text]))
                if line_end < len(text) and not line_l.startswith(("#", "|")):
                    nxt_start = line_end + 1
                    nxt_nl = text.find("\n", nxt_start)
                    nxt_end = len(text) if nxt_nl == -1 else nxt_nl
                    nxt_text = text[nxt_start:nxt_end].rstrip("\r")
                    nxt_l = nxt_text.lstrip()
                    if nxt_l and not nxt_l.startswith(("- ", "* ", "+ ", "#", "|")):
                        nxt_joined = nxt_text
                        out_lines.append(_join_wrapped_lines([line_text, nxt_text]))
                if prev_joined is not None and nxt_joined is not None:
                    out_lines.append(
                        _join_wrapped_lines([prev_joined, line_text, nxt_joined])
                    )
            if out_spans is not None:
                out_spans.add((line_start, line_start + len(line_text)))
        idx = text.find(anchor, idx + 1)
    if not windows:
        return None, None
    return "\n".join(windows), path_str


def check_disclosed_as_resolves(
    label: str,
    disclosed,
    repo_root: Path,
    fails: list[str],
    *,
    cache: dict | None = None,
    cited_lines: list[str] | None = None,
    cited_line_spans: dict[str, set[tuple[int, int]]] | None = None,
) -> list[str]:
    """Every disclosed_as other than not-publicly-claimed resolves, on any store
    mechanism and on any connection (#8620, CTO ruling 2026-12-06). Fails CLOSED:
    a public claim the gate cannot find is a claim nobody verifies, and so is an
    empty value, a trivial anchor, or a citation outside docs/legal/ (a symlink
    anywhere in the path counts as outside). The citation must also resolve in
    the published mirror plugins/soleur/docs/pages/legal/<file>, because the
    mirror is what readers see (CLO, 2026-12-06); a missing mirror file FAILs
    whenever that mirror directory exists (CTO T5). Returns the resolved text
    regions (canonical, then mirror) for the encryption-assertion checks, or []
    when the row claims nothing or the citation does not resolve."""
    if disclosed == "not-publicly-claimed":
        return []
    fix = (
        f"cite the claim as {LEGAL_CANONICAL_PREFIX}<file>:<anchor>, or write "
        f"not-publicly-claimed only if no document under {LEGAL_CANONICAL_PREFIX} makes "
        "a claim about it"
    )
    if not isinstance(disclosed, str) or not disclosed.strip():
        fails.append(f"FAIL: {label} disclosed_as is empty or not a string -> {fix}")
        return []
    if ":" not in disclosed:
        fails.append(f"FAIL: {label} disclosed_as {disclosed} has no ':<anchor>' -> {fix}")
        return []
    path_str, anchor = disclosed.split(":", 1)
    norm = posixpath.normpath(path_str)
    if (norm != path_str or not norm.startswith(LEGAL_CANONICAL_PREFIX)
            or not _no_symlink(repo_root, norm)):
        fails.append(
            f"FAIL: {label} disclosed_as {disclosed} must cite a regular file under "
            f"{LEGAL_CANONICAL_PREFIX}, written {LEGAL_CANONICAL_PREFIX}<file>:<anchor> "
            "(relative, normalised, no symlink in the path, not the published mirror) -> "
            "cite the canonical legal doc (its published mirror is checked automatically); "
            f"if the claim appears only outside {LEGAL_CANONICAL_PREFIX} (a blog or "
            "marketing page), keep this row truthful and file an issue to add the claim "
            "to the matching legal doc"
        )
        return []
    if len(anchor.strip()) < MIN_ANCHOR_LEN or "\n" in anchor:
        fails.append(
            f"FAIL: {label} disclosed_as {disclosed!r} has an anchor shorter than "
            f"{MIN_ANCHOR_LEN} characters or spanning lines -> quote a distinctive "
            f"phrase of the claim from {norm}"
        )
        return []
    if not (repo_root / norm).is_file():
        fails.append(
            f"FAIL: {label} disclosed_as {disclosed} does not resolve ({norm} does not "
            "exist) -> fix the path"
        )
        return []
    canon_spans = cited_line_spans.setdefault(norm, set()) if cited_line_spans is not None else None
    region, _cite = resolve_disclosed_as(
        disclosed, repo_root, cache=cache, out_lines=cited_lines, out_spans=canon_spans
    )
    # MUTATION-TARGET: MB-14 start (the canonical citation resolves)
    if region is None:
        fails.append(
            f"FAIL: {label} disclosed_as {disclosed} does not resolve (anchor not found "
            f"in {norm}) -> change the anchor to the phrase in {norm} that makes the "
            f"claim about this row; use not-publicly-claimed only if no document under "
            f"{LEGAL_CANONICAL_PREFIX} makes a claim about it"
        )
        return []
    # MUTATION-TARGET: MB-14 end
    # Guarded so that the MB-14 mutant (branch deleted) still runs to a verdict, not a TypeError.
    regions = [region] if region is not None else []
    mirror_rel = LEGAL_MIRROR_PREFIX + norm[len(LEGAL_CANONICAL_PREFIX):]
    if not (repo_root / mirror_rel).is_file() or not _no_symlink(repo_root, mirror_rel):
        # Every docs/legal file is published (#8620, CTO T5): once the mirror tree exists,
        # a missing copy is a FAIL, not a silent skip. No mirror tree at all (a fixture
        # repo, or a checkout without the docs site) skips the mirror leg.
        if (repo_root / LEGAL_MIRROR_PREFIX).is_dir():
            fails.append(
                f"FAIL: {label} disclosed_as {disclosed} has no published mirror "
                f"{mirror_rel} -> add the mirror of {norm} or fix the citation"
            )
        return regions
    mirror_spans = (
        cited_line_spans.setdefault(mirror_rel, set()) if cited_line_spans is not None else None
    )
    mirror_region, _m = resolve_disclosed_as(
        f"{mirror_rel}:{anchor}",
        repo_root,
        cache=cache,
        out_lines=cited_lines,
        out_spans=mirror_spans,
    )
    # MUTATION-TARGET: MB-16 start (the published mirror resolves too)
    if mirror_region is None:
        fails.append(
            f"FAIL: {label} disclosed_as {disclosed} does not resolve in the "
            f"published mirror {mirror_rel} -> add the passage containing '{anchor}' "
            f"to {mirror_rel} (the published copy of {norm}), or change the anchor "
            "to text present in both"
        )
        return regions
    # MUTATION-TARGET: MB-16 end
    regions.append(mirror_region)
    return regions


# --- Guard 1: PQC Anti-Overclaim (MB-P1, MB-P1b) -----------------------------

# Single source of truth for asymmetric/blanket PQC claim tokens.
# `PQC_OVERCLAIM_RE` adds `quantum-resistant` on top; `PQC_ASYM_OVERCLAIM_RE`
# omits bare `quantum-resistant` so symmetric-256-grover-safe stores may cite
# Grover-scoped wording without authorizing asymmetric or blanket PQC claims.
_PQC_ASYM_TERMS = (
    r"post(?:[\s_-]+|\s*-\s*)?quantum|"
    r"quantum(?:[\s_-]+|\s*-\s*)?(?:safe|proof|resilient|secure|ready|hardened|protected|grade|cryptography)|"
    r"resistant\s+to\s+quantum(?:\s+computers?)?|"
    r"PQ[\s_-]?(?:TLS|KEX|safe|crypto\w*)|"
    r"(?:X25519|SecP\d+r1|P\d+|X448)?(?:ML[\s_-]?KEM|Kyber)(?:[\s_-]?\d+\w*)?|"
    r"(?:ML[\s_-]?DSA|SLH[\s_-]?DSA|FN[\s_-]?DSA|Dilithium)(?:[\s_-]?\d+)?|"
    r"SPHINCS\+?|Falcon(?:[\s_-]?\d+)?|HQC|"
    r"sntrup(?:761)?(?:x25519\w*)?|age1pq1[0-9a-z]*|"
    r"FIPS(?:[\s_-]+|\s*-\s*)?(?:203|204|205|206)|"
    r"CNSA(?:[\s_-]+|\s*-\s*)?2\.0|"
    r"RFC(?:[\s_-]+|\s*-\s*)?10024|"
    r"harvest[\s_-]+now[\s,_-]+decrypt[\s_-]+later|"
    r"store[\s_-]+now[\s,_-]+decrypt[\s_-]+later|"
    r"HNDL|SNDL|CRQC|PQC"
)

PQC_ASYM_OVERCLAIM_RE = re.compile(
    rf"(?<![A-Za-z0-9])(?:{_PQC_ASYM_TERMS})(?![A-Za-z0-9])",
    re.IGNORECASE,
)
PQC_OVERCLAIM_RE = re.compile(
    rf"(?<![A-Za-z0-9])(?:quantum(?:[\s_-]+|\s*-\s*)?resistant|{_PQC_ASYM_TERMS})(?![A-Za-z0-9])",
    re.IGNORECASE,
)
# Transport/asymmetric keywords that must not co-occur with `quantum-resistant`
# on a `symmetric-256-grover-safe` store's cited legal line.
_GROVER_TRANSPORT_BLEED_RE = re.compile(
    r"(?<![A-Za-z0-9])(?:TLS|HTTPS|SSH|in[\s-]+transit|key[\s-]+exchange|KEX|signatures?|signing|PKI|asymmetric)(?![A-Za-z0-9])",
    re.IGNORECASE,
)
# Fast C-level prefilter tokens covering every branch of PQC_OVERCLAIM_RE (lowered)
_PQC_PREFILTER_NEEDLES = (
    "quantum",
    "pq",
    "kem",
    "kyber",
    "dsa",
    "dilithium",
    "sphincs",
    "falcon",
    "hqc",
    "sntrup",
    "age1pq1",
    "fips",
    "cnsa",
    "10024",
    "harvest",
    "store",
    "hndl",
    "sndl",
    "crqc",
)

_INLINE_HTML_TAG_RE = re.compile(
    r"</?(?:span|strong|em|b|i|code|a|u|mark|small|sub|sup|wbr|abbr|ins|del|s|q|cite|dfn|kbd|samp|var|bdi|bdo|data|time)(?:\s[^<>]*)?/?>",
    re.IGNORECASE,
)
_BLOCK_HTML_TAG_RE = re.compile(r"</?[A-Za-z][^<>]*>")
_ZERO_WIDTH_RE = re.compile(r"[\u00ad\u034f\u180e\u200b-\u200f\u2060\ufeff]")
_UNICODE_DASH_RE = re.compile(r"[\u2010-\u2015\u2212\ufe58\ufe63\uff0d]")
_BOUNDARY_UNDERSCORE_RE = re.compile(r"(?<![A-Za-z0-9])_+|_+(?![A-Za-z0-9])")
_CMARK_ESCAPE_RE = re.compile(r"\\([!\"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~])")
_MD_LINK_RE = re.compile(r"\[([^\[\]]+)\]\([^()]*\)")
_LEGAL_CORPUS_EXTS = (".md", ".mdx", ".html", ".njk")


def _strip_html_comments_linear(text: str, *, preserve_newlines: bool = False) -> str:
    """Linear-time `<!-- ... -->` remover (avoids O(N^2) backtracking on
    unclosed `<!--` sequences)."""
    if "<!--" not in text:
        return text
    out: list[str] = []
    pos = 0
    while True:
        start = text.find("<!--", pos)
        if start == -1:
            out.append(text[pos:])
            break
        out.append(text[pos:start])
        end = text.find("-->", start + 4)
        if end == -1:
            out.append(text[start:])
            break
        if preserve_newlines:
            out.append("\n" * text[start : end + 3].count("\n"))
        pos = end + 3
    return "".join(out)


def _normalize_legal_text(text: str) -> str:
    """Normalize legal markdown so inline HTML/comments, entities, NFKC forms,
    zero-width chars, Unicode dashes, CommonMark backslash escapes, markdown
    links, and emphasis wrappers (`**post**-quantum`, `_PQC_`) cannot evade
    `PQC_OVERCLAIM_RE`."""
    s = text
    if not s.isascii():
        s = unicodedata.normalize("NFKC", s)
        s = _ZERO_WIDTH_RE.sub("", s)
        s = _UNICODE_DASH_RE.sub("-", s)
    if "&" in s:
        s = html.unescape(s)
        if not s.isascii():
            s = unicodedata.normalize("NFKC", s)
            s = _ZERO_WIDTH_RE.sub("", s)
            s = _UNICODE_DASH_RE.sub("-", s)
    if "<!--" in s:
        s = _strip_html_comments_linear(s, preserve_newlines=False)
    if "<" in s:
        s = _INLINE_HTML_TAG_RE.sub("", s)
        s = _BLOCK_HTML_TAG_RE.sub(" ", s)
    if "\\" in s:
        s = _CMARK_ESCAPE_RE.sub(r"\1", s)
    if "](" in s:
        s = _MD_LINK_RE.sub(r"\1", s)
    if "*" in s:
        s = s.replace("*", "")
    if "~" in s:
        s = s.replace("~", "")
    if "`" in s:
        s = s.replace("`", "")
    if "_" in s:
        s = _BOUNDARY_UNDERSCORE_RE.sub("", s)
    return s


# Python `re.IGNORECASE` matches these 3 non-ASCII chars against ASCII [a-z]
# without NFKC decomposition; fold them so the prefilter never misses a regex hit.
_PQC_PREFILTER_FOLD = str.maketrans({"İ": "i", "ı": "i", "ſ": "s"})


def _has_pqc_prefilter_hit(norm_text: str) -> bool:
    low = (
        norm_text if norm_text.isascii() else norm_text.translate(_PQC_PREFILTER_FOLD)
    ).lower()
    return any(tok in low for tok in _PQC_PREFILTER_NEEDLES)


def check_pqc_overclaim(
    label: str,
    pqc_tier: str,
    posture_desc: str,
    cited_lines: list[str],
    disclosed,
    fails: list[str],
) -> None:
    """Guard 1 per-row check (#13767 / ADR-343): fail if a row lacking verified
    PQC posture cites a legal passage matching `PQC_OVERCLAIM_RE`, or if a
    `symmetric-256-grover-safe` store cites `PQC_ASYM_OVERCLAIM_RE` or pairs
    `quantum-resistant` with transport/asymmetric terms."""
    if not cited_lines or pqc_tier == "full-pqc":
        return
    pattern = PQC_ASYM_OVERCLAIM_RE if pqc_tier == "grover-symmetric" else PQC_OVERCLAIM_RE
    # MUTATION-TARGET: MB-P1 start (per-row PQC anti-overclaim check across canonical + mirror legal anchors)
    for line in cited_lines:
        norm = _normalize_legal_text(line)
        if not _has_pqc_prefilter_hit(norm):
            continue
        m = pattern.search(norm)
        if m:
            fails.append(
                f"FAIL: {label} disclosed_as {disclosed} asserts PQC ('{m.group(0)}') "
                f"while posture is {posture_desc} -> remove the unverified PQC claim "
                "from docs/legal/ (and its published mirror) until verified per ADR-343"
            )
            return
        if pqc_tier == "grover-symmetric":
            qm = PQC_OVERCLAIM_RE.search(norm)
            if qm and _GROVER_TRANSPORT_BLEED_RE.search(norm):
                fails.append(
                    f"FAIL: {label} disclosed_as {disclosed} asserts PQC ('{qm.group(0)}') "
                    f"alongside transport/asymmetric wording while posture is {posture_desc} "
                    "-> scope Grover quantum-resistant wording to symmetric at-rest storage only"
                )
                return
    # MUTATION-TARGET: MB-P1 end


def _join_wrapped_lines(lines: list[str]) -> str:
    """Join contiguous markdown paragraph lines for cross-line PQC detection
    (joining hyphen-wrapped `post-\\nquantum` without extra spaces)."""
    if not lines:
        return ""
    buf: list[str] = [lines[0]]
    for ln in lines[1:]:
        prev = buf[-1].rstrip()
        if prev.endswith("-") and ln.lstrip():
            buf[-1] = prev + ln.lstrip()
        else:
            buf.append(ln)
    return " ".join(buf)


def check_legal_corpus_unlinked_pqc(
    repo_root: Path,
    cited_line_spans: dict[str, set[tuple[int, int]]],
    fails: list[str],
    *,
    cache: dict | None = None,
) -> None:
    """Guard 1 corpus-wide check (#13767 / ADR-343): walk `docs/legal/` and
    `plugins/soleur/docs/pages/legal/` recursively with `followlinks=False`
    (failing closed on any symlink at root, ancestor, dir, or file level) and
    reject any `PQC_OVERCLAIM_RE` match on single lines or multi-line wrapped
    runs outside `cited_line_spans`."""
    # MUTATION-TARGET: MB-P1b start (corpus-wide unlinked legal PQC scan across canonical + mirror docs)
    for prefix in (LEGAL_CANONICAL_PREFIX, LEGAL_MIRROR_PREFIX):
        rel_prefix = prefix.rstrip("/")
        base = repo_root / rel_prefix
        if base.is_symlink() or not _no_symlink(repo_root, rel_prefix):
            fails.append(
                f"FAIL: legal corpus root {prefix} is a symlink (or traverses a symlink) "
                "-> replace with a real directory under repo root"
            )
            continue
        if not base.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(base, followlinks=False):
            dp = Path(dirpath)
            safe_dirs: list[str] = []
            for d in sorted(dirnames):
                child_dir = dp / d
                if child_dir.is_symlink():
                    rel_d = child_dir.relative_to(repo_root).as_posix()
                    fails.append(
                        f"FAIL: legal corpus directory {rel_d} is a symlink -> "
                        "remove symlink under legal documentation tree"
                    )
                else:
                    safe_dirs.append(d)
            dirnames[:] = safe_dirs
            for fn in sorted(filenames):
                fp = dp / fn
                rel_f = fp.relative_to(repo_root).as_posix()
                if fp.is_symlink():
                    fails.append(
                        f"FAIL: legal corpus file {rel_f} is a symlink -> "
                        "replace symlink with a regular file"
                    )
                    continue
                if not fn.lower().endswith(_LEGAL_CORPUS_EXTS):
                    continue
                text = _read_cached(fp, cache)
                exempt_spans = cited_line_spans.get(rel_f, set())
                pos = 0
                matched = False
                run_lines: list[str] = []
                run_start_lineno = 1
                raw_lines = text.split("\n")
                for lineno, raw_line in enumerate(raw_lines, start=1):
                    line_body = raw_line.rstrip("\r")
                    span = (pos, pos + len(line_body))
                    pos += len(raw_line) + 1
                    is_exempt = span in exempt_spans
                    if is_exempt or not line_body.strip():
                        if len(run_lines) >= 2:
                            joined_norm = _normalize_legal_text(_join_wrapped_lines(run_lines))
                            if _has_pqc_prefilter_hit(joined_norm):
                                jm = PQC_OVERCLAIM_RE.search(joined_norm)
                                if jm:
                                    fails.append(
                                        f"FAIL: unlinked legal doc {rel_f}:{run_start_lineno} "
                                        f"asserts PQC ('{jm.group(0)}') without a verified "
                                        "ledger row -> remove the unverified PQC wording or "
                                        "link it to a verified hybrid/PQC ledger row per ADR-343"
                                    )
                                    matched = True
                                    break
                        run_lines = []
                        continue
                    if not run_lines:
                        run_start_lineno = lineno
                    run_lines.append(line_body)
                    norm_line = _normalize_legal_text(line_body)
                    if _has_pqc_prefilter_hit(norm_line):
                        m = PQC_OVERCLAIM_RE.search(norm_line)
                        if m:
                            fails.append(
                                f"FAIL: unlinked legal doc {rel_f}:{lineno} asserts PQC "
                                f"('{m.group(0)}') without a verified ledger row -> "
                                "remove the unverified PQC wording or link it to a "
                                "verified hybrid/PQC ledger row per ADR-343"
                            )
                            matched = True
                            break
                if not matched and len(run_lines) >= 2:
                    joined_norm = _normalize_legal_text(_join_wrapped_lines(run_lines))
                    if _has_pqc_prefilter_hit(joined_norm):
                        jm = PQC_OVERCLAIM_RE.search(joined_norm)
                        if jm:
                            fails.append(
                                f"FAIL: unlinked legal doc {rel_f}:{run_start_lineno} "
                                f"asserts PQC ('{jm.group(0)}') without a verified ledger "
                                "row -> remove the unverified PQC wording or link it to a "
                                "verified hybrid/PQC ledger row per ADR-343"
                            )
    # MUTATION-TARGET: MB-P1b end


# --- Guard 3: enforced_at & app-layer-envelope code resolution (MB-P5/MB-P6) -

_ENFORCED_AT_PATH_RE = re.compile(
    r"(?:^|[\s,;(\[\"'`:=*<{])(?:\./)?((?:\.github|apps|scripts|infra|plugins)/[^\s,;()\"'`*<>]+)"
)
_TRAILING_PATH_PUNCT = ":;,.)]\"'`"
_ALLOWED_ENVELOPE_EXTS = frozenset(
    {".ts", ".mts", ".cts", ".js", ".mjs", ".cjs", ".py", ".go", ".rs", ".sh"}
)
_FORBIDDEN_ENFORCED_AT_RE = re.compile(
    r"(?:^scripts/encryption-posture-ledger(?:\.schema)?\.json$|\.md$)", re.IGNORECASE
)


def check_enforced_at_paths(
    label: str, enforced_at: str, repo_root: Path, fails: list[str]
) -> None:
    """Guard 3a (#13767 / ADR-343): extract every repo-prefixed code path
    (`.github/`, `apps/`, `scripts/`, `infra/`, `plugins/`) from `enforced_at`,
    enforce `>= 1` path floor, reject brace globs / traversal / NUL /
    self-certifying ledger JSON / markdown docs / test files, and verify each
    resolves to a confined regular file under `repo_root`."""
    # MUTATION-TARGET: MB-P5 start (enforced_at code path resolution + >=1 floor)
    if not isinstance(enforced_at, str):
        fails.append(
            f"FAIL: {label} enforced_at must be a string -> cite at least one real "
            "repo-relative code file"
        )
        return
    # Exclude paths embedded inside URLs (`https://.../apps/...`)
    sanitized = re.sub(r"https?://\S+", " ", enforced_at)
    raw_matches = _ENFORCED_AT_PATH_RE.findall(sanitized)
    paths = [m.rstrip(_TRAILING_PATH_PUNCT) for m in raw_matches]
    paths = [p for p in paths if p]
    if not paths:
        fails.append(
            f"FAIL: {label} enforced_at ({enforced_at!r}) cites 0 repo-relative "
            "code paths under .github/|apps/|scripts/|infra/|plugins/ -> cite at "
            "least one real repo-relative code file"
        )
        return
    prod_count = 0
    for p in paths:
        if "{" in p or "}" in p or ".." in p or "\x00" in p:
            fails.append(
                f"FAIL: {label} enforced_at path '{p}' contains brace globs or "
                "traversal -> list explicit repo-relative paths, no brace globs"
            )
            continue
        if _FORBIDDEN_ENFORCED_AT_RE.search(p):
            fails.append(
                f"FAIL: {label} enforced_at path '{p}' must cite production "
                "code/config (not the ledger or markdown docs) -> cite "
                "real enforcement code"
            )
            continue
        if _resolve_confined_path(p, repo_root) is None:
            fails.append(
                f"FAIL: {label} enforced_at path '{p}' does not resolve to a "
                "confined regular file under repo root -> fix enforced_at to cite "
                "real code"
            )
            continue
        if not _is_test_path(p):
            prod_count += 1
    if prod_count == 0 and paths and not any(
        f.startswith(f"FAIL: {label} enforced_at") for f in fails
    ):
        fails.append(
            f"FAIL: {label} enforced_at ({enforced_at!r}) cites only test files -> "
            "cite at least one non-test production code/config file"
        )
    # MUTATION-TARGET: MB-P5 end


def check_app_layer_envelope(
    store: str, ar: dict, repo_root: Path, cache: dict, fails: list[str]
) -> None:
    """Guard 3b (#13767 / ADR-343): validate `app-layer-envelope:<scheme>`
    mechanism and resolve `evidence` (`<apps/...>:<anchor>[ && <anchor2>...]`)
    verbatim in the comment-stripped view of non-test application code."""
    mech = ar["mechanism"]
    scheme = mech.split(":", 1)[1].strip() if ":" in mech else ""
    if not scheme:
        fails.append(
            f"FAIL: {store} mechanism 'app-layer-envelope:' requires a non-empty "
            "scheme -> use app-layer-envelope:<scheme> (e.g. aes-256-gcm-hkdf-sha256)"
        )
        return
    evidence = ar.get("evidence")
    if not isinstance(evidence, str) or ":" not in evidence:
        fails.append(
            f"FAIL: {store} mechanism {mech} requires an evidence "
            "'apps/<app>/<file>:<anchor>' citation -> add evidence"
        )
        return
    path_str, anchor_spec = evidence.split(":", 1)
    if "\n" in anchor_spec or "\r" in anchor_spec:
        fails.append(
            f"FAIL: {store} app-layer-envelope evidence anchor in {evidence!r} "
            f"must be single-line -> quote distinctive code anchor(s) from {path_str}"
        )
        return
    anchors = [a.strip() for a in anchor_spec.split(" && ")]
    if not anchors or any(len(a) < MIN_ANCHOR_LEN for a in anchors):
        fails.append(
            f"FAIL: {store} app-layer-envelope evidence anchor in {evidence!r} "
            f"must be a single-line string (>= {MIN_ANCHOR_LEN} chars per anchor) -> "
            f"quote distinctive code anchor(s) from {path_str}"
        )
        return
    # MUTATION-TARGET: MB-P6 start (app-layer-envelope code-file confinement + comment-stripped anchor resolution)
    target = _resolve_confined_path(path_str, repo_root, require_apps=True)
    if (
        target is None
        or Path(path_str).suffix.lower() not in _ALLOWED_ENVELOPE_EXTS
        or _is_test_path(path_str)
    ):
        fails.append(
            f"FAIL: {store} app-layer-envelope evidence file '{path_str}' must be "
            "a confined non-test server code file under apps/ "
            f"({', '.join(sorted(_ALLOWED_ENVELOPE_EXTS))}, outside test dirs) "
            "-> cite the application encryption module under apps/"
        )
        return
    view = _enforcement_view(target, cache)
    for anchor in anchors:
        if anchor not in view:
            fails.append(
                f"FAIL: {store} app-layer-envelope evidence anchor '{anchor}' not "
                f"found in comment-stripped {path_str} -> restore the encryption call "
                "or update evidence"
            )
    # MUTATION-TARGET: MB-P6 end


# --- Guard 2: Provider DPA & Expenses Cross-Check (MB-P3, MB-P4, MB-P4b) -----

_MD_SEP_CELL_RE = re.compile(r"^:?-+:?$")
_EXPENSES_ACTIVE_STATUSES = frozenset({"active", "free-tier", "test-mode", "unmetered"})
_OPEN_DPA_STATUSES = frozenset({"not-executed", "pending", "auto-verification-pending"})
_CORP_SUFFIX_TOKENS = frozenset(
    {
        "inc",
        "llc",
        "gmbh",
        "pbc",
        "ag",
        "sro",
        "limited",
        "ltd",
        "ou",
        "corp",
        "corporation",
        "sas",
        "sa",
        "sarl",
        "bv",
        "plc",
        "co",
    }
)
_GENERIC_VENDOR_FIRST_TOKENS = frozenset(
    {
        "cloud",
        "google",
        "amazon",
        "microsoft",
        "bullet",
        "square",
        "digital",
        "global",
        "online",
        "analytics",
        "platform",
        "systems",
        "technologies",
    }
)


def _strip_md_comments_and_fences(text: str) -> str:
    """Strip fenced code blocks first (so `<!--` inside a code fence cannot
    swallow a real table outside it), then strip HTML comments linearly while
    preserving newlines."""
    out: list[str] = []
    fence_char: str | None = None
    fence_len = 0
    for line in text.splitlines():
        s = line.lstrip(" ")
        if fence_char is None:
            m = re.match(r"^(`{3,}|~{3,})(.*)$", s)
            if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
                fence_char = m.group(1)[0]
                fence_len = len(m.group(1))
                out.append("")
                continue
            out.append(line)
        else:
            if re.match(rf"^{re.escape(fence_char)}{{{fence_len},}}[ \t]*$", s):
                fence_char = None
                fence_len = 0
            out.append("")
    return _strip_html_comments_linear("\n".join(out), preserve_newlines=True)


def _split_md_table_row(line: str) -> list[str]:
    """Split a markdown pipe row into cells, stripping outer pipes first and
    splitting only on unescaped `|` (`\\|` unescaped to `|`, `\\\\` to `\\`)."""
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    # Strip trailing unescaped `|`
    if s.endswith("|"):
        bs = 0
        k = len(s) - 2
        while k >= 0 and s[k] == "\\":
            bs += 1
            k -= 1
        if bs % 2 == 0:
            s = s[:-1]
    cells: list[str] = []
    buf: list[str] = []
    i = 0
    n = len(s)
    while i < n:
        ch = s[i]
        if ch == "\\" and i + 1 < n and s[i + 1] in ("|", "\\"):
            buf.append(s[i + 1])
            i += 2
            continue
        if ch == "|":
            cells.append("".join(buf).strip())
            buf = []
            i += 1
            continue
        buf.append(ch)
        i += 1
    cells.append("".join(buf).strip())
    return cells


def _clean_md_cell(cell: str) -> str:
    """Unwrap `[label](url) -> label` and strip markdown emphasis wrappers."""
    s = _MD_LINK_RE.sub(r"\1", cell).strip()
    s = s.replace("**", "").replace("__", "").replace("`", "")
    s = re.sub(r"(?<![A-Za-z0-9])[*_]+|[*_]+(?![A-Za-z0-9])", "", s)
    return " ".join(s.split())


def _parse_md_section_table(
    text: str, section_title: str, required_cols: tuple[str, ...]
) -> tuple[list[dict[str, str]] | None, str | None]:
    """Precedent-aligned markdown table parser: strips HTML comments & fences,
    requires exactly one `## <section_title>`, tolerates preamble lines, stops
    on any `^#{1,6}[ \\t]`, rejects second table / duplicate headers / bad
    separator / 0 data rows."""
    cleaned = _strip_md_comments_and_fences(text)
    lines = cleaned.splitlines()
    heading_re = re.compile(rf"^##[ \t]+{re.escape(section_title)}[ \t]*$")
    heading_idxs = [i for i, ln in enumerate(lines) if heading_re.match(ln.strip())]
    if len(heading_idxs) != 1:
        return None, (
            f"expected exactly 1 '## {section_title}' heading, found {len(heading_idxs)}"
        )
    sec_lines: list[str] = []
    for ln in lines[heading_idxs[0] + 1 :]:
        if re.match(r"^#{1,6}[ \t]", ln):
            break
        sec_lines.append(ln)
    # Extract contiguous pipe table blocks; fail closed if >1 table under same heading
    tables: list[list[str]] = []
    cur: list[str] = []
    for ln in sec_lines:
        if "|" in ln:
            cur.append(ln)
        else:
            if cur:
                tables.append(cur)
                cur = []
    if cur:
        tables.append(cur)
    if len(tables) != 1:
        return None, (
            f"expected exactly 1 markdown table under '## {section_title}', found {len(tables)}"
        )
    tbl = tables[0]
    if len(tbl) < 3:
        return None, f"table under '## {section_title}' has fewer than 3 lines (0 data rows)"
    headers = [_clean_md_cell(c) for c in _split_md_table_row(tbl[0])]
    if len(set(headers)) != len(headers):
        return None, f"duplicate column header in '## {section_title}'"
    missing_cols = [c for c in required_cols if c not in headers]
    if missing_cols:
        return None, f"missing required column(s) {missing_cols} in '## {section_title}'"
    sep_cells = _split_md_table_row(tbl[1])
    if len(sep_cells) != len(headers) or not all(
        _MD_SEP_CELL_RE.fullmatch(c.strip()) for c in sep_cells
    ):
        return None, f"invalid markdown separator row in '## {section_title}'"
    rows: list[dict[str, str]] = []
    for row_idx, raw_row in enumerate(tbl[2:], start=1):
        cells = _split_md_table_row(raw_row)
        if len(cells) != len(headers):
            return None, (
                f"row {row_idx} under '## {section_title}' has {len(cells)} cell(s), "
                f"expected {len(headers)}"
            )
        rows.append({headers[k]: _clean_md_cell(cells[k]) for k in range(len(headers))})
    return rows, None


def _classify_dpa_status(cell: str) -> str | None:
    """Classify `DPA Status` strictly by leading token anchored at cell start
    (before `[` amendment markers); fail closed on `[... superseded ...]`
    reversals and detect `verification pending` / `pending verification`
    anywhere in an `AUTO` cell (including nested parens, dashes, or brackets)."""
    if re.search(r"\[[^\]]*\bsuperseded\b", cell, re.IGNORECASE):
        return None
    head = cell.split("[", 1)[0].strip()
    if re.match(r"^NOT\s+EXECUTED\b", head, re.IGNORECASE):
        return "not-executed"
    if re.match(r"^PENDING\b", head, re.IGNORECASE):
        return "pending"
    if re.match(r"^SIGNED\b", head, re.IGNORECASE):
        return "signed"
    if re.match(r"^AUTO\b", head, re.IGNORECASE):
        low_cell = cell.lower()
        if "verification pending" in low_cell or "pending verification" in low_cell:
            return "auto-verification-pending"
        return "auto"
    return None


def _vendor_norm_variants(name: str) -> list[str]:
    """Extract base + parenthetical aliases, NFKD-fold diacritics, strip
    punctuation & corporate suffixes for `not-in-dpa-table` dodge detection."""
    raw_variants = [re.sub(r"\([^()]*\)", " ", name)]
    raw_variants.extend(re.findall(r"\(([^()]+)\)", name))
    out: list[str] = []
    for v in raw_variants:
        folded = unicodedata.normalize("NFKD", v)
        folded = "".join(ch for ch in folded if not unicodedata.combining(ch)).lower()
        folded = re.sub(r"\bs\.\s*r\.\s*o\.?", " sro ", folded)
        tokens = [
            t
            for t in re.split(r"[^a-z0-9]+", folded)
            if t and t not in _CORP_SUFFIX_TOKENS
        ]
        norm = " ".join(tokens)
        if norm and norm not in out:
            out.append(norm)
    return out


def _vendor_names_match(candidate: str, table_vendor: str) -> bool:
    cand_vars = _vendor_norm_variants(candidate)
    tbl_vars = _vendor_norm_variants(table_vendor)
    for cv in cand_vars:
        c_col = cv.replace(" ", "")
        c_toks = cv.split()
        for tv in tbl_vars:
            t_col = tv.replace(" ", "")
            t_toks = tv.split()
            if cv == tv:
                return True
            short, long_ = (cv, tv) if len(cv) <= len(tv) else (tv, cv)
            if (
                len(short) >= 3
                and short not in _GENERIC_VENDOR_FIRST_TOKENS
                and re.search(rf"\b{re.escape(short)}\b", long_)
            ):
                return True
            sc, lc = (c_col, t_col) if len(c_col) <= len(t_col) else (t_col, c_col)
            if len(sc) >= 4 and sc not in _GENERIC_VENDOR_FIRST_TOKENS and sc in lc:
                return True
            if (
                c_toks
                and t_toks
                and c_toks[0] == t_toks[0]
                and len(c_toks[0]) >= 5
                and c_toks[0] not in _GENERIC_VENDOR_FIRST_TOKENS
            ):
                return True
    return False


def check_providers(
    ledger: dict, repo_root: Path, today: date, fails: list[str]
) -> None:
    """Guard 2 (#13767 / ADR-343): cross-check `providers[]` against
    `compliance-posture.md` (`## Vendor DPA Status`), `expenses.md`
    (`## Recurring`), and 180-day `retrieved_on` freshness."""
    if "providers" not in ledger:
        return
    providers = ledger["providers"]
    if not providers:
        fails.append(
            "FAIL: providers[] is empty -> remove the empty array only in minimal "
            "fixtures or populate providers[] in scripts/encryption-posture-ledger.json"
        )
        return

    cp_path = _resolve_confined_path("knowledge-base/legal/compliance-posture.md", repo_root)
    exp_path = _resolve_confined_path("knowledge-base/operations/expenses.md", repo_root)

    dpa_by_vendor: dict[str, str] | None = None
    if cp_path is None:
        fails.append(
            "FAIL: providers[] cross-check cannot read compliance-posture.md "
            "(missing or symlinked under repo root) -> restore compliance-posture.md "
            "as a regular file"
        )
    else:
        cp_rows, cp_err = _parse_md_section_table(
            read_text(cp_path), "Vendor DPA Status", ("Vendor", "DPA Status")
        )
        if cp_err is not None or cp_rows is None:
            fails.append(
                f"FAIL: providers[] cross-check could not parse compliance-posture.md "
                f"'## Vendor DPA Status' ({cp_err}) -> fix the Vendor DPA Status table"
            )
        else:
            dpa_by_vendor = {}
            seen_vendors: set[str] = set()
            for r in cp_rows:
                vendor = r["Vendor"]
                if vendor in seen_vendors:
                    fails.append(
                        f"FAIL: compliance-posture.md '## Vendor DPA Status' has "
                        f"duplicate Vendor row '{vendor}' -> deduplicate Vendor rows"
                    )
                    continue
                seen_vendors.add(vendor)
                status_val = _classify_dpa_status(r["DPA Status"])
                if status_val is None:
                    fails.append(
                        f"FAIL: compliance-posture.md '## Vendor DPA Status' row "
                        f"'{vendor}' has unrecognized DPA Status leading token "
                        f"({r['DPA Status']!r}) -> start the cell with SIGNED, AUTO, "
                        "AUTO (... verification pending), PENDING, or NOT EXECUTED"
                    )
                    continue
                dpa_by_vendor[vendor] = status_val

    exp_statuses: dict[str, set[str]] | None = None
    if exp_path is None:
        fails.append(
            "FAIL: providers[] cross-check cannot read expenses.md "
            "(missing or symlinked under repo root) -> restore expenses.md "
            "as a regular file"
        )
    else:
        exp_rows, exp_err = _parse_md_section_table(
            read_text(exp_path), "Recurring", ("Provider", "Status")
        )
        if exp_err is not None or exp_rows is None:
            fails.append(
                f"FAIL: providers[] cross-check could not parse expenses.md "
                f"'## Recurring' ({exp_err}) -> fix the Recurring expenses table"
            )
        else:
            exp_statuses = {}
            for r in exp_rows:
                exp_statuses.setdefault(r["Provider"], set()).add(r["Status"].lower())

    linked_cp_keys: dict[str, str] = {}
    all_cp_keys: set[str] = set()
    for row in providers:
        pname = row["provider"]
        cp_key = row["compliance_posture_key"]
        dpa_status = row["dpa_status"]
        if cp_key != "not-in-dpa-table":
            all_cp_keys.add(cp_key)
        exp_p = row.get("expenses_provider")
        exp_p_matches_pname = bool(
            exp_p and exp_p != "not-in-expenses" and _vendor_names_match(pname, exp_p)
        )
        if exp_p and exp_p != "not-in-expenses" and not exp_p_matches_pname:
            fails.append(
                f"FAIL: provider '{pname}' sets expenses_provider '{exp_p}' which "
                f"does not match provider name '{pname}' -> set expenses_provider to "
                "this provider's own row in expenses.md (or 'not-in-expenses')"
            )
        name_candidates = [pname]
        if exp_p_matches_pname and exp_p not in name_candidates:
            name_candidates.append(exp_p)

        # MUTATION-TARGET: MB-P3 start (Provider DPA parity, cross-vendor laundering & not-in-dpa-table dodge guard)
        if dpa_by_vendor is not None:
            if cp_key == "not-in-dpa-table":
                if dpa_status != "not-in-dpa-table":
                    fails.append(
                        f"FAIL: provider '{pname}' sets compliance_posture_key "
                        f"'not-in-dpa-table' but dpa_status is '{dpa_status}' -> "
                        "set dpa_status to 'not-in-dpa-table' or link the real "
                        "Vendor row in compliance-posture.md"
                    )
                else:
                    matched_vendor = None
                    for cand in name_candidates:
                        for tbl_vendor in dpa_by_vendor:
                            if _vendor_names_match(cand, tbl_vendor):
                                matched_vendor = tbl_vendor
                                break
                        if matched_vendor is not None:
                            break
                    if matched_vendor is not None:
                        fails.append(
                            f"FAIL: provider '{pname}' uses 'not-in-dpa-table' "
                            f"but matches Vendor '{matched_vendor}' in "
                            "compliance-posture.md '## Vendor DPA Status' -> set "
                            f"compliance_posture_key to '{matched_vendor}' and "
                            f"dpa_status to '{dpa_by_vendor[matched_vendor]}' in "
                            "scripts/encryption-posture-ledger.json"
                        )
            else:
                if cp_key in linked_cp_keys:
                    fails.append(
                        f"FAIL: provider '{pname}' reuses compliance_posture_key "
                        f"'{cp_key}' already linked by '{linked_cp_keys[cp_key]}' -> "
                        "link each provider to its own Vendor row in compliance-posture.md"
                    )
                else:
                    linked_cp_keys[cp_key] = pname
                if cp_key not in dpa_by_vendor:
                    fails.append(
                        f"FAIL: provider '{pname}' compliance_posture_key '{cp_key}' "
                        "not found in compliance-posture.md '## Vendor DPA Status' -> "
                        "use the exact Vendor name from compliance-posture.md or "
                        "'not-in-dpa-table' in scripts/encryption-posture-ledger.json"
                    )
                else:
                    if not any(_vendor_names_match(cand, cp_key) for cand in name_candidates):
                        fails.append(
                            f"FAIL: provider '{pname}' links compliance_posture_key "
                            f"'{cp_key}' which does not match vendor name '{pname}' -> "
                            "link the provider's own Vendor row in compliance-posture.md"
                        )
                    if dpa_status != dpa_by_vendor[cp_key]:
                        fails.append(
                            f"FAIL: provider '{pname}' claims dpa_status '{dpa_status}' "
                            f"but compliance-posture.md ('{cp_key}') records "
                            f"'{dpa_by_vendor[cp_key]}' -> update dpa_status in "
                            "scripts/encryption-posture-ledger.json to match compliance-posture.md"
                        )
        # MUTATION-TARGET: MB-P3 end

        # MUTATION-TARGET: MB-P4 start (Tier-1 expenses.md Recurring parity & not-in-expenses dodge guard)
        if exp_statuses is not None and row["tier"] == "tier-1":
            exp_key = row.get("expenses_provider") or pname
            if exp_key == "not-in-expenses":
                exp_cands = [pname]
                if cp_key != "not-in-dpa-table" and cp_key not in exp_cands:
                    exp_cands.append(cp_key)
                matched_exp = None
                for cand in exp_cands:
                    for tbl_exp in exp_statuses:
                        if _vendor_names_match(cand, tbl_exp):
                            matched_exp = tbl_exp
                            break
                    if matched_exp is not None:
                        break
                if matched_exp is not None:
                    fails.append(
                        f"FAIL: tier-1 provider '{pname}' uses 'not-in-expenses' "
                        f"but matches Provider '{matched_exp}' in expenses.md "
                        "'## Recurring' -> set expenses_provider to "
                        f"'{matched_exp}' (or omit when equal to provider) in "
                        "scripts/encryption-posture-ledger.json"
                    )
            else:
                statuses = exp_statuses.get(exp_key)
                if not statuses:
                    fails.append(
                        f"FAIL: tier-1 provider '{pname}' (expenses key '{exp_key}') "
                        "is missing from expenses.md '## Recurring' -> add the "
                        "provider to expenses.md, set expenses_provider (or "
                        "'not-in-expenses' if genuinely zero-cost) in "
                        "scripts/encryption-posture-ledger.json"
                    )
                elif not any(s in _EXPENSES_ACTIVE_STATUSES for s in statuses):
                    fails.append(
                        f"FAIL: tier-1 provider '{pname}' (expenses key '{exp_key}') "
                        f"has no active status in expenses.md ({sorted(statuses)}; "
                        f"expected one of {sorted(_EXPENSES_ACTIVE_STATUSES)}) -> "
                        "reactivate the row in expenses.md or remove/downgrade the "
                        "provider row in scripts/encryption-posture-ledger.json"
                    )
        # MUTATION-TARGET: MB-P4 end

        # MUTATION-TARGET: MB-P4b start (providers[].retrieved_on freshness & future-date rejection)
        ti = row.get("tracking_issue")
        remedy = (
            f"re-verify provider DPA and PQC posture (tracking {ti}) and update retrieved_on "
            "in scripts/encryption-posture-ledger.json"
            if ti
            else "re-verify provider DPA and PQC posture and update retrieved_on "
            "in scripts/encryption-posture-ledger.json"
        )
        check_retrieved_on_age(
            f"provider '{pname}'",
            row["retrieved_on"],
            today,
            PROVIDER_STALE_DAYS,
            fails,
            warn_days=EXPIRY_WARN_DAYS,
            remediation=remedy,
        )
        # MUTATION-TARGET: MB-P4b end

    # MUTATION-TARGET: MB-P3b start (reverse completeness: every open DPA in compliance-posture.md must appear in providers[])
    if dpa_by_vendor is not None:
        for tbl_vendor, tbl_status in dpa_by_vendor.items():
            if tbl_status in _OPEN_DPA_STATUSES and tbl_vendor not in all_cp_keys:
                fails.append(
                    f"FAIL: compliance-posture.md open DPA vendor '{tbl_vendor}' "
                    f"({tbl_status}) is omitted from providers[] -> add a providers[] "
                    f"row linking '{tbl_vendor}' in scripts/encryption-posture-ledger.json"
                )
    # MUTATION-TARGET: MB-P3b end


def check_asymmetric_primitives(
    ledger: dict,
    repo_root: Path,
    cited_line_spans: dict[str, set[tuple[int, int]]],
    fails: list[str],
    *,
    cache: dict | None = None,
) -> None:
    """Validate optional `asymmetric_primitives[]` rows: `does_not_defend`,
    `disclosed_as` resolution + Guard 1 anti-overclaim, and Guard 3 `enforced_at`."""
    if "asymmetric_primitives" not in ledger:
        return
    prims = ledger["asymmetric_primitives"]
    if not prims:
        fails.append(
            "FAIL: asymmetric_primitives[] is empty -> populate asymmetric_primitives[] "
            "in scripts/encryption-posture-ledger.json"
        )
        return
    for row in prims:
        label = f"asymmetric_primitive {row['primitive']}"
        does_not_defend_check(label, row.get("does_not_defend", ""), fails)
        disclosed = row.get("disclosed_as")
        cited_lines: list[str] = []
        check_disclosed_as_resolves(
            label,
            disclosed,
            repo_root,
            fails,
            cache=cache,
            cited_lines=cited_lines,
            cited_line_spans=cited_line_spans,
        )
        pqc_status = row["pqc_status"]
        pqc_tier = "full-pqc" if pqc_status in {"hybrid-pqc", "pqc-only"} else "unverified"
        check_pqc_overclaim(
            label,
            pqc_tier,
            f"asymmetric_primitives pqc_status={pqc_status!r}",
            cited_lines,
            disclosed,
            fails,
        )
        check_enforced_at_paths(label, row["enforced_at"], repo_root, fails)


def check_disclosed_as_not_encrypted(
    store: str, regions: list[str], disclosed, fails: list[str]
) -> None:
    """R5: a plaintext-exception row whose disclosed_as citation resolves to
    text asserting encryption is exactly the `#6588` join gap. `regions` comes
    from check_disclosed_as_resolves() (every occurrence, canonical AND mirror),
    which already reported an unresolvable citation once."""
    # MUTATION-TARGET: MB-11 start
    if any(re.search(r"LUKS|encrypt", r, re.IGNORECASE) for r in regions):
        fails.append(
            f"FAIL: {store} disclosed_as {disclosed} asserts encryption while "
            "mechanism is plaintext-exception -> correct the disclosure to "
            "match reality or fix the mechanism"
        )
    # MUTATION-TARGET: MB-11 end


def check_at_rest(
    row: dict,
    today: date,
    repo_root: Path,
    fails: list[str],
    cache: dict | None = None,
    cited_line_spans: dict[str, set[tuple[int, int]]] | None = None,
) -> None:
    store = row["store"]
    ar = row["at_rest"]
    mech = ar["mechanism"]
    does_not_defend_check(f"{store} at_rest", ar.get("does_not_defend", ""), fails)
    cited_lines: list[str] = []
    regions: list[str] = []
    regions = check_disclosed_as_resolves(store, ar.get("disclosed_as"), repo_root, fails, cache=cache, cited_lines=cited_lines, cited_line_spans=cited_line_spans)
    pqc_status = ar.get("pqc_status")
    if pqc_status == "hybrid-pqc":
        pqc_tier = "full-pqc"
    elif pqc_status == "symmetric-256-grover-safe":
        pqc_tier = "grover-symmetric"
    else:
        pqc_tier = "unverified"
    check_pqc_overclaim(
        store,
        pqc_tier,
        f"at_rest pqc_status={pqc_status!r}",
        cited_lines,
        ar.get("disclosed_as"),
        fails,
    )
    if mech == "plaintext-exception" and pqc_status is not None and pqc_status != "plaintext-exception":
        fails.append(
            f"FAIL: {store} at_rest.mechanism is 'plaintext-exception' but pqc_status "
            f"is {pqc_status!r} -> set pqc_status to 'plaintext-exception'"
        )
    if pqc_status == "plaintext-exception" and mech != "plaintext-exception":
        fails.append(
            f"FAIL: {store} at_rest.pqc_status is 'plaintext-exception' but mechanism "
            f"is {mech!r} -> set mechanism to 'plaintext-exception' or fix pqc_status"
        )
    if (
        mech == "plaintext-exception"
        or pqc_status in {"plaintext-exception", "unverified", "classical-only"}
    ) and "symmetric_key_bits" in ar:
        fails.append(
            f"FAIL: {store} ({pqc_status or mech}) row must not carry symmetric_key_bits "
            "-> omit symmetric_key_bits on plaintext-exception/unverified/classical-only rows"
        )
    if pqc_status in {"symmetric-256-grover-safe", "hybrid-pqc"}:
        bits = ar.get("symmetric_key_bits")
        if not isinstance(bits, int) or isinstance(bits, bool) or bits < 256:
            fails.append(
                f"FAIL: {store} at_rest.pqc_status {pqc_status!r} requires "
                f"symmetric_key_bits >= 256 (got {bits!r}) -> set symmetric_key_bits to 256 "
                "or downgrade pqc_status to 'unverified'"
            )
        if pqc_status == "hybrid-pqc":
            ev = ar.get("evidence")
            if mech == "luks" or not isinstance(ev, str) or len(ev.strip()) < MIN_ANCHOR_LEN:
                fails.append(
                    f"FAIL: {store} at_rest.pqc_status 'hybrid-pqc' requires verified "
                    f"non-luks evidence (>= {MIN_ANCHOR_LEN} chars) -> provide verified "
                    "hybrid-pqc evidence or downgrade pqc_status"
                )
    if mech != "plaintext-exception" and "exception" in ar:
        fails.append(
            f"FAIL: {store} carries an exception block but needs none (mechanism {mech}) "
            "-> if the store really is plaintext, set mechanism: plaintext-exception and "
            "keep the exception; otherwise remove it and record any residual in "
            "does_not_defend"
        )
    if mech == "luks":
        return  # resolved separately by check_luks_row()
    if mech.startswith("provider-managed:"):
        check_provider_managed(store, ar, today, fails)
        return
    if mech == "plaintext-exception":
        check_exception_block(store, ar, today, fails)
        check_disclosed_as_not_encrypted(store, regions, ar.get("disclosed_as"), fails)
        return
    if mech.startswith("app-layer-envelope:"):
        check_app_layer_envelope(store, ar, repo_root, cache if cache is not None else {}, fails)
        return
    fails.append(
        f"FAIL: {store} at_rest.mechanism '{mech}' is not a recognized "
        "mechanism -> use luks | provider-managed:<attestation> | "
        "app-layer-envelope:<scheme> | plaintext-exception"
    )


def check_connection(
    conn: dict,
    today: date,
    repo_root: Path,
    fails: list[str],
    cited_line_spans: dict[str, set[tuple[int, int]]] | None = None,
    cache: dict | None = None,
) -> None:
    label = conn["connection"]
    it = conn["in_transit"]
    does_not_defend_check(f"{label} in_transit", it.get("does_not_defend", ""), fails)
    check_enforced_at_paths(label, conn.get("enforced_at", ""), repo_root, fails)
    # disclosed_as is optional on a connection: an ABSENT key claims nothing, but a
    # present one (even "" or null) is checked like any other.
    regions = []
    if "disclosed_as" in it:
        cited_lines: list[str] = []
        regions = check_disclosed_as_resolves(
            label,
            it["disclosed_as"],
            repo_root,
            fails,
            cache=cache,
            cited_lines=cited_lines,
            cited_line_spans=cited_line_spans,
        )
        pqc_kex = it.get("pqc_kex")
        pqc_tier = "full-pqc" if pqc_kex in {"hybrid-mlkem", "hybrid-sntrup"} else "unverified"
        check_pqc_overclaim(
            label,
            pqc_tier,
            f"in_transit pqc_kex={pqc_kex!r}",
            cited_lines,
            it["disclosed_as"],
            fails,
        )
    if it.get("cert_verification") != "off" and "exception" in it:
        fails.append(
            f"FAIL: {label} in_transit carries an exception block but needs none "
            f"(cert_verification {it.get('cert_verification')}) -> if verification really "
            "is off, set cert_verification: off and keep the exception; otherwise remove "
            "it and record any residual in does_not_defend"
        )
    if it.get("cert_verification") == "off":
        check_exception_block(f"{label} in_transit", it, today, fails)
        if any(re.search(r"LUKS|encrypt|TLS|verifi", r, re.IGNORECASE) for r in regions):
            fails.append(
                f"FAIL: {label} disclosed_as {it.get('disclosed_as')} asserts secure "
                "transport while cert_verification is off -> correct the "
                "disclosure to match reality or fix cert_verification"
            )
    # MUTATION-TARGET: MB-P2 start (owned classical-exception vs vendor-blocked pqc_exception polarity & inverse n/a consistency)
    pqc_kex = it.get("pqc_kex")
    min_tls = it.get("min_tls_version")
    cert_v = it.get("cert_verification")
    has_pqc_exc = "pqc_exception" in it
    if pqc_kex == "classical-exception":
        check_exception_block(f"{label} in_transit", it, today, fails, key="pqc_exception")
    elif has_pqc_exc:
        fails.append(
            f"FAIL: {label} in_transit carries a pqc_exception block while pqc_kex is "
            f"{pqc_kex!r} (only owned classical-exception rows may carry pqc_exception; "
            "vendor-blocked rows must never carry a 90-day merge-freeze clock) -> "
            "remove pqc_exception"
        )
    if pqc_kex == "n/a-plaintext-exception" and cert_v != "off":
        fails.append(
            f"FAIL: {label} in_transit sets pqc_kex 'n/a-plaintext-exception' while "
            f"cert_verification is {cert_v!r} -> use 'n/a-plaintext-exception' only when "
            "cert_verification is 'off'"
        )
    if cert_v == "off" and pqc_kex is not None and pqc_kex != "n/a-plaintext-exception":
        fails.append(
            f"FAIL: {label} in_transit has cert_verification 'off' but pqc_kex is "
            f"{pqc_kex!r} -> set pqc_kex to 'n/a-plaintext-exception'"
        )
    if min_tls == "none" and cert_v != "off":
        fails.append(
            f"FAIL: {label} in_transit sets min_tls_version 'none' while cert_verification "
            f"is {cert_v!r} -> set min_tls_version to 1.2|1.3|ssh-2 or cert_verification 'off'"
        )
    if pqc_kex == "hybrid-mlkem" and min_tls not in {"1.3", "ssh-2"}:
        fails.append(
            f"FAIL: {label} in_transit sets pqc_kex 'hybrid-mlkem' with min_tls_version "
            f"{min_tls!r} -> hybrid-mlkem requires min_tls_version '1.3' or 'ssh-2'"
        )
    if pqc_kex == "hybrid-sntrup" and min_tls != "ssh-2":
        fails.append(
            f"FAIL: {label} in_transit sets pqc_kex 'hybrid-sntrup' with min_tls_version "
            f"{min_tls!r} -> hybrid-sntrup requires min_tls_version 'ssh-2'"
        )
    if pqc_kex in {"vendor-blocked", "hybrid-mlkem", "hybrid-sntrup"}:
        pqc_ev = it.get("pqc_evidence")
        if not isinstance(pqc_ev, str) or len(pqc_ev.strip()) < MIN_ANCHOR_LEN:
            fails.append(
                f"FAIL: {label} in_transit with pqc_kex {pqc_kex!r} requires "
                f"pqc_evidence (>= {MIN_ANCHOR_LEN} chars) -> add pqc_evidence"
            )
    # MUTATION-TARGET: MB-P2 end


def check_pqc_completeness(ledger: dict, fails: list[str]) -> None:
    """All-or-nothing PQC metadata completeness: once any store sets `pqc_status`
    (or any connection sets `pqc_kex`), every sibling row in that array must set
    it too — preventing silent evasion of a 90-day `pqc_exception` clock by
    deleting `pqc_kex` from a single row while keeping minimal legacy fixtures
    backwards-compatible."""
    stores = ledger.get("stores") or []
    if any("pqc_status" in s.get("at_rest", {}) for s in stores):
        for s in stores:
            if "pqc_status" not in s["at_rest"]:
                fails.append(
                    f"FAIL: {s['store']} at_rest omits pqc_status while sibling stores "
                    "populate PQC metadata -> set at_rest.pqc_status on every store"
                )
    conns = ledger.get("connections") or []
    if any("pqc_kex" in c.get("in_transit", {}) for c in conns):
        for c in conns:
            if "pqc_kex" not in c["in_transit"]:
                fails.append(
                    f"FAIL: {c['connection']} in_transit omits pqc_kex while sibling "
                    "connections populate PQC metadata -> set in_transit.pqc_kex on "
                    "every connection"
                )


# --- Hand-rolled schema validation (no jsonschema dependency) ---------------

REQUIRED_TOP = (
    "schema_version",
    "store_classes",
    "non_store_types",
    "non_iac_stores",
    "stores",
    "connections",
)

# Optional top-level keys (additive; do NOT bump schema_version). #6902/ADR-141:
# live_coverage_floor is a self-declared integer arming the live-coverage floor
# (see check_live_coverage_floor). Absent => 0 => floor inactive.
# #13767/ADR-343: asymmetric_primitives and providers extend the ledger additively.
OPTIONAL_TOP = ("live_coverage_floor", "asymmetric_primitives", "providers")

AT_REST_ALLOWED_KEYS = frozenset(
    {
        "mechanism",
        "evidence",
        "attestation_url",
        "retrieved_on",
        "defends_against",
        "does_not_defend",
        "disclosed_as",
        "live_verification",
        "exception",
        "symmetric_key_bits",
        "pqc_status",
    }
)
IN_TRANSIT_ALLOWED_KEYS = frozenset(
    {
        "tls",
        "cert_verification",
        "does_not_defend",
        "disclosed_as",
        "exception",
        "min_tls_version",
        "pqc_kex",
        "pqc_evidence",
        "pqc_exception",
    }
)
ASYM_REQUIRED_KEYS = (
    "primitive",
    "class",
    "algorithm",
    "pqc_status",
    "enforced_at",
    "does_not_defend",
    "disclosed_as",
)
ASYM_ALLOWED_KEYS = frozenset(ASYM_REQUIRED_KEYS) | {"tracking_issue", "notes"}
PROVIDER_REQUIRED_KEYS = (
    "provider",
    "tier",
    "compliance_posture_key",
    "dpa_status",
    "retrieved_on",
)
PROVIDER_ALLOWED_KEYS = frozenset(PROVIDER_REQUIRED_KEYS) | {
    "expenses_provider",
    "tracking_issue",
    "notes",
}


KEY_CHAIN_FIELDS = ("consumer", "token", "secret", "password")


EXCEPTION_ALLOWED_KEYS = frozenset(
    {"justification", "tracking_issue", "reevaluate_when", "expires_on"}
)
STORE_ALLOWED_KEYS = frozenset(
    {"store", "kind", "at_rest", "device_binding", "bind_mounted_onto", "records"}
)
CONNECTION_ALLOWED_KEYS = frozenset({"connection", "enforced_at", "in_transit"})
STORE_CLASS_ALLOWED_KEYS = frozenset({"kind", "mechanisms"})


def _validate_exception(exc: dict, prefix: str, key: str = "exception") -> list[str]:
    # Deliberately shallow on required-ness: only object type and unexpected keys
    # (additionalProperties: false — e.g. blocking re-introduction of deleted
    # `accepted_by`) are schema concerns here. Required-ness and values
    # (justification/tracking_issue/reevaluate_when/expires_on) stay in
    # check_exception_block() so MB-4 remains independently killable.
    if not isinstance(exc, dict):
        return [f"{prefix}.{key} must be an object"]
    return [
        f"{prefix}.{key} has unexpected key '{f}'"
        for f in sorted(set(exc) - EXCEPTION_ALLOWED_KEYS)
    ]


def _validate_store(s: dict, i: int) -> list[str]:
    errs = []
    prefix = f"stores[{i}]"
    if not isinstance(s, dict):
        return [f"{prefix} must be an object"]
    for f in ("store", "kind", "at_rest"):
        if f not in s:
            errs.append(f"{prefix} missing '{f}'")
    for f in sorted(set(s) - STORE_ALLOWED_KEYS):
        errs.append(f"{prefix} has unexpected key '{f}'")
    if "kind" in s and s["kind"] not in STORE_KIND_ENUM:
        errs.append(f"{prefix}.kind invalid: {s.get('kind')!r}")
    # #8624: `records` is the optional register-citation field the JSON schema
    # declares on the store object. The hand-rolled validator does not enforce
    # store-level additionalProperties, so without this arm a malformed
    # `records` would pass the sweep silently; a non-list or a placeholder
    # string fails here instead.
    if "records" in s:
        recs = s["records"]
        if not isinstance(recs, list) or any(
            not isinstance(r, str) or len(r) < 8 for r in recs
        ):
            errs.append(
                f"{prefix}.records must be a list of citation strings (>=8 chars each)"
            )
    if "at_rest" in s and isinstance(s["at_rest"], dict):
        ar = s["at_rest"]
        for f in ("mechanism", "defends_against", "does_not_defend", "disclosed_as", "live_verification"):
            if f not in ar:
                errs.append(f"{prefix}.at_rest missing '{f}'")
        for f in sorted(set(ar) - AT_REST_ALLOWED_KEYS):
            errs.append(f"{prefix}.at_rest has unexpected key '{f}'")
        if "live_verification" in ar and not LIVE_VERIFICATION_RE.fullmatch(
            ar.get("live_verification") or ""
        ):
            errs.append(
                f"{prefix}.at_rest.live_verification must match "
                "^(available|unavailable:.+)$"
            )
        if "retrieved_on" in ar and not iso_date(ar.get("retrieved_on")):
            errs.append(f"{prefix}.at_rest.retrieved_on must be YYYY-MM-DD")
        if "symmetric_key_bits" in ar:
            bits = ar["symmetric_key_bits"]
            if not isinstance(bits, int) or isinstance(bits, bool) or bits < 128:
                errs.append(f"{prefix}.at_rest.symmetric_key_bits must be an integer >= 128")
        if "pqc_status" in ar and ar["pqc_status"] not in AT_REST_PQC_STATUS_VALUES:
            errs.append(f"{prefix}.at_rest.pqc_status invalid: {ar.get('pqc_status')!r}")
        if "exception" in ar:
            errs.extend(_validate_exception(ar["exception"], f"{prefix}.at_rest"))
    elif "at_rest" in s:
        errs.append(f"{prefix}.at_rest must be an object")
    if "device_binding" in s:
        db = s["device_binding"]
        if not isinstance(db, dict):
            errs.append(f"{prefix}.device_binding must be an object")
        else:
            for f in ("volume", "attachment", "mapper"):
                if f not in db:
                    errs.append(f"{prefix}.device_binding missing '{f}'")
                elif not (isinstance(db[f], str) and db[f]):
                    errs.append(f"{prefix}.device_binding.{f} must be a non-empty string")
            for f in sorted(set(db) - {"volume", "attachment", "mapper", "apparatus", "key_chain"}):
                errs.append(f"{prefix}.device_binding has unexpected key '{f}'")
            mech = (s.get("at_rest") or {}).get("mechanism") if isinstance(s.get("at_rest"), dict) else None
            if mech != "luks" and ("apparatus" in db or "key_chain" in db):
                errs.append(
                    f"{prefix}.device_binding.apparatus and key_chain apply to a mechanism:luks row only"
                )
            if "apparatus" in db and not (
                isinstance(db["apparatus"], str) and db["apparatus"].strip()
            ):
                errs.append(f"{prefix}.device_binding.apparatus must be a non-empty string")
            if "key_chain" in db:
                kc = db["key_chain"]
                if not isinstance(kc, dict):
                    errs.append(f"{prefix}.device_binding.key_chain must be an object")
                else:
                    for f in KEY_CHAIN_FIELDS:
                        if not (isinstance(kc.get(f), str) and kc.get(f)):
                            errs.append(
                                f"{prefix}.device_binding.key_chain.{f} must be a non-empty string"
                            )
                    pw_ref = kc.get(KEY_CHAIN_FIELDS[3])  # a resource address, never a credential value
                    if isinstance(pw_ref, str) and not pw_ref.startswith("random_password."):
                        errs.append(
                            f"{prefix}.device_binding.key_chain.password must name a random_password"
                        )
                    for f in sorted(set(kc) - set(KEY_CHAIN_FIELDS)):
                        errs.append(f"{prefix}.device_binding.key_chain has unexpected key '{f}'")
    if "device_binding" in s and "bind_mounted_onto" in s:
        errs.append(
            f"{prefix} cannot carry both 'device_binding' and 'bind_mounted_onto' (mutually exclusive)"
        )
    if "bind_mounted_onto" in s:
        mech = (s.get("at_rest") or {}).get("mechanism") if isinstance(s.get("at_rest"), dict) else None
        if mech != "luks":
            errs.append(f"{prefix}.bind_mounted_onto applies to a mechanism:luks row only")
        bmo = s["bind_mounted_onto"]
        if not isinstance(bmo, dict):
            errs.append(f"{prefix}.bind_mounted_onto must be an object")
        else:
            bmo_req = ("mapper", "stores", "mount_points", "enforced_by")
            for f in bmo_req:
                if f not in bmo:
                    errs.append(f"{prefix}.bind_mounted_onto missing '{f}'")
            for f in sorted(set(bmo) - set(bmo_req)):
                errs.append(f"{prefix}.bind_mounted_onto has unexpected key '{f}'")
            if "mapper" in bmo and not (isinstance(bmo["mapper"], str) and bmo["mapper"].strip()):
                errs.append(f"{prefix}.bind_mounted_onto.mapper must be a non-empty string")
            if "stores" in bmo:
                st = bmo["stores"]
                if not isinstance(st, list) or not st:
                    errs.append(f"{prefix}.bind_mounted_onto.stores must be a non-empty list")
                elif any(not (isinstance(x, str) and x) for x in st):
                    errs.append(f"{prefix}.bind_mounted_onto.stores entries must be non-empty strings")
                elif len(set(st)) != len(st):
                    errs.append(f"{prefix}.bind_mounted_onto.stores must not contain duplicates")
            if "mount_points" in bmo:
                mps = bmo["mount_points"]
                if not isinstance(mps, list) or not mps:
                    errs.append(f"{prefix}.bind_mounted_onto.mount_points must be a non-empty list")
                else:
                    mp_req = ("file", "container_paths", "min_occurrences")
                    for j, mp in enumerate(mps):
                        mp_pfx = f"{prefix}.bind_mounted_onto.mount_points[{j}]"
                        if not isinstance(mp, dict):
                            errs.append(f"{mp_pfx} must be an object")
                            continue
                        for f in mp_req:
                            if f not in mp:
                                errs.append(f"{mp_pfx} missing '{f}'")
                        for f in sorted(set(mp) - set(mp_req)):
                            errs.append(f"{mp_pfx} has unexpected key '{f}'")
                        if "file" in mp and not (isinstance(mp["file"], str) and mp["file"]):
                            errs.append(f"{mp_pfx}.file must be a non-empty string")
                        if "container_paths" in mp:
                            cps = mp["container_paths"]
                            if not isinstance(cps, list) or not cps:
                                errs.append(f"{mp_pfx}.container_paths must be a non-empty list")
                            elif any(
                                not isinstance(cp, str)
                                or not cp.startswith("/")
                                or len(cp) < 2
                                or "\n" in cp
                                for cp in cps
                            ):
                                errs.append(
                                    f"{mp_pfx}.container_paths entries must be absolute paths matching '^/.+'"
                                )
                            elif len(set(cps)) != len(cps):
                                errs.append(f"{mp_pfx}.container_paths must not contain duplicates")
                        if "min_occurrences" in mp:
                            mo = mp["min_occurrences"]
                            if not isinstance(mo, int) or isinstance(mo, bool) or mo < 1:
                                errs.append(f"{mp_pfx}.min_occurrences must be an integer >= 1")
            if "enforced_by" in bmo:
                ebs = bmo["enforced_by"]
                if not isinstance(ebs, list) or not ebs:
                    errs.append(f"{prefix}.bind_mounted_onto.enforced_by must be a non-empty list")
                else:
                    eb_req = ("file", "anchors")
                    for j, eb in enumerate(ebs):
                        eb_pfx = f"{prefix}.bind_mounted_onto.enforced_by[{j}]"
                        if not isinstance(eb, dict):
                            errs.append(f"{eb_pfx} must be an object")
                            continue
                        for f in eb_req:
                            if f not in eb:
                                errs.append(f"{eb_pfx} missing '{f}'")
                        for f in sorted(set(eb) - set(eb_req)):
                            errs.append(f"{eb_pfx} has unexpected key '{f}'")
                        if "file" in eb and not (isinstance(eb["file"], str) and eb["file"]):
                            errs.append(f"{eb_pfx}.file must be a non-empty string")
                        if "anchors" in eb:
                            ancs = eb["anchors"]
                            if not isinstance(ancs, list) or not ancs:
                                errs.append(f"{eb_pfx}.anchors must be a non-empty list")
                            elif any(
                                not isinstance(a, str)
                                or len(a.strip()) < MIN_ANCHOR_LEN
                                or "\n" in a
                                for a in ancs
                            ):
                                errs.append(
                                    f"{eb_pfx}.anchors entries must be single-line strings (>= {MIN_ANCHOR_LEN} chars)"
                                )
                            elif len(set(ancs)) != len(ancs):
                                errs.append(f"{eb_pfx}.anchors must not contain duplicates")
    return errs


def _validate_connection(c: dict, i: int) -> list[str]:
    errs = []
    prefix = f"connections[{i}]"
    if not isinstance(c, dict):
        return [f"{prefix} must be an object"]
    for f in ("connection", "enforced_at", "in_transit"):
        if f not in c:
            errs.append(f"{prefix} missing '{f}'")
    for f in sorted(set(c) - CONNECTION_ALLOWED_KEYS):
        errs.append(f"{prefix} has unexpected key '{f}'")
    if "enforced_at" in c and not isinstance(c["enforced_at"], str):
        errs.append(f"{prefix}.enforced_at must be a string")
    if "in_transit" in c and isinstance(c["in_transit"], dict):
        it = c["in_transit"]
        for f in ("tls", "cert_verification", "does_not_defend"):
            if f not in it:
                errs.append(f"{prefix}.in_transit missing '{f}'")
        for f in sorted(set(it) - IN_TRANSIT_ALLOWED_KEYS):
            errs.append(f"{prefix}.in_transit has unexpected key '{f}'")
        if "cert_verification" in it and it["cert_verification"] not in CERT_VERIFICATION_VALUES:
            errs.append(f"{prefix}.in_transit.cert_verification must be on|off")
        if "min_tls_version" in it and it["min_tls_version"] not in MIN_TLS_VERSION_VALUES:
            errs.append(
                f"{prefix}.in_transit.min_tls_version invalid: {it.get('min_tls_version')!r}"
            )
        if "pqc_kex" in it and it["pqc_kex"] not in PQC_KEX_VALUES:
            errs.append(f"{prefix}.in_transit.pqc_kex invalid: {it.get('pqc_kex')!r}")
        if "pqc_evidence" in it:
            pe = it["pqc_evidence"]
            if not isinstance(pe, str) or len(pe) < MIN_ANCHOR_LEN:
                errs.append(
                    f"{prefix}.in_transit.pqc_evidence must be a string (>= {MIN_ANCHOR_LEN} chars)"
                )
        if "exception" in it:
            errs.extend(_validate_exception(it["exception"], f"{prefix}.in_transit"))
        if "pqc_exception" in it:
            errs.extend(
                _validate_exception(it["pqc_exception"], f"{prefix}.in_transit", key="pqc_exception")
            )
    elif "in_transit" in c:
        errs.append(f"{prefix}.in_transit must be an object")
    return errs


def _validate_asymmetric_primitive(p: dict, i: int) -> list[str]:
    errs: list[str] = []
    prefix = f"asymmetric_primitives[{i}]"
    if not isinstance(p, dict):
        return [f"{prefix} must be an object"]
    for f in ASYM_REQUIRED_KEYS:
        if f not in p:
            errs.append(f"{prefix} missing '{f}'")
    for f in sorted(set(p) - ASYM_ALLOWED_KEYS):
        errs.append(f"{prefix} has unexpected key '{f}'")
    for f in ("primitive", "algorithm", "enforced_at", "disclosed_as"):
        if f in p and not (isinstance(p[f], str) and p[f].strip()):
            errs.append(f"{prefix}.{f} must be a non-empty string")
    if "class" in p and p["class"] not in ASYM_CLASS_VALUES:
        errs.append(f"{prefix}.class invalid: {p.get('class')!r}")
    if "pqc_status" in p and p["pqc_status"] not in ASYM_PQC_STATUS_VALUES:
        errs.append(f"{prefix}.pqc_status invalid: {p.get('pqc_status')!r}")
    if "does_not_defend" in p and not (
        isinstance(p["does_not_defend"], str) and len(p["does_not_defend"]) >= MIN_ANCHOR_LEN
    ):
        errs.append(f"{prefix}.does_not_defend must be a string (>= {MIN_ANCHOR_LEN} chars)")
    if "tracking_issue" in p and not (
        isinstance(p["tracking_issue"], str) and TRACKING_ISSUE_RE.fullmatch(p["tracking_issue"])
    ):
        errs.append(f"{prefix}.tracking_issue must match ^#[0-9]+$")
    if "notes" in p and not (isinstance(p["notes"], str) and p["notes"].strip()):
        errs.append(f"{prefix}.notes must be a non-empty string")
    return errs


def _validate_provider(p: dict, i: int) -> list[str]:
    errs: list[str] = []
    prefix = f"providers[{i}]"
    if not isinstance(p, dict):
        return [f"{prefix} must be an object"]
    for f in PROVIDER_REQUIRED_KEYS:
        if f not in p:
            errs.append(f"{prefix} missing '{f}'")
    for f in sorted(set(p) - PROVIDER_ALLOWED_KEYS):
        errs.append(f"{prefix} has unexpected key '{f}'")
    for f in ("provider", "compliance_posture_key"):
        if f in p and not (isinstance(p[f], str) and p[f].strip()):
            errs.append(f"{prefix}.{f} must be a non-empty string")
    if "tier" in p and p["tier"] not in PROVIDER_TIER_VALUES:
        errs.append(f"{prefix}.tier invalid: {p.get('tier')!r}")
    if "dpa_status" in p and p["dpa_status"] not in PROVIDER_DPA_STATUS_VALUES:
        errs.append(f"{prefix}.dpa_status invalid: {p.get('dpa_status')!r}")
    if "retrieved_on" in p and not iso_date(p.get("retrieved_on")):
        errs.append(f"{prefix}.retrieved_on must be a real YYYY-MM-DD date")
    if "expenses_provider" in p and not (
        isinstance(p["expenses_provider"], str) and p["expenses_provider"].strip()
    ):
        errs.append(f"{prefix}.expenses_provider must be a non-empty string")
    if "tracking_issue" in p and not (
        isinstance(p["tracking_issue"], str) and TRACKING_ISSUE_RE.fullmatch(p["tracking_issue"])
    ):
        errs.append(f"{prefix}.tracking_issue must match ^#[0-9]+$")
    if "notes" in p and not (isinstance(p["notes"], str) and p["notes"].strip()):
        errs.append(f"{prefix}.notes must be a non-empty string")
    return errs


def validate_ledger(ledger) -> list[str]:
    if not isinstance(ledger, dict):
        return ["ledger root must be an object"]
    extra = set(ledger.keys()) - set(REQUIRED_TOP) - set(OPTIONAL_TOP)
    errs: list[str] = []
    if extra:
        errs.append(f"unexpected top-level keys: {sorted(extra)}")
    for k in REQUIRED_TOP:
        if k not in ledger:
            errs.append(f"missing required top-level key '{k}'")
    if errs:
        return errs  # can't safely walk further

    sv = ledger.get("schema_version")
    if isinstance(sv, bool) or sv != 1:
        errs.append("schema_version must be 1")

    if "live_coverage_floor" in ledger:
        lcf = ledger["live_coverage_floor"]
        # bool is an int subclass; reject it explicitly so `true` is not read as 1.
        if not isinstance(lcf, int) or isinstance(lcf, bool) or lcf < 0:
            errs.append("live_coverage_floor must be a non-negative integer")

    if not isinstance(ledger["store_classes"], dict):
        errs.append("store_classes must be an object")
    else:
        for t, v in ledger["store_classes"].items():
            if not isinstance(v, dict) or "kind" not in v or "mechanisms" not in v:
                errs.append(f"store_classes.{t} missing kind/mechanisms")
                continue
            for f in sorted(set(v) - STORE_CLASS_ALLOWED_KEYS):
                errs.append(f"store_classes.{t} has unexpected key '{f}'")
            if v["kind"] not in STORE_CLASS_KIND_ENUM:
                errs.append(f"store_classes.{t}.kind invalid: {v['kind']!r}")
            if (
                not isinstance(v["mechanisms"], list)
                or not v["mechanisms"]
                or any(not isinstance(m, str) or not m for m in v["mechanisms"])
            ):
                errs.append(
                    f"store_classes.{t}.mechanisms must be a non-empty list of strings"
                )

    if not isinstance(ledger["non_store_types"], list):
        errs.append("non_store_types must be a list")
    if not isinstance(ledger["non_iac_stores"], list):
        errs.append("non_iac_stores must be a list")

    if not isinstance(ledger["stores"], list):
        errs.append("stores must be a list")
    else:
        for i, s in enumerate(ledger["stores"]):
            errs.extend(_validate_store(s, i))

    if not isinstance(ledger["connections"], list):
        errs.append("connections must be a list")
    else:
        for i, c in enumerate(ledger["connections"]):
            errs.extend(_validate_connection(c, i))

    if "asymmetric_primitives" in ledger:
        if not isinstance(ledger["asymmetric_primitives"], list):
            errs.append("asymmetric_primitives must be a list")
        else:
            seen_prims: set[str] = set()
            for i, p in enumerate(ledger["asymmetric_primitives"]):
                errs.extend(_validate_asymmetric_primitive(p, i))
                if isinstance(p, dict) and isinstance(p.get("primitive"), str) and p["primitive"]:
                    if p["primitive"] in seen_prims:
                        errs.append(
                            f"asymmetric_primitives[{i}].primitive duplicate '{p['primitive']}'"
                        )
                    seen_prims.add(p["primitive"])

    if "providers" in ledger:
        if not isinstance(ledger["providers"], list):
            errs.append("providers must be a list")
        else:
            seen_provs: set[str] = set()
            for i, p in enumerate(ledger["providers"]):
                errs.extend(_validate_provider(p, i))
                if isinstance(p, dict) and isinstance(p.get("provider"), str) and p["provider"]:
                    if p["provider"] in seen_provs:
                        errs.append(f"providers[{i}].provider duplicate '{p['provider']}'")
                    seen_provs.add(p["provider"])

    return errs


# --- Parity table (--report) --------------------------------------------------


def print_parity_table(
    ledger: dict, tf_inventory: dict[str, list[str]]
) -> None:
    print("\n-- encryption-posture parity --")
    ledgered_by_type: dict[str, int] = {}
    for s in ledger["stores"]:
        t = s["store"].split(".", 1)[0] if "." in s["store"] else "(non-iac)"
        ledgered_by_type[t] = ledgered_by_type.get(t, 0) + 1
    print(f"{'type':32} {'in *.tf':>8} {'ledgered':>9}")
    for t in sorted(set(tf_inventory) | set(ledgered_by_type)):
        tf_n = len(tf_inventory.get(t, []))
        led_n = ledgered_by_type.get(t, 0)
        print(f"{t:32} {tf_n:>8} {led_n:>9}")
    print(f"non_iac_stores catalog: {len(ledger['non_iac_stores'])}")
    print("\n-- encryption-posture PQC summary --")
    store_pqc: dict[str, int] = {}
    for s in ledger["stores"]:
        k = s["at_rest"].get("pqc_status", "(unset)")
        store_pqc[k] = store_pqc.get(k, 0) + 1
    conn_pqc: dict[str, int] = {}
    for c in ledger["connections"]:
        k = c["in_transit"].get("pqc_kex", "(unset)")
        conn_pqc[k] = conn_pqc.get(k, 0) + 1
    prims = ledger.get("asymmetric_primitives") or []
    prim_pqc: dict[str, int] = {}
    for p in prims:
        k = p["pqc_status"]
        prim_pqc[k] = prim_pqc.get(k, 0) + 1
    provs = ledger.get("providers") or []
    prov_dpa: dict[str, int] = {}
    for p in provs:
        k = p["dpa_status"]
        prov_dpa[k] = prov_dpa.get(k, 0) + 1
    fmt = lambda d: ", ".join(f"{k}={v}" for k, v in sorted(d.items())) or "none"
    print(f"stores.pqc_status ({len(ledger['stores'])}): {fmt(store_pqc)}")
    print(f"connections.pqc_kex ({len(ledger['connections'])}): {fmt(conn_pqc)}")
    print(f"asymmetric_primitives ({len(prims)}): {fmt(prim_pqc)}")
    print(f"providers.dpa_status ({len(provs)}): {fmt(prov_dpa)}")


# --- Sweep orchestration ------------------------------------------------------


def run_sweep(
    ledger: dict, repo_root: Path, today: date, report: bool
) -> tuple[list[str], str]:
    fails: list[str] = []
    schema_errs = validate_ledger(ledger)
    if schema_errs:
        for e in schema_errs:
            fails.append(
                f"FAIL: ledger schema: {e} -> fix scripts/encryption-posture-"
                "ledger.json against scripts/encryption-posture-ledger.schema.json"
            )
        summary = (
            f"encryption-posture: schema invalid ({len(schema_errs)} error(s)) "
            "-> FAIL"
        )
        return fails, summary

    cache: dict = {}
    tf_files = find_tf_files(repo_root)
    infra_files = find_infra_files(repo_root)
    tf_inventory = scan_tf_inventory(tf_files, cache)
    tf_store_count = check_resource_partition(ledger, tf_inventory, fails)
    check_positive_work_floor(ledger, tf_store_count, fails)
    check_redis_client_dependency(ledger, repo_root, fails)
    check_live_coverage_floor(ledger, fails)
    check_pqc_completeness(ledger, fails)
    check_password_claims(ledger, tf_files, cache, fails)
    check_apparatus_pins(ledger, fails)

    stores_by_name: dict[str, list[dict]] = {}
    for row in ledger["stores"]:
        stores_by_name.setdefault(row["store"], []).append(row)

    cited_line_spans: dict[str, set[tuple[int, int]]] = {}
    checked_luks_cipher_files: set[Path] = set()

    for row in ledger["stores"]:
        mech = row["at_rest"]["mechanism"]
        if mech == "luks":
            if row.get("device_binding"):
                check_luks_row(
                    row,
                    tf_files,
                    infra_files,
                    cache,
                    fails,
                    repo_root,
                    checked_luks_cipher_files=checked_luks_cipher_files,
                )
            elif row.get("bind_mounted_onto"):
                check_bind_mounted_luks_row(
                    row,
                    stores_by_name,
                    ledger,
                    tf_inventory,
                    infra_files,
                    cache,
                    fails,
                    repo_root,
                )
            else:
                fails.append(
                    f"FAIL: {row['store']} mechanism:luks requires device_binding"
                    "{volume,attachment,mapper} or bind_mounted_onto"
                    "{mapper,stores,mount_points,enforced_by} -> add device_binding "
                    "(IaC volume) or bind_mounted_onto (non-IaC bind mount) to the stores[] row"
                )
        check_at_rest(
            row, today, repo_root, fails, cache=cache, cited_line_spans=cited_line_spans
        )

    # Belt-and-suspenders Guard 4 sweep across remaining non-test infra files
    check_luks_cipher_flags(
        "infra luksFormat sweep",
        infra_files,
        repo_root,
        cache,
        fails,
        require_non_empty=False,
        checked_files=checked_luks_cipher_files,
    )

    for conn in ledger["connections"]:
        check_connection(
            conn, today, repo_root, fails, cited_line_spans=cited_line_spans, cache=cache
        )

    check_asymmetric_primitives(ledger, repo_root, cited_line_spans, fails, cache=cache)
    check_legal_corpus_unlinked_pqc(repo_root, cited_line_spans, fails, cache=cache)
    check_providers(ledger, repo_root, today, fails)

    n_stores = len(ledger["stores"])
    n_connections = len(ledger["connections"])
    n_unledgered = sum(1 for f in fails if f.startswith("FAIL: unledgered store"))
    status = "PASS" if not fails else "FAIL"
    summary = (
        f"encryption-posture: {n_stores} stores, {n_connections} connections, "
        f"{n_unledgered} unledgered, {len(fails)} failing checks -> {status}"
    )

    if report:
        print_parity_table(ledger, tf_inventory)

    return fails, summary


# --- --check-templates --------------------------------------------------------

EXPECTED_TEMPLATE_SECTIONS = {"at_rest", "in_transit", "exception"}


def check_templates(repo_root: Path, templates_rel: str) -> int:
    path = repo_root / templates_rel
    if not path.is_file():
        print(
            f"note: {templates_rel} not found -> --check-templates SKIP "
            "(templates not yet present)"
        )
        return 0
    text = read_text(path)
    if "## Encryption Posture" not in text:
        print(
            "note: '## Encryption Posture' heading not yet present in "
            f"{templates_rel} -> --check-templates SKIP (templates not yet present)"
        )
        return 0

    fails: list[str] = []
    blocks = re.findall(r"## Encryption Posture.*?```yaml(.*?)```", text, re.DOTALL)
    if not blocks:
        fails.append(
            "FAIL: --check-templates: '## Encryption Posture' heading present "
            "but no fenced yaml block found -> add a ```yaml block matching "
            "encryption-posture-ledger.schema.json"
        )
    for idx, block in enumerate(blocks):
        top_keys = set(re.findall(r"^([a-z_]+):", block, re.MULTILINE))
        missing = EXPECTED_TEMPLATE_SECTIONS - top_keys
        if missing:
            fails.append(
                f"FAIL: --check-templates: block {idx + 1} missing top-level "
                f"section(s) {sorted(missing)} -> sync {templates_rel} with "
                "encryption-posture-ledger.schema.json"
            )
    for f in fails:
        print(f, file=sys.stderr)
    if fails:
        print(f"encryption-posture --check-templates: {len(fails)} failing -> FAIL")
        return 1
    print(f"encryption-posture --check-templates: {len(blocks)} block(s) OK -> PASS")
    return 0


# --- CLI -----------------------------------------------------------------------


def load_json(path: Path):
    return json.loads(read_text(path))


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Layer A encryption-posture detector (mechanically resolves "
        "the encryption-posture ledger against real code)."
    )
    parser.add_argument("--repo-sweep", action="store_true", help="Default mode.")
    parser.add_argument(
        "--report", action="store_true", help="repo-sweep + always print the parity table."
    )
    parser.add_argument(
        "--check-templates", action="store_true", help="Validate plan-issue-templates.md blocks."
    )
    parser.add_argument(
        "--json", action="store_true", help="Emit the schema-validated ledger as JSON."
    )
    parser.add_argument("--repo-root", default=".", help="Repo root to scan (default: cwd).")
    parser.add_argument(
        "--ledger", default=None, help="Ledger path (default: <repo-root>/scripts/encryption-posture-ledger.json)."
    )
    parser.add_argument(
        "--templates-file",
        default="plugins/soleur/skills/plan/references/plan-issue-templates.md",
        help="Path (relative to --repo-root) of the templates file for --check-templates.",
    )
    parser.add_argument(
        "--today",
        default=None,
        help="YYYY-MM-DD to treat as 'today' for offline date arithmetic (R3/R9). "
        "Defaults to $EP_TODAY, else the real date.",
    )
    args = parser.parse_args(argv)

    repo_root = Path(args.repo_root).resolve()

    today_str = (
        args.today
        or os.environ.get("EP_TODAY")
        or datetime.now(timezone.utc).date().isoformat()
    )
    try:
        today = date.fromisoformat(today_str)
    except ValueError:
        print(
            f"ERROR: --today value '{today_str}' is not a valid YYYY-MM-DD date",
            file=sys.stderr,
        )
        return 2

    if args.check_templates:
        return check_templates(repo_root, args.templates_file)

    default_ledger = not args.ledger
    ledger_path = (
        Path(args.ledger) if args.ledger else repo_root / "scripts" / "encryption-posture-ledger.json"
    )
    if not ledger_path.is_file():
        if not default_ledger:
            print(f"ERROR: --ledger {ledger_path} not found", file=sys.stderr)
            return 2
        # FAIL, not a graceful skip (#6907). The skip existed while the seed
        # ledger was a separate deliverable; since the sweep blocks merge
        # through `test`, reading a missing ledger as a pass would make
        # deleting it a one-line bypass of the gate.
        print(
            "FAIL: encryption-posture ledger missing "
            "(scripts/encryption-posture-ledger.json absent) -> restore it; "
            "the sweep is merge-blocking and cannot pass without a ledger",
            file=sys.stderr,
        )
        return 1

    try:
        ledger = load_json(ledger_path)
    except (json.JSONDecodeError, OSError) as exc:
        print(
            f"FAIL: ledger {ledger_path} could not be parsed: {exc} -> fix the JSON",
            file=sys.stderr,
        )
        return 1

    if args.json:
        schema_errs = validate_ledger(ledger)
        if schema_errs:
            for e in schema_errs:
                print(f"FAIL: ledger schema: {e}", file=sys.stderr)
            return 1
        print(json.dumps(ledger, indent=2, sort_keys=True))
        return 0

    fails, summary = run_sweep(ledger, repo_root, today, report=args.report)
    for f in fails:
        print(f, file=sys.stderr)
    print(summary)
    return 0 if not fails else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
