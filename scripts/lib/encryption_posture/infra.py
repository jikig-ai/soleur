"""Terraform, HCL/JS comment-stripping, path confinement, and inventory helpers."""

from __future__ import annotations

import json
import os
import re
from pathlib import Path, PurePosixPath

from .constants import RESOURCE_RE

# --- Generic .tf / infra-file parsing helpers --------------------------------


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def find_tf_files(repo_root: Path) -> list[Path]:
    """apps/**/*.tf + (top-level) infra/**/*.tf — the R7 scan scope (pruning
    vendored/generated directories via `_PKG_SKIP_DIRS`)."""
    files: list[Path] = []
    for base in ("apps", "infra"):
        root = repo_root / base
        if not root.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if d not in _PKG_SKIP_DIRS)
            for fn in sorted(filenames):
                if fn.endswith(".tf"):
                    p = Path(dirpath) / fn
                    if p.is_file():
                        files.append(p)
    return files


def check_no_tf_json(repo_root: Path, fails: list[str]) -> None:
    """SA-B2: Terraform loads `*.tf.json`, but the inventory parses HCL only, so a JSON-form store
    (or doppler_service_token) would escape MB-1/MB-5 and the wrapper arm's emptiness checks. The
    unparsed form is refused over the same scan scope as find_tf_files (fail-closed)."""
    # MUTATION-TARGET: MB-L23 start (*.tf.json refused: the inventory parses HCL only)
    for base in ("apps", "infra"):
        root = repo_root / base
        if not root.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if d not in _PKG_SKIP_DIRS)
            for fn in sorted(filenames):
                if fn.endswith(".tf.json"):
                    rel = (Path(dirpath) / fn).relative_to(repo_root)
                    fails.append(
                        f"FAIL: {rel} is a *.tf.json Terraform file -> the encryption-posture inventory "
                        "parses HCL only; declare it as .tf (a JSON-form store would escape MB-1/MB-5)"
                    )
    # MUTATION-TARGET: MB-L23 end


def find_infra_files(repo_root: Path) -> list[Path]:
    """Every file under apps/*/infra/ — the R1 clause-(a) LUKS apparatus scope
    (cloud-init, bootstrap, OR cutover; any file, not just *.tf)."""
    files: list[Path] = []
    apps_dir = repo_root / "apps"
    if apps_dir.is_dir():
        for app_dir in sorted(p for p in apps_dir.iterdir() if p.is_dir()):
            infra_dir = app_dir / "infra"
            if infra_dir.is_dir():
                files.extend(sorted(p for p in infra_dir.rglob("*") if p.is_file()))
    return files


def extract_resource_blocks(text: str) -> list[tuple[str, str, str]]:
    """Return [(type, name, block_text_including_braces), ...] via a simple
    brace-depth scan (good enough for the flat HCL these infra files use)."""
    blocks: list[tuple[str, str, str]] = []
    for m in RESOURCE_RE.finditer(text):
        type_, name = m.group(1), m.group(2)
        start = m.end() - 1  # index of the opening '{'
        depth = 0
        i = start
        n = len(text)
        while i < n:
            ch = text[i]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    break
            i += 1
        blocks.append((type_, name, text[start : i + 1]))
    return blocks


def parse_address(addr: str) -> tuple[str, str] | None:
    if not addr or "." not in addr:
        return None
    type_, name = addr.split(".", 1)
    return type_, name


def scan_tf_inventory(
    tf_files: list[Path], cache: dict[Path, str]
) -> dict[str, list[str]]:
    """type -> [resource addresses] across the whole R7 scan scope."""
    inventory: dict[str, list[str]] = {}
    for f in tf_files:
        text = cache.get(f)
        if text is None:
            text = read_text(f)
            cache[f] = text
        for t, n, _block in extract_resource_blocks(text):
            inventory.setdefault(t, []).append(f"{t}.{n}")
    return inventory


# --- #9372 / #9572: web-class (indexed) luks rows ----------------------------
#
# A row whose volume is a `for_each` set (the web hosts' /workspaces) cannot be proven by the
# singleton checks above: its attachment is indexed by [each.key], its passphrase reaches the host
# through a fresh-boot token rather than a same-file pair, and its apparatus is a file the generic
# scan would otherwise resolve through a SIBLING volume's cutover script (the #6588 class). The checks
# below run for a row only when its attachment is indexed, or when the row carries the optional keys
# `device_binding.key_chain` / `device_binding.apparatus`. Every structural check reads a code view
# (comments, and for the skeleton the string contents, removed), including the singleton arm, whose
# scanners read comment-stripped text since #9941 (a commented-out apparatus no longer certifies a row).


