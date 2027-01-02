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
    r'''^[ \t]*(?:import(?:\s+type)?(?:[^'";]*?\sfrom\s*|\s*)|export[^'";]*?\sfrom\s*)["']([^"']+)["']|'''
    r'''(?<![\w$.])import\s*\(\s*["']([^"']+)["']|'''
    r'''(?<![\w$.])require\s*\(\s*["']([^"']+)["']|'''
    r'''^[ \t]*import\s+[^'";=]+?=\s*require\(["']([^"']+)["']|'''
    r'''\bvi\.importActual(?:\s*<[^;]*?>)?\s*\(\s*["']([^"']+)["']|'''
    r'''\bvi\.(?:mock|doMock)\s*\(\s*["']([^"']+)["']''',
    re.M,
)
DYNAMIC_IMPORT_START = re.compile(r"(?<![\w$.])import\s*\(\s*")
NONLITERAL_REQUIRE_START = re.compile(r"(?<![\w$.])require\s*\(\s*")
VI_IMPORT_ACTUAL_START = re.compile(r"\bvi\.importActual(?:\s*<[^;]*?>)?\s*\(\s*")
VI_MOCK_START = re.compile(r"\bvi\.(?:mock|doMock)\s*\(\s*")
CREATE_REQUIRE_START = re.compile(r"\bcreateRequire\s*\(")
GLOB_MODULE_EDGE = re.compile(
    r"(?:from\s*|export[^\"']*?from\s*|import\s*\(\s*|require\s*\(\s*)[\"'](?:fast-glob|glob|globby|tinyglobby)(?:/[^\"']*)?[\"']"
)
OPAQUE_GLOB_CALL = re.compile(
    r"import\.meta\s*\.\s*glob\s*\(|"
    r"(?<![\w$.])(?:glob|globSync|globby|fastGlob|fg|tinyglobby)\s*\(|"
    r"\bfs\s*\.\s*glob(?:Sync)?\s*\("
)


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


def _starts_with_complete_literal_argument(scrubbed: str, pos: int) -> bool:
    """True only when the entire first call argument is one string literal.

    A quote followed by concatenation is not a literal specifier: `require("./x" + suffix)`
    must fail closed even though its prefix happens to look resolvable.
    """
    if pos >= len(scrubbed) or scrubbed[pos] not in ("'", '"'):
        return False
    quote = scrubbed[pos]
    i = pos + 1
    escaped = False
    while i < len(scrubbed):
        c = scrubbed[i]
        if escaped:
            escaped = False
        elif c == "\\":
            escaped = True
        elif c == quote:
            j = i + 1
            while j < len(scrubbed) and scrubbed[j].isspace():
                j += 1
            return j < len(scrubbed) and scrubbed[j] in (",", ")")
        i += 1
    return False


def nonliteral_dynamic_import_lines(text: str) -> list[int]:
    scrubbed, mask = strip_comments_and_mask(text)
    lines: list[int] = []
    for match in DYNAMIC_IMPORT_START.finditer(scrubbed):
        if match.start() < len(mask) and mask[match.start()]:
            continue
        pos = match.end()
        if _starts_with_complete_literal_argument(scrubbed, pos):
            continue
        lines.append(scrubbed.count("\n", 0, match.start()) + 1)
    return lines


def _unmasked_matches(regex: re.Pattern[str], text: str) -> tuple[str, bytearray, list[re.Match[str]]]:
    scrubbed, mask = strip_comments_and_mask(text)
    return scrubbed, mask, [
        match for match in regex.finditer(scrubbed)
        if not (match.start() < len(mask) and mask[match.start()])
    ]


def nonliteral_loader_lines(text: str) -> list[tuple[str, int]]:
    """Fail closed on runtime loaders whose specifier is not a literal."""
    out: list[tuple[str, int]] = []
    for kind, regex in (
        ("require", NONLITERAL_REQUIRE_START),
        ("vi.importActual", VI_IMPORT_ACTUAL_START),
        ("vi.mock/doMock", VI_MOCK_START),
    ):
        scrubbed, _mask, matches = _unmasked_matches(regex, text)
        for match in matches:
            pos = match.end()
            if _starts_with_complete_literal_argument(scrubbed, pos):
                continue
            out.append((kind, scrubbed.count("\n", 0, match.start()) + 1))
    return out


