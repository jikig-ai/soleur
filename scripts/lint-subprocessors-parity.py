#!/usr/bin/env python3
"""CI parity guard for public sub-processor disclosures (Wave 3A-1, Ref #13980 / #4350).

Enforces five invariants between internal `knowledge-base/legal/compliance-posture.md`
(`## Vendor DPA Status`), canonical `docs/legal/sub-processors.md`, and Eleventy mirror
`plugins/soleur/docs/pages/legal/sub-processors.md`:

  1. Non-vacuity floors (`>= 14` posture vendors, `>= 8` public rows).
  2. Bidirectional 1:1 vendor parity and duplicate-row rejection.
  3. No status overclaim on open DPAs (`NOT EXECUTED`, `PENDING`, `AUTO (... verification pending)`).
  4. Zero internal-artifact leakage across both canonical and mirror files.
  5. Buttondown LLC EU SCCs Module 2 honesty (never affirmative EU-US DPF).

Exit codes:
  0  Clean parity. Prints `SUBPROCESSORS_PARITY_OK posture=<N> public=<M>`.
  1  One or more invariant violations.
  2  Missing/unreadable/symlink file or unparseable markdown table structure.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

_SCRIPT_DIR = Path(__file__).resolve().parent
_REPO_ROOT = _SCRIPT_DIR.parent
sys.path.insert(0, str(_SCRIPT_DIR / "lib"))

from encryption_posture.guards_providers import (  # noqa: E402
    _OPEN_DPA_STATUSES,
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

_MD_SEP_CELL_RE = re.compile(r"^:?-+:?$")

_OVERCLAIM_RE = re.compile(
    r"\bsigned\b|(?<!not\s)\bexecuted\b|\bauto[\s-]?incorporated\b|\bactive\s+dpa\b|\bin\s+force\b",
    re.IGNORECASE,
)
_OPEN_CUE_RE = re.compile(
    r"\b(?:not\s+executed|execution\s+open|pending|verification\s+pending|in\s+progress)\b",
    re.IGNORECASE,
)

_INTERNAL_ARTIFACT_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("issue/PR ref", re.compile(r"(?<![A-Za-z0-9/])#\d+\b")),
    ("PR ref", re.compile(r"\bPR\s+#\d+\b", re.IGNORECASE)),
    ("ADR ref", re.compile(r"\bADR-\d+\b")),
    ("TBD placeholder", re.compile(r"\bTBD\b")),
    ("TODO placeholder", re.compile(r"\bTODO\b")),
    ("knowledge-base path", re.compile(r"knowledge-base/")),
    ("internal web hostname", re.compile(r"\bsoleur-web-\d+\b", re.IGNORECASE)),
    ("internal git-data hostname", re.compile(r"\bsoleur-git-data\b", re.IGNORECASE)),
    ("internal registry hostname", re.compile(r"\bsoleur-registry\b", re.IGNORECASE)),
    ("internal inngest hostname", re.compile(r"\bsoleur-inngest\b", re.IGNORECASE)),
    ("private network IP", re.compile(r"\b10\.0\.1\.\d+\b")),
    ("Better Stack source ID 2457081", re.compile(r"\b2457081\b")),
    ("Better Stack source ID 2734275", re.compile(r"\b2734275\b")),
)

_NEGATED_DPF_RE = re.compile(
    r"\b(?:not|no|never)\s+(?:EU[\s-]?US\s+)?(?:DPF|Data\s+Privacy\s+Framework)\b",
    re.IGNORECASE,
)
_AFFIRMATIVE_DPF_RE = re.compile(r"\bDPF\b|\bData\s+Privacy\s+Framework\b", re.IGNORECASE)


def _read_regular_file(path: Path, label: str) -> tuple[str | None, str | None]:
    if not path.exists() or path.is_symlink() or not path.is_file():
        return None, f"{label} not found or not a regular file: {path}"
    try:
        return path.read_text(encoding="utf-8"), None
    except OSError as exc:
        return None, f"cannot read {label} ({path}): {exc}"


def _parse_public_tables(text: str) -> tuple[list[dict[str, str]] | None, str | None]:
    cleaned = _strip_md_comments_and_fences(text)
    lines = cleaned.splitlines()
    tables: list[list[str]] = []
    cur: list[str] = []
    for ln in lines:
        if "|" in ln and ln.strip().startswith("|"):
            cur.append(ln)
        else:
            if cur:
                tables.append(cur)
                cur = []
    if cur:
        tables.append(cur)

    if not tables:
        return None, "no markdown tables found in public sub-processors document"

    rows: list[dict[str, str]] = []
    for tbl_idx, tbl in enumerate(tables, start=1):
        if len(tbl) < 3:
            return None, f"table {tbl_idx} in public sub-processors document has 0 data rows"
        headers = [_clean_md_cell(c) for c in _split_md_table_row(tbl[0])]
        if len(headers) < MIN_PUBLIC_COLS:
            return (
                None,
                f"table {tbl_idx} has {len(headers)} column(s), expected >= {MIN_PUBLIC_COLS}",
            )
        if len(set(headers)) != len(headers):
            return None, f"duplicate column header in public table {tbl_idx}"
        sep_cells = _split_md_table_row(tbl[1])
        if len(sep_cells) != len(headers) or not all(
            _MD_SEP_CELL_RE.fullmatch(c.strip()) for c in sep_cells
        ):
            return None, f"invalid markdown separator row in public table {tbl_idx}"
        # Map canonical semantic columns by header prefix
        vendor_col = next(
            (h for h in headers if h.lower() in {"sub-processor", "subprocessor", "vendor", "provider"}),
            None,
        )
        transfer_col = next((h for h in headers if "transfer" in h.lower()), None)
        status_col = next((h for h in headers if "dpa" in h.lower() or "status" in h.lower()), None)
        if not vendor_col or not transfer_col or not status_col:
            return (
                None,
                f"table {tbl_idx} missing required Sub-processor / Transfer / DPA Status columns (got {headers})",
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
                    "transfer": mapped[transfer_col],
                    "status": mapped[status_col],
                    "all_text": " | ".join(mapped.values()),
                }
            )
    return rows, None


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

    # Deduplicate public vendors
    seen_public: list[str] = []
    deduped_public: list[dict[str, str]] = []
    for pr in public_rows:
        pv = pr["vendor"]
        dup = next((existing for existing in seen_public if _vendor_names_match(pv, existing)), None)
        if dup is not None:
            fails.append(f"FAIL: duplicate vendor in public sub-processors.md: '{pv}' (matches '{dup}')")
            continue
        seen_public.append(pv)
        deduped_public.append(pr)

    # Invariant 2 & 3: Bidirectional parity + no status overclaim on open DPAs
    matched_public_idxs: set[int] = set()
    for p_vendor, p_status in posture_vendors:
        matches = [
            idx for idx, pr in enumerate(deduped_public) if _vendor_names_match(p_vendor, pr["vendor"])
        ]
        if not matches:
            fails.append(
                f"FAIL: vendor '{p_vendor}' in compliance-posture.md is missing from docs/legal/sub-processors.md"
            )
            continue
        idx = matches[0]
        matched_public_idxs.add(idx)
        pub_row = deduped_public[idx]
        if p_status in _OPEN_DPA_STATUSES:
            status_cell = pub_row["status"]
            over = _OVERCLAIM_RE.search(status_cell)
            if over:
                fails.append(
                    f"FAIL: open DPA vendor '{p_vendor}' (posture={p_status}) overclaims "
                    f"'{over.group(0)}' in public status cell: {status_cell!r}"
                )
            if not _OPEN_CUE_RE.search(status_cell):
                fails.append(
                    f"FAIL: open DPA vendor '{p_vendor}' (posture={p_status}) lacks an explicit "
                    f"open/pending cue in public status cell: {status_cell!r}"
                )

    for idx, pr in enumerate(deduped_public):
        if idx not in matched_public_idxs:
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