def _skip_hcl_string(text: str, i: int) -> int:
    """text[i] is a double quote; return the index just past its closing quote.
    Interpolations `${...}` / directives `%{...}` may nest quotes and braces."""
    n = len(text)
    j = i + 1
    depth = 0
    while j < n:
        c = text[j]
        if depth == 0:
            if c == "\\":
                j += 2
                continue
            if c == '"':
                return j + 1
            if text.startswith("$${", j) or text.startswith("%%{", j):
                j += 3
                continue
            if text.startswith("${", j) or text.startswith("%{", j):
                depth = 1
                j += 2
                continue
            j += 1
        else:
            if c == '"':
                j = _skip_hcl_string(text, j)
                continue
            if c == "{":
                depth += 1
            elif c == "}":
                depth -= 1
            j += 1
    return n


def hcl_views(text: str) -> tuple[str, str]:
    """(code, skeleton), both exactly as long as `text`. `code` has `#` `//` and `/* */` comments
    and heredoc bodies blanked and keeps strings; `skeleton` additionally blanks string contents
    (interpolations included), so brace matching and attribute counting never read a string."""
    n = len(text)
    code = list(text)
    skel = list(text)

    def blank(lo: int, hi: int, arrs: tuple) -> None:
        for a in arrs:
            for k in range(lo, hi):
                if text[k] != "\n":
                    a[k] = " "

    heredoc = re.compile(r"<<-?[ \t]*([A-Za-z_][A-Za-z0-9_]*)[ \t]*\n")
    i = 0
    while i < n:
        c = text[i]
        if c == "#" or text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            blank(i, j, (code, skel))
            i = j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            blank(i, j, (code, skel))
            i = j
            continue
        if c == "<":
            m = heredoc.match(text, i)
            if m:
                tag = m.group(1)
                pos = m.end()
                body_end = n
                resume = n
                for lm in re.finditer(r"^[ \t]*" + re.escape(tag) + r"[ \t]*$", text[pos:], re.M):
                    body_end = pos + lm.start()
                    resume = pos + lm.end()
                    break
                blank(pos, body_end, (code, skel))
                i = resume
                continue
        if c == '"':
            j = _skip_hcl_string(text, i)
            blank(i + 1, max(i + 1, j - 1), (skel,))
            i = j
            continue
        i += 1
    return "".join(code), "".join(skel)


def line_comment_view(text: str) -> str:
    """Shell / YAML code view for POSITIVE-evidence scans: a `#` at the start of a word (after
    whitespace, `;`, `&`, `|`, `(` or `)`) comments the rest of the line. Over-stripping (a `#` after
    whitespace inside a quoted string) can only HIDE evidence, which fails the row closed; the
    command separators are included so `true;#cryptsetup luksOpen ...` is not shown as code."""
    return re.sub(r"(?m)(^|[\s;&|()])#.*$", r"\1", text)


_C_COMMENT_EXTS = frozenset({".ts", ".tsx", ".mts", ".cts", ".js", ".mjs", ".cjs", ".go", ".rs"})


def _skip_js_quoted(text: str, i: int, quote: str) -> int:
    """text[i] is `'` or `"`; return the index just past its closing quote (or
    at an unescaped newline, since JS single/double-quoted strings cannot cross
    unescaped newlines)."""
    n = len(text)
    j = i + 1
    while j < n:
        c = text[j]
        if c == "\\":
            j += 2
            continue
        if c == "\n":
            return j
        if c == quote:
            return j + 1
        j += 1
    return n


def _scan_js_template(text: str, i: int, out: list[str]) -> int:
    """text[i] is `` ` ``; preserve template text while blanking `//` and
    `/* */` comments inside `${ ... }` interpolations."""
    n = len(text)
    j = i + 1
    while j < n:
        c = text[j]
        if c == "\\":
            j += 2
            continue
        if c == "`":
            return j + 1
        if text.startswith("${", j):
            j = _scan_js_code(text, j + 2, out, stop_on_rbrace=True)
            continue
        j += 1
    return n


