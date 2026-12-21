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

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REGISTER="$REPO_ROOT/knowledge-base/legal/customer-dpa-register.md"
BINDINGS="$REPO_ROOT/apps/web-platform/server/github/gate-a-binding-records.json"

usage() {
  cat <<'EOF'
Usage:
  customer-dpa-register-guard.sh [--register <path>] [--bindings <path>] assert-parity
  customer-dpa-register-guard.sh [--register <path>] check-record <RECORD_ID>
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
  echo "::error::customer-dpa-register-guard: missing subcommand (expected assert-parity or check-record)" >&2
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
  *)
    echo "::error::customer-dpa-register-guard: unknown subcommand: $SUBCOMMAND" >&2
    usage >&2
    exit 2
    ;;
esac

python3 -I - "$SUBCOMMAND" "$REGISTER" "$BINDINGS" "$TARGET_RECORD" <<'PY'
import json
import os
import re
import stat
import sys

subcommand, register_path, bindings_path, target_record = (
    sys.argv[1],
    sys.argv[2],
    sys.argv[3],
    sys.argv[4],
)

FORBIDDEN_KEYS = {"__proto__", "constructor", "prototype"}
RECORD_ID_RE = re.compile(r"^(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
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
    r"^##[ \t]+Executed Customer DPAs \(Append-Only\)(?:[ \t]+#+)?[ \t]*$"
)
H1_H2_RE = re.compile(r"^#{1,2}(?:[ \t]|$)")
FENCE_OPEN_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})")
SEP_CELL_RE = re.compile(r"^:?-+:?$")


def err_exit(code: int, message: str) -> None:
    sys.stderr.write(f"::error::customer-dpa-register-guard: {message}\n")
    sys.exit(code)


def validate_record_id(value: str, context: str) -> None:
    if type(value) is not str or not RECORD_ID_RE.match(value) or value in FORBIDDEN_KEYS:
        err_exit(2, f"invalid Record ID in {context}")


def read_regular_utf8_text(path: str, label: str) -> str:
    try:
        st = os.stat(path)
    except OSError:
        err_exit(2, f"cannot stat {label}: {path}")
    if not stat.S_ISREG(st.st_mode):
        err_exit(2, f"{label} is not a regular file: {path}")
    try:
        with open(path, "rb") as fh:
            raw = fh.read()
    except OSError:
        err_exit(2, f"cannot read {label}: {path}")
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


def is_fence_close(line: str, fence_char: str, fence_len: int) -> bool:
    m = re.match(r"^ {0,3}(`{3,}|~{3,})[ \t]*$", line)
    if not m:
        return False
    tok = m.group(1)
    return tok[0] == fence_char and len(tok) >= fence_len


def parse_register(path: str) -> dict[str, str]:
    text = read_regular_utf8_text(path, "register")
    lines = split_strict_lines(text, "register")

    in_fence = False
    fence_char = ""
    fence_len = 0
    heading_indices: list[int] = []

    for idx, line in enumerate(lines):
        if in_fence:
            if is_fence_close(line, fence_char, fence_len):
                in_fence = False
            continue
        m_open = FENCE_OPEN_RE.match(line)
        if m_open:
            tok = m_open.group(1)
            in_fence = True
            fence_char = tok[0]
            fence_len = len(tok)
            continue
        if TARGET_HEADING_RE.match(line):
            heading_indices.append(idx)

    if len(heading_indices) == 0:
        err_exit(2, "missing '## Executed Customer DPAs (Append-Only)' heading in register")
    if len(heading_indices) > 1:
        err_exit(2, "duplicate '## Executed Customer DPAs (Append-Only)' heading in register")

    start = heading_indices[0] + 1
    section_lines: list[str] = []
    in_fence = False
    fence_char = ""
    fence_len = 0

    for line in lines[start:]:
        if in_fence:
            if is_fence_close(line, fence_char, fence_len):
                in_fence = False
            continue
        m_open = FENCE_OPEN_RE.match(line)
        if m_open:
            tok = m_open.group(1)
            in_fence = True
            fence_char = tok[0]
            fence_len = len(tok)
            continue
        if H1_H2_RE.match(line):
            break
        section_lines.append(line)

    if in_fence:
        err_exit(2, "unclosed fenced code block inside register section")

    table_rows: list[str] = []
    table_state = "before"  # before -> in -> after
    for line in section_lines:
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

        if any(c == PLACEHOLDER_CELL for c in cells):
            placeholder_count += 1
            non_placeholder_cells = [c for c in cells if c != PLACEHOLDER_CELL]
            if any(c != "" for c in non_placeholder_cells):
                err_exit(2, "placeholder row must not contain non-empty sibling cells")
            continue

        record_id = strip_symmetric_wrappers(cells[record_id_idx])
        status = strip_symmetric_wrappers(cells[status_idx])
        validate_record_id(record_id, "register row")
        lower = record_id.lower()
        if lower in seen_lower:
            err_exit(2, "duplicate Record ID in register (case-insensitive)")
        seen_lower.add(lower)
        if status not in CLOSED_STATUSES:
            err_exit(2, f"unknown Status value in register: {status}")
        rows[record_id] = status

    if placeholder_count > 1:
        err_exit(2, "duplicate placeholder rows in register")
    if placeholder_count == 1 and len(rows) > 0:
        err_exit(2, "placeholder row cannot coexist with executed register rows")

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
    validate_record_id(target_record, "CLI --record-id")
    register_rows = parse_register(register_path)
    status = register_rows.get(target_record)
    if status in ADMISSIBLE_STATUSES:
        sys.stdout.write(f"record_status={status}\n")
        sys.exit(0)
    err_exit(1, "target Record ID is absent or not in an admissible DPA status")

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
