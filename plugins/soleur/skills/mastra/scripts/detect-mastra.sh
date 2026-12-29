#!/usr/bin/env bash
# plugins/soleur/skills/mastra/scripts/detect-mastra.sh
#
# Report whether a project uses Mastra, for soleur:plan's built-in stack-skills step.
#
# Usage: detect-mastra.sh [<project-root>]   (default: the current directory)
#
# Prints two lines to stdout:
#   stack=mastra|none
#   dirs=<space-separated directories whose package.json declares @mastra/core; "." is the root>
# A project uses Mastra when a package.json (the root or a workspace package, up to five levels
# deep) has the key "@mastra/core" in any map (dependencies, devDependencies, peerDependencies,
# overrides, ...). Text match, no JSON parser: a malformed package.json that names the key still
# counts. Directories with spaces in their names are listed as-is (a known limit of dirs=).
#
# Reads files only: no network, no package manager, no git, nothing from the project is run.
# Skipped: dot folders, node_modules, build output (dist, build, coverage, .mastra, .next, .turbo,
# .vercel, .output) and sample trees (examples, fixtures, templates, __fixtures__). Bash 3.2-safe.
#
# Exit 0 with both lines on success; exit 1 on a usage or listing error, with a message on stderr.
# A non-zero exit or a missing stack= line means "unknown", never "none".

set -u
set -o pipefail

fail() {
  echo "detect-mastra: error: $1" >&2
  exit 1
}

case "${1:-}" in -*) fail "unknown option '$1' (usage: detect-mastra.sh [<project-root>])" ;; esac
[[ $# -le 1 ]] || fail "at most one project root"
ROOT="${1:-.}"
[[ -d "$ROOT" ]] || fail "not a directory: $ROOT"

files="$(cd "$ROOT" && find . -maxdepth 5 \
  \( -name node_modules -o -name 'dist' -o -name build -o -name coverage -o -name .mastra \
     -o -name .next -o -name .turbo -o -name .vercel -o -name .output -o -name examples \
     -o -name fixtures -o -name templates -o -name __fixtures__ -o \( -name '.?*' ! -name '.' \) \) -prune \
  -o -type f -name package.json -print | sed 's|^\./||' | LC_ALL=C sort)" \
  || fail "could not list package.json files under $ROOT"

dirs=""
while IFS= read -r rel; do
  [[ -z "$rel" ]] && continue
  if [[ ! -r "$ROOT/$rel" ]]; then
    echo "detect-mastra: warning: unreadable $rel" >&2
    continue
  fi
  # The quoted key followed by ":" (CRLF-safe). In valid JSON a quote inside a string value is
  # escaped, so a mention in prose ("uses \"@mastra/core\": ...") cannot match.
  # Read into a variable first: "tr | grep -q" under pipefail can report a match as a failure
  # when grep exits early and tr takes SIGPIPE.
  body="$(tr -d '\r' < "$ROOT/$rel")"
  if grep -q -E '"@mastra/core"[[:space:]]*:' <<< "$body"; then
    dir="$(dirname "$rel")"
    dirs="${dirs:+$dirs }$dir"
  fi
done <<< "$files"

if [[ -n "$dirs" ]]; then
  echo "stack=mastra"
else
  echo "stack=none"
fi
echo "dirs=$dirs"
exit 0
