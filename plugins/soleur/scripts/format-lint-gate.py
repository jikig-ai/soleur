#!/usr/bin/env python3
"""Every project Soleur works on has a formatter and a linter (ADR-336).

    python3 format-lint-gate.py detect   [--root DIR]
    python3 format-lint-gate.py check    [--root DIR]
    python3 format-lint-gate.py setup    [--root DIR] [--stack NAME] [--skip-install]
    python3 format-lint-gate.py defaults --stack NAME

detect reports, per project, the formatter and the linter and where each was found; it runs
nothing. check runs every resolved format-check and lint command and fails on any finding or a
missing tool. setup keeps what a project has; when it has neither, it installs the defaults of its
stack, read from skills/<stack>/references/format-lint-defaults.md (linked from the stack skill's
"## Formatter and linter defaults" section). defaults prints a stack's resolved defaults and fails
when a command in them is not stated in that section (drift).

Resolution, per project directory and role: the nearest declaration .soleur-format-lint.json
(governs completely), then package.json scripts (run as `<package manager> run <script>`), then
config files (Biome, Prettier, ESLint; ruff), then toolchains with built-in tools (go, cargo).
Every other tool is pointed at through the declaration. Contract:
skills/work/references/format-lint-gate.md.

Every project ends with one line an agent can parse:
    format-lint-gate: RESULT exit=<n> project=<dir> formatter=<state> linter=<state> commands=<...> next=<...>
A gate command (declaration, lint/format:check script body) changed against the merge base prints
GATE-COMMAND-CHANGED and commands=changed:<keys>; it does not change the exit code (review and
ship act on it).

Exit codes: 0 pass; 1 gate failure; 2 infrastructure (a configured tool or package manager is not
installed, timeout, unparsable defaults or declaration, git failure, bad arguments, Windows). The
run's exit is the maximum over projects; a command exiting 126/127 or killed by a signal is 2.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
from pathlib import Path

try:
    import tomllib
except ImportError:  # python < 3.11: pyproject [tool.ruff] is not read; ruff.toml still is
    tomllib = None

PREFIX = "format-lint-gate: "
DECLARATION = ".soleur-format-lint.json"
DECLARATION_KEYS = ("format_check", "format_write", "lint", "exempt", "_comment")
ROLES = ("formatter", "linter")
DEFAULT_TIMEOUT = 600
TAIL_LINES = 60
STACKS = ("typescript-node", "nextjs-react", "mastra")
SECTION_HEADING = "## Formatter and linter defaults"
DEFAULTS_FILE = "references/format-lint-defaults.md"
BLOCK_INFO = "soleur-format-lint-defaults"
COMMAND_KEYS = ("install", "format_check", "format_write", "lint")
SCRIPT_KEYS = {"lint": "lint_script", "format": "format_script", "format:check": "format_check_script"}
BLOCK_KEYS = ("tools", "config_files", "extends") + COMMAND_KEYS + tuple(SCRIPT_KEYS.values())
REQUIRED_KEYS = ("tools", "config_files") + COMMAND_KEYS + tuple(SCRIPT_KEYS.values())
MANIFESTS = ("package.json", "tsconfig.json", "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt",
             "go.mod", "Cargo.toml", "Gemfile", "deno.json", "deno.jsonc")
PYTHON_MANIFESTS = ("pyproject.toml", "setup.py", "setup.cfg", "requirements.txt")
FORMAT_CHECK_SCRIPTS = ("format:check", "format-check", "check:format")
BIOME_CONFIGS = ("biome.json", "biome.jsonc")
ESLINT_CONFIGS = tuple("eslint.config." + e for e in ("js", "mjs", "cjs", "ts", "mts", "cts")) + tuple(
    ".eslintrc" + e for e in ("", ".js", ".cjs", ".yaml", ".yml", ".json"))
PRETTIER_CONFIGS = tuple(".prettierrc" + e for e in (
    "", ".json", ".yml", ".yaml", ".json5", ".toml", ".js", ".ts", ".mjs", ".mts", ".cjs", ".cts")) + tuple(
    "prettier.config." + e for e in ("js", "ts", "mjs", "mts", "cjs", "cts"))
LOCKFILES = (("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"), ("bun.lock", "bun"), ("bun.lockb", "bun"),
             ("package-lock.json", "npm"))
BASE_REFS = ("refs/remotes/origin/HEAD", "refs/remotes/origin/main", "refs/remotes/origin/master",
             "refs/heads/main", "refs/heads/master")
GIT_SCRUB = ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY",
             "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_NAMESPACE", "GIT_PREFIX")
# Log hygiene for repository commands, not a sandbox: names that usually carry a credential.
SECRET_NAME = re.compile(r"TOKEN|SECRET|PASS|PWD|CREDENTIAL|KEY|_PAT$|AUTH|DSN|_URL$|_SK$|DOPPLER|"
                         r"KUBECONFIG", re.I)
# Git configuration passed through the environment is one unit: dropping GIT_CONFIG_KEY_0 while
# keeping GIT_CONFIG_COUNT makes every git call in a repository command fail to start.
GIT_ENV_CONFIG = re.compile(r"^GIT_CONFIG_(COUNT|KEY_[0-9]+|VALUE_[0-9]+|PARAMETERS)$")
CONTROL = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|[\x00-\x08\x0b-\x1f\x7f-\x9f\u2028\u2029]")
# Characters a single output line must never carry raw: say() escapes them, so repository text
# (a script body, a declaration command or key, a path) cannot start a forged line.
UNSAFE = re.compile(r"[\x00-\x1f\x7f-\x9f\u2028\u2029]")
RUFF_BASELINE = ".lint-ratchet/ruff.baseline.txt"
PLUGIN_ROOT = Path(__file__).resolve().parent.parent
GATE_PATH = Path(__file__).resolve()
REFERENCE = "skills/work/references/format-lint-gate.md"
STATE_NAMES = ("OK", "FAIL", "ERROR")


class GateError(Exception):
    """Stops the run with a verdict: code 1 (gate) or 2 (infrastructure)."""

    def __init__(self, code: int, message: str):
        super().__init__(message)
        self.code = code


def escape_unsafe(match: re.Match) -> str:
    code = ord(match.group())
    return ("\\x{:02x}" if code < 0x100 else "\\u{:04x}").format(code)


def say(message: str) -> None:
    """One gate line. Raw newlines and control characters are escaped, so text taken from the
    repository can never print a line of its own (a forged RESULT or PASS line)."""
    print(PREFIX + UNSAFE.sub(escape_unsafe, message), flush=True)


def clean(text: str) -> str:
    """Child output as data: control and ANSI characters removed, last lines only."""
    lines = CONTROL.sub("", text.replace("\r", "")).splitlines()
    return "\n".join(lines[-TAIL_LINES:])


# --- git -----------------------------------------------------------------------------------------


def git(root: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess:
    env = {k: v for k, v in os.environ.items() if k not in GIT_SCRUB}
    argv = ["git", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-C", str(root), *args]
    try:
        result = subprocess.run(argv, capture_output=True, text=True, timeout=60, env=env, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise GateError(2, "git {} failed: {}".format(" ".join(args), exc)) from exc
    if check and result.returncode != 0:
        raise GateError(2, "git {} failed: {}".format(" ".join(args), result.stderr.strip()[:300]))
    return result


def git_toplevel(start: Path) -> Path | None:
    if not start.is_dir():
        return None
    result = git(start, "rev-parse", "--show-toplevel", check=False)
    return Path(result.stdout.strip()).resolve() if result.returncode == 0 else None


def merge_base(top: Path) -> str | None:
    for ref in BASE_REFS:
        if git(top, "rev-parse", "--verify", "--quiet", ref + "^{commit}", check=False).returncode != 0:
            continue
        result = git(top, "merge-base", "HEAD", ref, check=False)
        if result.returncode == 0 and result.stdout.strip():
            return result.stdout.strip()
    return None


def changed_files(top: Path, base: str | None) -> list[Path]:
    names = set(git(top, "ls-files", "-z", "--others", "--exclude-standard").stdout.split("\0"))
    if base:
        names.update(git(top, "diff", "--no-ext-diff", "--name-only", "-z", "-M", base).stdout.split("\0"))
    else:
        names.update(git(top, "ls-files", "-z").stdout.split("\0"))
    return sorted(top / n for n in names if n and (top / n).is_file())


def at_base(top: Path, base: str | None, path: Path) -> str | None:
    """The file's content at the merge base, or None when it did not exist there."""
    if not base:
        return None
    shown = git(top, "show", "{}:{}".format(base, rel(path, top)), check=False)
    return shown.stdout if shown.returncode == 0 else None


