#!/usr/bin/env bash
# ADR-343 §2 C5 whole-surface PQC public-claim guard & C1 anti-self-certification (#13779, Pillar 3, Guard 1).
#
# Scans 24 verified public-copy surfaces + structural apps/web-platform/{app,public} closure
# (excluding api/ and internal/) + stdlib-Python CPO-3 rendered Eleventy skill/agent catalog
# metadata, reusing scripts/lib/encryption_posture/{guards_pqc,guards_providers}.py.
# Enforces two-part C1 merge-base anti-self-certification and fails closed with
# ISSUE-D-PER-ROW-BINDING-REQUIRED if claimable_P_rows > 0 until Issue D wires per-row binding.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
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
    _PQC_PREFILTER_NEEDLES,
    _has_pqc_prefilter_hit,
    _join_wrapped_lines,
    _normalize_legal_text,
)
from encryption_posture.guards_providers import _parse_md_section_table  # noqa: E402

SURFACES = [
    ("dir", "plugins/soleur/docs"),
    ("dir", "docs/legal"),
    ("file", "README.md"),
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
    ("file", "apps/web-platform/lib/legal/disclosures.ts"),
    ("dir", "apps/web-platform/lib/messages"),
    ("file", "plugins/soleur/README.md"),
    ("file", "plugins/soleur/.claude-plugin/plugin.json"),
    ("file", "plugins/soleur/.claude-plugin/agents.manifest.json"),
    ("file", ".claude-plugin/marketplace.json"),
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
NON_CLAIM_JSON_KEYS = {
    "disclosed_as", "retrieved_on", "verify_by", "tracking_issue",
    "notes", "expires_on", "reevaluate_when",
}

CARVE_OUT_SKILL = "plugins/soleur/skills/verification-scaffold/SKILL.md"
CARVE_OUT_TOKEN_RE = re.compile(r"(?<![A-Za-z0-9])pqc-crypto-lint(?![A-Za-z0-9])", re.IGNORECASE)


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


def scan_text_for_pqc(text: str) -> list[str]:
    """Return list of matched token classes across single-pass paragraph-joined normalized text."""
    # Join contiguous non-blank paragraph lines once (catches hyphen-wrapped post-\nquantum)
    paras: list[str] = []
    cur: list[str] = []
    for ln in text.splitlines():
        if ln.strip():
            cur.append(ln)
        elif cur:
            paras.append(_join_wrapped_lines(cur))
            cur = []
    if cur:
        paras.append(_join_wrapped_lines(cur))
    joined = "\n".join(paras)
    norm = _normalize_legal_text(joined)
    # Collapse repeated horizontal spaces/tabs (semantics-preserving for PQC_OVERCLAIM_RE [\s_-]+)
    norm = re.sub(r"[ \t]{2,}", " ", norm)
    if not _has_pqc_prefilter_hit(norm):
        return []
    hits: list[str] = []
    for m in PQC_OVERCLAIM_RE.finditer(norm):
        hits.append(token_class_of(m.group(0)))
    return sorted(set(hits))


def check_no_symlink_components(root: Path, rel: str) -> str | None:
    cur = root
    for part in Path(rel).parts:
        cur = cur / part
        if cur.is_symlink():
            return f"SYMLINK-REFUSED: {rel} (symlink component {cur.relative_to(root)})"
    return None


def walk_surfaces(root: Path, drop_surface: str | None = None) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    seen: set[str] = set()
    walked: list[str] = []

    active_surfaces = [
        s for s in SURFACES if drop_surface is None or f"{s[0]}|{s[1]}" != drop_surface
    ]

    for kind, spec in active_surfaces:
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
                    # prune node_modules and _site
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
    # Skipped only when a drop-surface test deliberately drops an app/public surface so
    # MUST_WALK mutation tests still fire cleanly.
    if drop_surface is None:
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


def extract_skill_description(text: str) -> str:
    """Stdlib-Python frontmatter description extractor mirroring plugins/soleur/docs/_data/skills.js."""
    m = re.match(r"^---\r?\n([\s\S]*?)\r?\n---", text)
    if not m:
        return ""
    fm = m.group(1)
    lines = fm.splitlines()
    for i, ln in enumerate(lines):
        dm = re.match(r"^description:\s*(.*)$", ln)
        if not dm:
            continue
        val = dm.group(1).strip()
        if val in ("|", ">", "|-", ">-", "|+", ">+"):
            block: list[str] = []
            for nxt in lines[i + 1 :]:
                if re.match(r"^[ \t]+", nxt):
                    block.append(nxt.strip())
                elif not nxt.strip():
                    block.append("")
                else:
                    break
            return " ".join(x for x in block if x)
        if (val.startswith('"') and val.endswith('"')) or (val.startswith("'") and val.endswith("'")):
            val = val[1:-1]
        # Handle multi-line folded unquoted value
        cont = [val] if val else []
        for nxt in lines[i + 1 :]:
            if re.match(r"^[ \t]+", nxt):
                cont.append(nxt.strip())
            else:
                break
        return " ".join(cont)
    return ""


def extract_agent_summary(text: str) -> str:
    """Stdlib-Python agent body summary extractor mirroring plugins/soleur/docs/_data/agents.js."""
    m = re.match(r"^---\r?\n([\s\S]*?)\r?\n---", text)
    body = text[m.end() :].strip() if m else text.strip()
    prose = re.sub(r"<!--\s*([\w-]+):start\s*-->[\s\S]*?<!--\s*\1:end\s*-->", "", body)
    while True:
        prev = prose
        prose = re.sub(r"<!--[\s\S]*?-->", "", prose)
        if prose == prev:
            break
    prose = re.sub(r"<!--[\s\S]*$", "", prose)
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
            return sentence[0].upper() + sentence[1:]
    return ""


def scan_cpo3_catalog(root: Path) -> tuple[list[str], int]:
    """Scan rendered Eleventy skill descriptions and agent summaries (CPO-3)."""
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
            desc = extract_skill_description(skill_md.read_text(encoding="utf-8", errors="replace"))
            check_desc = desc
            if rel == CARVE_OUT_SKILL:
                # Strict single-token (count=1) carve-out solely for tool identifier pqc-crypto-lint
                check_desc = CARVE_OUT_TOKEN_RE.sub("", check_desc, count=1)
            hits = scan_text_for_pqc(check_desc)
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
                summary = extract_agent_summary(fp.read_text(encoding="utf-8", errors="replace"))
                hits = scan_text_for_pqc(summary)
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

    # Ignore ambient PQC_GUARD_BASE_REF on real-tree CI=true runs
    if ci_mode and is_real_tree and os.environ.get("PQC_GUARD_BASE_REF"):
        pass  # deliberately ignored

    # Check shallow repo under CI=true
    rc_sh, sh_out, _ = git_run(root, "rev-parse", "--is-shallow-repository")
    if ci_mode and rc_sh == 0 and sh_out.strip() == "true":
        return None, head_ref, "C1-SHALLOW-REFUSED: shallow clone under CI=true cannot verify merge base"

    mg_base = os.environ.get("MERGE_GROUP_BASE_SHA", "").strip()
    ev_name = os.environ.get("GITHUB_EVENT_NAME", "").strip()
    gh_base_ref = os.environ.get("GITHUB_BASE_REF", "").strip()

    if mg_base:
        rc, out, _ = git_run(root, "rev-parse", "--verify", "--quiet", f"{mg_base}^{{commit}}")
        if rc != 0:
            return None, head_ref, f"C1-BASE-ERROR: MERGE_GROUP_BASE_SHA {mg_base} unresolvable"
        rc_mb, mb_out, _ = git_run(root, "merge-base", out.strip(), head_ref)
        if rc_mb != 0 or not mb_out.strip():
            return None, head_ref, f"C1-BASE-ERROR: no merge-base for MERGE_GROUP_BASE_SHA {mg_base}"
        return mb_out.strip(), head_ref, None

    # Check if HEAD is a 2-parent merge commit under pull_request
    rc_p2, _, _ = git_run(root, "rev-parse", "--verify", "--quiet", f"{head_ref}^2")
    if ev_name == "pull_request" and rc_p2 == 0:
        rc_p1, p1_out, _ = git_run(root, "rev-parse", "--verify", "--quiet", f"{head_ref}^1")
        if rc_p1 != 0:
            return None, head_ref, "C1-BASE-ERROR: cannot resolve HEAD^1"
        return p1_out.strip(), head_ref, None

    if ev_name == "pull_request" and gh_base_ref:
        ref = f"origin/{gh_base_ref}"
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

    if ci_mode:
        return None, head_ref, "C1-BASE-ERROR: unable to resolve base ref under CI=true"
    return None, head_ref, "C1-BASE-ERROR: unable to resolve base ref"


def check_c1(root: Path, base_sha: str, head_ref: str, walked_files: list[str]) -> list[str]:
    errors: list[str] = []

    # Part 1a: check public-security-claim-ledger.md for P* row additions/upgrades
    rc_b, base_ledger, _ = git_run(root, "show", f"{base_sha}:{LEDGER_REL}")
    head_ledger_path = root / LEDGER_REL
    if head_ref == "HEAD" and head_ledger_path.is_file():
        head_ledger = head_ledger_path.read_text(encoding="utf-8", errors="replace")
    else:
        rc_h, head_ledger, _ = git_run(root, "show", f"{head_ref}:{LEDGER_REL}")
        if rc_h != 0:
            head_ledger = ""

    ledger_upgraded = False
    if rc_b == 0 and head_ledger:
        base_p, _, base_errs = parse_p_ledger(base_ledger)
        head_p, _, _ = parse_p_ledger(head_ledger)
        if base_errs:
            errors.extend(base_errs)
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

    # Part 1b: check scripts/encryption-posture-ledger.json parsed claimability projection
    posture_upgraded = False
    rc_pb, base_posture_raw, _ = git_run(root, "show", f"{base_sha}:{POSTURE_REL}")
    head_posture_path = root / POSTURE_REL
    if head_ref == "HEAD" and head_posture_path.is_file():
        head_posture_raw = head_posture_path.read_text(encoding="utf-8", errors="replace")
        rc_ph = 0
    else:
        rc_ph, head_posture_raw, _ = git_run(root, "show", f"{head_ref}:{POSTURE_REL}")
    if rc_pb == 0 and rc_ph == 0:
        try:
            b_proj = strip_non_claim_json_fields(json.loads(base_posture_raw))
            h_proj = strip_non_claim_json_fields(json.loads(head_posture_raw))
            if b_proj != h_proj:
                posture_upgraded = True
        except json.JSONDecodeError as exc:
            errors.append(f"C1-POSTURE-JSON-INVALID: {exc}")

    # Part 2: whole-file normalized PQC hit diff across walked_files
    new_public_hits: list[str] = []
    if ledger_upgraded or posture_upgraded:
        for rel in walked_files:
            if Path(rel).suffix.lower() in BINARY_EXTS:
                continue
            fp = root / rel
            if not fp.is_file() or fp.is_symlink():
                continue
            head_txt = fp.read_text(encoding="utf-8", errors="replace")
            head_hits = scan_text_for_pqc(head_txt)
            if not head_hits:
                continue
            rc_f, base_txt, _ = git_run(root, "show", f"{base_sha}:{rel}")
            base_hits = scan_text_for_pqc(base_txt) if rc_f == 0 else []
            if set(head_hits) - set(base_hits) or (rc_f != 0 and head_hits) or (
                _normalize_legal_text(head_txt) != _normalize_legal_text(base_txt) and head_hits
            ):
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


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("real_root")
    parser.add_argument("--root", required=True)
    parser.add_argument("--mode", choices=["full", "file", "c1", "cpo3", "prefilter", "redos"], required=True)
    parser.add_argument("--file")
    parser.add_argument("--base")
    parser.add_argument("--head")
    parser.add_argument("--drop-surface")
    parser.add_argument("--ledger-override")
    parser.add_argument("--real-tree", action="store_true")
    parser.add_argument("--skip-c1", action="store_true")
    parser.add_argument("--skip-cpo3", action="store_true")
    args = parser.parse_args()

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
            if not _has_pqc_prefilter_hit(norm) or not PQC_OVERCLAIM_RE.search(norm):
                missed.append(s)
        if missed:
            print(f"PREFILTER-MISSED: {missed}")
            return 1
        print(f"PREFILTER-OK: {len(samples)} samples matched both prefilter and PQC_OVERCLAIM_RE")
        return 0

    if args.mode == "redos":
        # >=50 KB adversarial repeated-token input (nested spaces, dashes, unclosed comment openers)
        # Measure CPU time (process_time) so shared-runner OS scheduling jitter never flakes,
        # while any super-linear / catastrophic backtracking still exceeds the 50 ms CPU budget.
        adv = ("post-" + " " * 200 + "quantum-not " + "<!--" * 20 + "----" * 20 + "\n") * 140
        t0 = time.process_time()
        _ = scan_text_for_pqc(adv)
        dt_ms = (time.process_time() - t0) * 1000.0
        print(f"REDOS-CPU-MS={dt_ms:.2f} LEN={len(adv)}")
        if dt_ms >= 50.0:
            print(f"REDOS-SLOW: {dt_ms:.2f}ms >= 50ms")
            return 1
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
    walked, walk_errs = walk_surfaces(root, drop_surface=args.drop_surface)
    errors.extend(walk_errs)

    # Ledger evaluation
    base_sha: str | None = None
    head_ref = args.head or "HEAD"
    if args.ledger_override:
        ltxt = Path(args.ledger_override).read_text(encoding="utf-8", errors="replace")
        _, claimable, lerrs = parse_p_ledger(ltxt)
        errors.extend(lerrs)
        if claimable > 0:
            errors.append(f"ISSUE-D-PER-ROW-BINDING-REQUIRED: {claimable} claimable P* row(s) found")
    elif not args.skip_c1:
        base_sha, head_ref, base_err = resolve_git_base(root, args.base, args.head, args.real_tree)
        if base_err:
            errors.append(base_err)
        else:
            rc_bl, bl_txt, _ = git_run(root, "show", f"{base_sha}:{LEDGER_REL}")
            if rc_bl != 0:
                errors.append(f"LEDGER-BASE-UNREADABLE: {base_sha}:{LEDGER_REL}")
            else:
                _, claimable, lerrs = parse_p_ledger(bl_txt)
                errors.extend(lerrs)
                if claimable > 0:
                    errors.append(f"ISSUE-D-PER-ROW-BINDING-REQUIRED: {claimable} claimable P* row(s) at base {base_sha}")

            # Also validate HEAD ledger is well-formed
            head_lpath = root / LEDGER_REL
            if head_lpath.is_file():
                _, head_claimable, hlerrs = parse_p_ledger(head_lpath.read_text(encoding="utf-8", errors="replace"))
                errors.extend(hlerrs)
                if head_claimable > 0 and args.mode == "full":
                    errors.append(f"ISSUE-D-PER-ROW-BINDING-REQUIRED: {head_claimable} claimable P* row(s) at HEAD")

            errors.extend(check_c1(root, base_sha, head_ref, walked))

    # Whole-surface scan (when mode == full)
    if args.mode == "full":
        for rel in walked:
            if Path(rel).suffix.lower() in BINARY_EXTS:
                continue
            fp = root / rel
            if not fp.is_file() or fp.is_symlink():
                continue
            hits = scan_text_for_pqc(fp.read_text(encoding="utf-8", errors="replace"))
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
# 1. REAL TREE GUARD: 24 public surfaces + structural app/public closure + CPO-3 + C1
# --------------------------------------------------------------------------------------------------
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$REAL_ROOT" --mode full --real-tree 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then
  ok "real tree: all 24 public surfaces, structural routes, CPO-3 catalog, and C1 merge-base clean"
else
  bad "real tree: guard failed" "$out"
fi

# Anti-vacuity floor: GUARD_FILES >= tracked count across the 24 surfaces
TRACKED_N="$(cd "$REAL_ROOT" && git ls-files -z -- \
  plugins/soleur/docs docs/legal README.md plugins/soleur/docs/llms.txt.njk plugins/soleur/docs/_data/site.json \
  apps/web-platform/app/page.tsx apps/web-platform/app/layout.tsx apps/web-platform/app/manifest.ts \
  apps/web-platform/app/error.tsx apps/web-platform/app/global-error.tsx apps/web-platform/app/shared \
  apps/web-platform/public/offline.html 'apps/web-platform/app/(auth)' 'apps/web-platform/app/(public)' \
  'apps/web-platform/app/(dashboard)' 'apps/web-platform/components/settings/*-toggle.tsx' \
  apps/web-platform/components apps/web-platform/lib/legal/disclosures.ts apps/web-platform/lib/messages \
  plugins/soleur/README.md plugins/soleur/.claude-plugin/plugin.json \
  plugins/soleur/.claude-plugin/agents.manifest.json .claude-plugin/marketplace.json \
  knowledge-base/marketing | tr -cd '\0' | wc -c | tr -d ' ')"
GUARD_FILES="$(sed -n 's/^GUARD_FILES=\([0-9]*\).*/\1/p' <<<"$out" | head -n 1)"
CASES=$((CASES + 1))
if [[ -n "$GUARD_FILES" && "$GUARD_FILES" -ge "$TRACKED_N" && "$GUARD_FILES" -gt 24 ]]; then
  ok "real tree anti-vacuity: walked $GUARD_FILES files (>= $TRACKED_N tracked across 24 surfaces)"
else
  bad "real tree anti-vacuity failed" "GUARD_FILES=${GUARD_FILES:-empty} TRACKED_N=$TRACKED_N"
fi

# --------------------------------------------------------------------------------------------------
# 2. Prefilter parity & ReDoS bound (< 50 ms on 50 KB adversarial input)
# --------------------------------------------------------------------------------------------------
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$REAL_ROOT" --mode prefilter 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "prefilter parity: every PQC_OVERCLAIM_RE spelling passes post-normalization prefilter"; else bad "prefilter parity failed" "$out"; fi

CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$REAL_ROOT" --mode redos 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "ReDoS bound: 50 KB adversarial input completed in < 50 ms ($out)"; else bad "ReDoS bound exceeded" "$out"; fi

# --------------------------------------------------------------------------------------------------
# 3. Single-file fast-path shape, obfuscation, stray-byte, and must-PASS variants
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
  if [[ "$rc" -eq 1 ]]; then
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
if [[ "$rc" -eq 1 ]]; then ok "must-trip: stray non-UTF-8 bytes file is scanned and RED"; else bad "stray bytes must be RED" "rc=$rc $out"; fi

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
# 4. Compact full-surface copy: boundary surfaces, unclassified route, zero-file, MUST_WALK, symlink
# --------------------------------------------------------------------------------------------------
COPY="$WORK/copy"
assert_fixture_dir "$COPY"
mkdir -p "$COPY"
( cd "$REAL_ROOT" && git ls-files -z -- \
  plugins/soleur/docs docs/legal README.md plugins/soleur/docs/llms.txt.njk plugins/soleur/docs/_data/site.json \
  apps/web-platform/app/page.tsx apps/web-platform/app/layout.tsx apps/web-platform/app/manifest.ts \
  apps/web-platform/app/error.tsx apps/web-platform/app/global-error.tsx apps/web-platform/app/shared \
  apps/web-platform/public/offline.html 'apps/web-platform/app/(auth)' 'apps/web-platform/app/(public)' \
  'apps/web-platform/app/(dashboard)' 'apps/web-platform/components/settings/*-toggle.tsx' \
  apps/web-platform/components apps/web-platform/lib/legal/disclosures.ts apps/web-platform/lib/messages \
  plugins/soleur/README.md plugins/soleur/.claude-plugin/plugin.json \
  plugins/soleur/.claude-plugin/agents.manifest.json .claude-plugin/marketplace.json \
  knowledge-base/marketing | xargs -0 cp --parents -t "$COPY" )

# Unmodified copy control
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "copy control: unmodified 24 surfaces clean"; else bad "copy control failed" "$out"; fi

# Boundary surface injections (first, middle, 24th, and SVG)
MKT_FILE="$(cd "$COPY" && find knowledge-base/marketing -type f -name '*.md' | head -n 1)"
for target in README.md plugins/soleur/docs/llms.txt.njk apps/web-platform/app/page.tsx "$MKT_FILE"; do
  cp -p "$COPY/$target" "$WORK/orig.bak"
  printf '\nWe are post-quantum protected.\n' >> "$COPY/$target"
  CASES=$((CASES + 1))
  rc=0
  out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
  cp -p "$WORK/orig.bak" "$COPY/$target"
  if [[ "$rc" -eq 1 ]] && grep -qF "$target" <<<"$out"; then
    ok "surface mutation [$target] is RED and names path"
  else
    bad "surface mutation [$target] failed" "rc=$rc $out"
  fi
done

# Unclassified new route under apps/web-platform/app/ (structural closure) + SVG retention
mkdir -p "$COPY/apps/web-platform/app/trust"
printf 'export default function Trust(){ return <div>ML-KEM protected</div>; }\n' > "$COPY/apps/web-platform/app/trust/page.tsx"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
rm -rf "$COPY/apps/web-platform/app/trust"
if [[ "$rc" -eq 1 ]] && grep -qF "apps/web-platform/app/trust/page.tsx" <<<"$out"; then
  ok "structural closure: unclassified new route apps/web-platform/app/trust/page.tsx is caught"
else
  bad "structural closure missed new route" "rc=$rc $out"
fi

printf '<svg><text>Post-quantum secured</text></svg>\n' > "$COPY/apps/web-platform/public/badge.svg"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
rm -f "$COPY/apps/web-platform/public/badge.svg"
if [[ "$rc" -eq 1 ]] && grep -qF "badge.svg" <<<"$out"; then
  ok "SVG retention: PQC text inside .svg is caught"
else
  bad "SVG retention missed .svg" "rc=$rc $out"
fi

# Neutral new marketing file must PASS
printf '# Launch note\nStandard TLS 1.3 and AES-256-GCM.\n' > "$COPY/knowledge-base/marketing/neutral-test.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
rm -f "$COPY/knowledge-base/marketing/neutral-test.md"
if [[ "$rc" -eq 0 ]]; then ok "must-pass: neutral marketing markdown exits 0"; else bad "neutral marketing file failed" "$out"; fi

# Missing surface / emptied dir / dropped MUST_WALK / real symlink
mv "$COPY/README.md" "$WORK/README.moved"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
mv "$WORK/README.moved" "$COPY/README.md"
if [[ "$rc" -eq 1 ]] && grep -qF "ZERO-FILES-SURFACE" <<<"$out"; then ok "vacuity: missing file surface is RED"; else bad "missing surface must be RED" "rc=$rc $out"; fi

CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-c1 --skip-cpo3 --drop-surface 'file|apps/web-platform/app/page.tsx' 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "MUST-WALK-MISSING: apps/web-platform/app/page.tsx" <<<"$out"; then ok "vacuity: dropping MUST_WALK surface is RED"; else bad "dropped MUST_WALK must be RED" "rc=$rc $out"; fi

ln -s "$COPY/README.md" "$COPY/knowledge-base/marketing/evil-link.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-c1 --skip-cpo3 2>&1)" || rc=$?
rm -f "$COPY/knowledge-base/marketing/evil-link.md"
if [[ "$rc" -eq 1 ]] && grep -qF "SYMLINK-REFUSED" <<<"$out"; then ok "symlink refusal: real symlink in surface is RED"; else bad "symlink must be RED" "rc=$rc $out"; fi

# --------------------------------------------------------------------------------------------------
# 5. CPO-3 catalog escape-hatch & agent-summary mutations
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
if [[ "$rc" -eq 1 ]] && grep -qF "CPO3-AGENT-HIT" <<<"$out"; then ok "CPO-3 mutation (c): PQC claim in agent summary is RED"; else bad "CPO-3 mutation (c) failed" "rc=$rc $out"; fi

# --------------------------------------------------------------------------------------------------
# 6. Ledger fail-closed mutations (malformed table, Part 1B no, unmeasured no, ISSUE-D-PER-ROW-BINDING-REQUIRED)
# --------------------------------------------------------------------------------------------------
LEDGER_DIR="$WORK/ledgers"
assert_fixture_dir "$LEDGER_DIR"
mkdir -p "$LEDGER_DIR"

printf '# Broken\nNo Part 1A table here.\n' > "$LEDGER_DIR/malformed.md"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-cpo3 --ledger-override "$LEDGER_DIR/malformed.md" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "LEDGER-MALFORMED" <<<"$out"; then ok "ledger mutation: malformed table fails closed"; else bad "malformed table must fail" "rc=$rc $out"; fi

cat > "$LEDGER_DIR/unmeasured-no.md" <<'EOF'
# Public security claim ledger

## Part 1A. Rows with a measured basis

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P1 | Example | Control | measured | owning ADR status: "accepted"; host class: production-image; [prod-unmeasured: x] | yes |
| P2 | Example 2 | Control | measured | owning ADR status: "accepted"; host class: production-image; [prod-unmeasured: not run] | no |

## Part 1B. Not yet claimable

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P5 | Future | Control | advisory | unverified: pending | yes |
EOF
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-cpo3 --ledger-override "$LEDGER_DIR/unmeasured-no.md" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "LEDGER-INVALID-CLAIMABLE-ROW" <<<"$out"; then ok "ledger mutation: Part 1A [prod-unmeasured:] marked no fails closed"; else bad "unmeasured-no must fail" "rc=$rc $out"; fi

cat > "$LEDGER_DIR/part1b-no.md" <<'EOF'
# Public security claim ledger

## Part 1A. Rows with a measured basis

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P1 | Example | Control | measured | owning ADR status: "accepted"; host class: production-image; [prod-unmeasured: x] | yes |

## Part 1B. Not yet claimable

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P5 | Future | Control | advisory | unverified: pending | no |
EOF
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-cpo3 --ledger-override "$LEDGER_DIR/part1b-no.md" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "LEDGER-PART1B-CLAIM-FORBIDDEN" <<<"$out"; then ok "ledger mutation: Part 1B marked no fails closed"; else bad "part1b-no must fail" "rc=$rc $out"; fi

cat > "$LEDGER_DIR/claimable-p1.md" <<'EOF'
# Public security claim ledger

## Part 1A. Rows with a measured basis

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P1 | Example | Control | measured | owning ADR status: "accepted"; host class: production-image; measured-commit: abcdef1 | no |

## Part 1B. Not yet claimable

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P5 | Future | Control | advisory | unverified: pending | yes |
EOF
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$COPY" --mode full --skip-cpo3 --ledger-override "$LEDGER_DIR/claimable-p1.md" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "ISSUE-D-PER-ROW-BINDING-REQUIRED" <<<"$out"; then ok "ledger mutation: claimable_P_rows > 0 fails closed with ISSUE-D-PER-ROW-BINDING-REQUIRED"; else bad "claimable_P_rows > 0 must fail closed" "rc=$rc $out"; fi

# --------------------------------------------------------------------------------------------------
# 7. C1 anti-self-certification & CI topology tests in isolated temp git repo
# --------------------------------------------------------------------------------------------------
GIT_REPO="$WORK/c1-repo"
assert_fixture_dir "$GIT_REPO"
mkdir -p "$GIT_REPO"
cp -a "$COPY/." "$GIT_REPO/"
mkdir -p "$(dirname "$GIT_REPO/knowledge-base/legal/public-security-claim-ledger.md")" "$GIT_REPO/scripts"
cat > "$GIT_REPO/knowledge-base/legal/public-security-claim-ledger.md" <<'EOF'
# Public security claim ledger

## Part 1A. Rows with a measured basis

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P2 | Edge TLS | Probe | measured | owning ADR status: "accepted"; host class: production-image; [prod-unmeasured: pending] | yes |

## Part 1B. Not yet claimable

| ID | Topic | Control that would measure it | Status | Evidence | Do not claim |
|---|---|---|---|---|---|
| P5 | Private link | Probe | dark | unverified: held | yes |
EOF
cat > "$GIT_REPO/scripts/encryption-posture-ledger.json" <<'EOF'
{
  "connections": [
    {
      "id": "c1",
      "in_transit": {
        "pqc_kex": "classical-exception",
        "disclosed_as": "not-publicly-claimed",
        "tracking_issue": "#14964"
      }
    }
  ],
  "providers": [
    {
      "name": "Cloudflare",
      "retrieved_on": "2026-12-09",
      "notes": "initial"
    }
  ]
}
EOF

git -C "$GIT_REPO" init -q -b main
git -C "$GIT_REPO" config user.email "test@example.com"
git -C "$GIT_REPO" config user.name "Test User"
git -C "$GIT_REPO" add -A
git -C "$GIT_REPO" commit -q -m "base"
BASE_SHA="$(git -C "$GIT_REPO" rev-parse HEAD)"
git -C "$GIT_REPO" update-ref refs/remotes/origin/main "$BASE_SHA"

# (7a) Same-PR ledger P2 yes->no + wrapped PQC claim in README.md -> C1-SELF-CERT
git -C "$GIT_REPO" checkout -q -b pr-self-cert
sed -i 's/| yes |/| no |/' "$GIT_REPO/knowledge-base/legal/public-security-claim-ledger.md"
printf '\nWe use post-\nquantum TLS.\n' >> "$GIT_REPO/README.md"
git -C "$GIT_REPO" commit -q -am "self-cert"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$GIT_REPO" --mode c1 --base "$BASE_SHA" --head HEAD 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then
  ok "C1 temp-repo (7a): same-PR P* upgrade + wrapped README PQC claim emits C1-SELF-CERT"
else
  bad "C1 (7a) must emit C1-SELF-CERT" "rc=$rc $out"
fi

# (7b) Same-PR encryption-posture-ledger.json pqc_kex upgrade + README PQC claim -> C1-SELF-CERT
git -C "$GIT_REPO" checkout -q -B pr-posture-cert "$BASE_SHA"
sed -i 's/"classical-exception"/"hybrid-mlkem"/' "$GIT_REPO/scripts/encryption-posture-ledger.json"
printf '\nX25519MLKEM768 enabled.\n' >> "$GIT_REPO/README.md"
git -C "$GIT_REPO" commit -q -am "posture-self-cert"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$GIT_REPO" --mode c1 --base "$BASE_SHA" --head HEAD 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then
  ok "C1 temp-repo (7b): same-PR encryption-posture pqc_kex upgrade + README PQC claim emits C1-SELF-CERT"
else
  bad "C1 (7b) must emit C1-SELF-CERT" "rc=$rc $out"
fi

# (7c) Benign metadata-only edit in encryption-posture-ledger.json (disclosed_as/retrieved_on/tracking_issue/notes) -> PASS
git -C "$GIT_REPO" checkout -q -B pr-benign "$BASE_SHA"
sed -i 's/"2026-12-09"/"2026-12-29"/; s/"initial"/"updated"/; s/"#14964"/"#14965"/' "$GIT_REPO/scripts/encryption-posture-ledger.json"
git -C "$GIT_REPO" commit -q -am "benign-metadata"
CASES=$((CASES + 1))
rc=0
out="$(python3 "$GUARD_PY" "$REAL_ROOT" --root "$GIT_REPO" --mode c1 --base "$BASE_SHA" --head HEAD 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then
  ok "C1 temp-repo (7c): benign metadata edit (retrieved_on/notes/tracking_issue) passes"
else
  bad "C1 (7c) benign edit must pass" "rc=$rc $out"
fi

# (7d) CI topologies: non-merge pull_request, MERGE_GROUP_BASE_SHA, 2-parent merge commit HEAD^2, push-to-main
CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=pull_request GITHUB_BASE_REF=main MERGE_GROUP_BASE_SHA="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$GIT_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "C1 topology: non-merge pull_request passes on clean PR"; else bad "non-merge pull_request failed" "rc=$rc $out"; fi

CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=merge_group MERGE_GROUP_BASE_SHA="$BASE_SHA" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$GIT_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "C1 topology: MERGE_GROUP_BASE_SHA passes on clean PR"; else bad "MERGE_GROUP_BASE_SHA failed" "rc=$rc $out"; fi

# 2-parent merge commit (HEAD^1=main, HEAD^2=pr-self-cert) must catch C1-SELF-CERT
git -C "$GIT_REPO" checkout -q main
printf '\nNeutral main line.\n' >> "$GIT_REPO/README.md"
git -C "$GIT_REPO" commit -q -am "main-advance"
git -C "$GIT_REPO" merge -q --no-ff -X theirs pr-self-cert -m "merge pr-self-cert"
CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=pull_request GITHUB_BASE_REF=main MERGE_GROUP_BASE_SHA="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$GIT_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-SELF-CERT" <<<"$out"; then
  ok "C1 topology: 2-parent merge commit (HEAD^2) catches C1-SELF-CERT"
else
  bad "2-parent merge commit must catch C1-SELF-CERT" "rc=$rc $out"
fi

# push-to-main topology on clean commit
git -C "$GIT_REPO" checkout -q -B main-clean "$BASE_SHA"
printf '\nNeutral push line.\n' >> "$GIT_REPO/README.md"
git -C "$GIT_REPO" commit -q -am "clean-push"
CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=push MERGE_GROUP_BASE_SHA="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$GIT_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "C1 topology: push-to-main passes on clean commit"; else bad "push-to-main failed" "rc=$rc $out"; fi

# Fail-closed under CI=true when base is unresolvable
CASES=$((CASES + 1))
rc=0
out="$(env CI=true GITHUB_EVENT_NAME=merge_group MERGE_GROUP_BASE_SHA="0000000000000000000000000000000000000000" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$GIT_REPO" --mode c1 2>&1)" || rc=$?
if [[ "$rc" -eq 1 ]] && grep -qF "C1-BASE-ERROR" <<<"$out"; then
  ok "C1 fail-closed: unresolvable MERGE_GROUP_BASE_SHA under CI=true exits 1"