def opaque_glob_findings(text: str, rel: Path) -> list[str]:
    """Filesystem glob enumeration is markdown-dependent input even before a content read."""
    out: list[str] = []
    for label, regex in (("glob-module", GLOB_MODULE_EDGE), ("glob-enumeration", OPAQUE_GLOB_CALL)):
        scrubbed, _mask, matches = _unmasked_matches(regex, text)
        for match in matches:
            line = scrubbed.count("\n", 0, match.start()) + 1
            out.append(f"{rel}:{line}: unclassified {label} requires adjudication (fails closed)")
    return out


def opaque_create_require_finding(text: str, rel: Path) -> str | None:
    """Admit exactly the two package-metadata/bun-test createRequire uses; every other shape is opaque."""
    scrubbed, _mask, matches = _unmasked_matches(CREATE_REQUIRE_START, text)
    if not matches:
        return None
    if len(matches) != 1:
        return f"{rel}: createRequire occurs {len(matches)} times; opaque runtime loader requires adjudication"
    rel_text = str(rel)
    if rel_text.endswith("server/sandbox-startup-classifier.ts"):
        anchors = (
            "const require = createRequire(import.meta.url);",
            'dirname(require.resolve("@anthropic-ai/claude-agent-sdk"))',
            'readFileSync(join(dir, "package.json"), "utf8")',
        )
        if all(anchor in text for anchor in anchors):
            return None
    if rel_text.endswith("plugins/soleur/test/lib/scratch-session.ts"):
        if 'createRequire(import.meta.url)("bun:test")' in text:
            return None
    line = scrubbed.count("\n", 0, matches[0].start()) + 1
    return f"{rel}:{line}: createRequire runtime loader requires adjudication (fails closed)"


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
        # A dotted module name without its extension (`../sentry.server.config`): the last part is not a file type.
        candidates += [cand.with_name(cand.name + ext) for ext in (".ts", ".tsx", ".js", ".mjs")]
    else:
        candidates += [cand.with_suffix(ext) for ext in (".ts", ".tsx", ".js", ".mjs", ".mts", ".cts")]
        candidates += [cand / "index.ts", cand / "index.tsx", cand / "index.js"]
    for item in candidates:
        resolved = item.resolve()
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
        for kind, line in nonliteral_loader_lines(text):
            unresolved.append(f"{rel}:{line}: non-literal {kind} specifier requires adjudication (fails closed)")
        opaque = opaque_create_require_finding(text, rel)
        if opaque:
            unresolved.append(opaque)
        unresolved.extend(opaque_glob_findings(text, rel))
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
MD_TOKEN = re.compile(r"\bknowledge-base\b|\.md\b", re.I)
ACCESS_OR_ROOT = re.compile(
    r"__dirname|GITHUB_WORKSPACE|GIT_DIR|\bgit\s+(?:show|cat-file)\b|"
    r"\b(?:readFile|readFileSync|readdir|readdirSync|createReadStream|opendir|opendirSync|statSync|lstatSync|existsSync|"
    r"realpath(?:Sync)?|open|openSync|copyFile|copyFileSync|cp|cpSync|symlink|symlinkSync|readlink|readlinkSync|"
    r"execFileP|execFile|execSync|exec|spawn|spawnSync)\s*\(|\bcp\s+[^\n]*[\"']|"
    r"\b(?:join|resolve)\s*\([^\n]*(?:\broot\b|\brepoRoot\b|\bREPO_ROOT\b)"
)
DIRECT_ACCESS_LINE = re.compile(
    r"\b(?:readFile|readFileSync|readdir|readdirSync|createReadStream|opendir|opendirSync|"
    r"open|openSync|copyFile|copyFileSync|cp|cpSync|symlink|symlinkSync|readlink|readlinkSync)\s*\(|"
    r"\b(?:execFileP|execFileSync|execFile|execSync|exec|spawnSync|spawn)\s*\("
)
DANGEROUS_ESCAPE = re.compile(r"GITHUB_WORKSPACE|(?:^|[^A-Za-z0-9_])GIT_DIR(?:ECTORY)?\s*=")
HOST_ESCAPE_MARKDOWN_LITERAL = re.compile(
    r'''["'`][^"'`\s]*(?:\.\.[^"'`\s]*(?:\.md\b|knowledge-base)|(?:\.md\b|knowledge-base)[^"'`\s]*\.\.)[^"'`\s]*["'`]|'''
    r'''["'`]/[^"'`\s]*(?:\.md\b|knowledge-base)[^"'`\s]*["'`]''',
    re.I,
)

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


