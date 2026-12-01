#!/usr/bin/env python3
"""Mechanical markdown-reach census for the web-platform mutation batteries (#12717).

The census is deliberately conservative about graph membership and deliberately strict about
repository escapes: it enumerates the exact battery judge files, follows their static import
closure plus vitest config/setup files, and fails on any allowlisted-markdown reference that
appears in the same small lexical window as a filesystem/git/read-root construct. Data strings
for tenant KB paths and synthetic fixture repositories are not live input; unclassifiable live
access fails the proof rather than being waved through.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
APP = ROOT / "apps/web-platform"
APPROVAL = APP / "test/approval-guard1-mutation.test.sh"
DESTROY = APP / "test/destroy-ask-mutation.test.sh"
HOME = APP / "test/home-census-mutations.test.sh"


def targets() -> set[str]:
    out: set[str] = set()
    text = APPROVAL.read_text()
    assign = dict(re.findall(r'^(T_[A-Z0-9]+)\s*=\s*"([^"]+)"', text, re.M))
    missing = []
    for row in re.findall(r"^M\((.*?)(?=^M\(|^PYTBL)", text, re.M | re.S):
        ts = re.findall(r"\bT_[A-Z0-9]+\b", row)
        if "STATIC" in row:
            continue
        if not ts or ts[-1] not in assign:
            missing.append(row[:80])
        else:
            out.add(assign[ts[-1]])
    if missing or len(assign) < 20:
        raise SystemExit(f"approval mutant target extraction failed: missing={missing[:2]} assignments={len(assign)}")

    dtext = DESTROY.read_text()
    floor = re.search(r"declare -A FLOOR=\((.*?)\)", dtext)
    if not floor:
        raise SystemExit("destroy FLOOR table not found")
    out.update(re.findall(r'\["([^"]+)"\]=', floor.group(1)))

    htext = HOME.read_text()
    tests = re.search(r'^TESTS="([^"]+)"', htext, re.M)
    if not tests:
        raise SystemExit("home TESTS assignment not found")
    out.update(tests.group(1).split())
    if len(out) < 40:
        raise SystemExit(f"target census implausibly small: {len(out)}")
    return out


IMPORT_RE = re.compile(r'''(?:import(?:\s+type)?(?:[^'";]*?\sfrom\s*)?|export[^'";]*?\sfrom\s*|import\s*\(|require\s*\()["']([^"']+)["']''')


def resolve_import(spec: str, base: Path) -> Path | None:
    if spec.startswith("@/"):
        cand = APP / spec[2:]
    elif spec.startswith("."):
        cand = (base.parent / spec).resolve()
    else:
        return None
    candidates = []
    if cand.suffix:
        candidates.append(cand)
        if cand.suffix == ".js":
            candidates += [cand.with_suffix(".ts"), cand.with_suffix(".tsx")]
    else:
        candidates += [cand.with_suffix(ext) for ext in (".ts", ".tsx", ".js", ".mjs")]
        candidates += [cand / "index.ts", cand / "index.tsx"]
    for item in candidates:
        try:
            resolved = item.resolve()
        except OSError:
            continue
        if item.exists() and item.is_file() and (resolved == ROOT or ROOT in resolved.parents):
            return resolved
    return None


def import_closure(seed_targets: set[str]) -> set[Path]:
    seeds = [(APP / t).resolve() for t in sorted(seed_targets)]
    seeds += [
        (APP / f).resolve()
        for f in (
            "vitest.config.ts",
            "test/setup-node.ts",
            "test/setup-dom.ts",
            "test/global-setup-git-tripwire.ts",
            "test/repo-wide-suites.ts",
        )
    ]
    seen: set[Path] = set()
    stack = seeds
    while stack:
        path = stack.pop()
        if path in seen or not path.exists():
            continue
        seen.add(path)
        try:
            text = path.read_text(errors="replace")
        except OSError:
            continue
        for spec in IMPORT_RE.findall(text):
            resolved = resolve_import(spec, path)
            if resolved and resolved not in seen:
                stack.append(resolved)
    if len(seen) < 100:
        raise SystemExit(f"import closure implausibly small: {len(seen)}")
    return seen


MD_TOKEN = re.compile(r"knowledge-base/|\b(?:README|AGENTS|CLAUDE)\.md\b")
ACCESS_OR_ROOT = re.compile(
    r"__dirname|GITHUB_WORKSPACE|GIT_DIR|\bgit\s+(?:show|cat-file)\b|"
    r"\b(?:readFile|readFileSync|readdir|readdirSync|createReadStream|opendir|statSync|lstatSync|existsSync|realpathSync?)\b|"
    r"\b(?:join|resolve)\s*\([^\n]*(?:\broot\b|\brepoRoot\b|\bREPO_ROOT\b)",
    re.I,
)
DANGEROUS_ESCAPE = re.compile(r"GITHUB_WORKSPACE|(?:^|[^A-Za-z0-9_])GIT_DIR(?:ECTORY)?\s*=")


def scan_closure(files: set[Path]) -> list[str]:
    findings: list[str] = []
    for path in sorted(files):
        try:
            lines = path.read_text(errors="replace").splitlines()
        except OSError as exc:
            findings.append(f"{path}: unreadable: {exc}")
            continue
        for index, line in enumerate(lines):
            stripped = line.strip()
            if stripped.startswith(("//", "/*", "*")):
                continue
            if MD_TOKEN.search(line):
                window = "\n".join(lines[max(0, index - 2): index + 3])
                if ACCESS_OR_ROOT.search(window):
                    findings.append(f"{path.relative_to(ROOT)}:{index + 1}: unclassified allowlisted-markdown access window: {stripped[:160]}")
            if DANGEROUS_ESCAPE.search(line):
                # Adjudicated fixture-only GIT_DIR uses: mutation tests point git at isolated temporary fixture
                # repositories, never the checkout. A new GIT_DIR shape fails closed until classified here.
                fixture_git_dir = (
                    "dir.gitDir" in line
                    or "join(cwd, \".git\")" in line
                    or "join(b.dir, \".git\")" in line
                    or "savedGitDir" in line
                    or "process.env.GIT_DIR = saved" in line
                    or "\"/other/.git\"" in line
                    or line.strip().startswith("test(\"hardened: server GIT_DIR")
                )
                if not fixture_git_dir:
                    findings.append(f"{path.relative_to(ROOT)}:{index + 1}: repository escape construct requires adjudication: {stripped[:160]}")
    return findings


def scan_harnesses() -> list[str]:
    findings: list[str] = []
    for path in (APPROVAL, DESTROY, HOME):
        for number, line in enumerate(path.read_text().splitlines(), 1):
            stripped = line.strip()
            if stripped.startswith("#") or "knowledge-base" not in line:
                continue
            if re.search(r"\b(?:ln|cp|rsync|git)\b.*knowledge-base", line):
                findings.append(f"{path.relative_to(ROOT)}:{number}: harness copies/links live knowledge-base: {stripped[:160]}")
    return findings


def main() -> int:
    seed_targets = targets()
    closure = import_closure(seed_targets)
    findings = scan_closure(closure) + scan_harnesses()
    if findings:
        print("webplat mutation markdown-reach census FAILED", file=sys.stderr)
        for row in findings[:80]:
            print(row, file=sys.stderr)
        if len(findings) > 80:
            print(f"... {len(findings) - 80} more", file=sys.stderr)
        return 1
    print(f"webplat mutation markdown-reach census ok targets={len(seed_targets)} reachable_files={len(closure)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
