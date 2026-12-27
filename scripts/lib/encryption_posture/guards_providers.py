"""Guard 2: Provider DPA parity, Tier-1 expenses parity, and retrieved_on freshness."""

from __future__ import annotations

import functools
import re
import unicodedata
from datetime import date
from pathlib import Path

from .constants import (
    EXPIRY_WARN_DAYS,
    PROVIDER_STALE_DAYS,
    SSH_ENDPOINT_KEX_VALUES,
    TLS_ENDPOINT_KEX_VALUES,
    iso_date,
)
from .guards_pqc import _MD_LINK_RE, _strip_html_comments_linear, check_retrieved_on_age
from .infra import _resolve_confined_path, read_text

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


@functools.lru_cache(maxsize=256)
def _vendor_norm_variants(name: str) -> tuple[str, ...]:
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
    return tuple(out)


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
    ledger: dict,
    repo_root: Path,
    today: date,
    fails: list[str],
    *,
    compliance_posture_rel: str,
    expenses_rel: str,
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

    cp_path = _resolve_confined_path(compliance_posture_rel, repo_root)
    exp_path = _resolve_confined_path(expenses_rel, repo_root)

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
    seen_provider_endpoints: set[tuple[str, int, str]] = set()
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

        # MUTATION-TARGET: MB-P8 start (Wave 1 expected_kex_group vs tls_endpoints[], endpoint dedupe, tier/procurement & verify_by horizon)
        tls_eps = row.get("tls_endpoints")
        exp_kex = row.get("expected_kex_group")
        if tls_eps is not None and exp_kex is not None:
            ep_groups = {ep["expected_kex_group"] for ep in tls_eps}
            derived = (
                "mixed"
                if len(ep_groups) > 1
                else next(iter(ep_groups))
            )
            if exp_kex != derived:
                fails.append(
                    f"FAIL: provider '{pname}' claims expected_kex_group '{exp_kex}' "
                    f"but tls_endpoints[] groups are {sorted(ep_groups)} (expected "
                    f"'{derived}') -> reconcile expected_kex_group with tls_endpoints[] "
                    "in scripts/encryption-posture-ledger.json"
                )
        for proto_name, eps_key, def_port in (
            ("tls", "tls_endpoints", 443),
            ("ssh", "ssh_endpoints", 22),
        ):
            for ep in row.get(eps_key) or []:
                ep_key = (ep["host"].lower(), ep.get("port", def_port), proto_name)
                if ep_key in seen_provider_endpoints:
                    fails.append(
                        f"FAIL: provider '{pname}' duplicates endpoint "
                        f"{proto_name}://{ep['host']}:{ep.get('port', def_port)} -> "
                        "deduplicate providers[] endpoints in scripts/encryption-posture-ledger.json"
                    )
                seen_provider_endpoints.add(ep_key)
        proc = row.get("procurement_status")
        if proc is not None:
            if row["tier"] == "tier-1" and proc not in {"active", "blocked"}:
                fails.append(
                    f"FAIL: tier-1 provider '{pname}' has invalid procurement_status "
                    f"'{proc}' -> tier-1 rows must use 'active' or 'blocked'"
                )
            elif row["tier"] == "tier-2" and proc != "probe-only":
                fails.append(
                    f"FAIL: tier-2 provider '{pname}' has invalid procurement_status "
                    f"'{proc}' -> tier-2 rows must use 'probe-only'"
                )
            if proc == "blocked":
                exp_override = row.get("expenses_provider")
                if exp_override != "not-in-expenses" or row["dpa_status"] not in {
                    "not-in-dpa-table",
                    "not-executed",
                }:
                    fails.append(
                        f"FAIL: provider '{pname}' sets procurement_status='blocked' "
                        f"with expenses_provider={exp_override!r} and dpa_status={row['dpa_status']!r} "
                        "-> blocked status is permitted only for non-procured rows "
                        "(expenses_provider='not-in-expenses' and dpa_status in "
                        "not-in-dpa-table/not-executed)"
                    )
        vb_horizon_raw = row.get("verify_by")
        if vb_horizon_raw is not None:
            vb_h_date = iso_date(vb_horizon_raw)
            ret_h_date = iso_date(row.get("retrieved_on"))
            if (
                vb_h_date is not None
                and ret_h_date is not None
                and (vb_h_date - ret_h_date).days > PROVIDER_STALE_DAYS
            ):
                fails.append(
                    f"FAIL: provider '{pname}' verify_by {vb_horizon_raw} exceeds "
                    f"retrieved_on {row['retrieved_on']} by {(vb_h_date - ret_h_date).days}d "
                    f"(max {PROVIDER_STALE_DAYS}d) -> cap verify_by within 180d of retrieved_on"
                )
        # MUTATION-TARGET: MB-P8 end

        # MUTATION-TARGET: MB-P9 start (Wave 1 verify_by expiry advisory warning without merge freeze)
        vb_raw = row.get("verify_by")
        if vb_raw is not None:
            vb_date = iso_date(vb_raw)
            if vb_date is not None and today >= vb_date:
                print(
                    f"::warning::encryption-posture: provider '{pname}' verify_by "
                    f"{vb_raw} is due/expired (today={today.isoformat()}); schedule "
                    "a PQC/DPA review (advisory — does not block merge per ADR-343)"
                )
        # MUTATION-TARGET: MB-P9 end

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