def direct_access_is_absent_or_fixture_rooted(line: str) -> bool:
    """Composite statements may not carry a fixture-rooted operation plus a second host read."""
    matches = list(DIRECT_ACCESS_LINE.finditer(line))
    if not matches:
        return True
    fixture_reads = (
        re.compile(r"(?:readFile|writeFile|rm|mkdir|chmod|rename)\(\s*(?:dirname\(\s*)?join\((?:f\.repo|f\.root|other|elsewhere)\b"),
        re.compile(r"(?:symlink|symlinkSync)\(\s*(?:elsewhere|join\((?:f\.repo|f\.root|other|elsewhere)\b)"),
    )
    for match in matches:
        if not any(regex.match(line[match.start():]) for regex in fixture_reads):
            return False
    return True


def adjudicated_build_tools_window(line: str, window: str, text: str) -> bool:
    if not shape_anchors_present(text, BUILD_TOOLS_SHAPE_ANCHORS):
        return False
    if DIRECT_ACCESS_LINE.search(line):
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
    if (
        'walk(join(root, "skills"), (f) => f === "SKILL.md")' in line
        or 'walk(join(root, "agents"), (f) => f.endsWith(".md"))' in line
        or 'walk(join(root, "commands"), (f) => f.endsWith(".md"))' in line
    ):
        return True
    return False


def adjudicated_cron_window(line: str, window: str, text: str) -> bool:
    if not shape_anchors_present(text, CRON_FIXTURE_SHAPE_ANCHORS):
        return False
    if not direct_access_is_absent_or_fixture_rooted(line):
        return False
    # Direct filesystem and child-process operations are fixture-rooted only when they name f.repo,
    # another clone under f.root, or the elsewhere symlink fixture in the operation itself. The helper
    # anchors above prove repo=join(mkdtemp-root, "repo") and that tgit/precreateBranch keep cwd/env in
    # that fixture. A markdown path floating free of one of those shapes remains a finding.
    if re.search(r"\btgit\(\s*(?:f\.repo|other)\b", line):
        return True
    if re.search(r"\b(?:readFile|writeFile|rm|mkdir|chmod|rename)\(\s*(?:dirname\(\s*)?join\((?:f\.repo|f\.root|other|elsewhere)\b", line):
        return True
    if re.search(r"\bsymlink\(\s*(?:elsewhere|join\((?:f\.repo|f\.root|other|elsewhere)\b)", line):
        return True
    if "precreateBranch(f," in line and "await writeFile(join(f.repo, rel), content);" in text:
        return True
    # Operation-first: after the exact fixture-rooted shapes above, no remaining direct filesystem or
    # child-process access on a markdown-bearing line may be laundered by an assertion or predicate name.
    if DIRECT_ACCESS_LINE.search(line):
        return False
    # A multiline call can place the markdown literal on its own line while readFile/open/spawn begins
    # above it. Do not treat such a literal as pure merely because the access token is in the window.
    if DIRECT_ACCESS_LINE.search(window):
        return False
    # Pure predicate/input/output literals are not access channels. They are admitted only in the file
    # whose fixture-write and git-cwd shapes were pinned above; nearby access in a scan window cannot
    # launder a new rooted operation through these rows because direct operations still need the shapes above.
    if re.search(r"\b(?:expect|isPathAllowed|allowedPaths|const DIGEST_DIR|const TODAY_DIGEST|const PRIOR_DIGEST|const SECOND)\b", line):
        return True
    if re.match(r"\s*(?:\.\.\.)?[`'\"][^`'\"]*(?:knowledge-base|\.md)[^`'\"]*[`'\"]\s*[:,]?\s*(?:#.*)?$", line):
        return True
    return False


