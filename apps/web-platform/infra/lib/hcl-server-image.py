#!/usr/bin/env python3
"""Extract top-level `image = "<literal>"` from an `hcloud_server` HCL block.

Shared by `git-data-rung2-rehearsal.test.sh`, `inngest-provision-rehearsal.test.sh`,
and `plugins/soleur/test/cloud-init-user-data-size.test.ts`
(#13777 Guard 3) so all callers share one comment-/heredoc-/string-aware
HCL extractor and one Terraform override/JSON file refusal check.
"""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys

OVERRIDE_GLOBS = (
    "override.tf",
    "*_override.tf",
    "override.tf.json",
    "*_override.tf.json",
    "*.tf.json",
)


_HEREDOC_OPEN_RE = re.compile(r"<<(-?)([A-Za-z_][A-Za-z0-9_-]*)[ \t]*\r?\n")


def find_override_files(root: Path) -> list[str]:
    if not root.is_dir():
        raise ValueError(f"--check-dir is not an existing directory: {root}")
    hits: set[str] = set()
    for pat in OVERRIDE_GLOBS:
        for p in root.glob(pat):
            if p.is_file():
                hits.add(str(p))
    return sorted(hits)


def strip_hcl_comments_and_heredocs(src: str) -> str:
    """Strip /* */, #, // comments and <<EOF/<<-EOF heredoc bodies outside strings."""
    out: list[str] = []
    i, n = 0, len(src)
    in_str, esc = False, False
    while i < n:
        c = src[i]
        if in_str:
            out.append(c)
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            out.append(c)
            i += 1
            continue
        if c == "/" and i + 1 < n and src[i + 1] == "*":
            end = src.find("*/", i + 2)
            if end == -1:
                raise ValueError("unterminated block comment")
            out.append("\n" * src[i : end + 2].count("\n"))
            i = end + 2
            continue
        if c == "#" or (c == "/" and i + 1 < n and src[i + 1] == "/"):
            nl = src.find("\n", i)
            if nl == -1:
                break
            i = nl
            continue
        if c == "<" and i + 1 < n and src[i + 1] == "<":
            m = _HEREDOC_OPEN_RE.match(src, i)
            if m:
                indented, marker = bool(m.group(1)), m.group(2)
                out.append('""\n')
                i = m.end()
                found = False
                while i < n:
                    nl = src.find("\n", i)
                    line = src[i:] if nl == -1 else src[i:nl]
                    cmp = line.strip() if indented else line.rstrip("\r")
                    i = n if nl == -1 else nl + 1
                    out.append("\n")
                    if cmp == marker:
                        found = True
                        break
                if not found:
                    raise ValueError(f"unterminated heredoc {marker}")
                continue
        out.append(c)
        i += 1
    if in_str:
        raise ValueError("unterminated string literal")
    return "".join(out)


def count_braces_outside_strings(line: str) -> int:
    delta = 0
    in_str, esc = False, False
    for c in line:
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            continue
        if c == '"':
            in_str = True
        elif c == "{":
            delta += 1
        elif c == "}":
            delta -= 1
    return delta


def extract_server_image(src: str, resource_name: str) -> str:
    cleaned = strip_hcl_comments_and_heredocs(src)
    hdr = re.compile(
        r'^\s*resource\s+"hcloud_server"\s+"' + re.escape(resource_name) + r'"\s*\{'
    )
    img_re = re.compile(r'^\s*image\s*=\s*"([^"]+)"\s*$')
    in_blk, saw_blk, depth = False, False, 0
    imgs: list[str] = []
    for line in cleaned.splitlines():
        if not in_blk:
            if hdr.match(line):
                in_blk = True
                saw_blk = True
                depth = count_braces_outside_strings(line)
                if depth <= 0:
                    in_blk = False
            continue
        if depth == 1:
            m = img_re.match(line)
            if m:
                val = m.group(1)
                if "${" in val or "%{" in val:
                    raise ValueError(f"non-literal image expression in {resource_name}: {val}")
                imgs.append(val)
        depth += count_braces_outside_strings(line)
        if depth <= 0:
            break
    if not saw_blk:
        raise ValueError(f'resource "hcloud_server" "{resource_name}" block not found')
    if len(imgs) != 1:
        raise ValueError(f"expected 1 image literal for {resource_name}, found {len(imgs)}")
    return imgs[0]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--resource", required=True, help="hcloud_server resource name")
    parser.add_argument("--file", help="path to .tf file (reads stdin if omitted)")
    parser.add_argument(
        "--check-dir",
        action="append",
        default=[],
        help="directory to reject override.tf / *.tf.json files in",
    )
    args = parser.parse_args()

    for d in args.check_dir:
        try:
            ovrs = find_override_files(Path(d))
        except ValueError as exc:
            print(str(exc), file=sys.stderr)
            return 1
        if ovrs:
            print(f"override/json tf files present: {', '.join(ovrs)}", file=sys.stderr)
            return 1

    try:
        src = Path(args.file).read_text(encoding="utf-8") if args.file else sys.stdin.read()
    except (OSError, UnicodeDecodeError) as exc:
        print(f"failed to read {args.file}: {exc}", file=sys.stderr)
        return 1
    try:
        print(extract_server_image(src, args.resource))
    except ValueError as exc:
        print(str(exc), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
