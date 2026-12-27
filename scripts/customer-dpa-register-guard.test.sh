#!/usr/bin/env bash
# customer-dpa-register-guard.test.sh -- unit, fixture-axis, and self-mutation battery
# for scripts/customer-dpa-register-guard.sh (ADR-350, #14422).
set -euo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUARD="$REPO_ROOT/scripts/customer-dpa-register-guard.sh"
LIVE_REGISTER="$REPO_ROOT/knowledge-base/legal/customer-dpa-register.md"
LIVE_BINDINGS="$REPO_ROOT/apps/web-platform/server/github/gate-a-binding-records.json"

passes=0
fails=0
cases=0

pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }

# Dispatcher self-test: prove both pass() and fail() move before real cases run.
_p0=$passes; _f0=$fails
pass "dispatcher self-test: pass() increments"
fail "dispatcher self-test: fail() increments (EXPECTED)"
if (( passes == _p0 + 1 && fails == _f0 + 1 )); then
  passes=$_p0; fails=$_f0
else
  printf '[FATAL] dispatcher self-test failed: counters did not increment\n' >&2
  exit 1
fi

[[ -x "$GUARD" ]] || { echo "[FATAL] guard missing or not executable: $GUARD" >&2; exit 2; }

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

write_bytes() {
  python3 -I - "$1" "$2" <<'PY'
import sys
with open(sys.argv[1], "wb") as fh:
    fh.write(sys.argv[2].encode("utf-8"))
PY
}

HEADER='| Record ID | Customer Slug (no personal name) | Legal Entity & Jurisdiction | DPA Version / SHA-256 | Principal Agreement Ref | AI Inference Mode | Signed Date | Counter-Signed Date | Art. 30(2) Record | Status | Notes |'
SEP='|---|---|---|---|---|---|---|---|---|---|---|'
PLACEHOLDER='| _(none yet — 0 signed rows)_ | | | | | | | | | | |'

make_reg() {
  local path="$1"; shift
  python3 -I - "$path" "$HEADER" "$SEP" "$@" <<'PY'
import sys
out, hdr, sep, rows = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
body = "---\ntitle: \"fixture\"\n---\n\n## Executed Customer DPAs (Append-Only)\n\n"
body += hdr + "\n" + sep + "\n"
for r in rows:
    body += r + "\n"
body += "\n## Status Values\n\n- `dpa-signed`\n"
with open(out, "wb") as fh:
    fh.write(body.encode("utf-8"))
PY
}

assert_guard_rc() {
  local label="$1"
  local want_rc="$2"
  local want_substr="$3"
  shift 3
  cases=$((cases + 1))
  local out="" rc=0
  out="$(bash "$GUARD" "$@" 2>&1)" || rc=$?
  if [[ "$rc" -eq "$want_rc" && ( -z "$want_substr" || "$out" == *"$want_substr"* ) ]]; then
    pass "$label (rc=$rc)"
  else
    fail "$label: got '${out}|${rc}', want substr='${want_substr}' rc=${want_rc}"
  fi
}

ROW_SIGNED='| DPA-2026-001 | synth-partner-a | Synth A SAS (FR) | v1 | DPA-A | ZDR | 2026-12-21 | 2026-12-21 | P-4 | dpa-signed | notes with \| pipe and trailing \\|'
# shellcheck disable=SC2016
ROW_ACTIVE='| `DPA-2026-002` | synth-partner-b | Synth B Ltd (UK) | v1 | DPA-B | BYOK | 2026-12-21 | 2026-12-21 | P-4 | **active** | second row |'
ROW_UNCOMMITTED_SIGNED='| DPA-2026-003 | synth-partner-c | Synth C GmbH (DE) | v1 | DPA-C | ZDR | 2026-12-21 | 2026-12-21 | P-4 | dpa-signed | extra admissible row |'
ROW_SUPERSEDED='| DPA-2026-004 | synth-partner-d | Synth D SAS (FR) | v1 | DPA-D | ZDR | 2026-12-21 | 2026-12-21 | P-4 | superseded | replaced |'
ROW_TERM_PENDING='| DPA-2026-002 | synth-partner-b | Synth B Ltd (UK) | v1 | DPA-B | BYOK | 2026-12-21 | 2026-12-21 | P-4 | terminated-deletion-pending | 30d window |'
ROW_TERM_DELETED_DECOY='| DPA-2026-005 | synth-partner-e | Synth E SAS (FR) | v1 | DPA-E | ZDR | 2026-12-21 | 2026-12-21 | P-4 | terminated-deleted | was dpa-signed previously |'
ROW_UNKNOWN_STATUS='| DPA-2026-006 | synth-partner-f | Synth F SAS (FR) | v1 | DPA-F | ZDR | 2026-12-21 | 2026-12-21 | P-4 | pending-review | invalid status |'
ROW_BLANK_EVIDENCE='| DPA-2026-007 | synth-partner-g | | v1 | DPA-G | ZDR | 2026-12-21 | 2026-12-21 | P-4 | dpa-signed | missing entity |'

