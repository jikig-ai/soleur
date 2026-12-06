#!/usr/bin/env bash
# detect-stack.sh -- stack signals for choosing reviewers.
#
# Usage:
#   bash detect-stack.sh [--root <dir>] [--plan <plan.md>]
#
# Prints exactly three lines on stdout:
#   rails=yes|no
#   typescript=yes|no
#   source=plan|repo-root
#
# Rails app predicate: <root>/Gemfile AND <root>/config/routes.rb exist. This is
# code review's "Rails app" check (review/SKILL.md, Conditional Agents); run
# without --plan this script answers exactly that question.
#
# With a readable --plan (source=plan):
#   rails=yes      iff the predicate holds AND the plan names a Ruby file
#                  (.rb .erb .rake, or Gemfile). Same conjunction as review's Rails
#                  gate (Rails app AND a Ruby change), with a wider Ruby-file set.
#   typescript=yes iff the plan names a TypeScript file (.ts .tsx .mts .cts, tsconfig.json
#                  or tsconfig.<x>.json) -- the set in review/scripts/fix-round-seats.sh
#                  TS_RE (ADR-267: one map, two consumers; a parity test pins it).
# The plan is scanned in its "Files to ..." sections (ATX heading, level 2 or deeper,
# except "Files to Delete/Remove/Read/Not ..."), including headings and sub-sections
# inside them; a plan without such a section is scanned whole. Lines inside code
# fences are skipped (a fence closes only on the same character, at least as long;
# an unclosed fence runs to the end of the file, as in CommonMark). Over-inclusion
# costs one extra reviewer, so every matching token counts.
#
# Without --plan, or with an unreadable plan (source=repo-root; a warning goes to
# stderr for the unreadable case): rails = the predicate; typescript = <root>/tsconfig.json.
#
# Exit 0 whenever the three lines are printed; exit 2 for an argument error.
# Bash 3.2 and POSIX awk only (no gawk extensions, no readlink -f, no sed -i).
set -euo pipefail

die() {
  printf 'detect-stack: %s\n' "$1" >&2
  exit 2
}

root=""
plan=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root)
      [ $# -ge 2 ] || die "--root needs a directory"
      root="$2"
      shift 2
      ;;
    --plan)
      [ $# -ge 2 ] || die "--plan needs a file"
      plan="$2"
      shift 2
      ;;
    *) die "unknown argument: $1 (usage: detect-stack.sh [--root <dir>] [--plan <plan.md>])" ;;
  esac
done

if [ -z "$root" ]; then
  root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
fi
[ -d "$root" ] || die "--root is not a directory: $root"

rails_app=no
if [ -f "$root/Gemfile" ] && [ -f "$root/config/routes.rb" ]; then
  rails_app=yes
fi

if [ -n "$plan" ] && [ -f "$plan" ] && [ -r "$plan" ]; then
  # awk reads an operand like "a=b.md" as a variable assignment; a leading ./
  # keeps a relative plan path a file name.
  case "$plan" in
    /*) plan_arg="$plan" ;;
    *) plan_arg="./$plan" ;;
  esac
  # Prints "ruby=<0|1> ts=<0|1>". Two passes over the file: the first records
  # whether any file-list section exists, the second scans the selected lines.
  # shellcheck disable=SC2016  # awk program, not shell
  scan="$(awk '
    function level(s,   n) { n = 0; while (substr(s, n + 1, 1) == "#") n++; return n }
    function heading_text(s) { sub(/^#+[ \t]+/, "", s); return tolower(s) }
    function is_list_heading(t) {
      if (t !~ /^files?[ \t]+to[ \t]/) return 0
      if (t ~ /^files?[ \t]+to[ \t]+(delete|remove|read|not)([^a-z]|$)/) return 0
      return 1
    }
    function check(line,   w, n, i, tok) {
      n = split(line, w, /[^A-Za-z0-9_.\/@+-]+/)
      for (i = 1; i <= n; i++) {
        tok = w[i]
        sub(/[.]+$/, "", tok)
        if (tok ~ /\.(rb|erb|rake)$/ || tok ~ /(^|\/)Gemfile$/) ruby = 1
        # Same set as review/scripts/fix-round-seats.sh TS_RE.
        if (tok ~ /\.(ts|tsx|mts|cts)$/ || tok ~ /(^|\/)tsconfig(\.[^\/]+)?\.json$/) ts = 1
      }
    }
    FNR == 1 { pass++; fence = 0; insec = 0 }
    # Code fences: up to 3 leading spaces, then 3+ backticks or tildes. A fence
    # closes only on the same character, at least as long, with nothing after it.
    {
      t = $0
      sub(/^ ? ? ?/, "", t)
      c = substr(t, 1, 1)
      if (c == "`" || c == "~") {
        n = 0
        while (substr(t, n + 1, 1) == c) n++
        if (n >= 3) {
          if (!fence) { fence = 1; fch = c; flen = n; next }
          if (c == fch && n >= flen && substr(t, n + 1) ~ /^[ \t]*$/) { fence = 0; next }
        }
      }
    }
    fence { next }
    pass == 1 {
      if ($0 ~ /^#+[ \t]/ && level($0) >= 2 && is_list_heading(heading_text($0))) has_sections = 1
      next
    }
    pass == 2 && !has_sections { check($0); next }
    pass == 2 {
      if ($0 ~ /^#+[ \t]/) {
        lv = level($0)
        if (insec && lv <= sec_lv) insec = 0
        if (insec) { check(heading_text($0)); next }
        if (lv >= 2 && is_list_heading(heading_text($0))) { insec = 1; sec_lv = lv }
        next
      }
      if (insec) check($0)
    }
    END { printf "ruby=%d ts=%d\n", ruby + 0, ts + 0 }
  ' "$plan_arg" "$plan_arg")"
  rails=no
  typescript=no
  case "$scan" in *ruby=1*) [ "$rails_app" = yes ] && rails=yes ;; esac
  case "$scan" in *ts=1*) typescript=yes ;; esac
  printf 'rails=%s\ntypescript=%s\nsource=plan\n' "$rails" "$typescript"
  exit 0
fi

if [ -n "$plan" ]; then
  printf 'detect-stack: plan not readable, answering for the repository root: %s\n' "$plan" >&2
fi
typescript=no
[ -f "$root/tsconfig.json" ] && typescript=yes
printf 'rails=%s\ntypescript=%s\nsource=repo-root\n' "$rails_app" "$typescript"
