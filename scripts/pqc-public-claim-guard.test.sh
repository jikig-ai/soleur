#!/usr/bin/env bash
# ADR-343 §2 C5 whole-surface PQC public-claim guard & C1 anti-self-certification (#13779, Pillar 3, Guard 1).
#
# Scans all verified public-copy surfaces (single source of truth in SURFACES, pinned to
# AFFECTED_SCRIPTS_PQC_PUBLIC_CLAIM_GUARD_PATHS) + structural apps/web-platform/{app,public}
# closure (excluding api/ and internal/) + stdlib-Python CPO-3 rendered Eleventy skill/agent
# catalog metadata (name, description, domain/sub, summary), reusing
# scripts/lib/encryption_posture/{guards_pqc,guards_providers}.py.
# Enforces two-part C1 merge-base anti-self-certification (including CPO-3) and fails closed
# with ISSUE-D-PER-ROW-BINDING-REQUIRED if claimable_P_rows > 0 until Issue D wires per-row binding.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
# shellcheck disable=SC2329  # invoked via EXIT trap below
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

PASS=0
FAIL=0
CASES=0

ok() {
  PASS=$((PASS + 1))
  printf '  PASS: %s\n' "$1"
}

bad() {
  FAIL=$((FAIL + 1))
  printf '  FAIL: %s\n' "$1"
  if [[ -n "${2:-}" ]]; then
    printf '        %s\n' "$2"
  fi
}

# --- ADR-193 instrument self-test -----------------------------------------------------------------
_p0=$PASS
_f0=$FAIL
ok "instrument-probe-ok" >/dev/null
bad "instrument-probe-bad" >/dev/null
if [[ $((PASS - _p0)) -ne 1 || $((FAIL - _f0)) -ne 1 ]]; then
  printf 'INSTRUMENT SELF-TEST FAILED: pass delta=%d fail delta=%d\n' "$((PASS - _p0))" "$((FAIL - _f0))" >&2
  exit 1
fi
PASS=$_p0
FAIL=$_f0

# --- Write the shared Python guard engine into $WORK/guard_engine.py ------------------------------
GUARD_PY="$WORK/guard_engine.py"
cat > "$GUARD_PY" <<'PYEOF'
import argparse
import fnmatch
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

REAL_ROOT = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(REAL_ROOT / "scripts" / "lib"))
from encryption_posture.guards_pqc import (  # noqa: E402
    PQC_OVERCLAIM_RE,
    _PQC_PREFILTER_FOLD,
    _PQC_PREFILTER_NEEDLES,
    _has_pqc_prefilter_hit,
    _join_wrapped_lines,
    _normalize_legal_text,
    _strip_html_comments_linear,
)
from encryption_posture.guards_providers import _parse_md_section_table  # noqa: E402

# Single source of truth for guarded public-copy surfaces (mirrored to
# AFFECTED_SCRIPTS_PQC_PUBLIC_CLAIM_GUARD_PATHS and checked by parity test below).
SURFACES = [
    ("dir", "plugins/soleur/docs"),
    ("dir", "docs/legal"),
    ("file", "README.md"),
    ("file", "CONTRIBUTING.md"),
    ("file", "apps/web-platform/README.md"),
    ("file", "plugins/soleur/docs/llms.txt.njk"),
    ("file", "plugins/soleur/docs/_data/site.json"),
    ("file", "apps/web-platform/app/page.tsx"),
    ("file", "apps/web-platform/app/layout.tsx"),
    ("file", "apps/web-platform/app/manifest.ts"),
    ("file", "apps/web-platform/app/error.tsx"),
    ("file", "apps/web-platform/app/global-error.tsx"),
    ("dir", "apps/web-platform/app/shared"),
    ("file", "apps/web-platform/public/offline.html"),
    ("dir", "apps/web-platform/app/(auth)"),
    ("dir", "apps/web-platform/app/(public)"),
    ("dir", "apps/web-platform/app/(dashboard)"),
    ("glob", "apps/web-platform/components/settings/*-toggle.tsx"),
    ("dir", "apps/web-platform/components"),
    ("dir", "apps/web-platform/lib/legal"),
    ("glob", "apps/web-platform/lib/*-copy.ts"),
    ("file", "apps/web-platform/lib/web-egress-disclosure.ts"),
    ("dir", "apps/web-platform/lib/messages"),
    ("dir", "apps/web-platform/supabase/templates"),
    ("file", "plugins/soleur/README.md"),
    ("file", "plugins/soleur/cursor/INSTRUCTIONS.md"),
    ("file", "plugins/soleur/devin/INSTRUCTIONS.md"),
    ("file", "plugins/soleur/dsh/INSTRUCTIONS.md"),
    ("file", "plugins/soleur/.claude-plugin/plugin.json"),
    ("file", "plugins/soleur/.claude-plugin/agents.manifest.json"),
    ("file", "plugins/soleur/.antigravity-plugin/plugin.json"),
    ("file", "plugins/soleur/.codex-plugin/plugin.json"),
    ("file", "plugins/soleur/.cursor-plugin/plugin.json"),
    ("file", "plugins/soleur/.devin-plugin/plugin.json"),
    ("file", "plugins/soleur/vibe/plugin.json"),
    ("file", ".claude-plugin/marketplace.json"),
    ("file", ".agents/plugins/marketplace.json"),
    ("file", ".cursor-plugin/marketplace.json"),
    ("file", "packages/opencode-plugin/package.json"),
    ("file", "packages/opencode-plugin/README.md"),
    ("file", "packages/dsh-plugin/package.json"),
    ("file", "packages/dsh-plugin/README.md"),
    ("dir", "knowledge-base/marketing"),
]

MUST_WALK = [
    "apps/web-platform/app/page.tsx",
    "apps/web-platform/app/layout.tsx",
    "apps/web-platform/public/offline.html",
    "README.md",
    "apps/web-platform/app/manifest.ts",
    "apps/web-platform/app/error.tsx",
    "apps/web-platform/app/global-error.tsx",
    "apps/web-platform/app/shared/[token]/page.tsx",
    "docs/legal/privacy-policy.md",
    "plugins/soleur/docs/llms.txt.njk",
    "apps/web-platform/lib/legal/disclosures.ts",
]

BINARY_EXTS = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".ico",
    ".woff", ".woff2", ".ttf", ".otf",
    ".mp4", ".webm", ".pdf", ".zip", ".gz", ".tar", ".tgz", ".bin", ".wasm",
}

LEDGER_REL = "knowledge-base/legal/public-security-claim-ledger.md"
POSTURE_REL = "scripts/encryption-posture-ledger.json"
PART1A_HEADING = "Part 1A. Rows with a measured basis"
PART1B_HEADING = "Part 1B. Not yet claimable"
REQUIRED_COLS = ("ID", "Topic", "Control that would measure it", "Status", "Evidence", "Do not claim")
P_ID_RE = re.compile(r"^P[0-9]+[a-z]?$")
UNMEASURED_TAGS = ("[prod-unmeasured:", "[residual:", "unverified:")
# Note: disclosed_as is intentionally NOT ignored here — changing disclosed_as from
# "not-publicly-claimed" to a legal-doc path is a claimability change and must trip C1.
NON_CLAIM_JSON_KEYS = {
    "retrieved_on", "verify_by", "tracking_issue",
    "notes", "expires_on", "reevaluate_when",
}

CARVE_OUT_SKILL = "plugins/soleur/skills/verification-scaffold/SKILL.md"
CARVE_OUT_TOKEN_RE = re.compile(r"(?<![A-Za-z0-9])pqc-crypto-lint(?![A-Za-z0-9])", re.IGNORECASE)

_MULTI_SPACE_RE = re.compile(r"[ \t]{2,}")
_UNICODE_ESC_RE = re.compile(r"\\u([0-9a-fA-F]{4})|\\u\{([0-9a-fA-F]{1,6})\}")
_FAST_NEEDLES = tuple(n for n in _PQC_PREFILTER_NEEDLES if n not in ("store", "harvest"))
_YAML_KEY_RE = re.compile(r"""^(?:"(name|description)"|'(name|description)'|(name|description))\s*:\s*(.*)$""")
_BLOCK_IND_RE = re.compile(r"^[|>][0-9+-]*(?:\s+#.*)?$")


def git_run(root: Path, *args: str) -> tuple[int, str, str]:
    p = subprocess.run(
        ["git", "-C", str(root), *args],
        capture_output=True,
        text=True,
        check=False,
    )
    return p.returncode, p.stdout, p.stderr


def token_class_of(matched: str) -> str:
    low = matched.lower()
    if "quantum" in low:
        return "quantum-claim"
    if "kem" in low or "kyber" in low or "sntrup" in low:
        return "pq-kex-token"
    if "dsa" in low or "dilithium" in low or "sphincs" in low or "falcon" in low:
        return "pq-sig-token"
    if "age1pq1" in low:
        return "pq-age-token"
    if "fips" in low or "cnsa" in low or "10024" in low:
        return "pq-standard-token"
    if "harvest" in low or "store" in low or "hndl" in low or "sndl" in low or "crqc" in low:
        return "pq-threat-token"
    return "pq-token"


def _strip_delimited_linear(text: str, open_tok: str, close_tok: str) -> str:
    """Linear-time O(N) stripping of balanced delimited comment blocks (e.g. {# ... #}, {/* ... */})."""
    if open_tok not in text:
        return text
    out: list[str] = []
    pos = 0
    n = len(text)
    olen = len(open_tok)
    clen = len(close_tok)
    while pos < n:
        idx = text.find(open_tok, pos)
        if idx == -1:
            out.append(text[pos:])
            break
        out.append(text[pos:idx])
        end = text.find(close_tok, idx + olen)
        if end == -1:
            out.append(text[idx:])
            break
        pos = end + clen
    return "".join(out)


def _decode_unicode_escapes(text: str) -> str:
    if "\\u" not in text:
        return text

    def _repl(m: re.Match[str]) -> str:
        hx = m.group(1) or m.group(2)
        try:
            cp = int(hx, 16)
            if 0 <= cp <= 0x10FFFF and not (0xD800 <= cp <= 0xDFFF):
                return chr(cp)
        except ValueError:
            pass
        return m.group(0)

    return _UNICODE_ESC_RE.sub(_repl, text)


def _fast_prefilter_hit(norm: str) -> bool:
    low = (norm if norm.isascii() else norm.translate(_PQC_PREFILTER_FOLD)).lower()
    if any(n in low for n in _FAST_NEEDLES):
        return True
    if ("store" in low or "harvest" in low) and "decrypt" in low:
        return True
    return False


def _scan_paragraphs(text: str, hits: set[str]) -> None:
    cur: list[str] = []
    for ln in text.splitlines():
        if ln.strip():
            cur.append(ln)
        elif cur:
            para = _join_wrapped_lines(cur)
            cur = []
            norm = _MULTI_SPACE_RE.sub(" ", _normalize_legal_text(para))
            if _fast_prefilter_hit(norm):
                for m in PQC_OVERCLAIM_RE.finditer(norm):
                    hits.add(token_class_of(m.group(0)))
    if cur:
        para = _join_wrapped_lines(cur)
        norm = _MULTI_SPACE_RE.sub(" ", _normalize_legal_text(para))
        if _fast_prefilter_hit(norm):
            for m in PQC_OVERCLAIM_RE.finditer(norm):
                hits.add(token_class_of(m.group(0)))


