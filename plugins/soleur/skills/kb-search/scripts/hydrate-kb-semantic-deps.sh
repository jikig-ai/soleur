#!/usr/bin/env bash
# hydrate-kb-semantic-deps.sh — standalone lockfile-SHA256-keyed npm dependency hydration
# for Stage 2 kb-semantic (CTO T5).
#
# Hydrates ONLY node_modules + $INSTALL_DIR/.soleur-package-lock.sha256 into a user-writable
# directory outside the plugin root (zero .mjs source copying; all 4 offline-core modules
# stay untouched under plugins/soleur/lib/kb-semantic/).
#
# Usage:
#   bash hydrate-kb-semantic-deps.sh [--check] [--plugin-root <dir>]
#
# Exit codes:
#   0  hydrated cleanly (or already up-to-date; in --check: valid and lockfile SHA matches)
#   1  plugin manifests missing/invalid (or in --check: deps absent or drifted from lockfile)
#   2  invalid/symlinked install path, unsupported Node (< 22.13), lock contention, or unwritable dir
#   3  npm ci failed (prior node_modules and prior stamp left untouched)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CHECK_ONLY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)
      CHECK_ONLY=1
      shift
      ;;
    --plugin-root)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        printf 'hydrate-kb-semantic-deps: missing value for --plugin-root\n' >&2
        exit 2
      fi
      PLUGIN_ROOT="$2"
      shift 2
      ;;
    --plugin-root=*)
      PLUGIN_ROOT="${1#--plugin-root=}"
      if [[ -z "$PLUGIN_ROOT" ]]; then
        printf 'hydrate-kb-semantic-deps: missing value for --plugin-root\n' >&2
        exit 2
      fi
      shift
      ;;
    -h|--help)
      printf 'Usage: hydrate-kb-semantic-deps.sh [--check] [--plugin-root <dir>]\n'
      exit 0
      ;;
    *)
      printf 'hydrate-kb-semantic-deps: unknown flag\n' >&2
      exit 2
      ;;
  esac
done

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

strip_trailing_slashes() {
  local p="$1"
  while [[ "$p" == */ && "$p" != "/" ]]; do
    p="${p%/}"
  done
  REPLY="$p"
}

check_node_version() {
  command -v node >/dev/null 2>&1 || return 1
  local ver major minor rest
  ver="$(node --version 2>/dev/null || true)"
  ver="${ver#v}"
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

lock_sha() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum -- "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 -- "$1" | awk '{print $1}'
  else
    printf 'hydrate-kb-semantic-deps: neither sha256sum nor shasum found\n' >&2
    return 1
  fi
}

refuse_symlink() {
  if [[ -L "$1" ]]; then
    printf 'hydrate-kb-semantic-deps: E_SYMLINK_REFUSED: symbolic link refused at %s\n' "$1" >&2
    exit 2
  fi
}

# Validate Node >= 22.13 up front.
if ! check_node_version; then
  printf 'hydrate-kb-semantic-deps: E_NODE_UNSUPPORTED: Node.js >= 22.13 is required\n' >&2
  exit 2
fi

strip_trailing_slashes "$PLUGIN_ROOT"; PLUGIN_ROOT="$REPLY"
refuse_symlink "$PLUGIN_ROOT"
if [[ ! -d "$PLUGIN_ROOT" ]]; then
  printf 'hydrate-kb-semantic-deps: plugin root directory not found\n' >&2
  exit 1
fi
PLUGIN_ROOT="$(cd "$PLUGIN_ROOT" && pwd)"
strip_trailing_slashes "$PLUGIN_ROOT"; PLUGIN_ROOT="$REPLY"
LIB_DIR="$PLUGIN_ROOT/lib/kb-semantic"

# Validate source manifests as non-symlink regular files.
for src_name in package.json package-lock.json .npmrc; do
  src_file="$LIB_DIR/$src_name"
  if [[ -L "$src_file" || ! -f "$src_file" ]]; then
    printf 'hydrate-kb-semantic-deps: missing or invalid plugin manifest %s\n' "$src_name" >&2
    exit 1
  fi
done