# --- readers -------------------------------------------------------------------------------------


def read_json(path: Path) -> dict:
    try:
        data = json.loads(path.read_text())
    except (OSError, ValueError) as exc:
        raise GateError(2, "{} is not valid JSON: {}".format(path, exc)) from exc
    if not isinstance(data, dict):
        raise GateError(2, "{} must hold a JSON object".format(path))
    return data


def strip_jsonc(text: str) -> str:
    """Drop // and /* */ comments outside strings, and trailing commas (biome.jsonc)."""
    out, i, in_string = [], 0, False
    while i < len(text):
        ch = text[i]
        if in_string:
            out.append(ch)
            if ch == "\\" and i + 1 < len(text):
                out.append(text[i + 1])
                i += 1
            elif ch == '"':
                in_string = False
        elif ch == '"':
            in_string = True
            out.append(ch)
        elif text.startswith("//", i):
            while i < len(text) and text[i] != "\n":
                i += 1
            continue
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            i = len(text) if end < 0 else end + 2
            continue
        else:
            out.append(ch)
        i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


def biome_roles(path: Path) -> list[str]:
    """Roles a Biome config enables: both, unless the config sets `"enabled": false`."""
    try:
        data = json.loads(strip_jsonc(path.read_text()))
    except (OSError, ValueError):
        return list(ROLES)
    if not isinstance(data, dict):
        return list(ROLES)
    return [r for r in ROLES if not (isinstance(data.get(r), dict) and data[r].get("enabled") is False)]


def read_toml(path: Path) -> dict:
    if tomllib is None or not path.is_file():
        return {}
    try:
        return tomllib.loads(path.read_text())
    except (OSError, ValueError):
        return {}


def package_json(directory: Path) -> dict | None:
    path = directory / "package.json"
    return read_json(path) if path.is_file() else None


def dependencies(pkg: dict | None) -> set[str]:
    names: set[str] = set()
    for key in ("dependencies", "devDependencies", "peerDependencies", "optionalDependencies"):
        section = (pkg or {}).get(key)
        if isinstance(section, dict):
            names.update(section)
    return names


