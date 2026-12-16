#!/usr/bin/env bash
# detect-nextjs-react.sh -- report whether a project uses Next.js or React.
#
# Usage: detect-nextjs-react.sh [project-dir] [--changed-files <file>|-]
#        (project-dir defaults to the current directory)
#
# Prints these key=value lines on stdout and exits 0:
#   stack=nextjs|react|none
#   app_dirs=<Next.js and React app dirs relative to project-dir; "." is the root>
#   next_bundled_docs=present|absent   node_modules/next/dist/docs (Next.js 16.2+)
#   review_trigger=true|false          only with --changed-files (see below)
# Exits 1 with one stderr line on bad usage, a missing directory or a missing list.
#
# --changed-files reads changed paths (one per line, relative to project-dir; "-"
# reads stdin). review_trigger=true when stack is nextjs or react AND some changed
# path is a source or style file (.js .jsx .ts .tsx .mjs .cjs .mts .cts .mdx .css
# .scss .sass .less), a package.json or lockfile, next.config.*, tsconfig*.json,
# jsconfig.json, vercel.json, .env*, or lint config (eslint.config.*, .eslintrc*,
# biome.json[c]) that sits inside one of app_dirs ("." = anywhere). Pass the
# repository root as project-dir when the list is repo-root-relative.
#
# Detection reads files only: no network, no package manager, no jq.
#   Next.js: a package.json declaring "next" with a string value, OR one of the
#            config files Next.js loads (next.config.js|mjs|ts|mts), in the
#            project dir or up to two levels below it (apps/web, packages/site).
#   React:   a package.json declaring "react" with a string value, unless it also
#            declares "react-native" or "expo" (native apps get no web guidance).
# node_modules, dot directories and example/fixture/template trees are never
# searched. Next.js wins over React for `stack=`; app_dirs then lists every Next.js
# AND React app dir, so a React app beside a Next.js app is still reviewed. A root
# package.json that names "next" or "react" (workspace overrides, hoisted dev
# tooling) is ignored when a nested app exists and the root does not look like an
# app itself (no next.config.*, index.html, or app/, pages/ or src/ directory).
# Known limits: a "next"/"react" key outside the dependency objects (a script
# named "next", peerDependencies, overrides) also matches; the key must be the
# exact quoted name, so "next-auth", "@next/font" and "react-dom" never match.
# Apps deeper than two levels are not found: pass the app directory instead.
# Symlinked directories and symlinked package.json files are not followed (a link
# can point outside the project); package.json is read up to 1 MiB.
# Only directory names made of [A-Za-z0-9._@-] are scanned (C locale): anything
# else is skipped, so app_dirs stays unambiguous, cannot carry a fake line, and is
# safe to pass to a shell.
# Changed paths may end in CR (a CRLF list) or be git-quoted ("a\303\251.tsx",
# core.quotePath); both are normalised before matching.

set -euo pipefail
export LC_ALL=C

# --- Arguments ---
usage() {
  echo "usage: detect-nextjs-react.sh [project-dir] [--changed-files <file>|-]" >&2
  exit 1
}
ROOT=""
CHANGED_FILES=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --changed-files)
      [[ $# -ge 2 && -n "$2" ]] || usage
      CHANGED_FILES="$2"
      shift 2
      ;;
    -*) usage ;;
    *)
      [[ -z "${ROOT}" ]] || usage
      ROOT="$1"
      shift
      ;;
  esac
done
ROOT="${ROOT:-.}"
if [[ -n "${CHANGED_FILES}" && "${CHANGED_FILES}" != "-" && ! -f "${CHANGED_FILES}" ]]; then
  echo "detect-nextjs-react: changed-files list not found: ${CHANGED_FILES}" >&2
  exit 1
fi
if [[ ! -d "${ROOT}" ]]; then
  echo "detect-nextjs-react: not a directory: ${ROOT}" >&2
  exit 1
fi
ROOT="${ROOT%/}"
[[ -n "${ROOT}" ]] || ROOT="/"

readonly NEXT_CONFIG_EXTS="js mjs ts mts"

# --- Helpers ---
# Prints the candidate directories relative to ROOT: ".", then depth 1 and 2,
# skipping node_modules, dot directories and example/fixture/template trees,
# sorted for stable output.
list_candidate_dirs() {
  local path rel
  printf '%s\n' "."
  while IFS= read -r -d '' path; do
    rel="${path#"${ROOT}"/}"
    # Allowlisted names only (see the header).
    [[ "${rel}" =~ ^[A-Za-z0-9._@-]+(/[A-Za-z0-9._@-]+)?$ ]] || continue
    printf '%s\n' "${rel}"
  done < <(find "${ROOT}" -mindepth 1 -maxdepth 2 \
    \( -name node_modules -o -name '.*' -o -name examples -o -name fixtures \
    -o -name __fixtures__ -o -name templates \) -prune -o -type d -print0 2>/dev/null | LC_ALL=C sort -z)
}

# Absolute-or-ROOT-relative path for a candidate.
dir_path() {
  local rel="$1"
  if [[ "${rel}" == "." ]]; then
    printf '%s\n' "${ROOT}"
  else
    printf '%s\n' "${ROOT}/${rel}"
  fi
}