# --- Live repo parity ---
assert_guard_rc "L1: live repository assert-parity passes" 0 "customer-dpa-register-parity:ok" \
  --register "$LIVE_REGISTER" --bindings "$LIVE_BINDINGS" assert-parity

# --- Guard 1 Row 1: empty register + [] passes; empty register + committed ID fails (rc=1) ---
reg_empty="$SANDBOX/reg-empty.md"
make_reg "$reg_empty" "$PLACEHOLDER"
bind_empty="$SANDBOX/bind-empty.json"
write_bytes "$bind_empty" '[]'
bind_one="$SANDBOX/bind-one.json"
write_bytes "$bind_one" '["DPA-2026-001"]'

assert_guard_rc "M1a: empty register with [] passes" 0 "customer-dpa-register-parity:ok records=0 admissible=0" \
  --register "$reg_empty" --bindings "$bind_empty" assert-parity
assert_guard_rc "M1b: Guard 1 Row 1 — committed DPA-2026-001 on 0-row register fails (rc=1)" 1 \
  "1 committed Gate-A binding record(s) lack an admissible" \
  --register "$reg_empty" --bindings "$bind_one" assert-parity

# --- Guard 1 Row 7 (Must-PASS control): escaped \| and \\|, formatted cells, subset inclusion ---
reg_good="$SANDBOX/reg-good.md"
make_reg "$reg_good" "$ROW_SIGNED" "$ROW_ACTIVE" "$ROW_UNCOMMITTED_SIGNED" "$ROW_SUPERSEDED"
bind_two="$SANDBOX/bind-two.json"
write_bytes "$bind_two" '["DPA-2026-001","DPA-2026-002"]'

assert_guard_rc "M7: Guard 1 Row 7 — two committed (dpa-signed+active, escaped pipes) subset of 3 admissible passes" 0 \
  "customer-dpa-register-parity:ok records=2 admissible=3" \
  --register "$reg_good" --bindings "$bind_two" assert-parity

# --- check-record & dump-statuses subcommand coverage ---
assert_guard_rc "CR1: check-record accepts dpa-signed" 0 "record_status=dpa-signed" \
  --register "$reg_good" check-record DPA-2026-001
assert_guard_rc "CR2: check-record accepts active" 0 "record_status=active" \
  --register "$reg_good" check-record DPA-2026-002
assert_guard_rc "CR3: check-record rejects superseded (rc=1)" 1 "absent or not in an admissible DPA status" \
  --register "$reg_good" check-record DPA-2026-004
assert_guard_rc "CR4: check-record rejects absent ID (rc=1)" 1 "absent or not in an admissible DPA status" \
  --register "$reg_good" check-record DPA-2026-999
assert_guard_rc "CR5: check-record rejects case-mismatch ID (rc=1)" 1 "absent or not in an admissible DPA status" \
  --register "$reg_good" check-record dpa-2026-001
cases=$((cases + 1))
ds1_out=""
ds1_rc=0
ds1_out="$(bash "$GUARD" --register "$reg_good" dump-statuses 2>&1)" || ds1_rc=$?
ds1_want="$(printf 'DPA-2026-001=dpa-signed\nDPA-2026-002=active\nDPA-2026-003=dpa-signed\nDPA-2026-004=superseded')"
if [[ "$ds1_rc" -eq 0 && "$ds1_out" == "$ds1_want" ]]; then
  pass "DS1: dump-statuses prints exact sorted record=status lines (rc=0)"