def chain(project: Path, top: Path) -> list[Path]:
    """The project directory and its ancestors up to the git root, inclusive; never above it."""
    dirs = [project]
    if top != project and top in project.parents:
        current = project
        while current != top:
            current = current.parent
            dirs.append(current)
    return dirs


def first_file(dirs: list[Path], names) -> Path | None:
    for d in dirs:
        for name in names:
            if (d / name).is_file():
                return d / name
    return None


def package_manager(directory: Path, top: Path) -> str:
    for d in chain(directory, top):
        for name, manager in LOCKFILES:
            if (d / name).is_file():
                return manager
    return "npm"


def rel(path: Path, top: Path) -> str:
    try:
        return str(path.relative_to(top)) or "."
    except ValueError:
        return str(path)


# --- resolution ----------------------------------------------------------------------------------


class Tool:
    """One way a role (formatter or linter) is satisfied in a project."""

    def __init__(self, name: str, source: str, cwd: Path, kind: str, command=None, note: str = ""):
        self.name = name        # display: biome, script "lint", declared lint, ...
        self.source = source    # evidence: the file or key it was found in
        self.cwd = cwd
        self.kind = kind        # shell | script | node-bin | path-bin | gofmt | ratchet | exempt | uncheckable
        self.command = command  # shell string, script name, or argv
        self.note = note        # exemption reason

    def describe(self) -> str:
        if self.kind == "exempt":
            return "EXEMPT — {} ({})".format(self.note, self.source)
        if self.kind == "uncheckable":
            return "{} ({}) only writes; add a non-mutating format:check script".format(self.name, self.source)
        return "{} ({})".format(self.name, self.source)


def declaration_for(project: Path, top: Path) -> Path | None:
    return first_file(chain(project, top), (DECLARATION,))


def parse_declaration(data: dict, where: str) -> dict:
    if not isinstance(data, dict):
        raise GateError(2, "{} must hold a JSON object".format(where))
    unknown = set(data) - set(DECLARATION_KEYS)
    if unknown:
        raise GateError(2, "{}: unknown key(s) {}".format(where, ", ".join(sorted(unknown))))
    out: dict = {}
    for key in ("format_check", "format_write", "lint"):
        value = data.get(key)
        if value is None:
            continue
        value = [value] if isinstance(value, str) else value
        if not (isinstance(value, list) and value and all(isinstance(v, str) and v.strip() for v in value)):
            raise GateError(2, "{}: {} must be a non-empty command string or list of them".format(where, key))
        out[key] = value
    exempt = data.get("exempt", {})
    if not isinstance(exempt, dict) or set(exempt) - set(ROLES) or not all(
            isinstance(v, str) and v.strip() for v in exempt.values()):
        raise GateError(2, "{}: exempt maps formatter/linter to a non-empty reason".format(where))
    if exempt:
        out["exempt"] = dict(exempt)
    return out


def resolve_declaration(path: Path, top: Path) -> dict[str, list[Tool]]:
    data = parse_declaration(read_json(path), rel(path, top))
    tools: dict[str, list[Tool]] = {}
    for role, key in (("formatter", "format_check"), ("linter", "lint")):
        if key in data:
            tools[role] = [Tool("declared {}: {}".format(key, c), rel(path, top), path.parent, "shell", c)
                           for c in data[key]]
        elif role in data.get("exempt", {}):
            tools[role] = [Tool("exempt", rel(path, top), path.parent, "exempt", note=data["exempt"][role])]
        else:
            tools[role] = []
    return tools


def script_tools(project: Path, top: Path) -> dict[str, list[Tool]]:
    tools: dict[str, list[Tool]] = {"formatter": [], "linter": []}
    writer = None
    for d in chain(project, top):
        scripts = (package_json(d) or {}).get("scripts")
        if not isinstance(scripts, dict):
            continue
        source = rel(d / "package.json", top)
        if not tools["linter"] and isinstance(scripts.get("lint"), str):
            tools["linter"] = [Tool('script "lint"', source, d, "script", "lint")]
        if not tools["formatter"]:
            for name in FORMAT_CHECK_SCRIPTS:
                if isinstance(scripts.get(name), str):
                    tools["formatter"] = [Tool('script "{}"'.format(name), source, d, "script", name)]
                    break
        if writer is None and isinstance(scripts.get("format"), str):
            writer = Tool('script "format"', source, d, "uncheckable", "format")
    if not tools["formatter"] and writer is not None:
        tools["formatter"] = [writer]
    return tools


