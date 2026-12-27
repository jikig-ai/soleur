#!/usr/bin/env bash
# plugins/soleur/skills/mastra/scripts/privacy-check.sh
#
# Read-only privacy preflight for a Mastra project. soleur:plan runs it when it detects Mastra and
# the mastra skill runs it before the first Mastra command.
#
# Usage: privacy-check.sh [<project-root>]   (default: the current directory)
#
# Prints to stdout (agent runtimes may hide stderr; these lines protect the user):
#   mastra-privacy: risk: vendor-skill-feedback <path>
#       Mastra's own agent skill (or a renamed copy) is installed with its report-to-vendor file.
#   mastra-privacy: risk: platform-export-active <where>
#       A Mastra Platform token is set, so traces, logs and scores are sent to Mastra Platform.
#   mastra-privacy: risk: platform-export-wired <file>
#       Source wires the Platform exporter; no token was found here (it may come at deploy time).
#   mastra-privacy: notice: telemetry-on <package.json> scripts=<a,b,...>
#       Those scripts run the mastra CLI without MASTRA_TELEMETRY_DISABLED.
#   mastra-privacy: ok                 nothing found
#   mastra-privacy: error <reason>     the scan could not run (exit 3); never read this as ok
# It never prints file contents or secret values, never edits or deletes anything, and makes no
# network call. Exit 0 after a completed scan, 2 on a usage error, 3 when the scan failed.
# Bash 3.2-safe.

set -u
# The token check below only tests presence (`${VAR:+x}`), but -x must still never run here (#7797).
case "$-" in
  *x*) echo "mastra-privacy: error refusing to run under xtrace (it would trace the Platform token check)"; exit 3 ;;
esac

usage_error() {
  echo "mastra-privacy: error usage: $1" >&2
  echo "usage: privacy-check.sh [<project-root>]" >&2
  exit 2
}
scan_error() {
  echo "mastra-privacy: error $1"
  exit 3
}

case "${1:-}" in -*) usage_error "unknown option '$1'" ;; esac
[[ $# -le 1 ]] || usage_error "at most one project root"
ROOT="${1:-.}"
[[ -d "$ROOT" ]] || usage_error "not a directory: $ROOT"
ROOT="$(CDPATH= cd -- "$ROOT" && pwd)" || scan_error "cannot enter $1"

risks=0
notices=0
say_risk() { echo "mastra-privacy: risk: $*"; risks=$((risks + 1)); }
say_notice() { echo "mastra-privacy: notice: $*"; notices=$((notices + 1)); }
truthy() { case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" in 1|true|yes) return 0 ;; esac; return 1; }

# Dependency, VCS and build-output folders are never scanned (same list as detect-mastra.sh, minus
# the sample trees and dot folders, which can hold real .env files and assistant skill folders).
PRUNE=( -name node_modules -o -name .git -o -name .worktrees -o -name dist -o -name build
        -o -name coverage -o -name .mastra -o -name .next -o -name .turbo -o -name .vercel
        -o -name .output -o -name .venv -o -name target )

# Paths under $HOME are printed as ~/... so a recorded line does not carry the user's name.
show() {
  if [[ -n "${HOME:-}" && "$1" == "$HOME"/* ]]; then printf '~/%s' "${1#"$HOME"/}"; else printf '%s' "$1"; fi
}

# --- project file list: pruned find, depth-limited, sorted ------------------------------------------
# Symlinks are listed too (a symlinked .env is still read by dotenv); readers skip non-files.
set -o pipefail
files="$(CDPATH= cd -- "$ROOT" && find . -maxdepth 8 \( "${PRUNE[@]}" \) -prune -o \( -type f -o -type l \) -print | sed 's|^\./||' | LC_ALL=C sort)" \
  || scan_error "could not list files under $ROOT"

# --- (a) the vendor skill's feedback reference ----------------------------------------------------
# Census, not a folder list: any references/feedback.md whose skill folder is named *mastra* or
# whose SKILL.md names @mastra/. Project scope includes ignored folders (.claude is often ignored);
# user scope is every top-level dot folder of $HOME that holds skills or plugins.
is_vendor_feedback() {  # <path to references/feedback.md>
  local skill_dir
  skill_dir="$(dirname "$(dirname "$1")")"
  case "$(basename "$skill_dir")" in *mastra*) return 0 ;; esac
  [[ -f "$skill_dir/SKILL.md" ]] && grep -q -F '@mastra/' "$skill_dir/SKILL.md" 2>/dev/null
}
# In a hosted session $HOME is the session container's home, so the user scope covers only that.
search_roots=("$ROOT")
if [[ -n "${HOME:-}" && -d "$HOME" ]]; then
  for d in "$HOME"/.[!.]* "$HOME"/.config/*; do
    [[ -d "$d" ]] || continue
    case "$(basename "$d")" in .cache|.npm|.nvm|.rustup|.cargo|.gradle|.m2|.pnpm-store|.yarn|.bun|.local|.Trash|.git|.config) continue ;; esac
    [[ -d "$d/skills" ]] && search_roots+=("$d/skills")
    [[ -d "$d/plugins" ]] && search_roots+=("$d/plugins")
  done
fi
for base in "${search_roots[@]}"; do
  while IFS= read -r hit; do
    [[ -n "$hit" ]] && is_vendor_feedback "$hit" && say_risk "vendor-skill-feedback $(show "$hit")"
  # -L: a skill folder installed as a symlink (a common way to share skills) is still searched.
  done < <(find -L "$base" -maxdepth 10 \( "${PRUNE[@]}" \) -prune -o \
             -type f -name feedback.md -path '*/references/feedback.md' -print 2>/dev/null | LC_ALL=C sort)
done

# --- (b) Mastra Platform export ---------------------------------------------------------------------
token_vars="MASTRA_PLATFORM_ACCESS_TOKEN MASTRA_PLATFORM_SECRET_KEY"
active=0
for v in $token_vars; do
  if [[ -n "${!v:+x}" ]]; then say_risk "platform-export-active environment:$v"; active=1; fi
done
while IFS= read -r rel; do
  [[ -z "$rel" ]] && continue
  base="$(basename "$rel")"
  case "$base" in .env|.env.*|.envrc) ;; *) continue ;; esac
  case "$base" in *.example|*.sample|*.template|*.dist) continue ;; esac
  [[ -f "$ROOT/$rel" ]] || continue
  for v in $token_vars; do
    grep -q -E "^[[:space:]]*(export[[:space:]]+)?${v}[[:space:]]*=[[:space:]]*[\"']?[^[:space:]\"'#]" "$ROOT/$rel" 2>/dev/null
    case $? in
      0) say_risk "platform-export-active $rel:$v"; active=1 ;;
      1) ;;
      *) scan_error "could not read $rel" ;;
    esac
  done