else
  fail "DS1: got '${ds1_out}|${ds1_rc}', want '${ds1_want}|0'"
fi

# --- Guard 1 Row 2: multi-member completeness (second entry terminated-deletion-pending) ---
reg_second_term="$SANDBOX/reg-second-term.md"
make_reg "$reg_second_term" "$ROW_SIGNED" "$ROW_TERM_PENDING"
assert_guard_rc "M2: Guard 1 Row 2 — second committed entry terminated-deletion-pending fails (rc=1)" 1 \
  "1 committed Gate-A binding record(s) lack an admissible" \
  --register "$reg_second_term" --bindings "$bind_two" assert-parity

# --- Guard 1 Row 3: decoy dpa-signed planted in Notes column while Status is terminated-deleted ---
reg_decoy="$SANDBOX/reg-decoy.md"
make_reg "$reg_decoy" "$ROW_TERM_DELETED_DECOY"
bind_decoy="$SANDBOX/bind-decoy.json"
write_bytes "$bind_decoy" '["DPA-2026-005"]'
assert_guard_rc "M3: Guard 1 Row 3 — dpa-signed planted in Notes with Status=terminated-deleted fails (rc=1)" 1 \
  "1 committed Gate-A binding record(s) lack an admissible" \
  --register "$reg_decoy" --bindings "$bind_decoy" assert-parity

# --- Guard 1 Row 4: structural/malformed/HTML-comment/fenced/H3/BOM/CR/evidence/frontmatter rejections ---
reg_bad_heading="$SANDBOX/reg-bad-heading.md"
write_bytes "$reg_bad_heading" "$(printf '## Wrong Heading\n\n%s\n%s\n%s\n' "$HEADER" "$SEP" "$PLACEHOLDER")"
assert_guard_rc "M4a: missing target heading exits 2" 2 "missing '## Executed Customer DPAs (Append-Only)' heading" \
  --register "$reg_bad_heading" --bindings "$bind_empty" assert-parity

reg_dup_heading="$SANDBOX/reg-dup-heading.md"
write_bytes "$reg_dup_heading" "$(printf '## Executed Customer DPAs (Append-Only)\n\n%s\n%s\n%s\n\n## Executed Customer DPAs (Append-Only)\n\n%s\n%s\n%s\n' "$HEADER" "$SEP" "$PLACEHOLDER" "$HEADER" "$SEP" "$PLACEHOLDER")"
assert_guard_rc "M4b: duplicate target heading exits 2" 2 "duplicate '## Executed Customer DPAs (Append-Only)' heading" \
  --register "$reg_dup_heading" --bindings "$bind_empty" assert-parity

reg_no_status_col="$SANDBOX/reg-no-status-col.md"
write_bytes "$reg_no_status_col" "$(printf '## Executed Customer DPAs (Append-Only)\n\n| Record ID | Notes |\n|---|---|\n| DPA-2026-001 | ok |\n')"
assert_guard_rc "M4c: missing Status header column exits 2" 2 "declare exactly one 'Record ID' and one 'Status' column" \
  --register "$reg_no_status_col" --bindings "$bind_empty" assert-parity

reg_html_comment="$SANDBOX/reg-html-comment.md"
write_bytes "$reg_html_comment" "$(printf '## Executed Customer DPAs (Append-Only)\n\n<!--\n%s\n-->\n%s\n%s\n%s\n' "$ROW_SIGNED" "$HEADER" "$SEP" "$PLACEHOLDER")"
assert_guard_rc "M4d: HTML comment inside section exits 2" 2 "HTML comment marker forbidden" \
  --register "$reg_html_comment" --bindings "$bind_empty" assert-parity

reg_html_wrap="$SANDBOX/reg-html-wrap.md"
write_bytes "$reg_html_wrap" "$(printf '<!--\n## Executed Customer DPAs (Append-Only)\n\n%s\n%s\n%s\n\n## Status Values\n-->\n' "$HEADER" "$SEP" "$ROW_SIGNED")"
assert_guard_rc "M4d2: HTML comment wrapping heading and table exits 2" 2 "heading is inside an HTML comment" \
  --register "$reg_html_wrap" --bindings "$bind_one" assert-parity