def scan_text_for_pqc(text: str) -> list[str]:
    """Return sorted token classes across the union of HTML-stripped and Nunjucks/JSX-comment-stripped text."""
    # Strip HTML comments whole-doc first so comments spanning blank lines (post-<!--\n\n-->quantum)
    # cannot split across paragraphs; decode \uXXXX escapes; scan both before and after {# #}/{/* */}
    # stripping so literal `{# ... #}` cannot hide visible copy in non-Nunjucks files and JS `${/* */}`
    # cannot swallow live JSX.
    base = _decode_unicode_escapes(_strip_html_comments_linear(text))
    hits: set[str] = set()
    _scan_paragraphs(base, hits)
    if "{#" in base or "{/*" in base:
        stripped = _strip_delimited_linear(_strip_delimited_linear(base, "{#", "#}"), "{/*", "*/}")
        if stripped != base:
            _scan_paragraphs(stripped, hits)
    return sorted(hits)


def check_no_symlink_components(root: Path, rel: str) -> str | None:
    cur = root
    for part in Path(rel).parts:
        cur = cur / part
        if cur.is_symlink():
            return f"SYMLINK-REFUSED: {rel} (symlink component {cur.relative_to(root)})"
    return None


def walk_surfaces(root: Path) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    seen: set[str] = set()
    walked: list[str] = []

    for kind, spec in SURFACES:
        matched: list[str] = []
        if kind == "file":
            sym_err = check_no_symlink_components(root, spec)
            if sym_err:
                errors.append(sym_err)
                continue
            fp = root / spec
            if fp.is_file():
                matched.append(spec)
        elif kind == "dir":
            sym_err = check_no_symlink_components(root, spec)
            if sym_err:
                errors.append(sym_err)
                continue
            dp = root / spec
            if dp.is_dir():
                for dirpath, dirnames, filenames in os.walk(dp, followlinks=False):
                    dpath = Path(dirpath)
                    kept_dirs = []
                    for dn in sorted(dirnames):
                        if dn in ("node_modules", "_site", ".git"):
                            continue
                        child = dpath / dn
                        if child.is_symlink():
                            errors.append(f"SYMLINK-REFUSED: {child.relative_to(root)}")
                            continue
                        kept_dirs.append(dn)
                    dirnames[:] = kept_dirs
                    for fn in sorted(filenames):
                        fp = dpath / fn
                        rel = fp.relative_to(root).as_posix()
                        if fp.is_symlink():
                            errors.append(f"SYMLINK-REFUSED: {rel}")
                            continue
                        matched.append(rel)
        elif kind == "glob":
            parent = Path(spec).parent.as_posix()
            pat = Path(spec).name
            sym_err = check_no_symlink_components(root, parent)
            if sym_err:
                errors.append(sym_err)
                continue
            dp = root / parent
            if dp.is_dir():
                for entry in sorted(dp.iterdir()):
                    if fnmatch.fnmatch(entry.name, pat):
                        rel = entry.relative_to(root).as_posix()
                        if entry.is_symlink():
                            errors.append(f"SYMLINK-REFUSED: {rel}")
                            continue
                        if entry.is_file():
                            matched.append(rel)
        if not matched:
            errors.append(f"ZERO-FILES-SURFACE: {kind}|{spec}")
        for rel in matched:
            if rel not in seen:
                seen.add(rel)
                walked.append(rel)

    # Structural directory closure: apps/web-platform/app/ (excluding api/ and internal/)
    # and apps/web-platform/public/ so newly added public routes cannot escape SURFACES.
    for extra_root, exclude_tops in (
        ("apps/web-platform/app", {"api", "internal"}),
        ("apps/web-platform/public", set()),
    ):
        base = root / extra_root
        if base.is_symlink():
            errors.append(f"SYMLINK-REFUSED: {extra_root}")
            continue
        if not base.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(base, followlinks=False):
            dpath = Path(dirpath)
            rel_dir = dpath.relative_to(base).as_posix()
            kept = []
            for dn in sorted(dirnames):
                if dn in ("node_modules", "_site", ".git"):
                    continue
                if rel_dir == "." and dn in exclude_tops:
                    continue
                child = dpath / dn
                if child.is_symlink():
                    errors.append(f"SYMLINK-REFUSED: {child.relative_to(root)}")
                    continue
                kept.append(dn)
            dirnames[:] = kept
            for fn in sorted(filenames):
                fp = dpath / fn
                rel = fp.relative_to(root).as_posix()
                if fp.is_symlink():
                    errors.append(f"SYMLINK-REFUSED: {rel}")
                    continue
                if rel not in seen:
                    seen.add(rel)
                    walked.append(rel)

    for mw in MUST_WALK:
        if mw not in seen:
            errors.append(f"MUST-WALK-MISSING: {mw}")

    return sorted(walked), errors


def _unquote_yaml_scalar(val: str) -> str:
    if len(val) >= 2 and val[0] == '"' and val[-1] == '"':
        inner = val[1:-1]
        inner = inner.replace('\\"', '"').replace("\\\\", "\\")
        return _decode_unicode_escapes(inner)
    if len(val) >= 2 and val[0] == "'" and val[-1] == "'":
        return val[1:-1].replace("''", "'")
    return _decode_unicode_escapes(val)


def extract_frontmatter_fields(text: str) -> tuple[dict[str, str], str, list[str]]:
    """Stdlib-Python frontmatter parser extracting name/description (linear O(N), fail-closed on YAML anchors)."""
    errs: list[str] = []
    if not text.startswith("---\n") and not text.startswith("---\r\n"):
        return {}, text.strip(), errs
    start = text.find("\n") + 1
    end_idx = -1
    pos = start
    while pos < len(text):
        nl = text.find("\n", pos)
        line_end = len(text) if nl == -1 else nl
        raw_ln = text[pos:line_end].rstrip("\r")
        if raw_ln == "---":
            end_idx = line_end + (1 if nl != -1 else 0)
            break
        if nl == -1:
            break
        pos = nl + 1
    if end_idx == -1:
        return {}, text.strip(), errs

    fm = text[start:pos]
    body = text[end_idx:].strip()
    lines = fm.splitlines()
    fields: dict[str, str] = {}
    i = 0
    while i < len(lines):
        ln = lines[i]
        m = _YAML_KEY_RE.match(ln)
        if not m:
            i += 1
            continue
        key = m.group(1) or m.group(2) or m.group(3)
        val = m.group(4).strip()
        if val.startswith("&") or val.startswith("*"):
            errs.append(f"CPO3-YAML-ANCHOR-REFUSED: frontmatter {key} uses YAML anchor/alias")
            i += 1
            continue
        if _BLOCK_IND_RE.match(val):
            block: list[str] = []
            i += 1
            while i < len(lines):
                nxt = lines[i]
                if nxt.startswith((" ", "\t")):
                    block.append(nxt.strip())
                    i += 1
                elif not nxt.strip():
                    block.append("")
                    i += 1
                else:
                    break
            fields[key] = _decode_unicode_escapes(" ".join(x for x in block if x))
            continue
        if val.startswith('"') and not (len(val) >= 2 and val.endswith('"') and not val.endswith('\\"')):
            parts = [val]
            i += 1
            while i < len(lines):
                nxt = lines[i].strip()
                parts.append(nxt)
                i += 1
                if nxt.endswith('"') and not nxt.endswith('\\"'):
                    break
            fields[key] = _unquote_yaml_scalar(" ".join(parts))
            continue
        if val.startswith("'") and not (len(val) >= 2 and val.endswith("'") and (len(val) - len(val.rstrip("'"))) % 2 == 1):
            parts = [val]
            i += 1
            while i < len(lines):
                nxt = lines[i].strip()
                parts.append(nxt)
                i += 1
                if nxt.endswith("'") and (len(nxt) - len(nxt.rstrip("'"))) % 2 == 1:
                    break
            fields[key] = _unquote_yaml_scalar(" ".join(parts))
            continue
        if (val.startswith('"') and val.endswith('"')) or (val.startswith("'") and val.endswith("'")):
            fields[key] = _unquote_yaml_scalar(val)
            i += 1
            continue
        cont = [val] if val else []
        i += 1
        while i < len(lines):
            nxt = lines[i]
            if nxt.startswith((" ", "\t")):
                cont.append(nxt.strip())
                i += 1
            elif not nxt.strip():
                i += 1
            else:
                break
        fields[key] = _decode_unicode_escapes(" ".join(cont))
    return fields, body, errs


def _strip_marker_blocks_linear(body: str) -> str:
    """Strictly O(N) linear-time removal of <!-- <id>:start --> ... <!-- <id>:end --> marker blocks."""
    if "<!--" not in body:
        return body
    # Pass 1 (O(N)): tokenize all <!-- ... --> spans and index :end positions by marker name.
    spans: list[tuple[int, int, str]] = []
    end_index: dict[str, list[tuple[int, int]]] = {}
    pos = 0
    n = len(body)
    while pos < n:
        idx = body.find("<!--", pos)
        if idx == -1:
            break
        end_tag = body.find("-->", idx + 4)
        if end_tag == -1:
            break
        inner = body[idx + 4 : end_tag].strip()
        spans.append((idx, end_tag + 3, inner))
        if inner.endswith(":end"):
            mname = inner[:-4].strip()
            if mname and all(c.isalnum() or c in "_-" for c in mname):
                end_index.setdefault(mname, []).append((idx, end_tag + 3))
        pos = end_tag + 3

    # Pass 2 (O(N)): single forward sweep with monotone per-name cursor over end_index.
    cursors: dict[str, int] = {}
    out: list[str] = []
    emit_pos = 0
    for s_start, s_end, inner in spans:
        if s_start < emit_pos:
            continue
        if inner.endswith(":start"):
            mname = inner[:-6].strip()
            ends = end_index.get(mname)
            if ends:
                ci = cursors.get(mname, 0)
                while ci < len(ends) and ends[ci][0] < s_end:
                    ci += 1
                cursors[mname] = ci
                if ci < len(ends):
                    out.append(body[emit_pos:s_start])
                    emit_pos = ends[ci][1]
                    cursors[mname] = ci + 1
    out.append(body[emit_pos:])
    return "".join(out)


def extract_skill_metadata(text: str, slug: str) -> tuple[str, str, list[str]]:
    fields, _, errs = extract_frontmatter_fields(text)
    name = fields.get("name") or slug
    desc = fields.get("description", "")
    return name, desc, errs