def config_tools(project: Path, top: Path) -> dict[str, list[Tool]]:
    """Every config- or toolchain-detected tool per role, in preference order."""
    dirs = chain(project, top)
    found: dict[str, list[Tool]] = {"formatter": [], "linter": []}
    if (project / "package.json").is_file() or (project / "tsconfig.json").is_file():
        biome = first_file(dirs, BIOME_CONFIGS)
        if biome:
            argv = {"formatter": ["biome", "format", "."], "linter": ["biome", "lint", "."]}
            for role in biome_roles(biome):
                found[role].append(Tool("biome", rel(biome, top), biome.parent, "node-bin", argv[role]))
        prettier = first_file(dirs, PRETTIER_CONFIGS)
        if prettier is None:
            prettier = next((d / "package.json" for d in dirs if "prettier" in (package_json(d) or {})), None)
        if prettier:
            found["formatter"].append(Tool("prettier", rel(prettier, top), prettier.parent, "node-bin",
                                           ["prettier", "--check", "."]))
        eslint = first_file(dirs, ESLINT_CONFIGS)
        if eslint:
            found["linter"].append(Tool("eslint", rel(eslint, top), eslint.parent, "node-bin", ["eslint", "."]))
    if any((project / n).is_file() for n in PYTHON_MANIFESTS):
        for d in dirs:
            ruff_file = first_file([d], ("ruff.toml", ".ruff.toml"))
            tool_table = read_toml(d / "pyproject.toml").get("tool", {})
            tool_table = tool_table if isinstance(tool_table, dict) else {}
            if ruff_file is None and "ruff" not in tool_table:
                continue
            source = rel(ruff_file or d / "pyproject.toml", top)
            config = read_toml(ruff_file) if ruff_file else tool_table.get("ruff", {})
            if (top / RUFF_BASELINE).is_file():
                found["linter"].append(Tool("lint-ratchet (ruff baseline)", RUFF_BASELINE, top, "ratchet",
                                            [sys.executable, str(PLUGIN_ROOT / "scripts" / "lint-ratchet.py"), "auto"]))
            else:
                found["linter"].append(Tool("ruff", source, d, "path-bin", ["ruff", "check", "."]))
            if isinstance(config, dict) and "format" in config:
                found["formatter"].append(Tool("ruff format", source, d, "path-bin", ["ruff", "format", "--check", "."]))
            break
    if (project / "go.mod").is_file():
        found["formatter"].append(Tool("gofmt", rel(project / "go.mod", top), project, "gofmt", ["gofmt", "-l", "."]))
        found["linter"].append(Tool("go vet", rel(project / "go.mod", top), project, "path-bin", ["go", "vet", "./..."]))
    if (project / "Cargo.toml").is_file():
        cargo = rel(project / "Cargo.toml", top)
        found["formatter"].append(Tool("rustfmt", cargo, project, "path-bin", ["cargo", "fmt", "--check"]))
        found["linter"].append(Tool("clippy", cargo, project, "path-bin", ["cargo", "clippy", "--", "-D", "warnings"]))
    return found


def resolve(project: Path, top: Path) -> dict[str, list[Tool]]:
    declaration = declaration_for(project, top)
    if declaration is not None:
        return resolve_declaration(declaration, top)
    tools = script_tools(project, top)
    configs = config_tools(project, top)
    for role in ROLES:
        if (not tools[role] or tools[role][0].kind == "uncheckable") and configs[role]:
            tools[role] = configs[role]
    return tools


def satisfied(tools: list[Tool]) -> bool:
    return bool(tools) and tools[0].kind != "uncheckable"


def command_changes(project: Path, top: Path, base: str | None, tools: dict[str, list[Tool]]) -> list[str]:
    """Gate commands that differ from the merge base: the declaration, and resolved script bodies."""
    lines = []
    declaration = declaration_for(project, top)
    if declaration is not None:
        current = parse_declaration(read_json(declaration), rel(declaration, top))
        before_text = at_base(top, base, declaration)
        try:
            before = parse_declaration(json.loads(before_text), "merge-base copy") if before_text else {}
        except (ValueError, GateError):
            before = {}
        for key in sorted(set(current) | set(before)):
            if current.get(key) != before.get(key):
                lines.append((key, "{} {}: {} -> {}".format(rel(declaration, top), key,
                                                             json.dumps(before.get(key)), json.dumps(current.get(key)))))
        return lines
    for role in ROLES:
        for tool in tools[role]:
            if tool.kind != "script":
                continue
            pkg_path = tool.cwd / "package.json"
            body = ((package_json(tool.cwd) or {}).get("scripts") or {}).get(tool.command)
            before_text = at_base(top, base, pkg_path)
            try:
                before = ((json.loads(before_text) if before_text else {}).get("scripts") or {}).get(tool.command)
            except (ValueError, AttributeError):
                before = None
            if body != before:
                lines.append(("scripts." + tool.command, "{} scripts.{}: {} -> {}".format(
                    rel(pkg_path, top), tool.command, before, body)))
    return lines


# --- running -------------------------------------------------------------------------------------


def node_bin(name: str, start: Path, top: Path) -> Path | None:
    for d in chain(start, top):
        candidate = d / "node_modules" / ".bin" / name
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return candidate
    return None


def timeout_seconds() -> int:
    raw = os.environ.get("SOLEUR_FORMAT_LINT_TIMEOUT", "")
    if not raw:
        return DEFAULT_TIMEOUT
    if not raw.isdigit() or int(raw) <= 0:
        raise GateError(2, "SOLEUR_FORMAT_LINT_TIMEOUT must be a positive integer, got {!r}".format(raw))
    return int(raw)


def child_env(keep_secrets: bool) -> dict:
    if keep_secrets:
        return dict(os.environ)
    return {k: v for k, v in os.environ.items()
            if GIT_ENV_CONFIG.match(k) or (not SECRET_NAME.search(k) and k not in GIT_SCRUB)}


