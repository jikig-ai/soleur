#!/usr/bin/env bash
# kb-semantic-recall.sh — passive phase-boundary & explicit CLI wrapper for Stage 2 kb-semantic
# (CTO T2, T5, T6).
#
# Shipped in hosted _plugin-vendored/ via `!_plugin-vendored/**/*.sh` while `*.mjs` is stripped
# by `apps/web-platform/.dockerignore`. Default passive mode short-circuits cleanly (exit 0,
# empty stdout/stderr, zero .soleur/ created) on hosted ENOENT, missing/unsupported Node, or
# unconfigured workstations, passes --no-embed-sync unconditionally under a 15s watchdog, and
# fails loud on every security/integrity/corruption/unknown fault.
#
# Usage:
#   bash kb-semantic-recall.sh [--explicit | --download-weights | --index]
#                              [--plugin-root <dir>] [--workspace <dir>] [--model-dir <dir>]
#                              [--scope <learnings|adrs|specs|all>] [--limit <1..50>]
#                              [-- <query...>]

set -euo pipefail

MODE="passive"
PLUGIN_ROOT=""
WORKSPACE="$PWD"
MODEL_DIR_FLAG=""
SCOPE="all"
LIMIT="5"
LIMIT_SET=0
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --explicit)
      MODE="explicit"
      shift
      ;;
    --download-weights)
      MODE="download-weights"
      shift
      ;;
    --index)
      MODE="index"
      shift
      ;;
    --plugin-root)
      [[ $# -ge 2 && -n "${2:-}" ]] || { printf 'kb-semantic-recall: missing value for --plugin-root\n' >&2; exit 2; }
      PLUGIN_ROOT="$2"
      shift 2
      ;;
    --plugin-root=*)
      PLUGIN_ROOT="${1#--plugin-root=}"
      [[ -n "$PLUGIN_ROOT" ]] || { printf 'kb-semantic-recall: missing value for --plugin-root\n' >&2; exit 2; }
      shift
      ;;
    --workspace)
      [[ $# -ge 2 && -n "${2:-}" ]] || { printf 'kb-semantic-recall: missing value for --workspace\n' >&2; exit 2; }
      WORKSPACE="$2"
      shift 2
      ;;
    --workspace=*)
      WORKSPACE="${1#--workspace=}"
      [[ -n "$WORKSPACE" ]] || { printf 'kb-semantic-recall: missing value for --workspace\n' >&2; exit 2; }
      shift
      ;;
    --model-dir)
      [[ $# -ge 2 && -n "${2:-}" ]] || { printf 'kb-semantic-recall: missing value for --model-dir\n' >&2; exit 2; }
      MODEL_DIR_FLAG="$2"
      shift 2
      ;;
    --model-dir=*)
      MODEL_DIR_FLAG="${1#--model-dir=}"
      [[ -n "$MODEL_DIR_FLAG" ]] || { printf 'kb-semantic-recall: missing value for --model-dir\n' >&2; exit 2; }
      shift
      ;;
    --scope)
      [[ $# -ge 2 && -n "${2:-}" ]] || { printf 'kb-semantic-recall: missing value for --scope\n' >&2; exit 2; }
      SCOPE="$2"
      shift 2
      ;;
    --scope=*)
      SCOPE="${1#--scope=}"
      shift
      ;;
    --limit)
      [[ $# -ge 2 && -n "${2:-}" ]] || { printf 'kb-semantic-recall: missing value for --limit\n' >&2; exit 2; }
      LIMIT="$2"
      LIMIT_SET=1
      shift 2
      ;;
    --limit=*)
      LIMIT="${1#--limit=}"
      LIMIT_SET=1
      shift
      ;;
    -h|--help)
      printf 'Usage: kb-semantic-recall.sh [--explicit | --download-weights | --index] [--scope learnings|adrs|specs|all] [--limit 1..50] [-- <query...>]\n'
      exit 0
      ;;
    --)
      shift
      while [[ $# -gt 0 ]]; do
        POSITIONAL+=("$1")
        shift
      done
      ;;
    --*)
      printf 'kb-semantic-recall: unknown flag\n' >&2
      exit 2
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

if [[ "$MODE" == "explicit" && "$LIMIT_SET" -eq 0 ]]; then
  LIMIT="10"
fi

case "$SCOPE" in
  learnings|adrs|specs|all) ;;
  *)
    printf 'kb-semantic-recall: invalid --scope (expected learnings|adrs|specs|all)\n' >&2
    exit 2
    ;;