def extract_agent_metadata(text: str, rel_under_agents: str) -> tuple[str, str, str, list[str]]:
    """Mirror plugins/soleur/docs/_data/agents.js: name, domain/sub, description, and body summary (all O(N))."""
    fields, body, errs = extract_frontmatter_fields(text)
    parts = Path(rel_under_agents).parts
    stem = Path(rel_under_agents).stem
    domain_sub = " ".join(parts[:-1])
    name = fields.get("name") or stem
    fm_desc = fields.get("description", "")

    prose = _strip_marker_blocks_linear(body)
    prose = _strip_html_comments_linear(prose)
    # Match agents.js fixpoint stripping fail-closed in O(N): refuse nested/reconstructed HTML comments
    # (e.g. <!<!---->-- ... -->) that single-pass stripping would otherwise leave behind as unclosed `<!--`.
    if "<!--" in prose and "-->" in prose:
        errs.append("CPO3-NESTED-HTML-COMMENT-REFUSED: nested HTML comment in agent body")
    unclosed = prose.find("<!--")
    if unclosed != -1:
        prose = prose[:unclosed]

    summary = ""
    for line in prose.splitlines():
        trimmed = line.strip()
        if (
            not trimmed
            or trimmed.startswith("#")
            or trimmed.startswith("---")
            or re.match(r"^\*\*Note:", trimmed, re.IGNORECASE)
            or re.match(r"^\*\*Your Core", trimmed, re.IGNORECASE)
            or re.match(r"^Core responsibilities", trimmed, re.IGNORECASE)
        ):
            continue
        desc = re.sub(r"\*\*([^*]+)\*\*", r"\1", trimmed)
        desc = re.sub(
            r"^You are\s+(?:the\s+)?(?:[A-Z][\w-]*(?:\s+[A-Z][\w-]*)*)(?:,\s*(?:an?|the)\s+|\.\s*|\s*[-–]\s*)",
            "",
            desc,
            flags=re.IGNORECASE,
        )
        desc = re.sub(r"^You are\s+(?:a|an|the)\s+", "", desc, flags=re.IGNORECASE)
        desc = re.sub(r"^You are\s+", "", desc, flags=re.IGNORECASE)
        desc = re.sub(r"^Your (?:mission|role|primary responsibility) is to\s+", "", desc, flags=re.IGNORECASE)
        desc = re.sub(r"^Your expertise lies in\s+", "", desc, flags=re.IGNORECASE)
        desc = re.sub(r"^You think like\s+", "Thinks like ", desc, flags=re.IGNORECASE)
        desc = re.sub(r"\bsoleur:(?:[a-z0-9-]+:)+([a-z0-9-]+)", r"\1", desc)
        sentence = re.split(r"\.\s", desc)[0].rstrip(".").strip()
        if sentence:
            summary = sentence[0].upper() + sentence[1:]
            break
    rendered_name_and_path = f"{name}\n{stem}\n{domain_sub}"
    rendered_body = f"{fm_desc}\n{summary}".strip()
    return rendered_name_and_path, rendered_body, summary, errs


def scan_cpo3_entry(rel: str, text: str) -> tuple[list[str], list[str]]:
    """Return (hit_classes, parse_errors) for a single CPO-3 skill or agent markdown file."""
    if rel.startswith("plugins/soleur/skills/") and rel.endswith("/SKILL.md"):
        slug = Path(rel).parent.name
        name, desc, errs = extract_skill_metadata(text, slug)
        check_desc = desc
        if rel == CARVE_OUT_SKILL:
            # Strict single-token (count=1) carve-out solely for tool identifier pqc-crypto-lint
            check_desc = CARVE_OUT_TOKEN_RE.sub("", check_desc, count=1)
        hits = sorted(set(scan_text_for_pqc(f"{name}\n{slug}") + scan_text_for_pqc(check_desc)))
        return hits, errs
    if rel.startswith("plugins/soleur/agents/") and rel.endswith(".md"):
        sub_rel = rel[len("plugins/soleur/agents/") :]
        name_path, body_meta, _, errs = extract_agent_metadata(text, sub_rel)
        hits = sorted(set(scan_text_for_pqc(name_path) + scan_text_for_pqc(body_meta)))
        return hits, errs
    return [], []


def scan_cpo3_catalog(root: Path) -> tuple[list[str], int]:
    """Scan rendered Eleventy skill metadata and agent summaries (CPO-3)."""
    errors: list[str] = []
    scanned = 0
    skills_dir = root / "plugins/soleur/skills"
    if skills_dir.is_symlink():
        errors.append("SYMLINK-REFUSED: plugins/soleur/skills")
    elif skills_dir.is_dir():
        for entry in sorted(skills_dir.iterdir()):
            if entry.is_symlink():
                errors.append(f"SYMLINK-REFUSED: {entry.relative_to(root)}")
                continue
            if not entry.is_dir():
                continue
            skill_md = entry / "SKILL.md"
            if skill_md.is_symlink():
                errors.append(f"SYMLINK-REFUSED: {skill_md.relative_to(root)}")
                continue
            if not skill_md.is_file():
                continue
            scanned += 1
            rel = skill_md.relative_to(root).as_posix()
            hits, perrs = scan_cpo3_entry(rel, skill_md.read_text(encoding="utf-8", errors="replace"))
            errors.extend(f"{e} ({rel})" for e in perrs)
            if hits:
                errors.append(f"CPO3-SKILL-HIT: {rel} classes={','.join(hits)}")

    agents_dir = root / "plugins/soleur/agents"
    if agents_dir.is_symlink():
        errors.append("SYMLINK-REFUSED: plugins/soleur/agents")
    elif agents_dir.is_dir():
        for dirpath, dirnames, filenames in os.walk(agents_dir, followlinks=False):
            dpath = Path(dirpath)
            kept = []
            for dn in sorted(dirnames):
                child = dpath / dn
                if child.is_symlink():
                    errors.append(f"SYMLINK-REFUSED: {child.relative_to(root)}")
                    continue
                kept.append(dn)
            dirnames[:] = kept
            for fn in sorted(filenames):
                if not fn.endswith(".md"):
                    continue
                fp = dpath / fn
                rel = fp.relative_to(root).as_posix()
                if fp.is_symlink():
                    errors.append(f"SYMLINK-REFUSED: {rel}")
                    continue
                scanned += 1
                hits, perrs = scan_cpo3_entry(rel, fp.read_text(encoding="utf-8", errors="replace"))
                errors.extend(f"{e} ({rel})" for e in perrs)
                if hits:
                    errors.append(f"CPO3-AGENT-HIT: {rel} classes={','.join(hits)}")

    return errors, scanned


def parse_p_ledger(text: str) -> tuple[dict[str, dict[str, str]], int, list[str]]:
    errors: list[str] = []
    rows_1a, err_1a = _parse_md_section_table(text, PART1A_HEADING, REQUIRED_COLS)
    rows_1b, err_1b = _parse_md_section_table(text, PART1B_HEADING, REQUIRED_COLS)
    if rows_1a is None:
        errors.append(f"LEDGER-MALFORMED (Part 1A): {err_1a}")
        return {}, 0, errors
    if rows_1b is None:
        errors.append(f"LEDGER-MALFORMED (Part 1B): {err_1b}")
        return {}, 0, errors

    p_rows: dict[str, dict[str, str]] = {}
    claimable = 0

    for row in rows_1a:
        rid = row["ID"].strip()
        if not P_ID_RE.match(rid):
            continue
        if rid in p_rows:
            errors.append(f"LEDGER-DUPLICATE-ID: {rid}")
            continue
        dnc = row["Do not claim"].strip().lower()
        ev = row["Evidence"]
        status = row["Status"].strip().lower()
        p_rows[rid] = {"part": "1A", "status": status, "dnc": dnc, "evidence": ev}
        if dnc not in ("yes", "no"):
            errors.append(f"LEDGER-INVALID-FLAG: {rid} Do not claim={dnc!r}")
        elif dnc == "no":
            ev_low = ev.lower()
            has_unmeasured = any(tag in ev_low for tag in UNMEASURED_TAGS)
            has_prod_img = "host class: production-image" in ev_low
            has_accepted = 'owning adr status: "accepted"' in ev_low or "owning adr status: accepted" in ev_low
            if status != "measured" or has_unmeasured or not has_prod_img or not has_accepted:
                errors.append(f"LEDGER-INVALID-CLAIMABLE-ROW: {rid} marked no while unmeasured/residual/narrow-host")
            else:
                claimable += 1

    for row in rows_1b:
        rid = row["ID"].strip()
        if not P_ID_RE.match(rid):
            continue
        if rid in p_rows:
            errors.append(f"LEDGER-DUPLICATE-ID: {rid}")
            continue
        dnc = row["Do not claim"].strip().lower()
        ev = row["Evidence"]
        status = row["Status"].strip().lower()
        p_rows[rid] = {"part": "1B", "status": status, "dnc": dnc, "evidence": ev}
        if dnc != "yes":
            errors.append(f"LEDGER-PART1B-CLAIM-FORBIDDEN: {rid} in Part 1B has Do not claim={dnc!r}")

    return p_rows, claimable, errors


def strip_non_claim_json_fields(obj):
    if isinstance(obj, dict):
        return {k: strip_non_claim_json_fields(v) for k, v in sorted(obj.items()) if k not in NON_CLAIM_JSON_KEYS}
    if isinstance(obj, list):
        return [strip_non_claim_json_fields(x) for x in obj]
    return obj


def resolve_git_base(root: Path, explicit_base: str | None, explicit_head: str | None, is_real_tree: bool) -> tuple[str | None, str, str | None]:
    """Return (base_sha, head_ref, err). Fails closed under CI=true on unresolvable/shallow base."""
    ci_mode = os.environ.get("CI", "").lower() == "true"
    head_ref = explicit_head or "HEAD"

    if explicit_base is not None:
        if ci_mode and is_real_tree:
            return None, head_ref, "C1-BASE-ERROR: explicit base override forbidden on real-tree CI=true"
        rc, out, _ = git_run(root, "rev-parse", "--verify", "--quiet", f"{explicit_base}^{{commit}}")
        if rc != 0:
            return None, head_ref, f"C1-BASE-ERROR: explicit base {explicit_base} does not resolve"
        return out.strip(), head_ref, None

    # Check shallow repo under CI=true
    rc_sh, sh_out, _ = git_run(root, "rev-parse", "--is-shallow-repository")
    if ci_mode and rc_sh == 0 and sh_out.strip() == "true":
        return None, head_ref, "C1-SHALLOW-REFUSED: shallow clone under CI=true cannot verify merge base"

    mg_base = os.environ.get("MERGE_GROUP_BASE_SHA", "").strip()
    ev_name = os.environ.get("GITHUB_EVENT_NAME", "").strip()
    gh_base_ref = os.environ.get("GITHUB_BASE_REF", "").strip()

    if ev_name == "merge_group":
        if not mg_base:
            return None, head_ref, "C1-BASE-ERROR: merge_group requires MERGE_GROUP_BASE_SHA"
        rc, out, _ = git_run(root, "rev-parse", "--verify", "--quiet", f"{mg_base}^{{commit}}")
        if rc != 0:
            return None, head_ref, f"C1-BASE-ERROR: MERGE_GROUP_BASE_SHA {mg_base} unresolvable"
        rc_mb, mb_out, _ = git_run(root, "merge-base", out.strip(), head_ref)
        if rc_mb != 0 or not mb_out.strip():
            return None, head_ref, f"C1-BASE-ERROR: no merge-base for MERGE_GROUP_BASE_SHA {mg_base}"
        return mb_out.strip(), head_ref, None

    if mg_base:
        rc, out, _ = git_run(root, "rev-parse", "--verify", "--quiet", f"{mg_base}^{{commit}}")
        if rc != 0:
            return None, head_ref, f"C1-BASE-ERROR: MERGE_GROUP_BASE_SHA {mg_base} unresolvable"
        rc_mb, mb_out, _ = git_run(root, "merge-base", out.strip(), head_ref)
        if rc_mb != 0 or not mb_out.strip():
            return None, head_ref, f"C1-BASE-ERROR: no merge-base for MERGE_GROUP_BASE_SHA {mg_base}"
        return mb_out.strip(), head_ref, None

    if gh_base_ref:
        ref = f"origin/{gh_base_ref}"
        rc_v, _, _ = git_run(root, "rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}")
        if rc_v != 0:
            # Attempt a targeted fetch only if origin remote exists
            rc_rem, _, _ = git_run(root, "remote", "get-url", "origin")
            if rc_rem == 0:
                git_run(root, "fetch", "--no-tags", "--quiet", "origin", f"refs/heads/{gh_base_ref}:refs/remotes/origin/{gh_base_ref}")
        rc_mb, mb_out, _ = git_run(root, "merge-base", ref, head_ref)
        if rc_mb != 0 or not mb_out.strip():
            return None, head_ref, f"C1-BASE-ERROR: cannot resolve merge-base for {ref}"
        return mb_out.strip(), head_ref, None

    if ev_name == "push":
        rc_prev, prev_out, _ = git_run(root, "rev-parse", "--verify", "--quiet", f"{head_ref}~1")
        if rc_prev == 0 and prev_out.strip():
            return prev_out.strip(), head_ref, None
        rc_h, h_out, _ = git_run(root, "rev-parse", "--verify", "--quiet", f"{head_ref}^{{commit}}")
        if rc_h == 0:
            return h_out.strip(), head_ref, None
        return None, head_ref, "C1-BASE-ERROR: cannot resolve push base"

    # Default (local or non-event CI): origin/main merge-base
    for candidate in ("origin/main", "main"):
        rc_mb, mb_out, _ = git_run(root, "merge-base", candidate, head_ref)
        if rc_mb == 0 and mb_out.strip():
            return mb_out.strip(), head_ref, None

    return None, head_ref, "C1-BASE-ERROR: unable to resolve base ref"


