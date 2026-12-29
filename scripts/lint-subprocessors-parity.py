#!/usr/bin/env python3
"""CI parity guard for public sub-processor disclosures (Wave 3A-1, Ref #13980 / #4350).

Enforces five invariants between internal `knowledge-base/legal/compliance-posture.md`
(`## Vendor DPA Status`), canonical `docs/legal/sub-processors.md`, and Eleventy mirror
`plugins/soleur/docs/pages/legal/sub-processors.md`:

  1. Non-vacuity floors (`>= 14` posture vendors, `>= 8` public rows).
  2. Strict 1:1 bidirectional vendor bijection and duplicate-row rejection.
  3. Status-class-specific non-overclaim on open & auto DPAs (`NOT EXECUTED` cannot
     soften to `pending`/`in progress`; open DPAs cannot claim execution; `AUTO`
     cannot claim bilateral `Signed`).
  4. Zero internal-artifact leakage across both canonical and mirror files.
  5. Buttondown LLC EU SCCs Module 2 honesty (never affirmative EU-US DPF).

Exit codes:
  0  Clean parity. Prints `SUBPROCESSORS_PARITY_OK posture=<N> public=<M>`.
  1  One or more invariant violations.
  2  Missing/unreadable/symlink/non-UTF-8 file or unparseable markdown table structure.
"""

from __future__ import annotations

import argparse
import os
import re
import stat
import sys
from pathlib import Path

_SCRIPT_DIR = Path(__file__).resolve().parent
_REPO_ROOT = _SCRIPT_DIR.parent
sys.path.insert(0, str(_SCRIPT_DIR / "lib"))

from encryption_posture.guards_providers import (  # noqa: E402
    _MD_SEP_CELL_RE,
    _clean_md_cell,
    _classify_dpa_status,
    _parse_md_section_table,
    _split_md_table_row,
    _strip_md_comments_and_fences,
    _vendor_names_match,
)

MIN_POSTURE_ROWS = 14
MIN_PUBLIC_ROWS = 8
MIN_PUBLIC_COLS = 5

_NEGATED_OVERCLAIM_RE = re.compile(
    r"\b(?:not(?:\s+yet)?|no)\s+(?:(?:Art\.|[A-Za-z0-9()/-]+)\s+){0,4}?"
    r"(?:signed|countersigned|executed|auto[\s-]?(?:incorporated|accepted)|active\s+dpa|in\s+force|in\s+place)\b",
    re.IGNORECASE,
)
_OVERCLAIM_RE = re.compile(
    r"\bsigned\b|\bcountersigned\b|\bexecuted\b|\bauto[\s-]?(?:incorporated|accepted)\b|\bactive\s+dpa\b|\bin\s+force\b|\bin\s+place\b",
    re.IGNORECASE,
)
_SIGNED_OVERCLAIM_RE = re.compile(r"\b(?:signed|countersigned)\b", re.IGNORECASE)
_NOT_EXECUTED_CUE_RE = re.compile(r"\b(?:not\s+(?:yet\s+)?executed|execution\s+open)\b", re.IGNORECASE)
_PENDING_SOFTEN_RE = re.compile(r"(?<!not\s)\bpending\b|\bin\s+progress\b", re.IGNORECASE)
_PENDING_CUE_RE = re.compile(
    r"(?<!not\s)\bpending\b|\bnot\s+(?:yet\s+)?executed\b|\bexecution\s+open\b|\bin\s+progress\b",
    re.IGNORECASE,
)

