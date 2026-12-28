#!/usr/bin/env bash

# Git Worktree Manager
# Handles creating, listing, switching, and cleaning up Git worktrees
# KISS principle: Simple, interactive, opinionated
#
# BARE REPO NOTE (rewritten for #7394 — the three claims here were all stale, and
# one was inverted in a way that hid the defect for months):
#
# This repo uses core.bare=true in the SHARED config with extensions.worktreeConfig
# DISABLED. That is the state git itself produces, and it is the state this script
# now enforces. The extension is NOT set, so `core.bare` is NOT resolved per-worktree.
#
# The retired claim held that config.worktree carried core.bare=true for the bare root
# alone, and that a linked worktree would default to core.bare=false on its own.
# Measured on git 2.53.0, the inheritance direction is the OPPOSITE. With
# extensions.worktreeConfig ON, a linked worktree that does not set `bare = false` in
# its OWN config.worktree inherits `true` from the shared config and is treated as
# BARE — and `git worktree add` writes no config.worktree at all, so every worktree
# starts out in exactly that state. Believing the inverted version is why the round-6
# guard's author saw no risk in skipping the surgery on a `.git` DIRECTORY: on this
# repo's bare-repo-in-`.git` layout that skip made the whole function dead code.
#
# On-disk files at the bare root are never updated by git -- they become stale after
# every merge. The IS_BARE flag (computed at init) guards all working-tree-dependent
# operations. If this script crashes with "must be run in a work tree", the on-disk
# copy is stale. Run from a worktree instead, or use: worktree-manager.sh sync-bare

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Resolve this script's own directory so callers inside worktrees can reference it
# without knowing where plugins/ lives relative to their CWD.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Source session-state helpers (locks + leases + headless visibility).
#
# PLUGIN-INTERNAL and layout-invariant (#7409, ADR-178). SCRIPT_DIR is
# <plugin-root>/skills/git-worktree/scripts, so three levels up is the plugin
# root — the SAME arithmetic in this repo and in a marketplace install under
# ~/.claude/plugins/cache/<mkt>/soleur/<ver>/. It reads NO environment variable,
# so resolution cannot depend on an invariant that does not hold on the CLI.
#
# This path previously walked FIVE levels up to .claude/hooks/lib/, i.e. out of
# the plugin entirely. Only this repo has such a tree; the marketplace ships
# ./plugins/soleur alone, so for every installed user the walk missed, the no-op
# stubs below loaded, and the whole lock/lease layer was silently absent.
#
# A worktree that predates this file still degrades to the stubs rather than
# crashing — it loses lock/lease protection but keeps running.
_SS_LIB="$SCRIPT_DIR/../../../scripts/lib/session-state.sh"
# Read at the reap decision point so the skip REASON is mode-accurate: with the
# stub in place every worktree reads "leased", and reporting that as an observed
# active lease would assert something the gate cannot know.
_SS_LIB_MISSING=false
_SS_LIB_LOADED=false
if [[ -f "$_SS_LIB" ]]; then
  # Guard against `_session_state_init_dirs` returning non-zero when `git rev-parse --git-common-dir`
  # is degraded (empty/relative/non-dir/CR-LF), so `_resolve_worktree_roots()` still runs and
  # emits `SOLEUR_WORKTREE_ROOT_UNRESOLVED` fail-closed instead of aborting silently under `set -e`.
  # Verify every required function actually loaded so a truncated/corrupt library fails CLOSED
  # into the stub branch rather than failing open (`command not found` -> rc 127 -> unleased).
  # shellcheck source=/dev/null
  source "$_SS_LIB" || true
  if declare -F acquire_lock release_lock acquire_lease release_lease \
       is_lease_active sweep_orphan_leases _register_lease_release_trap \
       headless_or_stderr >/dev/null 2>&1; then
    _SS_LIB_LOADED=true
    # POSITIVE marker (#7409). Its counterpart below is emitted unconditionally on
    # the failure path, so without this line SILENCE is ambiguous: it means either
    # "resolved fine" or "this build does not emit markers at all". A marketplace
    # user's only observability layer is their own terminal (layer 7 — there is no
    # server-side sink for an installed user's local run, and inventing one would
    # be a new egress surface), so the success signal has to be visible there.
    # stdout, not stderr, for the same reason as the MISSING marker below.
    echo "SOLEUR_WORKTREE_LEASE_LIB_OK path=$_SS_LIB"
  fi
fi
if [[ "$_SS_LIB_LOADED" != "true" ]]; then
  # Loud one-shot warn so an operator (or CI log scrape) sees that lease
  # protection is OFF in this worktree. Silent stubs would mask the
  # 2026-04-21 regression class the lease layer was added to prevent.
  _SS_LIB_MISSING=true
  # stdout, not stderr: stderr is invisible under `claude --bg`, which is the
  # mode cleanup-merged actually runs in (see the note at the reap loop).
  echo "SOLEUR_WORKTREE_LEASE_LIB_MISSING path=$_SS_LIB reason=fail-closed-no-reap"
  echo "[warn] session-state.sh missing at $_SS_LIB — lease/lock protection disabled in this worktree." >&2
  # Scope corrected for #8400. Before the branch-keyed lease guard this claim was true only
  # for branches that still HAD a worktree: a merged branch whose worktree was already gone
  # skipped the lease check entirely and was deleted locally and on the remote. The guard is
  # now keyed on the branch, so with no lease library every stale branch — worktree or not —
  # reads as held, and the sentence below is true by extension rather than by narrowing.
  echo "[warn] cleanup-merged will REFUSE to reap any worktree **or delete any branch**" >&2
  echo "[warn] (fail-closed): with no lease library there is no way to tell a live session" >&2
  echo "[warn] from an abandoned one." >&2
  # The remedy that shipped here — `git checkout origin/main -- plugins/…` — cannot work for
  # a marketplace user, who has no Soleur checkout to restore from. Both torn-install states
  # share one remedy, so name that instead of a path only a contributor can use.
  #
  # STDOUT, unlike the three [warn] lines above, and for the reason stated at the sentinel:
  # stderr is invisible under `claude --bg`, which is the mode this runs in. The lines above
  # describe the state, which the SOLEUR_WORKTREE_LEASE_LIB_MISSING sentinel already carries
  # to stdout; these are the only ACTIONABLE ones, and putting the one thing the operator can
  # do on the stream they cannot see is the same defect one register down.
  #
  # TWO commands on Claude Code, not one. `claude plugin update` compares the marketplace's
  # recorded version, so without the `marketplace update` first it compares equal, reports
  # success and delivers nothing — this repo's own getting-started page says so.
  echo "[warn] Remedy (Claude Code, both commands — the second alone is a no-op):"
  echo "[warn]   claude plugin marketplace update soleur-marketplace"
  echo "[warn]   claude plugin update soleur@soleur-marketplace"
  echo "[warn] Remedy (Devin): devin plugins update soleur"
  echo "[warn] Then restart the session."
  acquire_lock() { return 0; }
  release_lock() { return 0; }
  acquire_lease() { return 0; }
  release_lease() { return 0; }
  # FAIL CLOSED (#5454). This used to `return 1` — "no lease is active" — which
  # told cleanup-merged that EVERY worktree was free to reap at the exact moment
  # we had just admitted we cannot measure whether one is in use. That is a
  # fail-open default on a destructive, unrecoverable operation (it deletes the
  # worktree, the local branch, AND the remote branch, and closes the PR).
  #
  # Returning 0 inverts the default: with no lease library, every worktree reads
  # as held and nothing is reaped. The cost is that cleanup silently stops doing
  # anything in a legacy worktree — which the loud warnings above surface, and
  # which is trivially recoverable by hand. The old cost was losing live work.
  is_lease_active() { return 0; }
  sweep_orphan_leases() { return 0; }
  _register_lease_release_trap() { return 0; }
  headless_or_stderr() { echo "[$1] $2" >&2; }
fi

# Reap-capability token (#8400/#8401). `/soleur:go`'s session-start gate feature-detects this
# literal before it dispatches `cleanup-merged`, so a plugin root whose reaper PREDATES the
# branch-keyed guards below is refused BY NAME instead of run. That distinction matters
# because the root that gate resolves may be a CACHED COPY of unknown age — fixing this file
# in the repository does not fix the artifact a Devin plugin cache holds on disk.
#
# It names the CAPABILITY, never a version, and the consumer tests MEMBERSHIP in a
# space-separated set (`case " $VAL " in *" branch-keyed-guards "*`). A `-v1` suffix would
# re-import the version-sniff failure mode that the Alternatives table rejected; set
# membership is additive forever.
#
# It ATTESTS a contract; it does not authenticate one. A planted root can declare this token
# as trivially as it can declare `{"name":"soleur"}` in a manifest — ADR-179 A11 one level
# down — which is why the consumer's wording is "attests", never "verifies" or "trusts".
#
# Deliberately OUTSIDE the `_SS_LIB_MISSING` if/else above: the capability is a property of
# THIS FILE's guards, not of whether the lease library resolved at load. Assigned as a
# literal so it is greppable statically, and echoed so it is observable at runtime — stdout,
# not stderr, for the same reason as the markers above.
SOLEUR_WORKTREE_REAP_CAPABILITY="branch-keyed-guards"
echo "SOLEUR_WORKTREE_REAP_CAPABILITY=$SOLEUR_WORKTREE_REAP_CAPABILITY"

# Auto-confirm flag (--yes skips all interactive prompts)
YES_FLAG=false

# When true, `create` also fast-forwards the local <from> ref (legacy behavior).
# Default false: new worktrees base on refs/remotes/origin/<from> directly so
# `create` no longer fails when a sibling worktree holds <from> checked out (#3741).
UPDATE_LOCAL_MAIN=false

# Dependency-install opt-out (#9269). `create`/`feature` run install_deps
# unconditionally; on a host where the package registry is egress-denied or
# where deps are provisioned another way that wastes the per-arm bound for
# nothing. Env form follows the `=="1"` convention of
# SOLEUR_DISABLE_SESSION_STATE — a set-but-0 value does NOT opt out. The
# --no-install global flag (parsed at file tail) sets the same variable.
SKIP_INSTALL=false
if [[ "${SOLEUR_WORKTREE_SKIP_INSTALL:-}" == "1" ]]; then
  SKIP_INSTALL=true
fi

# Bounded-install prefix (#9269). Every install arm in install_deps dispatches
# through _run_install, which wraps the package manager in this array so a
# stalled or retrying install can never hang the pipeline indefinitely.
# `timeout` reports 124 on TERM expiry and 137 when -k escalates to SIGKILL —
# _run_install accepts both. Empty when the host has neither binary (stock
# macOS without coreutils) — the registry preflight still bounds the reported
# incident class, and _run_install warns once that the bound is unavailable.
# The `${install_to[@]+"${install_to[@]}"}` expansion at the use site is
# load-bearing: bash 3.2 treats an EMPTY array as unbound under `set -u`
# (git-commit-secret-scan.sh precedent).
# A non-numeric SOLEUR_WORKTREE_INSTALL_TIMEOUT_SECS would make timeout(1)
# exit 125 — misreported as an install failure — so the value is validated
# once here and the marker's secs= field reads the validated form.
INSTALL_TIMEOUT_SECS="${SOLEUR_WORKTREE_INSTALL_TIMEOUT_SECS:-300}"
[[ "$INSTALL_TIMEOUT_SECS" =~ ^[0-9]+$ ]] || INSTALL_TIMEOUT_SECS=300
install_to=()
# Same bound for the per-arm `npm config get registry` resolution — a wedged
# npm (dead $HOME mount, stalled version-manager shim) would otherwise be the
# one unbounded child inside the bounding path. Short bound: config reads are
# local, never network.
pm_probe_to=()
if command -v timeout >/dev/null 2>&1; then
  install_to=(timeout -k 15 "$INSTALL_TIMEOUT_SECS")
  pm_probe_to=(timeout -k 5 10)
elif command -v gtimeout >/dev/null 2>&1; then
  install_to=(gtimeout -k 15 "$INSTALL_TIMEOUT_SECS")
  pm_probe_to=(gtimeout -k 5 10)
fi

# Probe bounds, validated the same way — a non-numeric value makes curl error
# (reads as registry-unreachable — fail-closed but mislabeled), and a 0
# --max-time DISABLES the total bound, reintroducing the stall this bounds.
REGISTRY_PROBE_SECS="${SOLEUR_WORKTREE_REGISTRY_PROBE_SECS:-5}"
REGISTRY_PROBE_MAX_SECS="${SOLEUR_WORKTREE_REGISTRY_PROBE_MAX_SECS:-8}"
[[ "$REGISTRY_PROBE_SECS" =~ ^[0-9]+$ ]] || REGISTRY_PROBE_SECS=5
[[ "$REGISTRY_PROBE_MAX_SECS" =~ ^[0-9]+$ ]] || REGISTRY_PROBE_MAX_SECS=8
[[ "$REGISTRY_PROBE_MAX_SECS" -gt 0 ]] || REGISTRY_PROBE_MAX_SECS=8

# Get repo root and detect bare repo.
# IS_BARE: true when the parent/root repo is bare (affects fetch strategy, file sync)
# IS_IN_WORKTREE: true when running from inside a worktree (has a working tree)
# LOCAL_ROOT / SHARED_ROOT / WORKTREE_DIR are computed ONCE after the detection-time
# self-heal (`_selfheal_bare_worktree_override`) via `_resolve_worktree_roots()`.
IS_BARE=false
IS_IN_WORKTREE=false
LOCAL_ROOT=""
SHARED_ROOT=""
SHARED_ROOT_STATE="unresolved"
SHARED_ROOT_KIND="unresolved"
SHARED_ROOT_REASON=""
GIT_ROOT=""
WORKTREE_DIR=""
_VALIDATED_SHARED_PHYS=""
_VALIDATED_WORKTREE_DIR_PHYS=""
_VALIDATED_CHILD_PHYS=""
# Parent of the worktrees below SHARED_ROOT. _use_worktree_parent_of changes it to .claude/worktrees.
_WT_PARENT=".worktrees"
_WT_ADOPTING=false
_SELFHEAL_FAILED=false
_SELFHEAL_DEGRADED=false
_SELFHEAL_REASON=""
if [[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" == "true" ]]; then
  IS_IN_WORKTREE=true
fi
# Concierge repo-readiness gate: fail LOUD when there is no git repository at
# all. In the Soleur web (Concierge) env the workspace is /workspaces/<id>; a
# connected repo is cloned in the background (or self-healed at session start),
# so a session that opens during the clone window — or after a clone failure —
# lands in a repo-less dir. Without this guard the resolver below would fail
# without the distinct repo-less sentinel. Emit a distinct, machine-detectable
# marker + non-zero exit so the skill stops with an honest, no-wait message
# instead. Runs before the bare/worktree branch so every subcommand
# (create, cleanup-merged, list, …) fails the same clear way in a repo-less env.
# Computed ONCE and reused (#7394). Same for `git --version`, which telemetry
# markers interpolate.
_CWD_IS_BARE="$(git rev-parse --is-bare-repository 2>/dev/null || true)"
GIT_VERSION="$(git --version 2>/dev/null | awk '{print $3}' || true)"
_common_dir=""
if [[ "$IS_IN_WORKTREE" != "true" && "$_CWD_IS_BARE" != "true" ]]; then
  echo -e "${RED}Error: No git repository in this workspace.${NC}" >&2
  echo "NO_GIT_REPOSITORY: cannot run a worktree operation — the workspace has no git checkout. If your repository is still being set up, try again in a moment; if it keeps failing, reconnect your repository." >&2
  exit 3
fi
if [[ "$_CWD_IS_BARE" == "true" ]]; then
  IS_BARE=true
fi
# #5934 round-3 defense-in-depth helper (retained for unit tests; production root
# resolution runs through `_resolve_worktree_roots()` after self-heal and never
# falls back to `$PWD` on unresolved discovery).
ensure_git_root_absolute() {
  if [[ -n "$GIT_ROOT" && "$GIT_ROOT" != /* ]]; then
    GIT_ROOT="$(cd "$GIT_ROOT" 2>/dev/null && pwd)" || GIT_ROOT=""
  fi
  if [[ -z "$GIT_ROOT" && -d "$PWD/.git" ]]; then
    GIT_ROOT="$PWD"
  fi
}
# NOTE (#7394, #14419): unified root resolution (`_resolve_worktree_roots`) runs
# below, immediately after `_selfheal_bare_worktree_override`, so `LOCAL_ROOT`,
# `SHARED_ROOT`, `GIT_ROOT`, and `WORKTREE_DIR` are computed ONCE against healed
# state with zero `*/.git` suffix guessing and zero `$PWD` fallback.

# Exit with error if running at the bare repo root (no working tree available).
# Allows execution from worktrees of bare repos (IS_BARE=true but IS_IN_WORKTREE=true).
require_working_tree() {
  if [[ "$IS_BARE" == "true" && "$IS_IN_WORKTREE" != "true" ]]; then
    echo -e "${RED}Error: Cannot run from bare repo root (no working tree available).${NC}"
    echo -e "${YELLOW}Run from an existing worktree, or use: git worktree add .worktrees/<name> -b <branch> main${NC}"
    exit 1
  fi
}

# Map GNU `rm` strerror text -> a stable errno label for the diagnostic sentinel.
# (GNU rm prints "rm: cannot remove '<f>': <strerror>"; we match the strerror.)
_rm_errno() {
  case "$1" in
    *"Device or resource busy"*) echo "EBUSY" ;;
    *"Operation not permitted"*) echo "EPERM" ;;
    *"Permission denied"*)       echo "EACCES" ;;
    *"Read-only file system"*)   echo "EROFS" ;;
    *)                           echo "OTHER" ;;
  esac
}

# classify_lock_node <path> — prints "<type> <is_mp>" for <path> to stdout, where
# <type> is symlink/chardevice/mount/dir/regular/other, and returns 0; or returns
# 1 with no output if <path> is absent. Single source of truth for the type-precedence
# check (symlink FIRST because -e/-f/-d all dereference symlinks; char-device
# BEFORE mountpoint BEFORE dir BEFORE regular — a bound /dev/null is BOTH -c and
# a mountpoint, and a mountpoint is also a dir) shared by BOTH
# sweep_stale_git_locks and _config_lock_wedged (#6186 — the two used to run
# independent, disagreeing checks: a bind-mounted REGULAR config.lock passes
# _config_lock_wedged's own `-f` test as "regular"/not-wedged, while the sweep's
# mountpoint check classified the SAME node "mount"/non-regular-lock).
#
# Output contract: ONE line, two space-separated fields — `<type> <is_mp>` where
# <is_mp> is "true"/"false" — so a caller needing the mountpoint flag (the
# sweep's `mount=` attribute) doesn't recompute `stat -c%m`. The flag is part of
# STDOUT, deliberately NOT a global: every call site is a command substitution
# (`ftype=$(classify_lock_node …)`), which runs the function in a SUBSHELL, so a
# global assignment here is discarded on subshell exit and the parent reads it
# unset — fatal under this script's `set -u`. Callers split with `read -r`.
# GNU-only stat, consistent with the rest of this file.
classify_lock_node() {
  local path="$1" rp is_mp=false
  if [[ -L "$path" ]]; then
    echo "symlink $is_mp"
    return 0
  fi
  [[ -e "$path" ]] || return 1
  # `stat -c%m` prints the file's mount root; == its own realpath iff the path
  # IS a mountpoint. (Do NOT use bare `findmnt -T`: it exits 0 + prints the
  # containing-fs SOURCE for every existing path and never yields "none".)
  rp=$(realpath -- "$path" 2>/dev/null) || rp=""
  if [[ -n "$rp" && "$(stat -c%m -- "$rp" 2>/dev/null)" == "$rp" ]]; then
    is_mp=true
  fi
  if [[ -c "$path" ]]; then
    echo "chardevice $is_mp"
  elif [[ "$is_mp" == true ]]; then
    echo "mount $is_mp"
  elif [[ -d "$path" ]]; then
    echo "dir $is_mp"
  elif [[ -f "$path" ]]; then
    echo "regular $is_mp"
  else
    echo "other $is_mp"
  fi
  return 0
}

# Instrument + self-heal the stale git config-write locks that wedge worktree
# creation (e.g., the 2026-07-01 seccomp outage killed git under `unshare` EPERM,
# leaving `.git/config.lock` on the mounted volume; every later `git config` write
# then fails EEXIST — "could not lock config file …: File exists" — forever).
#
# The Concierge agent-sandbox is a BLIND surface (no interactive ls/stat/findmnt,
# and asking the operator is a hard-rule violation), so this sweep IS the only
# diagnostic instrument. For EVERY present lock it emits one grep-able
# SOLEUR_GIT_LOCK_DIAG line on STDOUT (the stream the orchestrating agent greps —
# stderr is invisible under `claude --bg`, mirroring the SOLEUR_FEATURE_PUSH_FAILED
# precedent below) carrying type/owner/perms/mtime/age/mount. It then:
#   - auto-removes ONLY a stale REGULAR lock (a config.lock is created by git via
#     open(O_CREAT|O_EXCL) — always a regular file), age-guarded so an in-flight
#     sub-second writer is never clobbered; clock-skew guard preserves future-dated;
#   - on a non-regular lock (dir/symlink/mount) OR a regular lock whose rm fails
#     (EBUSY/EPERM/EACCES/EROFS), emits a loud SOLEUR_GIT_LOCK_UNREMOVABLE line with
#     the errno/reason and does NOT proceed — it never marches into the doomed
#     `git config` write. Removal of non-regular locks is deferred to the targeted
#     fix this probe informs (auto-`rm -rf` on a blind surface is out of scope).
#
# Returns non-zero iff a config-write lock remained present-and-unremovable, so
# ensure_bare_config can short-circuit before the EEXIST write. GNU-only stat
# (Linux containers + CI ubuntu + dev; mirrors the existing GNU `stat -c%s`).
# Idempotent; safe for parallel sessions — the age-guard, not a flock, is the
# safety mechanism. Every capture is set -e-safe (`|| default` / `if !`) so an
# abort never pre-empts the loud sentinel on the exact case it exists for.
sweep_stale_git_locks() {
  local git_dir="$1"
  local threshold="${2:-60}"   # seconds
  [[ -d "$git_dir" ]] || return 0
  local now lock path mtime age swept=0 unremovable=0
  local ftype owner perms mount rm_err rm_rc rdev whiteout is_mp classify_out
  now=$(date +%s)
  # Scope: ONLY the config-write locks (`config.lock`, `config.worktree.lock`) —
  # the confirmed EEXIST wedge that blocks ensure_bare_config's writes below.
  # Deliberately NOT index.lock / HEAD.lock: on a NON-bare git_dir those are the
  # LIVE working-tree locks a concurrent >60s commit/checkout/rebase legitimately
  # holds (removing one mid-op tears that tenant's index), and they never block a
  # `git config` write, so they add live-clobber risk with zero wedge-fix value.
  # Also NOT the per-worktree lock dirs (.git/worktrees/*/index.lock) — a
  # different failure class (a wedged checkout/rebase) with a larger blast radius.
  for lock in config.lock config.worktree.lock; do
    path="$git_dir/$lock"
    # Node classification is unified in classify_lock_node() (#6186, shared with
    # _config_lock_wedged) so both detectors agree on every node type. It emits
    # "<type> <is_mp>" on one line; split both fields out of the SAME call so the
    # mountpoint flag survives the command substitution's subshell.
    if ! classify_out=$(classify_lock_node "$path"); then
      continue   # missing: nothing present to diagnose
    fi
    read -r ftype is_mp <<<"$classify_out"

    owner=$(stat -c '%u:%g' -- "$path" 2>/dev/null) || owner=unknown
    perms=$(stat -c '%a' -- "$path" 2>/dev/null) || perms=unknown
    mtime=$(stat -c '%Y' -- "$path" 2>/dev/null) || mtime=unknown
    age=unknown
    # Numeric guard: a non-numeric mtime flowing into $(( )) aborts under set -e.
    if [[ "$mtime" =~ ^[0-9]+$ ]]; then age=$(( now - mtime )); fi
    # rdev — GNU stat hex major:minor of a device node; the #5934 substrate
    # discriminator (kernel-grounded, ADR-081): `1:3` ⇒ a bound /dev/null (Phase-2
    # must umount before rm); `0:0` ⇒ an overlay whiteout; other non-zero ⇒ a real
    # mknod device (`rm` clears it). `none` for every non-device type.
    rdev=none
    if [[ "$ftype" == "chardevice" ]]; then
      rdev=$(stat -c '%t:%T' -- "$path" 2>/dev/null) || rdev=unknown
    fi
    mount=none
    if [[ "$ftype" == "mount" ]]; then
      if command -v findmnt >/dev/null 2>&1; then
        mount=$(findmnt -n -o SOURCE -T "$path" 2>/dev/null) || mount=unknown
      else
        mount=findmnt-unavailable
      fi
    elif [[ "$ftype" == "chardevice" && "$is_mp" == true ]]; then
      mount=mountpoint   # bound device node → Phase-2 sweep umounts before rm
    fi
    # Overlay-whiteout alternate form: a ZERO-SIZE REGULAR file bearing the
    # trusted.overlay.whiteout xattr is semantically a whiteout, not an ordinary
    # stale lock — so it must NOT be auto-rm'd as one below. Probe with getfattr when
    # available. NOTE: reading a `trusted.*` xattr needs CAP_SYS_ADMIN, so on the
    # unprivileged blind sandbox this reliably reports `no` (unprobeable); the probe
    # earns its keep under the privileged Phase-2 sweep and in root-run forensics.
    whiteout=no
    if [[ "$ftype" == "regular" ]] && command -v getfattr >/dev/null 2>&1; then
      if getfattr -n trusted.overlay.whiteout --only-values -- "$path" >/dev/null 2>&1; then
        whiteout=yes
      fi
    fi
    # Plain, color-free, STDOUT — color would break the agent's grep.
    echo "SOLEUR_GIT_LOCK_DIAG file=$lock type=$ftype owner=$owner perms=$perms mtime=$mtime age=$age mount=$mount rdev=$rdev whiteout=$whiteout"

    if [[ "$ftype" == "regular" && "$whiteout" != "yes" ]]; then
      # In-flight-writer safety applies ONLY to a regular lock (a real git writer
      # holds a regular config.lock for single-digit ms): remove it only once stale
      # (age >= threshold); fresh AND future-dated (clock skew) are left untouched —
      # the DIAG line above already surfaced them. Arithmetic nested in `if` so a
      # false `(( ))` never trips set -e (mirrors cleanup_merged_worktrees).
      if [[ "$age" =~ ^[0-9]+$ ]] && (( age >= threshold )); then
        rm_err=""; rm_rc=0
        # 2>&1 >/dev/null order is load-bearing: capture stderr, discard stdout.
        # LC_ALL=C pins strerror to English so _rm_errno maps the label reliably
        # under a non-C operator/CI locale (else every failure degrades to OTHER).
        rm_err=$(LC_ALL=C rm -f -- "$path" 2>&1 >/dev/null) || rm_rc=$?
        if (( rm_rc == 0 )); then
          swept=$(( swept + 1 ))   # assignment form, NOT (( swept++ )) — old value 0 -> rc 1 -> set -e abort
        else
          unremovable=1
          echo "SOLEUR_GIT_LOCK_UNREMOVABLE file=$lock type=regular errno=$(_rm_errno "$rm_err") reason=rm-failed hint=\"git config write will fail EEXIST — targeted fix needed\""
        fi
      fi
    elif [[ "$whiteout" == "yes" ]]; then
      # A zero-size REGULAR file carrying trusted.overlay.whiteout is a whiteout, not
      # a real in-flight lock: never auto-rm it on the blind surface (its removal is
      # the privileged Phase-2 sweep's job). Flagged unremovable so ensure_bare_config
      # routes around it, exactly like a non-regular lock. (rdev is `none` for this
      # regular-xattr whiteout form; the type stays `regular` for grep continuity.)
      unremovable=1
      echo "SOLEUR_GIT_LOCK_UNREMOVABLE file=$lock type=regular rdev=$rdev whiteout=yes errno=none reason=overlay-whiteout-regular hint=\"regular-file overlay whiteout — targeted fix required; not auto-removed\""
    else
      # chardevice / dir / symlink / mount / other: a config.lock is created by git
      # via open(O_CREAT|O_EXCL) — ALWAYS a regular file. A non-regular lock is NEVER
      # a legitimate in-flight writer and ALWAYS blocks the git config write (EEXIST)
      # regardless of age, so flag it unremovable UNCONDITIONALLY (no staleness gate
      # — that gate exists only for the regular in-flight-writer case above). Never
      # auto-removed on a blind surface; the DIAG line above carries the forensic
      # detail (type + rdev) to design/scope the privileged Phase-2 substrate fix.
      unremovable=1
      echo "SOLEUR_GIT_LOCK_UNREMOVABLE file=$lock type=$ftype rdev=$rdev errno=none reason=non-regular-lock hint=\"observed non-regular config lock — targeted fix required; not auto-removed\""
    fi
  done
  # Report progress BEFORE the return so a partial sweep (one lock removed, the
  # other stuck) still surfaces its count.
  if (( swept > 0 )); then
    echo -e "${YELLOW}Swept $swept stale git lock file(s) from $git_dir${NC}"
  fi
  (( unremovable == 0 ))   # non-zero iff a config-write lock remained unremovable
}

# _config_lock_wedged <file> — rc 0 (WEDGED) iff "<file>.lock" is PRESENT and
# NON-REGULAR (symlink / dir / mountpoint / character-device / other). This is the
# masked-lock signature the sweep flags reason=non-regular-lock: a genuine git config
# lock is ALWAYS a regular file (git creates it via open(O_CREAT|O_EXCL)), so a
# non-regular lock is never a legitimate in-flight writer and blocks every native
# `git config` write with EEXIST. An ABSENT or REGULAR lock is NOT wedged (rc 1):
# git's native writer either succeeds or legitimately blocks on a real concurrent
# writer. Delegates to classify_lock_node() (#6186) — the SAME precedence
# sweep_stale_git_locks uses — so a bind-mounted REGULAR lock (a mountpoint that
# also passes a bare `-f` test) is classified `mount`, not `regular`, in BOTH
# detectors; before this unification a duplicated `-f`-only check here read that
# node as regular/not-wedged while the sweep flagged it non-regular-lock.
_config_lock_wedged() {
  local lock="$1.lock" classify_out ftype
  classify_out=$(classify_lock_node "$lock") || return 1  # absent -> not wedged
  read -r ftype _ <<<"$classify_out"                      # field 2 (is_mp) unused here
  [[ "$ftype" == "regular" ]] && return 1                 # regular -> real/handled, not the wedge
  return 0                                                # symlink/chardevice/mount/dir/other -> wedged
}

# _config_target_masked <path> — rc 0 (MASKED) iff the RENAME TARGET itself is a
# character-device OR a mountpoint — the #5934 substrate signature. This is the direct
# cause of the verbatim live wedge:
#   mv: cannot move '.git/config.soleur-tmp.N' to '.git/config': Device or resource busy
# where `.git/config` (the target of atomic_git_config's same-dir rename), not merely its
# lock, is a bind-mounted / masked node. Reuses the EXACT `[[ -c ]]` + `stat -c%m`-self
# mountpoint idiom already proven in sweep_stale_git_locks (:187-193): `-c` (which
# dereferences a symlink, so a symlink→/dev/null is caught too) OR realpath is its own
# mount root. A regular file is NEVER masked (`-c` false; `stat -c%m` yields the containing
# fs root, not the file's own path), so this cannot over-trigger on a legitimate config —
# the load-bearing guarantee for the T22 regression (masked LOCK + regular config routes
# around, no false positive). GNU-only stat, consistent with the sweep.
_config_target_masked() {
  local t="$1" rp
  [[ -c "$t" ]] && return 0
  rp=$(realpath -- "$t" 2>/dev/null) || rp=""
  [[ -n "$rp" && "$(stat -c%m -- "$rp" 2>/dev/null)" == "$rp" ]] && return 0
  return 1
}

# atomic_git_config <file> <git-config-args…> — apply a `git config --file <file>`
# mutation without depending on <file>'s native "<file>.lock" when that lock is
# wedged (the #5912 Concierge char-device). The targeted fix for the config.lock
# worktree-creation wedge; composes read-first idempotence with a gated lockless
# writer, and is the sole config-mutation entry point for every write below.
#
# Call-site classes (#7394 added the last two): the shared-config normalization in
# ensure_bare_config; the create-time `core.bare = false` seed into a NEW worktree's
# own `config.worktree`; and the detection-time self-heal that writes the same key
# into an ALREADY-POISONED worktree's `config.worktree`. The latter two target a
# per-worktree admin dir rather than the shared config, so their failure mode is a
# single unusable worktree, never a repo-wide wedge.
#
#   FR2 read-first — a `key value` set whose value already matches, or an `--unset`
#     of an already-absent key, returns 0 with NO write. Reads never acquire
#     "<file>.lock", so this fast path works even while the lock is wedged.
#   FR3 gated writer — CLEAN/absent lock: native `git config` (preserves git's flock
#     serialization for healthy concurrent writers; a real regular lock surfaces its
#     own EEXIST here, the correct back-off). WEDGED (non-regular) lock: redirect
#     git's own INI writer to a same-directory temp copy and atomic-rename over the
#     target. git creates "<temp>.lock" — a clean path distinct from the masked
#     "<file>.lock" — so the write never touches the wedge.
#   TR1/TR2 — cp -p original -> same-dir temp (preserves mode/owner; plain cp
#     perm-drifts), git edits the temp, `mv -f` atomically replaces the target
#     (same-dir rename is atomic; a cross-fs /tmp temp would be a non-atomic
#     copy+unlink).
#   TR3 symlink guard — when <file> is itself a symlink, resolve to its target so the
#     rename preserves the indirection instead of clobbering the link with a regular
#     file.
#
# Parallel-session safety: last-rename-wins can drop a concurrent edit. For SAME-key
# writes every writer converges to the same idempotent value (a lost update is
# redundant, not corrupting). For DISTINCT-key writes by two concurrent lockless
# sessions the result is only EVENTUALLY consistent — an interleave can momentarily
# drop one key, self-healed on the next ensure_bare_config run. Native writers cannot
# race here: under a wedge they EEXIST on the masked lock, so only Soleur's own
# lockless sessions contend. Acceptable under this script's existing age-guard-not-flock
# posture (see sweep_stale_git_locks). GNU-only tooling (cp -p / realpath / mv),
# consistent with the sweep. Returns non-zero (with a loud headless_or_stderr line) on
# any write failure so ensure_bare_config can fail loud instead of proceeding
# half-applied. Self-contained return status (never relies on the caller's `if !`
# context to disarm set -e), so a future bare call site stays safe.
atomic_git_config() {
  local file="$1"; shift

  # --- FR2: read-first idempotence (reads never acquire "<file>.lock") ---
  if [[ "${1:-}" == "--unset" || "${1:-}" == "--unset-all" ]]; then
    # Skip ONLY when the key is truly ABSENT — `--get` rc 1. Measured on git 2.53.0, a
    # MULTI-VALUED key exits rc 0 and prints the LAST value (not rc 2, as this comment
    # claimed before #7394), so it falls through to the writer, which is what we want:
    # `--unset` there exits 5 with a loud "has multiple values", and `--unset-all`
    # succeeds. Only rc 1 means absent. Reads never take the lock.
    #
    # `--unset-all` shares that contract (#7394): the rc-1 absent skip is equally correct
    # for it, and on a multi-valued key the rc-0 fall-through reaches the writer, which is
    # exactly what `--unset-all` is for. Matching only the literal `--unset` was a latent wedge —
    # `--unset-all` fell through to the native writer, and git exits **5** for
    # `--unset-all` on an absent key, so the first caller to use it (the defensive
    # extensions.worktreeConfig removal below) would have failed `create`,
    # `create-for-feature` and `cleanup-merged` on every already-healthy repo.
    local _grc=0
    git config --file "$file" --get "${2:-}" >/dev/null 2>&1 || _grc=$?
    (( _grc == 1 )) && return 0
  elif [[ "$#" -eq 2 && "$1" != --* ]]; then
    local _cur
    _cur=$(git config --file "$file" --get "$1" 2>/dev/null || true)
    [[ "$_cur" == "$2" ]] && return 0
  fi

  # --- D2: masked-TARGET pre-check (BEFORE any write, covering BOTH branches below) ---
  # The #5934 LIVE wedge: `.git/config` — the write TARGET itself, not just its lock — is a
  # char-device/bind-mount masked node, so EVERY write path fails (the native writer's own
  # rename over the target EBUSYs, and so does the lockless same-dir rename at the mv below).
  # Detect it here, AFTER the FR2 read-first fast path (an already-satisfied set/unset still
  # short-circuits with no write, correct even under the mask) but BEFORE the native-vs-
  # lockless decision, so a masked target NEVER reaches a doomed write. Checking "$file"
  # (whose `-c` test dereferences a symlink) covers a symlinked-to-masked config too. Fail
  # loud with the VISIBLE stdout sentinel (a bare echo, NOT headless_or_stderr — the latter's
  # per-PID logfile sink is invisible to the git-lock-marker telemetry scanner; #5934 D1).
  if _config_target_masked "$file"; then
    echo "SOLEUR_GIT_CONFIG_TARGET_MASKED file=$(basename -- "$file") reason=target-bind-mount branch=target-masked-precheck hint=\"config write TARGET is a char-device/bind-mount; rename would EBUSY — host-side pre-seed needed, see #6191,#5934\""
    headless_or_stderr error "atomic_git_config: config TARGET $file is masked (char-device/mountpoint); refusing the doomed write (see SOLEUR_GIT_CONFIG_TARGET_MASKED)."
    return 1
  fi

  # --- FR3: clean/absent lock -> native writer (keeps flock serialization) ---
  # Capture rc explicitly so the function is correct regardless of call context
  # (a bare `atomic_git_config …` call site must not abort at the git line under set -e).
  if ! _config_lock_wedged "$file"; then
    local _nrc=0
    git config --file "$file" "$@" || _nrc=$?
    return "$_nrc"
  fi

  # --- FR3 wedged + TR1/TR2/TR3: lockless temp-copy + same-dir atomic rename ---
  # TR3: resolve a symlinked config to its target so the rename preserves the link.
  local target="$file"
  if [[ -L "$file" ]]; then
    if ! target=$(realpath -- "$file" 2>/dev/null) || [[ -z "$target" ]]; then
      headless_or_stderr error "atomic_git_config: cannot resolve symlinked config $file; refusing lockless write."
      return 1
    fi
  fi
  local dir base tmp
  dir=$(dirname -- "$target")
  base=$(basename -- "$target")
  tmp="$dir/$base.soleur-tmp.$$"   # same-dir temp -> atomic rename; distinct .lock path
  # Seed the temp with current content (or empty when the target is absent),
  # preserving mode/owner via cp -p (TR2).
  if [[ -f "$target" ]]; then
    if ! cp -p -- "$target" "$tmp"; then
      rm -f -- "$tmp" 2>/dev/null || true   # cp can fail mid-copy leaving a partial temp
      headless_or_stderr error "atomic_git_config: cp -p failed for $target."
      return 1
    fi
  elif ! : > "$tmp" 2>/dev/null; then
    headless_or_stderr error "atomic_git_config: cannot create temp $tmp."
    return 1
  fi
  # Edit the temp copy with git's own INI writer (creates a clean "$tmp.lock").
  if ! git config --file "$tmp" "$@"; then
    rm -f -- "$tmp" "$tmp.lock" 2>/dev/null || true
    # Failing to write even the temp copy means git could not create the temp's OWN
    # clean lock ("$tmp.lock") — the strongest in-surface signal that the sandbox
    # masks *.lock as a GLOB, not just literal config.lock (the spec's BLOCKING
    # ASSUMPTION). Emit a DISTINCT stdout sentinel so the next blind-surface session
    # can tell glob-masking apart from the now-fixed single-path wedge (feeds #5934).
    echo "SOLEUR_GIT_LOCK_TEMP_WEDGED file=$base.soleur-tmp type=temp-write-failed reason=lockless-temp-unwritable hint=\"clean temp lock could not be created — sandbox may mask *.lock as a glob; see #5934\""
    headless_or_stderr error "atomic_git_config: git config write to temp failed for $target (temp lock unwritable — possible glob masking)."
    return 1
  fi
  # Defensive re-check on the RESOLVED target immediately before the rename (D2). Guard A
  # above already refuses a masked "$file"; this covers a symlink whose resolved target is
  # masked and any TOCTOU between the two points — so we never attempt the EBUSY-doomed mv.
  if _config_target_masked "$target"; then
    rm -f -- "$tmp" "$tmp.lock" 2>/dev/null || true
    echo "SOLEUR_GIT_CONFIG_TARGET_MASKED file=$base reason=target-bind-mount branch=target-masked-precheck hint=\"resolved rename target is masked; not attempting mv — host-side pre-seed needed, see #6191,#5934\""
    headless_or_stderr error "atomic_git_config: resolved config TARGET $target is masked; refusing the doomed rename."
    return 1
  fi
  # Atomic same-dir rename over the target; never touches the masked "<file>.lock".
  if ! mv -f -- "$tmp" "$target"; then
    rm -f -- "$tmp" "$tmp.lock" 2>/dev/null || true
    # A same-dir rename of a temp we just created failing is overwhelmingly the masked-target
    # EBUSY (the verbatim #5934 error). Emit the VISIBLE stdout sentinel (D1a) so the outcome
    # reaches the telemetry scanner regardless of headless_or_stderr's logfile sink.
    echo "SOLEUR_GIT_CONFIG_TARGET_MASKED file=$base reason=rename-failed branch=target-masked-precheck hint=\"same-dir atomic rename failed (likely EBUSY on a masked target); see #6191,#5934\""
    headless_or_stderr error "atomic_git_config: atomic rename failed for $target."
    return 1
  fi
  rm -f -- "$tmp.lock" 2>/dev/null || true   # defensive: git normally consumes it
  return 0
}

# Make an arbitrary, possibly hostile string safe to interpolate into a
# `key=value` SOLEUR_* marker line (#7408 review).
# Positive ALLOWLIST, never a denylist, capped at 64 chars.
_sanitize_marker_field() {
  local s="${1//[^A-Za-z0-9._-]/_}"
  printf '%s' "${s:0:64}"
}

# --- Unified root resolver & physical direct-child containment (#14419) ------

# Extract the CLI verb from positional args, skipping known global flags.
_extract_cli_verb() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --yes|--update-local-main|--no-install) continue ;;
      *) printf '%s' "$arg"; return 0 ;;
    esac
  done
  printf ''
}

# Collapse trailing slashes while preserving a single "/" and trailing newlines.
# Assigns result to global `_STRIPPED_PATH` (avoiding `$(...)` trailing-LF truncation).
_STRIPPED_PATH=""
_strip_trailing_slashes_to_var() {
  local p="$1"
  while [[ "$p" != "/" && "$p" == */ ]]; do
    p="${p%/}"
  done
  _STRIPPED_PATH="$p"
}

# Return 0 if the path contains LF or CR.
_path_has_crlf() {
  [[ "$1" == *$'\n'* || "$1" == *$'\r'* ]]
}

# _read_output ARRAY DELIM cmd args…: run the command and put its output into ARRAY, one element per record
# (DELIM is $'\n' or '' for NUL). Returns the command's status; ARRAY is filled even then, but a last record
# with no DELIM is dropped: the command died while writing it, and a cut path names another directory
# (`mapfile` would keep it). ARRAY must not be named like a local of this function (`__…`), and job control
# (`set -m`) must be off.
# Use this and never `< <(…)`: that form opens /dev/fd/N, which a hosted session's sandbox does not have (its
# /proc is empty), so `create` died there on its first worktree listing. No temporary file on purpose:
# `cleanup-merged` has to work on a full /tmp.
_read_output() {
  local -n __arr="$1"
  local __delim="$2" __rec __rc=0 __lastpipe
  shift 2
  __arr=()
  __lastpipe="$(shopt -p lastpipe || true)"
  shopt -s lastpipe
  "$@" | while IFS= read -r -d "$__delim" __rec; do __arr+=("$__rec"); done || __rc="${PIPESTATUS[0]}"
  $__lastpipe
  return "$__rc"
}

# Can this shell see running processes? Not in a hosted session's sandbox: its /proc is empty, so every
# session and every owner would look finished, this one too.
_proc_lists_processes() { compgen -G '/proc/[0-9]*' >/dev/null; }

# Resolve an existing absolute directory to its physical canonical path.
# Uses a subshell with CDPATH="" and a trailing sentinel to preserve exact bytes
# (falls back to `realpath -e` when `cd` fails on a `chmod 000` dir lacking +x).
# Optional $2="true" allows CR/LF in the candidate basename (used strictly for
# orphan-reap child canonicalization once S_phys and W_phys are CR/LF-free).
_canon_existing_dir() {
  local p="$1" allow_crlf="${2:-false}"
  [[ -n "$p" && "$p" == /* ]] || return 1
  if [[ "$allow_crlf" != "true" ]]; then
    _path_has_crlf "$p" && return 1
  fi
  [[ -d "$p" ]] || return 1
  local out=""
  if out="$( CDPATH="" cd -P -- "$p" 2>/dev/null && pwd -P && printf x )"; then
    out="${out%$'\nx'}"
  elif command -v realpath >/dev/null 2>&1 && out="$( realpath -e -- "$p" 2>/dev/null && printf x )"; then
    out="${out%$'\nx'}"
  else
    return 1
  fi
  [[ -n "$out" && "$out" == /* && "$out" != "/" ]] || return 1
  if [[ "$allow_crlf" != "true" ]]; then
    _path_has_crlf "$out" && return 1
  fi
  printf '%s' "$out"
}

# Return 0 if an existing non-symlink node is a mountpoint (same-device bind
# mount OR cross-device mount), OR if `stat` fails on an existing path (fail closed).
_is_mountpoint_node() {
  local clean rp parent mp dev pdev
  _strip_trailing_slashes_to_var "$1"
  clean="$_STRIPPED_PATH"
  [[ -n "$clean" ]] || return 0
  # Reject symlinks before probing mountpoint status.
  [[ ! -L "$clean" ]] || return 0
  [[ -e "$clean" ]] || return 1
  if command -v realpath >/dev/null 2>&1; then
    rp="$( realpath -e -- "$clean" 2>/dev/null && printf x )" || return 0
    rp="${rp%$'\nx'}"
  else
    rp="$clean"
  fi
  [[ -n "$rp" && "$rp" == /* ]] || return 0
  parent="${rp%/*}"
  parent="${parent:-/}"
  # Probe 1: GNU stat -c%m (detects same-device bind mounts AND cross-device mounts).
  if mp="$( stat -c%m -- "$rp" 2>/dev/null && printf x )"; then
    mp="${mp%$'\nx'}"
    [[ -n "$mp" ]] || return 0
    [[ "$mp" == "$rp" ]] && return 0
  else
    return 0
  fi
  # Probe 2: cross-device defense-in-depth (st_dev differs from parent).
  if dev="$( stat -c%d -- "$rp" 2>/dev/null )" && pdev="$( stat -c%d -- "$parent" 2>/dev/null )"; then
    [[ -n "$dev" && -n "$pdev" ]] || return 0
    [[ "$dev" != "$pdev" ]] && return 0
  else
    return 0
  fi
  return 1
}

# Return 0 if any component strictly below an already-canonicalized base_phys is
# a symlink, mountpoint, empty segment, ".", or "..".
_has_symlink_or_mountpoint_under() {
  local base_phys="$1" rel="$2"
  [[ -n "$base_phys" && "$base_phys" == /* && -n "$rel" && "$rel" != /* ]] || return 0
  local cur="$base_phys" seg rest="$rel"
  while [[ -n "$rest" ]]; do
    if [[ "$rest" == */* ]]; then
      seg="${rest%%/*}"
      rest="${rest#*/}"
    else
      seg="$rest"
      rest=""
    fi
    [[ -n "$seg" && "$seg" != "." && "$seg" != ".." ]] || return 0
    cur="$cur/$seg"
    [[ -L "$cur" ]] && return 0
    if [[ -e "$cur" ]] && _is_mountpoint_node "$cur"; then
      return 0
    fi
  done
  return 1
}

# Validate a shared-config `soleur.mainworktree` pin against `common_dir_phys`.
# Runs all `git -C` probes with ambient GIT_* env vars cleared so caller env
# cannot spoof validation. Echoes canonical pin path on stdout on success.
_validate_mainworktree_pin() {
  local pin_raw="$1" common_dir_phys="$2" local_root_phys="$3"
  [[ -n "$pin_raw" && "$pin_raw" == /* ]] || return 1
  _path_has_crlf "$pin_raw" && return 1
  local pin_phys
  pin_phys="$(_canon_existing_dir "$pin_raw")" || return 1
  local is_wt="" wt_top_raw="" wt_top_phys="" wt_gdir_raw="" wt_gdir_phys=""
  is_wt="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
    git -C "$pin_phys" rev-parse --is-inside-work-tree 2>/dev/null)" || return 1
  [[ "$is_wt" == "true" ]] || return 1
  wt_top_raw="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
    git -C "$pin_phys" rev-parse --show-toplevel 2>/dev/null)" || return 1
  wt_top_phys="$(_canon_existing_dir "$wt_top_raw")" || return 1
  [[ "$wt_top_phys" == "$pin_phys" ]] || return 1
  wt_gdir_raw="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
    git -C "$pin_phys" rev-parse --absolute-git-dir 2>/dev/null)" || return 1
  wt_gdir_phys="$(_canon_existing_dir "$wt_gdir_raw")" || return 1
  [[ "$wt_gdir_phys" == "$common_dir_phys" ]] || return 1
  if [[ -n "$local_root_phys" && "$pin_phys" == "$local_root_phys" ]]; then
    return 1
  fi
  printf '%s' "$pin_phys"
}

# Persist `soleur.mainworktree` in shared config when creating a worktree from a
# main non-bare checkout. Read-first, non-fatal skip on masked or read-only
# shared config (hosted Concierge #5934 / RO mounts).
_pin_shared_mainworktree() {
  [[ "$SHARED_ROOT_STATE" == "resolved" && "$SHARED_ROOT_KIND" == "main-checkout" ]] || return 0
  [[ -n "$SHARED_ROOT" && -n "$LOCAL_ROOT" && "$SHARED_ROOT" == "$LOCAL_ROOT" ]] || return 0
  local common_raw="" common_phys="" cfg="" cur=""
  common_raw="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  common_phys="$(_canon_existing_dir "$common_raw")" || return 0
  cfg="$common_phys/config"
  cur="$(git config --file "$cfg" --get soleur.mainworktree 2>/dev/null || true)"
  if [[ "$cur" == "$SHARED_ROOT" ]]; then
    return 0
  fi
  if _config_target_masked "$cfg" || [[ ! -w "$common_phys" ]] || { [[ -e "$cfg" ]] && [[ ! -w "$cfg" ]]; }; then
    headless_or_stderr warn "worktree-manager: shared config is masked or read-only; skipping soleur.mainworktree pin"
    return 0
  fi
  atomic_git_config "$cfg" soleur.mainworktree "$SHARED_ROOT" \
    || headless_or_stderr warn "worktree-manager: could not persist soleur.mainworktree pin (non-fatal)"
  return 0
}

# --- Read-only worktree admin directory: see the block above _WT_ENTER_REQUIRED_RC. Defined here because
# the refusal below runs before the rest of this file is read.
# EnterWorktree refuses a second worktree in one session, and the shell cannot leave the first one.
_WT_EXIT_FIRST='If this session already works in a worktree, call ExitWorktree with {"action": "keep"} first.'

# True only when a directory cannot be created under $1 because the file system is read-only.
# Any other failure is "no": the normal path then runs and reports its own error.
_dir_is_readonly() {
  local probe
  if probe="$(LC_ALL=C mktemp -d "$1/.soleur-probe.XXXXXX" 2>&1)"; then
    rmdir "$probe" 2>/dev/null || true
    return 1
  fi
  [[ "$probe" == *"Read-only file system"* ]]
}

# Is `<git-common-dir>/worktrees` read-only? A repository without worktrees has no such directory;
# creating it is the probe then.
_worktree_admin_readonly() {
  local common admin err
  common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  admin="$common/worktrees"
  if [[ ! -d "$admin" ]]; then
    if err="$(LC_ALL=C mkdir "$admin" 2>&1)"; then
      rmdir "$admin" 2>/dev/null || true
      return 1
    fi
    if [[ ! -d "$admin" ]]; then
      [[ "$err" == *"Read-only file system"* ]]
      return
    fi
  fi
  _dir_is_readonly "$admin"
}

# Emit path-free unresolved-root telemetry marker + CPO-aligned path-free stdout
# remedy + detailed stderr.
_emit_root_unresolved() {
  local verb_raw="${1:-}" mode="${2:-refused}"
  local reason="${SHARED_ROOT_REASON:-unresolved}"
  local verb_label="${verb_raw:-list}"
  local verb_safe
  verb_safe="$(_sanitize_marker_field "$verb_label")"
  local reason_safe
  reason_safe="$(_sanitize_marker_field "$reason")"
  echo "SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=$reason_safe verb=$verb_safe mode=$mode"
  case "$reason" in
    mainworktree-unpinned)
      if _worktree_admin_readonly; then
        case "$verb_raw" in
          create|feature|feat|switch|go)
            echo "Remedy: $_WT_EXIT_FIRST Then run the same command from the main checkout."
            ;;
          adopt)
            echo "Remedy: run 'adopt <branch> <create|feature> <main-checkout>' here again. The last argument is the absolute path of this repository's main checkout."
            ;;
          copy-env|env)
            echo "Remedy: run 'adopt <branch> create <main-checkout>' here instead. It copies the environment files too."
            ;;
          *)
            # In degraded mode the verb still runs, so there is nothing to remedy.
            [[ "$mode" != "refused" ]] \
              || echo "Remedy: '$verb_safe' works only from the main checkout. To go on working in this worktree, it is not needed."
            ;;
        esac
      else
        echo "Remedy: non-bare linked worktree has no pinned main checkout (common after upgrade or raw git worktree add / external worktree creation); run 'git config soleur.mainworktree <abs-path-to-main-checkout>', run worktree-manager create once from the main checkout, or if .git/config is masked/read-only run commands from the main checkout."
      fi
      ;;
    mainworktree-pin-invalid)
      echo "Remedy: soleur.mainworktree in shared git config does not point to this repository's main checkout; update it with 'git config soleur.mainworktree <abs-path-to-main-checkout>'."
      ;;
    *)
      echo "Remedy: repository root discovery failed ($reason_safe); verify git repository health from the main checkout before retrying mutating commands."
      ;;
  esac
  if [[ "$mode" == "refused" ]]; then
    echo -e "${RED}Error: Refusing '$verb_safe' — shared worktree root is unresolved ($reason_safe). No files were modified or deleted.${NC}" >&2
  else
    echo -e "${YELLOW}Warning: Running '$verb_safe' in degraded mode — shared worktree root is unresolved ($reason_safe).${NC}" >&2
  fi
}

# Function-entry fail-closed guard for every mutating operation (returns 1, never exits).
_require_resolved_shared_root() {
  local verb="${1:-unknown}"
  if [[ "$SHARED_ROOT_STATE" != "resolved" || -z "$SHARED_ROOT" || -z "$WORKTREE_DIR" ]]; then
    _emit_root_unresolved "$verb" refused
    return 1
  fi
  return 0
}

# Emit path-free containment refusal marker + CPO-C3 no-mutation stdout line + stderr.
_emit_containment_refused() {
  local reason="$1" op="$2" detail="${3:-}"
  local reason_safe op_safe
  reason_safe="$(_sanitize_marker_field "$reason")"
  op_safe="$(_sanitize_marker_field "$op")"
  echo "SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=$reason_safe op=$op_safe"
  echo "No files were modified or deleted; keep .worktrees as a real directory inside the repository (not a symlink or mountpoint)."
  if [[ -n "$detail" ]]; then
    echo -e "${RED}Error: Refusing $op_safe due to worktree containment violation ($reason_safe): $detail${NC}" >&2
  else
    echo -e "${RED}Error: Refusing $op_safe due to worktree containment violation ($reason_safe).${NC}" >&2
  fi
}

# Validate SHARED_ROOT and WORKTREE_DIR immediately before any write/delete.
# Sets _VALIDATED_SHARED_PHYS and _VALIDATED_WORKTREE_DIR_PHYS. Returns 1 on violation.
_validate_shared_worktree_dir() {
  local op="$1"
  if [[ "$SHARED_ROOT_STATE" != "resolved" || -z "$SHARED_ROOT" || -z "$WORKTREE_DIR" ]]; then
    _emit_containment_refused root-unresolved "$op"
    return 1
  fi
  if _path_has_crlf "$SHARED_ROOT" || _path_has_crlf "$WORKTREE_DIR"; then
    _emit_containment_refused worktree-dir-mismatch "$op" "CR/LF in root path"
    return 1
  fi
  local s_phys w_clean w_phys
  if ! s_phys="$(_canon_existing_dir "$SHARED_ROOT")"; then
    _emit_containment_refused root-unresolved "$op" "$SHARED_ROOT"
    return 1
  fi
  _strip_trailing_slashes_to_var "$WORKTREE_DIR"
  w_clean="$_STRIPPED_PATH"
  if [[ "$w_clean" != "$s_phys/$_WT_PARENT" ]]; then
    _emit_containment_refused worktree-dir-mismatch "$op" "$w_clean"
    return 1
  fi
  # Check -L BEFORE -e so both live AND dangling symlinks are caught.
  if [[ -L "$w_clean" ]]; then
    _emit_containment_refused worktree-dir-symlink "$op" "$w_clean"
    return 1
  fi
  if [[ -e "$w_clean" ]]; then
    if [[ ! -d "$w_clean" ]]; then
      _emit_containment_refused worktree-dir-not-dir "$op" "$w_clean"
      return 1
    fi
    if _is_mountpoint_node "$w_clean"; then
      _emit_containment_refused worktree-dir-mountpoint "$op" "$w_clean"
      return 1
    fi
    if ! w_phys="$(_canon_existing_dir "$w_clean")" || [[ "$w_phys" != "$s_phys/$_WT_PARENT" ]]; then
      _emit_containment_refused worktree-dir-canon-mismatch "$op" "$w_clean"
      return 1
    fi
  fi
  _VALIDATED_SHARED_PHYS="$s_phys"
  _VALIDATED_WORKTREE_DIR_PHYS="$s_phys/$_WT_PARENT"
  return 0
}

# Validate that <candidate_path> is a physical direct child of $_VALIDATED_WORKTREE_DIR_PHYS
# with zero symlink/mountpoint components. Sets _VALIDATED_CHILD_PHYS.
# mode: existing | creatable
_validate_worktree_child_path() {
  local op="$1" cand="$2" mode="${3:-existing}"
  _validate_shared_worktree_dir "$op" || return 1
  local w_phys="$_VALIDATED_WORKTREE_DIR_PHYS"
  if [[ -z "$cand" ]]; then
    _emit_containment_refused candidate-outside-root "$op" "empty candidate"
    return 1
  fi
  if [[ "$op" != "orphan-reap" ]] && _path_has_crlf "$cand"; then
    _emit_containment_refused candidate-canon-mismatch "$op" "CR/LF in candidate path"
    return 1
  fi
  local c_clean
  _strip_trailing_slashes_to_var "$cand"
  c_clean="$_STRIPPED_PATH"
  # Normalize an existing direct child registered via a symlinked ancestor strictly ABOVE S_phys
  # (e.g. macOS /tmp -> /private/tmp or symlinked parent root), while still rejecting symlinks at/below S_phys.
  if [[ "$c_clean" != "$w_phys/"* && "$mode" == "existing" && ! -L "$c_clean" && "$c_clean" == */* ]]; then
    local _p_raw="${c_clean%/*}" _b_raw="${c_clean##*/}" _p_phys=""
    if [[ ! -L "$_p_raw" && "${_p_raw##*/}" == ".worktrees" && -n "$_b_raw" && "$_b_raw" != "." && "$_b_raw" != ".." ]]; then
      if _p_phys="$(_canon_existing_dir "$_p_raw" 2>/dev/null)" && [[ "$_p_phys" == "$w_phys" ]]; then
        c_clean="$w_phys/$_b_raw"
      fi
    fi
  fi
  if [[ "$c_clean" == "$w_phys" || "$c_clean" != "$w_phys/"* ]]; then
    _emit_containment_refused candidate-outside-root "$op" "$c_clean"
    return 1
  fi
  local base="${c_clean#"$w_phys"/}"
  if [[ -z "$base" || "$base" == "." || "$base" == ".." || "$base" == */* ]]; then
    _emit_containment_refused candidate-not-direct-child "$op" "$c_clean"
    return 1
  fi
  # Check -L BEFORE -e so both live AND dangling symlinks are rejected.
  if [[ -L "$c_clean" ]]; then
    _emit_containment_refused candidate-symlink "$op" "$c_clean"
    return 1
  fi
  if [[ "$mode" == "existing" || -e "$c_clean" ]]; then
    if [[ ! -d "$c_clean" ]]; then
      _emit_containment_refused candidate-not-dir "$op" "$c_clean"
      return 1
    fi
    # The sandbox binds the directory a session works in, so an adopted worktree is a mountpoint there.
    # The check protects recursive deletion, and adopt deletes nothing.
    if [[ "$_WT_ADOPTING" != "true" ]] && _is_mountpoint_node "$c_clean"; then
      _emit_containment_refused candidate-mountpoint "$op" "$c_clean"
      return 1
    fi
    local parent_raw="${c_clean%/*}" parent_phys c_phys
    if ! parent_phys="$(_canon_existing_dir "$parent_raw")" || [[ "$parent_phys" != "$w_phys" ]]; then
      _emit_containment_refused candidate-parent-mismatch "$op" "$c_clean"
      return 1
    fi
    local allow_crlf=false
    [[ "$op" == "orphan-reap" ]] && allow_crlf=true
    if ! c_phys="$(_canon_existing_dir "$c_clean" "$allow_crlf" && printf x)"; then
      _emit_containment_refused candidate-canon-mismatch "$op" "$c_clean"
      return 1
    fi
    c_phys="${c_phys%x}"
    if [[ "$c_phys" != "$w_phys/$base" ]]; then
      _emit_containment_refused candidate-canon-mismatch "$op" "$c_clean"
      return 1
    fi
  fi
  _VALIDATED_CHILD_PHYS="$w_phys/$base"
  return 0
}

# Unified two-root resolver. Populates LOCAL_ROOT, SHARED_ROOT, SHARED_ROOT_STATE,
# SHARED_ROOT_KIND, SHARED_ROOT_REASON, GIT_ROOT, and WORKTREE_DIR.
# Never guesses from admin-dir suffixes and never falls back to $PWD on error.
_resolve_worktree_roots() {
  LOCAL_ROOT=""
  SHARED_ROOT=""
  SHARED_ROOT_STATE="unresolved"
  SHARED_ROOT_KIND="unresolved"
  SHARED_ROOT_REASON=""
  GIT_ROOT=""
  WORKTREE_DIR=""

  # Branch A: degraded or failed self-heal stays unresolved.
  if [[ "$_SELFHEAL_DEGRADED" == "true" || "$_SELFHEAL_FAILED" == "true" ]]; then
    SHARED_ROOT_REASON="${_SELFHEAL_REASON:-selfheal-failed}"
    return 0
  fi

  # Re-probe inside-work-tree after self-heal.
  local in_wt_raw="" in_wt_rc=0
  in_wt_raw="$(git rev-parse --is-inside-work-tree 2>/dev/null)" || in_wt_rc=$?
  if (( in_wt_rc == 0 )) && [[ "$in_wt_raw" == "true" ]]; then
    IS_IN_WORKTREE=true
  else
    IS_IN_WORKTREE=false
  fi

  local local_top_raw="" local_top_phys="" local_top_rc=0
  if [[ "$IS_IN_WORKTREE" == "true" ]]; then
    local_top_raw="$(git rev-parse --show-toplevel 2>/dev/null)" || local_top_rc=$?
    if (( local_top_rc != 0 )) || [[ -z "$local_top_raw" ]]; then
      SHARED_ROOT_REASON="toplevel-query-failed"
      return 0
    fi
    if ! local_top_phys="$(_canon_existing_dir "$local_top_raw")"; then
      SHARED_ROOT_REASON="path-invalid"
      return 0
    fi
    LOCAL_ROOT="$local_top_phys"
    GIT_ROOT="$local_top_phys"
  fi

  local wt_gitdir_raw="" wt_gitdir_phys="" wt_gitdir_rc=0
  wt_gitdir_raw="$(git rev-parse --absolute-git-dir 2>/dev/null)" || wt_gitdir_rc=$?
  if (( wt_gitdir_rc != 0 )) || [[ -z "$wt_gitdir_raw" ]]; then
    SHARED_ROOT_REASON="gitdir-query-failed"
    return 0
  fi
  if ! wt_gitdir_phys="$(_canon_existing_dir "$wt_gitdir_raw")"; then
    SHARED_ROOT_REASON="path-invalid"
    return 0
  fi

  local common_raw="" common_phys="" common_rc=0
  common_raw="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || common_rc=$?
  if (( common_rc != 0 )) || [[ -z "$common_raw" ]]; then
    SHARED_ROOT_REASON="commondir-query-failed"
    return 0
  fi
  if ! common_phys="$(_canon_existing_dir "$common_raw")"; then
    SHARED_ROOT_REASON="path-invalid"
    return 0
  fi
  _common_dir="$common_phys"

  # Parse `git worktree list --porcelain -z` with explicit exit status capture.
  local -a _recs=()
  local _porcelain_rc=0 _rec="" _cur_wt="" _cur_bare=false
  local _wt_count=0 _bare_wt_raw=""
  _read_output _recs '' git worktree list --porcelain -z 2>/dev/null || _porcelain_rc=$?
  for _rec in "${_recs[@]}"; do
    if [[ -z "$_rec" ]]; then
      if [[ -n "$_cur_wt" && "$_cur_bare" == "true" && -z "$_bare_wt_raw" ]]; then
        _bare_wt_raw="$_cur_wt"
      fi
      _cur_wt=""
      _cur_bare=false
      continue
    fi
    if [[ "$_rec" == "worktree "* ]]; then
      _cur_wt="${_rec#worktree }"
      _wt_count=$((_wt_count + 1))
    elif [[ "$_rec" == "bare" ]]; then
      _cur_bare=true
    fi
  done
  if [[ -n "$_cur_wt" && "$_cur_bare" == "true" && -z "$_bare_wt_raw" ]]; then
    _bare_wt_raw="$_cur_wt"
  fi
  if (( _porcelain_rc != 0 )); then
    SHARED_ROOT_REASON="porcelain-query-failed"
    return 0
  fi
  if (( _wt_count == 0 )); then
    SHARED_ROOT_REASON="porcelain-empty"
    return 0
  fi

  # Branch C (evaluated BEFORE Branch B): Non-bare main checkout (normal clone,
  # hosted Concierge masked `.git/config` #5934, or `--separate-git-dir` main checkout).
  # A checkout inside a work tree whose gitdir equals its common dir is NEVER bare.
  if [[ "$IS_IN_WORKTREE" == "true" && "$wt_gitdir_phys" == "$common_phys" ]]; then
    LOCAL_ROOT="$local_top_phys"
    GIT_ROOT="$local_top_phys"
    SHARED_ROOT="$local_top_phys"
    SHARED_ROOT_KIND="main-checkout"
    SHARED_ROOT_STATE="resolved"
    WORKTREE_DIR="$SHARED_ROOT/.worktrees"
    return 0
  fi

  # Check whether common_dir itself is bare from shared config files first — never
  # trust `git -C "$common_phys" rev-parse --is-bare-repository` on a `*/.git` dir
  # or masked `.git/config` (where git defaults core.bare to true inside `.git`).
  local common_is_bare=false common_bare_raw="" common_bare_rc=0
  if [[ "$(git config --file "$common_phys/config" --type=bool --get core.bare 2>/dev/null || true)" == "true" ]]; then
    common_is_bare=true
  elif [[ "$(git config --file "$common_phys/config" --type=bool --get extensions.worktreeConfig 2>/dev/null || true)" == "true" ]] \
    && [[ "$(git config --file "$common_phys/config.worktree" --type=bool --get core.bare 2>/dev/null || true)" == "true" ]]; then
    common_is_bare=true
  elif [[ "$common_phys" != */.git ]] && ! _config_target_masked "$common_phys/config"; then
    common_bare_raw="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
      git -C "$common_phys" rev-parse --is-bare-repository 2>/dev/null)" || common_bare_rc=$?
    if (( common_bare_rc == 0 )) && [[ "$common_bare_raw" == "true" ]]; then
      common_is_bare=true
    fi
  fi

  # When common_dir is bare (`core.bare=true`) AND we are in a linked worktree with
  # `extensions.worktreeConfig=true` + per-worktree `core.bare=false` (self-healed
  # poisoned worktree), CWD's `git worktree list --porcelain -z` inherits the
  # worktree's `core.bare=false` and omits `bare` from the main record. Re-querying
  # `-C "$common_phys"` evaluates the main record against the shared bare config.
  if [[ "$common_is_bare" == "true" && -z "$_bare_wt_raw" ]]; then
    local -a _crecs=()
    local _cprc=0 _crec="" _ccur_wt="" _ccur_bare=false
    _read_output _crecs '' env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
      git -C "$common_phys" worktree list --porcelain -z 2>/dev/null || _cprc=$?
    for _crec in "${_crecs[@]}"; do
      if [[ -z "$_crec" ]]; then
        if [[ -n "$_ccur_wt" && "$_ccur_bare" == "true" && -z "$_bare_wt_raw" ]]; then
          _bare_wt_raw="$_ccur_wt"
        fi
        _ccur_wt=""
        _ccur_bare=false
        continue
      fi
      if [[ "$_crec" == "worktree "* ]]; then
        _ccur_wt="${_crec#worktree }"
      elif [[ "$_crec" == "bare" ]]; then
        _ccur_bare=true
      fi
    done
    if [[ -n "$_ccur_wt" && "$_ccur_bare" == "true" && -z "$_bare_wt_raw" ]]; then
      _bare_wt_raw="$_ccur_wt"
    fi
    if (( _cprc != 0 )); then
      SHARED_ROOT_REASON="porcelain-query-failed"
      return 0
    fi
  fi

  # Branch B: Bare repository (genuine bare or bare-in-.git, from bare root or linked worktree).
  if [[ -n "$_bare_wt_raw" && "$common_is_bare" == "true" ]]; then
    local b_phys=""
    if ! b_phys="$(_canon_existing_dir "$_bare_wt_raw")"; then
      SHARED_ROOT_REASON="path-invalid"
      return 0
    fi
    if [[ "$b_phys" == "$common_phys" ]]; then
      SHARED_ROOT_KIND="genuine-bare"
    elif [[ "$common_phys" == "$b_phys/.git" && -d "$b_phys/.git" && ! -L "$b_phys/.git" ]]; then
      SHARED_ROOT_KIND="bare-in-dotgit"
    else
      SHARED_ROOT_REASON="bare-porcelain-mismatch"
      return 0
    fi
    IS_BARE=true
    SHARED_ROOT="$b_phys"
    GIT_ROOT="$b_phys"
    if [[ "$IS_IN_WORKTREE" == "true" && -n "$local_top_phys" ]]; then
      LOCAL_ROOT="$local_top_phys"
    else
      LOCAL_ROOT="$b_phys"
    fi
    SHARED_ROOT_STATE="resolved"
    WORKTREE_DIR="$SHARED_ROOT/.worktrees"
    return 0
  fi

  # Branch D: Non-bare linked worktree (normal clone, --separate-git-dir, or clean core.bare=false).
  if [[ "$IS_IN_WORKTREE" == "true" && "$wt_gitdir_phys" != "$common_phys" ]]; then
    LOCAL_ROOT="$local_top_phys"
    GIT_ROOT="$local_top_phys"
    local pin_raw="" pin_rc=0 pin_phys=""
    pin_raw="$(git config --file "$common_phys/config" --get soleur.mainworktree 2>/dev/null)" || pin_rc=$?
    if (( pin_rc != 0 )) || [[ -z "$pin_raw" ]]; then
      SHARED_ROOT_REASON="mainworktree-unpinned"
      return 0
    fi
    if ! pin_phys="$(_validate_mainworktree_pin "$pin_raw" "$common_phys" "$local_top_phys")"; then
      SHARED_ROOT_REASON="mainworktree-pin-invalid"
      return 0
    fi
    SHARED_ROOT="$pin_phys"
    SHARED_ROOT_KIND="main-checkout"
    SHARED_ROOT_STATE="resolved"
    WORKTREE_DIR="$SHARED_ROOT/.worktrees"
    return 0
  fi

  # Branch E: Anything else (e.g. CWD inside a non-bare .git admin dir, or bare mismatch).
  if [[ "$IS_IN_WORKTREE" != "true" ]]; then
    SHARED_ROOT_REASON="inside-git-dir"
  else
    SHARED_ROOT_REASON="bare-porcelain-mismatch"
  fi
  return 0
}

# _selfheal_bare_worktree_override — recover THIS worktree when it is being reported as
# bare (#7394, Phase 5).
#
# The create-path normalization above cannot help a worktree that ALREADY exists: the
# operator's worktrees were created while the poisoning pair was live, so every one of
# them is wedged until something writes `bare = false` into its own config.worktree.
# This runs at detection time, so the CURRENT worktree becomes usable immediately rather
# than waiting for the next session-start `cleanup-merged` (which is an AGENTS.md gate,
# not a hook, and the learnings corpus records it being skipped).
#
# Fires ONLY on a two-way conjunction, so it can never touch a genuine bare root or a
# normal clone:
#   (1) git reports `--is-bare-repository` = true from HERE — the cheap discriminator,
#       already computed at init, and the one a HEALTHY worktree fails;
#   (2) this CWD's gitdir resolves under `<git-common-dir>/worktrees/` — it is a linked
#       worktree of THIS repo, which a bare root and a normal clone are not.
#
# ORDER IS LOAD-BEARING: (1) is tested first because a healthy linked worktree — the modal
# case, where every agent session lives — satisfies (2), so testing (2) first made every
# invocation of every subcommand pay 3 `git rev-parse` subprocesses to learn nothing.
#
# BLAST RADIUS IS EXACTLY ONE WORKTREE. The write targets this worktree's own
# config.worktree and the SHARED config is never touched — a shared-config write here
# would silently re-shape every sibling worktree from a code path that runs on every
# single invocation of this script. (The repo-wide normalization lives in
# `ensure_bare_config`, which runs only from create/create-for-feature/cleanup-merged.)
_selfheal_bare_worktree_override() {
  # (1) cheap discriminator first, reusing the value the init block already computed.
  [[ "$_CWD_IS_BARE" == "true" ]] || return 0

  # (2) the gitdir must live under <git-common-dir>/worktrees/.
  local wt_gitdir common_dir
  wt_gitdir="$(git rev-parse --absolute-git-dir 2>/dev/null || true)"
  common_dir="${_common_dir:-$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)}"
  if [[ -z "$wt_gitdir" || -z "$common_dir" ]]; then
    # git could not answer, yet (1) says this repo reads as bare. That is a DEGRADED
    # measurement, not a healthy worktree, and it is exactly the mask-degradation class
    # this file has hardened against twice. Never silently indistinguishable from health.
    _SELFHEAL_DEGRADED=true
    _SELFHEAL_REASON="selfheal-skipped"
    echo "SOLEUR_GIT_BARE_SELFHEAL worktree=$(basename -- "$PWD") reason=gitdir-unresolved git_version=$GIT_VERSION branch=skipped"
    return 0
  fi
  if ! wt_gitdir="$(_canon_existing_dir "$wt_gitdir")"; then
    _SELFHEAL_DEGRADED=true
    _SELFHEAL_REASON="selfheal-skipped"
    echo "SOLEUR_GIT_BARE_SELFHEAL worktree=$(basename -- "$PWD") reason=gitdir-unresolved git_version=$GIT_VERSION branch=skipped"
    return 0
  fi
  if ! common_dir="$(_canon_existing_dir "$common_dir")"; then
    _SELFHEAL_DEGRADED=true
    _SELFHEAL_REASON="selfheal-skipped"
    echo "SOLEUR_GIT_BARE_SELFHEAL worktree=$(basename -- "$PWD") reason=commondir-unresolved git_version=$GIT_VERSION branch=skipped"
    return 0
  fi
  [[ "$wt_gitdir" == "$common_dir/worktrees/"* ]] || return 0

  local wt_name target
  wt_name="$(basename -- "$wt_gitdir")"
  target="$wt_gitdir/config.worktree"

  # A symlinked target would write THROUGH to whatever it points at — refuse rather than follow.
  if [[ -L "$target" ]]; then
    _SELFHEAL_DEGRADED=true
    _SELFHEAL_FAILED=true
    _SELFHEAL_REASON="selfheal-failed"
    echo "SOLEUR_GIT_BARE_SELFHEAL worktree=$wt_name git_dir=$wt_gitdir reason=config-worktree-symlink git_version=$GIT_VERSION branch=failed"
    echo -e "${RED}Error: this worktree's config.worktree is a symlink; refusing to write through it.${NC}" >&2
    echo -e "${YELLOW}Could not write: $target${NC}" >&2
    echo -e "${YELLOW}Likely causes: a stray link left by a previous tool, or a hand-edited admin directory.${NC}" >&2
    echo -e "${YELLOW}Next step: run  ls -l '$target'  and remove the link, then re-run this command.${NC}" >&2
    return 1
  fi

  if atomic_git_config "$target" core.bare false; then
    # Re-PROBE before claiming recovery, or `branch=ok` names an outcome nothing measured.
    if [[ "$(git rev-parse --is-bare-repository 2>/dev/null || true)" == "true" ]]; then
      _SELFHEAL_DEGRADED=true
      _SELFHEAL_FAILED=true
      _SELFHEAL_REASON="selfheal-failed"
      echo "SOLEUR_GIT_BARE_SELFHEAL worktree=$wt_name git_dir=$wt_gitdir reason=write-ineffective git_version=$GIT_VERSION branch=failed"
      echo -e "${RED}Error: this worktree still reports as bare after the fix was written.${NC}" >&2
      echo -e "${YELLOW}Could not write: $target${NC}" >&2
      echo -e "${YELLOW}Likely causes: the file was written but something else re-bares this worktree, or the repository layout is unexpected.${NC}" >&2
      echo -e "${YELLOW}Next step: run  git -C '$PWD' config --list --show-origin | grep core.bare  to find the winning value.${NC}" >&2
      return 1
    fi
    echo "SOLEUR_GIT_BARE_SELFHEAL worktree=$wt_name git_dir=$wt_gitdir git_version=$GIT_VERSION branch=ok"
    # NEVER DOWNGRADE a known-true IS_BARE. Upgrade-only, mirroring the init block.
    IS_IN_WORKTREE=false
    if [[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" == "true" ]]; then
      IS_IN_WORKTREE=true
    fi
    if [[ "$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
      git -C "$common_dir" rev-parse --is-bare-repository 2>/dev/null || true)" == "true" ]]; then
      IS_BARE=true
    fi
    return 0
  fi

  # [R5] Fail LOUD and ACTIONABLE.
  _SELFHEAL_DEGRADED=true
  _SELFHEAL_FAILED=true
  _SELFHEAL_REASON="selfheal-failed"
  echo "SOLEUR_GIT_BARE_SELFHEAL worktree=$wt_name git_dir=$wt_gitdir reason=config-worktree-unwritable git_version=$GIT_VERSION branch=failed"
  echo -e "${RED}Error: this worktree is being reported as bare, and the fix could not be written.${NC}" >&2
  echo -e "${YELLOW}Could not write: $target${NC}" >&2
  echo -e "${YELLOW}Likely causes: no write permission on that directory, wrong ownership, a read-only mount, or the disk being full.${NC}" >&2
  echo -e "${YELLOW}Next step: run  ls -ld '$wt_gitdir'  and make it writable by you (e.g. chmod u+w), then re-run this command.${NC}" >&2
  return 1
}
_selfheal_bare_worktree_override || true
# Compute LOCAL_ROOT / SHARED_ROOT / GIT_ROOT / WORKTREE_DIR ONCE on healed state.
_resolve_worktree_roots
_INIT_CLI_VERB="$(_extract_cli_verb "$@")"
if [[ "$SHARED_ROOT_STATE" != "resolved" && ( "${BASH_SOURCE[0]}" == "${0}" || "$_SELFHEAL_FAILED" == "true" ) ]]; then
  case "$_INIT_CLI_VERB" in
    list|ls|help|space-report|"")
      if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
        _emit_root_unresolved "$_INIT_CLI_VERB" degraded
      fi
      ;;
    draft-pr|adopt|create|feature|feat)
      # create and feature refuse by themselves, after a check that needs their argument (_inside_worktree_of).
      # adopt takes the main checkout as an argument and validates it as the pin is validated.
      # draft-pr operates strictly on LOCAL_ROOT (current branch + remote/gh); it never reads or
      # writes SHARED_ROOT, .worktrees/, .gitignore, or .env*. Allow it on unpinned/invalid-pin
      # linked worktrees when LOCAL_ROOT is valid, while still failing closed on git-discovery faults.
      if [[ "$IS_IN_WORKTREE" != "true" || -z "$LOCAL_ROOT" || "$SHARED_ROOT_REASON" != mainworktree-* ]]; then
        if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
          _emit_root_unresolved "$_INIT_CLI_VERB" refused
        fi
        exit 1
      fi
      ;;
    *)
      if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
        # No cleanup can finish in this sandbox, so a session inside a worktree need not leave it to be told that.
        if [[ "$_INIT_CLI_VERB" =~ ^(cleanup|clean|cleanup-merged)$ ]] && _worktree_admin_readonly; then
          echo "SOLEUR_WORKTREE_CLEANUP_SKIPPED reason=admin-readonly"
          exit 0
        fi
        _emit_root_unresolved "$_INIT_CLI_VERB" refused
      fi
      exit 1
      ;;
  esac
fi

# Normalize a bare repo's SHARED config so per-worktree core.bare resolution is never
# engaged (#7394 — polarity reversed; the previous header described the opposite fix).
#
# What it now guarantees on a repo whose shared config has core.bare=true:
#   1. extensions.worktreeConfig is ABSENT — this is the key that makes git resolve
#      core.bare per-worktree, and it is the half of the pair that wedges worktrees.
#   2. core.bare stays IN the shared config — removing it (the issue's hand workaround)
#      makes the bare ROOT report as a normal working tree (fact 7).
#   3. stale core.worktree is removed — orthogonal, retained from the previous behaviour.
#
# The old header claimed it "fixes TWO broken states … core.bare must ONLY exist in
# .git/config.worktree". That prescription is what created the wedge; see the file header.
# Called before AND after git worktree add. Safe for parallel sessions: every operation is
# idempotent, and on an already-healthy repo (extension absent or explicitly false, no
# stale core.worktree) it performs ZERO writes.
ensure_bare_config() {
  local git_dir="$GIT_ROOT/.git"
  # Only relevant for bare repos (git dir IS the repo root)
  if [[ ! -d "$git_dir" ]]; then
    git_dir="$GIT_ROOT"
  fi
  # Mask-robust root fallback (#5934 D3 follow-up). Under the Concierge char-device config
  # mask, GIT_ROOT can resolve two ways, BOTH of which misdirect git_dir: it may resolve
  # EMPTY (`--show-toplevel` returns nothing → git_dir collapses to "", shared_config becomes
  # "/config"); or, because `--is-bare-repository` DEGRADES to a false "true" at init, the top
  # of this script recomputes GIT_ROOT from `--absolute-git-dir`/`--git-common-dir` to the
  # RELATIVE string ".git" (non-empty → git_dir collapses to ".git", which has NO slash, so the
  # config-content guard below reads a bogus path → the bare surgery misfires and wedges,
  # telemetry branch=target-masked-precheck/bare-fail). The predecessor D3 fix (merged
  # 2026-07-07) gated this fallback on `-z "$GIT_ROOT"`, so it caught only the EMPTY case and
  # MISSED the relative-".git" case. The mask-proof invariant: a corrupted GIT_ROOT is ALWAYS
  # non-absolute (empty or a relative ".git"), while a LEGITIMATE GIT_ROOT — bare or non-bare —
  # is always an absolute path. create_worktree runs from the workspace root, so recover git_dir
  # from the ABSOLUTE $PWD/.git whenever GIT_ROOT is non-absolute (a pure filesystem fact that
  # does NOT read the masked config), so the config-content guard below sees a real path for BOTH the empty and
  # the relative-".git" cases. Gating on `$GIT_ROOT != /*` (not unconditional) preserves the
  # genuine-bare path: a real bare repo carries an ABSOLUTE GIT_ROOT → fallback stays inert →
  # its surgery still runs even if the invoking CWD happens to be an unrelated non-bare checkout.
  # Genuine bare repos also have no `.git` subdir and linked worktrees carry `.git` as a FILE
  # (both `-d` false), so the fallback also stays inert there when GIT_ROOT is legitimately set.
  if [[ "$GIT_ROOT" != /* && -d "$PWD/.git" ]]; then
    git_dir="$PWD/.git"
  fi

  # Self-heal: sweep BEFORE the config writes below for its diagnostics + stale
  # REGULAR-lock removal (the 2026-07-01 outage class). Runs on EVERY repo (bare or
  # normal) — it writes NO config, only removes stale regular locks and emits the
  # blind-surface SOLEUR_GIT_LOCK_* forensic — so it stays ABOVE the non-bare guard
  # below. A NON-REGULAR (masked) lock is NO LONGER fatal here — atomic_git_config
  # routes every write below around it via a lockless temp-copy+rename (#5912). So we
  # intentionally ignore the sweep's non-zero return: the per-write gate in
  # atomic_git_config makes the correct native-vs-lockless choice, and a genuinely
  # stuck REGULAR lock (a real in-flight writer) still surfaces as a native `git config`
  # EEXIST failure from atomic_git_config's clean-lock branch. `|| true` disarms set -e.
  sweep_stale_git_locks "$git_dir" || true

  # NON-BARE GUARD (#6184 → #5934, hardened round 6; polarity reversed round 7 / #7394).
  # Everything BELOW is a BARE-repo accommodation. It used to ENABLE
  # extensions.worktreeConfig on the theory that doing so steered `git worktree add`'s
  # shared-config writes onto a per-worktree file; measured on git 2.53.0 that is backwards
  # — enabling it is what makes a linked worktree fall back to core.bare=true from the
  # shared config and report as bare (see the file header). The accommodation is now the
  # REMOVAL of that key.
  #
  # A NORMAL working clone (the Concierge workspace layout, core.bare=false) still needs
  # none of it — `git worktree add` writes only to `.git/worktrees/<id>/`. And enabling
  # worktreeConfig FORCES git to read `.git/config.worktree`, which in the agent sandbox is
  # an unreadable /dev/null char device → `fatal: … Permission denied` on EVERY git command.
  # That hazard is now structurally unreachable from here, since nothing enables the key.
  # So: proceed ONLY when the repo is DEFINITIVELY bare; default to SKIP.
  #
  # ROUND-6 root cause (#5934, operator-CONFIRMED non-bare workspace): the round-5 guard
  # trusted `git rev-parse --is-bare-repository`, but under the char-device config mask that
  # command DEGRADES — it (and `--show-toplevel`, → GIT_ROOT="") must read the masked
  # `.git/config`, and can report a false "true" — so the guard fell through to the surgery
  # on a NON-bare clone and wedged the config write at the give-up below. Round 6's fix was
  # to detect non-bare by a PURE FILESYSTEM fact that never reads the masked config —
  # `git_dir` is a `.git` DIRECTORY — and SKIP there.
  #
  # ROUND-7 (#7394): that filesystem fact is not the discriminator it was taken for. There
  # is a THIRD surface round 6 did not enumerate — a BARE repo STORED IN a `.git`
  # subdirectory (the operator's own CLI clone, ADR-099 row 3): `<root>/.git` is a real
  # DIRECTORY *and* `core.bare = true`. The shape test matches it, so everything below was
  # DEAD CODE on that layout and nothing ever broke the config pair that wedges worktrees.
  # `[[ -d <root>/.git ]]` cannot tell row 2 (normal clone) from row 3's root, because both
  # are a `.git` directory — the distinguishing fact is the CONTENT of the config, not the
  # SHAPE of the gitdir.
  #
  # So: decide on `core.bare` read out of the shared config FILE, and STILL DEFAULT TO SKIP.
  # Reading the file directly (rather than `git rev-parse`) is what preserves the round-6
  # mask protection: under the char-device mask this read degrades to EMPTY with a non-zero
  # rc, which is not the literal `true` required to fall through, so a masked repo takes the
  # SAME skip branch it took before. Every other outcome — absent, `false`, a non-zero rc —
  # also skips. Only an unambiguous `true` proceeds to git's authoritative check below.
  #
  # NOT gated on `core.repositoryformatversion` (fact 2): a bare repo created before the
  # extension era carries version 0, so requiring 1 would re-introduce a shape test that
  # misses exactly the repos most likely to be poisoned.
  local _shared_bare="" _shared_ext_probe="" _root_wt_bare=""
  _shared_bare="$(git config --file "$git_dir/config" --get --type=bool core.bare 2>/dev/null || true)"
  _shared_ext_probe="$(git config --file "$git_dir/config" --get extensions.worktreeConfig 2>/dev/null || true)"
  _root_wt_bare="$(git config --file "$git_dir/config.worktree" --get --type=bool core.bare 2>/dev/null || true)"

  # THE RETIRED-POLARITY END STATE (#7394 review). Deciding solely on `core.bare == true`
  # would skip the exact population the PREVIOUS release created: the old code UNSET shared
  # `core.bare` and left `extensions.worktreeConfig` on, so those repos read `core.bare`
  # ABSENT here and would never be healed — permanently poisoned, and one ordinary
  # `git config core.bare true` away from re-baring every worktree at once. The issue's own
  # documented hand workaround produces the same shape. So ALSO fall through when the
  # extension is present at all.
  #
  # Both probes are FILE reads, so the #5934 mask protection is preserved by construction:
  # a masked config degrades to empty for BOTH, neither condition holds, and a masked repo
  # takes the same SKIP it always took.
  if [[ "$_shared_bare" != "true" && -z "$_shared_ext_probe" ]]; then
    # Effectively NON-BARE (or unreadable) → the bare surgery is unneeded and native
    # `git worktree add` (writing only to .git/worktrees/<id>/, never the masked .git/config)
    # proceeds. If the config family IS masked, emit a BENIGN diagnostic (mirrored, NOT
    # paged) so telemetry shows the graceful-degrade path fired — branch=non-bare-skip.
    if _config_target_masked "$git_dir/config" || _config_target_masked "$git_dir/config.worktree"; then
      # A masked read cannot say "non-bare" — it says NOTHING, so the old `reason=non-bare-skip`
      # text asserted something this branch cannot know. Report the honest reason instead.
      #
      # DELIBERATELY NOT ESCALATED TO A WEDGE. Review proposed consulting
      # `git rev-parse --is-bare-repository` here and failing loud when it says bare, so a
      # genuinely-bare-repo-under-mask stops returning a silent 0. Implemented and REVERTED:
      # under this exact degradation `GIT_ROOT` is the RELATIVE string `.git`, and
      # `git -C .git rev-parse --is-bare-repository` reports **true** for ANY normal clone,
      # because a `.git` directory looks like a bare repo from the inside. Escalating on that
      # re-opens the #5934 D3 wedge on the Concierge workspace — the production surface —
      # which this file has now fixed twice (Test 24 pins it). Trading a live wedge on the
      # common surface for observability on a rare one is the wrong direction, so the
      # ambiguity is REPORTED rather than acted on.
      echo "SOLEUR_GIT_CONFIG_MASK_SKIP file=config reason=masked-cannot-determine branch=non-bare-skip hint=\"masked .git/config: bare-ness is unmeasurable here, so the surgery is skipped. If this repo IS bare, its shared config needs a host-side pre-seed before the bwrap mask — see #6191,#5934\""
    fi
    # Otherwise the guard declined to act. Say so — "the normalization ran and found nothing
    # to do" and "the guard never ran" being indistinguishable in telemetry is precisely how
    # the round-6 guard stayed dead code for months. Mirrored, not paged.
    echo "SOLEUR_GIT_BARE_POISON git_dir=$git_dir shared_bare=${_shared_bare:-absent} extension=${_shared_ext_probe:-absent} git_version=$GIT_VERSION branch=guard-skip"
    return 0
  fi
  # The shared config says core.bare=true, or carries the retired polarity's extension.
  # Either way this is a repo the normalization owns: a genuine bare repo, a
  # bare-repo-in-`.git` root (ADR-099 row 3), or a normal clone whose config was corrupted
  # to claim bareness (harmless — the operations below are removals of absent keys).
  # Consult git's authoritative check; a non-"true" verdict still skips safely.
  local _bare_status
  _bare_status="$(git -C "${GIT_ROOT:-.}" rev-parse --is-bare-repository 2>/dev/null || true)"
  if [[ "$_bare_status" != "true" && -z "$_shared_ext_probe" ]]; then
    # The config file and git disagree, and there is no retired-polarity remnant to clean.
    # Emit rather than return silently: a file-vs-git contradiction is the same
    # unobservable-no-op class this whole change exists to end.
    echo "SOLEUR_GIT_BARE_POISON git_dir=$git_dir shared_bare=${_shared_bare:-absent} git_status=${_bare_status:-unknown} git_version=$GIT_VERSION branch=bare-disagree"
    return 0
  fi
  # GENUINELY bare AND its config is masked → the shared-config write is REQUIRED (prevents
  # core.bare bleeding into worktrees) but IMPOSSIBLE in-sandbox. Fail LOUD + VISIBLE naming
  # the host-seed remedy — never ship a core.bare-bleeding worktree. This is the RARE
  # fallback (the operator's live wedge is the non-bare-skip above); the durable fix is
  # host-side (pre-seed .git/config before the bwrap mask, #6191/#5934).
  if _config_target_masked "$git_dir/config"; then
    echo "SOLEUR_GIT_CONFIG_TARGET_MASKED file=config reason=bare-under-mask branch=bare-fail remedy=host-pre-seed-.git/config-before-bwrap-mask see=#6191,#5934"
    echo "worktree wedge: bare repo config write impossible under masked .git/config in $git_dir (host-side pre-seed required; see #6191,#5934)"
    headless_or_stderr error "worktree wedge: bare repo + masked .git/config in $git_dir — host-side pre-seed required (see #6191,#5934)."
    return 1
  fi

  local shared_config="$git_dir/config"
  local fixed=false

  # REVERSED POLARITY (#7394). The old code did the opposite of all three steps below: it
  # ENABLED extensions.worktreeConfig (plus repositoryformatversion 1) and then UNSET
  # core.bare from the shared config, on the theory that core.bare belongs per-worktree only.
  # Measured on git 2.53.0, that theory is inverted at both ends:
  #
  #   - The extension is the half that WEDGES. With it on, git resolves core.bare
  #     per-worktree; a linked worktree that does not set `bare = false` in its OWN
  #     config.worktree inherits `true` from the shared config and is treated as BARE.
  #     `git worktree add` writes NO config.worktree at all (fact 4), so EVERY worktree
  #     created after the extension is enabled starts out poisoned.
  #   - Unsetting shared core.bare is not a safe end state either (fact 7): it makes the
  #     bare ROOT report as a normal working tree. That is the issue's hand workaround, and
  #     it is retired here rather than codified.
  #
  # So the durable state is the one git itself produces: core.bare in the shared config,
  # extension OFF, per-worktree resolution never engaged. Both writes below are REMOVALS of
  # a state we no longer create, which is why an already-healthy repo performs zero writes.
  # RESTORE FIRST, then remove. On a retired-polarity repo the ROOT's own config.worktree
  # (`bare = true`) is what keeps the bare root reporting bare while shared `core.bare` is
  # absent — it is LOAD-BEARING there, not inert. Removing the extension first would make it
  # stop being read and momentarily de-bare the root, which is the very "fact 7" end state
  # this polarity exists to avoid. So put shared `core.bare` back before disarming the
  # mechanism that is currently standing in for it.
  if [[ "$_shared_bare" != "true" && "$_root_wt_bare" == "true" ]]; then
    echo -e "${BLUE}Migrating retired polarity: restoring core.bare to the shared config...${NC}"
    if ! atomic_git_config "$shared_config" core.bare true; then
      echo "worktree wedge: could not restore core.bare in $git_dir (key=core.bare; see errors above)"
      headless_or_stderr error "worktree wedge: could not restore core.bare in $shared_config (see errors above)."
      return 1
    fi
    _shared_bare="true"
    fixed=true
  fi

  local _ext_present=""
  _ext_present="$(git config --file "$shared_config" --get --type=bool extensions.worktreeConfig 2>/dev/null || true)"
  # `-n` alone would treat an explicit `= false` (a non-empty string) as present and rewrite
  # the config for nothing, falsifying the zero-writes-when-healthy property. Only a literal
  # true means the wedging half is armed.
  if [[ "$_ext_present" == "true" ]]; then
    echo -e "${BLUE}Fixing bare repo config: removing extensions.worktreeConfig from shared config...${NC}"
    # --unset-all, not --unset: the key is multi-valued-capable and a plain --unset exits 5
    # on a doubly-set key. Safe on an absent key only because of the FR2 fast path extended
    # for this call site (see atomic_git_config) — a native --unset-all on an absent key
    # also exits 5.
    if ! atomic_git_config "$shared_config" --unset-all extensions.worktreeConfig; then
      echo "worktree wedge: could not break the bare-config pair in $git_dir (key=extensions.worktreeConfig; see errors above)"
      headless_or_stderr error "worktree wedge: could not unset extensions.worktreeConfig in $shared_config (see errors above)."
      return 1
    fi
    # READ BACK. Two concurrent lockless writers each copy-edit-rename the shared config, so
    # a writer whose copy predates the other's rename silently RESURRECTS the key it removed
    # — and with shared `core.bare` now deliberately retained, a resurrected extension
    # re-bares every worktree that lacks its own override. A lost update here is repo-wide,
    # so verify rather than assume.
    if [[ "$(git config --file "$shared_config" --get --type=bool extensions.worktreeConfig 2>/dev/null || true)" == "true" ]]; then
      echo "worktree wedge: could not break the bare-config pair in $git_dir (key=extensions.worktreeConfig; still present after removal — concurrent lockless writer?)"
      headless_or_stderr error "worktree wedge: extensions.worktreeConfig still present in $shared_config after removal (concurrent lockless writer?)."
      return 1
    fi
    fixed=true
  fi

  # Remove stale core.worktree from shared config (leftover from worktree operations).
  # Retained unchanged from the previous behaviour — it is orthogonal to the polarity.
  if git config --file "$shared_config" core.worktree &>/dev/null; then
    echo -e "${BLUE}Fixing bare repo config: removing stale core.worktree from shared config...${NC}"
    if ! atomic_git_config "$shared_config" --unset core.worktree; then
      echo "worktree wedge: could not unset core.worktree in $git_dir (key=core.worktree; see errors above)"
      headless_or_stderr error "worktree wedge: could not unset core.worktree in $shared_config (see errors above)."
      return 1
    fi
    fixed=true
  fi

  # core.bare is deliberately LEFT IN the shared config, and `.git/config.worktree` is
  # deliberately left on disk untouched: with the extension absent that file is inert, and
  # deleting it would be a destructive write with no benefit. The old fourth write block
  # (setting core.bare=true into the bare root's own config.worktree) is REMOVED — under the
  # reversed polarity nothing reads config.worktree, so it was permanently inert.

  local _branch="clean"; [[ "$fixed" == "true" ]] && _branch="healed"
  # Bare stdout echo (D1a) so the outcome reaches the git-lock-marker telemetry scanner —
  # headless_or_stderr's per-PID logfile sink is invisible to it (#5934).
  echo "SOLEUR_GIT_BARE_POISON git_dir=$git_dir extension=$([[ "$_ext_present" == "true" ]] && echo present || echo absent) shared_bare=${_shared_bare:-absent} wt_override=$([[ -f "$git_dir/config.worktree" ]] && echo present || echo absent) git_version=$GIT_VERSION branch=$_branch"

  if [[ "$fixed" == "true" ]]; then
    echo -e "${GREEN}Fixed: shared config keeps core.bare, per-worktree resolution disabled${NC}"
  fi
}

# seed_worktree_bare_false <worktree-path> — pin `core.bare = false` into a NEWLY
# created worktree's OWN config.worktree (#7394, Phase 4).
#
# Defense in depth, not the primary fix: with extensions.worktreeConfig absent (the
# reversed polarity above) nothing reads config.worktree, so this write is inert on a
# healthy repo. It exists so that a worktree created here stays correct even if some
# OTHER tool re-enables the extension later — the recorded re-evaluation trigger for
# ADR-173 is exactly "a new setter of extensions.worktreeConfig appears in the toolchain".
#
# This is a CREATE, not a repair: per fact 4, `git worktree add` writes NO
# config.worktree at all, so there is no existing-and-empty file to heal.
#
# The admin dir is resolved from git itself (`rev-parse --absolute-git-dir` inside the
# new worktree), never by string-joining a guessed worktree name onto
# `<root>/.git/worktrees/` — git derives that directory name from the worktree's BASENAME
# with its own collision suffixing, so a guessed join silently targets the wrong
# directory (or a nonexistent one) whenever two worktrees share a basename.
#
# Non-fatal by design: failing to write a defense-in-depth pin must not fail `create` on
# a repo that is already in the durable state. Returns non-zero and emits the marker so
# the outcome is still visible in telemetry.
seed_worktree_bare_false() {
  local worktree_path="$1"
  local wt_gitdir
  wt_gitdir="$(git -C "$worktree_path" rev-parse --absolute-git-dir 2>/dev/null || true)"
  if [[ -z "$wt_gitdir" || ! -d "$wt_gitdir" ]]; then
    echo "SOLEUR_GIT_BARE_SEED worktree=$(basename -- "$worktree_path") reason=gitdir-unresolved git_version=$GIT_VERSION branch=seed-failed"
    headless_or_stderr warn "seed_worktree_bare_false: could not resolve the git dir for $worktree_path; skipping the core.bare=false pin."
    return 1
  fi
  if ! atomic_git_config "$wt_gitdir/config.worktree" core.bare false; then
    echo "SOLEUR_GIT_BARE_SEED worktree=$(basename -- "$wt_gitdir") reason=seed-write-failed git_version=$GIT_VERSION branch=seed-failed"
    headless_or_stderr warn "seed_worktree_bare_false: could not write core.bare=false into $wt_gitdir/config.worktree."
    return 1
  fi
  return 0
}

# Whole-line membership test over `git worktree list --porcelain`.
#
# The obvious spelling is a pipeline, and it is WRONG under the `set -o pipefail`
# at the top of this file:
#
#     git worktree list --porcelain | grep -qxF "$needle"
#
# `grep -q` exits at the FIRST match and closes the pipe. If the needle is not
# near the end of the listing, git is still writing, takes SIGPIPE, exits 141,
# and pipefail promotes that to the pipeline's status — so the test reports
# "absent" precisely when the needle IS present and early. Porcelain order
# follows `.git/worktrees` readdir order, so which branch names break is
# effectively arbitrary and it reads as flaky infrastructure rather than a bug.
# Measured on a 27-worktree checkout: rc=141, needle present at line 49 of 120.
#
# Capture first, match second — no pipeline, no reader that can quit early.
# Returns 0 = present, 1 = absent, 2 = listing unreadable (callers that gate a
# DESTRUCTIVE path must distinguish 1 from 2; "could not tell" is not "absent").
_porcelain_has_line() {
  local needle="$1" listing
  listing="$(git worktree list --porcelain)" || return 2
  # rc 0 with no `worktree ` record is a BROKEN REGISTRY, not a repo with no
  # worktrees: any valid repo emits at least the main worktree. Same standard
  # cleanup_orphan_worktree_dirs sets with `reason=empty-parse`, and it matters
  # here for the same reason — a definite "absent" from this helper is what
  # authorises a delete. Without this, the rc check watches one door and the
  # empty parse walks through the other.
  [[ $'\n'"$listing" == *$'\n'"worktree "* ]] || return 2
  [[ $'\n'"$listing"$'\n' == *$'\n'"$needle"$'\n'* ]]
}

# Verify a worktree was properly created and registered.
# Checks: (1) rev-parse --show-toplevel matches expected path,
#          (2) worktree appears in git worktree list.
# On registration failure, attempts targeted git worktree repair before giving up.
# Every repair and destructive fallback is gated by physical direct-child containment.
# Usage: verify_worktree_created "$worktree_path" "$branch_name" "$from_branch"
verify_worktree_created() {
  local worktree_path="$1"
  local branch_name="$2"
  # $from_branch is used only in diagnostic hint messages below, but kept as a
  # parameter because all callers already have it in scope and the hint aids
  # debugging when worktree creation fails.
  local from_branch="$3"

  # Reject a symlinked target before invoking `git -C` on it.
  local _vwc_clean
  _strip_trailing_slashes_to_var "$worktree_path"
  _vwc_clean="$_STRIPPED_PATH"
  if [[ -L "$_vwc_clean" ]]; then
    _emit_containment_refused candidate-symlink verify-cleanup "$worktree_path"
    exit 1
  fi

  # Check 0: Fast-fail if directory was not created at all
  if [[ ! -d "$worktree_path" ]]; then
    echo "SOLEUR_GIT_WORKTREE_VERIFY_FAILED reason=dir-not-created branch=$branch_name expected=$worktree_path"
    echo -e "${RED}Error: Worktree directory not created at $worktree_path${NC}"
    echo -e "${YELLOW}Hint: Try 'git worktree add $worktree_path -b $branch_name $from_branch' directly${NC}"
    exit 1
  fi

  # Check 1: Verify the directory is a valid git worktree
  local actual_toplevel
  if ! actual_toplevel=$(git -C "$worktree_path" rev-parse --show-toplevel 2>/dev/null); then
    echo "SOLEUR_GIT_WORKTREE_VERIFY_FAILED reason=not-a-worktree branch=$branch_name expected=$worktree_path"
    echo -e "${RED}Error: Worktree creation failed — $worktree_path is not a valid git worktree${NC}"
    echo -e "${YELLOW}Hint: Try 'git worktree add $worktree_path -b $branch_name $from_branch' directly${NC}"
    if _validate_worktree_child_path verify-cleanup "$worktree_path" existing; then
      git worktree remove --force -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || rm -rf --one-file-system -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || true
    fi
    exit 1
  fi
  if [[ "$actual_toplevel" != "$worktree_path" ]]; then
    echo "SOLEUR_GIT_WORKTREE_VERIFY_FAILED reason=path-mismatch branch=$branch_name expected=$worktree_path actual=$actual_toplevel"
    echo -e "${RED}Error: Worktree path mismatch — expected $worktree_path, got $actual_toplevel${NC}"
    if _validate_worktree_child_path verify-cleanup "$worktree_path" existing; then
      git worktree remove --force -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || rm -rf --one-file-system -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || true
    fi
    exit 1
  fi

  # Check 2: Verify worktree is registered in git's worktree list (#1932)
  local _reg=0
  _porcelain_has_line "worktree $worktree_path" || _reg=$?
  if [[ "$_reg" == "2" ]]; then
    echo "SOLEUR_GIT_WORKTREE_VERIFY_FAILED reason=registry-unavailable phase=initial branch=$branch_name expected=$worktree_path"
    echo -e "${RED}Error: could not read the worktree registry — leaving $worktree_path in place${NC}"
    exit 1
  fi
  if [[ "$_reg" != "0" ]]; then
    echo -e "${YELLOW}Warning: Worktree not in git worktree list — attempting repair...${NC}"
    if _validate_worktree_child_path verify-repair "$worktree_path" existing; then
      git worktree repair -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || true
    else
      exit 1
    fi
    _reg=0
    _porcelain_has_line "worktree $worktree_path" || _reg=$?
    if [[ "$_reg" == "2" ]]; then
      echo "SOLEUR_GIT_WORKTREE_VERIFY_FAILED reason=registry-unavailable phase=post-repair branch=$branch_name expected=$worktree_path"
      echo -e "${RED}Error: could not read the worktree registry after repair — leaving $worktree_path in place${NC}"
      exit 1
    fi
    if [[ "$_reg" != "0" ]]; then
      echo "SOLEUR_GIT_WORKTREE_VERIFY_FAILED reason=unregistered branch=$branch_name expected=$worktree_path"
      echo -e "${RED}Error: Worktree directory exists but is not registered after repair${NC}"
      if _validate_worktree_child_path verify-cleanup "$worktree_path" existing; then
        git worktree remove --force -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || rm -rf --one-file-system -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || true
      fi
      exit 1
    fi
    echo -e "${GREEN}Repair successful — worktree now registered${NC}"
  fi

  # Check 3: Verify the branch was actually created
  if ! git show-ref --verify --quiet "refs/heads/$branch_name"; then
    echo "SOLEUR_GIT_WORKTREE_VERIFY_FAILED reason=branch-missing branch=$branch_name expected=$worktree_path"
    echo -e "${RED}Error: Branch $branch_name was not created despite successful worktree add${NC}"
    echo -e "${YELLOW}Hint: Try 'git worktree add $worktree_path -b $branch_name $from_branch' directly${NC}"
    if _validate_worktree_child_path verify-cleanup "$worktree_path" existing; then
      git worktree remove --force -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || rm -rf --one-file-system -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || true
    fi
    exit 1
  fi
}

# Ensure the worktree has a git identity, RESPECTING an already-present host-seeded
# owner identity (#6184).
#
# IDENTITY AUTHORITY IS INVERTED BETWEEN THE TWO NON-BARE/BARE SURFACES (ADR-099):
#   - Non-bare Concierge agent workspace (where this runs in production): the host seeds
#     the shared config with the per-workspace OWNER as the LOCAL identity
#     (workspace.ts), while the sandbox image bakes a `github-actions[bot]` --GLOBAL
#     (Dockerfile). So in-sandbox: LOCAL = owner (authoritative), GLOBAL = bot.
#   - Bare CLI dev repo: the bare repo may carry a bot LOCAL and the operator's --GLOBAL
#     is the real human.
# The prior logic FORCED global over local — correct only for the bare dev repo, but on
# Concierge it clobbered the correct OWNER with the bot GLOBAL via a raw per-worktree
# `--local` config write. That write locked the shared config → O_CREAT|O_EXCL on
# the masked config.lock (ADR-081) → EEXIST → RC=255 wedge; and had it "succeeded" it
# would have misattributed the operator's commits to `github-actions[bot]`.
#
# Fix (bot-aware, #6184 F1/F2): the discriminator is BOT-SHAPE, not presence — because
# authority is inverted (ADR-099) and neither "always force global" (old — wrong on
# non-bare Concierge) nor "always respect local" (wrong on the bare CLI dev repo, which
# frequently carries a poisoned bot LOCAL — the #2815 CLA-reject bug) is correct alone.
#   - present NON-bot local → authoritative; return WITHOUT writing (the common Concierge
#     owner path; also a human dev-local). No lock, no wedge, correct attribution.
#   - bot-shaped or absent local → correct it from a present, NON-bot --global, routed
#     through atomic_git_config against the resolved common-dir config so a masked
#     config.lock cannot wedge it. A bot-shaped --global is NEVER written (that is the
#     silent misattribution the plan rejects): a present owner-local is left intact, a
#     fully-absent local refuses loudly (reason=bot-global-refused).
# `user.*` is not an RCE-relevant config key. Never re-add a raw `git config` write here
# (see SKILL.md Sharp Edges).
# A git identity is BOT-shaped iff its name OR email carries a `[bot]` marker
# (github-actions[bot], dependabot[bot], …) — the unambiguous CI-bot signature that the
# GitHub Actions default committer and `actions/checkout` inject. Used by
# ensure_worktree_identity as the authority discriminator; see its header (#6184 F1/F2).
_identity_is_bot() {
  [[ "${1:-}" == *'[bot]'* || "${2:-}" == *'[bot]'* ]]
}

ensure_worktree_identity() {
  local worktree_path="$1"

  # A degenerate operand here is the #6184 bug with the repository swapped: `git -C ""` reads the
  # CALLER's identity, and the write path below would then set identity on the caller's
  # repository -- on a linked worktree that is the SHARED common-dir config every worktree on the
  # machine inherits.
  #
  # The test is NOT `-z`. Both call sites bind `worktree_path="$WORKTREE_DIR/$safe_branch"`, so a
  # literal `/` sits between two expansions and the floor value is "/", never "". An emptiness
  # check there can never fire, and it would wave through the value that is actually reachable --
  # which is also the worst one, since `git -C /` walks up to whatever repository contains the
  # filesystem root. The canonical assert_fixture_dir rejects "/" explicitly for the same reason.
  #
  # Returns 1 rather than aborting: every call site arms the result under
  # `if !`/ `||`-continue (the create-worktree sites and the reap-archive
  # commit path), and
  # an `exit`/`${var:?}` here would bypass the caller's own red-line message and its `exit 1`.
  case "$worktree_path" in
    "" | "/" | "//" | "/.")
      echo "SOLEUR_GIT_LOCK_IDENTITY_DIAG source=ensure_worktree_identity reason=degenerate-worktree-path file=config"
      headless_or_stderr warn "ensure_worktree_identity: refusing to touch git identity for path '${worktree_path}'."
      return 1
      ;;
  esac

  # Read BOTH identities up front. On a linked worktree `--local` targets the shared
  # common-dir config (on Concierge, the host-seeded owner). --global is the operator's
  # identity locally, but the sandbox IMAGE bakes a `github-actions[bot]` --global.
  local local_email local_name global_email global_name
  local_email=$(git -C "$worktree_path" config --local --get user.email 2>/dev/null || true)
  local_name=$(git -C "$worktree_path" config --local --get user.name 2>/dev/null || true)
  global_email=$(git config --global --get user.email 2>/dev/null || true)
  global_name=$(git config --global --get user.name 2>/dev/null || true)

  # PRIMARY: a present, non-empty, NON-bot local identity is authoritative — the
  # host-seeded owner on Concierge, or a human dev-local on any clone. Respect it with
  # ZERO config work (the common Concierge path — no lock, no wedge, correct attribution).
  # The bot-shape guard is load-bearing (#6184 F1): a bare CLI dev root FREQUENTLY carries
  # an inherited `github-actions[bot]` LOCAL that every worktree inherits (learning
  # 2026-04-24-fake-git-author-bare-repo-bot-override; PR #2815 CLA reject) — respecting
  # THAT would re-open the exact bug ensure_worktree_identity was born to fix. Neither
  # blanket rule works (ADR-099 "authority is inverted, never blanket-force"); bot-shape is
  # the discriminator that is correct on both surfaces.
  if [[ -n "$local_email" && -n "$local_name" ]] && ! _identity_is_bot "$local_email" "$local_name"; then
    return 0
  fi

  # Reached iff local is NOT authoritative (absent, partial, or bot-shaped). We can only
  # correct it FROM a present, non-bot --global.
  local have_global=0 global_is_bot=0
  [[ -n "$global_email" && -n "$global_name" ]] && have_global=1
  if (( have_global )) && _identity_is_bot "$global_email" "$global_name"; then global_is_bot=1; fi

  if (( ! have_global )); then
    # Nothing to set from. If local is bot-shaped and uncorrectable, warn (the commit will
    # be bot-authored and bounce at the CLA gate, wg-cla-signed-author-before-merge).
    if [[ -n "$local_email$local_name" ]] && _identity_is_bot "$local_email" "$local_name"; then
      headless_or_stderr warn "ensure_worktree_identity: $worktree_path has a bot-shaped local identity and no human --global to override it; commits may fail the CLA author gate."
    fi
    return 0   # the user owns their git config; nothing to assert
  fi

  if (( global_is_bot )); then
    # The only --global is the sandbox bot. NEVER write it — that is the Layer-A silent
    # misattribution the plan rejects, reached via the local-absent/​bot-local trigger.
    # A present (owner) local, even partial, is left intact; a fully-absent local means
    # host-seeding failed/raced (#6184 F2) → refuse LOUDLY rather than author as the bot.
    if [[ -n "$local_email" || -n "$local_name" ]]; then
      return 0
    fi
    echo "SOLEUR_GIT_LOCK_IDENTITY_WEDGED source=ensure_worktree_identity reason=bot-global-refused file=config"
    return 1
  fi

  # A human --global is available → set/override the worktree identity from it.
  # DIAG-class precondition marker (NOT a wedge; excluded from WEDGE_RE): device/path
  # forensic only, never the identity values. It signals the DEGRADED/fallback path (a
  # human dev repo, or a Concierge owner-seed that went missing) — NOT the normal
  # Concierge path, which early-returns above with no marker.
  if [[ -n "$local_email" || -n "$local_name" ]]; then
    echo "SOLEUR_GIT_LOCK_IDENTITY_DIAG source=ensure_worktree_identity reason=identity-drift-override-bot-local"
  else
    echo "SOLEUR_GIT_LOCK_IDENTITY_DIAG source=ensure_worktree_identity reason=identity-drift-set-from-global"
  fi

  # Resolve the SHARED (common-dir) config as an ABSOLUTE path. --path-format=absolute is
  # load-bearing: a bare `--git-common-dir` can return a RELATIVE `.git`
  # (learning 2026-03-18-git-common-dir-vs-show-toplevel-semantics; --path-format needs
  # git ≥ 2.31, universally present in 2026). On empty/failure,
  # emit the wedge sentinel + return 1 — do NOT fall back to $GIT_ROOT/.git/config (wrong
  # on the bare layout, where $GIT_ROOT has no .git/ subdir).
  local common_dir common_config
  common_dir=$(git -C "$worktree_path" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
  if [[ -z "$common_dir" ]]; then
    echo "SOLEUR_GIT_LOCK_IDENTITY_WEDGED source=ensure_worktree_identity reason=common-dir-unresolved file=config"
    return 1
  fi
  common_config="$common_dir/config"

  # set -e DISCIPLINE (MANDATORY shape): `if !`-wrapping this function at the call site
  # DISARMS errexit for the whole function body, so a bare `atomic_git_config …` failure
  # would silently fall through to the success `return 0` (vacuous success — worse than
  # the wedge). Each write is therefore its OWN explicit `if !` guard. The call-site wrap
  # matters (a) to give a contextual red error + exit 1 instead of a bare abort, and
  # (b) precisely BECAUSE it disarms errexit, forcing these per-write checks — NOT because
  # "an echo wouldn't print" (an echo before `return 1` always flushes).
  if ! atomic_git_config "$common_config" user.email "$global_email" \
     || ! atomic_git_config "$common_config" user.name "$global_name"; then
    echo "SOLEUR_GIT_LOCK_IDENTITY_WEDGED source=ensure_worktree_identity reason=native-eexist file=config"
    return 1
  fi
  echo -e "${GREEN}Set worktree git identity from global: $global_name <$global_email>${NC}"
  return 0
}

# Ensure .worktrees is in the validated SHARED_ROOT's .gitignore (never a linked
# worktree's .gitignore, never following a symlink, and skipping genuine bare admin dirs).
ensure_gitignore() {
  _require_resolved_shared_root ensure-gitignore || return 1
  _validate_shared_worktree_dir ensure-gitignore || return 1
  if [[ "$SHARED_ROOT_KIND" == "genuine-bare" ]]; then
    echo "SOLEUR_WORKTREE_GITIGNORE_SKIPPED reason=genuine-bare-admin-dir"
    return 0
  fi
  local ignore_file="$_VALIDATED_SHARED_PHYS/.gitignore"
  if [[ -L "$ignore_file" ]]; then
    _emit_containment_refused gitignore-not-regular-child ensure-gitignore "$ignore_file"
    return 1
  fi
  if [[ -e "$ignore_file" ]]; then
    if [[ ! -f "$ignore_file" ]] || _is_mountpoint_node "$ignore_file"; then
      _emit_containment_refused gitignore-not-regular-child ensure-gitignore "$ignore_file"
      return 1
    fi
  fi
  if ! grep -q "^\.worktrees$" "$ignore_file" 2>/dev/null; then
    echo ".worktrees" >> "$ignore_file"
  fi
}

# Fetch from origin without mutating the local <branch> ref, then echo the
# best ref to use as the worktree base. Safe to run while the local <branch>
# is checked out in another worktree — only refs/remotes/origin/<branch> (if
# tracked) and FETCH_HEAD are updated. Default base path for `create` since #3741.
#
# Precedence:
#   1. refs/remotes/origin/<branch>  — normal clone with standard fetch refspec
#   2. FETCH_HEAD                    — bare clones without remotes.origin.fetch
#                                      get FETCH_HEAD written by `git fetch origin <b>`
#   3. <branch>                      — offline fallback to local ref
fetch_origin_branch_base() {
  local branch="$1"
  # All progress/warning output goes to stderr — only the chosen ref name is
  # written to stdout so callers can capture it via $(...).
  echo -e "${BLUE}Fetching latest origin/$branch...${NC}" >&2
  if ! git fetch --no-tags -- origin "$branch" 2>/dev/null; then
    echo -e "${YELLOW}Warning: Could not fetch origin/$branch -- using cached ref${NC}" >&2
  fi
  if git rev-parse --verify --quiet "refs/remotes/origin/$branch" >/dev/null 2>&1; then
    echo "origin/$branch"
  elif git rev-parse --verify --quiet FETCH_HEAD >/dev/null 2>&1; then
    echo "FETCH_HEAD"
  else
    echo "$branch"
  fi
}

# _sanitize_marker_field is defined above `_selfheal_bare_worktree_override`
# so init-time root-resolution and containment markers can call it too.

# Derive the on-disk worktree name from a git branch name (#7408).
#
# Git refnames may contain `/`; worktree DIRECTORIES may not, because this
# script's consumers all assume a flat two-level layout:
#   - cleanup_orphan_worktree_dirs globs exactly one level ("$WORKTREE_DIR"/*/)
#   - cleanup_merged_worktrees keys leases on `basename "$worktree_path"`
#   - scripts/test-all.sh documents `cd .worktrees/<name> && bash ../../…`
#   - _validate_worktree_name rejects `/`, so a raw refname cannot be a lease key
#
# cleanup_merged_worktrees has always applied this transform inline and said so
# in a comment. The PRODUCER never did — so for any slash-bearing branch the
# worktree nested three levels deep, ran UNLEASED, and its unregistered
# intermediate was reaped with `rm -rf`, taking uncommitted work with it.
#
# This helper exists so the producer and the consumer cannot desynchronize: the
# lease key and the reaper's `basename` now agree BY CONSTRUCTION rather than by
# two independent copies of `tr` staying in step.
#
# Pure transform. Never returns non-zero — a derivation that can fail is a
# derivation every call site has to guard, and `tr` cannot fail on a non-empty
# string. Callers that need to know whether the RESULT is lease-keyable ask
# _validate_worktree_name; that is a separate question with a separate answer
# (see _acquire_worktree_lease's reason=name-not-keyable branch).
#
# NOT a general sanitizer: `tr '/' '-'` is identity for every non-slash name,
# which is what makes this change identity for every worktree already on disk.
# A refname may legally contain other characters _validate_worktree_name
# rejects (`feat+foo`, `fix(scope)/bar`, `user@host/topic`); those still run
# unleased, and the marker now says so explicitly instead of guessing.
_safe_worktree_name() {
  printf '%s' "$1" | tr '/' '-'
}

# Acquire the session lease for a worktree, with the diagnostics a destructive
# path requires. Used by create_worktree() and create_for_feature() at four
# sites; extracted so the protocol (sweep -> acquire -> VERIFY -> trap) cannot
# drift between them, and so a fix lands once instead of four times.
#
#   $1  branch name — this IS the lease key
#   $2  call-site tag for telemetry: create | create-reentry | feature | feature-reentry
#   $3  "trap"   — this process created the worktree; register the release trap
#       "notrap" — re-entry into a worktree this process did NOT create
#
# Why $3 exists: the trap makes the CALLING process release_lease's in-process
# owner. On a re-entry that is wrong — a SIGINT during re-entry would delete the
# lease the INCUMBENT session depends on, leaving it unleased and reapable. The
# trap belongs to the process whose exit actually ends the work.
#
# Returns 0 only when a lease file demonstrably exists on disk.
_acquire_worktree_lease() {
  local branch_name="$1" site="$2" mode="${3:-trap}"

  # Guarded: _session_state_init_dirs inside the sweep is unguarded, and a full
  # or read-only state dir would otherwise abort the caller under `set -e` —
  # blast radius being the whole create. Mirrors the guarded sibling call in
  # cleanup_merged_worktrees.
  sweep_orphan_leases \
    || headless_or_stderr warn "lease sweep failed before acquiring $branch_name"

  # With no lease library the reaper fails CLOSED (is_lease_active() stub returns
  # 0 => refuse to reap anything), so an absent lease file is not an exposure and
  # the load-time SOLEUR_WORKTREE_LEASE_LIB_MISSING sentinel already said so.
  # Verifying here would emit a second, misleading failure marker.
  if [[ "$_SS_LIB_MISSING" == "true" ]]; then
    return 0
  fi

  local acquired=true
  acquire_lease "$branch_name" "${SOLEUR_SKILL_NAME:-unknown}" "${SOLEUR_EXPECTED_DURATION_MIN:-240}" \
    || acquired=false

  if [[ "$acquired" != "true" ]]; then
    # Discriminate the two causes rather than reporting one for both. Before
    # #7408 every slash-bearing branch landed here under a flat `rc-nonzero`,
    # which is why "the key is unusable" and "the lease layer misbehaved" were
    # indistinguishable in telemetry — the single most common cause was hiding
    # inside the generic bucket.
    #
    # Callers now pass an already-slugified key, so `name-not-keyable` means the
    # slug transform was INSUFFICIENT (a refname carrying some other character
    # outside [A-Za-z0-9._-], e.g. `feat+foo` or `fix(scope)/bar`) — a residual
    # class, not the slash case. Such a worktree still runs unleased, but it is
    # NOT reapable: the reaper only deletes directories that are unregistered
    # AND `.git`-less, and this one is registered.
    local fail_reason="rc-nonzero"
    # `declare -F` guard: _validate_worktree_name is a PRIVATE symbol in
    # session-state.sh, which since #7409 ships inside the plugin alongside this
    # script (it used to be reached across a plugin -> .claude/hooks boundary), and
    # the _SS_LIB_MISSING stub block does not define it. Unreachable today (the
    # stub path returns above), but if that ordering ever inverts, an absent
    # function yields 127 -> truthy -> EVERY failure mislabelled
    # `name-not-keyable`. That is the exact mislabelling this split exists to
    # remove, inverted and silent. Fail toward the generic bucket instead.
    if declare -F _validate_worktree_name >/dev/null 2>&1 \
      && ! _validate_worktree_name "$branch_name" 2>/dev/null; then
      fail_reason="name-not-keyable"
    fi
    # `key=`, not the old field name: every caller passes the SLUG (the lease
    # key), so a failure on `ci/rule-metrics` used to report the slugified form
    # under a field labelled as a branch — a string that resolves to no ref, so
    # a responder could not `git branch -D` it or `gh pr list --head` it. This
    # marker is in WEDGE_RE, i.e. it pages; the field name has to say what the
    # value actually is.
    #
    # Deliberately NOT spelling the old `<field>=<value>` pair literally here:
    # the Case-19 vocabulary guard in worktree-manager-bare-in-dotgit-layout
    # greps this file's BODY for that token shape and cannot tell an emitter
    # from a comment, so quoting the example verbatim registered a phantom
    # vocabulary value and reddened a guard that was working correctly.
    echo "SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED key=$(_sanitize_marker_field "$branch_name") site=$site reason=$fail_reason"
    if [[ "$fail_reason" == "name-not-keyable" ]]; then
      # Deliberately NOT "REAPABLE". The reaper deletes only directories that are
      # unregistered AND `.git`-less; this worktree is registered, so it is
      # unleased but not reapable. The old blanket wording contradicted the
      # comment directly above it.
      headless_or_stderr warn "could not key a lease on '$branch_name' (characters outside [A-Za-z0-9._-]) — it runs UNLEASED but is not reapable; a sibling cleanup-merged may still reap it once merged"
    else
      headless_or_stderr warn "could not acquire lease for $branch_name — this worktree is REAPABLE"
    fi
    return 1
  fi

  # rc=0 is NOT proof the artifact exists. Assert the FILE, because that is what
  # is_lease_active reads. Covers a failed rename, a divergent state root, and
  # SOLEUR_DISABLE_SESSION_STATE=1 (which returns success while writing nothing
  # AND leaves is_lease_active returning "not active" — i.e. fail-open).
  local lease_path=""
  lease_path="$(_lease_file "$branch_name" 2>/dev/null || true)"
  if [[ -z "$lease_path" || ! -f "$lease_path" ]]; then
    echo "SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED key=$(_sanitize_marker_field "$branch_name") site=$site reason=file-absent"
    headless_or_stderr warn "acquire_lease reported success but no lease file exists for $branch_name — this worktree is REAPABLE"
    return 1
  fi

  if [[ "$mode" == "trap" ]]; then
    # Multi-signal trap so an interrupted session (SIGINT/SIGTERM/SIGHUP) still
    # releases. NOT EXIT — see _register_lease_release_trap in session-state.sh.
    _register_lease_release_trap "$branch_name"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Read-only worktree admin directory (ADR-099 addendum, #14551)
#
# From CLI 2.1.323 the Claude Code sandbox mounts `<git-common-dir>/worktrees` read-only. In there
# `git worktree add` always fails, and so does a commit in a worktree that the session did not start
# in or enter. The built-in EnterWorktree tool does both from outside the sandbox. So the script
# prepares the branch, prints SOLEUR_WORKTREE_ENTER_REQUIRED and exits 75; `adopt` finishes the job
# from inside. The STATE is probed, never a version: this script also runs with older CLIs and
# outside any sandbox, where nothing changes.
# ---------------------------------------------------------------------------
_WT_ENTER_REQUIRED_RC=75

# Is the admin directory of the existing worktree $1 read-only, i.e. would a commit in it fail?
_worktree_needs_enter() {
  local git_dir
  git_dir="$(git -C "$1" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 1
  _dir_is_readonly "$git_dir"
}

# Print the path of the registered worktree that holds branch $1. Returns 1 when there is none.
_worktree_path_of_branch() {
  local rec path="" found=""
  local -a _recs=()
  _read_output _recs '' git worktree list --porcelain -z 2>/dev/null || return 1
  for rec in "${_recs[@]}"; do
    case "$rec" in
      "worktree "*) path="${rec#worktree }" ;;
      "branch refs/heads/$1") found="$path"; break ;;
    esac
  done
  [[ -n "$found" ]] || return 1
  printf '%s' "$found"
}

# Set _LINKED_WORKTREES to the physical paths of the registered worktrees that exist, and _LINKED_BRANCHES to
# their branches (empty when detached). git lists the main checkout first, and not always with its real path
# (--separate-git-dir), so it is left out by position.
_load_linked_worktrees() {
  local rec path="" seen=0
  local -a _recs=()
  _LINKED_WORKTREES=()
  _LINKED_BRANCHES=()
  _read_output _recs '' git worktree list --porcelain -z 2>/dev/null || return 1
  for rec in "${_recs[@]}"; do
    case "$rec" in
      "worktree "*)
        seen=$((seen + 1))
        path=""
        if (( seen > 1 )) && path="$(_canon_existing_dir "${rec#worktree }")"; then
          _LINKED_WORKTREES+=("$path")
          _LINKED_BRANCHES+=("")
        fi
        ;;
      "branch refs/heads/"*)
        [[ -z "$path" ]] || _LINKED_BRANCHES[-1]="${rec#branch refs/heads/}"
        ;;
    esac
  done
}

# Print the path of the linked worktree that holds branch $1, else, unless $2 is "branch", of the one whose
# directory has that name. Returns 1 when there is none.
_find_linked_worktree() {
  local i name
  _load_linked_worktrees || return 1
  for i in "${!_LINKED_WORKTREES[@]}"; do
    if [[ "${_LINKED_BRANCHES[$i]}" == "$1" ]]; then
      printf '%s' "${_LINKED_WORKTREES[$i]}"
      return 0
    fi
  done
  [[ "${2:-}" != "branch" ]] || return 1
  name="$(_safe_worktree_name "$1")"
  for i in "${!_LINKED_WORKTREES[@]}"; do
    if [[ "${_LINKED_WORKTREES[$i]##*/}" == "$name" ]]; then
      printf '%s' "${_LINKED_WORKTREES[$i]}"
      return 0
    fi
  done
  return 1
}

# The containment checks compare a path with one parent directory. Make that .claude/worktrees when $1 is in it.
_use_worktree_parent_of() {
  if [[ "$1" == "$SHARED_ROOT/.claude/worktrees/"* ]]; then
    _WT_PARENT=".claude/worktrees"
  fi
  WORKTREE_DIR="$SHARED_ROOT/$_WT_PARENT"
}

# Hand over to EnterWorktree and stop. $1 "name" or "path", $2 its value, $3 the branch, $4 what
# `adopt` has to do ("create" or "feature"), or empty when the worktree is already set up.
_exit_enter_required() {
  local kind="$1" value="$2" branch="$3" adopt_kind="$4" step=4
  # The main checkout names itself in the shared config where it can, so that later commands in
  # the linked worktree find it. Where it cannot, `adopt` gets it as an argument.
  _pin_shared_mainworktree
  # A path is printed as it is, minus control characters: EnterWorktree needs the exact one.
  value="${value//[[:cntrl:]]/_}"
  echo "SOLEUR_WORKTREE_ENTER_REQUIRED $kind=$value branch=$(_sanitize_marker_field "$branch")"
  echo "This session's sandbox keeps .git/worktrees read-only, so git cannot do this step. Next:"
  echo "  1. $_WT_EXIT_FIRST"
  # EnterWorktree refuses a worktree that is the shell's current directory.
  printf '  2. In Bash, go to the workspace root: cd %q\n' "$SHARED_ROOT"
  echo "  3. Call the EnterWorktree tool with {\"$kind\": \"$value\"}"
  if [[ -n "$adopt_kind" ]]; then
    printf '  4. In Bash: bash %q --yes adopt %q %s %q\n' \
      "$SCRIPT_DIR/worktree-manager.sh" "$branch" "$adopt_kind" "$SHARED_ROOT"
    step=5
  fi
  echo "  $step. Work in the directory that EnterWorktree printed. Do not commit on the main checkout."
  exit "$_WT_ENTER_REQUIRED_RC"
}

# True when the server of a hosted session lets EnterWorktree into $1: directly in one of the two directories, and an
# absolute path in its .git file (apps/web-platform/server/worktree-tools.ts).
_hosted_can_enter() {
  case "$(dirname -- "$1")" in
    "$SHARED_ROOT/.worktrees" | "$SHARED_ROOT/.claude/worktrees") ;;
    *) return 1 ;;
  esac
  [[ -f "$1/.git" && "$(head -c 9 -- "$1/.git")" == "gitdir: /" ]]
}

# Hand over to a worktree that exists already. $1 path, $2 branch, $3 adopt kind or empty, $4 lease call site.
_handover_to_path() {
  local key
  key="$(basename -- "$1")"
  echo "Worktree already exists: ${1//[[:cntrl:]]/_}"
  # Read before this call takes the lease. Without the lease library every worktree reads as leased.
  if [[ "$_SS_LIB_MISSING" != "true" ]] && is_lease_active "$key"; then
    echo "Warning: it has an active lease, so another session may be working there. If that was not you, check with 'git status' there before you change files."
  fi
  _acquire_worktree_lease "$key" "$4" notrap || true
  if ! _hosted_can_enter "$1"; then
    echo "Note: a hosted session cannot enter this worktree. If step 3 is refused, nothing is lost: create a worktree under a new name with this script, run 'git merge $(printf %q "$2")' in it and copy the uncommitted files from the path above."
  fi
  _exit_enter_required path "$1" "$2" "$3"
}

# True when the main checkout is unknown but this session is already in the linked worktree that holds branch $1.
# Nothing is left to do then. $2 lease call site.
_inside_worktree_of() {
  [[ "$SHARED_ROOT_STATE" != "resolved" && -n "$LOCAL_ROOT" && -n "$1" ]] || return 1
  [[ "$(git symbolic-ref --quiet --short HEAD 2>/dev/null)" == "$1" ]] || return 1
  echo "Worktree already exists: $LOCAL_ROOT (this session is in it)"
  _acquire_worktree_lease "$(basename -- "$LOCAL_ROOT")" "$2" notrap || true
}

# True when a linked worktree other than $2 holds branch $1; names it. Exits when the main checkout holds it.
# $3 lease call site.
_held_elsewhere() {
  local path
  if [[ "$IS_BARE" != "true" && ! -d "$2" ]] \
    && [[ "$(git -C "$SHARED_ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null)" == "$1" ]]; then
    echo -e "${RED}Error: '$1' is checked out in the main checkout: $SHARED_ROOT. Switch that to another branch first, or use another name.${NC}" >&2
    exit 1
  fi
  path="$(_find_linked_worktree "$1" branch)" || return 1
  [[ "$path" != "$2" ]] || return 1
  echo -e "${YELLOW}Worktree already exists: $path${NC}"
  if [[ "$path" == "$LOCAL_ROOT" ]]; then
    echo "This session is in it."
  else
    echo -e "${BLUE}cd $path${NC}"
  fi
  _acquire_worktree_lease "$(basename -- "$path")" "$3" notrap || true
}

# A worktree that exists already but cannot be committed in from here. Returns when there is none.
# $1 branch, $2 adopt kind.
_handover_existing() {
  local branch="$1" path
  if path="$(_worktree_path_of_branch "$branch")" && _worktree_needs_enter "$path"; then
    _handover_to_path "$path" "$branch" "" enter-reentry
  fi
  # Entered before, but not adopted: EnterWorktree's own branch is still checked out there.
  if path="$(_worktree_path_of_branch "worktree-$branch")" \
    && [[ "$(basename -- "$path")" == "$branch" ]]; then
    if _worktree_needs_enter "$path"; then
      _handover_to_path "$path" "$branch" "$2" enter-reentry
    fi
    # This session is in it: only `adopt` is left to do.
    if [[ "$path" == "$LOCAL_ROOT" ]]; then
      adopt_worktree "$branch" "$2" "$SHARED_ROOT"
      exit 0
    fi
  fi
}

# Hide the pattern $1 from `git status` through info/exclude. A changed .gitignore in the main checkout
# would stop later pulls there.
_exclude_locally() {
  local common file
  common="$(git rev-parse --path-format=absolute --git-common-dir)" || return 1
  case "$common" in /?*) ;; *) return 1 ;; esac
  file="$common/info/exclude"
  [[ ! -L "$common/info" && ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || return 1
  if grep -qxF -- "$1" "$file" 2>/dev/null; then
    return 0
  fi
  mkdir -p -- "$common/info" || return 1
  if [[ -s "$file" && -n "$(tail -c 1 -- "$file")" ]]; then
    echo >> "$file" || return 1
  fi
  printf '%s\n' "$1" >> "$file"
}

# A new worktree. $1 branch, $2 the branch it starts from, $3 adopt kind.
_handover_new() {
  local branch="$1" BASE_REF TRACK_FLAG ahead
  # EnterWorktree accepts these characters and at most 64 of them. A slash is legal there but nests
  # the directory, and the lease and cleanup look up its last part only.
  if [[ ! "$branch" =~ ^[A-Za-z0-9._-]{1,64}$ ]]; then
    echo -e "${RED}Error: '$branch' cannot be used here: this sandbox needs a name of at most 64 letters, digits, dots, dashes and underscores. Use a shorter name without a slash, for example 'fix-login'.${NC}" >&2
    exit 1
  fi
  if ! git -C "$SHARED_ROOT" check-ignore -q ".claude/worktrees/$branch" 2>/dev/null; then
    _exclude_locally '.claude/worktrees/' \
      || headless_or_stderr warn "could not add .claude/worktrees/ to .git/info/exclude; it will show as untracked"
  fi
  resolve_base_ref "$2"
  _acquire_worktree_lease "$branch" "$3" trap || true
  # heal_stale_branch ran before this and deletes a branch without commits of its own. So a branch that is
  # still here normally holds work: keep it, and say so.
  if git show-ref --verify --quiet "refs/heads/$branch"; then
    ahead="$(git rev-list --count "$BASE_REF..refs/heads/$branch" 2>/dev/null)" || ahead="an unknown number of"
    echo "Branch '$branch' already exists and is $ahead commit(s) ahead of $BASE_REF. It is used as it is; '$2' is not used as its base."
  else
    # --no-track: see fetch_origin_branch_base.
    git branch --no-track -- "$branch" "$BASE_REF"
  fi
  _exit_enter_required name "$branch" "$branch" "$3"
}

# Finish a worktree that EnterWorktree created: put it on the prepared branch, then furnish it the
# way create and feature do. Runs inside that worktree.
# $1 branch, $2 "create" or "feature", $3 the main checkout (needed when the shared config names none).
adopt_worktree() {
  local branch="${1:-}" kind="${2:-create}" main_arg="${3:-}" common current placeholder main_phys extra ref
  local -a known=()
  if [[ -z "$branch" || "$branch" == -* || ( "$kind" != "create" && "$kind" != "feature" ) ]]; then
    echo -e "${RED}Usage: worktree-manager.sh adopt <branch> [create|feature] [main-checkout]${NC}" >&2
    exit 1
  fi
  if [[ -z "$LOCAL_ROOT" || "$LOCAL_ROOT" == "$SHARED_ROOT" ]]; then
    echo -e "${RED}Error: adopt runs inside the worktree that EnterWorktree created, not in the main checkout.${NC}" >&2
    exit 1
  fi
  if [[ "$SHARED_ROOT_STATE" != "resolved" ]]; then
    common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || common=""
    if ! common="$(_canon_existing_dir "$common")" \
      || ! main_phys="$(_validate_mainworktree_pin "$main_arg" "$common" "$LOCAL_ROOT")"; then
      _emit_root_unresolved adopt refused
      exit 1
    fi
    SHARED_ROOT="$main_phys"
    SHARED_ROOT_KIND="main-checkout"
    SHARED_ROOT_STATE="resolved"
  fi
  _use_worktree_parent_of "$LOCAL_ROOT"
  _WT_ADOPTING=true
  _validate_worktree_child_path adopt "$LOCAL_ROOT" existing || exit 1

  current="$(git symbolic-ref --quiet --short HEAD || true)"
  placeholder="worktree-$(basename -- "$LOCAL_ROOT")"
  if ! git show-ref --verify --quiet "refs/heads/$branch"; then
    if [[ "$current" != "$placeholder" || "$placeholder" != "worktree-$branch" ]]; then
      echo -e "${RED}Error: branch '$branch' does not exist. Run create or feature first.${NC}" >&2
      exit 1
    fi
    # EnterWorktree was called before create or feature: the branch starts where that worktree is.
    git branch --no-track -- "$branch" "refs/heads/$placeholder"
    echo "Created '$branch' from '$placeholder'."
  fi
  if [[ "$current" != "$branch" ]]; then
    # Only EnterWorktree's own branch may be replaced: any other one is somebody's work.
    if [[ "$current" != "$placeholder" ]]; then
      echo -e "${RED}Refusing: $LOCAL_ROOT holds branch '${current:-detached}', not '$placeholder'.${NC}" >&2
      exit 1
    fi
    # Commits made before adopt must not stay behind on the placeholder. Only the default branch counts as a
    # place that has them: a push under any other name does not bring them to the prepared branch.
    # What the placeholder started from is not such a commit. Only a reflog entry that says so names it: that
    # entry can be expired or missing, and then the oldest one is the user's own first commit.
    for ref in "refs/heads/$branch" refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master; do
      if git rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then known+=("$ref"); fi
    done
    ref="$(git log -g --format='%H %gs' "refs/heads/$placeholder" 2>/dev/null | tail -n 1)" || ref=""
    if [[ "$ref" == *" branch: Created from "* || "$ref" == *" branch: Reset to "* ]]; then ref="${ref%% *}"; else ref=""; fi
    [[ -z "$ref" ]] || known+=("$ref")
    extra="$(git rev-list --count "refs/heads/$placeholder" --not "${known[@]}")"
    if (( extra > 0 )); then
      if ! git merge-base --is-ancestor "refs/heads/$branch" "refs/heads/$placeholder"; then
        echo -e "${RED}Refusing: '$placeholder' has $extra commit(s) that '$branch' does not have, and '$branch' has moved on. Nothing was changed.${NC}" >&2
        echo "Commit your open changes, run 'git switch --no-overwrite-ignore $branch' and 'git merge $placeholder' here, then run adopt again." >&2
        exit 1
      fi
      # Moving the branch before the switch leaves every file as it is. git refuses when another worktree holds it.
      git branch --no-track -f -- "$branch" "refs/heads/$placeholder"
      echo "Moved $extra commit(s) from '$placeholder' to '$branch'."
    fi
    # An ignored file of the user that the prepared branch tracks stops the switch instead of being replaced.
    git switch --no-overwrite-ignore "$branch"
    # -d, not -D: git keeps a placeholder that it does not see as merged.
    git branch -d -- "$placeholder" >/dev/null 2>&1 || true
  fi
  _acquire_worktree_lease "$(basename -- "$LOCAL_ROOT")" adopt notrap || true
  if ! ensure_worktree_identity "$LOCAL_ROOT"; then
    echo -e "${RED}Cannot finish worktree — git identity could not be set (see SOLEUR_GIT_LOCK_IDENTITY_WEDGED above).${NC}" >&2
    exit 1
  fi
  if [[ "$kind" == "feature" ]]; then
    _furnish_feature_worktree "$LOCAL_ROOT" "$branch"
  else
    _furnish_worktree "$LOCAL_ROOT"
  fi
  echo -e "${GREEN}✓ Worktree ready: $LOCAL_ROOT on $branch${NC}"
}

# Environment files and dependencies. $1 worktree path.
_furnish_worktree() {
  # In a sandbox an environment file can be masked; the worktree is usable without it.
  if ! copy_env_files "$1" && [[ "$_WT_ADOPTING" != "true" ]]; then
    exit 1
  fi
  install_deps "$1"
}

# Resolve the base ref to use for `git worktree add` based on whether the
# operator passed --update-local-main. Sets globals BASE_REF and TRACK_FLAG.
# Used by create_worktree() and create_for_feature() — both call sites need
# identical behavior so the helper keeps the load-bearing --no-track comment
# (see fetch_origin_branch_base) and the --update-local-main branch in one place.
resolve_base_ref() {
  local from="$1"
  if [[ "$UPDATE_LOCAL_MAIN" == "true" ]]; then
    update_branch_ref "$from"
    BASE_REF="$from"
    TRACK_FLAG=""
  else
    BASE_REF="$(fetch_origin_branch_base "$from")"
    # --no-track is load-bearing: without it, branch.<new>.merge would be set
    # to refs/heads/<from>, breaking bare `git push` from inside the worktree.
    # Pre-fix behavior left upstream UNSET; this preserves that exactly.
    TRACK_FLAG="--no-track"
  fi
}

# Update a branch ref to latest remote, handling bare vs non-bare repos.
# In bare repos: uses fetch with refspec (no working tree needed).
# In non-bare repos: uses checkout + pull.
# Kept for `--update-local-main` opt-in path and for cleanup_merged_worktrees
# (post-cleanup main advancement).
update_branch_ref() {
  local branch="$1"
  echo -e "${BLUE}Updating $branch...${NC}"
  if [[ "$IS_BARE" == "true" && "$IS_IN_WORKTREE" != "true" ]]; then
    # Bare repo root: no working tree, so use fetch with refspec
    if git fetch --no-tags -- origin "$branch:$branch" 2>/dev/null; then
      echo -e "${GREEN}Updated $branch to latest (via fetch)${NC}"
    elif git fetch --no-tags -- origin "$branch" 2>/dev/null; then
      # Fast-forward failed but fetch succeeded -- force-update local ref to match remote.
      # Safe because direct commits to main are prohibited (hook-enforced).
      if git update-ref "refs/heads/$branch" "origin/$branch"; then
        echo -e "${YELLOW}Warning: Could not fast-forward local $branch -- force-updated to origin/$branch${NC}"
      else
        echo -e "${RED}Error: could not force-update refs/heads/$branch${NC}"
      fi
    fi
  else
    git checkout "$branch"
    git pull --no-tags -- origin "$branch" || true
  fi
}

# Copy .env files from validated SHARED_ROOT to validated worktree direct child
copy_env_files() {
  local worktree_path="$1"
  _require_resolved_shared_root copy-env || return 1
  _validate_worktree_child_path copy-env "$worktree_path" existing || return 1

  echo -e "${BLUE}Copying environment files...${NC}"

  # Find all .env* files in validated SHARED_ROOT (excluding .env.example and plain dirs)
  local env_files=()
  local f base
  for f in "$_VALIDATED_SHARED_PHYS"/.env*; do
    [[ -e "$f" || -L "$f" ]] || continue
    base="$(basename -- "$f")"
    # Skip .env.example BEFORE checking symlink/regular constraints
    [[ "$base" == ".env.example" ]] && continue
    # Skip plain non-symlink directories (e.g. .env/ or .envs/); symlinks to dirs still hit -L below.
    if [[ ! -L "$f" && -d "$f" ]]; then
      continue
    fi
    if [[ -L "$f" || ! -f "$f" ]] || _is_mountpoint_node "$f"; then
      _emit_containment_refused env-symlink-or-nonregular copy-env "$f"
      return 1
    fi
    env_files+=("$base")
  done

  if [[ ${#env_files[@]} -eq 0 ]]; then
    echo -e "  ${YELLOW}ℹ️  No .env files found in main repository${NC}"
    return 0
  fi

  # Pre-validate ALL destination and backup paths BEFORE the first copy so any
  # refusal happens before any file in the worktree is modified.
  local env_file source dest
  for env_file in "${env_files[@]}"; do
    dest="$_VALIDATED_CHILD_PHYS/$env_file"
    if [[ -L "$dest" || -L "${dest}.backup" ]]; then
      _emit_containment_refused env-symlink-or-nonregular copy-env "$dest"
      return 1
    fi
    if [[ -e "$dest" ]] && { [[ ! -f "$dest" ]] || _is_mountpoint_node "$dest"; }; then
      _emit_containment_refused env-symlink-or-nonregular copy-env "$dest"
      return 1
    fi
    if [[ -e "${dest}.backup" ]] && { [[ ! -f "${dest}.backup" ]] || _is_mountpoint_node "${dest}.backup"; }; then
      _emit_containment_refused env-symlink-or-nonregular copy-env "${dest}.backup"
      return 1
    fi
  done

  local copied=0 backup n
  for env_file in "${env_files[@]}"; do
    # Revalidate worktree containment immediately before each copy.
    _validate_worktree_child_path copy-env "$worktree_path" existing || return 1
    source="$_VALIDATED_SHARED_PHYS/$env_file"
    dest="$_VALIDATED_CHILD_PHYS/$env_file"

    if [[ -L "$source" || ! -f "$source" ]] || _is_mountpoint_node "$source"; then
      _emit_containment_refused env-symlink-or-nonregular copy-env "$source"
      return 1
    fi
    # Check -L BEFORE -f so live AND dangling symlink destinations/backups are refused.
    if [[ -L "$dest" || -L "${dest}.backup" ]]; then
      _emit_containment_refused env-symlink-or-nonregular copy-env "$dest"
      return 1
    fi
    if [[ -e "$dest" ]] && { [[ ! -f "$dest" ]] || _is_mountpoint_node "$dest"; }; then
      _emit_containment_refused env-symlink-or-nonregular copy-env "$dest"
      return 1
    fi
    if [[ -e "${dest}.backup" ]] && { [[ ! -f "${dest}.backup" ]] || _is_mountpoint_node "${dest}.backup"; }; then
      _emit_containment_refused env-symlink-or-nonregular copy-env "${dest}.backup"
      return 1
    fi

    if [[ -f "$dest" ]]; then
      if cmp -s -- "$source" "$dest"; then
        echo -e "  ${GREEN}✓ $env_file is already the same${NC}"
        continue
      fi
      # Never replace a backup that holds something else: it can be the only copy.
      backup="${dest}.backup"
      n=0
      while [[ -e "$backup" || -L "$backup" ]] && ! cmp -s -- "$dest" "$backup"; do
        n=$((n + 1))
        backup="${dest}.backup.$n"
      done
      if [[ -L "$backup" ]]; then
        _emit_containment_refused env-symlink-or-nonregular copy-env "$backup"
        return 1
      fi
      # A backup holds secrets like its original, and a project's .gitignore often names only `.env`.
      if ! git -C "$_VALIDATED_CHILD_PHYS" check-ignore -q -- "${backup##*/}" 2>/dev/null; then
        _exclude_locally '.env*.backup*' \
          || headless_or_stderr warn "could not add .env*.backup* to .git/info/exclude; do not commit ${backup##*/}"
      fi
      echo -e "  ${YELLOW}⚠️  $env_file already exists, backing up to ${backup##*/}${NC}"
      # `set -e` is off here: every caller runs this function in a condition.
      cp -- "$dest" "$backup" || return 1
    fi

    cp -- "$source" "$dest" || return 1
    echo -e "  ${GREEN}✓ Copied $env_file${NC}"
    copied=$((copied + 1))
  done

  echo -e "  ${GREEN}✓ Copied $copied environment file(s)${NC}"
}

# --- Install-arm helpers (#9269) ---------------------------------------------
# install_deps used to run each package manager unbounded and undiagnosed: a
# denied egress turned `bun install`/`npm ci` into an open-ended retry that
# read as a stalled pipeline (the #9269 incident: ~100 deny-log lines for
# registry.npmjs.org:443 until the caller killed the process). These helpers
# give every arm a bounded reachability preflight that names the blocked host,
# a hard timeout on the install itself, and a shared opt-out — while preserving
# warn-and-continue so worktree creation still completes.

# npm `config get` answers are process-static when the arm dir carries no
# project .npmrc — memoize so N npm-lock app dirs cost one ~1s spawn, not N.
# Same space-separated "key=value" shape as _REGISTRY_PROBE_MEMO.
_NPMREG_MEMO=" "

# Resolve the registry endpoint (scheme://host[:port]) an install arm actually
# installs from. npm goes through `npm config get registry` (bounded by
# pm_probe_to — a wedged npm is local-but-hangable) so a project .npmrc under
# --prefix and user-level config are honored; bun reads bunfig.toml's
# `registry=` then .npmrc (arm dir, then the worktree root); yarn reads
# .yarnrc. The SCHEME is kept so the probe measures what the install will
# actually use (an http:// private registry probed over https reads falsely
# unreachable); userinfo, path, query and fragment are stripped — a repo-
# controlled .npmrc with `registry=https://h.example/?x=${TOKEN}` must not ride
# its expansion into either the probe URL or the marker's host= field. The
# PORT is kept — a port-bearing private registry probed without it would
# misreport unreachable. Known blind spots (all bounded by the install
# timeout): scoped `@scope:registry=` config, .yarnrc.yml (berry)
# `npmRegistryServer`, and .npmrc proxy settings the probe doesn't consult.
_install_registry_host() {
  local dir="$1" runtime="$2"
  local wt_root="${3:-$dir}"
  local url=""
  case "$runtime" in
    npm)
      local npm_key="shared"
      [[ -f "$dir/.npmrc" ]] && npm_key="$dir"
      npm_key="npm:$(_sanitize_marker_field "$npm_key")"
      case "$_NPMREG_MEMO" in
        *" $npm_key="*)
          url="${_NPMREG_MEMO#*" $npm_key="}"
          url="${url%% *}"
          ;;
        *)
          url="$( { ${pm_probe_to[@]+"${pm_probe_to[@]}"} npm --prefix "$dir" config get registry; } 2>/dev/null || true)"
          # Values can't contain whitespace in practice; truncate defensively
          # so a malformed answer can't split the memo's space delimiter.
          _NPMREG_MEMO+="$npm_key=${url%%[[:space:]]*} "
          ;;
      esac
      ;;
    bun)
      # tail -1, not head -1: tail consumes all input so sed never dies on
      # SIGPIPE (rc 141 under pipefail), and .npmrc duplicate-key semantics
      # are last-wins, which tail models for free.
      if [[ -f "$dir/bunfig.toml" ]]; then
        url="$(sed -n 's/^[[:space:]]*registry[[:space:]]*=[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}[[:space:]]*$/\1/p' "$dir/bunfig.toml" | tail -1)"
      fi
      if [[ -z "$url" && -f "$dir/.npmrc" ]]; then
        url="$(sed -n 's/^registry[[:space:]]*=[[:space:]]*//p' "$dir/.npmrc" | tail -1)"
      fi
      if [[ -z "$url" && "$dir" != "$wt_root" && -f "$wt_root/bunfig.toml" ]]; then
        url="$(sed -n 's/^[[:space:]]*registry[[:space:]]*=[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}[[:space:]]*$/\1/p' "$wt_root/bunfig.toml" | tail -1)"
      fi
      if [[ -z "$url" && "$dir" != "$wt_root" && -f "$wt_root/.npmrc" ]]; then
        url="$(sed -n 's/^registry[[:space:]]*=[[:space:]]*//p' "$wt_root/.npmrc" | tail -1)"
      fi
      ;;
    yarn)
      if [[ -f "$dir/.yarnrc" ]]; then
        url="$(sed -n 's/^[[:space:]]*registry[[:space:]]*"\{0,1\}\([^"[:space:]]*\)".*/\1/p' "$dir/.yarnrc" | tail -1)"
      fi
      ;;
    *)
      headless_or_stderr warn "install_deps: unknown runtime '$runtime' — probing the default npm registry"
      ;;
  esac
  if [[ -z "$url" ]]; then
    if [[ "$runtime" == "yarn" ]]; then
      url="https://registry.yarnpkg.com"
    else
      url="https://registry.npmjs.org"
    fi
  fi
  local scheme="${url%%://*}" h="${url#*://}"
  h="${h##*@}"
  h="${h%%[/?#]*}"
  case "$scheme" in
    http|https) printf '%s://%s' "$scheme" "$h" ;;
    *)          printf 'https://%s' "$h" ;;
  esac
}

# Per-endpoint reachability memo, a space-separated "host=rc" string rather
# than declare -A so it survives bash 3.2 (stock macOS), which lacks
# associative arrays. Keys pass through _sanitize_marker_field.
_REGISTRY_PROBE_MEMO=" "

# Bounded preflight: any HTTP response (even 4xx) proves reachability, so `-f`
# is deliberately absent. No credentials on the wire — an unauthenticated GET
# to the registry endpoint the install was already going to contact, on the
# scheme that endpoint actually uses (`--proto '=<scheme>'` pins it — http is
# only probed when the resolved registry is itself http). A missing curl
# returns 0: an absent probe tool must not read as a denied registry — the
# timeout wrap still bounds the arm.
_registry_reachable() {
  local target="$1" key rest rc=0
  key="$(_sanitize_marker_field "$target")"
  case "$_REGISTRY_PROBE_MEMO" in
    *" $key="*)
      rest="${_REGISTRY_PROBE_MEMO#*" $key="}"
      return "${rest%% *}"
      ;;
  esac
  if command -v curl >/dev/null 2>&1; then
    local scheme="${target%%://*}"
    curl --proto "=$scheme" \
      --connect-timeout "$REGISTRY_PROBE_SECS" \
      --max-time "$REGISTRY_PROBE_MAX_SECS" \
      -sS -o /dev/null "$target/" >/dev/null 2>&1 || rc=$?
  fi
  _REGISTRY_PROBE_MEMO+="$key=$rc "
  return "$rc"
}

# Run one install arm under the #9269 contract: registry preflight (skip +
# marker when unreachable), the `install_to` timeout wrap (marker when the
# bound expires — 124 on TERM, 137 on -k SIGKILL escalation, both are "the
# bound hit", never "the install failed"), and the pre-existing
# warn-and-continue on any other nonzero rc. The caller's banner prints ONLY
# after the probe passes — a skipped arm must never emit a started-then-skipped
# pair. Always returns 0: install failure must never abort worktree creation.
_run_install() {
  local label="$1" runtime="$2" dir="$3" wt_root="$4" banner="$5" ok_msg="$6" fail_msg="$7"
  shift 7

  local target safe_target
  target="$(_install_registry_host "$dir" "$runtime" "$wt_root")"
  # One sanitized form for both channels — a multi-line `npm config` answer or a
  # crafted .npmrc must not inject extra lines into the headless log either.
  # `target` keeps scheme://host[:port]; the marker field flattens `:`/`/` to
  # `_` by _sanitize_marker_field's allowlist (documented transform).
  safe_target="$(_sanitize_marker_field "$target")"
  # The bare host separately — `host=` names the machine, `endpoint=` keeps
  # scheme+port (sanitized: `:`/`/` flatten to `_`).
  local safe_host
  safe_host="${target#*://}"; safe_host="${safe_host%%:*}"; safe_host="${safe_host%%/*}"
  safe_host="$(_sanitize_marker_field "$safe_host")"
  if ! _registry_reachable "$target"; then
    echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=registry-unreachable host=$safe_host endpoint=$safe_target arm=$(_sanitize_marker_field "$label")"
    headless_or_stderr warn "install skipped for $label — registry $safe_target is unreachable from here (egress denied or offline); run installs inside the worktree when network permits"
    return 0
  fi

  echo -e "${BLUE}${banner}${NC}"
  local out="" rc=0 bound=0
  if [[ ${#install_to[@]} -gt 0 ]]; then
    bound=1
    out="$( { ${install_to[@]+"${install_to[@]}"} "$@"; } 2>&1 )" || rc=$?
  else
    if [[ "${_INSTALL_BOUND_WARNED:-}" != "1" ]]; then
      _INSTALL_BOUND_WARNED=1
      # stdout-visible: in headless mode stderr diverts to a per-PID logfile,
      # and with curl also absent the original unbounded-hang class recurs —
      # the marker is the only stream an orchestrator reliably sees.
      echo "SOLEUR_WORKTREE_INSTALL_UNBOUNDED arm=$(_sanitize_marker_field "$label")"
      headless_or_stderr warn "no timeout/gtimeout binary on this host — installs run unbounded (the registry preflight still applies, but only while curl exists)"
    fi
    out="$( "$@" 2>&1 )" || rc=$?
  fi

  case "$rc" in
    0)
      echo -e "  ${GREEN}${ok_msg}${NC}"
      ;;
    *)
      if [[ "$bound" == 1 ]] && { [[ "$rc" == 124 ]] || [[ "$rc" == 137 ]]; }; then
        # timeout(1): 124 = TERM expiry, 137 = -k escalated to SIGKILL — both
        # are "the bound hit", never "the install failed". A 124/137 arriving
        # on the unbounded fallback path is a natural child exit, so it falls
        # through to the ordinary failure branch. Residual: on the bounded
        # path a child naturally exiting 124/137 (e.g. OOM-killed) is still
        # reported reason=timeout — timeout(1) can't distinguish them.
        echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=timeout arm=$(_sanitize_marker_field "$label") secs=$INSTALL_TIMEOUT_SECS"
        headless_or_stderr warn "install for $label exceeded ${INSTALL_TIMEOUT_SECS}s and was killed — re-run it inside the worktree (rm -rf node_modules first if a partial tree was left)"
        echo "  $out" >&2
      else
        # warn-and-continue, but stdout-marked too — an every-arm-failed run
        # is otherwise stdout-indistinguishable from a healthy install.
        echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=failed arm=$(_sanitize_marker_field "$label") rc=$rc"
        echo -e "  ${YELLOW}Warning: ${fail_msg}${NC}" >&2
        echo "  $out" >&2
      fi
      ;;
  esac
  return 0
}

# Install dependencies in a newly created worktree
install_deps() {
  local worktree_path="$1"

  # Opt-out gate (#9269): skips BOTH install blocks; the hook-dep enumeration
  # below still runs unconditionally so the resulting state is reported
  # honestly — including "hook dep missing" when nothing was installed. A
  # future THIRD install site must live inside a `SKIP_INSTALL != true` gate
  # too — opting out is meaningless if a new arm bypasses the check.
  if [[ "$SKIP_INSTALL" == true ]]; then
    echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=opt-out"
    headless_or_stderr warn "dependency install skipped (--no-install / SOLEUR_WORKTREE_SKIP_INSTALL=1); run installs inside the worktree when needed"
  fi

  # --- Root-level dependency install ---
  # Lockfile-detecting, mirroring the per-app branch below. The root branch used to
  # hardcode `bun install --frozen-lockfile`; once ADR-191 deleted root bun.lock that
  # became an unconditional failure, so EVERY worktree created by /one-shot, /work or
  # /ship would print "Warning: bun install failed" and ship with no root node_modules
  # -- breaking `bun test plugins/soleur/` and the pre-push hook on every fresh
  # worktree, including any follow-up to the change that deleted the lockfile.
  if [[ "$SKIP_INSTALL" != true ]] && [[ -f "$worktree_path/package.json" ]] && [[ ! -d "$worktree_path/node_modules" ]]; then
    local -a root_install_cmd=()
    local root_runtime=""
    if [[ -f "$worktree_path/bun.lockb" ]] || [[ -f "$worktree_path/bun.lock" ]]; then
      if command -v bun &>/dev/null; then
        # Dispatches on the TENANT repo lockfile.
        # ADR-191 makes npm the lockfile of record for THIS repo; a bun-based tenant
        # repo must still get bun install, and this branch only runs when a bun lockfile
        # is present. Waived per-line, not per-file, so a naked reintroduction elsewhere
        # in this script is still caught.
        root_install_cmd=(bun install --frozen-lockfile --cwd "$worktree_path") # lint-workflow-install-sites: allow-bun
        root_runtime="bun"
      else
        echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=tool-missing runtime=bun arm=root-bun"
        echo -e "  ${YELLOW}Warning: root has a bun lockfile but bun not found -- install manually${NC}" >&2
      fi
    elif [[ -f "$worktree_path/package-lock.json" ]]; then
      if command -v npm &>/dev/null; then
        # --ignore-scripts: this runs on the operator machine for every worktree the
        # pipeline creates, and the repo root has no .npmrc floor (ADR-191 root exemption),
        # so it is the one install site with neither protection. The bun form it replaced
        # ran no install scripts either, so this preserves behaviour rather than adding a
        # restriction.
        root_install_cmd=(npm ci --ignore-scripts --prefix "$worktree_path")
        root_runtime="npm"
      else
        echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=tool-missing runtime=npm arm=root-npm"
        echo -e "  ${YELLOW}Warning: root has package-lock.json but npm not found -- install manually${NC}" >&2
      fi
    else
      echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=no-lockfile arm=root"
      echo -e "  ${YELLOW}Warning: root package.json has no recognized lockfile -- skip${NC}" >&2
    fi

    if [[ ${#root_install_cmd[@]} -gt 0 ]]; then
      _run_install "root-$root_runtime" "$root_runtime" "$worktree_path" "$worktree_path" \
        "Installing dependencies (${root_runtime})..." \
        "Dependencies installed" \
        "${root_runtime} install failed -- run manually in the worktree" \
        "${root_install_cmd[@]}"
    fi
  fi

  # --- Subdirectory dependency install ---
  # Scan apps/*/ for package.json files and install per-directory.
  # Follows the same null-glob-safe pattern as copy_env_files().
  local app_dir
  if [[ "$SKIP_INSTALL" != true ]]; then
  for app_dir in "$worktree_path"/apps/*/; do
    [[ -d "$app_dir" ]] || continue
    [[ -f "$app_dir/package.json" ]] || continue
    [[ -d "$app_dir/node_modules" ]] && continue

    local app_name
    app_name=$(basename "$app_dir")

    local -a install_cmd=()
    local app_runtime=""
    if [[ -f "$app_dir/bun.lockb" ]] || [[ -f "$app_dir/bun.lock" ]]; then
      if command -v bun &>/dev/null; then
        # Same tenant-lockfile dispatch as the
        # root branch above; reached only when the app directory carries a bun lockfile.
        install_cmd=(bun install --frozen-lockfile --cwd "$app_dir") # lint-workflow-install-sites: allow-bun
        app_runtime="bun"
      else
        echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=tool-missing runtime=bun arm=$(_sanitize_marker_field "app-$app_name")"
        echo -e "  ${YELLOW}Warning: $app_name has bun lockfile but bun not found -- skip${NC}" >&2
        continue
      fi
    elif [[ -f "$app_dir/package-lock.json" ]]; then
      if command -v npm &>/dev/null; then
        install_cmd=(npm ci --ignore-scripts --prefix "$app_dir")
        app_runtime="npm"
      else
        echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=tool-missing runtime=npm arm=$(_sanitize_marker_field "app-$app_name")"
        echo -e "  ${YELLOW}Warning: $app_name has package-lock.json but npm not found -- skip${NC}" >&2
        continue
      fi
    elif [[ -f "$app_dir/yarn.lock" ]]; then
      if command -v yarn &>/dev/null; then
        install_cmd=(yarn install --frozen-lockfile --cwd "$app_dir")
        app_runtime="yarn"
      else
        echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=tool-missing runtime=yarn arm=$(_sanitize_marker_field "app-$app_name")"
        echo -e "  ${YELLOW}Warning: $app_name has yarn.lock but yarn not found -- skip${NC}" >&2
        continue
      fi
    else
      echo "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=no-lockfile arm=$(_sanitize_marker_field "app-$app_name")"
      echo -e "  ${YELLOW}Warning: $app_name has package.json but no lockfile -- skip${NC}" >&2
      continue
    fi

    _run_install "app-$app_name" "$app_runtime" "$app_dir" "$worktree_path" \
      "Installing dependencies for $app_name..." \
      "$app_name dependencies installed" \
      "$app_name install failed -- run manually" \
      "${install_cmd[@]}"
  done
  fi

  # --- Hook-required binary enumeration ---
  # The pre-commit hooks resolve their pinned binaries from the worktree's OWN
  # node_modules/.bin (lefthook.yml's `markdown-lint` hook is the source of
  # truth for this list; #8580). Every install failure arm above warns and
  # CONTINUES, so a worktree can be reported "created" while the binaries its
  # hooks need were never installed — the first docs commit then hard-fails.
  # This runs unconditionally so it covers both the install path and the
  # node_modules-already-present skip path, converting silent warn-and-continue
  # into a visible per-binary diagnosis at the moment of creation.
  #
  # Bare names in the array; the .bin path is composed via $hb. This file is in
  # the M7a single-invoker scan set (it greps every .sh under plugins/ for the
  # literal token the composed path would spell), so that literal must never
  # appear here — including in output text, which names $hb instead.
  local -a HOOK_REQUIRED_BINS=("markdownlint")
  local hb
  for hb in "${HOOK_REQUIRED_BINS[@]}"; do
    if [[ -x "$worktree_path/node_modules/.bin/$hb" ]]; then
      echo -e "  ${GREEN}✓ hook dep present: $hb${NC}"
    else
      echo -e "  ${YELLOW}Warning: hook dep missing: $hb -- run: npm ci --ignore-scripts --prefix $worktree_path (lockfile-less repo: npm install --ignore-scripts --prefix $worktree_path)${NC}" >&2
    fi
  done
}

# Auto-heal a stale, EMPTY orphan branch left behind by a prior aborted
# create/one-shot run, so a fresh create of the same branch proceeds cleanly
# instead of stranding the operator with a hand-cleanup step (the failure a
# prior aborted 2026-07-05 run hit: it had pushed `feat-one-shot-<name>-*` with
# zero commits and no PR, and the next attempt had to be rescued by a manual
# `git push origin --delete`).
#
# STRICTLY SCOPED — the auto-delete only ever fires when ALL hold:
#   1. the branch name EXACTLY equals the one this run is about to create
#      (so we only touch our own aborted-attempt namespace, never a sibling's);
#   2. it is provably EMPTY — 0 commits ahead of its base (origin/<from>);
#   3. no LIVE (open/merged) PR is attached (a parallel session may have opened a
#      draft before committing — that collision is left untouched, never healed).
# Real work (commits) or a live PR is left untouched and logged for the operator's
# run log (these warnings are informational only — no automated caller gate
# consumes heal's output; one-shot's Step 0a.5 collision gate is issue-ref-based
# and runs BEFORE create). Fully fail-open: any probe/network/auth failure warns
# and returns 0 — healing must NEVER block worktree creation. Runs identically
# from the CLI and the web (Concierge) surface, since both call this script's
# `create`/`feature` path — that is the CLI/web parity guarantee.
heal_stale_branch() {
  local branch="$1"
  local from_branch="${2:-main}"
  [[ -n "$branch" ]] || return 0

  # A branch checked out in ANY worktree is ACTIVE, not a stale orphan — never
  # heal it (guards both the remote delete and the local prune below in one place;
  # a checked-out branch is exactly the thing we must not touch).
  local _wt_probe=0
  _porcelain_has_line "branch refs/heads/$branch" || _wt_probe=$?
  # 0 = checked out (active). 2 = the listing could not be read. Only a definite
  # 1 (absent) may fall through to the remote delete / local prune below — "we
  # could not tell" must never authorise deleting someone's branch.
  if [[ "$_wt_probe" != "1" ]]; then
    return 0
  fi

  local remote_ref="refs/remotes/origin/$branch"

  # Base to measure "empty" against: the freshly-fetched origin/<from>, else the
  # local <from>. If neither resolves we cannot judge emptiness — bail rather than
  # risk deleting a branch that only LOOKS empty against a missing base. This
  # deliberately does NOT reuse fetch_origin_branch_base(): that helper falls back
  # to FETCH_HEAD / the literal branch name (never bails), which would be an unsafe
  # emptiness baseline here — heal must bail, not measure against a wrong base.
  git fetch --no-tags -- origin "$from_branch" >/dev/null 2>&1 || true
  local base_ref
  if git rev-parse --verify --quiet "refs/remotes/origin/$from_branch" >/dev/null 2>&1; then
    base_ref="refs/remotes/origin/$from_branch"
  elif git rev-parse --verify --quiet "refs/heads/$from_branch" >/dev/null 2>&1; then
    base_ref="refs/heads/$from_branch"
  else
    return 0
  fi

  # --- Remote orphan ---
  # Resolve the remote tip via a direct ls-remote query (a SHA), NOT a cached
  # refs/remotes/origin/<branch> tracking ref — bare clones created without the
  # standard `+refs/heads/*:refs/remotes/origin/*` fetch refspec never populate
  # those tracking refs, so relying on them silently skips the heal. The fetch
  # brings the tip's objects local so rev-list can measure it.
  git fetch --no-tags -- origin "$branch" >/dev/null 2>&1 || true
  # Full `refs/heads/<branch>` (not the bare name) so ls-remote's tail-at-slash
  # matching can't false-match a suffix branch (e.g. `sub/<branch>`). The trailing
  # `|| remote_sha=""` keeps a non-zero ls-remote (offline) set -e-safe.
  local remote_sha
  remote_sha="$(git ls-remote --heads origin "refs/heads/$branch" 2>/dev/null | awk 'NR==1{print $1}')" || remote_sha=""
  if [[ -n "$remote_sha" ]]; then
    local ahead
    ahead="$(git rev-list --count "$base_ref..$remote_sha" 2>/dev/null || echo unknown)"
    if [[ "$ahead" == "0" ]]; then
      # Empty vs base. Refuse to delete if a LIVE PR exists. The PR probe has THREE
      # outcomes — and the error case must fail SAFE (asymmetry matters: unlike the
      # emptiness probe, a wrong "no PR" answer deletes a parallel session's draft):
      #   gh ABSENT          → policy: exact-name + empty is sufficient evidence of
      #                        a prior aborted run → allow delete.
      #   gh present, OK      → trust the count (0 = no live PR → delete).
      #   gh present, ERRORED → unknown (auth/rate-limit/network) → do NOT delete;
      #                        a transient gh outage must not yank a live PR's branch.
      local pr_check="absent" live_pr="0"
      if command -v gh >/dev/null 2>&1; then
        if live_pr="$(gh pr list --head "$branch" --state all \
             --json state --jq '[.[] | select(.state=="OPEN" or .state=="MERGED")] | length' 2>/dev/null)" \
           && [[ -n "$live_pr" ]]; then
          pr_check="ok"
        else
          pr_check="error"; live_pr=""
        fi
      fi
      if [[ "$pr_check" == "error" ]]; then
        headless_or_stderr warn "remote branch origin/$branch is empty but gh could not confirm PR state — NOT auto-deleting (fail-safe); logged for the operator's run log"
      elif [[ "$live_pr" == "0" ]]; then
        if git push origin --delete "$branch" >/dev/null 2>&1; then
          headless_or_stderr warn "auto-healed stale empty remote branch origin/$branch (0 commits ahead of $from_branch, no live PR) — left by a prior aborted run"
        else
          headless_or_stderr warn "stale empty remote branch origin/$branch detected but delete failed (offline / no push auth) — continuing; a fresh push will fast-forward it"
        fi
      else
        headless_or_stderr warn "remote branch origin/$branch is empty but has a live PR — NOT auto-deleting; logged for the operator's run log"
      fi
    else
      headless_or_stderr warn "remote branch origin/$branch has $ahead commit(s) ahead of $from_branch — NOT auto-deleting (real work); logged for the operator's run log"
    fi
  else
    # Not on remote (already deleted, or never pushed). Prune any stale tracking ref.
    git update-ref -d "$remote_ref" 2>/dev/null || true
  fi

  # --- Local orphan ref (would block `git worktree add -b <branch>`) ---
  # The not-checked-out condition is already guaranteed by the early return at the
  # top, so only the emptiness gate remains. `git branch -D` skips git's merge
  # check, but `lahead == 0` (0 commits ahead of base) is the correct substitute:
  # a ref with unique unpushed commits reads lahead > 0 and is kept.
  if git show-ref --verify --quiet "refs/heads/$branch"; then
    local lahead
    lahead="$(git rev-list --count "$base_ref..refs/heads/$branch" 2>/dev/null || echo unknown)"
    if [[ "$lahead" == "0" ]]; then
      if git branch -D "$branch" >/dev/null 2>&1; then
        headless_or_stderr warn "auto-healed stale empty local branch $branch (0 commits ahead of $from_branch) — would have blocked worktree add"
      fi
    fi
  fi

  return 0
}

# Create a new worktree
create_worktree() {
  if _inside_worktree_of "${1:-}" create-reentry; then
    return 0
  fi
  _require_resolved_shared_root create || exit 1
  local branch_name="${1:-}"
  local from_branch="${2:-main}"

  if [[ -z "$branch_name" ]]; then
    echo -e "${RED}Error: Branch name required${NC}"
    exit 1
  fi
  if [[ "$branch_name" == -* ]]; then
    echo -e "${RED}Error: Branch name cannot start with '-': $branch_name${NC}" >&2
    exit 1
  fi
  if [[ "$from_branch" == -* ]] || _path_has_crlf "$from_branch"; then
    echo -e "${RED}Error: Base branch name is invalid: $from_branch${NC}" >&2
    exit 1
  fi

  # Derived ONCE and used for every on-disk/lease identity below. The raw
  # $branch_name stays the git ref (see `git worktree add -b` further down):
  # the slug is a filesystem and lease-key concern, never a ref concern.
  local safe_branch
  safe_branch="$(_safe_worktree_name "$branch_name")"
  local worktree_path="$WORKTREE_DIR/$safe_branch"

  # Validate physical direct-child containment BEFORE re-entry, ensure_bare_config,
  # or heal_stale_branch touch anything on disk.
  _validate_worktree_child_path create "$worktree_path" creatable || exit 1
  worktree_path="$_VALIDATED_CHILD_PHYS"

  _handover_existing "$branch_name" create
  if _held_elsewhere "$branch_name" "$worktree_path" create-reentry; then
    return 0
  fi

  # Check if worktree already exists
  if [[ -d "$worktree_path" ]]; then
    local existing_branch=""
    existing_branch="$(git -C "$worktree_path" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")"
    if [[ -n "$existing_branch" && "$existing_branch" != "$branch_name" ]]; then
      echo "SOLEUR_WORKTREE_SLUG_COLLISION dir=$(_sanitize_marker_field "$(basename -- "$worktree_path")") requested=$(_sanitize_marker_field "$branch_name") actual=$(_sanitize_marker_field "$existing_branch") reason=directory-holds-different-branch"
      if [[ "$safe_branch" != "$branch_name" ]]; then
        echo -e "${RED}Refusing: $worktree_path holds branch '$existing_branch', not '$branch_name'.${NC}" >&2
        echo -e "${RED}'$branch_name' slugifies to '$safe_branch', which collides with an existing worktree.${NC}" >&2
        echo -e "${RED}Creating it here would silently put you on '$existing_branch' and never create '$branch_name'.${NC}" >&2
        echo -e "${YELLOW}Pick a non-colliding branch name, or remove $worktree_path first.${NC}" >&2
        exit 1
      fi
      headless_or_stderr warn "worktree $worktree_path is on branch '$existing_branch', not '$branch_name' — entering it anyway (pre-existing divergence, see #7408 review)"
    fi
    echo -e "${YELLOW}Worktree already exists at: $worktree_path${NC}"
    local response="n"
    if [[ "$YES_FLAG" == "true" ]]; then
      response="y"
    else
      echo -e "Switch to it instead? (y/n)"
      read -r response
    fi
    if [[ "$response" == "y" ]]; then
      _acquire_worktree_lease "$safe_branch" create-reentry notrap || true
      switch_worktree "$safe_branch"
    fi
    return
  fi

  echo -e "${BLUE}Creating worktree: $branch_name${NC}"
  echo "  From: $from_branch"
  echo "  Path: $worktree_path"
  echo ""
  local response
  if [[ "$YES_FLAG" == "true" ]]; then
    response="y"
  else
    echo "Proceed? (y/n)"
    read -r response
  fi

  if [[ "$response" != "y" ]]; then
    echo -e "${YELLOW}Cancelled${NC}"
    return
  fi

  if ! ensure_bare_config; then
    echo -e "${RED}Cannot create worktree — wedged on an unremovable git lock (see SOLEUR_GIT_LOCK_UNREMOVABLE above).${NC}" >&2
    exit 1
  fi

  # Auto-heal a stale empty orphan branch from a prior aborted run before we
  # try to (re)create the branch of the same name — see heal_stale_branch().
  heal_stale_branch "$branch_name" "$from_branch"

  # Revalidate immediately before creating directories or modifying .gitignore.
  _validate_worktree_child_path create "$worktree_path" creatable || exit 1
  worktree_path="$_VALIDATED_CHILD_PHYS"

  if _worktree_admin_readonly; then
    _handover_new "$branch_name" "$from_branch" create
  fi

  # Create worktree directory and update shared-root .gitignore
  mkdir -p -- "$_VALIDATED_WORKTREE_DIR_PHYS"
  ensure_gitignore || exit 1
  _pin_shared_mainworktree

  # Base on origin/<from> by default (avoids local-ref lock contention, #3741);
  # --update-local-main opt-in keeps the legacy behavior.
  local BASE_REF TRACK_FLAG
  resolve_base_ref "$from_branch"

  _acquire_worktree_lease "$safe_branch" create trap || true

  # Revalidate immediately before `git worktree add`.
  _validate_worktree_child_path create "$worktree_path" creatable || exit 1
  worktree_path="$_VALIDATED_CHILD_PHYS"

  echo -e "${BLUE}Creating worktree from $BASE_REF...${NC}"
  # shellcheck disable=SC2086 # intentional unquoted $TRACK_FLAG: empty string must elide
  git worktree add $TRACK_FLAG -b "$branch_name" -- "$worktree_path" "$BASE_REF"

  # Verify BEFORE fixing config — most honest check of worktree health
  verify_worktree_created "$worktree_path" "$branch_name" "$BASE_REF"

  if ! ensure_bare_config; then
    echo -e "${RED}Worktree created but shared-config repair is wedged on an unremovable git lock (see SOLEUR_GIT_LOCK_UNREMOVABLE above).${NC}" >&2
    exit 1
  fi

  if [[ "$IS_BARE" == "true" ]]; then
    seed_worktree_bare_false "$worktree_path" || true
  fi

  if ! ensure_worktree_identity "$worktree_path"; then
    echo -e "${RED}Cannot create worktree — git identity could not be set (see SOLEUR_GIT_LOCK_IDENTITY_WEDGED above).${NC}" >&2
    exit 1
  fi

  _furnish_worktree "$worktree_path"

  echo -e "${GREEN}✓ Worktree created successfully!${NC}"
  echo -e "${BLUE}Worktree leased; release on session exit.${NC}"
  echo ""
  echo "To switch to this worktree:"
  echo -e "${BLUE}cd $worktree_path${NC}"
  echo ""
}

# Spec directory, environment files, dependencies and first push of a feature worktree. Shared by
# create_for_feature and adopt_worktree. $1 worktree path, $2 branch.
_furnish_feature_worktree() {
  local worktree_path="$1" branch_name="$2" safe_branch spec_dir
  safe_branch="$(_safe_worktree_name "$branch_name")"

  # Create spec directory inside the worktree so it's tracked on the feature branch
  if [[ -d "$worktree_path/knowledge-base" && ! -L "$worktree_path/knowledge-base" ]]; then
    _validate_worktree_child_path feature "$worktree_path" existing || exit 1
    worktree_path="$_VALIDATED_CHILD_PHYS"
    spec_dir="$worktree_path/knowledge-base/project/specs/$safe_branch"
    if ! _has_symlink_or_mountpoint_under "$worktree_path" "knowledge-base/project/specs/$safe_branch"; then
      mkdir -p -- "$spec_dir"
      echo -e "${GREEN}Created spec directory: $spec_dir${NC}"
    else
      _emit_containment_refused candidate-symlink feature "$spec_dir"
      exit 1
    fi
  fi

  _furnish_worktree "$worktree_path"

  local push_ok=true
  if ! git -C "$worktree_path" push -u origin "$branch_name" 2>/dev/null; then
    push_ok=false
  elif [[ -z "$(git -C "$worktree_path" ls-remote --heads origin "$branch_name" 2>/dev/null)" ]]; then
    push_ok=false
  fi
  if [[ "$push_ok" == "false" ]]; then
    echo "SOLEUR_FEATURE_PUSH_FAILED branch=$branch_name"
    headless_or_stderr warn "git push -u origin $branch_name failed; branch is local-only and may be reaped after the lease expires. Run \`git push -u origin $branch_name\` once network is available."
  fi
}

# Create a worktree for a feature with spec directory
# Simplified version: no prompts, just creates everything
create_for_feature() {
  if _inside_worktree_of "feat-${1:-}" feature-reentry; then
    return 0
  fi
  _require_resolved_shared_root feature || exit 1
  local name="${1:-}"
  local from_branch="${2:-main}"

  if [[ -z "$name" ]]; then
    echo -e "${RED}Error: Feature name required${NC}"
    echo "Usage: worktree-manager.sh feature <name> [from-branch]"
    exit 1
  fi
  if [[ "$name" == -* ]]; then
    echo -e "${RED}Error: Feature name cannot start with '-': $name${NC}" >&2
    exit 1
  fi
  if [[ "$from_branch" == -* ]] || _path_has_crlf "$from_branch"; then
    echo -e "${RED}Error: Base branch name is invalid: $from_branch${NC}" >&2
    exit 1
  fi

  local branch_name="feat-$name"
  local safe_branch
  safe_branch="$(_safe_worktree_name "$branch_name")"
  local worktree_path="$WORKTREE_DIR/$safe_branch"

  # Validate physical direct-child containment BEFORE re-entry, ensure_bare_config,
  # or heal_stale_branch touch anything on disk.
  _validate_worktree_child_path feature "$worktree_path" creatable || exit 1
  worktree_path="$_VALIDATED_CHILD_PHYS"
  local spec_dir="$worktree_path/knowledge-base/project/specs/$safe_branch"

  _handover_existing "$branch_name" feature
  if _held_elsewhere "$branch_name" "$worktree_path" feature-reentry; then
    return 0
  fi

  # Check if worktree already exists
  if [[ -d "$worktree_path" ]]; then
    echo -e "${YELLOW}Worktree already exists: $worktree_path${NC}"
    echo -e "${BLUE}Spec directory: $spec_dir${NC}"
    _acquire_worktree_lease "$safe_branch" feature-reentry notrap || true
    return 0
  fi

  echo -e "${BLUE}Creating feature: $name${NC}"
  echo "  Branch: $branch_name"
  echo "  Worktree: $worktree_path"
  echo "  Spec dir: $spec_dir"
  echo ""

  if ! ensure_bare_config; then
    echo -e "${RED}Cannot create worktree — wedged on an unremovable git lock (see SOLEUR_GIT_LOCK_UNREMOVABLE above).${NC}" >&2
    exit 1
  fi

  # Auto-heal a stale empty orphan branch from a prior aborted run before we
  # try to (re)create the branch of the same name — see heal_stale_branch().
  heal_stale_branch "$branch_name" "$from_branch"

  # Revalidate immediately before creating directories or modifying .gitignore.
  _validate_worktree_child_path feature "$worktree_path" creatable || exit 1
  worktree_path="$_VALIDATED_CHILD_PHYS"
  spec_dir="$worktree_path/knowledge-base/project/specs/$safe_branch"

  if _worktree_admin_readonly; then
    _handover_new "$branch_name" "$from_branch" feature
  fi

  # Ensure directories exist
  mkdir -p -- "$_VALIDATED_WORKTREE_DIR_PHYS"
  ensure_gitignore || exit 1
  _pin_shared_mainworktree

  local base_ref
  local track_flag=""
  if [[ "$UPDATE_LOCAL_MAIN" == "true" ]]; then
    update_branch_ref "$from_branch"
    base_ref="$from_branch"
  else
    base_ref="$(fetch_origin_branch_base "$from_branch")"
    track_flag="--no-track"
  fi

  _acquire_worktree_lease "$safe_branch" feature trap || true

  # Revalidate immediately before `git worktree add`.
  _validate_worktree_child_path feature "$worktree_path" creatable || exit 1
  worktree_path="$_VALIDATED_CHILD_PHYS"
  spec_dir="$worktree_path/knowledge-base/project/specs/$safe_branch"

  echo -e "${BLUE}Creating worktree from $base_ref...${NC}"
  # shellcheck disable=SC2086 # intentional unquoted $track_flag: empty string must elide
  git worktree add $track_flag -b "$branch_name" -- "$worktree_path" "$base_ref"

  # Verify BEFORE fixing config — most honest check of worktree health
  verify_worktree_created "$worktree_path" "$branch_name" "$base_ref"

  if ! ensure_bare_config; then
    echo -e "${RED}Worktree created but shared-config repair is wedged on an unremovable git lock (see SOLEUR_GIT_LOCK_UNREMOVABLE above).${NC}" >&2
    exit 1
  fi

  if [[ "$IS_BARE" == "true" ]]; then
    seed_worktree_bare_false "$worktree_path" || true
  fi

  if ! ensure_worktree_identity "$worktree_path"; then
    echo -e "${RED}Cannot create worktree — git identity could not be set (see SOLEUR_GIT_LOCK_IDENTITY_WEDGED above).${NC}" >&2
    exit 1
  fi

  _furnish_feature_worktree "$worktree_path" "$branch_name"

  echo ""
  echo -e "${GREEN}Feature setup complete!${NC}"
  echo -e "${BLUE}Worktree leased; release on session exit.${NC}"
  echo ""
  echo "Next steps:"
  echo -e "  1. ${BLUE}cd $worktree_path${NC}"
  echo -e "  2. Create spec: ${BLUE}knowledge-base/project/specs/$safe_branch/spec.md${NC}"
  echo -e "  3. Open draft PR: ${BLUE}bash $SCRIPT_DIR/worktree-manager.sh draft-pr${NC}"
  echo ""
}

# List all worktrees
list_worktrees() {
  echo -e "${BLUE}Available worktrees:${NC}"
  echo ""

  if [[ "$SHARED_ROOT_STATE" != "resolved" || -z "$SHARED_ROOT" || -z "$WORKTREE_DIR" ]]; then
    echo -e "${YELLOW}Degraded mode: shared worktree root is unresolved (${SHARED_ROOT_REASON:-unresolved}); skipping fallback enumeration.${NC}"
    if [[ -n "$LOCAL_ROOT" ]]; then
      echo ""
      echo -e "${BLUE}Current worktree:${NC}"
      local local_branch
      local_branch="$(git -C "$LOCAL_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"
      echo "  Branch: $local_branch"
      echo "  Path: $LOCAL_ROOT"
    fi
    return 0
  fi

  _validate_shared_worktree_dir list || return 1

  local count=0
  local worktree_path worktree_name wt_branch wt_phys
  if [[ -d "$_VALIDATED_WORKTREE_DIR_PHYS" ]]; then
    for worktree_path in "$_VALIDATED_WORKTREE_DIR_PHYS"/*; do
      [[ -e "$worktree_path" || -L "$worktree_path" ]] || continue
      if [[ -L "$worktree_path" ]]; then
        _emit_containment_refused candidate-symlink list "$worktree_path"
        return 1
      fi
      [[ -d "$worktree_path" ]] || continue
      _validate_worktree_child_path list "$worktree_path" existing || return 1
      wt_phys="$_VALIDATED_CHILD_PHYS"
      if [[ -e "$wt_phys/.git" ]]; then
        count=$((count + 1))
        worktree_name="$(basename -- "$wt_phys")"
        wt_branch="$(git -C "$wt_phys" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"
        if [[ -n "$LOCAL_ROOT" && "$LOCAL_ROOT" == "$wt_phys" ]]; then
          echo -e "${GREEN}✓ $worktree_name${NC} (current) → branch: $wt_branch"
        else
          echo -e "  $worktree_name → branch: $wt_branch"
        fi
      fi
    done
  fi

  # Worktrees that git knows in any other place, with their path.
  _load_linked_worktrees || headless_or_stderr warn "'git worktree list' failed; only .worktrees is listed"
  for worktree_path in "${_LINKED_WORKTREES[@]}"; do
    [[ "${worktree_path%/*}" != "$_VALIDATED_WORKTREE_DIR_PHYS" ]] || continue
    count=$((count + 1))
    worktree_name="$(basename -- "$worktree_path")"
    wt_branch="$(git -C "$worktree_path" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"
    if [[ "$LOCAL_ROOT" == "$worktree_path" ]]; then
      echo -e "${GREEN}✓ $worktree_name${NC} (current) → branch: $wt_branch ($worktree_path)"
    else
      echo -e "  $worktree_name → branch: $wt_branch ($worktree_path)"
    fi
  done

  if [[ $count -eq 0 ]]; then
    echo -e "${YELLOW}No worktrees found${NC}"
  else
    echo ""
    echo -e "${BLUE}Total: $count worktree(s)${NC}"
  fi

  echo ""
  if [[ "$IS_BARE" == "true" ]]; then
    echo -e "${YELLOW}Bare root (no working tree):${NC}"
    echo "  Path: $SHARED_ROOT"
  else
    echo -e "${BLUE}Main repository:${NC}"
    local main_branch
    main_branch="$(git -C "$SHARED_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"
    echo "  Branch: $main_branch"
    echo "  Path: $SHARED_ROOT"
  fi
  if [[ -n "$LOCAL_ROOT" && "$LOCAL_ROOT" != "$SHARED_ROOT" ]]; then
    echo ""
    echo -e "${BLUE}Current worktree:${NC}"
    local cur_branch
    cur_branch="$(git -C "$LOCAL_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"
    echo "  Branch: $cur_branch"
    echo "  Path: $LOCAL_ROOT"
  fi
}

# Switch to a worktree
switch_worktree() {
  _require_resolved_shared_root switch || exit 1
  _validate_shared_worktree_dir switch || exit 1
  local worktree_name="${1:-}"

  if [[ -z "$worktree_name" ]]; then
    if [[ "$YES_FLAG" == "true" ]]; then
      echo -e "${RED}Error: --yes requires a worktree name argument${NC}"
      exit 1
    fi
    list_worktrees
    echo -e "${BLUE}Switch to which worktree? (enter name)${NC}"
    read -r worktree_name
  fi

  # Reject traversal or absolute inputs before constructing any path.
  if [[ -z "$worktree_name" || "$worktree_name" == /* || "$worktree_name" == "." || "$worktree_name" == ".." || "$worktree_name" == */.. || "$worktree_name" == ../* || "$worktree_name" == */../* || "$worktree_name" == */. || "$worktree_name" == ./* || "$worktree_name" == */./* ]]; then
    _emit_containment_refused switch-traversal switch "$worktree_name"
    exit 1
  fi

  local safe_name
  safe_name="$(_safe_worktree_name "$worktree_name")"
  local worktree_path="$_VALIDATED_WORKTREE_DIR_PHYS/$safe_name"
  local _legacy_nested=false

  # LEGACY-NESTED FALLBACK (hardened: no .., no symlinks/mountpoints under W_phys).
  _validate_shared_worktree_dir switch || exit 1
  if [[ ! -d "$worktree_path" && "$worktree_name" == */* && -d "$_VALIDATED_WORKTREE_DIR_PHYS/$worktree_name" ]]; then
    if _has_symlink_or_mountpoint_under "$_VALIDATED_WORKTREE_DIR_PHYS" "$worktree_name"; then
      _emit_containment_refused switch-traversal switch "$worktree_name"
      exit 1
    fi
    local _leg_phys=""
    if ! _leg_phys="$(_canon_existing_dir "$_VALIDATED_WORKTREE_DIR_PHYS/$worktree_name")" || [[ "$_leg_phys" != "$_VALIDATED_WORKTREE_DIR_PHYS/"* ]]; then
      _emit_containment_refused switch-traversal switch "$worktree_name"
      exit 1
    fi
    worktree_path="$_leg_phys"
    _legacy_nested=true
    headless_or_stderr warn "entering LEGACY NESTED worktree at $worktree_path — migrate it per git-worktree SKILL.md §Sharp Edges; copy-env refuses it until moved"
  fi

  if [[ "$_legacy_nested" != "true" ]]; then
    if [[ -e "$worktree_path" || -L "$worktree_path" ]]; then
      _validate_worktree_child_path switch "$worktree_path" existing || exit 1
      worktree_path="$_VALIDATED_CHILD_PHYS"
    elif ! worktree_path="$(_find_linked_worktree "$worktree_name")"; then
      echo -e "${RED}Error: Worktree not found: $worktree_name${NC}"
      echo ""
      list_worktrees
      exit 1
    fi
  fi

  if _worktree_needs_enter "$worktree_path"; then
    _handover_to_path "$worktree_path" "$(git -C "$worktree_path" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)" "" switch
  fi

  _acquire_worktree_lease "$(basename -- "$worktree_path")" switch notrap || true

  echo -e "${GREEN}Switching to worktree: $(basename -- "$worktree_path")${NC}"
  cd -- "$worktree_path"
  echo -e "${BLUE}Now in: $(pwd)${NC}"
}

# Copy env files to an existing worktree (or current directory if in a worktree)
copy_env_to_worktree() {
  _require_resolved_shared_root copy-env || return 1
  _validate_shared_worktree_dir copy-env || return 1
  local worktree_name="${1:-}"
  local worktree_path

  if [[ -z "$worktree_name" ]]; then
    # Detect current worktree via canonical physical LOCAL_ROOT (works from subdirs too).
    if [[ "$LOCAL_ROOT" == "$_VALIDATED_WORKTREE_DIR_PHYS/"* || "$LOCAL_ROOT" == "$SHARED_ROOT/.claude/worktrees/"* ]]; then
      worktree_path="$LOCAL_ROOT"
      worktree_name="$(basename -- "$worktree_path")"
      echo -e "${BLUE}Detected current worktree: $worktree_name${NC}"
    else
      echo -e "${YELLOW}Usage: worktree-manager.sh copy-env [worktree-name]${NC}"
      echo "Or run from within a worktree to copy to current directory"
      list_worktrees
      return 1
    fi
  else
    worktree_path="$_VALIDATED_WORKTREE_DIR_PHYS/$(_safe_worktree_name "$worktree_name")"

    if [[ ! -e "$worktree_path" && ! -L "$worktree_path" ]] \
      && ! worktree_path="$(_find_linked_worktree "$worktree_name")"; then
      echo -e "${RED}Error: Worktree not found: $worktree_name${NC}"
      list_worktrees
      return 1
    fi
  fi

  _use_worktree_parent_of "$worktree_path"
  copy_env_files "$worktree_path" || return 1
  echo ""
}

# Clean up completed worktrees
cleanup_worktrees() {
  _require_resolved_shared_root cleanup || return 1
  _validate_shared_worktree_dir cleanup || return 1

  if [[ ! -d "$_VALIDATED_WORKTREE_DIR_PHYS" ]]; then
    echo -e "${YELLOW}No worktrees to clean up${NC}"
    return 0
  fi

  # Every arm below ends in `git worktree remove`, which cannot finish in this sandbox but may have
  # deleted files or archived specs by then. So skip before the first write.
  if _worktree_admin_readonly; then
    echo "SOLEUR_WORKTREE_CLEANUP_SKIPPED reason=admin-readonly"
    return 0
  fi

  echo -e "${BLUE}Checking for completed worktrees...${NC}"
  echo ""

  local found=0
  local to_remove=()
  local worktree_path worktree_name wt_phys

  for worktree_path in "$_VALIDATED_WORKTREE_DIR_PHYS"/*; do
    [[ -e "$worktree_path" || -L "$worktree_path" ]] || continue
    if [[ -L "$worktree_path" ]]; then
      _emit_containment_refused candidate-symlink cleanup "$worktree_path"
      return 1
    fi
    [[ -d "$worktree_path" ]] || continue
    _validate_worktree_child_path cleanup "$worktree_path" existing || return 1
    wt_phys="$_VALIDATED_CHILD_PHYS"
    if [[ -e "$wt_phys/.git" ]]; then
      worktree_name="$(basename -- "$wt_phys")"

      # Skip if current worktree (physical LOCAL_ROOT comparison)
      if [[ -n "$LOCAL_ROOT" && "$LOCAL_ROOT" == "$wt_phys" ]]; then
        echo -e "${YELLOW}(skip) $worktree_name - currently active${NC}"
        continue
      fi

      found=$((found + 1))
      to_remove+=("$wt_phys")
      echo -e "${YELLOW}• $worktree_name${NC}"
    fi
  done

  if [[ $found -eq 0 ]]; then
    echo -e "${GREEN}No inactive worktrees to clean up${NC}"
    return 0
  fi

  echo ""
  local response
  if [[ "$YES_FLAG" == "true" ]]; then
    response="y"
  else
    echo -e "Remove $found worktree(s)? (y/n)"
    read -r response
  fi

  if [[ "$response" != "y" ]]; then
    echo -e "${YELLOW}Cleanup cancelled${NC}"
    return 0
  fi

  echo -e "${BLUE}Cleaning up worktrees...${NC}"
  for worktree_path in "${to_remove[@]}"; do
    _validate_worktree_child_path cleanup "$worktree_path" existing || return 1
    worktree_name="$(basename -- "$_VALIDATED_CHILD_PHYS")"
    git worktree remove --force -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || true
    echo -e "${GREEN}✓ Removed: $worktree_name${NC}"
  done

  # Revalidate before removing empty .worktrees directory; fail closed if violated.
  _validate_shared_worktree_dir cleanup || return 1
  if [[ -d "$_VALIDATED_WORKTREE_DIR_PHYS" ]] && [[ -z "$(ls -A -- "$_VALIDATED_WORKTREE_DIR_PHYS" 2>/dev/null)" ]]; then
    rmdir -- "$_VALIDATED_WORKTREE_DIR_PHYS" 2>/dev/null || true
  fi

  echo -e "${GREEN}Cleanup complete!${NC}"
}

# ---------------------------------------------------------------------------
# Reap archive persistence (#9127, ADR-258)
#
# A reaper archive move must have a persistence owner: the move either lands in
# git history in the same reap run, or it is not made at all. Plain `mv` of a
# TRACKED artifact produces an unpersisted mutation — nothing commits it — and
# the next `git reset --hard HEAD` (SOLEUR-GUARD-MAINRESET) or `sync_bare_files`
# checkout-index restores the tracked half while the untracked archive copy
# survives, manufacturing a live+archive twin ("stranded spec").
#
# One chokepoint: the spec-dir block and both archive_kb_files call sites in
# cleanup_merged_worktrees route through reap_archive_persist. An archive site
# added later without it is the defect class reborn.
# ---------------------------------------------------------------------------

# Per-run classification, computed once per cleanup_merged_worktrees run by
# _reap_archive_classify (below) and read by every archive site via dynamic
# scope. A tracked KB artifact may only move where the same run can COMMIT the
# move — a non-main/master, non-detached, non-merging branch of a non-bare
# checkout. Everywhere else there is no legal commit path, so tracked
# artifacts DEFER with a marker rather than become unpersisted mutations.
# Module-scope state globals are UPPER per file convention (IS_BARE,
# _SS_LIB_MISSING); lowercase is reserved for locals.
_REAP_ARCHIVE_COMMITTABLE=false
_REAP_ARCHIVE_DEFER_REASON=bare
# The branch _reap_archive_classify probed; _reap_archive_commit re-reads HEAD
# at commit time and requires equality — a concurrent `git checkout main`
# between probe and commit would otherwise land the chore commit on main.
_REAP_ARCHIVE_BRANCH=""
# Repo-relative paths successfully `git mv`'d in the current reap iteration;
# _reap_archive_commit consumes them in one scoped commit per reaped branch.
# The list is reset at the TOP of every reap iteration, so a `continue` placed
# between an archive site and the commit call cannot leak branch A's paths
# into branch B's commit.
_REAP_ARCHIVE_MOVED_PATHS=()

# Is <repo-relative path> tracked on this checkout class?
# Worktree: ls-files --error-unmatch (the index). Bare root: ls-tree HEAD —
# the on-disk mirror is untracked-from-disk but tracked in HEAD, which is the
# property `sync_bare_files` resurrections key on.
# GIT_LITERAL_PATHSPECS pins every probe to literal matching: git pathspecs
# glob by default and a committed KB filename may legally contain * ? or [] —
# a globbing probe/commit would silently widen the scoped-commit contract.
_reap_archive_tracked() {
  local rel="$1"
  if [[ "$IS_BARE" == "true" ]]; then
    [[ -n "$(GIT_LITERAL_PATHSPECS=1 git -C "$GIT_ROOT" ls-tree HEAD --name-only -- "$rel" 2>/dev/null)" ]]
  else
    GIT_LITERAL_PATHSPECS=1 git -C "$GIT_ROOT" ls-files --error-unmatch -- "$rel" >/dev/null 2>&1
  fi
}

# Single chokepoint for every reap-produced KB archive move.
# Usage: reap_archive_persist <src> <dst> <slug> <label> <verbose>
#   src/dst MUST be $GIT_ROOT-prefixed absolute paths; slug is the marker's
#   slug= field (always the safe_branch, not the file-match slug).
# Callers MUST invoke it in the same shell — a $(…) capture loses both the
# SOLEUR_* markers and the _REAP_ARCHIVE_MOVED_PATHS payload.
# The caller holds the [[ -e dst ]] no-clobber guard. Never falls back from a
# failed `git mv` to plain `mv` — that would produce the unpersisted mutation
# this helper exists to prevent; the artifact is left live instead.
reap_archive_persist() {
  local src="$1" dst="$2" slug="$3" label="$4" verbose="$5"
  local rel_src="${src#"$GIT_ROOT"/}" rel_dst="${dst#"$GIT_ROOT"/}"
  # A src outside GIT_ROOT strips to nothing — the absolute path probes as
  # untracked and silently takes the plain-mv arm, the unpersisted-move class
  # this chokepoint owns. Refuse rather than reproduce it.
  if [[ "$rel_src" == "$src" || "$rel_dst" == "$dst" ]]; then
    headless_or_stderr warn "reap_archive_persist: $src outside GIT_ROOT — refusing the move"
    echo "SOLEUR_REAP_ARCHIVE_DEFERRED slug=$(_sanitize_marker_field "$slug") reason=outside-git-root path=$(_sanitize_marker_field "${src##*/}")"
    return 0
  fi
  # A symlink anywhere in dst's chain redirects the write outside the repo;
  # knowledge-base/ is committable content and git tracks symlinks, so a
  # merged PR can plant `archive -> /outside`. realpath -m resolves the chain.
  if [[ "$(realpath -m "$dst" 2>/dev/null)" != "$(realpath -m "$GIT_ROOT" 2>/dev/null)/"* ]]; then
    headless_or_stderr warn "reap_archive_persist: $rel_dst resolves outside the checkout (symlinked archive dir) — refusing the move"
    echo "SOLEUR_REAP_ARCHIVE_DEFERRED slug=$(_sanitize_marker_field "$slug") reason=unsafe-destination path=$(_sanitize_marker_field "$rel_src")"
    return 0
  fi
  if _reap_archive_tracked "$rel_src"; then
    if [[ "$_REAP_ARCHIVE_COMMITTABLE" != "true" ]]; then
      echo "SOLEUR_REAP_ARCHIVE_DEFERRED slug=$(_sanitize_marker_field "$slug") reason=$(_sanitize_marker_field "$_REAP_ARCHIVE_DEFER_REASON") path=$(_sanitize_marker_field "$rel_src")"
      return 0
    fi
    mkdir -p "$(dirname "$dst")" 2>/dev/null || true
    local _mv_err
    if _mv_err=$(git -C "$GIT_ROOT" mv -- "$rel_src" "$rel_dst" 2>&1); then
      _REAP_ARCHIVE_MOVED_PATHS+=("$rel_src" "$rel_dst")
      return 0
    fi
    headless_or_stderr warn "reap_archive_persist: git mv failed for $rel_src: ${_mv_err:-<no stderr>} — left in place (no unpersisted move is ever made)"
    echo "SOLEUR_REAP_ARCHIVE_DEFERRED slug=$(_sanitize_marker_field "$slug") reason=git-mv-failed path=$(_sanitize_marker_field "$rel_src")"
    [[ "$verbose" == "true" ]] && echo -e "${YELLOW}Warning: Could not archive $label $(basename "$src")${NC}"
    return 0
  fi
  mkdir -p "$(dirname "$dst")" 2>/dev/null || true
  if ! mv -- "$src" "$dst" 2>/dev/null; then
    [[ "$verbose" == "true" ]] && echo -e "${YELLOW}Warning: Could not archive $label $(basename "$src")${NC}"
  fi
  # Always rc 0 — this helper's contract is warn-and-continue. A bare `mv`
  # failure under a non-tty (verbose=false) leaves `[[ ]]&&` at rc 1 and the
  # function returning 1 would abort cleanup_merged_worktrees mid-loop under
  # set -e, orphaning any staged renames without a STAGED marker.
  return 0
}

# Once-per-run committability classification for the reap loop (#9127).
# Writes _REAP_ARCHIVE_COMMITTABLE / _REAP_ARCHIVE_DEFER_REASON /
# _REAP_ARCHIVE_BRANCH. A tracked KB artifact may only move where the same run
# can COMMIT the move — a non-main/master, non-detached, non-merging branch of
# a non-bare checkout. On main/master, detached HEAD, an unborn/unreadable
# HEAD, a merge in progress, or the bare root there is no legal commit path
# (commits to main are hook-prohibited and unpushed local commits break
# pull --ff-only; a partial commit mid-merge is refused and would fold the
# payload into the operator's merge commit), so tracked artifacts DEFER
# instead of becoming unpersisted mutations.
_reap_archive_classify() {
  _REAP_ARCHIVE_COMMITTABLE=false
  _REAP_ARCHIVE_DEFER_REASON=bare
  _REAP_ARCHIVE_BRANCH=""
  if [[ "$IS_BARE" != "true" ]]; then
    local _reap_branch
    _reap_branch=$(git -C "$GIT_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
    # A detached HEAD prints the literal `HEAD` (measured); empty is the
    # unborn/unreadable case — reported distinctly so the marker's reason=
    # names a measured state (AP-021) rather than conflating the two.
    case "$_reap_branch" in
      main|master) _REAP_ARCHIVE_DEFER_REASON=main-checkout ;;
      HEAD)        _REAP_ARCHIVE_DEFER_REASON=detached ;;
      "")          _REAP_ARCHIVE_DEFER_REASON=unborn ;;
      *)
        if git -C "$GIT_ROOT" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
          _REAP_ARCHIVE_DEFER_REASON=merge-in-progress
        else
          _REAP_ARCHIVE_COMMITTABLE=true
          _REAP_ARCHIVE_BRANCH="$_reap_branch"
        fi ;;
    esac
  fi
}

# Persist one reaped branch's archive moves — the "persistence owner" of
# #9127. One pathspec-scoped commit per reaped branch carries the spec dir +
# brainstorm + plan moves and NOTHING else: the pathspec is what keeps a
# session's unrelated staged work out of it. GIT_LITERAL_PATHSPECS keeps the
# pathspec literal — a KB filename may legally contain * ? or [] and a
# globbing commit would sweep unrelated matching paths into the payload.
# Re-reads HEAD: classify ran before the loop and a concurrent checkout could
# have changed the branch underneath us — committing then would land on
# whatever HEAD now is, including main (the state the deferral exists to
# prevent). Drift degrades to STAGED: the payload stays in the index for the
# session's own commits — never LEFTHOOK=0 (a detected bypass).
_reap_archive_commit() {
  local slug="$1"
  (( ${#_REAP_ARCHIVE_MOVED_PATHS[@]} > 0 )) || return 0
  local cur_branch
  cur_branch=$(git -C "$GIT_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
  if [[ "$_REAP_ARCHIVE_COMMITTABLE" == "true" && "$cur_branch" == "$_REAP_ARCHIVE_BRANCH" ]]; then
    ensure_worktree_identity "$GIT_ROOT" \
      || headless_or_stderr warn "cleanup-merged: identity wedge before reap archive commit; attempting anyway (a failed commit degrades to STAGED)"
    if GIT_LITERAL_PATHSPECS=1 git -C "$GIT_ROOT" commit -q -m "chore(archive-kb): persist reap archive for $slug" -- "${_REAP_ARCHIVE_MOVED_PATHS[@]}"; then
      echo "SOLEUR_REAP_ARCHIVE_COMMITTED slug=$(_sanitize_marker_field "$slug")"
      return 0
    fi
  fi
  echo "SOLEUR_REAP_ARCHIVE_STAGED slug=$(_sanitize_marker_field "$slug")"
}

# Archive KB artifact files matching a slug from a flat directory
# Usage: archive_kb_files <dir> <slug> <label> <verbose> [batch_ts] [marker_slug]
#   slug        = the file-name match fragment (prefix-stripped branch slug)
#   marker_slug = the slug= field on emitted markers — always the reaped
#                 branch's safe_branch so every SOLEUR_REAP_ARCHIVE_* line for
#                 one reap joins on the same value (spec dir emits safe_branch).
archive_kb_files() {
  local dir="$1"
  local slug="$2"
  local label="$3"
  local verbose="$4"
  local batch_ts="${5:-}"
  local marker_slug="${6:-$2}"
  [[ -d "$dir" ]] || return 0
  # An empty slug collapses the glob below to "$dir"/* — every file in the
  # directory would "belong" to one branch. A merged `feat-`/`fix-`/`feature-`
  # literal branch produces exactly that; refuse rather than sweep the pool.
  [[ -n "$slug" ]] || return 0
  local archive_dir="$dir/archive"
  # One stamp per batch (archive-kb.sh precedent) — every file this call moves
  # shares the reap's timestamp rather than recomputing `date` per file.
  # The caller may pass the reap-wide stamp so spec/plan/brainstorm entries of
  # one reap agree; standalone callers mint their own.
  local ts
  ts="${batch_ts:-$(date +%Y%m%d-%H%M%S)}"
  for f in "$dir"/*"$slug"*; do
    [[ -f "$f" && "${f#"$dir"/}" != archive/* ]] || continue
    local fname
    fname=$(basename "$f")
    if [[ -e "$archive_dir/$ts-$fname" ]]; then
      # No-clobber: an existing archive record is never overwritten in place.
      [[ "$verbose" == "true" ]] && echo -e "${YELLOW}Warning: archive entry exists, keeping both: $ts-$fname${NC}"
    else
      # Per-file classification — a batch can be mixed tracked/untracked.
      reap_archive_persist "$f" "$archive_dir/$ts-$fname" "$marker_slug" "$label" "$verbose"
    fi
  done
}

# Clean up orphan directories in .worktrees/ that aren't registered as git worktrees.
# These can be left behind by interrupted worktree creation, manual deletion of .git files,
# or other edge cases where the directory exists but git doesn't know about it.
cleanup_orphan_worktree_dirs() {
  local verbose="${1:-false}"
  _require_resolved_shared_root orphan-reap || return 1
  _validate_shared_worktree_dir orphan-reap || return 1
  [[ ! -d "$_VALIDATED_WORKTREE_DIR_PHYS" ]] && return 0

  # Build list of registered worktree paths from CWD-scoped porcelain -z (fail closed).
  local -a registered_paths=()
  local -a _recs=()
  local _porcelain_rc=0 _rec="" _r_phys=""
  local registered_count=0
  _read_output _recs '' git worktree list --porcelain -z 2>/dev/null || _porcelain_rc=$?
  for _rec in "${_recs[@]}"; do
    if [[ "$_rec" == "worktree "* ]]; then
      _r_phys="${_rec#worktree }"
      if _r_phys="$(_canon_existing_dir "$_r_phys" 2>/dev/null)"; then
        registered_paths+=("$_r_phys")
      else
        registered_paths+=("${_rec#worktree }")
      fi
      registered_count=$((registered_count + 1))
    fi
  done
  if (( _porcelain_rc != 0 )); then
    echo "SOLEUR_ORPHAN_REGISTRY_UNAVAILABLE reason=git-worktree-list-failed errno=OTHER hint=\"refusing to reap; every dir would read as unregistered — see git-worktree SKILL.md §Sharp Edges\""
    headless_or_stderr warn "cleanup_orphan_worktree_dirs: 'git worktree list' failed; skipping orphan reap (fail-closed)"
    return 0
  fi
  if [[ "$registered_count" -eq 0 ]]; then
    echo "SOLEUR_ORPHAN_REGISTRY_UNAVAILABLE reason=empty-parse errno=OTHER hint=\"git worktree list succeeded but yielded no worktree records; refusing to reap — every dir would read as unregistered\""
    headless_or_stderr warn "cleanup_orphan_worktree_dirs: worktree registry parsed empty; skipping orphan reap (fail-closed)"
    return 0
  fi

  local orphans_cleaned=0
  local _containment_failed=0
  local -a orphans_failed=()
  local -a orphans_failed_errno=()
  local -a validated_dirs=()
  local dir _is_reg _registered _sub
  # Pre-scan EVERY entry in .worktrees/ before deleting anything so a mixed batch
  # (compliant orphan + symlink/mountpoint) refuses before mutating disk.
  for dir in "$_VALIDATED_WORKTREE_DIR_PHYS"/*; do
    [[ -e "$dir" || -L "$dir" ]] || continue
    dir="${dir%/}"
    # Refuse symlinks (live or dangling) fail-closed before touching anything.
    if [[ -L "$dir" ]]; then
      _emit_containment_refused candidate-symlink orphan-reap "$dir"
      _containment_failed=1
      continue
    fi
    # Skip non-directory regular files inside .worktrees/.
    [[ -d "$dir" ]] || continue
    if ! _validate_worktree_child_path orphan-reap "$dir" existing; then
      _containment_failed=1
      continue
    fi
    validated_dirs+=("$_VALIDATED_CHILD_PHYS")
  done
  if (( _containment_failed != 0 )); then
    return 1
  fi

  for dir in "${validated_dirs[@]+"${validated_dirs[@]}"}"; do
    # Never reap a bare repository parked under .worktrees/.
    if [[ -f "$dir/HEAD" && -d "$dir/objects" && -d "$dir/refs" ]]; then
      [[ "$verbose" == "true" ]] && echo -e "${YELLOW}(skip) orphan $(basename -- "$dir") - bare repository, not reaping${NC}"
      continue
    fi
    _is_reg=false
    for _registered in "${registered_paths[@]}"; do
      if [[ "$_registered" == "$dir" ]]; then
        _is_reg=true
        break
      fi
    done
    if [[ "$_is_reg" != "true" ]]; then
      # SOLEUR-GUARD-DESCENDANT-START
      local _live_descendant=""
      for _registered in "${registered_paths[@]}"; do
        if [[ "$_registered" == "$dir"/* ]]; then
          _live_descendant="$_registered"
          break
        fi
      done
      if [[ -n "$_live_descendant" ]]; then
        echo "SOLEUR_ORPHAN_SKIP_DESCENDANT dir=$(_sanitize_marker_field "${dir##*/}") registered=$(_sanitize_marker_field "${_live_descendant##*/}") reason=holds-live-worktree"
        headless_or_stderr warn "cleanup_orphan_worktree_dirs: $(basename -- "$dir") holds a registered worktree ($_live_descendant); skipping. This is a legacy nested layout — see git-worktree SKILL.md §Sharp Edges for the migration runbook."
        continue
      fi
      local _has_nested_checkout=false
      for _sub in "$dir"/*/.git; do
        if [[ -e "$_sub" || -L "$_sub" ]]; then
          _has_nested_checkout=true
          break
        fi
      done
      if [[ "$_has_nested_checkout" == "true" ]]; then
        echo "SOLEUR_ORPHAN_SKIP_DESCENDANT dir=$(_sanitize_marker_field "${dir##*/}") registered=unknown reason=holds-checkout-on-disk"
        headless_or_stderr warn "cleanup_orphan_worktree_dirs: $(basename -- "$dir") contains a checkout below it; skipping. See git-worktree SKILL.md §Sharp Edges for the migration runbook."
        continue
      fi
      # SOLEUR-GUARD-DESCENDANT-END
      if [[ ! -e "$dir/.git" ]]; then
        # Revalidate physical direct-child containment immediately before `rm -rf`.
        if ! _validate_worktree_child_path orphan-reap "$dir" existing; then
          _containment_failed=1
          continue
        fi
        local rm_err
        if rm_err=$(LC_ALL=C rm -rf --one-file-system -- "$_VALIDATED_CHILD_PHYS" 2>&1 >/dev/null); then
          orphans_cleaned=$((orphans_cleaned + 1))
          [[ "$verbose" == "true" ]] && echo -e "${BLUE}Removed orphan directory: $(basename -- "$_VALIDATED_CHILD_PHYS")${NC}"
        else
          orphans_failed+=("$_VALIDATED_CHILD_PHYS")
          orphans_failed_errno+=("$(_rm_errno "$rm_err")")
        fi
      else
        [[ "$verbose" == "true" ]] && echo -e "${YELLOW}(skip) orphan $(basename -- "$dir") - has a .git entry (linked worktree or nested clone), not reaping${NC}"
      fi
    fi
  done

  if [[ $orphans_cleaned -gt 0 ]]; then
    [[ "$verbose" == "true" ]] && echo -e "${GREEN}Cleaned $orphans_cleaned orphan directory(ies)${NC}"
  fi

  if [[ ${#orphans_failed[@]} -gt 0 ]]; then
    local failed_dir failed_names=""
    for failed_dir in "${orphans_failed[@]}"; do
      failed_names+="${failed_names:+,}$(_sanitize_marker_field "${failed_dir##*/}")"
    done
    echo "SOLEUR_ORPHAN_UNREMOVABLE count=${#orphans_failed[@]} cleaned=${orphans_cleaned} errno=${orphans_failed_errno[0]:-OTHER} names=$failed_names reason=rm-partial hint=\"partially-deleted orphans survive; see git-worktree SKILL.md §Sharp Edges\""

    echo -e "${YELLOW}Could not remove ${#orphans_failed[@]} orphan directory(ies):${NC}" >&2
    local idx
    for idx in "${!orphans_failed[@]}"; do
      echo -e "${YELLOW}  - ${orphans_failed[idx]} (${orphans_failed_errno[idx]:-OTHER})${NC}" >&2
    done
    echo -e "${YELLOW}  Remediation: git-worktree SKILL.md §Sharp Edges${NC}" >&2
  fi

  if (( _containment_failed != 0 )); then
    return 1
  fi
  return 0
}

# --- Session-start orphan-scratch sweep (#7004) ---------------------------------
# tmpfs-guard.sh was built for a user cron, and a measured host had no crontab
# installed — the guard never ran. Session start is the trigger this plugin
# itself controls, so the dead-owner sweep lives at the top of the maintenance
# block every session already runs. It reclaims ONLY entries that declare an
# owner (soleur-run.<pid>.* schema or a .soleur-owned marker) whose owner is
# provably dead, plus a bounded batch of orphaned .git worktrees. Everything
# else — bare tmp.*, unattributable residue — is out of scope by design.
#
# Serialized on the same TMPDIR-independent literal lockfile the guard and the
# purge take, so the three can never run destructively at once. Contention or
# a missing classifier skips LOUDLY and returns 0 — a sweep failure must never
# abort the unrelated maintenance below (repo lock, fetch, reap loop).
# _sweep_uint <value> <default> — a decimal integer from an env var, or the default. These values feed
# `$(( ))` and `(( ))`: `08` is an octal ERROR (a floor comparison then silently reads false and is
# skipped), and `5s` or `a[$(cmd)]` is an arithmetic error / command-substitution vector that
# aborts the sweep before it prints its summary. Plain digits only, `10#` pins base 10 (#9677 review).
_sweep_uint() {
  local v="${1-}"
  if [[ "$v" =~ ^[0-9]{1,9}$ ]]; then printf '%s' "$((10#$v))"; else printf '%s' "$2"; fi
}

sweep_orphan_scratch_dirs() {
  local tc_lib="$SCRIPT_DIR/../../../scripts/lib/tmp-classify.sh"
  if [[ ! -f "$tc_lib" ]]; then
    echo "SOLEUR_TMP_SWEEP skipped reason=classifier-missing path=$tc_lib"
    return 0
  fi
  # shellcheck source=/dev/null
  if ! source "$tc_lib"; then
    echo "SOLEUR_TMP_SWEEP skipped reason=classifier-source-failed path=$tc_lib"
    return 0
  fi

  tc_proc_usable || echo "SOLEUR_TMP_SWEEP note: /proc lists no process, so every directory counts as in use"

  local lockdir="${XDG_STATE_HOME:-${HOME:-/nonexistent}/.local/state}/soleur"
  local lock="$lockdir/tmp-guard.lock" sweep_fd=""
  mkdir -p "$lockdir" 2>/dev/null || {
    echo "SOLEUR_TMP_SWEEP skipped reason=lockdir-unwritable path=$lockdir"
    return 0
  }
  if command -v flock >/dev/null 2>&1; then
    # Braces: on a bare `exec` the 2>/dev/null would silence the script's stderr for good.
    if { exec {sweep_fd}>"$lock"; } 2>/dev/null; then
      if ! flock -n "$sweep_fd"; then
        { exec {sweep_fd}>&-; } 2>/dev/null || true
        echo "SOLEUR_TMP_SWEEP skipped reason=lock-contended lock=$lock"
        return 0
      fi
    else
      echo "SOLEUR_TMP_SWEEP skipped reason=lockfile-unwritable path=$lock"
      return 0
    fi
  else
    # A mutating sweep with no serialization races the guard/purge movers —
    # skip LOUDLY rather than run unserialised.
    echo "SOLEUR_TMP_SWEEP skipped reason=flock-missing — refusing to run unserialised"
    return 0
  fi

  local t0; t0="${EPOCHSECONDS:-$(date +%s)}"
  local uid; uid="$(id -u)"
  local bases="${SOLEUR_SWEEP_BASES-/tmp /var/tmp}"
  if [[ -z "${bases//[[:space:]]/}" ]]; then
    [[ -n "$sweep_fd" ]] && { exec {sweep_fd}>&-; } 2>/dev/null || true
    echo "SOLEUR_TMP_SWEEP skipped reason=bases-empty — SOLEUR_SWEEP_BASES='' disables the sweep"
    return 0
  fi
  local age_min wt_cap wt_age
  age_min="$(_sweep_uint "${SOLEUR_SWEEP_AGE_MIN-}" 1440)"
  wt_cap="$(_sweep_uint "${SOLEUR_SWEEP_WT_CAP-}" 50)"
  wt_age="$(_sweep_uint "${SOLEUR_SWEEP_WT_AGE_MIN-}" 4320)"
  local box_s; box_s="$(_sweep_uint "${SOLEUR_SWEEP_TIMEBOX_S-}" 10)"
  local deadline=$(( t0 + box_s ))
  # Amortized clock: EPOCHSECONDS is a bash-5 builtin (zero forks); the
  # `${EPOCHSECONDS:-$(date)}` fallback keeps bash 3.2 correct at one fork
  # per check. The deadline bounds EVERY arm — the mass-death backlog is
  # exactly when hundreds of declared-owner candidates exist, and this runs
  # while the operator waits at session start.
  now_s() { printf '%s' "${EPOCHSECONDS:-$(date +%s)}"; }

  local reaped=0 quar=0 retained=0 deferred=0 wt_done=0 map_tried=0 map_s=0 drained=0 drained_bytes=0
  local base d name verdict fstype dest

  for base in $bases; do
    [[ -d "$base" ]] || continue
    # basename via ${d##*/} — a spawn per entry turns a 67k-entry shared base
    # into a multi-minute session-start stall (measured: 12s for ONE procfs
    # walk; per-entry subprocesses are the same cost class). -print0 keeps
    # newline-named entries from splitting into cwd-relative fake candidates.
    local -a _scratch_dirs=()
    _read_output _scratch_dirs '' find "$base" -mindepth 1 -maxdepth 1 -type d -user "$uid" -print0 2>/dev/null || true
    for d in "${_scratch_dirs[@]}"; do
      name="${d##*/}"
      [[ "$name" == *$'\n'* || "$name" == *$'\t'* ]] && { retained=$((retained + 1)); continue; }

      # The .git-FILE arm runs BEFORE protected/name filters AND before the
      # marker/schema arms — verified registry attribution outranks every
      # other rung. A marker-bearing dir that is also a registered worktree
      # MUST take this path: quarantine-moving a registered tree corrupts
      # the owning repo's .git/worktrees metadata (ADR-250 Consequences).
      if [[ -f "$d/.git" && ! -L "$d/.git" ]]; then
        # Bounded worktree batch: classify only while under the cap/timebox.
        if (( wt_done < wt_cap )) && (( "$(now_s)" < deadline )); then
          wt_done=$((wt_done + 1))
          verdict="$(tc_classify_git_dir "$d")"
          case "$verdict" in
            registered)
              if (( "$(tc_tree_age_min "$d")" >= wt_age )) \
                 && tc_worktree_safe_to_remove "$d"; then
                if _tc_git --git-dir="$(tc_git_main_dir "$d")" worktree remove "$d" 2>/dev/null; then
                  tc_ledger_append "worktree-remove" "worktrees" "$d" "-"
                  reaped=$((reaped + 1))
                else
                  retained=$((retained + 1))
                fi
              else
                retained=$((retained + 1))
              fi ;;
            unregistered)
              # Same conjuncts the purge applies to this class: age floor +
              # no live handles + no nested mount. Registry-absence alone is
              # not proof the tree is idle.
              if (( "$(tc_tree_age_min "$d")" >= wt_age )) \
                 && ! tc_entry_is_live "$d" "" \
                 && ! tc_tree_has_mount "$d" \
                 && dest="$(tc_quarantine_move "$d" "$base" "worktrees" 2>/dev/null)"; then
                quar=$((quar + 1))
                tc_ledger_append "move" "worktrees" "$d" "$dest"
              else
                retained=$((retained + 1))
              fi ;;
            *) retained=$((retained + 1)) ;;   # standalone-clone, unverifiable: never moved
          esac
        else
          deferred=$((deferred + 1))
        fi
        continue
      fi

      # Cheap shape pre-filter — non-gitfile candidates need a declaration.
      tc_is_protected "$name" && continue
      case "$name" in
        soleur-run.*) ;;
        *) [[ -f "$d/.soleur-owned" ]] || continue ;;
      esac

      # Deadline bounds the marker/schema arm too — deferred, never rushed.
      if (( "$(now_s)" >= deadline )); then deferred=$((deferred + 1)); continue; fi

      # Lazy liveness map: built on the first declared-owner candidate, not
      # unconditionally — a clean host pays nothing for the sweep. Failure
      # leaves the per-candidate walk fallback in charge (fail-closed).
      # A live-owner candidate is retained by tc_reap_decide BEFORE it reads the map, so it must not
      # pay for the build either: an active sibling session's soleur-run.<pid>.* dir would otherwise
      # cost every session start the whole 5-12 s build for nothing.
      if (( map_tried == 0 )) && tc_owner_pid_verify "$d" >/dev/null 2>&1 && tc_owner_alive "$TC_PID"; then
        retained=$((retained + 1)); continue
      fi
      if (( map_tried == 0 )); then
        map_tried=1
        local map_t0; map_t0="$(now_s)"
        # shellcheck disable=SC2086  # space-separated base list — splitting IS the contract
        tc_build_inuse_map $bases || true
        # The map is a FIXED cost paid once per sweep (12.7 s measured on a 739-process host,
        # #9677), not per-candidate work. Charging it to the timebox let a build longer than the
        # timebox defer EVERY later candidate on every session start, so marked dirs were never
        # reclaimed. The timebox now restarts when the map is built and bounds the work that is
        # actually per-candidate; the map cost is reported as map_s.
        map_s=$(( $(now_s) - map_t0 ))
        deadline=$(( $(now_s) + box_s ))
      fi

      # Single-sourced conjunct chain — same gates as Reaper 3 and the purge:
      # marker-first owner verification (foreign pid-namespace vetoes the
      # schema name), dead-owner + live-handles + age floor + no nested
      # .git (a worktree inside a scratch root is registry-relevant — moving
      # it corrupts .git/worktrees) + no nested mount.
      verdict="$(tc_reap_decide "$d" "$age_min")"
      if [[ "$verdict" != "reap" ]]; then retained=$((retained + 1)); continue; fi

      fstype="$(findmnt -no FSTYPE --target "$base" 2>/dev/null || true)"
      # Direct delete only for schema-NAMED roots on tmpfs (creation-certain
      # attribution + mv frees no RAM); marker-only dirs quarantine on every
      # base. Terminal deletes get one more liveness check against the map tc_reap_decide just
      # refreshed (at most TC_INUSE_TTL_S old). The interactive sweep does NOT use the full
      # per-process walk here (tc_tree_has_live_handles_now, which the unattended guard keeps):
      # it was measured at 138 s for one candidate on a loaded 743-process host, inside the flock,
      # against ~5 s for one map build, and a truncated or unbuilt map still falls back to that walk.
      if [[ ( "$fstype" == "tmpfs" || "$fstype" == "ramfs" ) ]] \
         && tc_schema_owner_pid "$name" >/dev/null 2>&1 \
         && ! tc_tree_has_live_handles "$d"; then
        if find "$d" -xdev -depth -delete 2>/dev/null; then
          reaped=$((reaped + 1))
          tc_ledger_append "delete" "scratch" "$d" "-"
        else
          retained=$((retained + 1))
        fi
      else
        if dest="$(tc_quarantine_move "$d" "$base" "scratch" 2>/dev/null)"; then
          quar=$((quar + 1))
          tc_ledger_append "move" "scratch" "$d" "$dest"
        else
          retained=$((retained + 1))
        fi
      fi
    done
  done

  # Opt-in session-start drain of EXPIRED quarantine entries (#9677). It runs here, BEFORE the
  # flock fd is closed, so it is serialised against tmpfs-guard.sh and soleur-tmp-purge.sh exactly
  # like the sweep itself; the early returns above (lock-contended, flock-missing, bases-empty)
  # never reach it. Without the opt-in this sweep behaves as it always has: a terminal delete on a
  # machine Soleur does not own is the user's choice, and the optional systemd timer remains the
  # default drain trigger (ADR-250). Each TTL is floored (default 1440 min) so an exported 0 can
  # never make a session start empty the quarantine it just filled.
  if [[ "${SOLEUR_QUARANTINE_DRAIN-}" == "1" ]]; then
    local qfloor sttl wttl ddl dcap
    qfloor="$(_sweep_uint "${SOLEUR_SWEEP_QUAR_TTL_FLOOR_MIN-}" 1440)"
    sttl="$(_sweep_uint "${SOLEUR_SWEEP_QUAR_SCRATCH_TTL_MIN-}" 10080)"
    wttl="$(_sweep_uint "${SOLEUR_SWEEP_QUAR_WT_TTL_MIN-}" 43200)"
    dcap="$(_sweep_uint "${SOLEUR_SWEEP_DRAIN_MAX_ENTRIES-}" 200)"
    (( dcap > 0 )) || dcap=200                 # 0 means unbounded in the library; never from an env var
    if (( sttl < qfloor )); then sttl=$qfloor; fi
    if (( wttl < qfloor )); then wttl=$qfloor; fi
    ddl=$(( $(now_s) + $(_sweep_uint "${SOLEUR_SWEEP_DRAIN_TIMEBOX_S-}" 5) ))
    for base in $bases; do
      [[ -d "$base" ]] || continue
      tc_drain_quarantine "$base" 0 "$sttl" "$wttl" "$ddl" "$dcap" || true
      # tc_drain_quarantine resets TC_DRAINED on every call: sum per base here.
      drained=$((drained + TC_DRAINED)); drained_bytes=$((drained_bytes + TC_DRAINED_BYTES))
    done
    _SPACE_LOGICAL_BYTES=$(( ${_SPACE_LOGICAL_BYTES:-0} + drained_bytes ))
  fi

  if [[ -n "$sweep_fd" ]]; then { exec {sweep_fd}>&-; } 2>/dev/null || true; fi
  local ms=$(( ("$(now_s)" - t0) * 1000 ))
  echo "SOLEUR_TMP_SWEEP bases=[$bases] reaped=$reaped quarantined=$quar retained=$retained deferred=$deferred drained=$drained drained_bytes=$drained_bytes map_s=$map_s wt_scanned=$wt_done ms=$ms"
  if (( deferred > 0 )); then
    echo "SWEEP-DEFER: $deferred candidate(s) beyond the ${box_s}s/${wt_cap}-worktree bound (the ${map_s}s liveness-map build is not counted) — deferred to the next session start"
  fi
  # Drain has no always-on trigger unless the systemd timer is installed or an
  # operator runs --drain — surface a non-empty quarantine so the bytes don't
  # sit forever on a host with no scheduled guard.
  if [[ "${SOLEUR_QUARANTINE_DRAIN-}" != "1" ]]; then
    for base in $bases; do
      if compgen -G "$base/soleur-quarantine.$uid" >/dev/null 2>&1 \
         && compgen -G "$base/soleur-quarantine.$uid/*/*" >/dev/null 2>&1; then
        echo "SOLEUR_TMP_SWEEP note: $base/soleur-quarantine.$uid holds entries — run scripts/soleur-tmp-purge.sh --drain, install scripts/tmpfs-guard.timer, or set SOLEUR_QUARANTINE_DRAIN=1 for TTL draining"
      fi
    done
  fi
  return 0
}

# Clean up worktrees for merged branches (candidates: [gone], merged-to-main, gh-merged;
# only ancestry or a commit-pinned merged PR licenses a reap — see SOLEUR-GUARD-MERGEEVIDENCE)
# --- run-ledger relocation (#13384, Guard 3) --------------------------------------------------
# A run-health ledger (`.soleur/runs/<run>/run_health.json`) lives in the feature worktree as
# gitignored state, and ship's close-out seals it from a DETACHED origin/main worktree — so a
# cleanup run in another session can reap the merged worktree before the seal (PR #13348). Before
# `cleanup-merged` removes a worktree, every `.soleur/runs/*` directory in it moves to ONE shared root,
# `$(_session_state_root)/$RUN_LEDGER_SHARED_SUBDIR` (= <git-common-dir>/soleur-session-state/runs,
# or $SOLEUR_SESSION_STATE_ROOT/runs). Ship's ledger lookup and the one-shot seal step read the
# same path (run-health-schema.md, `resolve-run-dir`). Sealed and unsealed ledgers both move: a
# run that died before sealing must not block the worktree forever. Pruning old ledgers at the
# shared root is not done here (#13398). Scope: only `cleanup-merged` relocates. The interactive
# `cleanup` (cleanup_worktrees) and the orphan-dir sweeps remove worktrees WITHOUT this step; those
# paths are a tracked follow-up, not covered by Guard 3.
RUN_LEDGER_SHARED_SUBDIR="runs"

# _run_ledger_shared_root — prints the shared runs dir, or returns 1 when it cannot be trusted:
# the lease library is missing, the helper fell back to its /tmp orphan path (no git-common-dir),
# or it printed nothing (a failed `cd -P`). A ledger moved to any of those would be lost again.
_run_ledger_shared_root() {
  [[ "$_SS_LIB_MISSING" != "true" ]] || return 1
  declare -F _session_state_root >/dev/null 2>&1 || return 1
  local root
  root="$(_session_state_root 2>/dev/null)" || return 1
  # The orphan fallback (lib/session-state.sh, no git-common-dir) is matched by its leaf name.
  [[ -n "$root" && "$root" != */soleur-session-state-orphan ]] || return 1
  # A relative root (an operator-set SOLEUR_SESSION_STATE_ROOT) would land the ledger relative
  # to whatever directory cleanup-merged runs from — refuse it rather than guess.
  [[ "$root" == /* ]] || return 1
  printf '%s/%s' "$root" "$RUN_LEDGER_SHARED_SUBDIR"
}

# _relocate_run_ledgers <worktree-path> — moves every <wt>/.soleur/runs/* directory to the shared
# root, never overwriting: a taken name gets the first free `<name>-dup-<N>` (CTO B-6 — skipping
# would pin every later worktree, since one-shot's seat-liveness dir is `${RUN_ID:-default}`).
# The no-clobber idiom is tmp-classify.sh's: pick the name with a `-e || -L` loop, `mv -n`, then
# REQUIRE the source gone and the destination present, because `mv -n` exits 0 when it skips.
# `-T` stops a destination directory that appears after the name pick from swallowing the ledger
# as <dest>/<name>. A cross-filesystem move never writes the final name directly: see
# _run_ledger_move. A symlinked `.soleur` or `.soleur/runs` refuses: the ledgers would be read from
# (and deleted at) whatever the link names, outside the worktree. Returns 1 with the reason in
# RUN_LEDGER_WHY on any failure; the caller must then keep the worktree.
RUN_LEDGER_WHY=""

# _run_ledger_same_fs <a> <b> — 0 when both paths are on one filesystem (a rename(2) is atomic).
# Unreadable device numbers answer "no", which takes the copy path: slower, never unsafe.
_run_ledger_same_fs() {
  local da db
  da="$(stat -c %d -- "$1" 2>/dev/null)" && db="$(stat -c %d -- "$2" 2>/dev/null)" && [[ -n "$da" && "$da" == "$db" ]]
}

# _run_ledger_rename <src> <dest> — a no-clobber rename that never nests <src> inside a <dest> directory
# that appeared after the caller's existence check. GNU mv has -T for this; BSD/macOS mv does not, so
# there the rename is plain `mv -n` and a check afterwards: when the source landed at <dest>/<basename>
# it is moved back to <src> (`mv -n`, so nothing at <src> is overwritten) before the refusal. A move back
# that itself fails leaves it nested; the caller then refuses, keeps the worktree, and (on the
# cross-filesystem path, whose basename is its own .<name>.partial-<pid>) removes it there.
_run_ledger_rename() {
  local src="$1" dest="$2" nested
  if [[ "$(mv --version 2>/dev/null)" == *GNU* ]]; then
    mv -n -T -- "$src" "$dest" 2>/dev/null
    return
  fi
  mv -n -- "$src" "$dest" 2>/dev/null || return 1
  nested="$dest/${src##*/}"
  [[ -e "$nested" || -L "$nested" ]] || return 0
  # Only a move that took the source is ours to undo: when <src> is still there, `mv -n` skipped
  # because <dest>/<basename> already existed, and that entry belongs to someone else.
  if [[ ! -e "$src" && ! -L "$src" ]]; then
    mv -n -- "$nested" "$src" 2>/dev/null
  fi
  return 1
}

# _run_ledger_move <src> <dest> <dest-root> <name> — 0 only when <dest> holds the ledger and <src>
# is gone. Same filesystem: one no-clobber rename (`_run_ledger_rename`). Across filesystems `mv` would copy straight
# into <dest>, so an interrupted move would leave a partial ledger at the final name. Instead copy
# to <dest-root>/.<name>.partial-<pid>, rename that into place (same filesystem, `_run_ledger_rename`), then drop
# the source. Before that, if the copy or the rename fails, the partial copy is removed (beside <dest>, or
# nested inside a <dest> that appeared in the race window) and the source is left as it was. The source
# is dropped by first renaming it aside to <wt>/.soleur/.<name>.trash-<pid> (its own filesystem, and
# outside .soleur/runs/, which _relocate_run_ledgers enumerates), then deleting that. A delete that fails
# part-way therefore leaves no half ledger under runs/ for a later cleanup to relocate as <name>-dup-<N>;
# the trash goes with the worktree. A source that cannot be renamed aside stays whole (the copy at <dest>
# is then a complete duplicate), and the call refuses so the worktree is kept.
_run_ledger_move() {
  local src="$1" dest="$2" dest_root="$3" name="$4" partial trash
  if _run_ledger_same_fs "$src" "$dest_root"; then
    _run_ledger_rename "$src" "$dest" || return 1
    [[ ! -e "$src" && ! -L "$src" && -d "$dest" && ! -L "$dest" ]]
    return
  fi
  partial="$dest_root/.$name.partial-$$"
  [[ ! -e "$partial" && ! -L "$partial" ]] || return 1
  if cp -a -- "$src" "$partial" 2>/dev/null && _run_ledger_rename "$partial" "$dest" \
     && [[ ! -e "$partial" && ! -L "$partial" && -d "$dest" && ! -L "$dest" ]]; then
    # The ledger is in place; a source that will not go away keeps the worktree (caller refuses).
    trash="${src%/*}"; trash="${trash%/*}/.$name.trash-$$"
    [[ ! -e "$trash" && ! -L "$trash" ]] || return 1
    _run_ledger_rename "$src" "$trash" || return 1
    [[ ! -e "$src" && ! -L "$src" ]] || return 1
    rm -rf -- "$trash" 2>/dev/null
    return 0
  fi
  rm -rf -- "$partial" 2>/dev/null
  # A BSD rename whose move-back failed leaves the copy nested under its own unique basename.
  [[ ! -d "$dest" || -L "$dest" ]] || rm -rf -- "${dest:?}/${partial##*/}" 2>/dev/null
  return 1
}

_relocate_run_ledgers() {
  local wt="$1" src_root dest_root src name dest n
  RUN_LEDGER_WHY=""
  if [[ -L "$wt/.soleur" || -L "$wt/.soleur/runs" ]]; then
    RUN_LEDGER_WHY="$wt/.soleur or $wt/.soleur/runs is a symlink; not following it"
    return 1
  fi
  src_root="$wt/.soleur/runs"
  [[ -d "$src_root" ]] || return 0
  local -a runs=()
  for src in "$src_root"/* "$src_root"/.[!.]*; do
    [[ -d "$src" && ! -L "$src" ]] && runs+=("$src")
  done
  (( ${#runs[@]} > 0 )) || return 0
  if ! dest_root="$(_run_ledger_shared_root)"; then
    RUN_LEDGER_WHY="shared root unavailable (session-state library missing, /tmp orphan fallback, or empty root)"
    return 1
  fi
  if ! mkdir -p -- "$dest_root" 2>/dev/null || [[ ! -d "$dest_root" ]]; then
    RUN_LEDGER_WHY="cannot create $dest_root"
    return 1
  fi
  for src in "${runs[@]}"; do
    name="${src##*/}"
    dest="$dest_root/$name"; n=0
    while [[ -e "$dest" || -L "$dest" ]]; do
      n=$((n + 1)); dest="$dest_root/$name-dup-$n"
    done
    if ! _run_ledger_move "$src" "$dest" "$dest_root" "$name"; then
      RUN_LEDGER_WHY="move of $name to $dest failed or was not verified"
      return 1
    fi
    printf 'SOLEUR_RUN_LEDGER_RELOCATED from=%s to=%s\n' "$src" "$dest"
  done
}

cleanup_merged_worktrees() {
  _require_resolved_shared_root cleanup-merged || return 1
  _validate_shared_worktree_dir merged-reap || return 1

  # The tmp sweep runs FIRST — before the repo-scoped cleanup-merged lock and
  # the fetch gate — so lock contention or an offline fetch can never skip it.
  # `||`-guarded: a sweep failure must not abort the maintenance below.
  sweep_orphan_scratch_dirs \
    || headless_or_stderr warn "cleanup-merged: tmp sweep returned non-zero; continuing"

  # The reap below ends in `git worktree remove`, which cannot finish in this sandbox but may have deleted
  # files or archived specs by then. So skip before the first write in the repository. The lease sweep, the
  # fetch and the /tmp and process cleanup further down are skipped with it.
  if _worktree_admin_readonly; then
    echo "SOLEUR_WORKTREE_CLEANUP_SKIPPED reason=admin-readonly"
    return 0
  fi

  # Serialize concurrent cleanup-merged invocations across sibling sessions.
  # 5s is the operator-perception threshold; longer waits in headless mode
  # are invisible. Skip (don't fail) when contended — the holder will
  # finish the work and the next session-start cycle picks up any residue.
  if ! acquire_lock cleanup-merged 5; then
    headless_or_stderr warn "cleanup-merged lock contended; skipping"
    return 0
  fi
  # RETURN trap fires on any function-level return without clobbering EXIT.
  trap 'release_lock cleanup-merged' RETURN

  # Fix bare repo config if broken (defense-in-depth on every session start).
  # Guard the non-zero return so a wedged config lock does NOT abort the unrelated
  # session-start maintenance below (orphan-dir cleanup, tmp reclamation, runaway-
  # process kill). The loud SOLEUR_GIT_LOCK_UNREMOVABLE sentinel already printed.
  if ! ensure_bare_config; then
    headless_or_stderr warn "cleanup-merged: ensure_bare_config wedged on an unremovable git lock (see SOLEUR_GIT_LOCK_UNREMOVABLE above); continuing with remaining maintenance."
  fi

  # Expire genuinely abandoned leases BEFORE the reap loop consults them.
  # Previously the sweep ran only in the `create` subcommand, so a host that
  # runs cleanup-merged on a schedule but creates no worktrees never executed
  # the 24h backstop at all — leaving is_lease_active as the sole gate. It is
  # safe to run here precisely because the sweep now only deletes a dead-pid
  # lease once it is PAST its own window (session-state.sh), so this cannot
  # remove protection from a live session.
  #
  # GUARDED, for the reason stated ~40 lines above about the config-lock call:
  # this runs under `set -euo pipefail` and cleanup_merged_worktrees is invoked
  # bare, so ANY non-zero return here aborts everything after it — fetch-prune,
  # the whole reap loop, orphan-dir cleanup, tmp reclamation, runaway-kill.
  #
  # The sweep returns non-zero with no corrupt file involved: `_lease_read_field`
  # returns 1 both for a missing field and for a file that has vanished, and a
  # sibling releasing its lease between our glob and our read is an ordinary
  # race. This change makes that path HOT — a dead recorded pid is now the
  # common case, so those reads run for nearly every lease on every session
  # start. Failure direction is safe (nothing reaped), which is exactly what
  # makes it a SILENT disable rather than a visible break.
  sweep_orphan_leases || headless_or_stderr warn "cleanup-merged: lease sweep returned non-zero (concurrent release or truncated lease file); continuing — the reap loop re-checks each lease itself."

  # Determine output mode: verbose if TTY, quiet otherwise
  local verbose=false
  [[ -t 1 ]] && verbose=true

  # Fetch to update remote tracking info — guarded by a separate lock so an
  # interactive `git fetch` and our background cleanup don't collide on the
  # ref-update path. flock semantics are inode-bound, so acquiring a second
  # distinct lock name does not deadlock with cleanup-merged above.
  local fetch_error
  acquire_lock fetch-prune 30 || headless_or_stderr warn "fetch-prune lock contended; proceeding without"
  if ! fetch_error=$(git fetch --no-tags --prune 2>&1); then
    release_lock fetch-prune
    [[ "$verbose" == "true" ]] && echo -e "${YELLOW}Warning: Could not fetch from remote: $fetch_error${NC}"
    return 0
  fi
  release_lock fetch-prune

  # Candidates come from three sources; only 2 and 3 are MERGE EVIDENCE (see
  # SOLEUR-GUARD-MERGEEVIDENCE below):
  # 1. [gone] tracking: remote branch was deleted. Nominates a candidate only.
  # 2. Merged to main: the branch is an ancestor of main (--merged main).
  # 3. GH-merged: the worktree branch's tip is contained in the head of a merged same-repo
  #    PR — the only evidence for a squash merge, before and after the remote auto-delete.
  local gone_branches
  gone_branches=$(git for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads 2>/dev/null | grep '\[gone\]' | cut -d' ' -f1 || true)

  local merged_branches
  # git branch uses: * = current, + = checked out in another worktree
  # Strip all prefix markers and whitespace, then exclude main/master and current branch
  merged_branches=$(git branch --merged main 2>/dev/null \
    | sed 's/^[*+[:space:]]*//' \
    | grep -v -E '^(main|master)$' \
    || true)

  # Squash-merged branches produce a new commit on main with a different SHA, so they
  # are never in --merged main, and once the remote is auto-deleted they are [gone] —
  # which is NOT merge evidence. GitHub is the only evidence for that cohort, so every
  # worktree branch not already proven merged by ancestry is asked about (#8490).
  #
  # The evidence is pinned to the COMMIT, not the branch NAME: `--head <name>` alone
  # matches any merged PR that ever used the name (a reused name, a fork's `patch-1`),
  # and would license `git branch -D` over local commits made after the merge — which a
  # `[gone]` branch cannot push anywhere. A branch counts only when its local tip is
  # contained in the head of a merged SAME-REPO PR. A tip that moved past the merged head,
  # or whose merged head is not present locally, fails closed (kept).
  local gh_merged_branches=""
  local _wt_branch _tip _heads _h _gh_rc _pinned
  local -a _recs1=()
  local _prc1=0 _wt1_count=0 _line=""
  _read_output _recs1 '' git worktree list --porcelain -z 2>/dev/null || _prc1=$?
  for _line in "${_recs1[@]}"; do
    if [[ "$_line" == "worktree "* ]]; then
      _wt1_count=$((_wt1_count + 1))
    elif [[ "$_line" == "branch refs/heads/"* ]]; then
      _wt_branch="${_line#branch refs/heads/}"
      [[ "$_wt_branch" == "main" || "$_wt_branch" == "master" ]] && continue
      if [[ $'\n'"$merged_branches"$'\n' == *$'\n'"$_wt_branch"$'\n'* ]]; then continue; fi
      _tip=$(git rev-parse --verify -q "refs/heads/${_wt_branch}^{commit}" 2>/dev/null) || continue
      _gh_rc=0
      _heads=$(gh pr list --head "$_wt_branch" --state merged --limit 20 \
        --json headRefOid,isCrossRepository \
        --jq '.[] | select(.isCrossRepository == false) | .headRefOid' 2>/dev/null) || _gh_rc=$?
      if [[ "$_gh_rc" -ne 0 ]]; then
        echo "SOLEUR_CLEANUP_GH_QUERY_FAILED branch=$(_sanitize_marker_field "$_wt_branch") rc=$_gh_rc"
        continue
      fi
      [[ -z "$_heads" ]] && continue
      _pinned=no
      while IFS= read -r _h; do
        [[ "$_h" =~ ^[0-9a-f]{40}$ ]] || continue
        if git merge-base --is-ancestor "$_tip" "$_h" 2>/dev/null; then _pinned=yes; break; fi
      done <<< "$_heads"
      if [[ "$_pinned" == yes ]]; then
        gh_merged_branches+="${_wt_branch}"$'\n'
      else
        echo "(skip) $_wt_branch - a merged PR uses this name but the local tip ${_tip:0:12} is not in any merged head; keeping"
      fi
    fi
  done
  if (( _prc1 != 0 || _wt1_count == 0 )); then
    SHARED_ROOT_REASON="porcelain-query-failed"
    _emit_root_unresolved cleanup-merged refused
    return 1
  fi

  # Combine all three lists, deduplicate
  local all_stale_branches
  all_stale_branches=$(printf '%s\n%s\n%s' "$gone_branches" "$merged_branches" "$gh_merged_branches" | sort -u | sed '/^$/d' || true)

  if [[ -z "$all_stale_branches" ]]; then
    [[ "$verbose" == "true" ]] && echo -e "${GREEN}No merged branches to clean up${NC}"
    # Still check for orphan directories below and propagate containment failures.
    local _orphan_rc=0
    cleanup_orphan_worktree_dirs "$verbose" || _orphan_rc=$?
    return "$_orphan_rc"
  fi

  # Build a map of branch -> actual worktree path using git's NUL-delimited porcelain output.
  local -A branch_to_worktree
  local current_wt_path="" current_wt_branch=""
  local -a _recs2=()
  local _prc2=0 _wt2_count=0 line=""
  _read_output _recs2 '' git worktree list --porcelain -z 2>/dev/null || _prc2=$?
  for line in "${_recs2[@]}"; do
    if [[ "$line" == "worktree "* ]]; then
      current_wt_path="${line#worktree }"
      _wt2_count=$((_wt2_count + 1))
    elif [[ "$line" == "branch refs/heads/"* ]]; then
      current_wt_branch="${line#branch refs/heads/}"
      branch_to_worktree["$current_wt_branch"]="$current_wt_path"
    elif [[ -z "$line" ]]; then
      current_wt_path=""
      current_wt_branch=""
    fi
  done
  if (( _prc2 != 0 || _wt2_count == 0 )); then
    SHARED_ROOT_REASON="porcelain-query-failed"
    _emit_root_unresolved cleanup-merged refused
    return 1
  fi

  # ONE-TIME ARMING HOLD (#7409). Give the first armed run a dry pass.
  #
  # Before #7409 a marketplace install could not resolve the lease library, so
  # `is_lease_active` was the stub that returns "active" for everything and this
  # loop reaped NOTHING, ever. After it, the real predicate runs — and every
  # worktree already on that user's disk was created by a `create` that could not
  # acquire a lease, so none of them can hold one. `cleanup-merged` runs at
  # session start, which means the first post-upgrade session would sweep the
  # entire accumulated backlog in one uninterruptible pass, deleting each
  # worktree, its local branch, its remote branch (which closes the PR), and any
  # gitignored file it held — `git status --porcelain` does not list ignored
  # paths, so a worktree holding only `.env.local` reads clean and the `--force`
  # retry removes it anyway.
  #
  # Every one of those reaps may be individually correct. The problem is that
  # arming a destructive operation and running it in bulk are the same event, so
  # the user never sees the first one coming. This decouples them: the first run
  # after the layer becomes resolvable reports what it WOULD reap and reaps
  # nothing, then stamps itself. The stamp is what makes it self-clearing — a
  # condition-based hold (e.g. "hold while zero leases exist") would never clear
  # on a machine whose sessions only ever run cleanup, which is worse than no
  # guard because cleanup would then be dead forever.
  local _reaper_first_run=false
  if [[ "$_SS_LIB_MISSING" != "true" ]] && declare -F _session_state_root >/dev/null 2>&1; then
    local _reaper_stamp
    _reaper_stamp="$(_session_state_root)/reaper-armed"
    if [[ ! -f "$_reaper_stamp" ]]; then
      _reaper_first_run=true
      # Stamp BEFORE the loop, not after: if the run dies midway the user has
      # already had their warning, and a stamp that only lands on clean exit
      # would re-hold forever on a machine where something else keeps failing.
      : > "$_reaper_stamp" 2>/dev/null || true
      echo "SOLEUR_WORKTREE_REAPER_ARMED reason=first-run-dry-pass"
      echo "[warn] cleanup-merged can reap worktrees on this machine for the first time." >&2
      echo "[warn] Nothing is being deleted this run. The branches listed below are what" >&2
      echo "[warn] the next run will reap — move any work you want to keep before then." >&2
    fi
  fi

  # Reap-archive persistence classification (#9127, ADR-258): computed ONCE per
  # run, read by every archive site below via the dynamic-scope globals
  # _REAP_ARCHIVE_COMMITTABLE / _REAP_ARCHIVE_DEFER_REASON.
  _reap_archive_classify

  local cleaned=()
  local _containment_failed=0

  for branch in $all_stale_branches; do
    # Per-iteration boundary for the scoped-commit payload — placed at the top
    # so a `continue` anywhere below cannot leak this branch's staged renames
    # into the NEXT branch's commit.
    _REAP_ARCHIVE_MOVED_PATHS=()
    local worktree_path="${branch_to_worktree[$branch]:-}"
    local safe_branch
    safe_branch=$(_safe_worktree_name "$branch")
    # Skip if active worktree (physical LOCAL_ROOT comparison + path-boundary check)
    if [[ -n "$worktree_path" ]]; then
      local _wt_clean _wt_phys=""
      _strip_trailing_slashes_to_var "$worktree_path"
      _wt_clean="$_STRIPPED_PATH"
      if [[ -L "$_wt_clean" ]]; then
        _emit_containment_refused candidate-symlink merged-reap "$worktree_path"
        _containment_failed=1
        continue
      fi
      _wt_phys="$(_canon_existing_dir "$_wt_clean" 2>/dev/null || true)"
      if { [[ -n "$LOCAL_ROOT" && -n "$_wt_phys" && "$LOCAL_ROOT" == "$_wt_phys" ]]; } \
        || [[ "$PWD" == "$_wt_clean" || "$PWD" == "$_wt_clean/"* ]]; then
        echo "(skip) $branch - currently active; keeping"
        continue
      fi
      # EnterWorktree owns that directory. This loop removes worktrees in .worktrees only.
      if [[ "$_wt_phys" == "$_VALIDATED_SHARED_PHYS/.claude/worktrees/"* ]]; then
        echo "(skip) $branch - cleanup-merged does not remove worktrees in .claude/worktrees: $_wt_phys"
        continue
      fi
    fi

    # First armed run: report, do not reap (see the ONE-TIME ARMING HOLD above).
    # Placed here rather than as an early return from the function so the rest of
    # session-start maintenance — orphan-dir cleanup, tmp reclamation, the
    # runaway-process kill — still runs on this pass.
    if [[ "$_reaper_first_run" == "true" ]]; then
      echo "(hold) $branch - would be reaped; skipped on this first armed run"
      continue
    fi

    # Skip if a sibling session holds an active lease on this branch
    # (hostname matches and within the lease window — PID liveness is NOT
    # required; requiring it is what reaped two live worktrees on 2026-08-06).
    #
    # SOLEUR-GUARD-LEASE-START
    # Keyed on the BRANCH's safe name, NOT on a worktree path. Every per-branch guard in
    # this loop used to be gated on `-n "$worktree_path"`, so a branch merged into main
    # whose worktree had already been removed short-circuited all five of them and still
    # reached `git push origin --delete`, `git branch -D` and the post-loop
    # `reset --hard HEAD` (#8400). `safe_branch` is what `create`/`create-for-feature`
    # lease under, so it is the key a live session actually holds.
    #
    # The second key is NOT dead code kept for a hypothetical legacy layout.
    # `switch_worktree`'s LEGACY-NESTED FALLBACK reassigns
    # `worktree_path="$WORKTREE_DIR/$worktree_name"`, so `switch ci/foo` against
    # `.worktrees/ci/foo` leases under the key `foo` while `_safe_worktree_name "ci/foo"`
    # is `ci-foo`. Both are live producers and holding on EITHER is correct.
    #
    # Evaluated inside the `-n` guard because `basename ""` yields an empty key: harmless
    # against today's `_lease_file` but not a contract it owes us.
    #
    # `if`, never `is_lease_active … && { …; continue; }` — `set -e` exempts a non-final
    # member of an `&&` list, not the list itself, so a FALSE predicate would make the whole
    # statement rc 1 and abort the function, taking the orphan-dir and tmp reapers with it.
    local _lease_held=false
    if is_lease_active "$safe_branch"; then
      _lease_held=true
    elif [[ -n "$worktree_path" ]] && is_lease_active "$(basename "$worktree_path")"; then
      _lease_held=true
    fi
    if [[ "$_lease_held" == "true" ]]; then
    # SOLEUR-GUARD-LEASE-END
      # Mode-accurate, and unconditional. Two reasons this is not `verbose`-gated
      # prose: `verbose` is `[[ -t 1 ]]`, so under `claude --bg` — the mode the
      # 2026-08-06 reaps ran in — it printed NOTHING; and when the lease library
      # is missing the stub returns 0 for every worktree, so "active lease" would
      # ASSERT an observation the gate had just admitted it cannot make.
      # NOT a SOLEUR_* sentinel. Skipping a leased worktree is the NORMAL, correct
      # outcome — mirroring it to telemetry would page on the happy path. The
      # anomalous state (no lease library, so this reads "leased" for everything)
      # has its own sentinel, emitted once at load rather than once per branch.
      if [[ "$_SS_LIB_MISSING" == "true" ]]; then
        echo "(skip) $branch - lease library missing, refusing to reap (fail-closed)"
      else
        echo "(skip) $branch - active lease"
      fi
      continue
    fi

    # Skip if worktree HEAD was committed to in the last 10 minutes — a
    # foreground operator working without a lease (e.g., pre-skill manual
    # session) still gets a grace window. Clock-skew guard: negative
    # delta = future-dated commit; treat as fresh.
    if [[ -n "$worktree_path" && -d "$worktree_path" ]]; then
      local last_commit_age
      last_commit_age=$(git -C "$worktree_path" log -1 --format=%ct HEAD 2>/dev/null || true)
      if [[ -n "$last_commit_age" ]]; then
        local _now
        _now=$(date +%s)
        local _delta=$(( _now - last_commit_age ))
        if (( _delta < 0 || _delta < 600 )); then
          # UNGATED, for the reason the worktree-less arm below states and this arm used to
          # contradict: `verbose` is `[[ -t 1 ]]`, so under `claude --bg` — the mode
          # cleanup-merged actually runs in — a gated line prints nothing and a held branch
          # is indistinguishable from a branch the loop never considered. Measured while
          # debugging this PR's own A9 fixture: the reaper emitted no per-branch output at
          # all and the failure read as a broken merge-evidence block.
          echo "(skip) $branch - recent commit (<10min) or clock-skew"
          continue
        fi
      fi
    else
      # Worktree-less arm (#8400). NOT a symmetric analogue of the arm above, and the
      # difference matters: that one measures OPERATOR ACTIVITY (a commit made in the
      # worktree the operator is sitting in), this one measures COMMIT RECENCY OF A MERGED
      # REF. (Note: `gh_merged_branches` is built only from branches that still have a
      # worktree, so today this arm sees the ancestry cohort; the squash-merged reasoning
      # below applies if the gh query is ever widened to worktree-less branches.)
      # For a squash-merged branch — the cohort `gh_merged_branches` exists for — the
      # branch tip IS the last feature commit, frequently minutes old at merge time, so this
      # arm holds essentially every freshly squash-merged branch for ten minutes on the first
      # pass and reaps it on the next. That is cheap and fails in the safe direction. On the
      # `git branch --merged main` cohort (tip is an old ancestor) it passes straight through.
      #
      # `local` on its own line, then the assignment: a bare `local x=$(cmd)` masks the
      # command's status behind `local`'s own, and this read exits 128 for a ref that
      # vanished between the `all_stale_branches` snapshot and here. Under `set -euo
      # pipefail` with `cleanup_merged_worktrees` invoked BARE, an uncaught non-zero does
      # not return — it exits the script, skipping `cleanup_orphan_worktree_dirs`,
      # `cleanup_claude_tmp`, the runaway-process kill and the summary.
      local last_branch_commit_age
      last_branch_commit_age=$(git log -1 --format=%ct "refs/heads/$branch" 2>/dev/null || true)
      if [[ -n "$last_branch_commit_age" ]]; then
        local _now_b
        _now_b=$(date +%s)
        local _delta_b=$(( _now_b - last_branch_commit_age ))
        # Inside an `if`, never as a bare statement: `(( expr ))` returns rc 1 when the
        # expression evaluates to 0, which under `set -e` would abort the function. The
        # existing arm above is safe for the same positional reason, not an intrinsic one.
        # `< 600` alone: a future-dated commit yields a negative delta, which is already `< 600`.
        if (( _delta_b < 600 )); then
          # Distinct wording from the worktree arm so the two are tellable apart in a
          # terminal, and UNGATED by `verbose`: `verbose` is `[[ -t 1 ]]`, so under
          # `claude --bg` — the mode this actually runs in — a gated line prints nothing.
          echo "(skip) $branch - branch ref committed <10min ago or clock-skew (no worktree)"
          continue
        fi
      fi
    fi

    # Skip if worktree has uncommitted changes (safety check)
    # Always print this warning since uncommitted changes need user attention
    if [[ -n "$worktree_path" && -d "$worktree_path" ]]; then
      local status
      status=$(git -C "$worktree_path" status --porcelain 2>/dev/null)
      if [[ -n "$status" ]]; then
        echo -e "${YELLOW}(skip) $branch - has uncommitted changes${NC}"
        continue
      fi
    fi

    # SOLEUR-GUARD-MERGEEVIDENCE-START
    # Positive merge evidence, evaluated BEFORE the first write (#8400 review).
    #
    # `all_stale_branches` unions three sources and only two of them are evidence that the
    # work is safe:
    #   * `merged_branches`    — `git branch --merged main`, i.e. a true ancestor.
    #   * `gh_merged_branches` — GitHub says the PR merged. A SQUASH merge puts the content on
    #                            main under a NEW sha, so the branch is NOT an ancestor; this
    #                            is the only evidence available for that cohort, and it is the
    #                            cohort this repo produces for every PR.
    #   * `gone_branches`      — the upstream was deleted. That is NOT the claim that the
    #                            commits are on main, so on its own it licenses nothing.
    #
    # An earlier revision asked `git merge-base --is-ancestor` at the DELETE site and
    # downgraded `-D` to `-d`. Measured, that was wrong twice over. (a) It is false for every
    # squash-merged branch, so the dominant cohort stopped being reaped. (b) The remote delete
    # runs FIRST and prunes `refs/remotes/origin/<branch>`, the upstream `-d` relies on — so
    # `-d` then refused, leaving the remote ref deleted (PR closed), the worktree removed, the
    # spec and plan archived, the local ref kept, and NO reap sentinel. That is a partial state
    # downstream of the one irreversible write.
    #
    # `-d` is also the wrong instrument: it licenses on HEAD or on a possibly-stale
    # remote-tracking ref, neither of which is "on main". So the answer is computed here and
    # acted on here, and the delete below is unconditional `-D` once we own the decision.
    local _merge_proven=no
    if [[ $'\n'"$merged_branches"$'\n' == *$'\n'"$branch"$'\n'* ]]; then
      _merge_proven=yes
    elif [[ $'\n'"$gh_merged_branches"$'\n' == *$'\n'"$branch"$'\n'* ]]; then
      _merge_proven=yes
    fi
    if [[ "$_merge_proven" != yes ]]; then
      # `[gone]`-only: the remote vanished but nothing says the commits landed. Skip BEFORE any
      # write, so no spec is archived, no worktree removed and no remote ref deleted.
      echo "(skip) $branch - upstream is [gone] but no merge evidence; keeping branch and refs"
      continue
    fi
    # SOLEUR-GUARD-MERGEEVIDENCE-END

    # Enforce physical direct-child containment BEFORE run-ledger relocation,
    # KB archiving, worktree removal, or branch deletion.
    if [[ -n "$worktree_path" ]]; then
      # If the registered worktree directory was already removed on disk (prunable),
      # skip cleanly rather than paging containment with candidate-not-dir.
      if [[ ! -e "$worktree_path" && ! -L "$worktree_path" ]]; then
        echo "(skip) $branch - registered worktree directory missing (prunable); run 'git worktree prune' first"
        continue
      fi
      if ! _validate_worktree_child_path merged-reap "$worktree_path" existing; then
        _containment_failed=1
        continue
      fi
      worktree_path="$_VALIDATED_CHILD_PHYS"
    fi

    # SOLEUR-GUARD-RUNLEDGER-START
    # Run ledgers leave the worktree BEFORE the first write of this reap (archive, removal,
    # remote/local delete), so a ledger that cannot be moved keeps the whole reap from
    # starting. This is the single pre-removal relocation call every removal arm below
    # depends on (Guard 3) — `git worktree remove` is the only removal arm in this loop.
    if [[ -n "$worktree_path" && -d "$worktree_path" ]] && ! _relocate_run_ledgers "$worktree_path"; then
      # Ungated stdout, like the other skip lines: `verbose` is false under `claude --bg`.
      echo "(skip) $branch - run ledger not relocatable: $RUN_LEDGER_WHY"
      continue
    fi
    # SOLEUR-GUARD-RUNLEDGER-END

    # Archive spec directory. Backward-compat for legacy pre-#2815 worktrees that
    # created specs at the bare root. New layout commits the spec inside the
    # worktree (git history is the canonical archive); the [[ -d ]] guard silently
    # skips when the bare-root dir does not exist.
    # One stamp per REAP, minted once and shared by the spec-dir entry and both
    # archive_kb_files calls below — matching archive-kb.sh's once-per-run
    # TIMESTAMP, so a reap that straddles a second boundary still names every
    # entry for the same feature identically.
    local reap_ts
    reap_ts="$(date +%Y%m%d-%H%M%S)"

    local spec_dir="$GIT_ROOT/knowledge-base/project/specs/$safe_branch"
    if [[ -d "$spec_dir" ]]; then
      local archive_dir archive_name archive_path
      archive_dir="$(dirname "$spec_dir")/archive"
      archive_name="$reap_ts-$safe_branch"
      archive_path="$archive_dir/$archive_name"

      if [[ -e "$archive_path" ]]; then
        # No-clobber: an existing archive record is never overwritten in place.
        [[ "$verbose" == "true" ]] && echo -e "${YELLOW}Warning: archive entry exists, keeping spec for $branch${NC}"
      else
        reap_archive_persist "$spec_dir" "$archive_path" "$safe_branch" "spec" "$verbose"
      fi
    fi

    # Extract feature slug by stripping all known branch prefixes
    local feature_slug="$safe_branch"
    feature_slug="${feature_slug#feat-}"
    feature_slug="${feature_slug#fix-}"
    feature_slug="${feature_slug#feature-}"

    # Archive brainstorms and plans matching the feature slug. The sixth arg is
    # the marker slug — safe_branch, not feature_slug — so every
    # SOLEUR_REAP_ARCHIVE_* line for one reap joins on the same slug= value
    # (the spec-dir site emits safe_branch; here it is the file-match slug's
    # unstripped sibling).
    archive_kb_files "$GIT_ROOT/knowledge-base/project/brainstorms" "$feature_slug" "brainstorm" "$verbose" "$reap_ts" "$safe_branch"
    archive_kb_files "$GIT_ROOT/knowledge-base/project/plans" "$feature_slug" "plan" "$verbose" "$reap_ts" "$safe_branch"

    # Persist this reaped branch's archive moves — the "persistence owner" of
    # #9127. MUST sit after all three archive sites above: _reap_archive_commit
    # drains _REAP_ARCHIVE_MOVED_PATHS into one scoped commit (COMMITTED, or
    # STAGED on failure/drift — the payload stays in the index for the
    # session's own commits — never LEFTHOOK=0, a detected bypass).
    _reap_archive_commit "$safe_branch"

    # Remove worktree if exists — revalidate immediately before `git worktree remove`.
    if [[ -n "$worktree_path" ]]; then
      if ! _validate_worktree_child_path merged-reap "$worktree_path" existing; then
        _containment_failed=1
        continue
      fi
      if ! git worktree remove -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null; then
        # Retry with --force for edge cases (e.g., untracked files from interrupted archival)
        if ! git worktree remove --force -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null; then
          [[ "$verbose" == "true" ]] && echo -e "${YELLOW}Warning: Could not remove worktree for $branch${NC}"
          continue
        fi
      fi
    fi

    # Delete remote branch if it still exists (prevents stale remote refs from accumulating)
    local _remote_deleted=no
    if git ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1; then
      if git push origin --delete "$branch" 2>/dev/null; then
        _remote_deleted=yes
        [[ "$verbose" == "true" ]] && echo -e "${BLUE}Deleted remote branch: $branch${NC}"
      fi
    fi

    # Delete local branch.
    #
    # `git branch -D` is a FORCE delete. It is reached only after SOLEUR-GUARD-MERGEEVIDENCE
    # (above) established positive merge evidence — ancestry, or a merged same-repo PR whose
    # head contains this tip — so a `[gone]`-only branch never gets here.
    # Capture the tip BEFORE deleting it. `git branch -D` prints `Deleted branch X (was <sha>)`
    # on stdout and the old recovery pointer discarded it, then told the operator to run
    # `git reflog | grep <branch>` — which after a worktree removal has NO match (the branch
    # reflog goes with `-D`, the per-worktree HEAD reflog with the worktree), and in the
    # non-worktree case returns MAIN's tip, so following it recreates the branch at the wrong
    # commit. The sha belongs in the marker, where it is actually recoverable from.
    local _tip_sha
    _tip_sha=$(git rev-parse --short "refs/heads/$branch" 2>/dev/null || echo unknown)

    # `-D`, and the merge evidence above is what licenses it. `-d` is NOT the safer choice
    # here: it licenses on HEAD or on a remote-tracking ref, and by this point the remote
    # delete has already pruned the upstream it would have consulted.
    #
    # The failure cause is MEASURED, never named. A hard-coded "not fully merged" was wrong for
    # every `-D` failure (which never refuses for merge reasons) and hid the causes that
    # actually occur — `cannot delete branch 'X' used by worktree at '…'` (a LIVE session) and
    # `error: branch 'X' not found`. On a customer CLI the terminal is the only sink, so
    # discarding git's own words costs the operator the one diagnostic they had (AP-021).
    local _branch_err _branch_rc
    # `if` (not `; _branch_rc=$?`): under `set -e` a failed `git branch -D` aborts
    # before the read, which is exactly the failure this block exists to report.
    if _branch_err=$(git branch -D "$branch" 2>&1); then _branch_rc=0; else _branch_rc=$?; fi
    if [[ "$_branch_rc" -ne 0 ]]; then
      # The remote ref is already gone at this point, so say so rather than printing a line
      # that reads as "nothing was lost".
      echo "SOLEUR_WORKTREE_REAP_PARTIAL branch=$(_sanitize_marker_field "$branch") local=no remote=$_remote_deleted rc=$_branch_rc"
      echo "(skip) $branch - local delete failed (remote=$_remote_deleted already deleted): $_branch_err"
      continue
    fi

    # The single destructive event in this function had no sentinel: `Deleted remote branch:`
    # is `verbose`-gated, i.e. invisible under `claude --bg`, which is the mode this actually
    # runs in. Unconditional, on stdout, with a recovery pointer on the summary below.
    # `_sanitize_marker_field` like every sibling mirrored marker in this file: a branch name
    # is contributor-authored and this marker egresses at happy-path volume.
    echo "SOLEUR_WORKTREE_REAPED branch=$(_sanitize_marker_field "$branch") sha=$_tip_sha local=yes remote=$_remote_deleted"
    # A session-hold record (session-state.sh record_hold) must not outlive its branch: clear it (a no-op with
    # no record; clear_hold itself re-checks MERGED and prints SOLEUR_SESSION_HOLD_CLEAR_REFUSED otherwise).
    if declare -F clear_hold >/dev/null; then clear_hold "$branch" || true; fi
    cleaned+=("$branch")
  done

  # Output summary
  # Exported for cleanup_merged_run (#9677): the Docker step is gated on a removal this run.
  _SOLEUR_CLEANED_COUNT=${#cleaned[@]}
  if [[ ${#cleaned[@]} -gt 0 ]]; then
    echo -e "${GREEN}Cleaned ${#cleaned[@]} merged worktree(s): ${cleaned[*]}${NC}"
    # A recovery pointer, once per run rather than once per branch. A deleted local ref is
    # reflog-recoverable for the gc window; a deleted REMOTE ref also closed its PR.
    echo "Recover a branch reaped in error with: git branch <branch> <sha>  (the sha= field of its SOLEUR_WORKTREE_REAPED line above)"

    # After cleanup, update main checkout so next worktree branches from latest
    # Skip entirely for bare repos -- there is no working tree to update
    local _nr_remotes
    if _nr_remotes=$(git remote 2>/dev/null) && [[ -z "$_nr_remotes" ]]; then
      # Zero remotes (ship's local merge, ship/references/no-remote-local-merge.md): there is
      # nothing to pull, and the local default already holds the merge. The reset/checkout/sync
      # below would then only touch the operator's own tree: a fast-forward keeps their
      # uncommitted edits in the default checkout, and the stale-index reset would discard them.
      echo "Skipped main update: no git remote (the local default branch is already current; the main checkout is left as it is)"
    elif [[ "$IS_BARE" == "true" ]]; then
      # Bare repos have no working tree -- use fetch with refspec to update the
      # local main ref directly (plain "fetch origin main" only updates FETCH_HEAD
      # and origin/main, leaving local main stale for new worktree creation)
      if git fetch --no-tags origin main:main 2>/dev/null; then
        echo -e "${GREEN}Updated main to latest${NC}"
      elif git fetch --no-tags origin main 2>/dev/null; then
        # Fast-forward failed but fetch succeeded -- force-update local ref to match remote.
        # Safe because direct commits to main are prohibited (hook-enforced).
        if git update-ref "refs/heads/main" "origin/main"; then
          echo -e "${YELLOW}Warning: Could not fast-forward local main -- force-updated to origin/main${NC}"
        else
          echo -e "${RED}Error: could not force-update refs/heads/main${NC}"
        fi
      fi
      # Auto-sync stale on-disk files so the next session reads current versions. A failure here
      # (e.g. the root's HEAD names a branch this run just reaped) must not skip the rest of cleanup.
      sync_bare_files || echo -e "${YELLOW}Warning: sync-bare-files failed; run it again after fixing the root's HEAD${NC}"
    else
      # SOLEUR-GUARD-MAINRESET-START
      # Establish the precondition BEFORE the destructive call, not after it (#8400).
      #
      # The reset below is guarded only by the dirty check, i.e. it fires PRECISELY in the
      # destructive case, while the `main`/`master` test that would justify its premise —
      # "direct commits to main are prohibited, so a dirty index here is stale debris" —
      # used to run AFTER it. On a plain clone parked on a feature branch that premise is
      # false and the reset discards the operator's uncommitted work.
      #
      # ONLY the CLEAN off-main case keeps the `checkout main` + `pull`, because skipping those
      # too would remove the ordinary state of a plain-clone dogfooder (B8).
      #
      # An earlier revision said a dirty off-main tree "makes `git checkout main` refuse on its
      # own, so the destructive step is the only one that needs the guard". MEASURED FALSE:
      # checkout refuses only when the dirty paths would be OVERWRITTEN. When the modified file
      # exists on both branches with identical committed content — the ordinary case, editing a
      # file that also lives on main — checkout SUCCEEDS and carries the uncommitted edit onto
      # `main`. The next session then sees dirty-on-main and `reset --hard` destroys it. So
      # gating only the reset deferred the loss by one session instead of preventing it, and
      # the ungated checkout manufactured the precondition. The tree state is therefore read
      # once, above, and gates both.
      #
      # The reset is KEPT rather than deleted: once this gate establishes the checkout is on
      # `main`, its premise is true, and deleting it would instead leave the subsequent
      # `pull --ff-only` failing on the index drift it was added for. Reordering makes the
      # premise true; it does not make the step gratuitous.
      #
      # `|| true` is required for the UNBORN-HEAD case (rc 128), not the detached one:
      # measured, a detached HEAD prints the literal `HEAD` and exits 0. Under `set -euo
      # pipefail` with `cleanup_merged_worktrees` invoked BARE, an uncaught non-zero here
      # would exit the script, taking `cleanup_orphan_worktree_dirs`, `cleanup_claude_tmp`
      # and the runaway-process kill with it.
      local current_branch _tree_dirty=no
      current_branch=$(git -C "$GIT_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
      if ! git -C "$GIT_ROOT" diff --quiet HEAD 2>/dev/null || ! git -C "$GIT_ROOT" diff --cached --quiet 2>/dev/null; then
        _tree_dirty=yes
      fi
      if [[ -n "$current_branch" && ( "$current_branch" == "main" || "$current_branch" == "master" ) ]]; then
        # Auto-reset stale index/working tree on main checkout.
        # Direct commits to main are prohibited (hook-enforced), so staged or unstaged
        # changes here are stale debris from index drift (e.g. fetch moved HEAD but the
        # index was never updated). Reset to HEAD before pulling.
        if [[ "$_tree_dirty" == yes ]]; then
          local stale_count
          stale_count=$(git -C "$GIT_ROOT" diff --cached --stat HEAD 2>/dev/null | tail -1 | grep -oE '[0-9]+ file' | grep -oE '[0-9]+' || echo "0")
          echo -e "${YELLOW}Resetting stale main checkout ($stale_count staged files)${NC}"
          git -C "$GIT_ROOT" reset --hard HEAD >/dev/null 2>&1
        fi
      else
        # A plain human line on stdout, NOT a SOLEUR_* sentinel. A non-bare clone parked on
        # a feature branch is the ORDINARY developer state, and this file's own doctrine
        # reserves sentinels for anomalous ones — a sentinel here would page on the happy
        # path and would owe a telemetry disposition it does not earn. stdout rather than
        # stderr for the usual reason: stderr is invisible under `claude --bg`.
        # Empty is an UNMEASURED state and is reported as such rather than named (AP-021).
        echo "Skipped stale-index reset: checkout is on '${current_branch:-<unreadable>}', not main/master"
      fi
      # SOLEUR-GUARD-MAINRESET-END
      if [[ "$current_branch" != "main" && "$current_branch" != "master" ]]; then
        if [[ "$_tree_dirty" == yes ]]; then
          # Do NOT switch branches under uncommitted work: checkout would carry it onto `main`,
          # where the next run's reset would discard it. Leave the operator where they are.
          echo "Skipped main checkout: uncommitted changes on '${current_branch:-HEAD}' (switching would carry them onto main)"
        else
          git -C "$GIT_ROOT" checkout main 2>/dev/null || git -C "$GIT_ROOT" checkout master 2>/dev/null || true
        fi
      fi
      local pull_output
      if pull_output=$(git -C "$GIT_ROOT" pull --no-tags --ff-only origin main 2>&1); then
        echo -e "${GREEN}Updated main to latest${NC}"
      else
        echo -e "${YELLOW}Warning: Could not pull latest main: $pull_output${NC}"
      fi
    fi
  fi

  # Clean up orphan directories in .worktrees/ that aren't registered as git worktrees
  local _orphan_rc=0
  cleanup_orphan_worktree_dirs "$verbose" || _orphan_rc=$?

  # Always clean up stale Claude tmp files (RAM-backed, can be huge)
  cleanup_claude_tmp

  # Reap stale Bash-sandbox temp the harness orphans directly under /tmp. No
  # settings.json/env lever exists to relocate or auto-clean it (verified against
  # Claude Code docs 2026-07-11), so this session-start sweep is the only lever.
  cleanup_stale_sandbox_tmp

  # Kill runaway processes that waste CPU (e.g., stuck gst-plugin-scanner)
  cleanup_runaway_processes

  if (( _containment_failed != 0 || _orphan_rc != 0 )); then
    return 1
  fi
  return 0
}

# --- Effective-space report and opt-in Docker builder-cache prune (#9677) ---------------------
# Freed bytes are not the same as bytes the filesystem reports free: on btrfs with snapper, a
# snapshot keeps every deleted block referenced until the snapshot rotates out. So cleanup-merged
# prints what it LOGICALLY reclaimed next to the MEASURED `df` delta, and names snapshot pinning
# when it is detectable. Read-only: this never calls `snapper` and never touches a snapshot.
_SPACE_LOGICAL_BYTES=0
_SPACE_BEFORE_KB=""
_SOLEUR_CLEANED_COUNT=0

# The filesystem the drain frees. /var/tmp by default (the disk-class scratch base); a missing
# directory falls back to /.
_space_path() { local p="${SOLEUR_SPACE_PATH:-/var/tmp}"; [[ -d "$p" ]] || p=/; printf '%s' "$p"; }

# Available KB via POSIX `df -Pk` (column 4) — works on macOS and Linux; GNU `--output` does not.
_space_avail_kb() {
  df -Pk "$(_space_path)" 2>/dev/null | awk 'NR == 2 && $4 ~ /^[0-9]+$/ { print $4; exit }'
}

space_begin() {
  _SPACE_LOGICAL_BYTES=0
  _SPACE_BEFORE_KB="$(_space_avail_kb || true)"
}

report_cleanup_space() {
  local logical="-" delta="-" fstype="unknown" snaps="unknown" dock="off" after_kb conf p
  if [[ -n "${_SPACE_BEFORE_KB:-}" ]]; then
    logical="${_SPACE_LOGICAL_BYTES:-0}"
    after_kb="$(_space_avail_kb || true)"
    if [[ -n "$after_kb" ]]; then delta=$(( (after_kb - _SPACE_BEFORE_KB) * 1024 )); fi
  fi
  p="$(_space_path)"
  if command -v findmnt >/dev/null 2>&1; then
    fstype="$(findmnt -no FSTYPE --target "$p" 2>/dev/null | head -n 1 || true)"
    fstype="${fstype//[^A-Za-z0-9._+-]/_}"      # the field sits before others in a parsed marker row
    [[ -n "$fstype" ]] || fstype="unknown"
  fi
  case "$fstype" in
    unknown) snaps="unknown" ;;
    btrfs)
      conf="${SOLEUR_SNAPPER_CONFIG_DIR:-/etc/snapper/configs}/root"
      if [[ -f "$conf" ]]; then snaps="snapper"; else snaps="none"; fi ;;
    *) snaps="none" ;;
  esac
  case "${SOLEUR_DOCKER_PRUNE-}" in 1) dock="dry-run" ;; apply) dock="apply" ;; esac
  echo "SOLEUR_CLEANUP_SPACE logical_bytes=$logical df_delta_bytes=$delta fstype=$fstype docker_prune=$dock snapshots=$snaps"
  if [[ "$snaps" == "snapper" ]]; then
    echo "SOLEUR_CLEANUP_SPACE note: freed space can stay pinned by snapper snapshots until they rotate out; Soleur never deletes snapshots."
  fi
  return 0
}

# One bounded Docker call: sets _DOCKER_RC and _DOCKER_OUT. `timeout -k 5` escalates to KILL for a CLI
# that ignores TERM, which exits 137 rather than 124.
_DOCKER_RC=0; _DOCKER_OUT=""; _DOCKER_TOBIN=""
_docker_run() {
  local secs="$1"; shift
  _DOCKER_RC=0
  _DOCKER_OUT="$("$_DOCKER_TOBIN" -k 5 "$secs" docker "$@" 2>&1)" || _DOCKER_RC=$?
}
# After a _docker_run: when it failed, print the named skip (`timeout` for 124/137, else $1) and
# return 0 so the caller returns; return 1 when the call succeeded.
_docker_failed() {
  case "$_DOCKER_RC" in
    0) return 1 ;;
    124|137) echo "SOLEUR_DOCKER_PRUNE skipped reason=timeout" ;;
    *) echo "SOLEUR_DOCKER_PRUNE skipped reason=$1" ;;
  esac
  return 0
}

# Opt-in (SOLEUR_DOCKER_PRUNE=1 dry-run, =apply) prune of OLD Docker build cache and dangling images
# only, and only when this run removed a worktree. Never `-a`, never volumes, never containers,
# never `system prune`. `until=24h` keeps a sibling session's active build on the shared daemon
# safe. Docker's own `Total` lines are echoed verbatim (selected by line, never interpreted).
docker_builder_prune() {
  local mode="${SOLEUR_DOCKER_PRUNE-}" secs
  [[ -n "$mode" ]] || return 0
  case "$mode" in
    1) mode="dry-run" ;;
    apply) mode="apply" ;;
    *) echo "SOLEUR_DOCKER_PRUNE skipped reason=invalid-value"; return 0 ;;
  esac
  if (( ${_SOLEUR_CLEANED_COUNT:-0} < 1 )); then
    echo "SOLEUR_DOCKER_PRUNE skipped reason=no-worktree-removed"; return 0
  fi
  command -v docker >/dev/null 2>&1 || { echo "SOLEUR_DOCKER_PRUNE skipped reason=docker-missing"; return 0; }
  # The prune acts on whatever daemon the environment names. A tcp:// or ssh:// DOCKER_HOST is a remote
  # machine this cleanup has no business pruning, and the marker row would never say so.
  case "${DOCKER_HOST-}" in
    ""|unix://*) ;;
    *) echo "SOLEUR_DOCKER_PRUNE skipped reason=remote-daemon"; return 0 ;;
  esac
  # Same timeout -> gtimeout resolution the install arms use (stock macOS has neither on PATH by default).
  if command -v timeout >/dev/null 2>&1; then _DOCKER_TOBIN="timeout"
  elif command -v gtimeout >/dev/null 2>&1; then _DOCKER_TOBIN="gtimeout"
  else echo "SOLEUR_DOCKER_PRUNE skipped reason=no-timeout"; return 0; fi
  secs="$(_sweep_uint "${SOLEUR_DOCKER_TIMEOUT_S-}" 60)"; (( secs > 0 )) || secs=60

  # The probe separates a down daemon (named, and 5 s) from a hung one (a full prune timeout).
  _docker_run 5 info
  if _docker_failed "daemon-unreachable"; then return 0; fi

  if [[ "$mode" == "dry-run" ]]; then
    # `docker system df` ignores the until=24h filter, so this is an UPPER BOUND on what apply frees.
    _docker_run "$secs" system df
    if _docker_failed "df-failed rc=$_DOCKER_RC"; then return 0; fi
    echo "SOLEUR_DOCKER_PRUNE mode=dry-run (upper bound; ignores until=24h) build_cache=\"$(printf '%s\n' "$_DOCKER_OUT" | grep -i 'build cache' | head -n 1 || true)\""
    return 0
  fi

  _docker_run "$secs" builder prune -f --filter until=24h
  if _docker_failed "prune-failed rc=$_DOCKER_RC"; then return 0; fi
  local out_b="$_DOCKER_OUT"
  _docker_run "$secs" image prune -f --filter until=24h
  if _docker_failed "prune-failed rc=$_DOCKER_RC"; then return 0; fi
  echo "SOLEUR_DOCKER_PRUNE mode=apply builder=\"$(printf '%s\n' "$out_b" | grep '^Total' | tail -n 1 || true)\" images=\"$(printf '%s\n' "$_DOCKER_OUT" | grep '^Total' | tail -n 1 || true)\""
  return 0
}

# What `cleanup-merged` dispatches to. cleanup_merged_worktrees stays untouched (several suites
# extract its body by name); the wrapper takes the `df` baseline BEFORE it, then runs the Docker
# step and the report AFTER it has returned — i.e. after the cleanup-merged lock was released by its
# RETURN trap, so a slow Docker call never holds the lock siblings give up on after 5 s, and the
# report prints on every early return (lock contended, fetch failure). The inner function is called
# bare on purpose: an `||`/`if` would switch errexit off inside it. So an inner FAILURE aborts the
# script under `set -e` exactly as it did when the dispatch called it directly — the Docker step and
# the report are skipped on that path, and no status read follows the call (it could never run).
cleanup_merged_run() {
  _SOLEUR_CLEANED_COUNT=0
  space_begin || true
  cleanup_merged_worktrees
  docker_builder_prune || headless_or_stderr warn "cleanup-merged: docker builder prune step failed; continuing"
  report_cleanup_space || headless_or_stderr warn "cleanup-merged: space report failed; continuing"
  return 0
}

# Clean up stale Claude Code temp files to reclaim RAM.
# Claude stores task output in /tmp/claude-<uid>/<project>/<session>/tasks/.
# These files sit on tmpfs (RAM-backed). Runaway task outputs can consume tens
# of GB and starve the system. This function identifies session directories that
# no longer correspond to a running Claude process and removes their task output.
cleanup_claude_tmp() {
  local uid
  uid=$(id -u)
  local claude_tmp="/tmp/claude-$uid"

  if [[ ! -d "$claude_tmp" ]]; then
    return 0
  fi

  if ! _proc_lists_processes; then
    echo "cleanup-tmp skipped: no process list, so it cannot tell which sessions are running"
    return 0
  fi

  # Collect session IDs from running Claude processes (--resume <id> or conversation ID)
  local active_sessions=()
  local -a _claude_pids=()
  # pgrep: 1 = no match, anything above = it did not run, and then every session would look finished.
  _read_output _claude_pids $'\n' pgrep -u "$uid" -x claude 2>/dev/null || (( $? == 1 )) || {
    echo "cleanup-tmp skipped: pgrep failed, so it cannot tell which sessions are running"
    return 0
  }
  for pid in "${_claude_pids[@]}"; do
    # Read /proc/<pid>/cmdline -- args are NUL-separated
    local cmdline
    cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null) || continue
    # Extract --resume argument (session ID)
    local session_id
    session_id=$(echo "$cmdline" | grep -oP '(?<=--resume )[0-9a-f-]+' || true)
    if [[ -n "$session_id" ]]; then
      active_sessions+=("$session_id")
    fi
  done

  local total_freed=0
  local files_removed=0

  # Walk each project directory
  for project_dir in "$claude_tmp"/*/; do
    [[ -d "$project_dir" ]] || continue

    for session_dir in "$project_dir"/*/; do
      [[ -d "$session_dir" ]] || continue
      local session_id
      session_id=$(basename "$session_dir")

      # Skip active sessions
      local is_active=false
      for active in "${active_sessions[@]+"${active_sessions[@]}"}"; do
        if [[ "$active" == "$session_id" ]]; then
          is_active=true
          break
        fi
      done
      if [[ "$is_active" == "true" ]]; then
        continue
      fi

      # Remove task output files from stale sessions
      local tasks_dir="$session_dir/tasks"
      if [[ -d "$tasks_dir" ]]; then
        for output_file in "$tasks_dir"/*.output; do
          [[ -f "$output_file" ]] || continue
          # Skip symlinks (they point to subagent logs and are tiny)
          [[ -L "$output_file" ]] && continue
          local size_kb
          size_kb=$(stat -c%s "$output_file" 2>/dev/null || echo 0)
          size_kb=$((size_kb / 1024))
          # Only remove files > 1 MB to avoid removing small, harmless files
          if [[ $size_kb -gt 1024 ]]; then
            local size_mb=$((size_kb / 1024))
            rm -f "$output_file"
            total_freed=$((total_freed + size_mb))
            files_removed=$((files_removed + 1))
          fi
        done
      fi

      # If the session directory is now empty (or only has empty subdirs), remove it
      if [[ -z "$(find "$session_dir" -type f 2>/dev/null | head -1)" ]]; then
        rm -rf "$session_dir" 2>/dev/null || true
      fi
    done

    # Remove project dir if empty
    if [[ -z "$(ls -A "$project_dir" 2>/dev/null)" ]]; then
      rmdir "$project_dir" 2>/dev/null || true
    fi
  done

  if [[ $files_removed -gt 0 ]]; then
    echo -e "${GREEN}Cleaned $files_removed stale Claude task output(s), freed ~${total_freed} MB${NC}"
  fi
}

# Reap stale Claude Code Bash-sandbox temp to reclaim tmpfs (RAM-backed /tmp).
# Beyond cleanup_claude_tmp (which reaps /tmp/claude-<uid> task output), the Bash
# sandbox leaves per-invocation artifacts DIRECTLY under /tmp that the harness does
# not garbage-collect and that no settings.json/env option can relocate or auto-clean
# (verified against Claude Code sandbox/application-data docs 2026-07-11: only
# `cleanupPeriodDays` exists and it covers ~/.claude/projects/, not /tmp). On a small
# tmpfs these starve the machine mid-run — the 2026-07-11 disk-full that interrupted a
# planning subagent had ~10k dirs / ~23k dirents in /tmp. Two safely-reapable classes:
#   - empty temp-dir shells left by mkdtemp callers      -> the dirent driver (~8.5k)
#   - stale sandbox copies (child repo/apps/plugins/NOTICE or <id>/ssr) + creds copies
#                                                        -> the space driver (~170M)
# Reap is AGE-gated so a live in-flight sandbox (seconds-to-minutes old) is never
# touched, SIGNATURE-gated so a random non-empty tmp dir another tool owns is spared,
# and uses find -delete / rmdir (never rm -rf) to stay inside the repo rm-guardrail.
# node-compile-cache is deliberately spared (a reusable Node V8 cache, not a leak).
# Thresholds and the tmp root are env-overridable for unit testing.
cleanup_stale_sandbox_tmp() {
  local uid tmp_root empty_age stale_age
  uid=$(id -u)
  tmp_root="${SOLEUR_SANDBOX_TMP_ROOT:-/tmp}"
  # Empty shells cannot hold live data; a short floor still spares a just-created
  # dir about to be written. Non-empty copies get a full-day floor (a sandbox
  # invocation lives seconds, so 24h is unambiguously orphaned).
  empty_age="${SOLEUR_SANDBOX_EMPTY_MAX_AGE_MIN:-60}"
  stale_age="${SOLEUR_SANDBOX_STALE_MAX_AGE_MIN:-1440}"
  [[ -d "$tmp_root" ]] || return 0

  local removed_empty=0 removed_stale=0 d

  # 1) Empty temp-pattern dirs (the dirent driver). `-empty -type d` = empty dirs.
  local -a _empty_dirs=()
  _read_output _empty_dirs $'\n' find "$tmp_root" -mindepth 1 -maxdepth 1 -type d -empty -uid "$uid" \
             -mmin +"$empty_age" -regextype posix-extended \
             -regex "$tmp_root/[A-Za-z0-9_-]{15,}" 2>/dev/null || true
  for d in "${_empty_dirs[@]}"; do
    if rmdir "$d" 2>/dev/null; then
      removed_empty=$((removed_empty + 1))
    fi
  done

  # 2) Non-empty sandbox artifacts older than the stale floor, matched by signature. Not without a process
  # list: there the directory may be this very session's.
  local -a _stale_dirs=()
  _proc_lists_processes && _read_output _stale_dirs $'\n' find "$tmp_root" -mindepth 1 -maxdepth 1 -type d -uid "$uid" \
             -mmin +"$stale_age" -regextype posix-extended \
             -regex "$tmp_root/[A-Za-z0-9_-]{15,}" 2>/dev/null || true
  for d in "${_stale_dirs[@]}"; do
    # Ownership-keyed dirs are the session sweep's jurisdiction — a declared
    # owner must be judged by the dead-owner conjuncts, not name+signature.
    [[ -f "$d/.soleur-owned" ]] && continue
    case "$(basename "$d")" in
      claude-creds-copy*) : ;;                       # harness credential copy
      *)
        # Only reap dirs bearing a known sandbox signature; never a random
        # non-empty tmp dir some other tool owns.
        [[ -d "$d/ssr" || -d "$d/repo" || -d "$d/apps" || -d "$d/plugins" || -e "$d/NOTICE" ]] || continue
        ;;
    esac
    if find "$d" -delete 2>/dev/null; then
      removed_stale=$((removed_stale + 1))
    fi
  done

  if [[ $removed_empty -gt 0 || $removed_stale -gt 0 ]]; then
    echo -e "${GREEN}Reaped ${removed_empty} empty + ${removed_stale} stale sandbox temp dir(s) from ${tmp_root}${NC}"
  fi
}

# Kill runaway processes that waste CPU/memory during development sessions.
# Known offenders:
#   - gst-plugin-scanner: GStreamer media scanner spawned by GNOME's localsearch-3
#     (Tracker file indexer). Gets stuck in infinite CPU loops scanning dev repos.
#     Safe to kill -- GNOME re-indexes on next login if needed.
# Only targets processes owned by the current user and running longer than the
# CPU time threshold (avoids killing short-lived legitimate scans).
cleanup_runaway_processes() {
  local killed=0

  # gst-plugin-scanner: kill instances using >5 min of CPU time
  local -a _ps_lines=()
  _read_output _ps_lines $'\n' ps -u "$(id -u)" -o pid=,cputime=,comm= 2>/dev/null || true
  for line in "${_ps_lines[@]}"; do
    [[ "$line" == *gst-plugin-scan* ]] || continue
    local pid cputime
    pid=$(echo "$line" | awk '{print $1}')
    cputime=$(echo "$line" | awk '{print $2}')
    # cputime format: [DD-]HH:MM:SS or MM:SS -- extract minutes
    local minutes=0
    if [[ "$cputime" == *-* ]]; then
      # DD-HH:MM:SS format (days of CPU time -- definitely stuck)
      minutes=9999
    elif [[ "$cputime" =~ ^([0-9]+):([0-9]+):([0-9]+)$ ]]; then
      # HH:MM:SS
      minutes=$(( ${BASH_REMATCH[1]} * 60 + ${BASH_REMATCH[2]} ))
    elif [[ "$cputime" =~ ^([0-9]+):([0-9]+)$ ]]; then
      # MM:SS
      minutes=${BASH_REMATCH[1]}
    fi

    if [[ $minutes -ge 5 ]]; then
      kill "$pid" 2>/dev/null && killed=$((killed + 1))
    fi
  done

  # If we killed any gst-plugin-scanner, also stop localsearch to prevent respawn
  if [[ $killed -gt 0 ]]; then
    # Stop and mask the localsearch service so it doesn't respawn immediately
    systemctl --user stop localsearch-3.service 2>/dev/null || true
    systemctl --user mask localsearch-3.service 2>/dev/null || true
    echo -e "${GREEN}Killed $killed runaway gst-plugin-scanner process(es), masked localsearch-3${NC}"
  fi
}

# Create a draft PR for the current branch
# Idempotent: skips if a PR already exists
# All push/PR failures warn but do not block (returns 0)
create_draft_pr() {
  if [[ "$SHARED_ROOT_STATE" != "resolved" && "$SHARED_ROOT_REASON" != mainworktree-* ]]; then
    _require_resolved_shared_root draft-pr || return 1
  fi
  require_working_tree

  local branch
  branch=$(git rev-parse --abbrev-ref HEAD)

  # Guard: refuse to run on main/master
  if [[ "$branch" == "main" || "$branch" == "master" ]]; then
    echo -e "${RED}Error: Cannot create draft PR on $branch${NC}"
    return 1
  fi

  # No git remote at all: there is nowhere to push and no pull request can exist. Say so in one
  # line BEFORE the first remote touch (gh pr list) and the empty initializing commit, instead of
  # committing and then failing push and gh (ship's no-remote path: ship/references/no-remote-local-merge.md).
  local remotes
  if remotes=$(git remote 2>/dev/null) && [[ -z "$remotes" ]]; then
    echo "SKIPPED (no git remote): draft PR"
    return 0
  fi

  # Check if PR already exists (idempotent)
  local existing_pr
  if ! existing_pr=$(gh pr list --head "$branch" --state open --json number --jq '.[0].number' 2>&1); then
    echo -e "${YELLOW}Warning: Could not check for existing PR: $existing_pr${NC}"
    existing_pr=""
  fi

  if [[ -n "$existing_pr" ]]; then
    echo -e "${GREEN}Draft PR #$existing_pr already exists for $branch${NC}"
    return 0
  fi

  # Create empty initial commit
  git commit --allow-empty -m "chore: initialize $branch"

  # Push branch to remote (warn on failure, do not block)
  local push_error
  if ! push_error=$(git push -u origin "$branch" 2>&1); then
    echo -e "${YELLOW}Warning: Push failed. Work is committed locally.${NC}"
    echo "  $push_error"
    return 0
  fi

  # Create draft PR (warn on failure, do not block)
  local pr_body="Draft PR created automatically. Content will be added as work progresses."
  local pr_url
  if ! pr_url=$(gh pr create --draft --title "WIP: $branch" --body "$pr_body" 2>&1); then
    echo -e "${YELLOW}Warning: Draft PR creation failed. Branch is pushed to remote.${NC}"
    echo "  $pr_url"
    return 0
  fi

  echo -e "${GREEN}Draft PR created: $pr_url${NC}"
}

# _prune_has_symlink_ancestor <rel>: true when the real path of <rel>'s directory differs from its
# spelled-out path under the real bare root, i.e. a component is a symlink (or `..`, `.`, `//`).
# `rm -f` follows a symlinked parent, so a history path under a directory that later became a symlink
# would delete the link TARGET: a tracked file (HEAD:dir/f does not resolve through a symlink, so the
# blob guard cannot see it) or a file outside the root. Needs GIT_ROOT_REAL; a candidate that cannot
# be resolved counts as true, so the caller skips it.
_prune_has_symlink_ancestor() {
  local dir="${1%/*}" real
  [[ "$dir" == "$1" ]] && return 1
  real=$(cd -P -- "$GIT_ROOT/$dir" 2>/dev/null && pwd -P) || return 0
  [[ "$real" != "$GIT_ROOT_REAL/$dir" ]]
}

# Sync critical on-disk files from git HEAD in a bare repo.
# Bare repos have no working tree, so on-disk files become stale after merges.
# This extracts the latest versions from git and overwrites the stale copies.
sync_bare_files() {
  _require_resolved_shared_root sync-bare || return 1
  if [[ "$IS_BARE" != "true" ]]; then
    echo -e "${YELLOW}Not a bare repo -- sync-bare-files is only needed for bare repo roots${NC}"
    return 0
  fi

  # Every write below is rooted at $GIT_ROOT: an empty or relative value would retarget it.
  if [[ -z "$GIT_ROOT" || "$GIT_ROOT" != /* ]]; then
    echo -e "${RED}Error: bare root is not an absolute path ('${GIT_ROOT}')${NC}" >&2
    return 1
  fi

  echo -e "${BLUE}Syncing on-disk files from git HEAD...${NC}"

  # The BARE ROOT's HEAD, resolved once. This runs from the bare root or any worktree of it; a bare
  # `git ... HEAD` in a worktree is THAT worktree's branch, so every git call below runs in the root
  # (-C / cd) and uses this sha. Without it a feature branch that deleted a file `main` still tracks
  # made the prune remove it from the root, and the blob guard asked the same wrong HEAD.
  local head_sha
  if ! head_sha=$(git -C "$GIT_ROOT" rev-parse --verify -q 'HEAD^{commit}' 2>/dev/null); then
    local head_ref
    head_ref=$(sed -n 's/^ref: //p' "$(git -C "$GIT_ROOT" rev-parse --absolute-git-dir 2>/dev/null)/HEAD" 2>/dev/null || true)
    echo -e "${RED}Error: the bare root's HEAD does not resolve (${head_ref:-detached}); nothing was synced${NC}"
    return 1
  fi

  # Full mirror, not a whitelist. The bare root carries a legacy populated working
  # tree that DRIFTS from HEAD in two ways the old archive-a-whitelist approach left
  # unfixed: (1) any tree outside the hardcoded list stayed stale forever -- .github
  # workflows deleted in the Inngest migration (#4483) and knowledge-base content
  # (brand-guide drift, learning 2026-05-21) both misled later analysis; (2) deleted
  # files were only pruned under .claude/hooks/, so every other tree accumulated
  # tracked-deletions. checkout-index from a throwaway index materializes EVERY
  # tracked file from HEAD (content refresh, additive -- never touches untracked
  # node_modules/.env/.mcp.json/.worktrees/_site/.playwright-mcp); a history-scoped
  # prune then removes tracked-deleted leftovers. Result: on-disk == HEAD exactly.
  local scratch
  scratch=$(mktemp -d)
  if ! (cd "$GIT_ROOT" && GIT_INDEX_FILE="$scratch/index" git read-tree "$head_sha" 2>/dev/null) \
    || ! (cd "$GIT_ROOT" && GIT_INDEX_FILE="$scratch/index" git --work-tree="$GIT_ROOT" checkout-index -a -f 2>/dev/null); then
    echo -e "${RED}Error: checkout-index from HEAD failed${NC}"
    rm -rf "$scratch"
    return 1
  fi

  # Prune stale tracked-deleted files: paths git EVER tracked (the history discriminator, NOT a raw
  # disk scan) that are absent from HEAD but still on disk. A path git never tracked (a runtime
  # artifact) never enters the set; one tracked once and since untracked and ignored (a committed-by-
  # mistake .env) does, and is removed.
  #
  # Every sed/sort/comm stage runs under LC_ALL=C: a comm in the user's locale over C-sorted input
  # prints "not in sorted order" and returns a WRONG difference that included tracked files (it
  # deleted .claude-plugin/marketplace.json and broke the local plugin marketplace).
  # core.quotePath=false keeps non-ASCII names byte-exact; git still quotes names holding a tab,
  # newline, quote or backslash, and those are skipped, so such a deleted file stays stale (safe).
  #
  # Safety net, independent of sort order: each on-disk candidate is checked against the pinned
  # commit right before removal, and ANY tracked hit abandons the whole prune (a set proven wrong
  # cannot be trusted for its other members). Candidates that merely look removable are skipped:
  # a non-plain path or one under a symlink (_prune_has_symlink_ancestor), and, when the root IS the
  # git dir, the top-level names git owns (best effort; the production layout is `<root>/.git`).
  # SOLEUR_SYNC_PRUNE_MAX (default 5000) bounds the paths about to be REMOVED, not the candidates
  # (a healthy history already yields thousands). Every skip returns 0 and is announced.
  local stale_count=0 rel prune_ok=1 prune_skipped=0 tracked_hit="" root_is_gitdir=0
  local prune_max="${SOLEUR_SYNC_PRUNE_MAX:-5000}"
  local -a prune_list=()
  if ! [[ "$prune_max" =~ ^[0-9]{1,9}$ ]]; then
    printf '%bWARN: ignoring invalid SOLEUR_SYNC_PRUNE_MAX=%s (want 0-999999999), using 5000%b\n' "$YELLOW" "$prune_max" "$NC" >&2
    prune_max=5000
  fi
  prune_max=$((10#$prune_max))   # 10#: "08" is an octal ERROR in [[ -gt ]] and would silence the ceiling
  git -C "$GIT_ROOT" -c core.quotePath=false log "$head_sha" --pretty=format: --name-only --diff-filter=AMRC 2>/dev/null \
    | LC_ALL=C sed '/^$/d' | LC_ALL=C sort -u > "$scratch/ever" || prune_ok=0
  git -C "$GIT_ROOT" -c core.quotePath=false ls-tree -r --name-only "$head_sha" 2>/dev/null \
    | LC_ALL=C sort -u > "$scratch/head" || prune_ok=0
  if [[ "$prune_ok" -eq 1 && -s "$scratch/head" ]]; then
    LC_ALL=C comm -23 "$scratch/ever" "$scratch/head" > "$scratch/cand" || prune_ok=0
  else
    prune_ok=0
  fi
  if [[ "$prune_ok" -ne 1 ]]; then
    prune_skipped=1
    printf '%bWARN: prune skipped, could not compute the candidate set from git%b\n' "$YELLOW" "$NC" >&2
  else
    local GIT_ROOT_REAL
    GIT_ROOT_REAL=$(cd -P -- "$GIT_ROOT" && pwd -P)
    if [[ "$(git -C "$GIT_ROOT" rev-parse --absolute-git-dir 2>/dev/null)" == "$GIT_ROOT_REAL" ]]; then
      root_is_gitdir=1
    fi
    while IFS= read -r rel; do
      [[ "$rel" == \"* || "${rel%%/*}" == ".git" ]] && continue
      if [[ "$root_is_gitdir" -eq 1 ]]; then
        case "${rel%%/*}" in
          HEAD|config|config.worktree|description|packed-refs|hooks|info|objects|refs|logs|worktrees|shallow|modules|index|branches|FETCH_HEAD|ORIG_HEAD|MERGE_HEAD|CHERRY_PICK_HEAD|REVERT_HEAD|AUTO_MERGE|COMMIT_EDITMSG|gc.log|gc.pid|rr-cache|*.lock) continue ;;
        esac
      fi
      [[ -f "$GIT_ROOT/$rel" || -L "$GIT_ROOT/$rel" ]] || continue
      _prune_has_symlink_ancestor "$rel" && continue
      # blob, not cat-file -e: -e also succeeds for a tree, and a path that is a
      # directory at HEAD is not a tracked file.
      if [[ "$(git -C "$GIT_ROOT" cat-file -t "$head_sha:$rel" 2>/dev/null)" == "blob" ]]; then
        tracked_hit="$rel"
        break
      fi
      prune_list+=("$rel")
    done < "$scratch/cand"
    if [[ -n "$tracked_hit" ]]; then
      prune_skipped=1
      printf '%bERROR: tracked path in prune set: %s%b\n' "$RED" "$tracked_hit" "$NC" >&2
      printf '%bWARN: prune aborted, the candidate set is wrong (an ordering bug); nothing removed%b\n' "$YELLOW" "$NC" >&2
    elif [[ "${#prune_list[@]}" -gt "$prune_max" ]]; then
      prune_skipped=1
      printf '%bWARN: prune skipped, %s stale paths exceed SOLEUR_SYNC_PRUNE_MAX=%s; raise it to prune anyway%b\n' \
        "$YELLOW" "${#prune_list[@]}" "$prune_max" "$NC" >&2
    else
      for rel in ${prune_list[@]+"${prune_list[@]}"}; do
        if rm -f "$GIT_ROOT/$rel"; then
          stale_count=$((stale_count + 1))
          # rmdir -p cleans directories emptied by the removal; relative to the root, so the walk
          # stops at the first non-empty parent and can never climb above it.
          (cd "$GIT_ROOT" && rmdir -p -- "$(dirname -- "$rel")" 2>/dev/null) || true
        fi
      done
    fi
  fi
  rm -rf "$scratch"
  if [[ "$stale_count" -gt 0 ]]; then
    echo -e "${YELLOW}Removed $stale_count stale tracked-deleted file(s) from bare root${NC}"
  fi

  # Restore execute bits. checkout-index already restores the index mode, but be
  # defensive for the scripts/hooks the plugin loader and SessionStart hooks exec.
  find "$GIT_ROOT/plugins/" -name "*.sh" -exec chmod +x {} + 2>/dev/null || true
  chmod +x "$GIT_ROOT/plugins/soleur/hooks/"*.sh 2>/dev/null || true
  chmod +x "$GIT_ROOT/.claude/hooks/"*.sh 2>/dev/null || true

  if [[ "$prune_skipped" -eq 1 ]]; then
    echo -e "${YELLOW}Synced on-disk files from git HEAD (prune skipped, see the warning above)${NC}"
  else
    echo -e "${GREEN}Synced on-disk files from git HEAD${NC}"
  fi
}

# Main command handler
main() {
  local command="${1:-list}"

  case "$command" in
    create)
      create_worktree "${2:-}" "${3:-}"
      ;;
    feature|feat)
      create_for_feature "${2:-}" "${3:-}"
      ;;
    adopt)
      adopt_worktree "${2:-}" "${3:-}" "${4:-}"
      ;;
    list|ls)
      list_worktrees
      ;;
    switch|go)
      switch_worktree "${2:-}"
      ;;
    copy-env|env)
      copy_env_to_worktree "${2:-}"
      ;;
    cleanup|clean)
      cleanup_worktrees
      ;;
    cleanup-merged)
      cleanup_merged_run
      ;;
    space-report)
      # Read-only: current df/fstype/snapshot state and the Docker opt-in; no baseline, no mutation.
      report_cleanup_space
      ;;
    cleanup-tmp)
      cleanup_claude_tmp
      ;;
    cleanup-procs)
      cleanup_runaway_processes
      ;;
    draft-pr)
      create_draft_pr
      ;;
    sync-bare-files|sync-bare|sync)
      sync_bare_files
      ;;
    help)
      show_help
      ;;
    *)
      echo -e "${RED}Unknown command: $command${NC}"
      echo ""
      show_help
      exit 1
      ;;
  esac
}

show_help() {
  cat << EOF
Git Worktree Manager

Usage: worktree-manager.sh [--yes] [--update-local-main] <command> [options]

Global Flags:
  --yes                               Auto-confirm all prompts (for headless/scripted use)
  --update-local-main                 (create only) Also fast-forward the local <from>
                                      ref to origin/<from>. Default: only the remote-
                                      tracking ref is updated; local <from> is never
                                      mutated. Bypasses the local-main lock contention
                                      class of failures (#3741).
  --no-install                        (create/feature only) Skip dependency install
                                      entirely — for hosts where deps are provisioned
                                      another way or the registry is unreachable.
                                      Same effect as SOLEUR_WORKTREE_SKIP_INSTALL=1.
                                      Every install arm is also bounded: a registry
                                      reachability probe skips an arm fast and names
                                      the blocked host, and a per-arm timeout kills
                                      a stalled install. Env knobs (optional):
                                      install bound
                                      SOLEUR_WORKTREE_INSTALL_TIMEOUT_SECS
                                      (default 300s); probe bounds
                                      SOLEUR_WORKTREE_REGISTRY_PROBE_SECS (5)
                                      and
                                      SOLEUR_WORKTREE_REGISTRY_PROBE_MAX_SECS
                                      (8). Skips print marker
                                      SOLEUR_WORKTREE_INSTALL_SKIPPED (plus
                                      SOLEUR_WORKTREE_INSTALL_UNBOUNDED when
                                      no timeout binary exists) on stdout.

Commands:
  create <branch-name> [from-branch]  Create new worktree (copies .env files automatically)
                                      (from-branch defaults to main)
  feature | feat <name> [from-branch] Create worktree for feature with spec directory
                                      (creates feat-<name> branch; the worktree dir and spec dir
                                       use the SLUG of it — every / becomes -, identical otherwise)
                                      In a sandbox that keeps .git/worktrees read-only, both
                                      print SOLEUR_WORKTREE_ENTER_REQUIRED with the next steps
                                      and exit 75
  adopt <branch> [create|feature] [main-checkout]
                                      Finish a worktree that the EnterWorktree tool created:
                                      switch it to the branch, copy .env files, install
                                      dependencies (run inside that worktree)
  list | ls                           List all worktrees
  switch | go [name]                  Switch to worktree
  copy-env | env [name]               Copy .env files from main repo to worktree
                                      (if name omitted, uses current worktree)
  cleanup | clean                     Clean up inactive worktrees
  cleanup-merged                      Clean up worktrees for merged branches
                                      (reaps branches proven merged: ancestor
                                      of main, or a merged PR containing the
                                      tip; [gone] alone is kept;
                                      deletes stale remote branches, removes
                                      orphan directories, cleans Claude tmp
                                      files, kills runaway procs)
                                      NOTE: does NOT durably archive spec dirs
                                      — see ship/SKILL.md Phase 7 Step 4.
  space-report                        Print current disk/snapshot state (read-only; same
                                      SOLEUR_CLEANUP_SPACE line cleanup-merged prints)
  cleanup-tmp                         Remove stale Claude task output files
                                      (reclaims RAM from /tmp/claude-<uid>/)
  cleanup-procs                       Kill runaway processes wasting CPU
                                      (e.g., stuck gst-plugin-scanner)
  draft-pr                            Create empty commit, push, and open draft PR
                                      (idempotent: skips if PR already exists)
  sync-bare | sync-bare-files | sync  Sync stale on-disk files from git HEAD
                                      (bare repos only -- overwrites AGENTS.md,
                                      CLAUDE.md, hooks, settings, plugin manifest,
                                      and this script. Removes stale hooks.)
  help                                Show this help message

Environment Files:
  - Automatically copies .env, .env.local, .env.test, etc. on create
  - Skips .env.example (should be in git)
  - Creates .backup files if destination already exists
  - Use 'copy-env' to refresh env files after main repo changes

Examples:
  worktree-manager.sh feature user-auth        # Creates feat-user-auth branch + spec dir
  worktree-manager.sh create feature-login
  worktree-manager.sh create feature-auth develop
  worktree-manager.sh switch feature-login
  worktree-manager.sh copy-env feature-login
  worktree-manager.sh copy-env                   # copies to current worktree
  worktree-manager.sh cleanup
  worktree-manager.sh list

EOF
}

# Parse global flags from arguments before dispatching
args=()
for arg in "$@"; do
  if [[ "$arg" == "--yes" ]]; then
    YES_FLAG=true
  elif [[ "$arg" == "--update-local-main" ]]; then
    UPDATE_LOCAL_MAIN=true
  elif [[ "$arg" == "--no-install" ]]; then
    SKIP_INSTALL=true
  else
    args+=("$arg")
  fi
done

# Guard for testability: only run main() when executed directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "${args[@]+"${args[@]}"}"
fi