reg_html_fence_desync="$SANDBOX/reg-html-fence-desync.md"
python3 -I - "$reg_html_fence_desync" "$HEADER" "$SEP" "$ROW_TERM_DELETED_DECOY" "$ROW_SIGNED" <<'PY'
import sys
out, hdr, sep, row_dead, row_live = sys.argv[1:]
# Per CommonMark §4.6, ``` inside <!-- ... --> is literal comment text, NOT a fence opener.
# The real table is terminated-deleted; the active row is inside a real fenced code block.
content = (
    "<!--\n```\n-->\n\n"
    "## Executed Customer DPAs (Append-Only)\n\n"
    + hdr + "\n" + sep + "\n" + row_dead + "\n\n"
    "## Status Values\n\n"
    "```markdown\n-->\n## Executed Customer DPAs (Append-Only)\n\n"
    + hdr + "\n" + sep + "\n" + row_live + "\n```\n"
)
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4d3: code fence inside HTML comment cannot desync parser onto decoy fenced active table (rc=1)" 1 \
  "1 committed Gate-A binding record(s) lack an admissible" \
  --register "$reg_html_fence_desync" --bindings "$bind_one" assert-parity

reg_fenced_spoof="$SANDBOX/reg-fenced-spoof.md"
python3 -I - "$reg_fenced_spoof" "$HEADER" "$SEP" "$ROW_SIGNED" "$PLACEHOLDER" <<'PY'
import sys
out, hdr, sep, row_s, ph = sys.argv[1:]
content = (
    "## Executed Customer DPAs (Append-Only)\n\n"
    "```markdown\n" + hdr + "\n" + sep + "\n" + row_s + "\n```\n\n"
    "~~~markdown\n" + hdr + "\n" + sep + "\n" + row_s + "\n~~~\n\n"
    "````markdown\n```\n" + hdr + "\n" + sep + "\n" + row_s + "\n````\n\n"
    + hdr + "\n" + sep + "\n" + ph + "\n"
)
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4e: 3/4-backtick & tilde fenced code blocks ignored (spoofed row does not satisfy bind_one, rc=1)" 1 \
  "1 committed Gate-A binding record(s) lack an admissible" \
  --register "$reg_fenced_spoof" --bindings "$bind_one" assert-parity
assert_guard_rc "M4f: 3/4-backtick & tilde fenced code blocks with empty [] still pass (rc=0)" 0 \
  "customer-dpa-register-parity:ok records=0 admissible=0" \
  --register "$reg_fenced_spoof" --bindings "$bind_empty" assert-parity

reg_unclosed_fence="$SANDBOX/reg-unclosed-fence.md"
python3 -I - "$reg_unclosed_fence" "$HEADER" "$SEP" "$PLACEHOLDER" <<'PY'
import sys
out, hdr, sep, ph = sys.argv[1:]
content = "## Executed Customer DPAs (Append-Only)\n\n" + hdr + "\n" + sep + "\n" + ph + "\n\n```markdown\nnever closed\n"
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4e2: unclosed fenced code block inside section exits 2" 2 "unclosed fenced code block" \
  --register "$reg_unclosed_fence" --bindings "$bind_empty" assert-parity

reg_inline_backtick="$SANDBOX/reg-inline-backtick.md"
python3 -I - "$reg_inline_backtick" "$HEADER" "$SEP" "$ROW_SIGNED" <<'PY'
import sys
out, hdr, sep, row_s = sys.argv[1:]
# CommonMark §4.5: ```foo``` is an inline code span (backtick in info string), NOT a fence opener.
content = "## Executed Customer DPAs (Append-Only)\n\n```inline-code-span```\n\n" + hdr + "\n" + sep + "\n" + row_s + "\n"
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4e3: CommonMark inline triple-backtick span does not enter fence mode (rc=0)" 0 \
  "customer-dpa-register-parity:ok records=1 admissible=1" \
  --register "$reg_inline_backtick" --bindings "$bind_one" assert-parity