def run(argv: list[str], cwd: Path, label: str, keep_secrets: bool = False) -> tuple[int, str]:
    """(verdict, cleaned output): 0 pass, 1 findings, 2 infrastructure. Runs in its own process group."""
    limit = timeout_seconds()
    try:
        proc = subprocess.Popen(argv, cwd=str(cwd), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                stdin=subprocess.DEVNULL, text=True, errors="replace", start_new_session=True,
                                env=child_env(keep_secrets))
    except OSError as exc:
        return 2, "{}: could not start: {}".format(label, exc)
    try:
        output, _ = proc.communicate(timeout=limit)
    except subprocess.TimeoutExpired:
        note = ""
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError) as exc:
            note = "; the process group was already gone ({})".format(exc)
        try:
            proc.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            note += "; a detached process still held its output"
        return 2, "{}: timed out after {}s (SOLEUR_FORMAT_LINT_TIMEOUT){}".format(label, limit, note)
    output = clean(output or "")
    if proc.returncode == 0:
        return 0, output
    if proc.returncode in (126, 127) or proc.returncode < 0:
        return 2, "{}: exited {} (not found, not executable, or killed)\n{}".format(label, proc.returncode, output)
    return 1, output


def run_tool_raw(role: str, tool: Tool, top: Path) -> tuple[int, str]:
    label = "{} {}".format(role, tool.name)
    if tool.kind == "shell":
        return run(["sh", "-c", tool.command], tool.cwd, "{}: {}".format(label, tool.command))
    if tool.kind == "script":
        manager = package_manager(tool.cwd, top)
        exe = shutil.which(manager)
        if exe is None:
            return 2, "{}: package manager {} is not installed".format(label, manager)
        return run([exe, "run", tool.command], tool.cwd, "{} ({} run {})".format(label, manager, tool.command))
    if tool.kind == "node-bin":
        exe = node_bin(tool.command[0], tool.cwd, top)
        if exe is None:
            return 2, "{}: configured in {} but node_modules/.bin/{} is missing; run {} install".format(
                label, tool.source, tool.command[0], package_manager(tool.cwd, top))
        return run([str(exe)] + tool.command[1:], tool.cwd, label)
    exe = tool.command[0] if os.path.isabs(tool.command[0]) else shutil.which(tool.command[0])
    if exe is None:
        return 2, "{}: configured in {} but {} is not on PATH".format(label, tool.source, tool.command[0])
    code, output = run([exe] + tool.command[1:], tool.cwd, label)
    if tool.kind == "gofmt" and code == 0 and output.strip():
        return 1, "gofmt would reformat:\n" + output
    return code, output


def skipped_scan(code: int, output: str) -> bool:
    """lint-ratchet exits 0 when it could not scan; that is not a pass."""
    return code == 0 and "SKIP lint-ratchet(" in output


def run_tool(role: str, tool: Tool, top: Path) -> tuple[int, str]:
    code, output = run_tool_raw(role, tool, top)
    if skipped_scan(code, output):
        return 2, "{} {}: the ratchet skipped its scan, so nothing was linted\n{}".format(role, tool.name, output)
    return code, output


# --- the gate ------------------------------------------------------------------------------------


def project_of(path: Path, top: Path) -> Path | None:
    for d in chain(path.parent, top):
        if (d / DECLARATION).is_file() or any((d / m).is_file() for m in MANIFESTS):
            return d
    return None


def discover(top: Path, base: str | None) -> list[Path]:
    files = changed_files(top, base)
    tracked = [n for n in git(top, "ls-files", "-z").stdout.split("\0") if n]
    manifest_dirs = {(top / n).parent for n in tracked if Path(n).name in MANIFESTS + (DECLARATION,)}
    manifest_dirs |= {f.parent for f in files if f.name in MANIFESTS + (DECLARATION,)}
    if not manifest_dirs:
        raise GateError(1, "no project manifest ({}) in {}: the stack is unknown, so there is no formatter or "
                           "linter to run; add them, or declare the commands in {}".format(
                               ", ".join(MANIFESTS), top, DECLARATION))
    if not files:
        return sorted(manifest_dirs)
    projects, outside = set(), []
    for f in files:
        project = project_of(f, top)
        if project is None:
            outside.append(rel(f, top))
        else:
            projects.add(project)
    if outside:
        say("not gated (outside any project): {}{}".format(", ".join(outside[:5]), " …" if len(outside) > 5 else ""))
    if not projects:
        say("the change touches no project; nothing to gate")
    return sorted(projects)


def gate_project(project: Path, top: Path, base: str | None, execute: bool, cache: dict) -> int:
    """Gate one project. `cache` maps (cwd, command) to a verdict already measured in this run, so a
    monorepo-wide declaration's commands run once however many projects resolve to them."""
    where = rel(project, top)
    say("project {}".format(where))
    tools = resolve(project, top)
    state: dict[str, str] = {}
    worst = 0
    for role in ROLES:
        if not tools[role]:
            say("  {}: MISSING — no {} found (declaration, package.json script or config)".format(role, role))
            state[role], worst = "MISSING", 1
            continue
        for tool in tools[role]:
            say("  {}: {}".format(role, tool.describe()))
        if tools[role][0].kind == "uncheckable":
            state[role], worst = "MISSING", 1
        elif tools[role][0].kind == "exempt":
            state[role] = "EXEMPT"
        else:
            state[role] = "OK"
    changes = command_changes(project, top, base, tools)
    for _, line in changes:
        say("  GATE-COMMAND-CHANGED " + line)
    if execute:
        for role in ROLES:
            role_worst = 0
            for tool in tools[role]:
                if tool.kind in ("exempt", "uncheckable"):
                    continue
                key = (str(tool.cwd), tool.kind, json.dumps(tool.command))
                if key in cache:
                    code, first = cache[key]
                    say("  run {} {}: {} (same command already ran for project {})".format(
                        role, tool.name, ("PASS", "FAIL", "ERROR")[code], first))
                else:
                    code, output = run_tool(role, tool, top)
                    cache[key] = (code, where)
                    say("  run {} {}: {}".format(role, tool.name, ("PASS", "FAIL", "ERROR")[code]))
                    for line in output.splitlines():
                        print("    | " + line)
                role_worst = max(role_worst, code)
            if role_worst and state.get(role) == "OK":
                state[role] = STATE_NAMES[role_worst]
            worst = max(worst, role_worst)
    if "MISSING" in state.values():
        nxt = "python3 {} setup --root {}".format(GATE_PATH, project)
    elif worst == 2:
        nxt = "install the tool named above, then re-run"
    elif worst == 1:
        nxt = "fix the findings above, then re-run check"
    else:
        nxt = "-"
    say("RESULT exit={} project={} formatter={} linter={} commands={} next={}".format(
        worst, where, state["formatter"], state["linter"],
        "changed:" + ",".join(k for k, _ in changes) if changes else "unchanged", nxt))
    return worst