def _read_at_head(root: Path, head_ref: str, rel: str) -> tuple[bool, str, str | None]:
    if head_ref == "HEAD":
        sym_err = check_no_symlink_components(root, rel)
        if sym_err:
            return False, "", sym_err
        fp = root / rel
        if not fp.is_file():
            return False, "", None
        return True, fp.read_text(encoding="utf-8", errors="replace"), None
    rc, out, _ = git_run(root, "show", f"{head_ref}:{rel}")
    if rc != 0:
        return False, "", None
    return True, out, None


def _changed_paths(root: Path, base_sha: str, head_ref: str) -> set[str]:
    changed: set[str] = set()
    if head_ref == "HEAD":
        rc, out, _ = git_run(root, "diff", "--name-only", "-z", base_sha)
        if rc == 0 and out:
            changed.update(p for p in out.split("\0") if p)
        rc_u, u_out, _ = git_run(root, "ls-files", "--others", "--exclude-standard", "-z")
        if rc_u == 0 and u_out:
            changed.update(p for p in u_out.split("\0") if p)
    else:
        rc, out, _ = git_run(root, "diff", "--name-only", "-z", base_sha, head_ref)
        if rc == 0 and out:
            changed.update(p for p in out.split("\0") if p)
    return changed


def check_c1(
    root: Path,
    base_sha: str,
    head_ref: str,
    walked_files: list[str],
    base_p: dict[str, dict[str, str]],
    head_p: dict[str, dict[str, str]],
    scan_cache: dict[str, list[str]],
) -> list[str]:
    errors: list[str] = []

    # Part 1a: check public-security-claim-ledger.md for P* row additions/upgrades/evidence edits
    ledger_upgraded = False
    for pid, hrow in head_p.items():
        if pid not in base_p:
            ledger_upgraded = True
            break
        brow = base_p[pid]
        if brow["dnc"] != "no" and hrow["dnc"] == "no":
            ledger_upgraded = True
            break
        if brow["status"] != "measured" and hrow["status"] == "measured":
            ledger_upgraded = True
            break
        if brow["part"] == "1B" and hrow["part"] == "1A":
            ledger_upgraded = True
            break
        if brow["evidence"] != hrow["evidence"]:
            ledger_upgraded = True
            break

    # Part 1b: check scripts/encryption-posture-ledger.json parsed claimability projection
    posture_upgraded = False
    rc_pb, base_posture_raw, _ = git_run(root, "show", f"{base_sha}:{POSTURE_REL}")
    ok_ph, head_posture_raw, ph_sym = _read_at_head(root, head_ref, POSTURE_REL)
    if ph_sym:
        errors.append(ph_sym)
    elif not ok_ph:
        errors.append(f"POSTURE-HEAD-MISSING: {POSTURE_REL} missing at {head_ref}")
    elif rc_pb == 0:
        try:
            b_proj = strip_non_claim_json_fields(json.loads(base_posture_raw))
            h_proj = strip_non_claim_json_fields(json.loads(head_posture_raw))
            if b_proj != h_proj:
                posture_upgraded = True
        except json.JSONDecodeError as exc:
            errors.append(f"C1-POSTURE-JSON-INVALID: {exc}")

    # Part 2: check changed/untracked walked surfaces + CPO-3 skills/agents against base_sha
    new_public_hits: list[str] = []
    if ledger_upgraded or posture_upgraded:
        changed = _changed_paths(root, base_sha, head_ref)
        walked_set = set(walked_files)
        for rel in sorted(changed & walked_set):
            if Path(rel).suffix.lower() in BINARY_EXTS:
                continue
            ok_h, head_txt, sym_err = _read_at_head(root, head_ref, rel)
            if sym_err:
                errors.append(sym_err)
                continue
            if not ok_h:
                continue
            head_hits = scan_cache.get(rel)
            if head_hits is None:
                head_hits = scan_text_for_pqc(head_txt)
                scan_cache[rel] = head_hits
            if not head_hits:
                continue
            rc_f, base_txt, _ = git_run(root, "show", f"{base_sha}:{rel}")
            base_hits = scan_text_for_pqc(base_txt) if rc_f == 0 else []
            if set(head_hits) - set(base_hits) or (rc_f != 0 and head_hits) or (
                _normalize_legal_text(head_txt) != _normalize_legal_text(base_txt) and head_hits
            ):
                new_public_hits.append(f"{rel}({','.join(head_hits)})")

        # Also cover CPO-3 rendered skill/agent catalog entries in C1
        for rel in sorted(changed):
            is_skill = rel.startswith("plugins/soleur/skills/") and rel.endswith("/SKILL.md")
            is_agent = rel.startswith("plugins/soleur/agents/") and rel.endswith(".md")
            if not (is_skill or is_agent):
                continue
            ok_h, head_txt, sym_err = _read_at_head(root, head_ref, rel)
            if sym_err:
                errors.append(sym_err)
                continue
            if not ok_h:
                continue
            head_hits, perrs = scan_cpo3_entry(rel, head_txt)
            errors.extend(f"{e} ({rel})" for e in perrs)
            if not head_hits:
                continue
            rc_f, base_txt, _ = git_run(root, "show", f"{base_sha}:{rel}")
            base_hits = scan_cpo3_entry(rel, base_txt)[0] if rc_f == 0 else []
            if set(head_hits) - set(base_hits) or (rc_f != 0 and head_hits) or (head_txt != base_txt and head_hits):
                new_public_hits.append(f"{rel}({','.join(head_hits)})")

        if new_public_hits:
            why = []
            if ledger_upgraded:
                why.append("public-security-claim-ledger P* upgrade")
            if posture_upgraded:
                why.append("encryption-posture-ledger claimability change")
            errors.append(
                f"C1-SELF-CERT: same-PR {' + '.join(why)} paired with public PQC claim(s): {' '.join(new_public_hits)}"
            )

    return errors