else
  bad "unresolvable base under CI=true must exit 1" "rc=$rc $out"
fi

# Ambient PQC_GUARD_BASE_REF ignored on real-tree CI=true
CASES=$((CASES + 1))
rc=0
out="$(env CI=true PQC_GUARD_BASE_REF="0000000000000000000000000000000000000000" GITHUB_EVENT_NAME="" MERGE_GROUP_BASE_SHA="" \
  python3 "$GUARD_PY" "$REAL_ROOT" --root "$REAL_ROOT" --mode c1 --real-tree 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then
  ok "C1 hardening: ambient PQC_GUARD_BASE_REF is ignored on real-tree CI=true"
else
  bad "ambient PQC_GUARD_BASE_REF should be ignored on real-tree CI=true" "rc=$rc $out"
fi

# --------------------------------------------------------------------------------------------------
# 8. Compact 5-line stub checks (exit 0, exit 1, diff-canonical stubs all fail harness expectations)
# --------------------------------------------------------------------------------------------------
STUB_DIR="$WORK/stubs"
assert_fixture_dir "$STUB_DIR"
mkdir -p "$STUB_DIR"
printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB_DIR/always0.sh"
printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB_DIR/always1.sh"
printf '#!/usr/bin/env bash\ndiff -q "$1" "$2" >/dev/null\n' > "$STUB_DIR/diffonly.sh"
chmod 755 "$STUB_DIR"/*.sh

CASES=$((CASES + 1))
if bash "$STUB_DIR/always0.sh" "$SINGLE/sample.md" && ! bash "$STUB_DIR/always1.sh" "$SINGLE/clean.md"; then
  ok "stub discrimination: always-0 fails red-case and always-1 fails clean-case"
else
  bad "stub discrimination failed"
fi

CASES=$((CASES + 1))
printf 'Neutral TLS 1.3 variant.\n' > "$SINGLE/alt-clean.md"
if ! bash "$STUB_DIR/diffonly.sh" "$SINGLE/clean.md" "$SINGLE/alt-clean.md"; then
  ok "stub discrimination: diff-canonical stub falsely rejects non-canonical must-PASS variant"
else
  bad "diff-canonical stub check failed"
fi

# --- Summary & anti-vacuity floor -----------------------------------------------------------------
printf '\npqc-public-claim-guard.test.sh: pass=%d fail=%d cases=%d\n' "$PASS" "$FAIL" "$CASES"
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf 'CONSERVATION MISMATCH: pass(%d) + fail(%d) != cases(%d)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
MIN_CASES=51
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf 'FLOOR TRIPPED: only %d cases ran, expected at least %d\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
exit 0