def check_soleur_endpoints(ledger: dict, fails: list[str]) -> None:
    """Guard 2b (#13768 / ADR-343): validate optional top-level `soleur_endpoints[]`
    semantics (non-empty, unique host/port/protocol, protocol-matching KEX enum, and
    `not-yet-deployed` tracking_issue requirement)."""
    if "soleur_endpoints" not in ledger:
        return
    eps = ledger["soleur_endpoints"]
    # MUTATION-TARGET: MB-P10 start (soleur_endpoints[] non-empty, unique, protocol-KEX match & not-yet-deployed tracking)
    if not eps:
        fails.append(
            "FAIL: soleur_endpoints[] is empty -> remove the empty array in minimal "
            "fixtures or populate soleur_endpoints[] in scripts/encryption-posture-ledger.json"
        )
        return
    seen: set[tuple[str, int, str]] = set()
    for ep in eps:
        host = ep["host"]
        proto = ep["protocol"]
        port = ep.get("port", 443 if proto == "tls" else 22)
        key = (host.lower(), port, proto)
        if key in seen:
            fails.append(
                f"FAIL: soleur_endpoints[] duplicate endpoint {proto}://{host}:{port} -> "
                "deduplicate soleur_endpoints[] in scripts/encryption-posture-ledger.json"
            )
        seen.add(key)
        kex = ep["expected_kex_group"]
        if proto == "tls" and kex not in TLS_ENDPOINT_KEX_VALUES:
            fails.append(
                f"FAIL: soleur_endpoints[] TLS endpoint '{host}' uses non-TLS "
                f"expected_kex_group '{kex}' -> use one of {sorted(TLS_ENDPOINT_KEX_VALUES)}"
            )
        elif proto == "ssh" and kex not in SSH_ENDPOINT_KEX_VALUES:
            fails.append(
                f"FAIL: soleur_endpoints[] SSH endpoint '{host}' uses non-SSH "
                f"expected_kex_group '{kex}' -> use one of {sorted(SSH_ENDPOINT_KEX_VALUES)}"
            )
        if ep["probe_status"] == "not-yet-deployed" and not ep.get("tracking_issue"):
            fails.append(
                f"FAIL: soleur_endpoints[] not-yet-deployed endpoint '{host}' omits "
                "tracking_issue -> add tracking_issue (^#[0-9]+$) in "
                "scripts/encryption-posture-ledger.json"
            )
    # MUTATION-TARGET: MB-P10 end