_JS_REGEX_PREFIX_PUNCT = frozenset("=(,[!&|?:;{}\n~^+-*%<>")
_JS_REGEX_PREFIX_KEYWORDS = frozenset(
    {
        "return",
        "throw",
        "case",
        "in",
        "of",
        "typeof",
        "void",
        "delete",
        "new",
        "yield",
        "await",
        "else",
        "do",
    }
)


def _skip_js_regex(text: str, i: int) -> int:
    """text[i] is `/` starting a JS/TS regex literal; return the index just past
    its closing `/` and optional flags (or at an unescaped newline, preserving
    line structure), respecting `\\` escapes and `[...]` character classes."""
    n = len(text)
    j = i + 1
    in_class = False
    while j < n:
        c = text[j]
        if c == "\\":
            if j + 1 < n and text[j + 1] != "\n":
                j += 2
                continue
            return j
        if c == "\n":
            return j
        if in_class:
            if c == "]":
                in_class = False
        else:
            if c == "[":
                in_class = True
            elif c == "/":
                j += 1
                while j < n and text[j].isalpha():
                    j += 1
                return j
        j += 1
    return n


_JS_CTRL_PAREN_KEYWORDS = frozenset({"if", "while", "for", "with"})


def _scan_js_code(
    text: str, start: int, out: list[str], stop_on_rbrace: bool = False
) -> int:
    n = len(text)
    i = start
    depth = 0
    regex_allowed = True
    prev_kw: str | None = None
    paren_is_ctrl: list[bool] = []
    while i < n:
        c = text[i]
        if stop_on_rbrace:
            if c == "{":
                depth += 1
                regex_allowed = True
                prev_kw = None
                i += 1
                continue
            if c == "}":
                if depth == 0:
                    return i + 1
                depth -= 1
                regex_allowed = True
                prev_kw = None
                i += 1
                continue
        if text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            for k in range(i, j):
                out[k] = " "
            i = j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            for k in range(i, j):
                if text[k] != "\n":
                    out[k] = " "
            if "\n" in text[i:j]:
                regex_allowed = True
            i = j
            continue
        if c in ('"', "'"):
            i = _skip_js_quoted(text, i, c)
            regex_allowed = False
            prev_kw = None
            continue
        if c == "`":
            i = _scan_js_template(text, i, out)
            regex_allowed = False
            prev_kw = None
            continue
        if c == "/":
            if regex_allowed:
                i = _skip_js_regex(text, i)
                regex_allowed = False
            else:
                regex_allowed = True
                i += 1
            prev_kw = None
            continue
        if c in ("+", "-") and i + 1 < n and text[i + 1] == c:
            # Postfix `x++ / 2` leaves `regex_allowed=False`; prefix `++x` keeps `regex_allowed`
            prev_kw = None
            i += 2
            continue
        if c == "(":
            paren_is_ctrl.append(prev_kw in _JS_CTRL_PAREN_KEYWORDS)
            regex_allowed = True
            prev_kw = None
            i += 1
            continue
        if c == ")":
            is_ctrl = paren_is_ctrl.pop() if paren_is_ctrl else False
            regex_allowed = is_ctrl
            prev_kw = None
            i += 1
            continue
        if c.isalpha() or c in ("_", "$"):
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] in ("_", "$")):
                j += 1
            word = text[i:j]
            regex_allowed = word in _JS_REGEX_PREFIX_KEYWORDS
            prev_kw = word
            i = j
            continue
        if c.isdigit():
            regex_allowed = False
            prev_kw = None
            i += 1
            continue
        if c in (" ", "\t", "\r"):
            i += 1
            continue
        regex_allowed = c in _JS_REGEX_PREFIX_PUNCT
        prev_kw = None
        i += 1
    return n


def js_comment_view(text: str) -> str:
    """JS/TS code view for POSITIVE-evidence scans (.ts/.tsx/.js/.mjs/.cjs):
    blanks `//` and `/* */` comments outside string, template, and regex
    literals (including comments inside `${...}` template interpolations),
    while preserving string literals so URLs like `"https://..."` are not
    corrupted."""
    out = list(text)
    _scan_js_code(text, 0, out, stop_on_rbrace=False)
    return "".join(out)


def _enforcement_view(f: Path, cache: dict) -> str:
    """Language-appropriate comment-stripped view of an enforcement file."""
    if f.suffix.lower() in _C_COMMENT_EXTS:
        key = (f, "js-view")
        if key not in cache:
            text = cache.get(f)
            if text is None:
                text = read_text(f)
                cache[f] = text
            cache[key] = js_comment_view(text)
        return cache[key]
    return _infra_view(f, cache)


