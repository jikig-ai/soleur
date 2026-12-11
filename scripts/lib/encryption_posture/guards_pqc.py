"""Guards 1 & 3: does_not_defend, exceptions, disclosed_as, PQC anti-overclaim, code resolution."""

from __future__ import annotations

import html
import os
import posixpath
import re
import unicodedata
from datetime import date
from pathlib import Path

from .constants import (
    BOILERPLATE_PHRASES,
    DENY_DOES_NOT_DEFEND,
    EXCEPTION_MAX_DAYS,
    EXPIRY_WARN_DAYS,
    LEGAL_CANONICAL_PREFIX,
    LEGAL_MIRROR_PREFIX,
    MIN_ANCHOR_LEN,
    STALE_ATTESTATION_DAYS,
    TRACKING_ISSUE_RE,
    iso_date,
)
from .infra import _enforcement_view, _resolve_confined_path, read_text
from .luks_cipher import _is_test_path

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

