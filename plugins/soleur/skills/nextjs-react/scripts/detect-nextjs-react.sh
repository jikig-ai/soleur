#!/usr/bin/env bash
# detect-nextjs-react.sh -- report whether a project uses Next.js or React.
#
# Usage: detect-nextjs-react.sh [project-dir] [--changed-files <file>|-]
#        (project-dir defaults to the current directory)
#
# Prints these key=value lines on stdout and exits 0:
#   stack=nextjs|react|none
#   app_dirs=<matching dirs relative to project-dir, space-separated; "." is the root>
#   next_agent_rules=present|absent    a Next.js-managed block in an AGENTS.md
#   next_bundled_docs=present|absent   node_modules/next/dist/docs (Next.js 16.2+)
#   review_trigger=true|false          only with --changed-files (see below)
# Exits 2 with one stderr line on bad usage, a missing directory or a missing list.
#
# --changed-files reads changed paths (one per line, relative to project-dir; "-"
# reads stdin). review_trigger=true when stack is nextjs or react AND some changed
# path is a source file (.js .jsx .ts .tsx .mjs .cjs .mts .cts .css .scss), a
# package.json or a next.config.* that sits inside one of app_dirs ("." = anywhere).
#
# Detection reads files only: no network, no package manager, no jq.
#   Next.js: a package.json declaring "next" with a string value, OR one of the
#            config files Next.js loads (next.config.js|mjs|ts|mts), in the
#            project dir or up to two levels below it (apps/web, packages/site).
#   React:   a package.json declaring "react" with a string value.
# node_modules and dot directories are never searched. Next.js wins over React.
# Known limit: a "next"/"react" key outside the dependency objects (for example a
# script named "next") also matches; the key must be the exact quoted name, so
# "next-auth", "@next/font" and "react-dom" never match.

set -euo pipefail

# --- Arguments ---
usage() {
  echo "usage: detect-nextjs-react.sh [project-dir] [--changed-files <file>|-]" >&2
  exit 2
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
  exit 2
fi
if [[ ! -d "${ROOT}" ]]; then
  echo "detect-nextjs-react: not a directory: ${ROOT}" >&2
  exit 2
fi
ROOT="${ROOT%/}"
[[ -n "${ROOT}" ]] || ROOT="/"

readonly NEXT_CONFIG_EXTS="js mjs ts mts"
readonly RULES_MARKER="<!-- BEGIN:nextjs-agent-rules -->"
readonly LEGACY_RULES_MARKER="<!-- NEXT-AGENTS-MD-START -->"

# --- Helpers ---
# Prints the candidate directories relative to ROOT: ".", then depth 1 and 2,
# skipping node_modules and dot directories, sorted for stable output.
list_candidate_dirs() {
  local path rel
  printf '%s\n' "."
  while IFS= read -r path; do
    rel="${path#"${ROOT}"/}"
    printf '%s\n' "${rel}"
  done < <(find "${ROOT}" -mindepth 1 -maxdepth 2 \
    \( -name node_modules -o -name '.*' \) -prune -o -type d -print 2>/dev/null | LC_ALL=C sort)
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
declares_dep() {
  local dir="$1" name="$2"
  [[ -f "${dir}/package.json" ]] || return 1
  grep -Eq "\"${name}\"[[:space:]]*:[[:space:]]*\"" "${dir}/package.json"
}

has_next_config() {
  local dir="$1" ext
  for ext in ${NEXT_CONFIG_EXTS}; do
    [[ -f "${dir}/next.config.${ext}" ]] && return 0
  done
  return 1
}

# --- Detection ---
NEXT_DIRS=()
REACT_DIRS=()
while IFS= read -r rel; do
  dir="$(dir_path "${rel}")"
  if declares_dep "${dir}" next || has_next_config "${dir}"; then
    NEXT_DIRS+=("${rel}")
  elif declares_dep "${dir}" react; then
    REACT_DIRS+=("${rel}")
  fi
done < <(list_candidate_dirs)

STACK="none"
APP_DIRS=""
if [[ ${#NEXT_DIRS[@]} -gt 0 ]]; then
  STACK="nextjs"
  APP_DIRS="${NEXT_DIRS[*]}"
elif [[ ${#REACT_DIRS[@]} -gt 0 ]]; then
  STACK="react"
  APP_DIRS="${REACT_DIRS[*]}"
fi

# --- Next.js-managed agent rules and bundled docs (root and each Next.js app dir) ---
AGENT_RULES="absent"
BUNDLED_DOCS="absent"
if [[ "${STACK}" == "nextjs" ]]; then
  for rel in . "${NEXT_DIRS[@]}"; do
    dir="$(dir_path "${rel}")"
    if [[ -f "${dir}/AGENTS.md" ]] \
      && grep -Fq -e "${RULES_MARKER}" -e "${LEGACY_RULES_MARKER}" "${dir}/AGENTS.md"; then
      AGENT_RULES="present"
    fi
    if [[ -d "${dir}/node_modules/next/dist/docs" ]]; then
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
    package.json | next.config.*) return 0 ;;
  esac
  case "${path}" in
    *.js | *.jsx | *.ts | *.tsx | *.mjs | *.cjs | *.mts | *.cts | *.css | *.scss) return 0 ;;
  esac
  return 1
}

in_app_dir() {
  local path="$1" app
  for app in "${MATCH_DIRS[@]}"; do
    [[ "${app}" == "." || "${path}" == "${app}/"* ]] && return 0
  done
  return 1
}

REVIEW_TRIGGER="false"
if [[ -n "${CHANGED_FILES}" && "${STACK}" != "none" ]]; then
  if [[ "${STACK}" == "nextjs" ]]; then
    MATCH_DIRS=("${NEXT_DIRS[@]}")
  else
    MATCH_DIRS=("${REACT_DIRS[@]}")
  fi
  while IFS= read -r changed || [[ -n "${changed}" ]]; do
    changed="${changed#./}"
    [[ -n "${changed}" ]] || continue
    if is_review_relevant "${changed}" && in_app_dir "${changed}"; then
      REVIEW_TRIGGER="true"
    fi
  done < <(if [[ "${CHANGED_FILES}" == "-" ]]; then cat; else cat -- "${CHANGED_FILES}"; fi)
fi

printf 'stack=%s\n' "${STACK}"
printf 'app_dirs=%s\n' "${APP_DIRS}"
printf 'next_agent_rules=%s\n' "${AGENT_RULES}"
printf 'next_bundled_docs=%s\n' "${BUNDLED_DOCS}"
if [[ -n "${CHANGED_FILES}" ]]; then
  printf 'review_trigger=%s\n' "${REVIEW_TRIGGER}"
fi