def _measure_cpu_ms(fn, text: str) -> float:
    t0 = time.process_time()
    fn(text)
    return (time.process_time() - t0) * 1000.0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("real_root")
    parser.add_argument("--root", required=True)
    parser.add_argument("--mode", choices=["full", "file", "c1", "cpo3", "prefilter", "redos", "pathspecs"], required=True)
    parser.add_argument("--file")
    parser.add_argument("--base")
    parser.add_argument("--head")
    parser.add_argument("--real-tree", action="store_true")
    parser.add_argument("--skip-c1", action="store_true")
    parser.add_argument("--skip-cpo3", action="store_true")
    args = parser.parse_args()

    if args.mode == "pathspecs":
        for _, spec in SURFACES:
            print(spec)
        return 0

    root = Path(args.root).resolve()

    if args.mode == "prefilter":
        samples = [
            "post-quantum", "quantum-resistant", "quantum-safe", "resistant to quantum computers",
            "PQ-TLS", "X25519MLKEM768", "ML-KEM-768", "Kyber768", "ML-DSA-65", "SLH-DSA",
            "FN-DSA", "Dilithium3", "SPHINCS+", "Falcon512", "HQC", "sntrup761x25519",
            "age1pq1qqqqqqqq", "FIPS 203", "FIPS 204", "FIPS 205", "CNSA 2.0", "RFC 10024",
            "harvest now decrypt later", "store now decrypt later", "HNDL", "SNDL", "CRQC", "PQC",
        ]
        missed = []
        for s in samples:
            norm = _normalize_legal_text(s)
            if not _has_pqc_prefilter_hit(norm) or not _fast_prefilter_hit(norm) or not PQC_OVERCLAIM_RE.search(norm):
                missed.append(s)
        if missed:
            print(f"PREFILTER-MISSED: {missed}")
            return 1
        print(f"PREFILTER-OK: {len(samples)} samples matched both prefilter and PQC_OVERCLAIM_RE")
        return 0

    if args.mode == "redos":
        # Warm up and verify linear scaling t(2N)/max(t(N), 2.0) < 3.5 AND < 500ms CPU cap
        # across scan_text_for_pqc, extract_agent_metadata, and extract_frontmatter_fields.
        # Keep delimited comments balanced per unit so all 150/300 lines reach _normalize_legal_text
        # and PQC_OVERCLAIM_RE.
        unit_scan = "post-" + " " * 120 + "quantum-not " + "<!--" * 10 + "{# " + "x" * 20 + " #}" + "----" * 10 + "\n"
        unit_agent = "<!-- foo:start -->" + "x" * 80 + "<!-- " * 20 + "-->\n"
        unit_skill = "  " + "word " * 40 + "\n"
        checks = [
            ("scan_text", scan_text_for_pqc, unit_scan * 150, unit_scan * 300),
            ("agent_summary", lambda s: extract_agent_metadata("---\nname: a\n---\n" + s, "eng/a.md"), unit_agent * 200, unit_agent * 400),
            ("skill_fm", lambda s: extract_skill_metadata("---\nname: s\ndescription: |\n" + s + "---\n", "s"), unit_skill * 200, unit_skill * 400),
        ]
        report = []
        for label, fn, s1, s2 in checks:
            fn(s1[:2000])  # warm-up
            t1 = _measure_cpu_ms(fn, s1)
            t2 = _measure_cpu_ms(fn, s2)
            ratio = t2 / max(t1, 2.0)
            report.append(f"{label}:t1={t1:.2f}ms,t2={t2:.2f}ms,ratio={ratio:.2f}")
            if t2 >= 500.0 or ratio >= 3.5:
                print(f"REDOS-SLOW: {label} t1={t1:.2f}ms t2={t2:.2f}ms ratio={ratio:.2f}")
                return 1
        print("REDOS-OK " + " ".join(report))
        return 0

    if args.mode == "file":
        rel = args.file
        sym_err = check_no_symlink_components(root, rel)
        if sym_err:
            print(sym_err)
            return 1
        fp = root / rel
        if not fp.is_file():
            print(f"MISSING-FILE: {rel}")
            return 1
        hits = scan_text_for_pqc(fp.read_text(encoding="utf-8", errors="replace"))
        if hits:
            print(f"PQC-CLAIM-HIT: {rel} classes={','.join(hits)}")
            return 1
        print(f"FILE-CLEAN: {rel}")
        return 0

    if args.mode == "cpo3":
        errs, scanned = scan_cpo3_catalog(root)
        if errs:
            for e in errs:
                print(e)
            return 1
        print(f"CPO3-OK: scanned={scanned}")
        return 0

    # full or c1 mode
    errors: list[str] = []
    walked, walk_errs = walk_surfaces(root)
    errors.extend(walk_errs)
    scan_cache: dict[str, list[str]] = {}

    if not args.skip_c1:
        base_sha, head_ref, base_err = resolve_git_base(root, args.base, args.head, args.real_tree)
        if base_err:
            errors.append(base_err)
        else:
            rc_bl, bl_txt, _ = git_run(root, "show", f"{base_sha}:{LEDGER_REL}")
            base_p: dict[str, dict[str, str]] = {}
            head_p: dict[str, dict[str, str]] = {}
            if rc_bl != 0:
                errors.append(f"LEDGER-BASE-UNREADABLE: {base_sha}:{LEDGER_REL}")
            else:
                base_p, claimable, lerrs = parse_p_ledger(bl_txt)
                errors.extend(lerrs)
                if claimable > 0:
                    errors.append(f"ISSUE-D-PER-ROW-BINDING-REQUIRED: {claimable} claimable P* row(s) at base {base_sha}")

            ok_hl, hl_txt, hl_sym = _read_at_head(root, head_ref, LEDGER_REL)
            if hl_sym:
                errors.append(hl_sym)
            elif not ok_hl:
                errors.append(f"LEDGER-HEAD-MISSING: {LEDGER_REL} missing at {head_ref}")
            else:
                head_p, head_claimable, hlerrs = parse_p_ledger(hl_txt)
                errors.extend(hlerrs)
                if head_claimable > 0 and args.mode == "full":
                    errors.append(f"ISSUE-D-PER-ROW-BINDING-REQUIRED: {head_claimable} claimable P* row(s) at HEAD")

            if rc_bl == 0 and ok_hl:
                errors.extend(check_c1(root, base_sha, head_ref, walked, base_p, head_p, scan_cache))

    # Whole-surface scan (when mode == full)
    if args.mode == "full":
        for rel in walked:
            if Path(rel).suffix.lower() in BINARY_EXTS:
                continue
            fp = root / rel
            if not fp.is_file() or fp.is_symlink():
                continue
            hits = scan_cache.get(rel)
            if hits is None:
                hits = scan_text_for_pqc(fp.read_text(encoding="utf-8", errors="replace"))
                scan_cache[rel] = hits
            if hits:
                errors.append(f"PQC-CLAIM-HIT: {rel} classes={','.join(hits)}")
        if not args.skip_cpo3:
            cpo_errs, cpo_scanned = scan_cpo3_catalog(root)
            errors.extend(cpo_errs)
        else:
            cpo_scanned = 0
        print(f"GUARD_FILES={len(walked)} CPO3_SCANNED={cpo_scanned}")

    if errors:
        for e in errors:
            print(e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
PYEOF

echo "=== pqc-public-claim-guard.test.sh ==="

# --------------------------------------------------------------------------------------------------
# 1. REAL TREE GUARD: all SURFACES + structural app/public closure + CPO-3 + C1 + affected parity
# --------------------------------------------------------------------------------------------------
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$REAL_ROOT" --mode full --real-tree 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then
  ok "real tree: all public surfaces, structural routes, CPO-3 catalog, and C1 merge-base clean"
else
  bad "real tree: guard failed" "$out"
fi

# Single-source SURFACES pathspecs for anti-vacuity & AFFECTED_*_PATHS parity
mapfile -t SURFACE_PATHSPECS < <(python3 "$GUARD_PY" "$REAL_ROOT" --root "$REAL_ROOT" --mode pathspecs)
TRACKED_N="$(cd "$REAL_ROOT" && git ls-files -z -- "${SURFACE_PATHSPECS[@]}" | tr -cd '\0' | wc -c | tr -d ' ')"
GUARD_FILES="$(sed -n 's/^GUARD_FILES=\([0-9]*\).*/\1/p' <<<"$out" | head -n 1)"
CASES=$((CASES + 1))
if [[ -n "$GUARD_FILES" && "$GUARD_FILES" -ge "$TRACKED_N" && "$GUARD_FILES" -gt "${#SURFACE_PATHSPECS[@]}" ]]; then
  ok "real tree anti-vacuity: walked $GUARD_FILES files (>= $TRACKED_N tracked across ${#SURFACE_PATHSPECS[@]} surfaces)"
else
  bad "real tree anti-vacuity failed" "GUARD_FILES=${GUARD_FILES:-empty} TRACKED_N=$TRACKED_N"
fi

# Parity: every SURFACES entry must be covered by AFFECTED_SCRIPTS_PQC_PUBLIC_CLAIM_GUARD_PATHS
CASES=$((CASES + 1))
rc=0
parity_out="$(python3 - "$REAL_ROOT" "${SURFACE_PATHSPECS[@]}" <<'PY'
import fnmatch, re, sys
from pathlib import Path
root = Path(sys.argv[1])
specs = sys.argv[2:]
text = (root / "scripts/lib/test-affected-paths.sh").read_text(encoding="utf-8")
m = re.search(r"AFFECTED_SCRIPTS_PQC_PUBLIC_CLAIM_GUARD_PATHS=\((.*?)\n\)", text, re.S)
if not m:
    print("AFFECTED_SCRIPTS_PQC_PUBLIC_CLAIM_GUARD_PATHS missing")
    sys.exit(1)
entries = re.findall(r'"([^"]+)"', m.group(1))
missing = []
for spec in specs:
    covered = False
    for e in entries:
        if e.startswith("glob:"):
            pat = e[5:]
            if spec == pat or fnmatch.fnmatch(spec, pat):
                covered = True
                break
        elif e.endswith("/"):
            if spec == e.rstrip("/") or spec.startswith(e):
                covered = True
                break
        else:
            if spec == e:
                covered = True
                break
    if not covered:
        missing.append(spec)
if missing:
    print("UNCOVERED-SURFACES:", ", ".join(missing))
    sys.exit(1)
PY
)" || rc=$?
if [[ "$rc" -eq 0 ]]; then
  ok "surface parity: every SURFACES pathspec is covered by AFFECTED_SCRIPTS_PQC_PUBLIC_CLAIM_GUARD_PATHS"
else
  bad "surface parity drift detected" "$parity_out"
fi

# --------------------------------------------------------------------------------------------------
# 2. Prefilter parity & linear ReDoS bound across all 3 parsers
# --------------------------------------------------------------------------------------------------
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$REAL_ROOT" --mode prefilter 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "prefilter parity: every PQC_OVERCLAIM_RE spelling passes post-normalization prefilter"; else bad "prefilter parity failed" "$out"; fi

CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$REAL_ROOT" --mode redos 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "ReDoS scaling bound: linear CPU scaling across all 3 parsers ($out)"; else bad "ReDoS bound exceeded" "$out"; fi

# --------------------------------------------------------------------------------------------------
# 3. Single-file fast-path shape, obfuscation, syntactic evasion, stray bytes, and must-PASS
# --------------------------------------------------------------------------------------------------
SINGLE="$WORK/single"
assert_fixture_dir "$SINGLE"
mkdir -p "$SINGLE"

for spec in \
  'plain-pq|We are post-quantum encrypted end to end.' \
  'ml-kem|Negotiates ML-KEM-768 on every hop.' \
  'x25519mlkem|Protected by X25519MLKEM768 hybrid key exchange.' \
  'fips-203|Compliant with FIPS 203 and CNSA 2.0.' \
  'sntrup|Uses sntrup761x25519 for transport.' \
  'age1pq1|Escrow key age1pq1qqqqqqqqqqqqqqqqqq.' \
  'quantum-resistant|Our platform is quantum-resistant.' \
  'hndl|Immune to harvest now decrypt later (HNDL) attacks.' \
  'html-comment|We ship post-<!--
multi-line
-->quantum encryption.' \
  'blank-line-html-comment|We ship post-<!--