esac

case "$LIMIT" in
  ''|*[!0-9]*)
    printf 'kb-semantic-recall: invalid --limit (expected integer 1..50)\n' >&2
    exit 2
    ;;
esac
LIMIT=$((10#$LIMIT))
if (( LIMIT < 1 || LIMIT > 50 )); then
  printf 'kb-semantic-recall: --limit out of range (expected 1..50)\n' >&2
  exit 2
fi

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

# Pure-bash 0-fork helper returning via REPLY (bash 3.2-compatible).
strip_trailing_slashes() {
  local p="$1"
  while [[ "$p" == */ && "$p" != "/" ]]; do
    p="${p%/}"
  done
  REPLY="$p"
}

# Derive PLUGIN_ROOT lazily with 0 forks when invoked via an absolute path without /./ or /../.
if [[ -z "$PLUGIN_ROOT" ]]; then
  _src="${BASH_SOURCE[0]}"
  case "$_src" in
    /*)
      _dir="${_src%/*}"
      case "$_dir" in
        */./*|*/../*|*/.|*/..|*//*)
          PLUGIN_ROOT="$(cd "$_dir/../../.." && pwd)"
          ;;
        /*/*/*/*)
          PLUGIN_ROOT="${_dir%/*/*/*}"
          ;;
        *)
          PLUGIN_ROOT="$(cd "$_dir/../../.." && pwd)"
          ;;
      esac
      ;;
    *)
      _dir="$(cd "$(dirname "$_src")" && pwd)"
      PLUGIN_ROOT="$(cd "$_dir/../../.." && pwd)"
      ;;
  esac
fi

# Opt-in debug trace (0 forks when unset; uses EPOCHREALTIME on bash 5+ for ms precision).
now_ms_pure() {
  if [[ -n "${EPOCHREALTIME:-}" ]]; then
    local t="${EPOCHREALTIME/[.,]/}"
    REPLY=$((10#${t:0:13}))
  else
    REPLY="$(date +%s)000"
  fi
}

DEBUG_ENABLED=0
DEBUG_START_MS=0
if [[ "${SOLEUR_KB_SEMANTIC_DEBUG:-}" == "1" ]]; then
  DEBUG_ENABLED=1
  now_ms_pure; DEBUG_START_MS="$REPLY"
fi

DEPS_TIER="unchecked"
MODEL_DIR_SOURCE="unchecked"
NODE_VER_TRACE="unchecked"

emit_debug() {
  local reason="$1"
  if [[ "$DEBUG_ENABLED" -eq 1 ]]; then
    local now_ms elapsed_ms
    now_ms_pure; now_ms="$REPLY"
    elapsed_ms=$(( now_ms - DEBUG_START_MS ))
    if (( elapsed_ms < 0 )); then elapsed_ms=0; fi
    printf 'kb-semantic-debug: mode=%s deps_tier=%s model_dir_source=%s node_version=%s reason=%s elapsed_ms=%s\n' \
      "$MODE" "$DEPS_TIER" "$MODEL_DIR_SOURCE" "$NODE_VER_TRACE" "$reason" "$elapsed_ms" >&2
  fi
}

strip_trailing_slashes "$PLUGIN_ROOT"; PLUGIN_ROOT="$REPLY"
strip_trailing_slashes "$WORKSPACE"; WORKSPACE="$REPLY"
CLI_PATH="$PLUGIN_ROOT/lib/kb-semantic-cli.mjs"
LIB_DIR="$PLUGIN_ROOT/lib/kb-semantic"
HYDRATE_SCRIPT="$PLUGIN_ROOT/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh"
RECALL_SCRIPT="$PLUGIN_ROOT/skills/kb-search/scripts/kb-semantic-recall.sh"
DEFAULT_MODEL_SUBDIR="Xenova/all-MiniLM-L6-v2"

QUERY=""
if [[ "${#POSITIONAL[@]}" -gt 0 ]]; then
  QUERY="${POSITIONAL[*]}"
fi
# Trim leading/trailing whitespace in pure bash.
QUERY_TRIMMED="$QUERY"
QUERY_TRIMMED="${QUERY_TRIMMED#"${QUERY_TRIMMED%%[![:space:]]*}"}"
QUERY_TRIMMED="${QUERY_TRIMMED%"${QUERY_TRIMMED##*[![:space:]]}"}"

# Resolve timeout seam (default 15s = 3x store.mjs busy_timeout=5000, bounded 1..120, base-10).
WATCHDOG_SECS="${SOLEUR_KB_SEMANTIC_TIMEOUT_SECS:-15}"
case "$WATCHDOG_SECS" in
  ''|*[!0-9]*) WATCHDOG_SECS=15 ;;
esac
WATCHDOG_SECS=$((10#$WATCHDOG_SECS))
if (( WATCHDOG_SECS < 1 || WATCHDOG_SECS > 120 )); then
  WATCHDOG_SECS=15
fi

# Resolve INSTALL_DIR for hydrated deps (pure bash, 0 forks; ignore non-absolute XDG/HOME).
INSTALL_DIR=""
INSTALL_DIR_EXPLICIT=0
if [[ -n "${SOLEUR_KB_SEMANTIC_INSTALL_DIR:-}" ]]; then
  strip_trailing_slashes "$SOLEUR_KB_SEMANTIC_INSTALL_DIR"; INSTALL_DIR="$REPLY"
  INSTALL_DIR_EXPLICIT=1
elif [[ "${XDG_DATA_HOME:-}" == /* ]]; then
  strip_trailing_slashes "$XDG_DATA_HOME"
  INSTALL_DIR="$REPLY/soleur-kb-semantic"
elif [[ "${HOME:-}" == /* ]]; then
  strip_trailing_slashes "$HOME"
  INSTALL_DIR="$REPLY/.local/share/soleur-kb-semantic"
fi

# Fail loud immediately if hydrated install dir or any checked dependency component is a symlink.
if [[ -n "$INSTALL_DIR" ]]; then
  if [[ -L "$INSTALL_DIR" \
    || -L "$INSTALL_DIR/node_modules" \
    || -L "$INSTALL_DIR/.soleur-package-lock.sha256" \
    || -L "$INSTALL_DIR/node_modules/@huggingface" \
    || -L "$INSTALL_DIR/node_modules/@huggingface/transformers" \
    || -L "$INSTALL_DIR/node_modules/@huggingface/transformers/package.json" ]]; then
    printf 'kb-semantic-recall: E_SYMLINK_REFUSED: symbolic link refused in hydrated deps directory\n' >&2
    exit 1
  fi
fi

# Non-shadowing --model-dir precedence (pure bash, 0 forks; empty XDG models dir does not shadow system weights).
MODEL_ARGS=()
EFF_MODEL_DIR=""
XDG_MODELS=""
if [[ "${XDG_DATA_HOME:-}" == /* ]]; then
  strip_trailing_slashes "$XDG_DATA_HOME"
  XDG_MODELS="$REPLY/soleur-kb-semantic/models"
elif [[ "${HOME:-}" == /* ]]; then
  strip_trailing_slashes "$HOME"
  XDG_MODELS="$REPLY/.local/share/soleur-kb-semantic/models"
fi

if [[ -n "$MODEL_DIR_FLAG" ]]; then
  strip_trailing_slashes "$MODEL_DIR_FLAG"; EFF_MODEL_DIR="$REPLY"
  MODEL_ARGS=("--model-dir" "$EFF_MODEL_DIR")
  MODEL_DIR_SOURCE="flag"
elif [[ -n "${SOLEUR_KB_SEMANTIC_MODEL_DIR:-}" ]]; then
  strip_trailing_slashes "$SOLEUR_KB_SEMANTIC_MODEL_DIR"; EFF_MODEL_DIR="$REPLY"
  MODEL_ARGS=("--model-dir" "$EFF_MODEL_DIR")
  MODEL_DIR_SOURCE="env"
elif [[ -n "$XDG_MODELS" && ( -L "$XDG_MODELS" || -L "$XDG_MODELS/Xenova" || -L "$XDG_MODELS/$DEFAULT_MODEL_SUBDIR" || -d "$XDG_MODELS/$DEFAULT_MODEL_SUBDIR" ) ]]; then
  EFF_MODEL_DIR="$XDG_MODELS"
  MODEL_ARGS=("--model-dir" "$EFF_MODEL_DIR")
  MODEL_DIR_SOURCE="xdg"
elif [[ -n "${SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR:-}" ]]; then
  strip_trailing_slashes "$SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR"; EFF_MODEL_DIR="$REPLY"
  MODEL_ARGS=("--model-dir" "$EFF_MODEL_DIR")
  MODEL_DIR_SOURCE="system_seam"
else
  EFF_MODEL_DIR="/usr/local/share/soleur/models"
  MODEL_ARGS=()
  MODEL_DIR_SOURCE="system"
fi

assert_model_dir_not_symlink() {
  if [[ -L "$EFF_MODEL_DIR" || -L "$EFF_MODEL_DIR/Xenova" || -L "$EFF_MODEL_DIR/$DEFAULT_MODEL_SUBDIR" ]]; then
    printf 'kb-semantic-recall: E_SYMLINK_REFUSED: symbolic link refused in model directory\n' >&2
    exit 1
  fi
}

check_node_version() {
  if ! command -v node >/dev/null 2>&1; then
    NODE_VER_TRACE="missing"
    return 1
  fi
  local ver major minor rest
  ver="$(node --version 2>/dev/null || true)"
  ver="${ver#v}"
  NODE_VER_TRACE="${ver:-unknown}"
  major="${ver%%.*}"
  rest="${ver#*.}"
  minor="${rest%%.*}"
  case "$major" in ''|*[!0-9]*) return 1 ;; esac
  case "$minor" in ''|*[!0-9]*) return 1 ;; esac
  major=$((10#$major))
  minor=$((10#$minor))
  if (( major > 22 )) || (( major == 22 && minor >= 13 )); then
    return 0
  fi
  return 1
}

require_cli_and_node() {
  if [[ -L "$CLI_PATH" ]]; then
    printf 'kb-semantic-recall: E_SYMLINK_REFUSED: symbolic link refused at CLI path\n' >&2
    exit 1
  fi
  if [[ ! -f "$CLI_PATH" ]]; then
    printf 'kb-semantic-recall: E_CLI_UNAVAILABLE: kb-semantic-cli.mjs not found in plugin root\n' >&2
    exit 1
  fi
  if ! check_node_version; then
    printf 'kb-semantic-recall: E_NODE_UNSUPPORTED: Node.js >= 22.13 is required\n' >&2
    exit 1
  fi
}

lock_sha() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum -- "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 -- "$1" | awk '{print $1}'
  else
    return 1
  fi
}

DEPS_ARGS=()
resolve_deps_tier() {
  DEPS_ARGS=()
  DEPS_TIER="missing"
  local lock_file="$LIB_DIR/package-lock.json"
  local in_repo_nm="$LIB_DIR/node_modules"
  local in_repo_pkg="$in_repo_nm/@huggingface/transformers/package.json"

  if [[ -L "$lock_file" ]]; then
    printf 'kb-semantic-recall: E_SYMLINK_REFUSED: symbolic link refused at package-lock.json\n' >&2
    exit 1
  fi

  if [[ "$INSTALL_DIR_EXPLICIT" -eq 0 ]]; then
    if [[ -L "$in_repo_nm" \
      || -L "$in_repo_nm/@huggingface" \
      || -L "$in_repo_nm/@huggingface/transformers" \
      || -L "$in_repo_pkg" ]]; then
      printf 'kb-semantic-recall: E_SYMLINK_REFUSED: symbolic link refused in plugin node_modules\n' >&2
      exit 1
    fi
    if [[ -f "$in_repo_pkg" ]]; then
      DEPS_TIER="in_repo"
      return 0
    fi
  fi

  if [[ -n "$INSTALL_DIR" && -f "$lock_file" && -f "$INSTALL_DIR/.soleur-package-lock.sha256" && -f "$INSTALL_DIR/node_modules/@huggingface/transformers/package.json" ]]; then
    local want_sha have_sha
    want_sha="$(lock_sha "$lock_file" 2>/dev/null || true)"
    have_sha="$(cat "$INSTALL_DIR/.soleur-package-lock.sha256" 2>/dev/null || true)"
    if [[ -n "$want_sha" && "$want_sha" == "$have_sha" ]]; then
      if [[ "$INSTALL_DIR_EXPLICIT" -eq 1 ]]; then
        DEPS_TIER="hydrated_override"
      else
        DEPS_TIER="hydrated_xdg"
      fi
      DEPS_ARGS=("--deps-dir" "$INSTALL_DIR")
      return 0
    fi
  fi
  return 0
}

run_with_watchdog() {
  local secs="$1"
  shift
  local start_s="$SECONDS"
  local rc=0
  if command -v timeout >/dev/null 2>&1; then
    timeout -k 2 -- "$secs" "$@" || rc=$?
    if [[ "$rc" -eq 137 ]] && (( SECONDS - start_s >= secs )); then
      return 124
    fi
    return "$rc"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout -k 2 -- "$secs" "$@" || rc=$?
    if [[ "$rc" -eq 137 ]] && (( SECONDS - start_s >= secs )); then
      return 124
    fi
    return "$rc"
  elif [[ -x /usr/bin/perl ]]; then
    /usr/bin/perl -MPOSIX=:sys_wait_h -e '
      my $secs = shift @ARGV;
      my $pid = fork();
      exit 125 unless defined $pid;
      if ($pid == 0) {
        setpgrp(0, 0);
        exec { $ARGV[0] } @ARGV;
        exit 127;
      }
      my $reap_group = sub {
        kill "TERM", -$pid;
        kill "TERM", $pid;
        for (1..10) {
          return 1 if waitpid($pid, WNOHANG) > 0;
          select(undef, undef, undef, 0.02);
        }
        kill "KILL", -$pid;
        kill "KILL", $pid;
        return 0;
      };
      my $timed_out = 0;
      local $SIG{ALRM} = sub {
        $timed_out = 1;
        $reap_group->();
      };
      for my $pair (["INT", 2], ["TERM", 15], ["HUP", 1]) {
        my ($sig, $num) = @$pair;
        $SIG{$sig} = sub {
          alarm(0);
          $reap_group->();
          1 while waitpid($pid, 0) < 0 && $!{EINTR};
          exit(128 + $num);
        };
      }
      alarm($secs);
      my $st = 0;
      while (1) {
        my $r = waitpid($pid, 0);
        if ($r > 0) { $st = $?; last; }
        last unless $!{EINTR};
      }
      alarm(0);
      exit 124 if $timed_out;
      exit(($st & 127) ? 128 + ($st & 127) : ($st >> 8));
    ' -- "$secs" "$@"
    return $?
  else
    "$@"
    return $?
  fi
}

SCRATCH_DIR=""
# shellcheck disable=SC2329
cleanup_scratch() {
  if [[ -n "${SCRATCH_DIR:-}" && -d "$SCRATCH_DIR" && ! -L "$SCRATCH_DIR" ]]; then
    assert_fixture_dir "$SCRATCH_DIR"
    rm -rf -- "$SCRATCH_DIR" 2>/dev/null || true
  fi
  return 0
}
trap cleanup_scratch EXIT
trap 'cleanup_scratch; trap - INT; kill -INT $$' INT
trap 'cleanup_scratch; trap - TERM; kill -TERM $$' TERM
trap 'cleanup_scratch; trap - HUP; kill -HUP $$' HUP

make_scratch_dir() {
  SCRATCH_DIR="$(mktemp -d -t kb-semantic-recall.XXXXXXXX)" || return 1
  assert_fixture_dir "$SCRATCH_DIR"
}

print_remediation() {
  printf 'kb-semantic: setup steps:\n'
  printf '  1. bash "%s"\n' "$HYDRATE_SCRIPT"
  printf '  2. bash "%s" --download-weights\n' "$RECALL_SCRIPT"
  printf '  3. bash "%s" --index --workspace "%s"\n' "$RECALL_SCRIPT" "$WORKSPACE"
}

# ── Explicit --download-weights pass-through ──
if [[ "$MODE" == "download-weights" ]]; then
  require_cli_and_node
  DL_MODEL_DIR=""
  if [[ -n "$MODEL_DIR_FLAG" ]]; then
    strip_trailing_slashes "$MODEL_DIR_FLAG"; DL_MODEL_DIR="$REPLY"
  elif [[ -n "${SOLEUR_KB_SEMANTIC_MODEL_DIR:-}" ]]; then
    strip_trailing_slashes "$SOLEUR_KB_SEMANTIC_MODEL_DIR"; DL_MODEL_DIR="$REPLY"
  elif [[ -n "$XDG_MODELS" ]]; then
    DL_MODEL_DIR="$XDG_MODELS"
  else
    printf 'kb-semantic-recall: pass --model-dir <dir> or set SOLEUR_KB_SEMANTIC_MODEL_DIR / XDG_DATA_HOME / HOME\n' >&2
    exit 2
  fi
  exec node --no-warnings=ExperimentalWarning "$CLI_PATH" download-weights --model-dir "$DL_MODEL_DIR"
fi

# ── Explicit --index pass-through ──
if [[ "$MODE" == "index" ]]; then
  require_cli_and_node
  assert_model_dir_not_symlink
  resolve_deps_tier
  if [[ "$DEPS_TIER" == "missing" || ! -d "$EFF_MODEL_DIR/$DEFAULT_MODEL_SUBDIR" ]]; then
    printf 'kb-semantic-recall: semantic runtime dependencies or model weights are missing\n' >&2
    print_remediation >&2
    exit 1
  fi
  exec node --no-warnings=ExperimentalWarning "$CLI_PATH" index --strict-semantic \
    --workspace "$WORKSPACE" --scope "$SCOPE" \
    "${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"}" "${DEPS_ARGS[@]+"${DEPS_ARGS[@]}"}"
fi

# ── Explicit --explicit query mode ──
if [[ "$MODE" == "explicit" ]]; then
  if [[ -z "$QUERY_TRIMMED" ]]; then
    printf 'kb-semantic-recall: query must not be empty\n' >&2
    exit 2
  fi
  if [[ -L "$CLI_PATH" ]]; then
    printf 'kb-semantic-recall: E_SYMLINK_REFUSED: symbolic link refused at CLI path\n' >&2
    exit 1
  fi
  if [[ ! -f "$CLI_PATH" ]]; then
    emit_debug "explicit_cli_enoent"
    printf 'kb-semantic: WARN — semantic index unavailable (ENOENT) — falling back to lexical search\n'
    exit 0
  fi
  if ! check_node_version; then
    emit_debug "explicit_node_unsupported"
    printf 'kb-semantic: WARN — semantic index unavailable (E_NODE_UNSUPPORTED: Node >= 22.13 required) — falling back to lexical search\n'
    exit 0
  fi

  resolve_deps_tier
  make_scratch_dir || exit 1
  # When DEPS_TIER is missing, pass a guaranteed-absent --deps-dir so explicit
  # SOLEUR_KB_SEMANTIC_INSTALL_DIR overrides never silently fall back to in-repo node_modules.
  if [[ "$DEPS_TIER" == "missing" ]]; then
    DEPS_ARGS=("--deps-dir" "$SCRATCH_DIR/missing-deps")
  fi

  out_file="$SCRATCH_DIR/out.txt"
  cli_rc=0
  # Leave stderr unredirected so cold-build warm-up progress notices stream immediately.
  node --no-warnings=ExperimentalWarning "$CLI_PATH" query \
    --workspace "$WORKSPACE" --scope "$SCOPE" --limit "$LIMIT" \
    "${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"}" "${DEPS_ARGS[@]+"${DEPS_ARGS[@]}"}" \
    -- "$QUERY_TRIMMED" >"$out_file" || cli_rc=$?

  if [[ "$cli_rc" -ne 0 ]]; then
    emit_debug "explicit_cli_error"
    exit "$cli_rc"
  fi

  # Single-pass awk: deduplicate WARN lines and inject one ordered remediation block when degraded on missing deps/weights.
  KB_REM="$(print_remediation)" awk '
    /^kb-semantic: WARN/ {
      if ($0 ~ /\((E_OFFLINE_MODEL_MISSING|ERR_MODULE_NOT_FOUND)\)/) need_rem = 1
      if (!seen[$0]++) print
      next
    }
    { body[++n] = $0 }
    END {
      if (need_rem) printf "%s\n", ENVIRON["KB_REM"]
      for (i = 1; i <= n; i++) print body[i]
    }
  ' "$out_file"
  emit_debug "explicit_ok"
  exit 0
fi

# ── Default passive mode (0-fork short-circuit order, CTO T6) ──
# 1. Empty query -> exit 0 (0 forks).
if [[ -z "$QUERY_TRIMMED" ]]; then
  emit_debug "empty_query"
  exit 0
fi

# 2. Missing CLI -> exit 0 (0 forks, hosted Concierge ENOENT). Symlink CLI -> fail loud.
if [[ -L "$CLI_PATH" ]]; then
  printf 'kb-semantic-recall: E_SYMLINK_REFUSED: symbolic link refused at CLI path\n' >&2
  exit 1
fi
if [[ ! -f "$CLI_PATH" ]]; then
  emit_debug "cli_enoent"
  exit 0
fi

# 3. Symlink fail-loud on knowledge-base or .soleur; absent KB or unwritable workspace -> exit 0 (0 forks).
if [[ -L "$WORKSPACE/knowledge-base" || -L "$WORKSPACE/.soleur" ]]; then
  printf 'kb-semantic-recall: E_SYMLINK_REFUSED: symbolic link refused in workspace\n' >&2
  exit 1
fi
if [[ ! -d "$WORKSPACE/knowledge-base" || ! -w "$WORKSPACE" ]]; then
  emit_debug "no_kb_or_ro"
  exit 0
fi
if [[ -e "$WORKSPACE/.soleur" && ! -w "$WORKSPACE/.soleur" ]]; then
  emit_debug "soleur_ro"
  exit 0
fi

# 4. Pure-bash EFF_MODEL_DIR check (-L BEFORE -e/-d so dangling symlinks never bypass).
assert_model_dir_not_symlink
if [[ ! -d "$EFF_MODEL_DIR/$DEFAULT_MODEL_SUBDIR" ]]; then
  emit_debug "weights_missing"
  exit 0
fi

# 5. Node >= 22.13 check (pure bash parameter expansion).
if ! check_node_version; then
  emit_debug "node_unsupported"
  exit 0
fi

# 6. Resolve deps tier. If weights exist without valid deps, run verify-weights under watchdog
#    (zero .soleur/ created) so tampered weights/symlinks still fail loud.
resolve_deps_tier
make_scratch_dir || exit 1
out_file="$SCRATCH_DIR/out.txt"
err_file="$SCRATCH_DIR/err.txt"

if [[ "$DEPS_TIER" == "missing" ]]; then
  vw_rc=0
  run_with_watchdog "$WATCHDOG_SECS" \
    node --no-warnings=ExperimentalWarning "$CLI_PATH" verify-weights \
    "${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"}" >"$out_file" 2>"$err_file" || vw_rc=$?
  if [[ "$vw_rc" -eq 0 ]]; then
    emit_debug "deps_missing_weights_ok"
    exit 0
  fi
  if [[ "$vw_rc" -eq 124 || "$vw_rc" -eq 142 ]]; then
    emit_debug "verify_timeout"
    exit 0
  fi
  if grep -qE '^kb-semantic-cli: E_OFFLINE_MODEL_MISSING:' "$err_file" \
    && ! grep -qE '(E_WEIGHT_SHA256_MISMATCH|E_SYMLINK_REFUSED|E_UNEXPECTED_MODEL_FILE|E_NOT_REGULAR_FILE|E_INVALID_MODEL_DIR|E_INTERNAL)' "$err_file"; then
    emit_debug "verify_weights_missing"
    exit 0
  fi
  emit_debug "verify_weights_fail_loud"
  cat "$err_file" >&2
  exit "$vw_rc"
fi

# 7. Weights + deps exist -> run query --no-embed-sync under portable 15s watchdog.
q_rc=0
run_with_watchdog "$WATCHDOG_SECS" \
  node --no-warnings=ExperimentalWarning "$CLI_PATH" query --no-embed-sync \
  --workspace "$WORKSPACE" --scope "$SCOPE" --limit "$LIMIT" \
  "${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"}" "${DEPS_ARGS[@]+"${DEPS_ARGS[@]}"}" \
  -- "$QUERY_TRIMMED" >"$out_file" 2>"$err_file" || q_rc=$?

if [[ "$q_rc" -eq 0 ]]; then
  awk -F '\t' '/^kb-semantic: WARN/ { next } /^skipped \(/ { next } NF >= 3 && $2 ~ /^[0-9]+(\.[0-9]+)?$/ { printf "%s\t%s\n", $1, $3 }' "$out_file"
  emit_debug "passive_ok"
  exit 0
fi

# Closed passive degradable allowlist: timeout (124|142) or anchored CLI allowlisted error codes ONLY.
if [[ "$q_rc" -eq 124 || "$q_rc" -eq 142 ]]; then
  emit_debug "passive_timeout"
  exit 0
fi

if grep -qE '^kb-semantic-cli: (E_OFFLINE_MODEL_MISSING|ERR_MODULE_NOT_FOUND|E_SQLITE_BUSY|E_READONLY_WORKSPACE):' "$err_file" \
  && ! grep -qE '(E_WEIGHT_SHA256_MISMATCH|E_SYMLINK_REFUSED|E_UNEXPECTED_MODEL_FILE|E_NOT_REGULAR_FILE|E_INVALID_MODEL_DIR|E_GITIGNORE_UNCOVERED|E_OUTSIDE_WORKSPACE|E_INVALID_WORKSPACE_ROOT|E_INVALID_DEPS_MANIFEST|E_INVALID_DEPS_DIR|E_EMBEDDER_FAILED|E_INTERNAL|SQLITE_CORRUPT|SQLITE_NOTADB|malformed)' "$err_file"; then
  emit_debug "passive_allowlist_degrade"
  exit 0
fi

# Non-allowlisted fault -> fail loud!
emit_debug "passive_fail_loud"
cat "$err_file" >&2
exit "$q_rc"