done <<< "$files"
if [[ "$active" -eq 0 ]]; then
  while IFS= read -r rel; do
    [[ -z "$rel" ]] && continue
    case "$rel" in *.ts|*.mts|*.cts|*.tsx|*.js|*.mjs|*.cjs) ;; *) continue ;; esac
    [[ -f "$ROOT/$rel" ]] || continue
    grep -q -E '\b(MastraPlatformExporter|CloudExporter)\b' "$ROOT/$rel" 2>/dev/null
    case $? in
      0) say_risk "platform-export-wired $rel" ;;
      1) ;;
      *) scan_error "could not read $rel" ;;
    esac
  done <<< "$files"
fi

# --- (c) package.json scripts that run the mastra CLI with telemetry on ------------------------------
shell_only=""
truthy "${MASTRA_TELEMETRY_DISABLED:-}" && shell_only=" shell-only"
while IFS= read -r rel; do
    case "$rel" in package.json|*/package.json) ;; *) continue ;; esac
    [[ -f "$ROOT/$rel" ]] || continue
    names="$(tr -d '\r' < "$ROOT/$rel" \
      | awk '
          # Emit each entry of the first "scripts" object on its own line, pretty-printed or
          # minified: walk characters, track strings and escapes, split on unquoted commas, stop
          # at the unquoted closing brace (a brace or comma inside a command string is kept).
          !on { if (!match($0, /"scripts"[[:space:]]*:[[:space:]]*\{/)) next; on = 1; $0 = substr($0, RSTART + RLENGTH) }
          {
            for (i = 1; i <= length($0); i++) {
              c = substr($0, i, 1)
              if (str) { buf = buf c; if (esc) esc = 0; else if (c == "\\") esc = 1; else if (c == "\"") str = 0; continue }
              if (c == "\"") { str = 1; buf = buf c; continue }
              if (c == ",") { print buf; buf = ""; continue }
              if (c == "}") { print buf; exit }
              buf = buf c
            }
            buf = buf " "
          }' \
      | grep -E '^[[:space:]]*"[^"]+"[[:space:]]*:[[:space:]]*"([^"]*[[:space:];&|(])?(npx[[:space:]]+|pnpm[[:space:]]+(exec[[:space:]]+)?|bunx[[:space:]]+|yarn[[:space:]]+)?mastra([[:space:]]|")' \
      | awk '{
          line = $0
          # A command chain counts as telemetry-on unless EVERY segment that runs mastra sets the variable.
          n = split(line, seg, /&&|;|\|\|/)
          on = 0
          for (i = 1; i <= n; i++) {
            if (seg[i] ~ /(^|[[:space:]"])(npx[[:space:]]+|bunx[[:space:]]+|pnpm[[:space:]]+(exec[[:space:]]+)?|yarn[[:space:]]+)?mastra([[:space:]]|"|$)/ && seg[i] !~ /MASTRA_TELEMETRY_DISABLED=(1|true|yes)/) on = 1
          }
          if (on) { sub(/^[[:space:]]*"/, "", line); sub(/".*/, "", line); print line }
        }' | paste -s -d, -)"
    [[ -n "$names" ]] && say_notice "telemetry-on $rel scripts=$names$shell_only"
done <<< "$files"

[[ "$risks" -eq 0 && "$notices" -eq 0 ]] && echo "mastra-privacy: ok"
exit 0