def adjudicated_host_escape_literal(path: Path, line: str) -> bool:
    """Exact fixture inputs whose escape-looking markdown strings never name the host checkout."""
    try:
        rel = str(path.relative_to(ROOT))
    except ValueError:
        rel = str(path)
    if rel.endswith("test/server/inngest/cron-safe-commit.test.ts") and 'for (const bad of ["../x.md", "a/../b.md", "/etc/passwd", "a/./b.md", ""])' in line:
        return True
    if rel.endswith("test/cc-dispatcher-real-factory.test.ts") and 'denyReadExtra: ["/app/shared/knowledge-base"]' in line:
        return True
    # Request targets on github.com, handed to the pure classifier (#14893). None is opened as a file.
    if rel.endswith("test/credential-broker/classify.test.ts") and line.strip() in {
        '["an own page", GITHUB_HOST, "/acme/widgets/blob/main/README.md", "unclassified", undefined],',
        '"/o/r/blob/main/docs/info/refs%20old.md",',
        '"/acme/widgets/blob/main/info/refs%20notes.md",',
    }:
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
        and not DIRECT_ACCESS_LINE.search(line)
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
    if rel.endswith("server/context-queries-hook.ts") and 'path.join(repoRoot, "knowledge-base")' in line and not DIRECT_ACCESS_LINE.search(line):
        return True
    # workspace-storage-notice (#15006): WORKSPACE_LOCAL_CHANGE_DIRECTIVE is a pure prompt-text constant whose
    # nearby prose mentions `git show :<path>`, tripping ACCESS_OR_ROOT on the two lines naming `knowledge-base/`.
    if (
        rel.endswith("server/workspace-storage-notice.ts")
        and "never in `knowledge-base/`" in line
        and not DIRECT_ACCESS_LINE.search(line)
        and not DIRECT_ACCESS_LINE.search(window)
    ):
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
        scrubbed_text = "\n".join(lines)
        for match in HOST_ESCAPE_MARKDOWN_LITERAL.finditer(scrubbed_text):
            if match.start() < len(_mask) and _mask[match.start()]:
                continue
            line_number = scrubbed_text.count("\n", 0, match.start()) + 1
            literal_line = lines[line_number - 1] if line_number - 1 < len(lines) else ""
            if not adjudicated_host_escape_literal(path, literal_line):
                findings.append(f"{rel}:{line_number}: host-escape-shaped markdown literal requires adjudication: {literal_line.strip()[:160]}")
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
                    # buildSnapshotGitEnv (#12870): a scratch git directory the server creates and that may not overlap the work
                    # tree. No battery calls it; it is in the import closure only because it sits next to the hardened push env.
                    or (str(rel).endswith("server/git-hardened-env.ts") and stripped == "env.GIT_DIR = gitDir;")
                )
                if not fixture_git_dir:
                    findings.append(f"{rel}:{index + 1}: repository escape construct requires adjudication: {stripped[:160]}")
    return findings