_INTERNAL_ARTIFACT_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("issue/PR ref", re.compile(r"(?<![A-Za-z0-9/&])#\d+\b")),
    ("PR ref", re.compile(r"\bPR\s*#\d+\b", re.IGNORECASE)),
    ("repo-qualified issue ref", re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#\d+\b")),
    (
        "GitHub issue/PR URL",
        re.compile(r"github\.com/jikig-ai/soleur/(?:issues|pull)/\d+", re.IGNORECASE),
    ),
    ("ADR ref", re.compile(r"\bADR-\d+\b", re.IGNORECASE)),
    ("TBD placeholder", re.compile(r"\bTBD\b", re.IGNORECASE)),
    ("TODO placeholder", re.compile(r"\bTODO\b", re.IGNORECASE)),
    ("knowledge-base path", re.compile(r"knowledge-base/", re.IGNORECASE)),
    (
        "internal hostname",
        re.compile(
            r"\bsoleur-(?:web-(?:platform|\d+)|git-data|registry|inngest|bastion)\b",
            re.IGNORECASE,
        ),
    ),
    (
        "private network IP",
        re.compile(r"\b(?:10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])|192\.168)\.\d{1,3}\.\d{1,3}\b"),
    ),
    (
        "Better Stack ingest/source ID",
        re.compile(r"(?:\bs)?(?:2457081|2734275|2868384)\b|betterstackdata\.com", re.IGNORECASE),
    ),
)

_NEGATED_DPF_RE = re.compile(
    r"\b(?:not|no|never|without)\s+(?:(?:certified\s+under|relying\s+on|a)\s+)?"
    r"(?:EU[\s\-\u2013/]?US\s+)?(?:DPF|Data\s+Privacy\s+Framework)\b",
    re.IGNORECASE,
)
_AFFIRMATIVE_DPF_RE = re.compile(r"\bDPF\b|\bData\s+Privacy\s+Framework\b", re.IGNORECASE)


def _has_symlink_ancestor_under_repo(path: Path) -> bool:
    """Reject intermediate symlinks when reading files located inside the repo."""
    abs_path = Path(os.path.abspath(str(path)))
    try:
        rel = abs_path.relative_to(_REPO_ROOT)
    except ValueError:
        return False
    cur = _REPO_ROOT
    for part in rel.parts:
        cur = cur / part
        if cur.is_symlink():
            return True
    return False


def _read_regular_file(path: Path, label: str) -> tuple[str | None, str | None]:
    if _has_symlink_ancestor_under_repo(path):
        return None, f"{label} traverses a symlink under repo root: {path}"
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    fd: int | None = None
    try:
        fd = os.open(str(path), flags)
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            return None, f"{label} is not a regular file: {path}"
        with os.fdopen(fd, "r", encoding="utf-8") as fh:
            fd = None
            return fh.read(), None
    except (OSError, UnicodeDecodeError) as exc:
        return None, f"cannot read {label} ({path}): {exc}"
    finally:
        if fd is not None:
            os.close(fd)