-->quantum encryption.' \
  'nunjucks-comment|We ship post-{# hidden #}quantum encryption.' \
  'unclosed-nunjucks|const tag = "{#";
We are post-quantum protected.' \
  'jsx-comment|<div>post-{/* comment */}quantum</div>' \
  'unicode-escape|const s = "post-\u0071uantum";' \
  'turkish-dotless-i|Uses FıPS 203 compliance.' \
  'nbsp-emphasis|We use **post**&nbsp;quantum and _ML-KEM_ today.' \
  'unicode-dash|Uses post‑quantum key exchange.' \
  'cross-line-wrap|Uses post-
quantum cryptography.' \
  'wrapped-hndl|Protects against harvest
now
decrypt
later threats.'; do
  label="${spec%%|*}"
  body="${spec#*|}"
  printf '%s\n' "$body" > "$SINGLE/sample.md"
  CASES=$((CASES + 1))
  rc=0
  out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SINGLE" --mode file --file sample.md 2>&1)" || rc=$?
  if [[ "$rc" -eq 1 ]] && grep -qF "PQC-CLAIM-HIT" <<<"$out"; then
    ok "must-trip [$label] is RED"
  else
    bad "must-trip [$label] must be RED" "rc=$rc $out"
  fi
done

# Stray non-UTF-8 bytes (\xff\xfe) must still be scanned and caught
printf '\xff\xfe binary header\npost-quantum protected\n' > "$SINGLE/stray.txt"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SINGLE" --mode file --file stray.txt 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "PQC-CLAIM-HIT" <<<"$out"; then ok "must-trip: stray non-UTF-8 bytes file is scanned and RED"; else bad "stray bytes must be RED" "rc=$rc $out"; fi

# Non-canonical must-PASS variants (classical TLS / AES-256 / neutral copy)
for spec in \
  'classical-tls|All external traffic uses TLS 1.3 transport encryption.' \
  'aes-256|Customer data uses AES-256-GCM encryption at rest.' \
  'neutral-marketing|Soleur automates engineering workflows with human oversight.'; do
  label="${spec%%|*}"
  body="${spec#*|}"
  printf '%s\n' "$body" > "$SINGLE/clean.md"
  CASES=$((CASES + 1))
  rc=0
  out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SINGLE" --mode file --file clean.md 2>&1)" || rc=$?
  if [[ "$rc" -eq 0 ]]; then ok "must-pass [$label] exits 0"; else bad "must-pass [$label] must exit 0" "rc=$rc $out"; fi
done

# --------------------------------------------------------------------------------------------------
# 4. Compact synthetic temp git repo covering EVERY SURFACES + MUST_WALK + CPO-3 + ledgers (~45 files)
# --------------------------------------------------------------------------------------------------
SYN_REPO="$WORK/syn-repo"
assert_fixture_dir "$SYN_REPO"
python3 - "$SYN_REPO" "$REAL_ROOT" <<'PY'
import sys
from pathlib import Path

syn = Path(sys.argv[1])
real = Path(sys.argv[2])

files = {
    "plugins/soleur/docs/index.njk": "<h1>Soleur Docs</h1>\n",
    "plugins/soleur/docs/llms.txt.njk": "# Soleur\nStandard TLS 1.3.\n",
    "plugins/soleur/docs/_data/site.json": '{"name":"Soleur"}\n',
    "docs/legal/privacy-policy.md": "# Privacy Policy\nStandard TLS 1.3.\n",
    "README.md": "# Soleur\nAutomated engineering workflows.\n",
    "CONTRIBUTING.md": "# Contributing\nFollow standard guidelines.\n",
    "apps/web-platform/README.md": "# Web Platform\nNext.js application.\n",
    "apps/web-platform/app/page.tsx": "export default function Page(){ return <main>Hello</main>; }\n",
    "apps/web-platform/app/layout.tsx": "export default function Layout({children}:{children:any}){ return children; }\n",
    "apps/web-platform/app/manifest.ts": "export default function manifest(){ return { name: 'Soleur' }; }\n",
    "apps/web-platform/app/error.tsx": "export default function Err(){ return <div/>; }\n",
    "apps/web-platform/app/global-error.tsx": "export default function GErr(){ return <div/>; }\n",
    "apps/web-platform/app/shared/[token]/page.tsx": "export default function Shared(){ return <div/>; }\n",
    "apps/web-platform/public/offline.html": "<html><body>Offline</body></html>\n",
    "apps/web-platform/app/(auth)/login/page.tsx": "export default function Login(){ return <div/>; }\n",
    "apps/web-platform/app/(public)/pricing/page.tsx": "export default function Pricing(){ return <div/>; }\n",
    "apps/web-platform/app/(dashboard)/page.tsx": "export default function Dash(){ return <div/>; }\n",
    "apps/web-platform/components/settings/web-egress-toggle.tsx": "export function Toggle(){ return <button/>; }\n",
    "apps/web-platform/lib/legal/disclosures.ts": "export const DISCLOSURE = 'TLS 1.3';\n",
    "apps/web-platform/lib/legal/account-deletion-copy.ts": "export const COPY = 'Delete account';\n",
    "apps/web-platform/lib/approval-copy.ts": "export const APPROVAL = 'Approve';\n",
    "apps/web-platform/lib/web-egress-disclosure.ts": "export const EGRESS = 'Opt-in';\n",
    "apps/web-platform/lib/messages/copy.ts": "export const MSG = 'Hello';\n",
    "apps/web-platform/supabase/templates/confirm.html": "<p>Confirm your email</p>\n",
    "plugins/soleur/README.md": "# Soleur Plugin\n",
    "plugins/soleur/cursor/INSTRUCTIONS.md": "# Cursor instructions\n",
    "plugins/soleur/devin/INSTRUCTIONS.md": "# Devin instructions\n",
    "plugins/soleur/dsh/INSTRUCTIONS.md": "# DSH instructions\n",
    "plugins/soleur/.claude-plugin/plugin.json": '{"name":"soleur"}\n',
    "plugins/soleur/.claude-plugin/agents.manifest.json": '{"agents":[]}\n',
    "plugins/soleur/.antigravity-plugin/plugin.json": '{"name":"soleur"}\n',
    "plugins/soleur/.codex-plugin/plugin.json": '{"name":"soleur"}\n',
    "plugins/soleur/.cursor-plugin/plugin.json": '{"name":"soleur"}\n',
    "plugins/soleur/.devin-plugin/plugin.json": '{"name":"soleur"}\n',
    "plugins/soleur/vibe/plugin.json": '{"name":"soleur"}\n',
    ".claude-plugin/marketplace.json": '{"plugins":[]}\n',
    ".agents/plugins/marketplace.json": '{"plugins":[]}\n',
    ".cursor-plugin/marketplace.json": '{"plugins":[]}\n',
    "packages/opencode-plugin/package.json": '{"name":"opencode-plugin"}\n',
    "packages/opencode-plugin/README.md": "# OpenCode plugin\n",
    "packages/dsh-plugin/package.json": '{"name":"dsh-plugin"}\n',
    "packages/dsh-plugin/README.md": "# DSH plugin\n",
    "knowledge-base/marketing/post.md": "# Announcement\nStandard workflows.\n",
    "plugins/soleur/skills/other-skill/SKILL.md": "---\nname: other-skill\ndescription: Clean helper skill for formatting.\n---\n# Body\n",
    "plugins/soleur/agents/engineering/demo-agent.md": "---\nname: demo-agent\n---\nReviews architecture decisions for reliability.\n",
    "knowledge-base/legal/public-security-claim-ledger.md": (
        "# Public security claim ledger\n\n"
        "## Part 1A. Rows with a measured basis\n\n"
        "| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |\n"
        "|---|---|---|---|---|---|\n"
        "| P2 | Edge TLS | Probe | measured | owning ADR status: \"accepted\"; host class: production-image; [prod-unmeasured: pending] | yes |\n\n"
        "## Part 1B. Not yet claimable\n\n"
        "| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |\n"
        "|---|---|---|---|---|---|\n"
        "| P5 | Private link | Probe | dark | unverified: held | yes |\n"
    ),
    "scripts/encryption-posture-ledger.json": (
        '{\n'
        '  "connections": [\n'
        '    {\n'
        '      "id": "c1",\n'
        '      "in_transit": {\n'
        '        "pqc_kex": "classical-exception",\n'
        '        "disclosed_as": "not-publicly-claimed",\n'
        '        "tracking_issue": "#14964"\n'
        '      }\n'
        '    }\n'
        '  ],\n'
        '  "providers": [\n'
        '    {\n'
        '      "name": "Cloudflare",\n'
        '      "retrieved_on": "2026-12-09",\n'
        '      "notes": "initial"\n'
        '    }\n'
        '  ]\n'
        '}\n'
    ),
}
for rel, content in files.items():
    p = syn / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(content, encoding="utf-8")

vs = syn / "plugins/soleur/skills/verification-scaffold/SKILL.md"
vs.parent.mkdir(parents=True, exist_ok=True)
vs.write_text((real / "plugins/soleur/skills/verification-scaffold/SKILL.md").read_text(encoding="utf-8"), encoding="utf-8")
PY

git -C "$SYN_REPO" init -q -b main
git -C "$SYN_REPO" config user.email "test@example.com"
git -C "$SYN_REPO" config user.name "Test User"
git -C "$SYN_REPO" add -A
git -C "$SYN_REPO" commit -q -m "base"
BASE_SHA="$(git -C "$SYN_REPO" rev-parse HEAD)"
git -C "$SYN_REPO" update-ref refs/remotes/origin/main "$BASE_SHA"

# Unmodified compact synthetic repo control (full mode including CPO-3 + C1; scrub ambient CI base vars)
CASES=$((CASES + 1))
rc=0
out="$(env -u CI -u GITHUB_EVENT_NAME -u GITHUB_BASE_REF -u MERGE_GROUP_BASE_SHA \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode full 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "synthetic control: clean full-surface repo passes"; else bad "synthetic control failed" "$out"; fi

# Boundary surface injections (first, middle, copy module, sibling manifest, marketing)
for target in README.md plugins/soleur/docs/llms.txt.njk apps/web-platform/lib/approval-copy.ts .cursor-plugin/marketplace.json knowledge-base/marketing/post.md; do
  cp -p "$SYN_REPO/$target" "$WORK/orig.bak"
  printf '\nWe are post-quantum protected.\n' >> "$SYN_REPO/$target"
  CASES=$((CASES + 1))
  rc=0
  out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
  cp -p "$WORK/orig.bak" "$SYN_REPO/$target"
  if [[ "$rc" -eq 1 ]] && grep -qF "$target" <<<"$out"; then
    ok "surface mutation [$target] is RED and names path"
  else
    bad "surface mutation [$target] failed" "rc=$rc $out"
  fi
done

# Structural closure: unclassified new route under apps/web-platform/app/ + SVG retention
mkdir -p "$SYN_REPO/apps/web-platform/app/trust"
printf 'export default function Trust(){ return <div>ML-KEM protected</div>; }\n' > "$SYN_REPO/apps/web-platform/app/trust/page.tsx"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
rm -rf "$SYN_REPO/apps/web-platform/app/trust"
if [[ "$rc" -eq 1 ]] && grep -qF "apps/web-platform/app/trust/page.tsx" <<<"$out"; then
  ok "structural closure: unclassified new route apps/web-platform/app/trust/page.tsx is caught"
else
  bad "structural closure missed new route" "rc=$rc $out"
fi

printf '<svg><text>Post-quantum secured</text></svg>\n' > "$SYN_REPO/apps/web-platform/public/badge.svg"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
rm -f "$SYN_REPO/apps/web-platform/public/badge.svg"
if [[ "$rc" -eq 1 ]] && grep -qF "badge.svg" <<<"$out"; then
  ok "SVG retention: PQC text inside .svg is caught"
else
  bad "SVG retention missed .svg" "rc=$rc $out"
fi

# Neutral new marketing file must PASS
printf '# Launch note\nStandard TLS 1.3 and AES-256-GCM.\n' > "$SYN_REPO/knowledge-base/marketing/neutral-test.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
rm -f "$SYN_REPO/knowledge-base/marketing/neutral-test.md"
if [[ "$rc" -eq 0 ]]; then ok "must-pass: neutral marketing markdown exits 0"; else bad "neutral marketing file failed" "$out"; fi

# Missing surface / missing real MUST_WALK file / real symlink (zero test seams)
mv "$SYN_REPO/README.md" "$WORK/README.moved"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
mv "$WORK/README.moved" "$SYN_REPO/README.md"
if [[ "$rc" -eq 1 ]] && grep -qF "ZERO-FILES-SURFACE" <<<"$out" && grep -qF "MUST-WALK-MISSING: README.md" <<<"$out"; then
  ok "vacuity: missing README.md trips both ZERO-FILES-SURFACE and MUST-WALK-MISSING"
else
  bad "missing README.md must trip vacuity checks" "rc=$rc $out"
fi

mv "$SYN_REPO/docs/legal/privacy-policy.md" "$WORK/pp.moved"
printf '# Other legal doc\nNeutral text.\n' > "$SYN_REPO/docs/legal/other.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
rm -f "$SYN_REPO/docs/legal/other.md"
mv "$WORK/pp.moved" "$SYN_REPO/docs/legal/privacy-policy.md"
if [[ "$rc" -eq 1 ]] && grep -qF "MUST-WALK-MISSING: docs/legal/privacy-policy.md" <<<"$out"; then
  ok "vacuity: removing real MUST_WALK file docs/legal/privacy-policy.md fails closed without seams"
else
  bad "removing MUST_WALK file must fail closed" "rc=$rc $out"
fi

ln -s "$SYN_REPO/README.md" "$SYN_REPO/knowledge-base/marketing/evil-link.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
rm -f "$SYN_REPO/knowledge-base/marketing/evil-link.md"
if [[ "$rc" -eq 1 ]] && grep -qF "SYMLINK-REFUSED" <<<"$out"; then ok "symlink refusal: real symlink in surface is RED"; else bad "symlink must be RED" "rc=$rc $out"; fi

# --------------------------------------------------------------------------------------------------
# 5. CPO-3 catalog mutations (description, skill name:, agent name:, block scalar, YAML anchor)
# --------------------------------------------------------------------------------------------------
CPO_COPY="$WORK/cpo-copy"
assert_fixture_dir "$CPO_COPY"
mkdir -p "$CPO_COPY/plugins/soleur/skills/verification-scaffold" \
         "$CPO_COPY/plugins/soleur/skills/other-skill" \
         "$CPO_COPY/plugins/soleur/agents/engineering"

cp -p "$REAL_ROOT/plugins/soleur/skills/verification-scaffold/SKILL.md" "$CPO_COPY/plugins/soleur/skills/verification-scaffold/SKILL.md"
printf -- '---\nname: other-skill\ndescription: Clean helper skill for formatting.\n---\n# Body\n' > "$CPO_COPY/plugins/soleur/skills/other-skill/SKILL.md"
printf -- '---\nname: demo-agent\n---\nReviews architecture decisions for reliability.\n' > "$CPO_COPY/plugins/soleur/agents/engineering/demo-agent.md"

CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$CPO_COPY" --mode cpo3 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "CPO-3 control: verification-scaffold single pqc-crypto-lint carve-out passes"; else bad "CPO-3 control failed" "$out"; fi

# (a) Second PQC token in verification-scaffold/SKILL.md description -> RED
cp -p "$CPO_COPY/plugins/soleur/skills/verification-scaffold/SKILL.md" "$WORK/vs.bak"
sed -i 's/pqc-crypto-lint/pqc-crypto-lint and post-quantum protection/' "$CPO_COPY/plugins/soleur/skills/verification-scaffold/SKILL.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$CPO_COPY" --mode cpo3 2>&1)" || rc=$?
cp -p "$WORK/vs.bak" "$CPO_COPY/plugins/soleur/skills/verification-scaffold/SKILL.md"
if [[ "$rc" -eq 1 ]] && grep -qF "CPO3-SKILL-HIT" <<<"$out"; then ok "CPO-3 mutation (a): second PQC token in verification-scaffold is RED"; else bad "CPO-3 mutation (a) failed" "rc=$rc $out"; fi