def _infra_view(f: Path, cache: dict) -> str:
    """The comment-stripped (shell/YAML) text of one infra file, read once."""
    key = (f, "view")
    if key not in cache:
        text = cache.get(f)
        if text is None:
            text = read_text(f)
            cache[f] = text
        cache[key] = line_comment_view(text)
    return cache[key]



def _resolve_confined_path(
    path: str,
    repo_root: Path,
    *,
    infra_file_set: set[Path] | None = None,
    require_apps: bool = False,
) -> Path | None:
    """Canonical hermetic path confinement: relative POSIX spelling with no
    `.`, `..`, or `//`, regular file under `repo_root`, no symlink at any
    depth. Optionally requires membership in `infra_file_set` (`apps/*/infra/`)
    or placement under `apps/<app>/<file>` (`len(parts) >= 3`)."""
    if "\x00" in path:
        return None
    pp = PurePosixPath(path)
    if pp.as_posix() != path or pp.is_absolute() or ".." in pp.parts or not pp.parts:
        return None
    if require_apps and (pp.parts[0] != "apps" or len(pp.parts) < 3):
        return None
    target = repo_root / path
    try:
        resolved = target.resolve()
        if resolved != target or not target.is_file():
            return None
    except (OSError, ValueError):
        return None
    if infra_file_set is not None and target not in infra_file_set:
        return None
    return target



def decl_blocks(f: Path, cache: dict) -> list[tuple[str, str, str, str]]:
    """[(type, name, code_block, skeleton_block)] for one .tf file; headers are matched on the
    comment-free code view and braces on the string-free skeleton."""
    key = (f, "decl")
    if key in cache:
        return cache[key]
    text = cache.get(f)
    if text is None:
        text = read_text(f)
        cache[f] = text
    code, skel = hcl_views(text)
    blocks: list[tuple[str, str, str, str]] = []
    for m in RESOURCE_RE.finditer(code):
        start = m.end() - 1
        depth = 0
        i = start
        n = len(skel)
        while i < n:
            if skel[i] == "{":
                depth += 1
            elif skel[i] == "}":
                depth -= 1
                if depth == 0:
                    break
            i += 1
        blocks.append((m.group(1), m.group(2), code[start : i + 1], skel[start : i + 1]))
    cache[key] = blocks
    return blocks


def find_declarations(
    tf_files: list[Path], addr: str, cache: dict
) -> list[tuple[Path, str, str]]:
    """EVERY declaration of an address across the scan scope, on the comment-free code view (a
    first-match lookup would let a decoy in an earlier directory, or a commented-out block, win)."""
    parsed = parse_address(addr)
    if not parsed:
        return []
    type_, name = parsed
    found: list[tuple[Path, str, str]] = []
    for f in tf_files:
        for t2, n2, code, skel in decl_blocks(f, cache):
            if t2 == type_ and n2 == name:
                found.append((f, code, skel))
    return found


def attr_sites(code: str, skel: str, attr: str, collapse: bool = True) -> list[tuple[int, str]]:
    """[(brace depth, value text)] for every `attr =` assignment of a block. Depth 1 is a top-level
    argument; anything deeper sits in a nested block. The value runs to the end of its line, and on
    past it while a `(`, `[` or `{` opened in the value is still unclosed (counted on the skeleton, so
    a bracket in a string never counts; a top-level comma ends it, a trailing `?` `:` `&` `|` `+` continues it), whitespace collapsed unless `collapse` is False - a multi-line `for_each = {` is read
    whole, so two different comprehensions never compare equal on their first line."""
    sites: list[tuple[int, str]] = []
    for m in re.finditer(rf"(?<![\w.]){attr}\s*=(?!=)", skel):
        depth = skel.count("{", 0, m.start()) - skel.count("}", 0, m.start())
        end = m.end()
        open_ = 0
        while end < len(skel):
            ch = skel[end]
            if ch in "([{":
                open_ += 1
            elif ch in ")]}":
                if open_ == 0:
                    break  # the enclosing block's own closing brace
                open_ -= 1
            elif ch == "," and open_ == 0:
                break
            elif ch == "\n" and open_ == 0 and skel[m.end() : end].rstrip()[-1:] not in ("?", ":", "&", "|", "+"):
                break  # a value that ends in an operator continues on the next line
            end += 1
        value = code[m.end() : end]
        sites.append((depth, " ".join(value.split()) if collapse else value.strip("\n")))
    return sites