# Resolve INSTALL_DIR with strict path validation.
INSTALL_DIR=""
if [[ "${SOLEUR_KB_SEMANTIC_INSTALL_DIR+x}" == "x" ]]; then
  if [[ -z "${SOLEUR_KB_SEMANTIC_INSTALL_DIR}" ]]; then
    printf 'hydrate-kb-semantic-deps: SOLEUR_KB_SEMANTIC_INSTALL_DIR must not be empty\n' >&2
    exit 2
  fi
  INSTALL_DIR="$SOLEUR_KB_SEMANTIC_INSTALL_DIR"
elif [[ -n "${XDG_DATA_HOME:-}" ]]; then
  case "$XDG_DATA_HOME" in
    /*) ;;
    *)
      printf 'hydrate-kb-semantic-deps: XDG_DATA_HOME must be an absolute path\n' >&2
      exit 2
      ;;
  esac
  strip_trailing_slashes "$XDG_DATA_HOME"
  INSTALL_DIR="$REPLY/soleur-kb-semantic"
elif [[ -n "${HOME:-}" ]]; then
  case "$HOME" in
    /*) ;;
    *)
      printf 'hydrate-kb-semantic-deps: HOME must be an absolute path\n' >&2
      exit 2
      ;;
  esac
  strip_trailing_slashes "$HOME"
  INSTALL_DIR="$REPLY/.local/share/soleur-kb-semantic"
else
  printf 'hydrate-kb-semantic-deps: cannot resolve install dir (set SOLEUR_KB_SEMANTIC_INSTALL_DIR, XDG_DATA_HOME, or HOME)\n' >&2
  exit 2
fi

strip_trailing_slashes "$INSTALL_DIR"; INSTALL_DIR="$REPLY"
assert_fixture_dir "$INSTALL_DIR"

want_sha="$(lock_sha "$LIB_DIR/package-lock.json")" || exit 2
if [[ -z "$want_sha" ]]; then
  printf 'hydrate-kb-semantic-deps: failed to compute package-lock.json sha256\n' >&2
  exit 2
fi

NM="$INSTALL_DIR/node_modules"
NM_OLD="$INSTALL_DIR/.node_modules.old"
LOCK_STAMP="$INSTALL_DIR/.soleur-package-lock.sha256"
STAMP_OLD="$INSTALL_DIR/.soleur-package-lock.sha256.old"
LOCK_DIR="$INSTALL_DIR/.hydrate.lock.d"
EVICT_LOCK="$INSTALL_DIR/.hydrate.evict.lock.d"

# Check -L BEFORE -e/-d/-f on install dir and all direct children.
refuse_symlink "$INSTALL_DIR"
refuse_symlink "$NM"
refuse_symlink "$NM_OLD"
refuse_symlink "$LOCK_STAMP"
refuse_symlink "$STAMP_OLD"
refuse_symlink "$LOCK_DIR"
refuse_symlink "$EVICT_LOCK"

is_hydrated_current() {
  refuse_symlink "$NM/@huggingface"
  refuse_symlink "$NM/@huggingface/transformers"
  refuse_symlink "$NM/@huggingface/transformers/package.json"
  if [[ ! -d "$NM" || ! -f "$NM/@huggingface/transformers/package.json" || ! -f "$LOCK_STAMP" ]]; then
    return 1
  fi
  local have_sha=""
  have_sha="$(cat "$LOCK_STAMP" 2>/dev/null || true)"
  [[ "$have_sha" == "$want_sha" ]]
}

if [[ "$CHECK_ONLY" -eq 1 ]]; then
  if is_hydrated_current; then
    exit 0
  fi
  exit 1
fi

if ! command -v npm >/dev/null 2>&1; then
  printf 'hydrate-kb-semantic-deps: npm is required to hydrate standalone dependencies\n' >&2
  exit 2
fi

if [[ ! -e "$INSTALL_DIR" ]]; then
  mkdir -p "$INSTALL_DIR" || {
    printf 'hydrate-kb-semantic-deps: cannot create install dir %s\n' "$INSTALL_DIR" >&2
    exit 2
  }
fi
refuse_symlink "$INSTALL_DIR"
if [[ ! -d "$INSTALL_DIR" || ! -w "$INSTALL_DIR" ]]; then
  printf 'hydrate-kb-semantic-deps: install dir %s is not a writable directory\n' "$INSTALL_DIR" >&2
  exit 2
fi

STAGE=""
STAMP_TMP=""
LOCK_OWNED=0
EVICT_OWNED=0

# shellcheck disable=SC2329
cleanup() {
  assert_fixture_dir "$INSTALL_DIR"
  if [[ -n "${STAMP_TMP:-}" && -e "$STAMP_TMP" && ! -L "$STAMP_TMP" ]]; then
    assert_fixture_dir "$STAMP_TMP"
    rm -f -- "$STAMP_TMP" 2>/dev/null || true
  fi
  if [[ -n "${STAGE:-}" && -e "$STAGE" && ! -L "$STAGE" ]]; then
    assert_fixture_dir "$STAGE"
    rm -rf -- "$STAGE" 2>/dev/null || true
  fi
  if [[ "${EVICT_OWNED:-0}" -eq 1 && -d "$EVICT_LOCK" && ! -L "$EVICT_LOCK" ]]; then
    assert_fixture_dir "$EVICT_LOCK"
    rm -rf -- "$EVICT_LOCK" 2>/dev/null || true
  fi
  if [[ "${LOCK_OWNED:-0}" -eq 1 && -d "$LOCK_DIR" && ! -L "$LOCK_DIR" ]]; then
    local cur_pid=""
    if [[ -f "$LOCK_DIR/pid" && ! -L "$LOCK_DIR/pid" ]]; then
      cur_pid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    fi
    if [[ "$cur_pid" == "$$" ]]; then
      assert_fixture_dir "$LOCK_DIR"
      rm -rf -- "$LOCK_DIR" 2>/dev/null || true
    fi
  fi
  return 0
}
trap cleanup EXIT
trap 'cleanup; trap - INT; kill -INT $$' INT
trap 'cleanup; trap - TERM; kill -TERM $$' TERM
trap 'cleanup; trap - HUP; kill -HUP $$' HUP

file_mtime_epoch() {
  local target="$1"
  local out=""
  out="$(stat -c '%Y' -- "$target" 2>/dev/null || stat -f '%m' -- "$target" 2>/dev/null || true)"
  case "$out" in
    ''|*[!0-9]*) return 1 ;;
  esac
  printf '%s' "$((10#$out))"
}

pid_is_dead() {
  local p="$1"
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  if kill -0 "$p" 2>/dev/null; then
    return 1
  fi
  # Distinguish ESRCH (dead) from EPERM (alive, owned by another user).
  local err=""
  err="$(kill -0 "$p" 2>&1 || true)"
  case "$err" in
    *[Pp]erm*|*EPERM*) return 1 ;;
  esac
  if ps -p "$p" >/dev/null 2>&1; then
    return 1
  fi
  return 0
}

try_claim_lock() {
  assert_fixture_dir "$LOCK_DIR"
  if (umask 077; mkdir -m 0700 "$LOCK_DIR" 2>/dev/null); then
    local tmp_pid="$LOCK_DIR/pid.$$"
    assert_fixture_dir "$tmp_pid"
    printf '%s\n' "$$" > "$tmp_pid"
    mv -f -- "$tmp_pid" "$LOCK_DIR/pid"
    LOCK_OWNED=1
    return 0
  fi
  return 1
}

lock_dir_is_stale() {
  refuse_symlink "$LOCK_DIR"
  [[ -d "$LOCK_DIR" ]] || return 1
  local now mtime age holder_pid
  now="$(date +%s)"
  mtime="$(file_mtime_epoch "$LOCK_DIR")" || return 1
  age=$(( now - mtime ))
  holder_pid=""
  if [[ -f "$LOCK_DIR/pid" && ! -L "$LOCK_DIR/pid" ]]; then
    holder_pid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
  fi
  if [[ -n "$holder_pid" ]]; then
    if pid_is_dead "$holder_pid" || (( age > 1800 )); then
      return 0
    fi
  else
    # Grace period while another process writes pid.$$ -> pid.
    if (( age >= 30 )); then
      return 0
    fi
  fi
  return 1
}

acquire_lock() {
  assert_fixture_dir "$INSTALL_DIR"
  assert_fixture_dir "$LOCK_DIR"
  assert_fixture_dir "$EVICT_LOCK"
  refuse_symlink "$LOCK_DIR"
  refuse_symlink "$EVICT_LOCK"

  if try_claim_lock; then
    return 0
  fi

  refuse_symlink "$LOCK_DIR"
  if [[ ! -d "$LOCK_DIR" ]]; then
    printf 'hydrate-kb-semantic-deps: lock path is not a directory\n' >&2
    exit 2
  fi

  # Serialize stale-lock reclamation behind a short-lived eviction mutex and re-verify
  # staleness inside it so concurrent contenders can never evict a freshly-acquired live lock.
  if lock_dir_is_stale; then
    if ! (umask 077; mkdir -m 0700 "$EVICT_LOCK" 2>/dev/null); then
      # Reclaim an abandoned eviction mutex only after 30s.
      local ev_now ev_mtime
      ev_now="$(date +%s)"
      if [[ -d "$EVICT_LOCK" && ! -L "$EVICT_LOCK" ]] && ev_mtime="$(file_mtime_epoch "$EVICT_LOCK")" && (( ev_now - ev_mtime >= 30 )); then
        local stale_ev="$INSTALL_DIR/.hydrate.evict.stale.$$.${RANDOM:-0}"
        assert_fixture_dir "$stale_ev"
        if mv -- "$EVICT_LOCK" "$stale_ev" 2>/dev/null; then
          rm -rf -- "$stale_ev" 2>/dev/null || true
        fi
        if ! (umask 077; mkdir -m 0700 "$EVICT_LOCK" 2>/dev/null); then
          printf 'hydrate-kb-semantic-deps: another hydration is currently in progress (%s)\n' "$LOCK_DIR" >&2
          exit 2
        fi
      else
        printf 'hydrate-kb-semantic-deps: another hydration is currently in progress (%s)\n' "$LOCK_DIR" >&2
        exit 2
      fi
    fi
    EVICT_OWNED=1

    local acquired=0
    if [[ ! -e "$LOCK_DIR" ]]; then
      if try_claim_lock; then
        acquired=1
      fi
    elif lock_dir_is_stale; then
      local stale_lock="$INSTALL_DIR/.hydrate.lock.stale.$$.${RANDOM:-0}"
      assert_fixture_dir "$stale_lock"
      if mv -- "$LOCK_DIR" "$stale_lock" 2>/dev/null; then
        rm -rf -- "$stale_lock" 2>/dev/null || true
      fi
      if try_claim_lock; then
        acquired=1
      fi
    fi

    rm -rf -- "$EVICT_LOCK" 2>/dev/null || true
    EVICT_OWNED=0
    if [[ "$acquired" -eq 1 ]]; then
      return 0
    fi
  fi

  printf 'hydrate-kb-semantic-deps: another hydration is currently in progress (%s)\n' "$LOCK_DIR" >&2
  exit 2
}

recover_and_sweep() {
  assert_fixture_dir "$INSTALL_DIR"
  assert_fixture_dir "$NM"
  assert_fixture_dir "$NM_OLD"
  assert_fixture_dir "$LOCK_STAMP"
  assert_fixture_dir "$STAMP_OLD"

  refuse_symlink "$NM"
  refuse_symlink "$NM_OLD"
  refuse_symlink "$LOCK_STAMP"
  refuse_symlink "$STAMP_OLD"

  # Recovery 1: interrupted between mv NM -> NM_OLD and mv STAGE/node_modules -> NM.
  if [[ ! -e "$NM" && -d "$NM_OLD" ]]; then
    mv -- "$NM_OLD" "$NM"
    if [[ ! -e "$LOCK_STAMP" && -f "$STAMP_OLD" ]]; then
      mv -- "$STAMP_OLD" "$LOCK_STAMP"
    fi
  # Recovery 2: interrupted after V2 swapped into NM before old backups were removed.
  # Always remove STAMP_OLD BEFORE NM_OLD so STAMP_OLD without NM_OLD unambiguously means V1.
  elif [[ -d "$NM" && -d "$NM_OLD" ]]; then
    if [[ -f "$STAMP_OLD" && ! -L "$STAMP_OLD" ]]; then
      rm -f -- "$STAMP_OLD"
    fi
    rm -rf -- "$NM_OLD"
  # Recovery 3: interrupted between mv LOCK_STAMP -> STAMP_OLD and mv NM -> NM_OLD (NM is still V1).
  elif [[ -d "$NM" && ! -e "$NM_OLD" && ! -e "$LOCK_STAMP" && -f "$STAMP_OLD" ]]; then
    mv -- "$STAMP_OLD" "$LOCK_STAMP"
  fi

  # Remove any leftover STAMP_OLD when NM is absent or LOCK_STAMP is already present.
  if [[ -f "$STAMP_OLD" && ! -L "$STAMP_OLD" && ( ! -e "$NM" || -f "$LOCK_STAMP" ) ]]; then
    rm -f -- "$STAMP_OLD"
  fi

  # Sweep orphan non-symlink .stage.* dirs and .stamp.* files under lock.
  local entry
  for entry in "$INSTALL_DIR"/.stage.*; do
    [[ -e "$entry" ]] || continue
    if [[ ! -L "$entry" && -d "$entry" ]]; then
      assert_fixture_dir "$entry"
      rm -rf -- "$entry"
    fi
  done
  for entry in "$INSTALL_DIR"/.stamp.*; do
    [[ -e "$entry" ]] || continue
    if [[ ! -L "$entry" && -f "$entry" ]]; then
      assert_fixture_dir "$entry"
      rm -f -- "$entry"
    fi
  done
}

run_staged_install() {
  assert_fixture_dir "$INSTALL_DIR"
  assert_fixture_dir "$LIB_DIR"
  assert_fixture_dir "$NM"
  assert_fixture_dir "$NM_OLD"
  assert_fixture_dir "$LOCK_STAMP"
  assert_fixture_dir "$STAMP_OLD"

  STAGE="$(umask 077; mktemp -d "$INSTALL_DIR/.stage.XXXXXXXX")" || {
    printf 'hydrate-kb-semantic-deps: failed to create staging directory\n' >&2
    exit 2
  }
  assert_fixture_dir "$STAGE"

  cp -- "$LIB_DIR/package.json" "$LIB_DIR/package-lock.json" "$LIB_DIR/.npmrc" "$STAGE/" || {
    printf 'hydrate-kb-semantic-deps: failed to copy manifests into staging directory\n' >&2
    exit 2
  }

  local npm_rc=0
  local npm_out=""
  npm_out="$(
    # Scrub all case-insensitive npm/node runtime override variables under LC_ALL=C (locale-safe).
    while IFS= read -r varname; do
      [[ -n "$varname" ]] || continue
      lower="$(printf '%s' "$varname" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
      case "$lower" in
        npm_config_*|npm_token|node_auth_token|node_options|npm_lifecycle_*|node_tls_reject_unauthorized|node_path)
          unset "$varname" || true
          ;;
      esac
    done < <(compgen -e)

    export NPM_CONFIG_USERCONFIG=/dev/null
    export NPM_CONFIG_GLOBALCONFIG=/dev/null
    export NPM_CONFIG_REGISTRY=https://registry.npmjs.org/
    export NPM_CONFIG_STRICT_SSL=true
    export NPM_CONFIG_IGNORE_SCRIPTS=true
    export NPM_CONFIG_AUDIT=false
    export NPM_CONFIG_FUND=false
    export NPM_CONFIG_UPDATE_NOTIFIER=false
    if [[ -z "${HOME:-}" || ! -d "${HOME:-}" || ! -w "${HOME:-}" ]]; then
      export NPM_CONFIG_CACHE="$STAGE/.npm-cache"
    fi

    umask 022
    cd "$STAGE"
    npm ci --ignore-scripts --no-audit --no-fund --silent 2>&1
  )" || npm_rc=$?

  if [[ "$npm_rc" -ne 0 ]] \
    || [[ -L "$STAGE/node_modules" ]] \
    || [[ ! -d "$STAGE/node_modules" ]] \
    || [[ -L "$STAGE/node_modules/@huggingface" ]] \
    || [[ -L "$STAGE/node_modules/@huggingface/transformers" ]] \
    || [[ -L "$STAGE/node_modules/@huggingface/transformers/package.json" ]] \
    || [[ ! -f "$STAGE/node_modules/@huggingface/transformers/package.json" ]]; then
    if [[ -n "$npm_out" ]]; then
      printf '%s\n' "$npm_out" | tail -n 10 >&2
    fi
    printf 'hydrate-kb-semantic-deps: npm ci failed (exit %s); prior node_modules and stamp left unchanged\n' "$npm_rc" >&2
    exit 3
  fi

  # Pre-create the new stamp file BEFORE mutating prior NM / LOCK_STAMP so ENOSPC
  # aborts cleanly before V1 is touched.
  STAMP_TMP="$(mktemp "$INSTALL_DIR/.stamp.XXXXXXXX")" || {
    printf 'hydrate-kb-semantic-deps: failed to create temp stamp file\n' >&2
    exit 2
  }
  assert_fixture_dir "$STAMP_TMP"
  printf '%s\n' "$want_sha" > "$STAMP_TMP"
  chmod 0644 "$STAMP_TMP"

  # Atomic swap preserving V1 node_modules + V1 stamp on swap failure.
  refuse_symlink "$NM"
  refuse_symlink "$NM_OLD"
  refuse_symlink "$LOCK_STAMP"
  refuse_symlink "$STAMP_OLD"

  local had_stamp=0
  local had_nm=0
  if [[ -d "$NM" && -f "$LOCK_STAMP" ]]; then
    mv -- "$LOCK_STAMP" "$STAMP_OLD" || {
      printf 'hydrate-kb-semantic-deps: failed to stage prior stamp backup\n' >&2
      exit 2
    }
    had_stamp=1
  elif [[ ! -e "$NM" && -f "$LOCK_STAMP" ]]; then
    rm -f -- "$LOCK_STAMP"
  fi

  if [[ -e "$NM" ]]; then
    if ! mv -- "$NM" "$NM_OLD"; then
      if [[ "$had_stamp" -eq 1 && -f "$STAMP_OLD" ]]; then
        mv -- "$STAMP_OLD" "$LOCK_STAMP" 2>/dev/null || true
      fi
      printf 'hydrate-kb-semantic-deps: failed to move existing node_modules to backup\n' >&2
      exit 2
    fi
    had_nm=1
  fi

  if ! mv -- "$STAGE/node_modules" "$NM"; then
    if [[ "$had_nm" -eq 1 && -e "$NM_OLD" ]]; then
      mv -- "$NM_OLD" "$NM" 2>/dev/null || true
    fi
    if [[ "$had_stamp" -eq 1 && -f "$STAMP_OLD" ]]; then
      mv -- "$STAMP_OLD" "$LOCK_STAMP" 2>/dev/null || true
    fi
    printf 'hydrate-kb-semantic-deps: failed to swap new node_modules into place; restored previous install\n' >&2
    exit 2
  fi

  # Commit strictly in order: remove STAMP_OLD -> atomically publish LOCK_STAMP -> remove NM_OLD.
  if [[ -f "$STAMP_OLD" && ! -L "$STAMP_OLD" ]]; then
    rm -f -- "$STAMP_OLD"
  fi
  mv -f -- "$STAMP_TMP" "$LOCK_STAMP"
  STAMP_TMP=""
  if [[ -e "$NM_OLD" && ! -L "$NM_OLD" ]]; then
    rm -rf -- "$NM_OLD"
  fi

  rm -rf -- "$STAGE"
  STAGE=""
}

acquire_lock
recover_and_sweep

# Up-to-date check under lock after recovery & orphan sweep.
if is_hydrated_current; then
  exit 0
fi

run_staged_install
exit 0