# (b) pqc-crypto-lint in another skill -> RED
printf -- '---\nname: other-skill\ndescription: Runs pqc-crypto-lint on repos.\n---\n# Body\n' > "$CPO_COPY/plugins/soleur/skills/other-skill/SKILL.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$CPO_COPY" --mode cpo3 2>&1)" || rc=$?
printf -- '---\nname: other-skill\ndescription: Clean helper skill for formatting.\n---\n# Body\n' > "$CPO_COPY/plugins/soleur/skills/other-skill/SKILL.md"
if [[ "$rc" -eq 1 ]] && grep -qF "other-skill" <<<"$out"; then ok "CPO-3 mutation (b): pqc-crypto-lint in another skill is RED"; else bad "CPO-3 mutation (b) failed" "rc=$rc $out"; fi

# (c) PQC claim in agent first body summary line -> RED
printf -- '---\nname: demo-agent\n---\nVerifies post-quantum ML-KEM protection across production.\n' > "$CPO_COPY/plugins/soleur/agents/engineering/demo-agent.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$CPO_COPY" --mode cpo3 2>&1)" || rc=$?
printf -- '---\nname: demo-agent\n---\nReviews architecture decisions for reliability.\n' > "$CPO_COPY/plugins/soleur/agents/engineering/demo-agent.md"
if [[ "$rc" -eq 1 ]] && grep -qF "CPO3-AGENT-HIT" <<<"$out"; then ok "CPO-3 mutation (c): PQC claim in agent summary is RED"; else bad "CPO-3 mutation (c) failed" "rc=$rc $out"; fi

# (d) PQC token in skill frontmatter name: + block scalar |2 -> RED
printf -- '---\n"name": "post-quantum-audit"\n"description": |2\n  Clean helper.\n---\n# Body\n' > "$CPO_COPY/plugins/soleur/skills/other-skill/SKILL.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$CPO_COPY" --mode cpo3 2>&1)" || rc=$?
printf -- '---\nname: other-skill\ndescription: Clean helper skill for formatting.\n---\n# Body\n' > "$CPO_COPY/plugins/soleur/skills/other-skill/SKILL.md"
if [[ "$rc" -eq 1 ]] && grep -qF "CPO3-SKILL-HIT" <<<"$out"; then ok "CPO-3 mutation (d): PQC token in quoted skill name: is RED"; else bad "CPO-3 mutation (d) failed" "rc=$rc $out"; fi

# (e) PQC token in agent frontmatter name: -> RED
printf -- '---\nname: ml-kem-reviewer\n---\nReviews architecture decisions.\n' > "$CPO_COPY/plugins/soleur/agents/engineering/demo-agent.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$CPO_COPY" --mode cpo3 2>&1)" || rc=$?
printf -- '---\nname: demo-agent\n---\nReviews architecture decisions for reliability.\n' > "$CPO_COPY/plugins/soleur/agents/engineering/demo-agent.md"
if [[ "$rc" -eq 1 ]] && grep -qF "CPO3-AGENT-HIT" <<<"$out"; then ok "CPO-3 mutation (e): PQC token in agent frontmatter name: is RED"; else bad "CPO-3 mutation (e) failed" "rc=$rc $out"; fi

# (f) Clean skill name + PQC token inside block scalar |2 description -> RED
printf -- '---\nname: other-skill\ndescription: |2\n  Clean intro.\n  Provides post-quantum protection.\n---\n# Body\n' > "$CPO_COPY/plugins/soleur/skills/other-skill/SKILL.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$CPO_COPY" --mode cpo3 2>&1)" || rc=$?
printf -- '---\nname: other-skill\ndescription: Clean helper skill for formatting.\n---\n# Body\n' > "$CPO_COPY/plugins/soleur/skills/other-skill/SKILL.md"
if [[ "$rc" -eq 1 ]] && grep -qF "CPO3-SKILL-HIT" <<<"$out"; then ok "CPO-3 mutation (f): PQC token in block scalar |2 description is RED"; else bad "CPO-3 mutation (f) failed" "rc=$rc $out"; fi

# (g) YAML anchor in frontmatter description -> CPO3-YAML-ANCHOR-REFUSED
printf -- '---\nname: other-skill\ndescription: &anchor Clean helper.\n---\n# Body\n' > "$CPO_COPY/plugins/soleur/skills/other-skill/SKILL.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$CPO_COPY" --mode cpo3 2>&1)" || rc=$?
printf -- '---\nname: other-skill\ndescription: Clean helper skill for formatting.\n---\n# Body\n' > "$CPO_COPY/plugins/soleur/skills/other-skill/SKILL.md"
if [[ "$rc" -eq 1 ]] && grep -qF "CPO3-YAML-ANCHOR-REFUSED" <<<"$out"; then ok "CPO-3 mutation (g): YAML anchor in frontmatter is refused"; else bad "CPO-3 mutation (g) failed" "rc=$rc $out"; fi

# (h) Nested HTML comment in agent body -> CPO3-NESTED-HTML-COMMENT-REFUSED
printf -- '---\nname: demo-agent\n---\n<!<!---->-- hide -->We ship post-quantum ML-KEM protection.\n' > "$CPO_COPY/plugins/soleur/agents/engineering/demo-agent.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$CPO_COPY" --mode cpo3 2>&1)" || rc=$?
printf -- '---\nname: demo-agent\n---\nReviews architecture decisions for reliability.\n' > "$CPO_COPY/plugins/soleur/agents/engineering/demo-agent.md"
if [[ "$rc" -eq 1 ]] && grep -qF "CPO3-NESTED-HTML-COMMENT-REFUSED" <<<"$out"; then ok "CPO-3 mutation (h): nested HTML comment in agent body is refused"; else bad "CPO-3 mutation (h) failed" "rc=$rc $out"; fi

# --------------------------------------------------------------------------------------------------
# 6. Ledger fail-closed mutations via real commits in SYN_REPO (zero --ledger-override seam)
# --------------------------------------------------------------------------------------------------
run_ledger_branch_check() {
  local br="$1" expected_tok="$2" label="$3"
  CASES=$((CASES + 1))
  rc=0
  out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode full --skip-cpo3 --base "$BASE_SHA" --head "$br" 2>&1)" || rc=$?
  if [[ "$rc" -eq 1 ]] && grep -qF "$expected_tok" <<<"$out"; then
    ok "$label"
  else
    bad "$label" "rc=$rc $out"
  fi
}

git -C "$SYN_REPO" checkout -q -B led-malformed "$BASE_SHA"
printf '# Broken\nNo Part 1A table here.\n' > "$SYN_REPO/knowledge-base/legal/public-security-claim-ledger.md"
git -C "$SYN_REPO" commit -q -am "malformed"
run_ledger_branch_check led-malformed "LEDGER-MALFORMED" "ledger commit mutation: malformed table fails closed"

git -C "$SYN_REPO" checkout -q -B led-unmeasured-no "$BASE_SHA"
sed -i '/^| P2 /s/| yes |/| no |/' "$SYN_REPO/knowledge-base/legal/public-security-claim-ledger.md"
git -C "$SYN_REPO" commit -q -am "unmeasured-no"
run_ledger_branch_check led-unmeasured-no "LEDGER-INVALID-CLAIMABLE-ROW" "ledger commit mutation: Part 1A [prod-unmeasured:] marked no fails closed"

git -C "$SYN_REPO" checkout -q -B led-part1b-no "$BASE_SHA"
sed -i 's/| unverified: held | yes |/| unverified: held | no |/' "$SYN_REPO/knowledge-base/legal/public-security-claim-ledger.md"
git -C "$SYN_REPO" commit -q -am "part1b-no"
run_ledger_branch_check led-part1b-no "LEDGER-PART1B-CLAIM-FORBIDDEN" "ledger commit mutation: Part 1B marked no fails closed"

git -C "$SYN_REPO" checkout -q -B led-claimable "$BASE_SHA"
cat > "$SYN_REPO/knowledge-base/legal/public-security-claim-ledger.md" <<'EOF'
# Public security claim ledger

## Part 1A. Rows with a measured basis

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P2 | Edge TLS | Probe | measured | owning ADR status: "accepted"; host class: production-image; measured-commit: abcdef1 | no |

## Part 1B. Not yet claimable

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P5 | Private link | Probe | dark | unverified: held | yes |
EOF
git -C "$SYN_REPO" commit -q -am "claimable-p2"
run_ledger_branch_check led-claimable "ISSUE-D-PER-ROW-BINDING-REQUIRED" "ledger commit mutation: claimable_P_rows > 0 fails closed with ISSUE-D-PER-ROW-BINDING-REQUIRED"

# Deleted ledger at HEAD must fail closed (LEDGER-HEAD-MISSING)
git -C "$SYN_REPO" checkout -q -B led-deleted "$BASE_SHA"
rm -f "$SYN_REPO/knowledge-base/legal/public-security-claim-ledger.md"
git -C "$SYN_REPO" commit -q -am "deleted-ledger"
run_ledger_branch_check led-deleted "LEDGER-HEAD-MISSING" "ledger commit mutation: deleted ledger at HEAD fails closed"