def _parse_public_tables(text: str) -> tuple[list[dict[str, str]] | None, str | None]:
    """Parse all GFM pipe tables (with or without leading pipes) in canonical sub-processors.md."""
    cleaned = _strip_md_comments_and_fences(text)
    lines = cleaned.splitlines()
    tables: list[list[str]] = []
    cur: list[str] = []
    for ln in lines:
        if "|" in ln:
            cur.append(ln)
        else:
            if cur:
                tables.append(cur)
                cur = []
    if cur:
        tables.append(cur)

    # Filter out single-line non-table prose containing `|` (e.g., `Effective ... | Last Updated ...`)
    # while preserving any block that starts with `|` or has >= 2 pipe lines (so malformed tables fail closed).
    table_blocks = [
        blk
        for blk in tables
        if len(blk) >= 2 or blk[0].strip().startswith("|")
    ]
    if not table_blocks:
        return None, "no markdown tables found in public sub-processors document"

    rows: list[dict[str, str]] = []
    for tbl_idx, tbl in enumerate(table_blocks, start=1):
        if len(tbl) < 3:
            return None, f"table {tbl_idx} in public sub-processors document has 0 data rows"
        headers = [_clean_md_cell(c) for c in _split_md_table_row(tbl[0])]
        if len(headers) < MIN_PUBLIC_COLS:
            return (
                None,
                f"table {tbl_idx} has {len(headers)} column(s), expected >= {MIN_PUBLIC_COLS}",
            )
        if len({h.lower() for h in headers}) != len(headers):
            return None, f"duplicate column header in public table {tbl_idx}"
        sep_cells = _split_md_table_row(tbl[1])
        if len(sep_cells) != len(headers) or not all(
            _MD_SEP_CELL_RE.fullmatch(c.strip()) for c in sep_cells
        ):
            return None, f"invalid markdown separator row in public table {tbl_idx}"

        vendor_col = next(
            (h for h in headers if h.lower() in {"sub-processor", "subprocessor", "vendor", "provider"}),
            None,
        )
        transfer_col = next((h for h in headers if "transfer" in h.lower()), None)
        status_col = next(
            (
                h
                for h in headers
                if h not in {vendor_col, transfer_col}
                and ("dpa" in h.lower() or "status" in h.lower())
            ),
            None,
        )
        if not vendor_col or not transfer_col or not status_col:
            return (
                None,
                f"table {tbl_idx} missing distinct Sub-processor / Transfer / DPA Status columns (got {headers})",
            )

        for row_idx, raw_row in enumerate(tbl[2:], start=1):
            cells = _split_md_table_row(raw_row)
            if len(cells) != len(headers):
                return (
                    None,
                    f"table {tbl_idx} row {row_idx} has {len(cells)} cell(s), expected {len(headers)}",
                )
            mapped = {headers[k]: _clean_md_cell(cells[k]) for k in range(len(headers))}
            rows.append(
                {
                    "vendor": mapped[vendor_col],
                    "status": mapped[status_col],
                    "all_text": " | ".join(mapped.values()),
                }
            )
    return rows, None