reg_fence_in_table="$SANDBOX/reg-fence-in-table.md"
python3 -I - "$reg_fence_in_table" "$HEADER" "$SEP" "$ROW_SIGNED" "$ROW_ACTIVE" <<'PY'
import sys
out, hdr, sep, r1, r2 = sys.argv[1:]
content = "## Executed Customer DPAs (Append-Only)\n\n" + hdr + "\n" + sep + "\n" + r1 + "\n```\nbreak\n```\n" + r2 + "\n"
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4e4: fenced code block splitting pipe table exits 2" 2 "multiple tables or stray pipe row" \
  --register "$reg_fence_in_table" --bindings "$bind_empty" assert-parity

reg_h3_second_table="$SANDBOX/reg-h3-second.md"
python3 -I - "$reg_h3_second_table" "$HEADER" "$SEP" "$PLACEHOLDER" "$ROW_SIGNED" <<'PY'
import sys
out, hdr, sep, ph, row_s = sys.argv[1:]
content = (
    "## Executed Customer DPAs (Append-Only)\n\n"
    + hdr + "\n" + sep + "\n" + ph + "\n\n"
    + "### Hidden Table\n\n"
    + hdr + "\n" + sep + "\n" + row_s + "\n"
)
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4g: H3 subsection hiding second table exits 2" 2 "multiple tables or stray pipe row" \
  --register "$reg_h3_second_table" --bindings "$bind_empty" assert-parity

reg_bom="$SANDBOX/reg-bom.md"
python3 -I - "$reg_bom" "$HEADER" "$SEP" "$PLACEHOLDER" <<'PY'
import sys
out, hdr, sep, ph = sys.argv[1:]
raw = "\ufeff## Executed Customer DPAs (Append-Only)\n\n" + hdr + "\n" + sep + "\n" + ph + "\n"
with open(out, "wb") as fh:
    fh.write(raw.encode("utf-8"))
PY
assert_guard_rc "M4h: UTF-8 BOM in register exits 2" 2 "contains UTF-8 BOM" \
  --register "$reg_bom" --bindings "$bind_empty" assert-parity

reg_lone_cr="$SANDBOX/reg-lone-cr.md"
python3 -I - "$reg_lone_cr" "$HEADER" "$SEP" "$PLACEHOLDER" <<'PY'
import sys
out, hdr, sep, ph = sys.argv[1:]
raw = "## Executed Customer DPAs (Append-Only)\r" + hdr + "\n" + sep + "\n" + ph + "\n"
with open(out, "wb") as fh:
    fh.write(raw.encode("utf-8"))
PY
assert_guard_rc "M4i: lone CR in register exits 2" 2 "contains lone carriage return" \
  --register "$reg_lone_cr" --bindings "$bind_empty" assert-parity

reg_crlf="$SANDBOX/reg-crlf.md"
python3 -I - "$reg_crlf" "$HEADER" "$SEP" "$ROW_SIGNED" <<'PY'
import sys
out, hdr, sep, row_s = sys.argv[1:]
raw = "## Executed Customer DPAs (Append-Only)\r\n\r\n" + hdr + "\r\n" + sep + "\r\n" + row_s + "\r\n"
with open(out, "wb") as fh:
    fh.write(raw.encode("utf-8"))
PY
assert_guard_rc "M4i2: valid CRLF line endings positive control passes (rc=0)" 0 \
  "customer-dpa-register-parity:ok records=1 admissible=1" \
  --register "$reg_crlf" --bindings "$bind_one" assert-parity

reg_col_mismatch="$SANDBOX/reg-col-mismatch.md"
make_reg "$reg_col_mismatch" "| DPA-2026-001 | short-row | dpa-signed |"
assert_guard_rc "M4j: row column-count mismatch exits 2" 2 "column count mismatch" \
  --register "$reg_col_mismatch" --bindings "$bind_empty" assert-parity

reg_double_bs_pipe="$SANDBOX/reg-double-bs-pipe.md"
make_reg "$reg_double_bs_pipe" '| DPA-2026-001 | synth-partner-a | Synth A SAS (FR) | v1 | DPA-A | ZDR | 2026-12-21 | 2026-12-21 | P-4 | dpa-signed | splits on \\| extra col |'
assert_guard_rc "M4j2: escaped backslash before pipe (\\\\|) splits into extra column and exits 2" 2 "column count mismatch" \
  --register "$reg_double_bs_pipe" --bindings "$bind_empty" assert-parity