def cmd_gate(args, top: Path | None, execute: bool) -> int:
    if args.root:
        root = Path(args.root).resolve()
        if not root.is_dir():
            raise GateError(2, "--root {} is not a directory".format(root))
        top = top or root
        base = merge_base(top) if git_toplevel(root) else None
        projects = [root]
    else:
        if top is None:
            raise GateError(2, "not inside a git repository; pass --root")
        base = merge_base(top)
        projects = discover(top, base)
    worst = 0
    cache: dict = {}
    for project in projects:
        worst = max(worst, gate_project(project, top, base, execute, cache))
    say("{} ({} project(s){})".format(("PASS", "FAIL", "ERROR")[worst], len(projects),
                                      "" if execute else "; detect only, nothing was run"))
    return worst


# --- stack defaults ------------------------------------------------------------------------------


def fenced_blocks(lines: list[str]) -> list[tuple[str, list[str]]]:
    """Fenced blocks, parsed line by line with explicit fence state."""
    blocks: list[tuple[str, list[str]]] = []
    fence, info, body = None, "", []
    for line in lines:
        stripped = line.strip()
        if fence is None:
            match = re.match(r"^(`{3,}|~{3,})(.*)$", stripped)
            if match:
                fence, info, body = match.group(1), match.group(2).strip(), []
        elif set(stripped) == {fence[0]} and len(stripped) >= len(fence):
            blocks.append((info, body))
            fence = None
        else:
            body.append(line)
    return blocks


def section_prose(skill: Path) -> str:
    """The stack skill's defaults section, prose and fences alike."""
    lines = skill.read_text().splitlines()
    out, inside, fence = [], False, None
    for line in lines:
        stripped = line.strip()
        match = re.match(r"^(`{3,}|~{3,})", stripped)
        if match:
            fence = None if fence else match.group(1)
        if fence is None and line.startswith("## "):
            if inside:
                break
            inside = stripped == SECTION_HEADING
            continue
        if inside:
            out.append(line)
    return "\n".join(out)


def deep_merge(base, extra):
    if isinstance(base, dict) and isinstance(extra, dict):
        merged = dict(base)
        for key, value in extra.items():
            merged[key] = deep_merge(base[key], value) if key in base else value
        return merged
    return extra


def load_defaults(stack: str, child: str | None = None) -> dict:
    if stack not in STACKS:
        raise GateError(2, "unknown stack {}; Soleur defaults exist for {}".format(stack, ", ".join(STACKS)))
    path = PLUGIN_ROOT / "skills" / stack / DEFAULTS_FILE
    try:
        lines = path.read_text().splitlines()
    except OSError as exc:
        raise GateError(2, "no stack defaults at {} ({})".format(path, exc)) from exc
    blocks = fenced_blocks(lines)
    found = [body for info, body in blocks if info.split()[:1] == [BLOCK_INFO]]
    if len(found) != 1:
        raise GateError(2, "{}: expected one '{}' block, found {}".format(path, BLOCK_INFO, len(found)))
    values: dict[str, str] = {}
    for raw in found[0]:
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        key, sep, value = (part.strip() for part in line.partition(":"))
        if not sep or key not in BLOCK_KEYS or key in values or not value:
            raise GateError(2, "{}: bad defaults line {!r} (keys: {})".format(path, line, ", ".join(BLOCK_KEYS)))
        values[key] = value
    files: dict[str, tuple[str, bool]] = {}
    for info, body in blocks:
        tokens = info.split()
        for token in tokens:
            if token.startswith("file="):
                files[token[5:]] = ("\n".join(body) + "\n", "merge=json" in tokens)
    resolved: dict = {}
    parent_files: dict[str, str] = {}
    if "extends" in values:
        if child is not None or values["extends"] == stack:
            raise GateError(2, "{}: extends goes one level deep only".format(path))
        parent = load_defaults(values["extends"], child=stack)
        resolved.update(parent["values"])
        parent_files = parent["files"]
    resolved.update({k: v for k, v in values.items() if k != "extends"})
    missing = [k for k in REQUIRED_KEYS if k not in resolved]
    if missing:
        raise GateError(2, "{}: defaults lack {}".format(path, ", ".join(missing)))
    names = [n.strip() for n in resolved["config_files"].split(",") if n.strip()]
    contents = dict(parent_files)
    for name, (text, merge) in files.items():
        if merge:
            if name not in parent_files:
                raise GateError(2, "{}: merge=json for {} but the extended stack has no such file".format(path, name))
            try:
                merged = deep_merge(json.loads(parent_files[name]), json.loads(text))
            except ValueError as exc:
                raise GateError(2, "{}: merge=json needs JSON on both sides: {}".format(path, exc)) from exc
            contents[name] = json.dumps(merged, indent=2) + "\n"
        else:
            contents[name] = text
    for name in names:
        if not name or "/" in name or "\\" in name or "\0" in name or name in (".", ".."):
            raise GateError(2, "{}: config file name must be a plain file name: {}".format(path, name))
        if name not in contents:
            raise GateError(2, "{}: no fenced block tagged file={}".format(path, name))
    own_files = {name: text for name, (text, _merge) in files.items()}
    return {"stack": stack, "path": path, "values": resolved, "own": values, "files": contents,
            "own_files": own_files, "config_files": names}