def _check_status_cell(p_vendor: str, p_status: str, status_cell: str, fails: list[str]) -> None:
    scrubbed = _NEGATED_OVERCLAIM_RE.sub("", status_cell)
    if p_status == "not-executed":
        over = _OVERCLAIM_RE.search(scrubbed)
        if over:
            fails.append(
                f"FAIL: open DPA vendor '{p_vendor}' (posture={p_status}) overclaims "
                f"'{over.group(0)}' in public status cell: {status_cell!r}"
            )
        soften = _PENDING_SOFTEN_RE.search(status_cell)
        if soften:
            fails.append(
                f"FAIL: unexecuted DPA vendor '{p_vendor}' (posture=not-executed) softens "
                f"status with '{soften.group(0)}' in public status cell: {status_cell!r}"
            )
        if not _NOT_EXECUTED_CUE_RE.search(status_cell):
            fails.append(
                f"FAIL: unexecuted DPA vendor '{p_vendor}' (posture=not-executed) lacks an "
                f"explicit open/pending cue (expected 'Not executed' / 'execution open'): {status_cell!r}"
            )
    elif p_status in {"pending", "auto-verification-pending"}:
        over = _OVERCLAIM_RE.search(scrubbed)
        if over:
            fails.append(
                f"FAIL: open DPA vendor '{p_vendor}' (posture={p_status}) overclaims "
                f"'{over.group(0)}' in public status cell: {status_cell!r}"
            )
        if not _PENDING_CUE_RE.search(status_cell):
            fails.append(
                f"FAIL: open DPA vendor '{p_vendor}' (posture={p_status}) lacks an explicit "
                f"open/pending cue in public status cell: {status_cell!r}"
            )
    elif p_status == "auto":
        if not status_cell.strip():
            fails.append(
                f"FAIL: auto DPA vendor '{p_vendor}' has an empty public status cell"
            )
        else:
            signed_over = _SIGNED_OVERCLAIM_RE.search(scrubbed)
            if signed_over:
                fails.append(
                    f"FAIL: auto DPA vendor '{p_vendor}' (posture=auto) overclaims "
                    f"'{signed_over.group(0)}' (bilateral execution) in public status cell: {status_cell!r}"
                )
            not_exec = _NOT_EXECUTED_CUE_RE.search(status_cell)
            if not_exec:
                fails.append(
                    f"FAIL: auto DPA vendor '{p_vendor}' (posture=auto) contradicts status with "
                    f"'{not_exec.group(0)}' in public status cell: {status_cell!r}"
                )
    elif p_status == "signed":
        if not status_cell.strip():
            fails.append(
                f"FAIL: signed DPA vendor '{p_vendor}' has an empty public status cell"
            )
        else:
            not_exec = _NOT_EXECUTED_CUE_RE.search(status_cell)
            if not_exec:
                fails.append(
                    f"FAIL: signed DPA vendor '{p_vendor}' (posture=signed) contradicts status with "
                    f"'{not_exec.group(0)}' in public status cell: {status_cell!r}"
                )


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Verify public sub-processors parity.")
    parser.add_argument(
        "--posture",
        type=Path,
        default=_REPO_ROOT / "knowledge-base/legal/compliance-posture.md",
        help="Path to compliance-posture.md",
    )
    parser.add_argument(
        "--public",
        type=Path,
        default=_REPO_ROOT / "docs/legal/sub-processors.md",
        help="Path to canonical docs/legal/sub-processors.md",
    )
    parser.add_argument(
        "--mirror",
        type=Path,
        default=_REPO_ROOT / "plugins/soleur/docs/pages/legal/sub-processors.md",
        help="Path to Eleventy mirror plugins/soleur/docs/pages/legal/sub-processors.md",
    )
    args = parser.parse_args(argv)

    posture_text, err = _read_regular_file(args.posture, "posture file")
    if err is not None or posture_text is None:
        print(f"ERROR: {err}", file=sys.stderr)
        return 2

    public_text, err = _read_regular_file(args.public, "public sub-processors file")
    if err is not None or public_text is None:
        print(f"ERROR: {err}", file=sys.stderr)
        return 2

    mirror_text, err = _read_regular_file(args.mirror, "mirror sub-processors file")
    if err is not None or mirror_text is None:
        print(f"ERROR: {err}", file=sys.stderr)
        return 2

    posture_rows, cp_err = _parse_md_section_table(
        posture_text, "Vendor DPA Status", ("Vendor", "DPA Status")
    )
    if cp_err is not None or posture_rows is None:
        print(f"ERROR: failed to parse Vendor DPA Status table: {cp_err}", file=sys.stderr)
        return 2

    public_rows, pub_err = _parse_public_tables(public_text)
    if pub_err is not None or public_rows is None:
        print(f"ERROR: failed to parse public sub-processors table: {pub_err}", file=sys.stderr)
        return 2

    fails: list[str] = []

    # Invariant 1: Non-vacuity floors
    if len(posture_rows) < MIN_POSTURE_ROWS:
        fails.append(
            f"FAIL: posture table has {len(posture_rows)} row(s), fewer than {MIN_POSTURE_ROWS} floor"
        )
    if len(public_rows) < MIN_PUBLIC_ROWS:
        fails.append(
            f"FAIL: public sub-processors table has {len(public_rows)} row(s), fewer than {MIN_PUBLIC_ROWS} floor"
        )

    # Deduplicate and classify posture vendors
    posture_vendors: list[tuple[str, str]] = []
    seen_posture: set[str] = set()
    for r in posture_rows:
        v = r["Vendor"]
        if v.lower() in seen_posture:
            fails.append(f"FAIL: duplicate vendor in compliance-posture.md: '{v}'")
            continue
        seen_posture.add(v.lower())
        status_cls = _classify_dpa_status(r["DPA Status"])
        if status_cls is None:
            fails.append(
                f"FAIL: unrecognized DPA Status leading token for '{v}': {r['DPA Status']!r}"
            )
            continue
        posture_vendors.append((v, status_cls))

    # Deduplicate public vendors (exact case-folded first; fuzzy alias duplicates rejected
    # unless BOTH distinct names also exist in compliance-posture.md)
    posture_lower_set = {v.lower() for v, _ in posture_vendors}
    seen_public: list[str] = []
    deduped_public: list[dict[str, str]] = []
    for pr in public_rows:
        pv = pr["vendor"]
        exact_dup = next((ex for ex in seen_public if ex.lower() == pv.lower()), None)
        if exact_dup is not None:
            fails.append(f"FAIL: duplicate vendor in public sub-processors.md: '{pv}' (matches '{exact_dup}')")
            continue
        fuzzy_dup = next(
            (
                ex
                for ex in seen_public
                if _vendor_names_match(pv, ex)
                and not (pv.lower() in posture_lower_set and ex.lower() in posture_lower_set)
            ),
            None,
        )
        if fuzzy_dup is not None:
            fails.append(f"FAIL: duplicate vendor in public sub-processors.md: '{pv}' (matches '{fuzzy_dup}')")
            continue
        seen_public.append(pv)
        deduped_public.append(pr)

    # Invariant 2 & 3: Strict 1:1 bijection + status-class non-overclaim
    claimed_public: dict[int, str] = {}
    for p_vendor, p_status in posture_vendors:
        exact_matches = [
            idx for idx, pr in enumerate(deduped_public) if pr["vendor"].lower() == p_vendor.lower()
        ]
        if exact_matches:
            matches = exact_matches
        else:
            matches = [
                idx for idx, pr in enumerate(deduped_public) if _vendor_names_match(p_vendor, pr["vendor"])
            ]
        if not matches:
            fails.append(
                f"FAIL: vendor '{p_vendor}' in compliance-posture.md is missing from docs/legal/sub-processors.md"
            )
            continue
        if len(matches) > 1:
            matched_names = [deduped_public[m]["vendor"] for m in matches]
            fails.append(
                f"FAIL: ambiguous 1-to-many vendor match for '{p_vendor}' in docs/legal/sub-processors.md: {matched_names}"
            )
            continue
        idx = matches[0]
        if idx in claimed_public:
            fails.append(
                f"FAIL: many-to-one vendor collision on public row '{deduped_public[idx]['vendor']}': "
                f"already matched by '{claimed_public[idx]}', also matched by '{p_vendor}'"
            )
            continue
        claimed_public[idx] = p_vendor
        _check_status_cell(p_vendor, p_status, deduped_public[idx]["status"], fails)

    for idx, pr in enumerate(deduped_public):
        if idx not in claimed_public:
            fails.append(
                f"FAIL: unlisted vendor '{pr['vendor']}' in docs/legal/sub-processors.md "
                "has no matching row in compliance-posture.md '## Vendor DPA Status'"
            )

    # Invariant 4: Zero internal-artifact leakage on canonical AND mirror
    for label, content in (("canonical", public_text), ("mirror", mirror_text)):
        for pat_name, pat in _INTERNAL_ARTIFACT_PATTERNS:
            m = pat.search(content)
            if m:
                fails.append(
                    f"FAIL: internal-artifact leakage ({pat_name}) in {label} sub-processors.md: {m.group(0)!r}"
                )

    # Invariant 5: Buttondown EU SCCs Module 2 honesty (never affirmative DPF)
    for pr in deduped_public:
        if _vendor_names_match("Buttondown", pr["vendor"]):
            scrubbed = _NEGATED_DPF_RE.sub("", pr["all_text"])
            m = _AFFIRMATIVE_DPF_RE.search(scrubbed)
            if m:
                fails.append(
                    f"FAIL: Buttondown row carries affirmative DPF claim ({m.group(0)!r}); "
                    "Buttondown is EU SCCs Module 2 ONLY (never EU-US DPF)"
                )

    if fails:
        for line in fails:
            print(line, file=sys.stderr)
        return 1

    print(f"SUBPROCESSORS_PARITY_OK posture={len(posture_vendors)} public={len(deduped_public)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