def _unique_decl(
    store: str, what: str, addr: str, tf_files: list[Path], cache: dict, fails: list[str]
) -> tuple[Path, str, str] | None:
    found = find_declarations(tf_files, addr, cache)
    if len(found) != 1:
        fails.append(
            f"FAIL: {store} {what} {addr} is declared more than once or not at all across the "
            f"scan scope ({len(found)} declaration(s)) -> an address must resolve exactly once"
        )
        return None
    return found[0]



def _top_attr(code: str, skel: str, attr: str, collapse: bool = True) -> str | None:
    sites = [v for d, v in attr_sites(code, skel, attr, collapse) if d == 1]
    return sites[0] if len(sites) == 1 else None


def _template_map(code: str | None, skel: str | None) -> tuple[str, str] | None:
    """(code, skeleton) of the object literal passed to a `templatefile(path, { ... })` call: the text
    between the first top-level `{` of the argument and its matching `}`."""
    if code is None or skel is None:
        return None
    i = skel.find("{")
    if i < 0:
        return None
    depth = 0
    for j in range(i, len(skel)):
        depth += (skel[j] == "{") - (skel[j] == "}")
        if depth == 0:
            return code[i + 1 : j], skel[i + 1 : j]
    return None


def _map_attr(m: tuple[str, str] | None, name: str) -> str | None:
    """The one top-level value (skeleton text, whitespace collapsed) of `name` in a template map."""
    if m is None:
        return None
    sites = [v for d, v in attr_sites(m[1], m[1], name) if d == 0]
    return sites[0] if len(sites) == 1 else None


# --- CTO ruling F25 (#14326): count-gated, wrapper-minted key chain helpers ----------------------
# Generic readers over the same (code, skeleton) views: top-level non-resource blocks (`locals`,
# `variable "x"`), one `local.` hop, and a function call's argument list. Each returns None when it
# cannot resolve exactly one thing, so a caller fails closed.


def module_tf_files(f: Path, tf_files: list[Path]) -> list[Path]:
    """The .tf files of the Terraform module (directory) that holds `f`, within the scan scope."""
    return [p for p in tf_files if p.parent == f.parent]


def top_blocks(f: Path, cache: dict, header: str) -> list[tuple[str, str]]:
    """[(code_block, skeleton_block)] of every TOP-LEVEL block of `f` whose header matches `header`
    (a multiline regex ending in `{`), matched on the comment-free code view; the header's first
    character must be code on the skeleton too (a string or a comment cannot open a block)."""
    key = (f, "top-blocks", header)
    if key in cache:
        return cache[key]
    text = cache.get(f)
    if text is None:
        text = read_text(f)
        cache[f] = text
    code, skel = hcl_views(text)
    out: list[tuple[str, str]] = []
    for m in re.finditer(header, code, re.M):
        start = m.end() - 1
        if skel.count("{", 0, m.start()) != skel.count("}", 0, m.start()) or skel[start] != "{":
            continue
        word = re.match(r"\s*([A-Za-z_]+)", code[m.start() :])
        if not word or skel[m.start() + word.start(1) : m.start() + word.end(1)] != word.group(1):
            continue
        depth = 0
        i = start
        while i < len(skel):
            depth += (skel[i] == "{") - (skel[i] == "}")
            if depth == 0:
                break
            i += 1
        out.append((code[start : i + 1], skel[start : i + 1]))
    cache[key] = out
    return out


def local_value(mod_files: list[Path], name: str, cache: dict) -> tuple[str, str] | None:
    """(code, skeleton) of the ONE `name = ...` attribute across the module's `locals` blocks, or
    None when it is defined zero times or more than once."""
    hits: list[tuple[str, str]] = []
    for f in mod_files:
        for bc, bs in top_blocks(f, cache, r"^[ \t]*locals[ \t]*\{"):
            codes = attr_sites(bc, bs, name, collapse=False)
            skels = attr_sites(bs, bs, name, collapse=False)
            for (d, vc), (_d, vs) in zip(codes, skels):
                if d == 1:
                    hits.append((vc.strip(), vs.strip()))
    return hits[0] if len(hits) == 1 else None