# --------------------------------------------------------------------------------------------------
# 7. C1 anti-self-certification & CI topology tests in SYN_REPO
# --------------------------------------------------------------------------------------------------
# (7a) Same-PR ledger P2 yes->no + wrapped PQC claim in README.md -> C1-SELF-CERT
git -C "$SYN_REPO" checkout -q -B pr-self-cert "$BASE_SHA"
sed -i '/^| P2 /s/| yes |/| no |/' "$SYN_REPO/knowledge-base/legal/public-security-claim-ledger.md"
printf '\nWe use post-\nquantum TLS.\n' >> "$SYN_REPO/README.md"
git -C "$SYN_REPO" commit -q -am "self-cert"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 --base "$BASE_SHA" --head HEAD 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then
  ok "C1 (7a): same-PR P* upgrade + wrapped README PQC claim emits C1-SELF-CERT"
else
  bad "C1 (7a) must emit C1-SELF-CERT" "rc=$rc $out"
fi

# (7a2) Same-PR ledger evidence edit + CPO-3 skill description PQC claim -> C1-SELF-CERT
git -C "$SYN_REPO" checkout -q -B pr-cpo3-cert "$BASE_SHA"
sed -i 's/\[prod-unmeasured: pending\]/[prod-unmeasured: updated]/' "$SYN_REPO/knowledge-base/legal/public-security-claim-ledger.md"
sed -i 's/Clean helper skill/Post-quantum ML-KEM helper skill/' "$SYN_REPO/plugins/soleur/skills/other-skill/SKILL.md"
git -C "$SYN_REPO" commit -q -am "cpo3-self-cert"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 --base "$BASE_SHA" --head HEAD 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out" && grep -qF "other-skill/SKILL.md" <<<"$out"; then
  ok "C1 (7a2): same-PR ledger evidence edit + CPO-3 skill PQC claim emits C1-SELF-CERT"
else
  bad "C1 (7a2) must emit C1-SELF-CERT for CPO-3 skill" "rc=$rc $out"
fi

# (7b) Same-PR encryption-posture-ledger.json pqc_kex upgrade + README PQC claim -> C1-SELF-CERT
git -C "$SYN_REPO" checkout -q -B pr-posture-cert "$BASE_SHA"
sed -i 's/"classical-exception"/"hybrid-mlkem"/' "$SYN_REPO/scripts/encryption-posture-ledger.json"
printf '\nX25519MLKEM768 enabled.\n' >> "$SYN_REPO/README.md"
git -C "$SYN_REPO" commit -q -am "posture-self-cert"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 --base "$BASE_SHA" --head HEAD 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then
  ok "C1 (7b): same-PR encryption-posture pqc_kex upgrade + README PQC claim emits C1-SELF-CERT"
else
  bad "C1 (7b) must emit C1-SELF-CERT" "rc=$rc $out"
fi

# (7b2) Same-PR encryption-posture-ledger.json disclosed_as upgrade + README PQC claim -> C1-SELF-CERT
git -C "$SYN_REPO" checkout -q -B pr-disclosed-as "$BASE_SHA"
sed -i 's/"not-publicly-claimed"/"docs\/legal\/privacy-policy.md"/' "$SYN_REPO/scripts/encryption-posture-ledger.json"
printf '\nX25519MLKEM768 enabled.\n' >> "$SYN_REPO/README.md"
git -C "$SYN_REPO" commit -q -am "disclosed-as-self-cert"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 --base "$BASE_SHA" --head HEAD 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then
  ok "C1 (7b2): same-PR disclosed_as upgrade + README PQC claim emits C1-SELF-CERT"
else
  bad "C1 (7b2) must emit C1-SELF-CERT" "rc=$rc $out"
fi

# (7c) Non-vacuous benign metadata-only edit (retrieved_on/notes/tracking_issue) paired WITH
# a README PQC claim under --mode c1 must NOT emit C1-SELF-CERT (contrasted with 7b/7b2)
git -C "$SYN_REPO" checkout -q -B pr-benign "$BASE_SHA"
sed -i 's/"2026-12-09"/"2026-12-29"/; s/"initial"/"updated"/; s/"#14964"/"#14965"/' "$SYN_REPO/scripts/encryption-posture-ledger.json"
printf '\nX25519MLKEM768 note.\n' >> "$SYN_REPO/README.md"
git -C "$SYN_REPO" commit -q -am "benign-metadata-with-readme"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 --base "$BASE_SHA" --head HEAD 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then
  ok "C1 (7c): benign metadata edit (retrieved_on/notes/tracking_issue) does NOT trigger C1-SELF-CERT"
else
  bad "C1 (7c) benign metadata edit must not trigger C1-SELF-CERT" "rc=$rc $out"
fi

# (7d) RED + GREEN CI topologies: non-merge pull_request, MERGE_GROUP_BASE_SHA, 2-parent merge commit, push-to-main
git -C "$SYN_REPO" checkout -q pr-self-cert
CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=pull_request GITHUB_BASE_REF=main MERGE_GROUP_BASE_SHA="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then ok "C1 topology (RED): non-merge pull_request catches C1-SELF-CERT"; else bad "non-merge pull_request must catch C1-SELF-CERT" "rc=$rc $out"; fi

CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=merge_group MERGE_GROUP_BASE_SHA="$BASE_SHA" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then ok "C1 topology (RED): MERGE_GROUP_BASE_SHA catches C1-SELF-CERT"; else bad "MERGE_GROUP_BASE_SHA must catch C1-SELF-CERT" "rc=$rc $out"; fi

CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=push MERGE_GROUP_BASE_SHA="" GITHUB_BASE_REF="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then ok "C1 topology (RED): push-to-main catches C1-SELF-CERT"; else bad "push-to-main must catch C1-SELF-CERT" "rc=$rc $out"; fi

# 2-parent merge commit (HEAD^1=main, HEAD^2=pr-self-cert) must catch C1-SELF-CERT via merge-base(origin/main, HEAD)
git -C "$SYN_REPO" checkout -q main
printf '\nNeutral main line.\n' >> "$SYN_REPO/README.md"
git -C "$SYN_REPO" commit -q -am "main-advance"
git -C "$SYN_REPO" update-ref refs/remotes/origin/main "$(git -C "$SYN_REPO" rev-parse HEAD)"
git -C "$SYN_REPO" merge -q --no-ff -X theirs pr-self-cert -m "merge pr-self-cert"
CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=pull_request GITHUB_BASE_REF=main MERGE_GROUP_BASE_SHA="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then
  ok "C1 topology (RED): 2-parent merge commit catches C1-SELF-CERT"
else
  bad "2-parent merge commit must catch C1-SELF-CERT" "rc=$rc $out"
fi

# Clean push-to-main topology passes
git -C "$SYN_REPO" checkout -q -B main-clean "$BASE_SHA"
printf '\nNeutral push line.\n' >> "$SYN_REPO/README.md"
git -C "$SYN_REPO" commit -q -am "clean-push"
CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=push MERGE_GROUP_BASE_SHA="" GITHUB_BASE_REF="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "C1 topology (GREEN): push-to-main passes on clean commit"; else bad "push-to-main clean commit failed" "rc=$rc $out"; fi

# Fail-closed under CI=true when merge_group has empty or unresolvable MERGE_GROUP_BASE_SHA
CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=merge_group MERGE_GROUP_BASE_SHA="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-BASE-ERROR" <<<"$out"; then
  ok "C1 fail-closed: empty MERGE_GROUP_BASE_SHA on merge_group exits 1"
else
  bad "empty MERGE_GROUP_BASE_SHA on merge_group must exit 1" "rc=$rc $out"
fi

CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=merge_group MERGE_GROUP_BASE_SHA="0000000000000000000000000000000000000000" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-BASE-ERROR" <<<"$out"; then
  ok "C1 fail-closed: unresolvable MERGE_GROUP_BASE_SHA under CI=true exits 1"
else
  bad "unresolvable base under CI=true must exit 1" "rc=$rc $out"
fi

# Explicit --base override refused on --real-tree under CI=true
CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME="" MERGE_GROUP_BASE_SHA="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$SYN_REPO" --mode c1 --real-tree --base "$BASE_SHA" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "explicit base override forbidden" <<<"$out"; then
  ok "C1 hardening: --real-tree --base is refused under CI=true"
else
  bad "--real-tree --base must be refused under CI=true" "rc=$rc $out"
fi

# --------------------------------------------------------------------------------------------------
# 8. Harness discrimination: real guard passes; always-0, always-1, and diff-canonical stubs all fail
# --------------------------------------------------------------------------------------------------
STUB_DIR="$WORK/stubs"
assert_fixture_dir "$STUB_DIR"
mkdir -p "$STUB_DIR"
printf 'We are post-quantum protected.\n' > "$STUB_DIR/bad.md"
printf 'All traffic uses TLS 1.3.\n' > "$STUB_DIR/clean-a.md"
printf 'Automated engineering workflows with AES-256-GCM.\n' > "$STUB_DIR/clean-b.md"

cat > "$STUB_DIR/real-guard.sh" <<EOF
#!/usr/bin/env bash
python3 "$GUARD_PY" "$REAL_ROOT" --root "$STUB_DIR" --mode file --file "\$(basename "\$1")" >/dev/null 2>&1
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB_DIR/always0.sh"
printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB_DIR/always1.sh"
cat > "$STUB_DIR/diffonly.sh" <<EOF
#!/usr/bin/env bash
diff -q "$STUB_DIR/clean-a.md" "\$1" >/dev/null 2>&1
EOF
chmod 755 "$STUB_DIR"/*.sh

harness_eval() {
  local cmd="$1"
  ! bash "$cmd" "$STUB_DIR/bad.md" && bash "$cmd" "$STUB_DIR/clean-a.md" && bash "$cmd" "$STUB_DIR/clean-b.md"
}

CASES=$((CASES + 1))
if harness_eval "$STUB_DIR/real-guard.sh"; then
  ok "harness discrimination: real guard passes must-trip + both non-canonical must-pass cases"
else
  bad "harness discrimination: real guard failed evaluation"
fi

CASES=$((CASES + 1))
if bash "$STUB_DIR/diffonly.sh" "$STUB_DIR/clean-a.md" && ! bash "$STUB_DIR/diffonly.sh" "$STUB_DIR/clean-b.md"; then
  ok "harness discrimination: diffonly.sh accepts canonical clean-a.md and rejects non-canonical clean-b.md"
else
  bad "harness discrimination: diffonly.sh stub is misconfigured"
fi

for stub in always0.sh always1.sh diffonly.sh; do
  CASES=$((CASES + 1))
  if ! harness_eval "$STUB_DIR/$stub"; then
    ok "harness discrimination: $stub fails harness evaluation"
  else
    bad "harness discrimination: $stub unexpectedly passed harness"
  fi
done

# --- Summary & anti-vacuity floor -----------------------------------------------------------------
printf '\npqc-public-claim-guard.test.sh: pass=%d fail=%d cases=%d\n' "$PASS" "$FAIL" "$CASES"
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf 'CONSERVATION MISMATCH: pass(%d) + fail(%d) != cases(%d)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
MIN_CASES=72
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf 'FLOOR TRIPPED: only %d cases ran, expected at least %d\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
exit 0