reg_missing_outer_pipe="$SANDBOX/reg-missing-pipe.md"
make_reg "$reg_missing_outer_pipe" "| DPA-2026-001 | a | b | c | d | e | f | g | h | dpa-signed | missing trailing pipe"
assert_guard_rc "M4k: row missing trailing unescaped pipe exits 2" 2 "missing leading or trailing unescaped pipe" \
  --register "$reg_missing_outer_pipe" --bindings "$bind_empty" assert-parity

reg_placeholder_coexist="$SANDBOX/reg-placeholder-coexist.md"
make_reg "$reg_placeholder_coexist" "$PLACEHOLDER" "$ROW_SIGNED"
assert_guard_rc "M4l: placeholder coexisting with real row exits 2" 2 "placeholder row cannot coexist" \
  --register "$reg_placeholder_coexist" --bindings "$bind_empty" assert-parity

reg_placeholder_dirty="$SANDBOX/reg-placeholder-dirty.md"
make_reg "$reg_placeholder_dirty" "| _(none yet — 0 signed rows)_ | | | | | | | | | dpa-signed | |"
assert_guard_rc "M4m: placeholder row with non-empty sibling cell exits 2" 2 "placeholder row must not contain non-empty sibling cells" \
  --register "$reg_placeholder_dirty" --bindings "$bind_empty" assert-parity

reg_placeholder_dup="$SANDBOX/reg-placeholder-dup.md"
make_reg "$reg_placeholder_dup" "$PLACEHOLDER" "$PLACEHOLDER"
assert_guard_rc "M4m2: duplicate placeholder rows exit 2" 2 "duplicate placeholder rows" \
  --register "$reg_placeholder_dup" --bindings "$bind_empty" assert-parity

reg_placeholder_wrong_col="$SANDBOX/reg-placeholder-wrong-col.md"
make_reg "$reg_placeholder_wrong_col" "| | | | | | | | | | _(none yet — 0 signed rows)_ | |"
assert_guard_rc "M4m3: placeholder planted in Status column exits 2" 2 "placeholder token must appear only in the Record ID column" \
  --register "$reg_placeholder_wrong_col" --bindings "$bind_empty" assert-parity

reg_unknown_status="$SANDBOX/reg-unknown-status.md"
make_reg "$reg_unknown_status" "$ROW_UNKNOWN_STATUS"
assert_guard_rc "M4n: unknown Status value in register exits 2" 2 "unknown Status value in register: pending-review" \
  --register "$reg_unknown_status" --bindings "$bind_empty" assert-parity

reg_blank_evidence="$SANDBOX/reg-blank-evidence.md"
make_reg "$reg_blank_evidence" "$ROW_BLANK_EVIDENCE"
assert_guard_rc "M4n2: blank mandatory legal-evidence column in executed row exits 2" 2 \
  "mandatory register column 'Legal Entity & Jurisdiction' is blank" \
  --register "$reg_blank_evidence" --bindings "$bind_empty" assert-parity

reg_bad_sep="$SANDBOX/reg-bad-sep.md"
python3 -I - "$reg_bad_sep" "$HEADER" "$PLACEHOLDER" <<'PY'
import sys
out, hdr, ph = sys.argv[1:]
content = "## Executed Customer DPAs (Append-Only)\n\n" + hdr + "\n|---|---|---|---|---|---|---|---|---|---|not-a-sep|\n" + ph + "\n"
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4o: invalid table separator row exits 2" 2 "separator row is invalid" \
  --register "$reg_bad_sep" --bindings "$bind_empty" assert-parity

reg_fm_drift="$SANDBOX/reg-fm-drift.md"
python3 -I - "$reg_fm_drift" "$HEADER" "$SEP" "$ROW_SIGNED" <<'PY'
import sys
out, hdr, sep, row_s = sys.argv[1:]
content = "---\nexecuted_rows: 0\nnot_yet_executed: true\n---\n\n## Executed Customer DPAs (Append-Only)\n\n" + hdr + "\n" + sep + "\n" + row_s + "\n"
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4p: frontmatter executed_rows drift exits 2" 2 "frontmatter executed_rows (0) disagrees with parsed row count (1)" \
  --register "$reg_fm_drift" --bindings "$bind_one" assert-parity