def unwrap_call(code: str, skel: str, fname: str) -> tuple[str, str] | None:
    """(code, skeleton) of the argument text of `fname( ... )` when the WHOLE value is that one call
    (nothing before the name, nothing after the matching parenthesis), else None."""
    lead = len(skel) - len(skel.lstrip())
    m = re.match(rf"{re.escape(fname)}\s*\(", skel[lead:])
    if not m:
        return None
    open_idx = lead + m.end() - 1
    depth = 0
    for j in range(open_idx, len(skel)):
        depth += (skel[j] == "(") - (skel[j] == ")")
        if depth == 0:
            if skel[j + 1 :].strip():
                return None
            return code[open_idx + 1 : j], skel[open_idx + 1 : j]
    return None


def split_args(code: str, skel: str) -> list[tuple[str, str]]:
    """A call's argument text split at its top-level commas (counted on the skeleton); a trailing
    comma adds no argument."""
    parts: list[tuple[str, str]] = []
    depth = 0
    start = 0
    for j, ch in enumerate(skel):
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        elif ch == "," and depth == 0:
            parts.append((code[start:j], skel[start:j]))
            start = j + 1
    if skel[start:].strip():
        parts.append((code[start:], skel[start:]))
    return parts


def object_literal(code: str, skel: str) -> tuple[str, str] | None:
    """(code, skeleton) of the inside of `{ ... }` when the WHOLE value is one object literal."""
    s = skel.strip()
    if not s.startswith("{"):
        return None
    m = _template_map(code, skel)
    if m is None:
        return None
    lead = len(skel) - len(skel.lstrip())
    if skel[lead + 1 + len(m[1]) + 1 :].strip():
        return None
    return m



def check_resource_partition(
    ledger: dict, tf_inventory: dict[str, list[str]], fails: list[str]
) -> int:
    store_classes = ledger["store_classes"]
    non_store_types = set(ledger["non_store_types"])
    ledgered_store_addrs = {s["store"] for s in ledger["stores"]}
    tf_store_count = 0
    for type_, addrs in tf_inventory.items():
        # MUTATION-TARGET: MB-5 start (unknown resource type -> FAIL, fail-closed)
        if type_ not in store_classes and type_ not in non_store_types:
            for addr in addrs:
                fails.append(
                    f"FAIL: unknown resource type {type_} (at {addr}) -> add "
                    f"{type_} to store_classes or non_store_types"
                )
            continue
        # MUTATION-TARGET: MB-5 end
        if type_ in store_classes:
            tf_store_count += len(addrs)
            # MUTATION-TARGET: MB-1 start (unledgered-store detection)
            for addr in addrs:
                if addr not in ledgered_store_addrs:
                    fails.append(
                        f"FAIL: unledgered store {addr} -> add a stores[] row "
                        f"to the ledger for {addr}"
                    )
            # MUTATION-TARGET: MB-1 end
    return tf_store_count


# Redis client packages whose presence means the app talks to a Redis the ledger
# must account for. Exact names only: `@opentelemetry/instrumentation-ioredis`
# is instrumentation, not a client.
REDIS_CLIENT_PACKAGES = frozenset(
    {
        "redis",
        "ioredis",
        "iovalkey",
        "@redis/client",
        "@valkey/client",
        "@upstash/redis",
        "@keyv/redis",
        "connect-redis",
        "bullmq",
    }
)
_PKG_DEP_SECTIONS = (
    "dependencies",
    "devDependencies",
    "optionalDependencies",
    "peerDependencies",
)
_PKG_SKIP_DIRS = frozenset(
    {"node_modules", ".git", ".next", ".worktrees", ".claude", ".terraform", "dist", "build"}
)


def find_package_json_files(repo_root: Path) -> list[Path]:
    """Every package.json in the tree (any app or package), skipping vendored and
    generated directories."""
    found: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(repo_root):
        dirnames[:] = sorted(d for d in dirnames if d not in _PKG_SKIP_DIRS)
        if "package.json" in filenames:
            found.append(Path(dirpath) / "package.json")
    return found


def _redis_clients_in(deps: dict) -> list[str]:
    """Names (or `npm:` alias targets) in a dependency map that are Redis clients."""
    hits: list[str] = []
    for name, spec in deps.items():
        if name in REDIS_CLIENT_PACKAGES:
            hits.append(name)
        elif isinstance(spec, str) and spec.startswith("npm:"):
            target = spec[len("npm:") :]
            if "@" in target[1:]:  # drop a version suffix; keep a leading @scope
                target = target[: target.index("@", 1)]
            if target in REDIS_CLIENT_PACKAGES:
                hits.append(f"{name} (alias of {target})")
    return hits


