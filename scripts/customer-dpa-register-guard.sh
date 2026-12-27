#!/usr/bin/env bash
# customer-dpa-register-guard.sh -- fail-closed parser and parity guard over
# knowledge-base/legal/customer-dpa-register.md and
# apps/web-platform/server/github/gate-a-binding-records.json (ADR-350, #14422).
#
# Exit codes:
#   0  ok (assertion satisfied)
#   1  valid inputs failed assertion
#   2  cannot decide / malformed input / invalid CLI usage (never a vacuous 0)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
REGISTER="$REPO_ROOT/knowledge-base/legal/customer-dpa-register.md"
BINDINGS="$REPO_ROOT/apps/web-platform/server/github/gate-a-binding-records.json"

usage() {
  cat <<'EOF'
Usage:
  customer-dpa-register-guard.sh [--register <path>] [--bindings <path>] assert-parity
  customer-dpa-register-guard.sh [--register <path>] check-record <RECORD_ID>
  customer-dpa-register-guard.sh [--register <path>] dump-statuses
EOF
}

POSITIONAL=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --register)
      [[ $# -ge 2 && -n "$2" ]] || { echo "::error::customer-dpa-register-guard: --register requires a non-empty path" >&2; exit 2; }
      REGISTER="$2"
      shift 2
      ;;
    --bindings)
      [[ $# -ge 2 && -n "$2" ]] || { echo "::error::customer-dpa-register-guard: --bindings requires a non-empty path" >&2; exit 2; }
      BINDINGS="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "::error::customer-dpa-register-guard: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

if [[ ${#POSITIONAL[@]} -lt 1 ]]; then
  echo "::error::customer-dpa-register-guard: missing subcommand (expected assert-parity, check-record, or dump-statuses)" >&2
  usage >&2
  exit 2
fi

SUBCOMMAND="${POSITIONAL[0]}"
case "$SUBCOMMAND" in
  assert-parity)
    if [[ ${#POSITIONAL[@]} -ne 1 ]]; then
      echo "::error::customer-dpa-register-guard: assert-parity takes no positional arguments" >&2
      exit 2
    fi
    TARGET_RECORD=""
    ;;
  check-record)
    if [[ ${#POSITIONAL[@]} -ne 2 || -z "${POSITIONAL[1]}" ]]; then
      echo "::error::customer-dpa-register-guard: check-record requires exactly one non-empty <RECORD_ID>" >&2
      exit 2
    fi
    TARGET_RECORD="${POSITIONAL[1]}"
    ;;
  dump-statuses)
    if [[ ${#POSITIONAL[@]} -ne 1 ]]; then
      echo "::error::customer-dpa-register-guard: dump-statuses takes no positional arguments" >&2
      exit 2
    fi
    TARGET_RECORD=""
    ;;
  *)
    echo "::error::customer-dpa-register-guard: unknown subcommand: $SUBCOMMAND" >&2
    usage >&2
    exit 2
    ;;
esac

python3 -I - "$SUBCOMMAND" "$REGISTER" "$BINDINGS" "$TARGET_RECORD" "$REPO_ROOT" <<'PY'
import json
import os
import re
import stat
import sys
from pathlib import Path

subcommand, register_path, bindings_path, target_record, repo_root_str = (
    sys.argv[1],
    sys.argv[2],
    sys.argv[3],
    sys.argv[4],
    sys.argv[5],
)
REPO_ROOT = Path(repo_root_str).resolve()

FORBIDDEN_KEYS = {"__proto__", "constructor", "prototype"}
RECORD_ID_RE = re.compile(r"\A(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}\Z")
CLOSED_STATUSES = {
    "dpa-signed",
    "active",
    "superseded",
    "terminated-deletion-pending",
    "terminated-deleted",
}
ADMISSIBLE_STATUSES = {"dpa-signed", "active"}
PLACEHOLDER_CELL = "_(none yet — 0 signed rows)_"
TARGET_HEADING_RE = re.compile(
    r"^ {0,3}##[ \t]+Executed Customer DPAs \(Append-Only\)(?:[ \t]+#+)?[ \t]*$"
)
H1_H2_RE = re.compile(r"^ {0,3}#{1,2}(?:[ \t]|$)")
# CommonMark §4.5: backtick code fence info strings cannot contain backticks;
# tilde fences may contain any info string.
FENCE_OPEN_RE = re.compile(r"^ {0,3}(?:(`{3,})[^`]*|(~{3,}).*)$")
SEP_CELL_RE = re.compile(r"^:?-+:?$")
FM_EXECUTED_ROWS_RE = re.compile(r"^executed_rows:(.*)$")
FM_NOT_YET_RE = re.compile(r"^not_yet_executed:(.*)$")
OPTIONAL_EVIDENCE_COLUMNS = {"Notes"}


def err_exit(code: int, message: str) -> None:
    sys.stderr.write(f"::error::customer-dpa-register-guard: {message}\n")
    sys.exit(code)


def validate_record_id(value: str, context: str) -> None:
    if type(value) is not str or not RECORD_ID_RE.match(value) or value in FORBIDDEN_KEYS:
        err_exit(2, f"invalid Record ID in {context}")


def has_symlink_ancestor_under_repo(path: str) -> bool:
    abs_path = Path(os.path.abspath(path))
    try:
        rel = abs_path.relative_to(REPO_ROOT)
    except ValueError:
        return False
    if ".." in Path(path).parts:
        return True
    if Path(os.path.realpath(path)) != abs_path:
        return True
    cur = REPO_ROOT
    for part in rel.parts:
        cur = cur / part
        if cur.is_symlink():
            return True
    return False


def read_regular_utf8_text(path: str, label: str) -> str:
    if has_symlink_ancestor_under_repo(path):
        err_exit(2, f"{label} traverses a symlink under repo root: {path}")
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    fd: int | None = None
    try:
        fd = os.open(path, flags)
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            err_exit(2, f"{label} is not a regular file: {path}")
        with os.fdopen(fd, "rb") as fh:
            fd = None
            raw = fh.read()
    except SystemExit:
        raise
    except OSError:
        err_exit(2, f"cannot open {label} as regular non-symlink file: {path}")
    finally:
        if fd is not None:
            os.close(fd)
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        err_exit(2, f"{label} is not valid UTF-8: {path}")
    if "\ufeff" in text:
        err_exit(2, f"{label} contains UTF-8 BOM")
    return text


def split_strict_lines(text: str, label: str) -> list[str]:
    # Reject lone CR (\r not followed by \n) and split strictly on \r?\n (never str.splitlines).
    for idx, ch in enumerate(text):
        if ch == "\r" and (idx + 1 >= len(text) or text[idx + 1] != "\n"):
            err_exit(2, f"{label} contains lone carriage return")
    return re.split(r"\r?\n", text)


def strip_yaml_inline_comment(raw: str) -> str:
    return raw.split("#", 1)[0].strip(" \t")


def parse_frontmatter(lines: list[str]) -> tuple[int | None, bool | None]:
    if not lines or lines[0] != "---":
        return None, None
    end_idx: int | None = None
    for idx in range(1, len(lines)):
        if lines[idx] == "---":
            end_idx = idx
            break
    if end_idx is None:
        err_exit(2, "unclosed YAML frontmatter in register")
    executed_rows: int | None = None
    not_yet_executed: bool | None = None
    for line in lines[1:end_idx]:
        m_rows = FM_EXECUTED_ROWS_RE.match(line)
        if m_rows:
            if executed_rows is not None:
                err_exit(2, "duplicate frontmatter executed_rows key")
            raw_val = strip_yaml_inline_comment(m_rows.group(1))
            if not re.match(r"\A(?:0|[1-9][0-9]*)\Z", raw_val):
                err_exit(2, "frontmatter executed_rows must be a non-negative integer")
            executed_rows = int(raw_val)
            continue
        m_nye = FM_NOT_YET_RE.match(line)
        if m_nye:
            if not_yet_executed is not None:
                err_exit(2, "duplicate frontmatter not_yet_executed key")
            raw_val = strip_yaml_inline_comment(m_nye.group(1)).lower()
            if raw_val not in ("true", "false"):
                err_exit(2, "frontmatter not_yet_executed must be true or false")
            not_yet_executed = raw_val == "true"
    return executed_rows, not_yet_executed


def match_fence_open(line: str) -> tuple[str, int] | None:
    m = FENCE_OPEN_RE.match(line)
    if not m:
        return None
    tok = m.group(1) or m.group(2)
    return tok[0], len(tok)


def is_fence_close(line: str, fence_char: str, fence_len: int) -> bool:
    m = re.match(r"^ {0,3}(`{3,}|~{3,})[ \t]*$", line)
    if not m:
        return False
    tok = m.group(1)
    return tok[0] == fence_char and len(tok) >= fence_len


def update_html_comment_state(line: str, in_comment: bool) -> bool:
    pos = 0
    n = len(line)
    while pos < n:
        if in_comment:
            close_idx = line.find("-->", pos)
            if close_idx == -1:
                return True
            in_comment = False
            pos = close_idx + 3
        else:
            open_idx = line.find("<!--", pos)
            if open_idx == -1:
                return False
            in_comment = True
            pos = open_idx + 4
    return in_comment


def has_unescaped_pipe(line: str) -> bool:
    for idx, ch in enumerate(line):
        if ch == "|":
            bs = 0
            k = idx - 1
            while k >= 0 and line[k] == "\\":
                bs += 1
                k -= 1
            if bs % 2 == 0:
                return True
    return False


def ends_with_unescaped_pipe(stripped_right: str) -> bool:
    if not stripped_right.endswith("|"):
        return False
    bs = 0
    k = len(stripped_right) - 2
    while k >= 0 and stripped_right[k] == "\\":
        bs += 1
        k -= 1
    return bs % 2 == 0


def split_pipe_row(line: str) -> list[str]:
    trimmed = line.strip(" \t")
    if not trimmed.startswith("|") or not ends_with_unescaped_pipe(trimmed):
        err_exit(2, "table row missing leading or trailing unescaped pipe")
    inner = trimmed[1:-1]
    cells: list[str] = []
    buf: list[str] = []
    i = 0
    while i < len(inner):
        ch = inner[i]
        if ch == "|":
            bs = 0
            k = i - 1
            while k >= 0 and inner[k] == "\\":
                bs += 1
                k -= 1
            if bs % 2 == 0:
                cells.append("".join(buf).strip(" \t"))
                buf = []
                i += 1
                continue
        buf.append(ch)
        i += 1
    cells.append("".join(buf).strip(" \t"))
    return cells


def strip_symmetric_wrappers(value: str) -> str:
    s = value.strip(" \t")
    while True:
        changed = False
        for token in ("**", "*", "`"):
            if len(s) >= 2 * len(token) + 1 and s.startswith(token) and s.endswith(token):
                inner = s[len(token):-len(token)]
                if token not in inner:
                    s = inner.strip(" \t")
                    changed = True
                    break
        if not changed:
            break
    return s


def parse_register(path: str) -> dict[str, str]:
    text = read_regular_utf8_text(path, "register")
    lines = split_strict_lines(text, "register")
    fm_executed_rows, fm_not_yet_executed = parse_frontmatter(lines)

    in_fence = False
    fence_char = ""
    fence_len = 0
    in_html_comment = False
    heading_indices: list[int] = []

    for idx, line in enumerate(lines):
        if in_fence:
            if is_fence_close(line, fence_char, fence_len):
                in_fence = False
            continue
        if in_html_comment:
            if TARGET_HEADING_RE.match(line):
                err_exit(2, "Executed Customer DPAs heading is inside an HTML comment")
            in_html_comment = update_html_comment_state(line, in_html_comment)
            continue
        opened = match_fence_open(line)
        if opened is not None:
            fence_char, fence_len = opened
            in_fence = True
            continue
        if TARGET_HEADING_RE.match(line):
            heading_indices.append(idx)
            continue
        in_html_comment = update_html_comment_state(line, in_html_comment)

    if len(heading_indices) == 0:
        err_exit(2, "missing '## Executed Customer DPAs (Append-Only)' heading in register")
    if len(heading_indices) > 1:
        err_exit(2, "duplicate '## Executed Customer DPAs (Append-Only)' heading in register")

    start = heading_indices[0] + 1
    table_rows: list[str] = []
    table_state = "before"  # before -> in -> after
    in_fence = False
    fence_char = ""
    fence_len = 0

    for line in lines[start:]:
        if in_fence:
            if is_fence_close(line, fence_char, fence_len):
                in_fence = False
            continue
        opened = match_fence_open(line)
        if opened is not None:
            # A fenced code block breaks any active GFM table.
            if table_state == "in":
                table_state = "after"
            fence_char, fence_len = opened
            in_fence = True
            continue
        if H1_H2_RE.match(line):
            break
        if "<!--" in line or "-->" in line:
            err_exit(2, "HTML comment marker forbidden inside Executed Customer DPAs section")
        if has_unescaped_pipe(line):
            if table_state == "after":
                err_exit(2, "multiple tables or stray pipe row inside Executed Customer DPAs section")
            table_state = "in"
            table_rows.append(line)
        else:
            if table_state == "in":
                table_state = "after"

    if in_fence:
        err_exit(2, "unclosed fenced code block inside register section")

    if len(table_rows) < 3:
        err_exit(2, "Executed Customer DPAs table must have header, separator, and at least one row")

    header_cells = [strip_symmetric_wrappers(c) for c in split_pipe_row(table_rows[0])]
    record_id_cols = [i for i, c in enumerate(header_cells) if c == "Record ID"]
    status_cols = [i for i, c in enumerate(header_cells) if c == "Status"]
    if len(record_id_cols) != 1 or len(status_cols) != 1:
        err_exit(2, "register table must declare exactly one 'Record ID' and one 'Status' column")
    record_id_idx = record_id_cols[0]
    status_idx = status_cols[0]
    col_count = len(header_cells)
    required_col_indices = [
        i for i, name in enumerate(header_cells) if name not in OPTIONAL_EVIDENCE_COLUMNS
    ]

    sep_cells = split_pipe_row(table_rows[1])
    if len(sep_cells) != col_count or not all(SEP_CELL_RE.match(c) for c in sep_cells):
        err_exit(2, "register table separator row is invalid or has wrong width")

    data_rows = table_rows[2:]
    rows: dict[str, str] = {}
    seen_lower: set[str] = set()
    placeholder_count = 0

    for raw_row in data_rows:
        cells = split_pipe_row(raw_row)
        if len(cells) != col_count:
            err_exit(2, "register data row column count mismatch")

        if cells[record_id_idx] == PLACEHOLDER_CELL:
            placeholder_count += 1
            if any(c != "" for idx, c in enumerate(cells) if idx != record_id_idx):
                err_exit(2, "placeholder row must not contain non-empty sibling cells")
            continue

        if any(c == PLACEHOLDER_CELL for c in cells):
            err_exit(2, "placeholder token must appear only in the Record ID column")

        record_id = strip_symmetric_wrappers(cells[record_id_idx])
        status = strip_symmetric_wrappers(cells[status_idx])
        validate_record_id(record_id, "register row")
        lower = record_id.lower()
        if lower in seen_lower:
            err_exit(2, "duplicate Record ID in register (case-insensitive)")
        seen_lower.add(lower)
        if status not in CLOSED_STATUSES:
            err_exit(2, f"unknown Status value in register: {status}")
        for col_idx in required_col_indices:
            if not strip_symmetric_wrappers(cells[col_idx]):
                err_exit(
                    2,
                    f"mandatory register column '{header_cells[col_idx]}' is blank",
                )
        rows[record_id] = status

    if placeholder_count > 1:
        err_exit(2, "duplicate placeholder rows in register")
    if placeholder_count == 1 and len(rows) > 0:
        err_exit(2, "placeholder row cannot coexist with executed register rows")

    if fm_executed_rows is not None and fm_executed_rows != len(rows):
        err_exit(
            2,
            f"frontmatter executed_rows ({fm_executed_rows}) disagrees with parsed row count ({len(rows)})",
        )
    if fm_not_yet_executed is not None and fm_not_yet_executed != (len(rows) == 0):
        err_exit(
            2,
            f"frontmatter not_yet_executed ({str(fm_not_yet_executed).lower()}) disagrees with parsed row count ({len(rows)})",
        )

    return rows


def parse_bindings_json(path: str) -> list[str]:
    text = read_regular_utf8_text(path, "bindings JSON")

    def reject_dup_keys(pairs: list[tuple[str, object]]) -> dict[str, object]:
        obj: dict[str, object] = {}
        for k, v in pairs:
            if k in obj:
                raise ValueError("duplicate key")
            obj[k] = v
        return obj

    def reject_constant(token: str) -> None:
        raise ValueError(f"forbidden JSON constant: {token}")

    try:
        data = json.loads(
            text,
            object_pairs_hook=reject_dup_keys,
            parse_constant=reject_constant,
        )
    except (ValueError, json.JSONDecodeError):
        err_exit(2, "bindings JSON is malformed")

    if type(data) is not list:
        err_exit(2, "bindings JSON root must be a JSON array")

    seen_lower: set[str] = set()
    result: list[str] = []
    for item in data:
        if type(item) is not str:
            err_exit(2, "bindings JSON elements must be strings")
        validate_record_id(item, "bindings JSON")
        lower = item.lower()
        if lower in seen_lower:
            err_exit(2, "duplicate Record ID in bindings JSON (case-insensitive)")
        seen_lower.add(lower)
        result.append(item)
    return result


if subcommand == "check-record":
    validate_record_id(target_record, "CLI check-record <RECORD_ID>")
    register_rows = parse_register(register_path)
    status = register_rows.get(target_record)
    if status in ADMISSIBLE_STATUSES:
        sys.stdout.write(f"record_status={status}\n")
        sys.exit(0)
    err_exit(1, "target Record ID is absent or not in an admissible DPA status")

if subcommand == "dump-statuses":
    register_rows = parse_register(register_path)
    for rid in sorted(register_rows):
        sys.stdout.write(f"{rid}={register_rows[rid]}\n")
    sys.exit(0)

# assert-parity
register_rows = parse_register(register_path)
committed_ids = parse_bindings_json(bindings_path)
admissible = {rid for rid, st in register_rows.items() if st in ADMISSIBLE_STATUSES}
missing = [rid for rid in committed_ids if rid not in admissible]
if missing:
    err_exit(
        1,
        f"{len(missing)} committed Gate-A binding record(s) lack an admissible (dpa-signed|active) row in customer-dpa-register.md",
    )

sys.stdout.write(
    f"customer-dpa-register-parity:ok records={len(committed_ids)} admissible={len(admissible)}\n"
)
sys.exit(0)
PY