reg_fm_nye_drift="$SANDBOX/reg-fm-nye-drift.md"
python3 -I - "$reg_fm_nye_drift" "$HEADER" "$SEP" "$ROW_SIGNED" <<'PY'
import sys
out, hdr, sep, row_s = sys.argv[1:]
content = "---\nexecuted_rows: 1\nnot_yet_executed: true\n---\n\n## Executed Customer DPAs (Append-Only)\n\n" + hdr + "\n" + sep + "\n" + row_s + "\n"
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4p2: frontmatter not_yet_executed drift exits 2" 2 "frontmatter not_yet_executed (true) disagrees with parsed row count (1)" \
  --register "$reg_fm_nye_drift" --bindings "$bind_one" assert-parity

reg_fm_unclosed="$SANDBOX/reg-fm-unclosed.md"
python3 -I - "$reg_fm_unclosed" "$HEADER" "$SEP" "$PLACEHOLDER" <<'PY'
import sys
out, hdr, sep, ph = sys.argv[1:]
content = "---\nexecuted_rows: 0\n\n## Executed Customer DPAs (Append-Only)\n\n" + hdr + "\n" + sep + "\n" + ph + "\n"
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4p3: unclosed YAML frontmatter exits 2" 2 "unclosed YAML frontmatter" \
  --register "$reg_fm_unclosed" --bindings "$bind_empty" assert-parity

reg_fm_blank="$SANDBOX/reg-fm-blank.md"
python3 -I - "$reg_fm_blank" "$HEADER" "$SEP" "$PLACEHOLDER" <<'PY'
import sys
out, hdr, sep, ph = sys.argv[1:]
content = "---\nexecuted_rows:\n---\n\n## Executed Customer DPAs (Append-Only)\n\n" + hdr + "\n" + sep + "\n" + ph + "\n"
with open(out, "wb") as fh:
    fh.write(content.encode("utf-8"))
PY
assert_guard_rc "M4p4: blank frontmatter executed_rows exits 2" 2 "frontmatter executed_rows must be a non-negative integer" \
  --register "$reg_fm_blank" --bindings "$bind_empty" assert-parity

reg_dir="$SANDBOX/reg-dir"
mkdir -p "$reg_dir"
assert_guard_rc "M4q: non-regular file (directory) register exits 2" 2 "not a regular file" \
  --register "$reg_dir" --bindings "$bind_empty" assert-parity

reg_symlink="$SANDBOX/reg-symlink.md"
ln -s "$reg_empty" "$reg_symlink"
assert_guard_rc "M4r: symlinked register file rejected via O_NOFOLLOW (rc=2)" 2 "cannot open register as regular non-symlink file" \
  --register "$reg_symlink" --bindings "$bind_empty" assert-parity

reg_dup_case="$SANDBOX/reg-dup-case.md"
ROW_SIGNED_LOWER='| dpa-2026-001 | synth-partner-dup | Synth Dup SAS (FR) | v1 | DPA-DUP | ZDR | 2026-12-21 | 2026-12-21 | P-4 | active | dup |'
make_reg "$reg_dup_case" "$ROW_SIGNED" "$ROW_SIGNED_LOWER"
assert_guard_rc "M5a: case-insensitive duplicate Record ID in register exits 2" 2 "duplicate Record ID in register (case-insensitive)" \
  --register "$reg_dup_case" --bindings "$bind_empty" assert-parity

# --- Guard 1 Row 5: JSON validation (pure numeric, prototype key, case-dup, NaN, object root, trailing \n) ---
bind_numeric="$SANDBOX/bind-numeric.json"
write_bytes "$bind_numeric" '["145963795"]'
assert_guard_rc "M5b: pure-numeric Record ID in bindings JSON exits 2" 2 "invalid Record ID in bindings JSON" \
  --register "$reg_empty" --bindings "$bind_numeric" assert-parity

bind_proto="$SANDBOX/bind-proto.json"
write_bytes "$bind_proto" '["constructor"]'
assert_guard_rc "M5c: prototype key 'constructor' in bindings JSON exits 2" 2 "invalid Record ID in bindings JSON" \
  --register "$reg_empty" --bindings "$bind_proto" assert-parity