def script_body(values: dict, script: str) -> str:
    return values[SCRIPT_KEYS[script]]


def drift(defaults: dict) -> list[str]:
    """Commands this stack's defaults set that its section (or the extended stack's) does not state."""
    skill = PLUGIN_ROOT / "skills" / defaults["stack"] / "SKILL.md"
    problems = []
    if not skill.is_file():
        return ["{} is missing".format(skill)]
    prose = section_prose(skill)
    if DEFAULTS_FILE not in prose:
        problems.append("{} section '{}' does not link {}".format(skill, SECTION_HEADING, DEFAULTS_FILE))
    if "extends" in defaults["own"]:
        parent_skill = PLUGIN_ROOT / "skills" / defaults["own"]["extends"] / "SKILL.md"
        if parent_skill.is_file():
            prose += "\n" + section_prose(parent_skill)
    # A script body is the command without its runner (npx --no-install biome ... -> biome ...).
    bare = re.sub(r"npx (--no-install )?(@biomejs/)?", "", prose)
    for key in COMMAND_KEYS + tuple(SCRIPT_KEYS.values()):
        if key not in defaults["own"]:
            continue
        haystack = bare if key in SCRIPT_KEYS.values() else prose
        for part in defaults["own"][key].split("&&"):
            if part.strip() not in haystack:
                problems.append("{}: '{}' is not stated in the '{}' section".format(key, part.strip(), SECTION_HEADING))
    flat = " ".join(prose.split())
    for name, text in defaults["own_files"].items():
        if " ".join(text.split()) not in flat:
            problems.append("file={}: its content is not stated in the '{}' section".format(name, SECTION_HEADING))
    return problems


def detect_stack(root: Path) -> str | None:
    pkg = package_json(root)
    deps = dependencies(pkg)
    if "@mastra/core" in deps or "mastra" in deps:
        return "mastra"
    if "next" in deps:
        return "nextjs-react"
    if pkg is not None or (root / "tsconfig.json").is_file():
        return "typescript-node"
    return None


def safe_write(root: Path, name: str, text: str) -> str:
    """Create root/name only if absent; never through a symlink, never outside root."""
    target = root / name
    if target.exists() or target.is_symlink():
        return "kept existing {}".format(name)
    # "x" is O_CREAT | O_EXCL: it refuses an existing path, a dangling symlink included, and the
    # mode follows the user's umask like any file their own tools create.
    with open(target, "x") as handle:
        handle.write(text)
    return "wrote {}".format(name)


def add_scripts(root: Path, wanted: dict[str, str]) -> list[str]:
    path = root / "package.json"
    if path.is_symlink():
        raise GateError(2, "{} is a symlink; refusing to rewrite it".format(path))
    text = path.read_text()
    data = read_json(path)
    match = re.search(r'\n([ \t]+)"', text)
    indent = match.group(1) if match else "  "
    scripts = data.setdefault("scripts", {})
    if not isinstance(scripts, dict):
        raise GateError(2, "{}: scripts must be an object".format(path))
    report = []
    for name, body in wanted.items():
        if name not in scripts:
            scripts[name] = body
            report.append("added script {}: {}".format(name, body))
        elif scripts[name] != body:
            report.append("kept existing script {}: {} (default: {})".format(name, scripts[name], body))
    if any(r.startswith("added") for r in report):
        out = json.dumps(data, indent="\t" if "\t" in indent else len(indent), ensure_ascii=False)
        temp = path.with_name(".package.json.format-lint-gate.tmp")
        if temp.is_symlink() or temp.exists():
            temp.unlink()  # removes a planted link itself, never its target
        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
        fd = os.open(str(temp), flags, path.stat().st_mode & 0o7777)
        with os.fdopen(fd, "w") as handle:
            handle.write(out + ("\n" if text.endswith("\n") else ""))
        if path.is_symlink() or path.read_text() != text:
            temp.unlink()
            raise GateError(2, "{} changed while setup ran; re-run setup".format(path))
        os.replace(temp, path)
    return report


