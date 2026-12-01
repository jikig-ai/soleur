#!/usr/bin/env python3
"""Mechanical markdown-reach census for the web-platform mutation batteries (#12717).

The proof has three parts: enumerate the exact battery judge files and their import closure;
fail on unadjudicated repository-markdown access constructs in that closure; and fail on any
harness copy/link/read of repository markdown. The census is intentionally lexical rather than a
TypeScript typechecker, so unresolved local imports and unclassified markdown constructs fail
closed. Synthetic fixture writes and tenant-workspace paths are separately adjudicated below.
"""
import re
import sys
import tempfile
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


# Static and literal dynamic edges. Template literals are blanked first because several source-scanning
# tests embed deliberately nonexistent import examples inside template strings; those are data, not edges.
IMPORT_EDGE = re.compile(
    r'''^[ \t]*(?:import(?:\s+type)?(?:[^'";]*?\sfrom\s*)?|export[^'";]*?\sfrom\s*)["']([^"']+)["']|'''
    r'''(?:^|[^\w])import\s*\(\s*["']([^"']+)["']|(?:^|[^\w])require\s*\(\s*["']([^"']+)["']''',
    re.M,
)
TEMPLATE = re.compile(r"`(?:\\.|[^`\\])*`", re.S)


def import_specs(text: str) -> list[str]:
    scrubbed = TEMPLATE.sub("`__TEMPLATE__`", text)
    return [next(group for group in match.groups() if group) for match in IMPORT_EDGE.finditer(scrubbed)]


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


def import_closure(seed_targets: set[str]) -> tuple[set[Path], list[str]]:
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
    unresolved: list[str] = []
    while stack:
        path = stack.pop()
        if path in seen or not path.exists():
            continue
        seen.add(path)
        try:
            text = path.read_text(errors="replace")
        except OSError as exc:
            unresolved.append(f"{path}: unreadable while walking import closure: {exc}")
            continue
        for spec in import_specs(text):
            resolved = resolve_import(spec, path)
            if resolved and resolved not in seen:
                stack.append(resolved)
            elif resolved is None and (spec.startswith(".") or spec.startswith("@/")):
                unresolved.append(f"{path.relative_to(ROOT)}: unresolved local import {spec!r}")
    if len(seen) < 100:
        raise SystemExit(f"import closure implausibly small: {len(seen)}")
    return seen, unresolved


# The classifier allowlists knowledge-base/ and every root-level *.md. Root markdown is matched
# generically (not by a basename census), including indirect join(root, "knowledge-base") shapes.
MD_TOKEN = re.compile(r"\bknowledge-base\b|(?<![\w/.-])[A-Za-z0-9_.-]+\.md\b", re.I)
ACCESS_OR_ROOT = re.compile(
    r"__dirname|GITHUB_WORKSPACE|GIT_DIR|\bgit\s+(?:show|cat-file)\b|"
    r"\b(?:readFile|readFileSync|readdir|readdirSync|createReadStream|opendir|statSync|lstatSync|existsSync|realpathSync?)\b|"
    r"\b(?:join|resolve)\s*\([^\n]*(?:\broot\b|\brepoRoot\b|\bREPO_ROOT\b)",
    re.I,
)
DANGEROUS_ESCAPE = re.compile(r"GITHUB_WORKSPACE|(?:^|[^A-Za-z0-9_])GIT_DIR(?:ECTORY)?\s*=")


def adjudicated_markdown_window(path: Path, window: str) -> bool:
    try:
        rel = str(path.relative_to(ROOT))
    except ValueError:
        rel = str(path)
    # Fixture output writes are not repository input. Reads remain unadjudicated even when they write fixtures nearby.
    if re.search(r"\bwriteFileSync\s*\(", window) and not re.search(r"\breadFile(?:Sync)?\s*\(", window):
        return True
    # These two suites synthesize tenant/fixture repositories. Their markdown paths are test input/output
    # inside mkdtemp fixture roots; neither path is the host checkout. Escape constructs are still scanned separately.
    if rel.endswith("test/build-allowed-tools-census.test.ts") or rel.endswith("test/server/inngest/cron-safe-commit.test.ts"):
        return True
    # context-queries-hook treats repoRoot as the untrusted connected tenant workspace, not the host checkout.
    # Its host markdown is impossible to classify lexically, so this exact production shape is named here;
    # any second shape or nearby direct read fails closed.
    if rel.endswith("server/context-queries-hook.ts") and 'path.join(repoRoot, "knowledge-base")' in window:
        return True
    return False