bind_case_dup="$SANDBOX/bind-case-dup.json"
write_bytes "$bind_case_dup" '["DPA-2026-001","dpa-2026-001"]'
assert_guard_rc "M5d: case-insensitive duplicate Record ID in bindings JSON exits 2" 2 "duplicate Record ID in bindings JSON (case-insensitive)" \
  --register "$reg_good" --bindings "$bind_case_dup" assert-parity

bind_nan="$SANDBOX/bind-nan.json"
write_bytes "$bind_nan" '[NaN]'
assert_guard_rc "M5e: NaN in bindings JSON exits 2" 2 "bindings JSON is malformed" \
  --register "$reg_empty" --bindings "$bind_nan" assert-parity

bind_obj="$SANDBOX/bind-obj.json"
write_bytes "$bind_obj" '{}'
assert_guard_rc "M5f: non-array bindings JSON root exits 2" 2 "bindings JSON root must be a JSON array" \
  --register "$reg_empty" --bindings "$bind_obj" assert-parity

bind_trailing_nl="$SANDBOX/bind-trailing-nl.json"
write_bytes "$bind_trailing_nl" '["DPA-2026-001\n"]'
assert_guard_rc "M5g: JSON-escaped trailing newline in Record ID exits 2 (\\Z anchor)" 2 "invalid Record ID in bindings JSON" \
  --register "$reg_good" --bindings "$bind_trailing_nl" assert-parity

# --- CLI validation (exit 2) ---
assert_guard_rc "CLI1: unknown flag exits 2" 2 "unknown option: --bogus" --bogus assert-parity
assert_guard_rc "CLI2: check-record with pure-numeric ID exits 2" 2 "invalid Record ID in CLI check-record <RECORD_ID>" \
  --register "$reg_good" check-record 145963795
assert_guard_rc "CLI3: check-record with trailing newline exits 2 (\\Z anchor)" 2 "invalid Record ID in CLI check-record <RECORD_ID>" \
  --register "$reg_good" check-record $'DPA-2026-001\n'
assert_guard_rc "CLI4: missing register file exits 2" 2 "cannot open register as regular non-symlink file" \
  --register "$SANDBOX/does-not-exist.md" --bindings "$bind_empty" assert-parity

# --- Self-mutation battery (proves assertions catch a broken guard copy) ---
mut_guard_admissible="$SANDBOX/mut-guard-admissible.sh"
sed 's/ADMISSIBLE_STATUSES = {"dpa-signed", "active"}/ADMISSIBLE_STATUSES = {"dpa-signed", "active", "terminated-deletion-pending"}/' "$GUARD" > "$mut_guard_admissible"
chmod +x "$mut_guard_admissible"
cases=$((cases + 1))
mut1_rc=0
bash "$mut_guard_admissible" --register "$reg_second_term" --bindings "$bind_two" assert-parity >/dev/null 2>&1 || mut1_rc=$?
if [[ "$mut1_rc" -eq 0 ]]; then
  pass "SELF1: mutated guard admitting terminated-deletion-pending flips M2 to rc=0 (M2 kills the mutant)"
else
  fail "SELF1: expected mutated guard to exit 0 so M2 proves mutation kill, got rc=$mut1_rc"
fi

mut_guard_anchor="$SANDBOX/mut-guard-anchor.sh"
sed 's/\\Z")/$")/' "$GUARD" > "$mut_guard_anchor"
chmod +x "$mut_guard_anchor"
cases=$((cases + 1))
mut2_rc=0
bash "$mut_guard_anchor" --register "$reg_good" --bindings "$bind_trailing_nl" assert-parity >/dev/null 2>&1 || mut2_rc=$?
if [[ "$mut2_rc" -eq 1 ]]; then
  pass "SELF2: mutated guard using \$ instead of \\Z downgrades M5g from rc=2 to rc=1 (M5g kills the mutant)"
else
  fail "SELF2: expected mutated guard to exit 1 instead of 2, got rc=$mut2_rc"
fi

MIN_CASES=56
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] anti-vacuity floor: only %d/%d cases ran\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi

if (( passes + fails != cases )); then
  printf '[FATAL] accounting conservation violated: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi

echo "=== customer-dpa-register-guard.test.sh: $passes/$cases passed, $fails failed ==="
if [[ "$fails" -ne 0 ]]; then
  exit 1
fi