def check_redis_client_dependency(
    ledger: dict, repo_root: Path, fails: list[str]
) -> None:
    """A Redis client dependency in any package.json with no `redis.*` ledger row means
    a session/replay Redis (ADR-068 Phase 4a) is being added without an encryption-posture
    row: a store with no *.tf anchor is invisible to the resource partition."""
    clients: list[str] = []
    for pkg in find_package_json_files(repo_root):
        rel = pkg.relative_to(repo_root)
        try:
            data = json.loads(read_text(pkg))
        except ValueError:
            data = None
        if not isinstance(data, dict):
            fails.append(
                f"FAIL: {rel} is not a valid JSON object -> cannot check for a Redis "
                "client dependency"
            )
            continue
        for key in _PKG_DEP_SECTIONS:
            section = data.get(key)
            if isinstance(section, dict):
                clients.extend(f"{c} ({rel})" for c in _redis_clients_in(section))
    has_row = any(s["store"].startswith("redis.") for s in ledger["stores"])
    # MUTATION-TARGET: MB-R1 start (redis client dependency without a redis.* row -> FAIL)
    if clients and not has_row:
        fails.append(
            f"FAIL: Redis client dependency {', '.join(sorted(clients))} but no redis.* "
            "stores[] row -> add a stores[] row (and a non_iac_stores entry if it has no "
            "*.tf anchor) for the Redis this client talks to"
        )
    # MUTATION-TARGET: MB-R1 end



def check_positive_work_floor(
    ledger: dict, tf_store_count: int, fails: list[str]
) -> None:
    """R8: expected is computed from the *.tf scan + the committed
    non_iac_stores catalog — NEVER from the ledger's own stores[] length, so a
    deleted row cannot silently lower the floor it's measured against."""
    non_iac_count = len(ledger["non_iac_stores"])
    expected = tf_store_count + non_iac_count
    actual = len(ledger["stores"])
    if actual < expected:
        fails.append(
            f"FAIL: positive-work floor: expected >= {expected} stores "
            f"({tf_store_count} from *.tf + {non_iac_count} non-IaC) but "
            f"ledger has {actual} -> restore the missing stores[] row(s)"
        )


def check_live_coverage_floor(ledger: dict, fails: list[str]) -> None:
    """R8b (#6902 / ADR-141): the ledger must retain at least
    `live_coverage_floor` stores whose at_rest.live_verification == "available"
    (Layer A, PR-time, hermetic — reads only the committed ledger). The floor is
    self-declared and OPTIONAL: absent or 0 => inactive (no-op), so synthesized
    fixtures that omit it are unaffected. It is a COUNT floor keyed on the
    ledger's own declared value, NOT an identity pin on any specific store — an
    honest individual re-ledgering (available -> unavailable, with a tracking
    issue) does not false-fail; only dropping the available count BELOW the
    declared floor does, i.e. zeroing out all live-measurable at-rest coverage.

    Known weakness (recorded in ADR-141): unlike check_positive_work_floor, the
    required count is self-declared, so a commit zeroing coverage can also lower
    the integer in the same diff. Acceptable for this measure-then-scope DEFER
    (the change is visible in review); the derive-from-host-probe hardening is
    the tracking issue's follow-up.
    """
    floor = ledger.get("live_coverage_floor", 0)
    # validate_ledger (run first in run_sweep, early-returns on any schema error)
    # guarantees every store carries an at_rest.live_verification, so subscript
    # directly — matching the sibling floor + the run_sweep loop below.
    available = sum(
        1
        for s in ledger["stores"]
        if s["at_rest"]["live_verification"] == "available"
    )
    # MUTATION-TARGET: MB-13 start (live-coverage floor — the coverage-zeroing guard)
    if available < floor:
        fails.append(
            f"FAIL: live-coverage floor: expected >= {floor} store(s) with "
            f"at_rest.live_verification 'available' but ledger has {available} "
            "-> the ledger has lost live-measurable at-rest coverage; restore a "
            "store's live_verification to 'available' once a host emitter "
            "re-establishes a runner-reachable signal, or lower "
            "live_coverage_floor with justification (see ADR-141)"
        )
    # MUTATION-TARGET: MB-13 end