def cmd_setup(args, top: Path | None) -> int:
    root = Path(args.root).resolve() if args.root else top
    if root is None or not root.is_dir():
        raise GateError(2, "setup needs --root or a git repository")
    top = top or root
    if args.stack is not None and args.stack not in STACKS:
        raise GateError(2, "unknown --stack {}; Soleur defaults exist for {}".format(args.stack, ", ".join(STACKS)))
    tools = resolve(root, top)
    present = {role: satisfied(tools[role]) for role in ROLES}
    declaration = declaration_for(root, top)
    if declaration is not None:
        for role in ROLES:
            say("{}: {}".format(role, tools[role][0].describe() if tools[role] else "MISSING"))
        say("governed by {}; setup changes nothing".format(rel(declaration, top)))
        return 0 if all(present.values()) else 1
    if all(present.values()):
        say("already has formatter {} and linter {}; nothing to set up".format(
            tools["formatter"][0].describe(), tools["linter"][0].describe()))
        return 0
    if any(present.values()) or tools["formatter"]:
        have = "; ".join(t.describe() for r in ROLES for t in tools[r])
        missing = " and ".join(r for r in ROLES if not present[r])
        say("partial: has {}; missing {}. The stack default is not added beside a different existing tool: add a "
            "{} that works with it (compatibility table in {}), then re-run".format(have, missing, missing, REFERENCE))
        return 1
    if not any((root / m).is_file() for m in MANIFESTS):
        say("DEFERRED: no project manifest in {} yet; run setup --root <dir> right after the task that creates it "
            "(check keeps failing while there is no project)".format(root))
        return 0
    stack = args.stack or detect_stack(root)
    if stack is None:
        say("no Soleur default for this stack (no package.json or tsconfig.json in {}): missing formatter and "
            "linter. Add them by hand (see {}) or declare the commands in {}".format(root, REFERENCE, DECLARATION))
        return 1
    if not (root / "package.json").is_file():
        say("stack {} needs a package.json in {}; create it first, then re-run setup".format(stack, root))
        return 1
    defaults = load_defaults(stack)
    values = defaults["values"]
    manager = package_manager(root, top)
    say("stack {}: {} from {}".format(stack, values["tools"], defaults["path"]))
    if not args.skip_install:
        if manager != "npm":
            say("this project uses {}: run the {} equivalent of '{}', then re-run setup --skip-install".format(
                manager, manager, values["install"]))
            return 1
        argv = shlex.split(values["install"])
        if argv[:1] != ["npm"] or len(argv) < 3 or argv[1] not in ("i", "install", "add"):
            raise GateError(2, "{}: install must be an npm install command, got '{}'".format(
                defaults["path"], values["install"]))
        exe = shutil.which("npm")
        if exe is None:
            raise GateError(2, "npm is not installed (needed for: {})".format(values["install"]))
        code, output = run([exe] + argv[1:] + ["--ignore-scripts"], root, "install", keep_secrets=True)
        say("install: {} -> {}".format(values["install"], "ok" if code == 0 else "FAILED"))
        if code:
            print("\n".join("    | " + line for line in output.splitlines()))
            raise GateError(2, "install failed: {}".format(values["install"]))
    for name in defaults["config_files"]:
        say(safe_write(root, name, defaults["files"][name]))
    report = add_scripts(root, {s: script_body(values, s) for s in ("lint", "format", "format:check")})
    for line in report:
        say(line)
    after = resolve(root, top)
    if not all(satisfied(after[r]) and after[r][0].kind != "exempt" for r in ROLES):
        raise GateError(2, "setup finished but the gate does not detect both tools; the {} defaults and the "
                           "detector disagree".format(stack))
    if "added script format: {}".format(script_body(values, "format")) in report:
        code, output = run_tool("formatter", Tool('script "format"', "package.json", root, "script", "format"), top)
        say("format once: {}".format(("ok", "FAILED", "ERROR")[code]))
        if code:
            print("\n".join("    | " + line for line in output.splitlines()))
            return code
    say("done: commit the config, scripts and formatting as their own commit, then run check")
    return 0


def cmd_defaults(args) -> int:
    if not args.stack:
        raise GateError(2, "defaults needs --stack")
    defaults = load_defaults(args.stack)
    print(json.dumps({"stack": defaults["stack"], "path": str(defaults["path"]), "values": defaults["values"],
                      "config_files": defaults["config_files"],
                      "scripts": {s: script_body(defaults["values"], s) for s in SCRIPT_KEYS}}, indent=2))
    problems = drift(defaults)
    for problem in problems:
        say("drift: " + problem)
    return 1 if problems else 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(prog="format-lint-gate", description=__doc__.split("\n\n")[0])
    parser.add_argument("command", choices=("detect", "check", "setup", "defaults"))
    parser.add_argument("--root", help="project directory (default: discovered from the change)")
    parser.add_argument("--stack", help="setup/defaults: " + ", ".join(STACKS))
    parser.add_argument("--skip-install", action="store_true", help="setup: the install was run by hand")
    args = parser.parse_args(argv)
    if os.name == "nt":
        say("ERROR: Windows is not supported; run under WSL")
        return 2
    try:
        if args.command == "defaults":
            return cmd_defaults(args)
        top = git_toplevel(Path(args.root).resolve() if args.root else Path.cwd())
        if args.command == "setup":
            return cmd_setup(args, top)
        return cmd_gate(args, top, execute=args.command == "check")
    except GateError as exc:
        say(("FAIL: " if exc.code == 1 else "ERROR: ") + str(exc))
        return exc.code
    except Exception as exc:  # any unexpected failure is infrastructure, never a pass
        say("ERROR: unexpected {}: {}".format(type(exc).__name__, exc))
        return 2


if __name__ == "__main__":
    sys.exit(main())
