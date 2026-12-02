#!/usr/bin/env python3
"""Mechanical markdown-reach census for the web-platform mutation batteries (#12717).

The proof has three parts: enumerate the exact battery judge files and their import closure;
fail on unadjudicated repository-markdown access constructs in that closure; and fail on any
harness copy/link/read of repository markdown. The census is intentionally lexical rather than a
TypeScript typechecker, so unresolved local imports, non-literal dynamic imports, and unclassified
markdown constructs fail closed. Synthetic fixture writes and tenant-workspace paths are
shape-specifically adjudicated below; there is no whole-file exemption.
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


def strip_comments_and_mask(text: str) -> tuple[str, bytearray]:
    """Blank JS/TS comments without moving offsets; mask string/template literal contents.

    Template expressions (``${ ... }``) remain code: hiding a dynamic import in one must not
    defeat the census. This is a lexer for the small lexical questions asked here, not a TypeScript
    parser; ambiguous or non-literal import forms therefore fail closed below.
    """
    out = list(text)
    mask = bytearray(len(text))
    state = "code"
    quote = ""
    escaped = False
    regex_escaped = False
    regex_class = False
    template_expr_depths: list[int] = []
    i = 0

    def blank(start: int, end: int) -> None:
        for pos in range(start, end):
            if out[pos] != "\n":
                out[pos] = " "

    def regex_can_start(pos: int) -> bool:
        j = pos - 1
        while j >= 0 and text[j].isspace():
            j -= 1
        if j < 0:
            return True
        if text[j] in "=([{,:;!&|?+-*%^~<>":
            return True
        word_end = j + 1
        while j >= 0 and (text[j].isalnum() or text[j] in "_$"):
            j -= 1
        return text[j + 1:word_end] in {"return", "throw", "case", "delete", "typeof", "void", "in", "of"}

    while i < len(text):
        c = text[i]
        nxt = text[i + 1] if i + 1 < len(text) else ""
        if state == "code":
            if c == "/" and nxt == "/":
                end = text.find("\n", i + 2)
                if end == -1:
                    end = len(text)
                blank(i, end)
                i = end
                continue
            if c == "/" and nxt == "*":
                end = text.find("*/", i + 2)
                end = len(text) if end == -1 else end + 2
                blank(i, end)
                i = end
                continue
            if c == "/" and regex_can_start(i):
                state = "regex"
                regex_escaped = False
                regex_class = False
                mask[i] = 1
                i += 1
                continue
            if c in ("'", '"'):
                state = "string"
                quote = c
                escaped = False
                i += 1
                continue
            if c == "`":
                state = "template"
                escaped = False
                i += 1
                continue
            if template_expr_depths:
                if c == "{":
                    template_expr_depths[-1] += 1
                elif c == "}":
                    template_expr_depths[-1] -= 1
                    if template_expr_depths[-1] == 0:
                        template_expr_depths.pop()
                        state = "template"
                        escaped = False
            i += 1
            continue
        if state == "regex":
            mask[i] = 1
            if regex_escaped:
                regex_escaped = False
            elif c == "\\":
                regex_escaped = True
            elif c == "[":
                regex_class = True
            elif c == "]":
                regex_class = False
            elif c == "/" and not regex_class:
                state = "code"
            i += 1
            continue
        if state == "string":
            mask[i] = 1
            if escaped:
                escaped = False
            elif c == "\\":
                escaped = True
            elif c == quote:
                state = "code"
            i += 1
            continue
        # template literal raw text; expressions re-enter code through the depth stack
        mask[i] = 1
        if escaped:
            escaped = False
            i += 1
            continue
        if c == "\\":
            escaped = True
            i += 1
            continue
        if c == "`":
            state = "code"
            i += 1
            continue
        if c == "$" and nxt == "{":
            mask[i + 1] = 1
            template_expr_depths.append(1)
            state = "code"
            i += 2
            continue
        i += 1
    return "".join(out), mask


# Static, literal dynamic, require(), and Vitest runtime-mock edges. vi.mock is conservative:
# not every mock factory imports its original, but an importOriginal callback has no specifier of
# its own, so the enclosing mock specifier is the only lexical edge that can be followed.
IMPORT_EDGE = re.compile(
    r'''^[ \t]*(?:import(?:\s+type)?(?:[^'";]*?\sfrom\s*)?|export[^'";]*?\sfrom\s*)["']([^"']+)["']|'''
    r'''(?<![\w$.])import\s*\(\s*["']([^"']+)["']|'''
    r'''(?<![\w$.])require\s*\(\s*["']([^"']+)["']|'''
    r'''\bvi\.importActual(?:\s*<[^\n;]*?>)?\s*\(\s*["']([^"']+)["']|'''
    r'''\bvi\.(?:mock|doMock)\s*\(\s*["']([^"']+)["']''',
    re.M,
)
DYNAMIC_IMPORT_START = re.compile(r"(?<![\w$.])import\s*\(\s*")


def import_specs(text: str) -> list[str]:
    scrubbed, mask = strip_comments_and_mask(text)
    specs: list[str] = []
    for match in IMPORT_EDGE.finditer(scrubbed):
        if match.start() < len(mask) and mask[match.start()]:
            continue
        spec = next((group for group in match.groups() if group), None)
        if spec:
            specs.append(spec)
    return specs


def nonliteral_dynamic_import_lines(text: str) -> list[int]:
    scrubbed, mask = strip_comments_and_mask(text)
    lines: list[int] = []
    for match in DYNAMIC_IMPORT_START.finditer(scrubbed):
        if match.start() < len(mask) and mask[match.start()]:
            continue
        pos = match.end()
        if pos < len(scrubbed) and scrubbed[pos] in ("'", '"'):
            continue
        lines.append(scrubbed.count("\n", 0, match.start()) + 1)
    return lines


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
        candidates += [cand.with_suffix(ext) for ext in (".ts", ".tsx", ".js", ".mjs", ".mts", ".cts")]
        candidates += [cand / "index.ts", cand / "index.tsx", cand / "index.js"]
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
        try:
            rel = path.relative_to(ROOT)
        except ValueError:
            rel = path
        for line in nonliteral_dynamic_import_lines(text):
            unresolved.append(f"{rel}:{line}: non-literal dynamic import requires adjudication (fails closed)")
        for spec in import_specs(text):
            resolved = resolve_import(spec, path)
            if resolved and resolved not in seen:
                stack.append(resolved)
            elif resolved is None and (spec.startswith(".") or spec.startswith("@/")):
                unresolved.append(f"{rel}: unresolved local import {spec!r}")
    if len(seen) < 100:
        raise SystemExit(f"import closure implausibly small: {len(seen)}")
    return seen, unresolved


# The classifier allowlists knowledge-base/ and every root-level *.md. Root markdown is matched
# generically (not by a basename census), including ./README.md-style slash-prefixed spellings.
# Nested fixture markdown can therefore fail closed even when it is not itself classifier-allowlisted;
# only the exact fixture-root shapes below are adjudicated.
MD_TOKEN = re.compile(r"\bknowledge-base\b|(?<![\w.-])[A-Za-z0-9_.-]+\.md\b", re.I)
ACCESS_OR_ROOT = re.compile(
    r"__dirname|GITHUB_WORKSPACE|GIT_DIR|\bgit\s+(?:show|cat-file)\b|"
    r"\b(?:readFile|readFileSync|readdir|readdirSync|createReadStream|opendir|opendirSync|statSync|lstatSync|existsSync|"
    r"realpath(?:Sync)?|open|openSync|copyFile|copyFileSync|cp|cpSync|symlink|symlinkSync|readlink|readlinkSync|"
    r"execFileP|execFile|execSync|exec|spawn|spawnSync)\s*\(|\bcp\s+[^\n]*[\"']|"
    r"\b(?:join|resolve)\s*\([^\n]*(?:\broot\b|\brepoRoot\b|\bREPO_ROOT\b)"
)
DANGEROUS_ESCAPE = re.compile(r"GITHUB_WORKSPACE|(?:^|[^A-Za-z0-9_])GIT_DIR(?:ECTORY)?\s*=")

BUILD_TOOLS_SHAPE_ANCHORS = (
    'const dir = fs.mkdtempSync(join(os.tmpdir(), "census-control-"));',
    'const root = join(__dirname, "..", "..", "..", "plugins", "soleur");',
    'walk(join(root, "skills"), (f) => f === "SKILL.md");',
    'walk(join(root, "agents"), (f) => f.endsWith(".md"));',
    'walk(join(root, "commands"), (f) => f.endsWith(".md"));',
    'expect(files.length).toBeGreaterThan(20);',
)

CRON_FIXTURE_SHAPE_ANCHORS = (
    'const root = await mkdtemp(join(tmpdir(), "safe-commit-fixture-"));',
    'const fixture: Fixture = { repo: join(root, "repo"), remote: join(root, "remote.git"), root };',
    'await writeFile(join(repo, rel), content, "utf-8");',
    'env: { ...gitFixtureEnv(cwd), ...SEED_ENV },',
    'await writeFile(join(f.repo, rel), content);',
    'const other = join(f.root, "other");',
    'const elsewhere = join(f.root, "elsewhere");',
)


def shape_anchors_present(text: str, anchors: tuple[str, ...]) -> bool:
    return all(anchor in text for anchor in anchors)


def adjudicated_build_tools_window(line: str, window: str, text: str) -> bool:
    if not shape_anchors_present(text, BUILD_TOOLS_SHAPE_ANCHORS):
        return False
    # Positive control files are created only under the mkdtemp census-control root. The control itself
    # is behavioural: it must flag the planted gated/wildcard entries and not flag the clean entry.
    if 'test("findOffenders known-positive control' in line:
        return True
    if re.search(r'join\(dir, "(?:gated|wild|clean)\.md"\)', line) and 'mkdtempSync(join(os.tmpdir(), "census-control-"))' in window:
        return True
    # The production-plugin census root is derived from the sandboxed copied app's __dirname, not the
    # host checkout. The mutation harness copies exactly skills/, agents/ and commands/, and the test's
    # files.length floor is the runtime canary that the copied tree is present.
    if 'walk(join(root, "skills"), (f) => f === "SKILL.md")' in line:
        return True
    return False


def adjudicated_cron_window(line: str, window: str, text: str) -> bool:
    if not shape_anchors_present(text, CRON_FIXTURE_SHAPE_ANCHORS):
        return False
    # Direct filesystem and child-process operations are fixture-rooted only when they name f.repo,
    # another clone under f.root, or the elsewhere symlink fixture in the operation itself. The helper
    # anchors above prove repo=join(mkdtemp-root, "repo") and that tgit/precreateBranch keep cwd/env in
    # that fixture. A markdown path floating free of one of those shapes remains a finding.
    if re.search(r"\btgit\(\s*(?:f\.repo|other)\b", line):
        return True
    if re.search(r"\b(?:writeFile|rm|mkdir|chmod|rename)\(\s*(?:dirname\(\s*)?join\((?:f\.repo|f\.root|other|elsewhere)\b", line):
        return True
    if re.search(r"\bsymlink\(\s*(?:elsewhere|join\((?:f\.repo|f\.root|other|elsewhere)\b)", line):
        return True
    if "precreateBranch(f," in line and "await writeFile(join(f.repo, rel), content);" in text:
        return True
    # Pure predicate/input/output literals are not access channels. They are admitted only in the file
    # whose fixture-write and git-cwd shapes were pinned above; nearby access in a scan window cannot
    # launder a new rooted operation through these rows because direct operations still need the shapes above.
    if re.search(r"\b(?:expect|isPathAllowed|allowedPaths|const DIGEST_DIR|const TODAY_DIGEST|const PRIOR_DIGEST|const SECOND)\b", line):
        return True
    if re.match(r"\s*(?:\.\.\.)?[`'\"][^`'\"]*(?:knowledge-base|\.md)[^`'\"]*[`'\"]\s*[:,]?\s*(?:#.*)?$", line):
        return True
    return False


def adjudicated_markdown_window(path: Path, line: str, window: str, text: str) -> bool:
    try:
        rel = str(path.relative_to(ROOT))
    except ValueError:
        rel = str(path)
    # Fixture output writes are not repository input. Require a fixture-root marker rather than treating
    # every write as safe; reads remain unadjudicated even when they write fixtures nearby.
    if (
        re.search(r"\bwriteFile(?:Sync)?\s*\(", line)
        and not re.search(r"\breadFile(?:Sync)?\s*\(", window)
        and re.search(r"\b(?:mkdtemp|mkdtempSync|tmpdir|root|dir|f\.repo)\b", line)
    ):
        return True
    if rel.endswith("test/build-allowed-tools-census.test.ts"):
        return adjudicated_build_tools_window(line, window, text)
    if rel.endswith("test/server/inngest/cron-safe-commit.test.ts"):
        return adjudicated_cron_window(line, window, text)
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
            original = path.read_text(errors="replace")
        except OSError as exc:
            findings.append(f"{path}: unreadable: {exc}")
            continue
        scrubbed, _mask = strip_comments_and_mask(original)
        lines = scrubbed.splitlines()
        try:
            rel = path.relative_to(ROOT)
        except ValueError:
            rel = path
        for index, line in enumerate(lines):
            stripped = line.strip()
            if not stripped:
                continue
            if MD_TOKEN.search(line):
                window = "\n".join(lines[max(0, index - 4): index + 5])
                if ACCESS_OR_ROOT.search(window) and not adjudicated_markdown_window(path, line, window, original):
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


HARNESS_TOKEN = re.compile(r"\bknowledge-base\b|(?<![\w.-])[A-Za-z0-9_.-]+\.md\b", re.I)
HARNESS_ACCESS = re.compile(r"\b(?:ln|cp|rsync|git|tar|cat|dd|python3?|ruby|perl)\b")
HARNESS_ROOT_VAR = re.compile(r"\$(?:\{(?:REPO_ROOT|REPO)\}|(?:REPO_ROOT|REPO)\b)")


def logical_shell_lines(lines: list[str]) -> list[tuple[int, str]]:
    """Join backslash continuations so copy/link scanning is not same-line-only."""
    out: list[tuple[int, str]] = []
    buf = ""
    start = 0
    for number, line in enumerate(lines, 1):
        if not buf:
            start = number
            buf = line.rstrip()
        else:
            buf += " " + line.strip()
        if re.search(r"(?<!\\)\\\s*$", buf):
            buf = re.sub(r"\\\s*$", "", buf)
            continue
        out.append((start, buf))
        buf = ""
    if buf:
        out.append((start, buf))
    return out


def scan_harness_lines(path: Path, lines: list[str]) -> list[str]:
    findings: list[str] = []
    try:
        rel = path.relative_to(ROOT)
    except ValueError:
        rel = path
    variables: dict[str, str] = {}
    for number, line in logical_shell_lines(lines):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        assign = re.match(r"^(?:local\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$", stripped)
        if assign and not stripped.startswith(("if ", "while ", "for ")):
            name, rhs = assign.groups()
            if HARNESS_TOKEN.search(rhs):
                variables[name] = "markdown"
            elif re.fullmatch(r"[\"']?\$\{?(?:REPO|REPO_ROOT)\}?[\"']?", rhs.strip()):
                variables[name] = "repo"
        if HARNESS_TOKEN.search(line) and HARNESS_ACCESS.search(line):
            findings.append(f"{rel}:{number}: harness copies/links/reads repository markdown: {stripped[:160]}")
        if not HARNESS_ACCESS.search(line):
            continue
        # A symlink into either the app or repository is itself a realpath portal even when the linked
        # directory is not markdown. The batteries therefore copy node_modules and narrow plugin trees.
        if re.search(r"(^|[;&|]\s*)ln\b", line) and re.search(r"\$\{?(?:APP|REPO|REPO_ROOT)\}?", line):
            findings.append(f"{rel}:{number}: harness symlinks a checkout-backed tree into the sandbox: {stripped[:160]}")
        # Direct copies of the repository root, parent traversal into allowlisted markdown, or indirect
        # variables carrying those roots fail closed. The sanctioned narrow plugin subdirectory copies can
        # carry non-allowlisted plugin markdown needed by the judges, but not the checkout's top-level
        # knowledge-base/ or root-level markdown; the runtime no-escaping-symlink canary constrains them.
        for match in HARNESS_ROOT_VAR.finditer(line):
            suffix_match = re.match(r"(/[^\s\"']*)?", line[match.end():])
            suffix = suffix_match.group(1) if suffix_match else ""
            if not suffix or suffix.startswith("/knowledge-base") or ".." in suffix or re.match(r"/(?:\./)?[^/\s]+\.md\b", suffix):
                findings.append(f"{rel}:{number}: harness copy/archive uses repository markdown through a root path: {stripped[:160]}")
        for name, kind in variables.items():
            for match in re.finditer(rf"\$\{{?{re.escape(name)}\}}?([^ \t\"']*)", line):
                if assign and assign.group(1) == name:
                    continue
                suffix = match.group(1)
                if kind == "markdown":
                    findings.append(f"{rel}:{number}: harness copy/archive uses markdown through indirect variable ${name}: {stripped[:160]}")
                elif kind == "repo" and (not suffix or ".." in suffix or suffix.startswith("/knowledge-base") or re.match(r"/(?:\./)?[^/\s]+\.md\b", suffix)):
                    findings.append(f"{rel}:{number}: harness copy/archive uses repository markdown through indirect root ${name}: {stripped[:160]}")
    return list(dict.fromkeys(findings))


def scan_harnesses(paths: tuple[Path, ...] = (APPROVAL, DESTROY, HOME)) -> list[str]:
    findings: list[str] = []
    required = (
        'cp -al "$APP/node_modules"',
        'mutation sandbox symlink escapes its root',
        'live knowledge-base reached the mutation sandbox',
        'root-level markdown reached the mutation sandbox',
        'cp -a "$REPO',
    )
    for path in paths:
        text = path.read_text()
        findings.extend(scan_harness_lines(path, text.splitlines()))
        for needle in required:
            if needle not in text:
                findings.append(f"{path.relative_to(ROOT)}: missing positive sandbox isolation control {needle!r}")
        if 'ln -s "$APP/node_modules"' in text:
            findings.append(f"{path.relative_to(ROOT)}: node_modules symlink portal remains")
    return findings


def self_test() -> None:
    """Positive and negative controls for the lexical proof itself."""
    with tempfile.TemporaryDirectory(prefix="webplat-md-census-") as td:
        tmp = Path(td)
        evil = tmp / "evil.ts"
        evil.write_text('import { readFileSync } from "node:fs";\nconst x = readFileSync(join(REPO_ROOT, "./README.md"), "utf8");\n')
        if not scan_closure({evil}):
            raise SystemExit("census self-test failed: planted slash-prefixed root-markdown read was not detected")
        evil_kb = tmp / "evil-kb.ts"
        evil_kb.write_text('import { readdirSync } from "node:fs";\nreaddirSync(join(root, "knowledge-base"));\n')
        if not scan_closure({evil_kb}):
            raise SystemExit("census self-test failed: planted indirect knowledge-base read was not detected")
        evil_open = tmp / "evil-open.ts"
        evil_open.write_text('import { openSync, copyFileSync, symlinkSync } from "node:fs";\nopenSync("./CHANGELOG.md"); copyFileSync("CHANGELOG.md", x); symlinkSync("CHANGELOG.md", y);\n')
        if not scan_closure({evil_open}):
            raise SystemExit("census self-test failed: open/copy/symlink markdown channels were not detected")
        evil_child = tmp / "evil-child.ts"
        evil_child.write_text('execFileP("git", ["show", "HEAD:README.md"]);\n')
        if not scan_closure({evil_child}):
            raise SystemExit("census self-test failed: child-process argv markdown access was not detected")
        benign = tmp / "benign.ts"
        benign.write_text('writeFileSync(join(root, "fixture.md"), "synthetic fixture");\n')
        if scan_closure({benign}):
            raise SystemExit("census self-test failed: synthetic fixture write was falsely classified as repository input")
        runtime = 'const a = await vi.importActual<typeof import("./type-shape")>("./real");\nvi.mock("./mocked", async () => ({}));\n'
        specs = import_specs(runtime)
        if "./real" not in specs or "./mocked" not in specs:
            raise SystemExit("census self-test failed: Vitest runtime import edges were not followed")
        if not nonliteral_dynamic_import_lines("await import(moduleName);\n"):
            raise SystemExit("census self-test failed: non-literal dynamic import did not fail closed")
        if nonliteral_dynamic_import_lines('await import("./literal");\n'):
            raise SystemExit("census self-test failed: literal dynamic import falsely failed closed")
        if nonliteral_dynamic_import_lines('const x = "await import(moduleName)";\n// await import(other)\n'):
            raise SystemExit("census self-test failed: string/comment import text falsely failed closed")
        if not nonliteral_dynamic_import_lines('const x = `${await import(moduleName)}`;\n'):
            raise SystemExit("census self-test failed: template-expression dynamic import did not fail closed")
        if not nonliteral_dynamic_import_lines('const re = /^["\']|["\']$/g;\nawait import(moduleName);\n'):
            raise SystemExit("census self-test failed: regex literal hid a following dynamic import")

        cron_dir = tmp / "test/server/inngest"
        cron_dir.mkdir(parents=True)
        cron_shape = "\n".join(CRON_FIXTURE_SHAPE_ANCHORS) + "\n"
        cron_good = cron_dir / "cron-safe-commit.test.ts"
        cron_good.write_text(cron_shape + 'await writeFile(join(f.repo, "knowledge-base/marketing/file-0.md"), "fixture");\n')
        if scan_closure({cron_good}):
            raise SystemExit("census self-test failed: shape-pinned cron fixture-root write was falsely classified")
        cron_bad_dir = tmp / "bad/test/server/inngest"
        cron_bad_dir.mkdir(parents=True)
        cron_bad = cron_bad_dir / "cron-safe-commit.test.ts"
        cron_bad.write_text(cron_shape + 'await writeFile(join(repoRoot, "knowledge-base/marketing/file-0.md"), "not fixture-rooted");\n')
        if not scan_closure({cron_bad}):
            raise SystemExit("census self-test failed: non-fixture-root cron-shaped markdown write was not detected")

        build_dir = tmp / "test"
        build_dir.mkdir(exist_ok=True)
        build_good = build_dir / "build-allowed-tools-census.test.ts"
        build_good.write_text("\n".join(BUILD_TOOLS_SHAPE_ANCHORS) + '\nconst dir = fs.mkdtempSync(join(os.tmpdir(), "census-control-"));\nconst clean = join(dir, "clean.md");\nconst read = (f: string) => fs.readFileSync(f, "utf8");\n')
        if scan_closure({build_good}):
            raise SystemExit("census self-test failed: shape-pinned build-tools fixture markdown was falsely classified")
        harness = tmp / "harness.sh"
        direct = ['tar -C "$REPO/knowledge-base" -cf - . | tar -C "$SB" -xf -\n']
        if not scan_harness_lines(harness, direct):
            raise SystemExit("census self-test failed: planted harness tar copy was not detected")
        indirect = ['MD_SRC="$REPO/knowledge-base"\n', 'cp -a "$MD_SRC" "$SB/knowledge-base"\n']
        if not scan_harness_lines(harness, indirect):
            raise SystemExit("census self-test failed: indirect harness markdown copy was not detected")
        exact_root = ['cp -a "$REPO" "$SB/repo-copy"\n']
        if not scan_harness_lines(harness, exact_root):
            raise SystemExit("census self-test failed: whole-repository harness copy was not detected")
        multiline = ['cp -a \\\n', '  "$REPO/knowledge-base" \\\n', '  "$SB/knowledge-base"\n']
        if not scan_harness_lines(harness, multiline):
            raise SystemExit("census self-test failed: multiline harness markdown copy was not detected")
        symlink = ['ln -s "$APP/node_modules" "$APPCOPY/node_modules"\n']
        if not scan_harness_lines(harness, symlink):
            raise SystemExit("census self-test failed: node_modules symlink portal was not detected")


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