# True when package.json in DIR has the exact key NAME with a string value.
# A bash regex's [[:space:]] also matches CR and LF, so a value on the line
# after its key still matches. (A bash match, not grep -q on a pipe, which can
# SIGPIPE its writer under pipefail on a large file.)
declares_dep() {
  local dir="$1" name="$2" json
  [[ -f "${dir}/package.json" && ! -L "${dir}/package.json" ]] || return 1
  json="$(head -c 1048576 -- "${dir}/package.json" | tr -d '\0')"
  [[ "${json}" =~ \"${name}\"[[:space:]]*:[[:space:]]*\" ]]
}

has_next_config() {
  local dir="$1" ext
  for ext in ${NEXT_CONFIG_EXTS}; do
    [[ -f "${dir}/next.config.${ext}" ]] && return 0
  done
  return 1
}

# --- Detection ---
is_web_react() {
  local dir="$1"
  declares_dep "${dir}" react \
    && ! declares_dep "${dir}" react-native \
    && ! declares_dep "${dir}" expo
}

NEXT_DIRS=()
ALL_DIRS=()
while IFS= read -r rel; do
  dir="$(dir_path "${rel}")"
  if declares_dep "${dir}" next || has_next_config "${dir}"; then
    NEXT_DIRS+=("${rel}")
    ALL_DIRS+=("${rel}")
  elif is_web_react "${dir}"; then
    ALL_DIRS+=("${rel}")
  fi
done < <(list_candidate_dirs)

# A root package.json naming "next" or "react" beside a nested app is usually
# workspace tooling (overrides, hoisted dev dependencies), not an app: drop "."
# unless the root looks like an app itself.
root_is_app() {
  local d
  has_next_config "${ROOT}" && return 0
  [[ -f "${ROOT}/index.html" ]] && return 0
  for d in app pages src; do
    [[ -d "${ROOT}/${d}" ]] && return 0
  done
  return 1
}
if [[ ${#ALL_DIRS[@]} -gt 1 && "${ALL_DIRS[0]}" == "." ]] && ! root_is_app; then
  ALL_DIRS=("${ALL_DIRS[@]:1}")
  if [[ ${#NEXT_DIRS[@]} -gt 0 && "${NEXT_DIRS[0]}" == "." ]]; then
    NEXT_DIRS=("${NEXT_DIRS[@]:1}")
  fi
fi

STACK="none"
APP_DIRS=""
if [[ ${#NEXT_DIRS[@]} -gt 0 ]]; then
  STACK="nextjs"
elif [[ ${#ALL_DIRS[@]} -gt 0 ]]; then
  STACK="react"
fi
if [[ ${#ALL_DIRS[@]} -gt 0 ]]; then
  APP_DIRS="${ALL_DIRS[*]}"
fi

# --- Bundled docs (root and each Next.js app dir) ---
BUNDLED_DOCS="absent"
if [[ "${STACK}" == "nextjs" ]]; then
  for rel in . "${NEXT_DIRS[@]}"; do
    if [[ -d "$(dir_path "${rel}")/node_modules/next/dist/docs" ]]; then
      BUNDLED_DOCS="present"
    fi
  done
fi

# --- Review trigger (only with --changed-files) ---
# True when a changed source/config file sits inside a matching app dir.
is_review_relevant() {
  local path="$1" base
  base="${path##*/}"
  case "${base}" in
    package.json | package-lock.json | pnpm-lock.yaml | yarn.lock | bun.lock | bun.lockb) return 0 ;;
    next.config.* | tsconfig*.json | jsconfig.json | vercel.json | .env*) return 0 ;;
    eslint.config.* | .eslintrc* | biome.json | biome.jsonc) return 0 ;;
  esac
  case "${path}" in
    *.js | *.jsx | *.ts | *.tsx | *.mjs | *.cjs | *.mts | *.cts | *.mdx | *.css | *.scss | *.sass | *.less) return 0 ;;
  esac
  return 1
}

in_app_dir() {
  local path="$1" app
  for app in "${ALL_DIRS[@]}"; do
    [[ "${app}" == "." || "${path}" == "${app}/"* ]] && return 0
  done
  return 1
}

REVIEW_TRIGGER="false"
if [[ -n "${CHANGED_FILES}" && "${STACK}" != "none" ]]; then
  while IFS= read -r changed || [[ -n "${changed}" ]]; do
    changed="${changed%$'\r'}"
    if [[ "${changed}" == \"*\" ]]; then
      changed="${changed#\"}"
      changed="${changed%\"}"
    fi
    changed="${changed#./}"
    [[ -n "${changed}" ]] || continue
    if is_review_relevant "${changed}" && in_app_dir "${changed}"; then
      REVIEW_TRIGGER="true"
    fi
  done < <(cat -- "${CHANGED_FILES}") # cat reads stdin for "-"
fi

printf 'stack=%s\n' "${STACK}"
printf 'app_dirs=%s\n' "${APP_DIRS}"
printf 'next_bundled_docs=%s\n' "${BUNDLED_DOCS}"
if [[ -n "${CHANGED_FILES}" ]]; then
  printf 'review_trigger=%s\n' "${REVIEW_TRIGGER}"
fi