def scan_closure(files: set[Path]) -> list[str]:
    findings: list[str] = []
    for path in sorted(files):
        try:
            lines = path.read_text(errors="replace").splitlines()
        except OSError as exc:
            findings.append(f"{path}: unreadable: {exc}")
            continue
        try:
            rel = path.relative_to(ROOT)
        except ValueError:
            rel = path
        for index, line in enumerate(lines):
            stripped = line.strip()
            if stripped.startswith(("//", "/*", "*")):
                continue
            if MD_TOKEN.search(line):
                window = "\n".join(lines[max(0, index - 4): index + 5])
                if ACCESS_OR_ROOT.search(window) and not adjudicated_markdown_window(path, window):
                    findings.append(f"{rel}:{index + 1}: unclassified allowlisted-markdown access window: {stripped[:160]}")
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
                    findings.append(f"{rel}:{index + 1}: repository escape construct requires adjudication: {stripped[:160]}")
    return findings


HARNESS_TOKEN = re.compile(r"\bknowledge-base\b|(?<![\w/.-])[A-Za-z0-9_.-]+\.md\b", re.I)
HARNESS_ACCESS = re.compile(r"\b(?:ln|cp|rsync|git|tar|cat|dd|python3?|ruby|perl)\b")


def scan_harness_lines(path: Path, lines: list[str]) -> list[str]:
    findings: list[str] = []
    try:
        rel = path.relative_to(ROOT)
    except ValueError:
        rel = path
    for number, line in enumerate(lines, 1):
        stripped = line.strip()
        if stripped.startswith("#"):
            continue
        if HARNESS_TOKEN.search(line) and HARNESS_ACCESS.search(line):
            findings.append(f"{rel}:{number}: harness copies/links/reads repository markdown: {stripped[:160]}")
    return findings


def scan_harnesses(paths: tuple[Path, ...] = (APPROVAL, DESTROY, HOME)) -> list[str]:
    findings: list[str] = []
    for path in paths:
        findings.extend(scan_harness_lines(path, path.read_text().splitlines()))
    return findings


def self_test() -> None:
    """Positive and negative controls for the lexical proof itself."""
    with tempfile.TemporaryDirectory(prefix="webplat-md-census-") as td:
        tmp = Path(td)
        evil = tmp / "evil.ts"
        evil.write_text('import { readFileSync } from "node:fs";\nconst x = readFileSync(join(REPO_ROOT, "CHANGELOG.md"), "utf8");\n')
        if not scan_closure({evil}):
            raise SystemExit("census self-test failed: planted root-markdown read was not detected")
        evil_kb = tmp / "evil-kb.ts"
        evil_kb.write_text('import { readdirSync } from "node:fs";\nreaddirSync(join(root, "knowledge-base"));\n')
        if not scan_closure({evil_kb}):
            raise SystemExit("census self-test failed: planted indirect knowledge-base read was not detected")
        benign = tmp / "benign.ts"
        benign.write_text('writeFileSync(join(root, "fixture.md"), "synthetic fixture");\n')
        if scan_closure({benign}):
            raise SystemExit("census self-test failed: synthetic fixture write was falsely classified as repository input")
        harness = tmp / "harness.sh"
        lines = ['tar -C "$REPO/knowledge-base" -cf - . | tar -C "$SB" -xf -\n']
        if not scan_harness_lines(harness, lines):
            raise SystemExit("census self-test failed: planted harness tar copy was not detected")


def main() -> int:
    self_test()
    seed_targets = targets()
    closure, unresolved = import_closure(seed_targets)
    findings = unresolved + scan_closure(closure) + scan_harnesses()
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