HARNESS_TOKEN = re.compile(r"\bknowledge-base\b|\.md\b", re.I)
HARNESS_ACCESS = re.compile(r"\b(?:ln|cp|rsync|git|tar|cat|dd|python3?|ruby|perl)\b")
HARNESS_ROOT_VAR = re.compile(r"\$(?:\{(?:REPO_ROOT|REPO)\}|(?:REPO_ROOT|REPO)\b)")
HARNESS_COPY_ARCHIVE = re.compile(r"(^|[;&|]\s*)(?:cp|rsync|tar)\b")
HARNESS_APP_VAR = re.compile(r"\$(?:\{APP\}|APP\b)")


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
        for_match = re.match(r"for\s+([A-Za-z_][A-Za-z0-9_]*)\s+in\s+(.+?)(?:;\s*do\b|$)", stripped)
        if for_match:
            name, rhs = for_match.groups()
            if HARNESS_TOKEN.search(rhs) or (HARNESS_ROOT_VAR.search(rhs) and "*" in rhs):
                variables[name] = "markdown"
        if HARNESS_TOKEN.search(line) and HARNESS_ACCESS.search(line):
            findings.append(f"{rel}:{number}: harness copies/links/reads repository markdown: {stripped[:160]}")
        if not HARNESS_ACCESS.search(line):
            continue
        # A symlink into either the app or repository is itself a realpath portal even when the linked
        # directory is not markdown. The batteries therefore copy node_modules and narrow plugin trees.
        if re.search(r"(^|[;&|]\s*)ln\b", line) and re.search(r"\$\{?(?:APP|REPO|REPO_ROOT)\}?", line):
            findings.append(f"{rel}:{number}: harness symlinks a checkout-backed tree into the sandbox: {stripped[:160]}")
        if HARNESS_COPY_ARCHIVE.search(line):
            for match in re.finditer(r"\$(?:\{REPO_ROOT\}|\{REPO\}|REPO_ROOT\b|REPO\b)(/[^\s\"';|)]*)?", line):
                suffix = match.group(1) or ""
                sanctioned = suffix in ("/plugins/soleur/test/lib", "/plugins/soleur/$plugin_part")
                if not sanctioned:
                    findings.append(f"{rel}:{number}: harness copy/archive uses an unsanctioned repository-root source: {stripped[:160]}")
            for match in re.finditer(r"\$\{?APP\}?(/[^\s\"';|)]*)?", line):
                suffix = match.group(1) or ""
                if ".." in suffix:
                    findings.append(f"{rel}:{number}: harness copy/archive traverses above the app copy root: {stripped[:160]}")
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
        evil_enum = tmp / "evil-enum.ts"
        evil_enum.write_text('for (const entry of readdirSync(root)) { if (entry.endsWith(".md")) readFileSync(join(root, entry)); }\n')
        if not scan_closure({evil_enum}):
            raise SystemExit("census self-test failed: extension-based markdown enumeration was not detected")
        evil_unicode = tmp / "evil-unicode.ts"
        evil_unicode.write_text('readFileSync(join(root, "launch notes — café.md"));\n')
        if not scan_closure({evil_unicode}):
            raise SystemExit("census self-test failed: non-ASCII or space-bearing markdown access was not detected")
        evil_escape = tmp / "evil-escape.ts"
        evil_escape.write_text('const host = "../../../soleur/README.md";\nreadFileSync(host, "utf8");\n')
        if not scan_closure({evil_escape}):
            raise SystemExit("census self-test failed: indirect parent-traversal markdown literal was not detected")
        evil_absolute = tmp / "evil-absolute.ts"
        evil_absolute.write_text('const host = "/home/runner/work/soleur/soleur/README.md";\nreadFileSync(host, "utf8");\n')
        if not scan_closure({evil_absolute}):
            raise SystemExit("census self-test failed: indirect absolute markdown literal was not detected")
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
        if not nonliteral_dynamic_import_lines('await import("./" + name);\n'):
            raise SystemExit("census self-test failed: quoted concatenated dynamic import did not fail closed")
        if "./side-effect" not in import_specs('import "./side-effect";\n'):
            raise SystemExit("census self-test failed: bare side-effect import edge was not followed")
        if nonliteral_dynamic_import_lines('const x = "await import(moduleName)";\n// await import(other)\n'):
            raise SystemExit("census self-test failed: string/comment import text falsely failed closed")
        if not nonliteral_dynamic_import_lines('const x = `${await import(moduleName)}`;\n'):
            raise SystemExit("census self-test failed: template-expression dynamic import did not fail closed")
        if not nonliteral_dynamic_import_lines('const re = /^["\']|["\']$/g;\nawait import(moduleName);\n'):
            raise SystemExit("census self-test failed: regex literal hid a following dynamic import")
        if "./x" not in import_specs('import x = require("./x");\n'):
            raise SystemExit("census self-test failed: import=require edge was not followed")
        loader_kinds = {kind for kind, _line in nonliteral_loader_lines('require(name);\nvi.mock(spec);\nvi.importActual(spec);\n')}
        if loader_kinds != {"require", "vi.mock/doMock", "vi.importActual"}:
            raise SystemExit("census self-test failed: non-literal runtime loader specifiers did not fail closed")
        if nonliteral_loader_lines('require("./literal");\nvi.mock("./literal");\n'):
            raise SystemExit("census self-test failed: literal runtime loader specifiers falsely failed closed")
        concatenated = {kind for kind, _line in nonliteral_loader_lines('require("./x" + suffix);\nvi.mock("./m" + suffix);\nvi.importActual("./a" + suffix);\n')}
        if concatenated != {"require", "vi.mock/doMock", "vi.importActual"}:
            raise SystemExit("census self-test failed: quoted concatenated runtime loader specifiers did not fail closed")
        if not opaque_create_require_finding('const r = createRequire(import.meta.url);\n', Path("x.ts")):
            raise SystemExit("census self-test failed: opaque createRequire did not fail closed")
        if not opaque_glob_findings('import { globSync } from "fast-glob";\nglobSync("../../../checkout/knowledge-base/**/*.md");\n', Path("x.ts")):
            raise SystemExit("census self-test failed: fast-glob markdown enumeration did not fail closed")
        if not opaque_glob_findings('export { globSync } from "fast-glob";\n', Path("x.ts")):
            raise SystemExit("census self-test failed: fast-glob re-export did not fail closed")
        if not opaque_glob_findings('const pages = import.meta.glob("../../**/*.md", { eager: true });\n', Path("x.ts")):
            raise SystemExit("census self-test failed: import.meta.glob did not fail closed")
        if opaque_glob_findings('const label = "glob-like matching";\n', Path("x.ts")):
            raise SystemExit("census self-test failed: prose glob text falsely failed closed")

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
        cron_expect_dir = tmp / "bad-expect/test/server/inngest"
        cron_expect_dir.mkdir(parents=True)
        cron_expect = cron_expect_dir / "cron-safe-commit.test.ts"
        cron_expect.write_text(cron_shape + 'expect(readFileSync(join(root, "README.md"), "utf8")).toContain("x");\n')
        cron_expect_findings = scan_closure({cron_expect})
        if not cron_expect_findings:
            raise SystemExit("census self-test failed: assertion-wrapped direct markdown read was adjudicated")
        cron_composite_dir = tmp / "bad-composite/test/server/inngest"
        cron_composite_dir.mkdir(parents=True)
        cron_composite = cron_composite_dir / "cron-safe-commit.test.ts"
        cron_composite.write_text(cron_shape + 'await writeFile(join(f.repo, "safe.md"), readFileSync(join(root, "README.md"), "utf8"));\n')
        if not scan_closure({cron_composite}):
            raise SystemExit("census self-test failed: fixture-rooted write laundered a composite host markdown read")
        cron_multiline_dir = tmp / "bad-multiline/test/server/inngest"
        cron_multiline_dir.mkdir(parents=True)
        cron_multiline = cron_multiline_dir / "cron-safe-commit.test.ts"
        cron_multiline.write_text(cron_shape + 'const stolen = readFileSync(join(\n  root,\n  "README.md",\n), "utf8");\n')
        if not scan_closure({cron_multiline}):
            raise SystemExit("census self-test failed: multiline direct markdown read was adjudicated as a pure literal")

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
        glob = ['cp -a "$REPO"/*.md "$SB/root-md/"\n']
        if not scan_harness_lines(harness, glob):
            raise SystemExit("census self-test failed: root markdown glob harness copy was not detected")
        spaced = ['cp -a "$REPO/launch notes — café.md" "$SB/root-md/"\n']
        if not scan_harness_lines(harness, spaced):
            raise SystemExit("census self-test failed: space/non-ASCII markdown harness copy was not detected")
        trailing = ['cp -a "$REPO/" "$SB/repo-copy"\n']
        if not scan_harness_lines(harness, trailing):
            raise SystemExit("census self-test failed: trailing-slash whole-repository harness copy was not detected")
        dotroot = ['cp -a "$REPO/." "$SB/repo-copy"\n']
        if not scan_harness_lines(harness, dotroot):
            raise SystemExit("census self-test failed: dot whole-repository harness copy was not detected")
        app_parent = ['cp -a "$APP/../." "$SB/repo-copy"\n']
        if not scan_harness_lines(harness, app_parent):
            raise SystemExit("census self-test failed: app-parent traversal harness copy was not detected")
        loop_glob = ['for f in "$REPO"/*.md; do\n', '  cp -a "$f" "$SB/root-md/"\n', 'done\n']
        if not scan_harness_lines(harness, loop_glob):
            raise SystemExit("census self-test failed: loop-mediated root markdown glob copy was not detected")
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
