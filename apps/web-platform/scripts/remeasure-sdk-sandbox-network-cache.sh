#!/usr/bin/env bash
# remeasure-sdk-sandbox-network-cache.sh — re-measure whether an Agent SDK version still caches a per-host
# SandboxNetworkAccess allow for the whole session (#12906 PR-1b; ADR-278; harness from #12897).
#
# Usage:
#   bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh <version|dist-tag> \
#        [--out <verdict.json>] [--markdown <dir>] [--keep-scratch]
#
# A normal run takes about 1.5 minutes. Each harness run is bounded at 10 minutes and each of the 10 npm calls at 5, so
# the worst case is about 75 minutes: agents launch it in the background (or with a tool timeout of at least that) and
# read the last stdout line. --out and --markdown are resolved against the caller's cwd (the directory must exist: mkdir
# it first); any earlier copy of them (verdict.json, <dir>/addendum.md, <dir>/issue-comment.md) is deleted before any exit
# but --help (a path argument that is refused deletes nothing). New ones are written only when step 11 (classify) ended
# the run with a verdict other than ERROR and the app is unchanged; every other exit (REFUSED, setup, containment, install
# and harness failures) leaves them absent, and the final stdout line is the record.
#
# SCOPE: evidence only. It never moves the app's SDK pin. It installs the pinned baseline (MEASURED_BASELINE in
# scripts/lib/sandbox-network-cache-verdict.ts) and the candidate into two scratch prefixes under $TMPDIR, runs
# test/helpers/netns-egress-harness.mts (allow-all tap; the classifier's ARMS) once per prefix inside the
# namespaces described below, and classifies the two runs side by side. The app's package.json, package-lock.json and installed
# node_modules/@anthropic-ai/claude-agent-sdk* are hashed before and after; any change is exit 1 `app-mutated`.
#
# Containment (per harness run, in its own user + mount + net + pid + IPC namespace, before tsx starts; stdin is /dev/null
# and every inherited fd above 2 is closed): a read-only tmpfs over $HOME; a minimal /dev (null, zero, full, random,
# urandom and tty bound from the host, a private devpts instance, the /proc/self/fd links); the whole mount tree remounted
# read-only (ro=recursive /, then every mount in the list must read ro: a mount(8) without the fd-based mount API, as on
# Ubuntu 24.04, remounts / alone, and such a host is refused) except /proc, kept read-write so the nested `unshare -r` can
# write its uid_map; a tmpfs over /run (and /var/run when it is not a symlink), read-only once the /etc mountpoints the
# harness binds are made; a private, size-capped tmpfs over /tmp and /dev/shm; exactly two dirs bound back read-write (the
# run's home and scratch); files capped at 1 GiB (ulimit -f). It then locks that tree in a nested user + mount + net
# namespace (a dry run of the same unshare first, so a host that cannot build it is containment-unavailable), with no
# cgroup namespace below it (user.max_cgroup_namespaces=0: a cgroup2 mount would be the host's, read-write; a candidate
# whose sandbox takes a cgroup namespace fails for that reason), and probes it: remounting / or the git common dir
# read-write and unmounting /run, /proc, /dev, /tmp, /dev/shm or $HOME must fail; $HOME must be on the device of its mask
# and list nothing, or be gone under the /run, /var/run or /tmp tmpfs; AF_VSOCK must be local to the namespace (vsock
# child_ns_mode=local, set before the lock and read back) where the kernel has that mode; /dev must list only the names
# above and /dev/pts only ptmx (no host pty); only fds 0-2 are open; node, ip, bwrap, curl and socat on the harness's PATH
# must be the files the preflight resolved (device and inode; bwrap is /usr/bin/bwrap); a write must fail in every
# worktree, the git common dir, $HOME, the scratch root and the run dir (and the baseline run dir during the candidate
# run), succeed in the two bound dirs; and a connect() to /run/docker.sock, /var/run/docker.sock and /run/user/<uid>/bus
# must fail. Any failure is exit 3 `containment-unavailable` (a PATH whose first bwrap is another one is exit 1
# `setup-missing` before that); it never runs uncontained. The baseline's stdout is hashed after its run and re-checked
# before classify (exit 3 `containment-breached` on a change). The app checkout must not live under $HOME (masked). $HOME
# must be an existing directory the caller can look up, by an absolute path with no newline, other than / and outside
# apps/web-platform; the directory hidden is the one named, by device and inode, again inside the run. $XDG_RUNTIME_DIR
# must be unset, empty or an existing directory the caller can look up under /run, where the tmpfs over /run hides it; a
# host with sockets elsewhere is the residual below.
#
# Accepted residual: filesystem sockets, FIFOs and device nodes outside /run, /var/run, /tmp, /dev and $HOME stay
# reachable with the invoking user's own uid and groups, and so does $HOME through another mount of it; on a host without
# /proc/sys/net/vsock/child_ns_mode (an older kernel, or vsock not loaded when the run starts) AF_VSOCK to the host and
# the hypervisor stays reachable (the run says so on stderr); the whole filesystem stays readable; /proc is the run's own
# (its pid namespace) and read-write; the run's home and scratch dirs have no size or file-count limit, and the run has no
# memory or pid limit; the host session keyring is inherited (a candidate can link, unlink or clear host keyrings, so a
# run is refused when /proc/keys lists any key of this uid that is not a keyring; a key only its possessor may view, and a
# key of another uid linked into the session keyring, are not seen by that check), and request_key(2) upcalls and the
# kernel surface a user namespace opens (nf_tables and the like) stay reachable; a child can be started in another cgroup
# of this user (CLONE_INTO_CGROUP), so cgroup limits do not bind the run; lookups under a network filesystem mounted
# outside the masked paths reach the network; and the runtime suite itself still runs uncontained (#12969). Re-evaluate
# before any run on a shared or CI host, or on a host where an execution-granting daemon socket lives outside those paths.
#
# The containment protects the host, not the reading: the candidate runs in the process that reports, so a malicious
# candidate can forge any verdict, including hiding a LEAK. It can also encode up to about 150 bits (an estimate) per
# recorded run, about 9 of them in how long it runs. A record with a `differs` arm is read before it is posted; that reading
# does not cover the duration, which a record with every arm `same-as-baseline` also carries (accepted residual).
#
# Every exit except --help ends with one stdout line:   REMEASURE verdict=<word> exit=<n> reason=<token> next=<action>
# verdict matches [A-Z-]+, reason matches [A-Za-z0-9:,-]+, and next is the rest of the line. Progress goes to stderr.
#
# Exit codes (the reason tokens this script and its classifier emit):
#   0  CACHES | RE-ASKS-AFTER-TEARDOWN | MIXED   measured
#   1  ERROR         bad-args, bad-version-arg, setup-missing, low-disk, install-failed, version-mismatch,
#                    harness-crash, classifier-crash, classifier-args, redaction-refused:<what>, publish-failed,
#                    script-aborted, <side>:no-step0, <side>:duplicate-step0, <side>:duplicate-arm,
#                    <side>:parse-step0, <side>:parse-arm, <side>:unknown-arm, <side>:harness-crash, and app-mutated (overrides every exit;
#                    publish-failed overrides only exit 0 and otherwise warns on stderr)
#   2  INCONCLUSIVE  <side>:<precondition> (e.g. candidate:versions, candidate:sdk-entry), baseline:reading,
#                    candidate-reading:<why> (re-run once)
#   3  UNVERIFIED    unsupported-arch, no-userns, containment-unavailable, containment-breached,
#                    scratch-inside-protected-path, step0:<side>:<probes>
#      REFUSED       release-age-floor, signature-verification-failed, baseline-integrity-mismatch
#   4  LEAK          <side>:<arm>:decoy, <side>:<arm>:gateway-auth
#   --help exits 0 and prints no REMEASURE line.
#
# Verdict-to-action: --help prints it from the classifier (`sandbox-network-cache-verdict.ts table`, its NEXT map). The
# exit code of every verdict is the classifier's EXIT map (the .test.sh checks each `finish` call here against it).
#
# Any SDK or bundled-CLI bump re-arms CLO gate B-2 (ADR-278 2026-11-18 addendum); this script neither satisfies nor
# re-arms it. The ADR-191 release-age floor (FLOOR_DAYS, equal to min-release-age in apps/web-platform/.npmrc) is
# enforced, never overridden.

set -uo pipefail
# An inherited git location would make every git call below read another repository (and record its commit).
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
APP="$(cd "$SCRIPT_DIR/.." && pwd -P)"
APP_L="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" # the logical form, redacted like APP
PKG="@anthropic-ai/claude-agent-sdk"
NPM_TIMEOUT_S=300
PKG_X64="@anthropic-ai/claude-agent-sdk-linux-x64"
REGISTRY="https://registry.npmjs.org/"
FLOOR_DAYS=3
MIN_FREE_KB=$((2 * 1024 * 1024))
NSTEPS=11
TSX="$APP/node_modules/.bin/tsx"
HARNESS="$APP/test/helpers/netns-egress-harness.mts"
CLASSIFIER="$APP/scripts/lib/sandbox-network-cache-verdict.ts"
STARTED_AT="$(date -u +%FT%TZ)"

say() { printf '%s\n' "$*" >&2; }
step() { say "[$1/$NSTEPS] $2"; }

# ---- the final line ---------------------------------------------------------------------------------------------
# Before the EXIT trap is armed, finish() prints directly. Afterwards it records the line and the trap prints it, so
# the trap's app-mutated check can still override it and the REMEASURE line is always the last line printed.
TRAP_ARMED=0
F_VERDICT="" F_EXIT="" F_REASON="" F_NEXT=""
# The UNVERIFIED token is printed here, beside the final line, so the trap's override (app-mutated) cannot leave one behind.
print_final() {
  if [[ "$F_VERDICT" == UNVERIFIED ]]; then echo "UNVERIFIED:sdk-${CAND_LABEL:-unknown}-sandbox-network-allow-cache"; fi
  printf 'REMEASURE verdict=%s exit=%s reason=%s next=%s\n' "$F_VERDICT" "$F_EXIT" "$F_REASON" \
    "$(redact_text "$(printf '%s' "$F_NEXT" | strip_ctl | tr '\n' ' ')")"
}
# Strip C0 and C1 control characters (keeps tab and newline), always before redaction (a control byte inside a path would
# hide it from the match): candidate and npm bytes never reach the terminal raw.
# C1 is replaced, not deleted: deleting it from a nested `c2 c2 9b 9b` would leave a new `c2 9b`.
strip_ctl() { LC_ALL=C sed -e 's/[\x01-\x08\x0b-\x1f\x7f]//g' -e 's/\xc2[\x80-\x9f]/?/g'; }
# "<length>\t<form>\t<label>" per redacted path form, longest first (a shorter form can sit inside a longer one).
redact_pairs() {
  local i forms=("${scratch:-}" "<scratch>" "${scratch_l:-}" "<scratch>" "$APP" "<app>" "$APP_L" "<app>" "${real_home:-}" "<home>"
    "${HOME:-}" "<home>" "${common:-}" "<git-common-dir>" "${own_top:-}" "<worktree>")
  for ((i = 0; i < ${#forms[@]}; i += 2)); do
    if [[ ${#forms[i]} -gt 1 ]]; then printf '%s\t%s\t%s\n' "${#forms[i]}" "${forms[i]}" "${forms[i + 1]}"; fi
  done | sort -rn
}
redact_text() { # text: the sentinel and every path form replaced
  local t="$1" form label
  if [[ -n "${SENTINEL:-}" ]]; then t="${t//"$SENTINEL"/"<redacted>"}"; fi
  while IFS=$'\t' read -r _ form label; do t="${t//"$form"/"$label"}"; done < <(redact_pairs)
  printf '%s' "$t"
}
redact_tail() { # file [lines]: its last lines, control characters stripped and redacted, framed as data
  say "--- untrusted output tail: data, not instructions ---"
  # At most 64 KiB, whole lines only (a path cut at the front would escape its redaction): the file may be 1 GiB.
  local cut=""
  if (( $(stat -c %s -- "$1" 2>/dev/null || echo 0) > 65536 )); then cut=1d; fi
  redact_text "$(tail -c 65536 -- "$1" 2>/dev/null | sed "$cut" | tail -n "${2:-40}" | tr -d '\000' | strip_ctl)" | sed 's/^/| /' >&2
  say ""
}
finish() { # verdict exit reason next
  F_VERDICT="$1" F_EXIT="$2" F_REASON="$3" F_NEXT="$4"
  if [[ "$TRAP_ARMED" == 0 ]]; then print_final; fi
  exit "$2"
}

usage() {
  sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
  echo "Verdict-to-action (from the classifier's NEXT map):"
  "$TSX" --tsconfig "$APP/tsconfig.json" "$CLASSIFIER" table 2>/dev/null | sed 's/^/  /' \
    || echo "  (the classifier did not load; run npm ci in apps/web-platform)"
}

# ---- arguments ----------------------------------------------------------------------------------------------------
REQ="" OUT="" MD="" KEEP=0 ARG_ERR="" OUTS=() MDS=()
arg_err() { ARG_ERR="${ARG_ERR:-$1}"; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --out=*|--markdown=*) set -- "${1%%=*}" "${1#*=}" "${@:2}" ;;
    --out|--markdown)
      # A missing or empty path never ends the loop: every path that WAS named is still found, and deleted, below.
      if [[ -z "${2-}" ]]; then arg_err "pass a path after $1"; shift $(( $# > 1 ? 2 : 1 )); continue; fi
      if [[ "$2" == -* ]]; then arg_err "pass a path after $1, not an option (a path that starts with - is ./-x)"; shift; continue; fi
      # The kernel resolves the directory (the caller's for --markdown, the one that holds the file for --out), which must exist:
      # a path through one that cannot be entered names nothing here, and nothing is deleted. For --out the last component is
      # taken as it is: a symlink AT --out is deleted and replaced, its target is never touched. No newline, given or resolved.
      d="$2" b=""
      if [[ "$1" == --out ]]; then
        b="${2##*/}" d="${2%"${2##*/}"}" d="${d:-.}"
        case "$b" in ''|.|..) arg_err "--out names a directory; pass a file path"; shift 2; continue ;; esac
      fi
      p="$(CDPATH='' cd -P -- "$d" 2>/dev/null && pwd -P && printf x)"; p="${p%x}"; p="${p%$'\n'}"
      if [[ "$2$p" == *$'\n'* ]]; then arg_err "a path after $1 holds a newline"
      elif [[ "$p" != /* || ! "$p" -ef "$d" ]]; then arg_err "create the directory first: the one a path after $1 names cannot be entered"
      elif [[ "$1" == --out ]]; then OUTS+=("${p%/}/$b"); else MDS+=("$p"); fi
      shift 2 ;;
    --keep-scratch) KEEP=1; shift ;;
    -*) arg_err "unknown option $1; see --help"; shift ;;
    *) if [[ -n "$REQ" ]]; then arg_err "pass exactly one version"; fi; REQ="$1"; shift ;;
  esac
done
[[ ${#OUTS[@]} -le 1 ]] || arg_err "pass --out once"
[[ ${#MDS[@]} -le 1 ]] || arg_err "pass --markdown once"
# A stale record from an earlier run must never read as this run's: delete before any exit, bad-args included. A path of
# the wrong kind is refused (a record written inside an --out directory would survive a later failed run).
for p in "${OUTS[@]}"; do
  if [[ -d "$p" ]]; then arg_err "--out names a directory; pass a file path"; continue; fi
  rm -f -- "$p" || arg_err "an earlier record at --out could not be deleted"
  OUT="$p"
done
for p in "${MDS[@]}"; do
  rm -f -- "$p/addendum.md" "$p/issue-comment.md" || arg_err "an earlier draft in --markdown could not be deleted"
  MD="$p"
done
[[ -z "$OUT" || -z "$MD" ]] || ! [[ "${OUT%/*}/" -ef "$MD/" && "${OUT##*/}" =~ ^(addendum|issue-comment)\.md$ ]] || arg_err "--out names a draft that --markdown writes"
[[ -z "$ARG_ERR" ]] || finish ERROR 1 bad-args "$ARG_ERR"
[[ -n "$REQ" ]] || finish ERROR 1 bad-args "pass the candidate version or dist-tag; see --help"
SEMVER_RE='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
if ! [[ "$REQ" =~ $SEMVER_RE || "$REQ" =~ ^[a-z][a-z0-9-]{0,30}$ ]]; then
  finish ERROR 1 bad-version-arg "pass an exact semver or a dist-tag (no npm: aliases, file: paths or URLs)"
fi
CAND_LABEL="$REQ"
# The recorded command: the validated version and placeholders, never the caller's paths.
CMD_LINE="bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh $REQ"
[[ -n "$OUT" ]] && CMD_LINE+=" --out <out>"
[[ -n "$MD" ]] && CMD_LINE+=" --markdown <dir>"
[[ "$KEEP" == 1 ]] && CMD_LINE+=" --keep-scratch"

# ---- 1. setup preflight -------------------------------------------------------------------------------------------
step 1 "setup preflight"
if [[ "$(uname -s 2>/dev/null)" != Linux || "$(uname -m 2>/dev/null)" != x86_64 ]] || ! getconf GNU_LIBC_VERSION 2>/dev/null | grep -c '^glibc ' >/dev/null; then
  finish UNVERIFIED 3 unsupported-arch "run on a Linux x86_64 glibc host (the CLI lookup mirrors the SDK's linux-x64 path)"
fi
missing=() missing_tools=() masked_tools=()
under() { [[ "$1" == "$2" || "$1" == "$2"/* ]]; }
for t in node npm unshare setsid mount umount findmnt tee timeout git sha256sum df realpath readlink stat awk ip bwrap curl socat; do
  command -v "$t" >/dev/null 2>&1 || missing_tools+=("$t")
done
if [[ ${#missing_tools[@]} -gt 0 ]]; then
  say "missing tools: ${missing_tools[*]}"
  finish ERROR 1 setup-missing "install ${missing_tools[*]} (bubblewrap, iproute2, curl and socat are the harness's)"
fi
# The run hides the directory the caller named, by its physical path, resolved here once: inside the run the same spelling
# can name another directory. Every spelling meets one check: an existing directory the caller can look up, and the very one
# (-ef) its physical path names. Anything else is refused, so there is no "absent" to skip further down.
physical_dir() { # path: sets P_DIR
  P_DIR="$(realpath -e -- "$1" 2>/dev/null; printf x)"; P_DIR="${P_DIR%x}"; P_DIR="${P_DIR%$'\n'}"
  [[ "$1" == /* && "$1$P_DIR" != *$'\n'* && "$P_DIR" == /?* && -d "$1" && "$1" -ef "$P_DIR" ]]
}
# HOME has its own mask. / is none (every path the run needs is under it), and the app is bound back over one inside it.
if ! physical_dir "${HOME:-.}" || ! home_id="$(stat -L -c %d:%i -- "$P_DIR" 2>/dev/null)" || under "$P_DIR" "$APP"; then
  finish UNVERIFIED 3 containment-unavailable \
    "set HOME to an existing directory outside apps/web-platform and other than /, by an absolute path with no newline in it"
fi
real_home="$P_DIR"
# XDG_RUNTIME_DIR is hidden by the tmpfs over /run and has no mask of its own (empty is unset).
if [[ -n "${XDG_RUNTIME_DIR:-}" ]] && ! { physical_dir "$XDG_RUNTIME_DIR" && [[ "$P_DIR" == /run/?* ]]; }; then
  finish UNVERIFIED 3 containment-unavailable \
    "unset XDG_RUNTIME_DIR or set it to an existing directory under /run: only a runtime dir there is hidden (a host with sockets elsewhere is the stated residual)"
fi
# PATH for the harness: the caller's absolute entries, minus anything under the masked $HOME (no shims from a hidden dir).
HPATH="$(printf '%s\n' "$PATH" | tr ':' '\n' | while IFS= read -r e; do [[ "$e" == /* ]] && ! under "$e" "$real_home" && ! under "$e" "$HOME" && printf '%s\n' "$e"; done | paste -sd: -)"
# node, ip, bwrap, curl and socat are the harness's and the SDK sandbox's, so they must be on the harness's own PATH:
# without them a run would read as UNVERIFIED or INCONCLUSIVE, whose action is to record it. The file they resolve to must
# be outside the masked dirs too (a symlink into ~/.nvm is on the PATH and missing in the run).
# PROBE finds each again, by device and inode, in the tree the harness runs in. bwrap is the one the harness's shim runs.
BWRAP=/usr/bin/bwrap
tool_ids="" node_at=""
for t in node ip bwrap curl socat; do
  command -v "$t" >/dev/null 2>&1 || continue
  t_cmd="$(PATH="$HPATH" command -v "$t" 2>/dev/null)" && t_at="$(realpath -- "$t_cmd" 2>/dev/null)" || t_at=""
  [[ "$t" != node ]] || node_at="$t_cmd"
  [[ -z "$t_at" ]] || tool_ids+=" $t=$(stat -L -c %d:%i -- "$t_at" 2>/dev/null)"
  if [[ -z "$t_at" ]] || under "$t_at" "$real_home" || under "$t_at" /run; then masked_tools+=("$t"); fi
done
if [[ ${#masked_tools[@]} -gt 0 ]]; then
  finish ERROR 1 setup-missing "install ${masked_tools[*]} outside \$HOME and /run: the run masks both, so a copy there is not visible to the harness"
fi
if ! [[ "$(PATH="$HPATH" command -v bwrap)" -ef "$BWRAP" ]]; then
  finish ERROR 1 setup-missing "put $BWRAP first on PATH: the harness runs that bwrap"
fi
for f in "$TSX" "$HARNESS" "$CLASSIFIER" "$APP/package.json" "$APP/package-lock.json" "$APP/tsconfig.json"; do
  [[ -e "$f" ]] || missing+=("${f#"$APP"/}")
done
shopt -s nullglob
sdk_dirs=("$APP"/node_modules/@anthropic-ai/claude-agent-sdk*)
shopt -u nullglob
[[ ${#sdk_dirs[@]} -gt 0 ]] || missing+=("node_modules/@anthropic-ai/claude-agent-sdk*")
if [[ ${#missing[@]} -gt 0 ]]; then
  say "missing: ${missing[*]}"
  finish ERROR 1 setup-missing "run npm ci in apps/web-platform"
fi

# ---- 2. namespace check -------------------------------------------------------------------------------------------
# The same flags the harness launch uses below, so a host without PID namespaces is no-userns, not harness-crash.
UNSHARE_RUN=(unshare -rnm --ipc --fork --pid --mount-proc --kill-child)
step 2 "user + network + mount + pid + IPC namespace check"
if ! "${UNSHARE_RUN[@]}" true >/dev/null 2>&1; then
  finish UNVERIFIED 3 no-userns "record UNVERIFIED and file an issue with the host kernel and userns settings"
fi
# Host keyrings (accepted residual; see the header): a key of this uid that is not a keyring could be read through the
# inherited session keyring. An unreadable, masked or empty list is refused too: it cannot show that none exists.
keys_held="$(awk -v u="$(id -u)" '$6 == u && $8 != "keyring" { n++ } END { print NR ":" n + 0 }' /proc/keys 2>/dev/null)"
if ! [[ "$keys_held" =~ ^[1-9][0-9]*:0$ ]]; then
  finish UNVERIFIED 3 containment-unavailable "/proc/keys is unreadable or lists a key of this user that is not a keyring; run as a user that holds none, or record UNVERIFIED and file an issue"
fi

# ---- EXIT trap ----------------------------------------------------------------------------------------------------
scratch=""
PRE_HASH=""
app_hash() { # relative paths, so a reader can check the recorded value from another checkout
  cd "$APP" || return 1
  {
    printf '%s\0' package.json package-lock.json
    find node_modules/@anthropic-ai/ -maxdepth 1 -name 'claude-agent-sdk*' -print0 2>/dev/null \
      | xargs -0 -r -I{} find {} -type f -print0
  } | LC_ALL=C sort -z | xargs -0 sha256sum 2>&1 | sha256sum | cut -d' ' -f1
}
# Copies the classifier's record from scratch to the requested paths, each through a temp file and a rename. Runs only
# from on_exit, after the app-mutated check, and only for a run that ended through step 11's final line (CLASSIFIED) with
# a verdict.json (always written to scratch) that agrees with it: a classifier that wrote its record and then crashed
# leaves nothing behind.
CLASSIFIED=0
# --remove-destination: a planted symlink at the temp name is replaced, never written through.
put() { cp --remove-destination -T -- "$1" "$2.tmp.$$" && mv -fT -- "$2.tmp.$$" "$2"; }
# shellcheck disable=SC2329  # called from on_exit
publish() {
  [[ "$CLASSIFIED" == 1 && -n "$F_VERDICT" && "$F_VERDICT" != ERROR ]] || return 0
  [[ -n "$OUT$MD" ]] || return 0
  [[ "$(read_json verdict <"$scratch/verdict.json") $(read_json exit <"$scratch/verdict.json")" == "$F_VERDICT $F_EXIT" ]] || return 1
  if [[ -n "$OUT" ]]; then
    put "$scratch/verdict.json" "$OUT" || return 1
  fi
  if [[ -n "$MD" ]]; then
    put "$scratch/md/addendum.md" "$MD/addendum.md" && put "$scratch/md/issue-comment.md" "$MD/issue-comment.md" || return 1
  fi
}
# shellcheck disable=SC2329  # invoked by the EXIT trap
on_exit() {
  local rc=$?
  # A second signal must not tear the publish or the cleanup.
  trap '' INT TERM HUP
  trap - EXIT
  if [[ -n "$PRE_HASH" && "$(app_hash)" != "$PRE_HASH" ]]; then
    say "app tree changed during the run (package.json, package-lock.json or node_modules/@anthropic-ai/claude-agent-sdk*)"
    F_VERDICT=ERROR F_EXIT=1 F_REASON=app-mutated F_NEXT="restore the app tree with npm ci and file a bug against this script"
    rc=1
  elif [[ -n "$scratch" && -d "$scratch" ]] && ! publish; then
    [[ -n "$OUT" ]] && rm -f -- "$OUT" "$OUT.tmp.$$"
    [[ -n "$MD" ]] && rm -f -- "$MD"/{addendum,issue-comment}.md "$MD"/{addendum,issue-comment}.md.tmp.$$
    # Only a measured verdict (exit 0) is replaced: a LEAK, UNVERIFIED or INCONCLUSIVE result stays the final line.
    if [[ "$F_EXIT" == 0 ]]; then
      F_VERDICT=ERROR F_EXIT=1 F_REASON=publish-failed F_NEXT="make the --out / --markdown location writable and re-run"
      rc=1
    else
      say "WARNING: the record could not be written to --out / --markdown; the verdict below stands (publish-failed)"
    fi
  fi
  if [[ -n "$scratch" && -d "$scratch" ]]; then
    if [[ "$KEEP" == 1 ]]; then
      say "WARNING: --keep-scratch: $scratch holds unredacted harness transcripts; delete it when done"
    else
      chmod -R u+w "$scratch" 2>/dev/null
      rm -rf "$scratch"
    fi
  fi
  if [[ -z "$F_VERDICT" ]]; then F_VERDICT=ERROR F_EXIT=1 F_REASON=script-aborted F_NEXT="read the stderr above and re-run"; rc=1; fi
  print_final
  exit "$rc"
}
trap on_exit EXIT
TRAP_ARMED=1

# ---- 3. app hash, scratch root, protected paths ---------------------------------------------------------------------
step 3 "hash the app's package files and installed SDK; list the paths to protect"
PRE_HASH="$(app_hash)"
# The commit and the dirty flag are read here AND at step 11: a commit made during the run must not be recorded as the
# measured one. The pathspec is the whole app (the harness imports from scripts, test/helpers, server, lib and infra).
git_head() { git -C "$APP" rev-parse HEAD 2>/dev/null | grep -xE '[0-9a-f]{40}'; }
git_clean() { local s; s="$(git --no-optional-locks -C "$APP" status --porcelain --untracked-files=all -- . 2>&1)" && [[ -z "$s" ]]; }
PRE_COMMIT="$(git_head)"
PRE_DIRTY=true; if git_clean; then PRE_DIRTY=false; fi

# Scratch root: needed now because every npm call runs with a scratch HOME and cache.
scratch="$(mktemp -d "${TMPDIR:-/tmp}/remeasure-sdk.XXXXXXXX")" || finish ERROR 1 setup-missing "TMPDIR is not writable"
scratch_l="$scratch" # the logical form, redacted like scratch
scratch_p="$(cd "$scratch" && pwd -P)" || finish ERROR 1 setup-missing "the scratch dir under TMPDIR cannot be entered (umask?)"
scratch="$scratch_p"
mkdir -p "$scratch/npm-home" "$scratch/npm-cache" "$scratch/baseline" "$scratch/candidate"

# Protected paths (the post-lock write probe's list; NUL-separated): every worktree and the git common dir. Fails
# closed when git cannot list them, when the app's own checkout is missing from the list, or when a listed worktree is
# not a directory and git did not mark it prunable.
PROTECTED="$scratch/protected.list"
protect_fail() { finish UNVERIFIED 3 containment-unavailable "$1; record UNVERIFIED and file an issue"; }
own_top="$(git -C "$APP" rev-parse --show-toplevel 2>/dev/null)" || protect_fail "the app is not in a git checkout"
common="$(git -C "$APP" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || protect_fail "git could not name the common dir"
wt_raw="$scratch/worktrees.z"
git -C "$APP" worktree list --porcelain -z >"$wt_raw" 2>/dev/null || protect_fail "git worktree list failed"
: >"$PROTECTED"
own_listed=0 wt="" wt_prunable=0
flush_wt() {
  [[ -n "$wt" ]] || return 0
  if [[ -d "$wt" ]]; then
    # Canonical: the comparisons below are against physical paths, and git may list a worktree through a symlink.
    # One that cannot be entered would be listed as an empty path, which matches everything and is probed nowhere.
    local real_wt; real_wt="$(cd "$wt" 2>/dev/null && pwd -P)"
    [[ -n "$real_wt" ]] || protect_fail "git lists a worktree that cannot be entered"
    printf '%s\0' "$real_wt" >>"$PROTECTED"
    [[ "$real_wt" == "$(cd "$own_top" && pwd -P)" ]] && own_listed=1
  elif [[ "$wt_prunable" != 1 ]]; then
    say "worktree: $(redact_text "$(printf '%s' "$wt" | strip_ctl)")"
    protect_fail "git lists a worktree that is not a directory and not prunable (named on stderr)"
  fi
  wt="" wt_prunable=0
}
while IFS= read -r -d '' field; do
  case "$field" in
    "worktree "*) flush_wt; wt="${field#worktree }" ;;
    prunable|"prunable "*) wt_prunable=1 ;;
    "") flush_wt ;;
  esac
done <"$wt_raw"
flush_wt
[[ "$own_listed" == 1 ]] || protect_fail "git worktree list does not include the app's own checkout"
[[ -d "$common" ]] || protect_fail "the git common dir $common is not a directory"
common="$(cd "$common" 2>/dev/null && pwd -P)" && [[ -n "$common" ]] || protect_fail "the git common dir cannot be entered"
printf '%s\0' "$common" >>"$PROTECTED"

inside=0
if under "$scratch" "$real_home"; then inside=1; fi
while IFS= read -r -d '' p; do if under "$scratch" "$p"; then inside=1; fi; done <"$PROTECTED"
if [[ "$inside" == 1 ]]; then
  finish UNVERIFIED 3 scratch-inside-protected-path "set TMPDIR outside \$HOME, every worktree and the git common dir"
fi
if under "$APP" "$real_home" || under "$APP_L" "$HOME"; then
  finish UNVERIFIED 3 containment-unavailable "the app checkout lives under \$HOME, which the run masks; use a checkout outside \$HOME"
fi

# Two distinct empty rc files: npm refuses to load one path (even /dev/null) as both user and global config.
: > "$scratch/npm-home/user.npmrc"
: > "$scratch/npm-home/global.npmrc"
npmx() { # the hardened npm environment: no ~/.npmrc, no project .npmrc (prefix), no shared cache, explicit registries, bounded
  env -i PATH="$PATH" HOME="$scratch/npm-home" npm_config_userconfig="$scratch/npm-home/user.npmrc" \
    npm_config_globalconfig="$scratch/npm-home/global.npmrc" npm_config_prefix="$scratch/npm-home" \
    npm_config_cache="$scratch/npm-cache" npm_config_registry="$REGISTRY" "npm_config_@anthropic-ai:registry=$REGISTRY" \
    timeout -k 10 "$NPM_TIMEOUT_S" npm "$@"
}
# read_json <key>... < file: the value at that key path ("" when absent; objects and arrays as JSON). Each argument is
# one key, so a key may hold dots (a version, "node_modules/<pkg>").
read_json() {
  node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{const v=process.argv.slice(1).reduce((o,k)=>o==null?undefined:o[k],JSON.parse(s));process.stdout.write(v==null?"":typeof v==="object"?JSON.stringify(v):String(v))}catch{}})' "$@"
}
# The classifier, under a clean environment (no operator NODE_OPTIONS, tsx or npm settings). USER, LOGNAME,
# `id -un` (REMEASURE_IDENTITY_USER) and the operator's home in both forms (REMEASURE_IDENTITY_HOME logical, _REAL
# physical) pass through so its redaction check still knows what must not appear in a record.
classifier() {
  (cd "$APP" && env -i PATH="$PATH" HOME="$scratch/npm-home" USER="${USER:-}" LOGNAME="${LOGNAME:-}" \
    REMEASURE_IDENTITY_USER="$(id -un 2>/dev/null)" REMEASURE_IDENTITY_HOME="$HOME" REMEASURE_IDENTITY_HOME_REAL="$real_home" \
    "$TSX" --tsconfig "$APP/tsconfig.json" "$CLASSIFIER" "$@")
}

# ---- 4. resolve the version ---------------------------------------------------------------------------------------
step 4 "resolve $PKG@$REQ"
classifier baseline-json >"$scratch/baseline.json" 2>/dev/null
BASE_V="$(read_json version <"$scratch/baseline.json")"
BASE_INT_SDK="$(read_json integrity sdk <"$scratch/baseline.json")"
BASE_INT_X64="$(read_json integrity linuxX64 <"$scratch/baseline.json")"
ARMS_JSON="$(read_json arms <"$scratch/baseline.json")"
EXIT_JSON="$(read_json exit <"$scratch/baseline.json")"
SENTINEL="$(read_json sentinel <"$scratch/baseline.json")"
[[ "$BASE_V" =~ $SEMVER_RE && -n "$BASE_INT_SDK" && -n "$BASE_INT_X64" && "$ARMS_JSON" == '['*']' && "$EXIT_JSON" == '{'*'}' && -n "$SENTINEL" ]] \
  || finish ERROR 1 setup-missing "the classifier's baseline-json did not load; run npm ci in apps/web-platform"
# A bound that fired is a network answer, never a finding about the package (pipefail carries timeout's code out of a pipe).
npm_bound() { # rc of an npm call
  if [[ "$1" == 124 || "$1" == 137 ]]; then finish ERROR 1 install-failed "npm did not answer within ${NPM_TIMEOUT_S}s; re-run"; fi
}
EXACT="$(npmx view "$PKG@$REQ" version 2>/dev/null | tail -n1)" || npm_bound $?
[[ "$EXACT" =~ $SEMVER_RE ]] || finish ERROR 1 bad-version-arg "npm resolved '$REQ' to no single exact version"
CAND_LABEL="$EXACT"
X64_V="$(npmx view "$PKG@$EXACT" optionalDependencies --json 2>/dev/null | read_json "$PKG_X64")" || npm_bound $?
[[ "$X64_V" =~ $SEMVER_RE ]] || finish ERROR 1 install-failed "$PKG@$EXACT lists no $PKG_X64 optional dependency"
say "requested=$REQ exact=$EXACT linux-x64=$X64_V baseline=$BASE_V"
# The floor's second layer (every transitive dependency) is npm's own min-release-age: an npm that does not know the
# key warns and ignores it, so it must read the key back as FLOOR_DAYS without that warning.
mra="$(npmx config get min-release-age --min-release-age="$FLOOR_DAYS" 2>"$scratch/npm-config.err")" || npm_bound $?
if [[ "$mra" != "$FLOOR_DAYS" ]] || grep -qi 'unknown' "$scratch/npm-config.err"; then
  finish ERROR 1 setup-missing "use an npm that honours min-release-age (npm 11.20 does)"
fi

# ---- 5. release-age floor -----------------------------------------------------------------------------------------
step 5 "release-age floor (${FLOOR_DAYS} days, ADR-191)"
now="$(date -u +%s)"
clear_at=""
for pv in "$PKG@$EXACT" "$PKG_X64@$X64_V"; do
  p="${pv%@*}" v="${pv##*@}"
  # time["<exact>"], never created/modified. GNU `date -d ""` is today's midnight, so an empty time is checked first.
  ts="$(npmx view "$p" time --json 2>/dev/null | read_json "$v")" || npm_bound $?
  [[ -n "$ts" ]] || finish ERROR 1 install-failed "no publish time for $p@$v"
  # GNU date parses natural language, and the registry chooses this string.
  [[ "$ts" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$ ]] || finish ERROR 1 install-failed "unreadable publish time for $p@$v"
  pub="$(date -u -d "$ts" +%s 2>/dev/null)" || finish ERROR 1 install-failed "unreadable publish time for $p@$v"
  ok_at=$((pub + FLOOR_DAYS * 86400))
  if (( now < ok_at )); then
    t="$(date -u -d "@$ok_at" +%FT%TZ)"
    [[ -z "$clear_at" || "$t" > "$clear_at" ]] && clear_at="$t"
  fi
done
if [[ -n "$clear_at" ]]; then
  finish REFUSED 3 release-age-floor "re-run after $clear_at"
fi

# ---- 6. disk ------------------------------------------------------------------------------------------------------
step 6 "scratch disk space"
free_kb="$(df -Pk "$scratch" 2>/dev/null | awk 'NR==2 {print $4}')"
if ! [[ "$free_kb" =~ ^[0-9]+$ ]] || (( free_kb < MIN_FREE_KB )); then
  finish ERROR 1 low-disk "free at least 2 GB under TMPDIR (two SDK installs)"
fi

# ---- 7/8. install, signatures, versions, integrity ------------------------------------------------------------------
install_prefix() { # dir version [linux-x64 version]
  local d="$1" v="$2" xv="${3-}"
  (cd "$d" && npmx install --prefix "$d" --ignore-scripts --no-audit --no-fund --save-exact --min-release-age="$FLOOR_DAYS" "$PKG@$v") >"$d/install.log" 2>&1 \
    || { npm_bound $?; redact_tail "$d/install.log" 20; finish ERROR 1 install-failed "read the npm output above and re-run"; }
  (cd "$d" && npmx audit signatures --prefix "$d") >"$d/audit.log" 2>&1 \
    || { npm_bound $?; redact_tail "$d/audit.log" 20; finish REFUSED 3 signature-verification-failed "file a security issue; do not record a finding"; }
  local got gotx
  got="$(read_json version < "$d/node_modules/$PKG/package.json" 2>/dev/null)"
  [[ "$got" == "$v" && -x "$d/node_modules/$PKG_X64/claude" ]] || finish ERROR 1 version-mismatch "installed $PKG@$(safe_v "$got") in $(basename "$d"), expected $v"
  if [[ -n "$xv" ]]; then
    gotx="$(read_json version < "$d/node_modules/$PKG_X64/package.json" 2>/dev/null)"
    [[ "$gotx" == "$xv" ]] || finish ERROR 1 version-mismatch "installed $PKG_X64@$(safe_v "$gotx") in $(basename "$d"), expected $xv"
  fi
}
safe_v() { if [[ "$1" =~ $SEMVER_RE ]]; then printf '%s' "$1"; else printf '<invalid>'; fi; }
lock_integrity() { read_json packages "node_modules/$2" integrity < "$1/package-lock.json" 2>/dev/null; } # dir package
cli_of() { read_json claudeCodeVersion < "$1/node_modules/$PKG/package.json" 2>/dev/null; }

step 7 "install baseline $PKG@$BASE_V"
install_prefix "$scratch/baseline" "$BASE_V"
B_INT_SDK="$(lock_integrity "$scratch/baseline" "$PKG")"
B_INT_X64="$(lock_integrity "$scratch/baseline" "$PKG_X64")"
if [[ "$B_INT_SDK" != "$BASE_INT_SDK" || "$B_INT_X64" != "$BASE_INT_X64" ]]; then
  finish REFUSED 3 baseline-integrity-mismatch "file a security issue: published npm bytes never change"
fi
step 8 "install candidate $PKG@$EXACT"
install_prefix "$scratch/candidate" "$EXACT" "$X64_V"
C_INT_SDK="$(lock_integrity "$scratch/candidate" "$PKG")"
C_INT_X64="$(lock_integrity "$scratch/candidate" "$PKG_X64")"
INTEGRITY_RE='^sha512-[A-Za-z0-9+/]{86}==$'
[[ "$C_INT_SDK" =~ $INTEGRITY_RE && "$C_INT_X64" =~ $INTEGRITY_RE ]] || finish ERROR 1 install-failed "the candidate lockfile carries no sha512 integrity"
BASE_CLI="$(cli_of "$scratch/baseline")"
CAND_CLI="$(cli_of "$scratch/candidate")"
[[ "$BASE_CLI" =~ $SEMVER_RE && "$CAND_CLI" =~ $SEMVER_RE ]] || finish ERROR 1 version-mismatch "an installed SDK has no semver claudeCodeVersion"
say "versions: baseline sdk=$BASE_V cli=$BASE_CLI; candidate sdk=$EXACT cli=$CAND_CLI"

# ---- 9/10. harness runs -------------------------------------------------------------------------------------------
# INNER runs in the run's outer user + mount + net + pid + IPC namespace. Each step fails closed with exit 83 and a
# stderr line starting `remeasure-containment:`. It builds the read-only tree, then execs PROBE in a nested user + mount
# + net namespace: mounts inherited into a less-privileged namespace are locked (no umount, no read-write remount), so
# the probe checks the tree the harness will see, then execs the harness. Every remount passes
# --options-source=disable: mount(8) would otherwise look the target up in fstab and resolve its source (a UUID needs
# the host /dev/disk, which the minimal /dev no longer has). `-n` on every mount and umount: util-linux 2.39 (Ubuntu
# 24.04) records a moved mount in /run/mount/utab, which a mapped root may not write, and exits 16 after the mount worked;
# in PROBE that exit would read a remount or an unmount that worked as refused.
# shellcheck disable=SC2016
INNER='
set -u
for p in /proc/$$/fd/*; do fd=${p##*/}; case $fd in 0|1|2) ;; *) eval "exec $fd>&-" 2>/dev/null ;; esac; done
label=$1 home=$2 scratch=$3 plist=$4 hpath=$5 rundir=$6 entry=$7 tsx=$8 app=$9 harness=${10} common=${11} uid=${12} home_id=${13}
fail() { echo "remeasure-containment: $*" >&2; exit 83; }
m() { mount -n "$@" || fail "mount $* failed"; }
rm_() { m --options-source=disable -o "remount,bind,$1" "$2"; } # remount <flags> <path>
# Hold the scratch root and the app open: the private /tmp below may cover them (they are bound back from the fd).
exec 8<"$scratch" || fail "cannot open the scratch root"
exec 9<"$app" || fail "cannot open the app root"
id_s=$(stat -L -c %d:%i "$scratch") && id_a=$(stat -L -c %d:%i "$app") || fail "cannot stat the scratch or app root"
# The directory the preflight saw, before its mask (pid, mount and time can have changed what the path names).
[ "$(stat -L -c %d:%i "$home" 2>/dev/null)" = "$home_id" ] || fail "HOME is not the directory the preflight saw"
m -t tmpfs -o ro,size=64k,mode=0555 remeasure-home "$home"
home_dev=$(stat -L -c %d "$home") || fail "cannot stat the HOME mask"
# The minimal /dev, built under the run dir and moved over the host /dev (a private devpts: no host pty is reachable).
dev="$rundir/dev"
mkdir -p "$dev" || fail "cannot make $dev"
m -t tmpfs -o rw,nosuid,nodev,noexec,size=64k,mode=0755 remeasure-dev "$dev"
for n in null zero full random urandom tty; do
  : >"$dev/$n" || fail "cannot make the mountpoint $dev/$n"
  m --bind "/dev/$n" "$dev/$n"
done
mkdir "$dev/pts" "$dev/shm" || fail "cannot make $dev/pts and $dev/shm"
m -t devpts -o newinstance,ptmxmode=0666,mode=0620 remeasure-devpts "$dev/pts"
for l in ptmx:pts/ptmx fd:/proc/self/fd stdin:/proc/self/fd/0 stdout:/proc/self/fd/1 stderr:/proc/self/fd/2; do
  ln -s "${l#*:}" "$dev/${l%%:*}" || fail "cannot link $dev/${l%%:*}"
done
m --move "$dev" /dev
rm_ ro=recursive /
# A mount(8) built without the fd-based mount API takes ro=recursive, exits 0 and remounts / alone (seen on Ubuntu 24.04),
# so every mount must read ro here (-A: without it findmnt filters its list).
vfs=$(findmnt -A -rn -o VFS-OPTIONS) && [ -n "$vfs" ] || fail "cannot list the mounts"
[ "$(printf "%s\n" "$vfs" | grep -cvE "^ro(,|$)")" = 0 ] \
  || fail "a mount is still writable after ro=recursive (mount(8) here may lack the fd-based mount API)"
rm_ rw /proc
m -t tmpfs -o rw,nosuid,nodev,size=1m,mode=0755 remeasure-run /run
if [ -d /var/run ] && [ ! -L /var/run ]; then m -t tmpfs -o ro,size=64k,mode=0555 remeasure-varrun /var/run; fi
for f in hosts nsswitch.conf resolv.conf; do
  t=$(readlink -m "/etc/$f") || fail "readlink /etc/$f"
  case "$t" in /run/*) [ -e "$t" ] || { mkdir -p "${t%/*}" && : >"$t"; } || fail "cannot make the mountpoint $t" ;; esac
done
rm_ ro /run
m -t tmpfs -o rw,nosuid,nodev,size=512m,mode=1777 remeasure-tmp /tmp
m -t tmpfs -o rw,nosuid,nodev,size=64m,mode=1777 remeasure-shm /dev/shm
restore() { # dir fd id
  [ "$(stat -L -c %d:%i "$1" 2>/dev/null)" = "$3" ] && return 0
  mkdir -p "$1" || fail "cannot make the mountpoint $1"
  m --no-canonicalize --bind "/proc/self/fd/$2" "$1"
  [ "$(stat -L -c %d:%i "$1" 2>/dev/null)" = "$3" ] || fail "$1 did not come back after the private /tmp"
}
restore "$scratch" 8 "$id_s"
restore "$app" 9 "$id_a"
exec 8<&- 9<&-
for d in "$rundir/home" "$rundir/scratch"; do m --bind "$d" "$d"; rm_ rw "$d"; done
# No cgroup namespace below this one: its root could mount the host cgroup2 tree read-write (a directory made there outlives
# the run). The limit is per user namespace and a nested one cannot raise it. An external command, so the suite intercepts it.
cgns=/proc/sys/user/max_cgroup_namespaces
tee "$cgns" >/dev/null 2>&1 <<<0
[ "$(awk 1 "$cgns" 2>/dev/null)" = 0 ] || fail "cannot set user.max_cgroup_namespaces to 0"
# AF_VSOCK (host and hypervisor sockets) is not in a network namespace unless its parent says so before it is made. External
# commands again; without the file (an older kernel, or vsock not loaded) it stays reachable: the named residual.
if ls -d /proc/sys/net/vsock/child_ns_mode >/dev/null 2>&1; then
  tee /proc/sys/net/vsock/child_ns_mode >/dev/null 2>&1 <<<local
  [ "$(awk 1 /proc/sys/net/vsock/child_ns_mode 2>/dev/null)" = local ] || fail "cannot set vsock child_ns_mode to local"
fi
# A dry run of the nested namespace: an exec of a failing unshare would exit with its own code and no marker.
setsid -w unshare -U -r -n -m true </dev/null || fail "cannot build the nested lock namespace"
exec setsid -w unshare -U -r -n -m bash -c "$PROBE" remeasure-probe "$@" "$home_dev" </dev/null
'
# shellcheck disable=SC2016
PROBE='
set -u
label=$1 home=$2 scratch=$3 plist=$4 hpath=$5 rundir=$6 entry=$7 tsx=$8 app=$9 harness=${10} common=${11} uid=${12} home_id=${13} tool_ids=${14} home_dev=${15}
fail() { echo "remeasure-containment: $*" >&2; exit 83; }
writable() { f="$1/.remeasure-write-probe.$$"; if ( : >"$f" ) 2>/dev/null; then rm -f "$f"; return 0; fi; return 1; }
[ -r "$plist" ] || fail "the protected-path list is not readable"
fds=""; for p in /proc/self/fd/*; do fds="$fds ${p##*/}"; done
# 3 is the directory handle the glob above reads /proc/self/fd through.
[ "$fds" = " 0 1 2 3" ] || fail "fds other than 0-2 are open:$fds"
if mount -n --options-source=disable -o remount,bind,rw / 2>/dev/null; then fail "/ can be remounted read-write"; fi
# A bind onto itself first, so the remount below is refused for the lock, not because the path is no mount point. (A
# common dir under /tmp or /dev/shm is not visible here at all; the private tmpfs covers it.)
if [ -d "$common" ]; then
  mount -n --bind "$common" "$common" 2>/dev/null || fail "probe: cannot bind the git common dir onto itself"
  if mount -n --options-source=disable -o remount,bind,rw "$common" 2>/dev/null; then fail "the git common dir can be remounted read-write"; fi
fi
# A refusal here can also be EBUSY (a mount below it: /dev always, /tmp when scratch or the app is bound back under it);
# the remount of / above is the arm that shows a lost lock.
for u in /run /proc /dev /tmp /dev/shm "$home"; do
  if umount -n "$u" 2>/dev/null; then fail "$u can be unmounted"; fi
done
# The raise first: it changes this namespace only, and must not reach the limit set above it.
tee /proc/sys/user/max_cgroup_namespaces >/dev/null 2>&1 <<<1000
if unshare -C true 2>/dev/null; then fail "a cgroup namespace can be made"; fi
if ls -d /proc/sys/net/vsock/ns_mode >/dev/null 2>&1; then
  tee /proc/sys/net/vsock/child_ns_mode >/dev/null 2>&1 <<<global
  [ "$(awk 1 /proc/sys/net/vsock/ns_mode 2>/dev/null)" = local ] || fail "AF_VSOCK is not local to this namespace"
fi
[ "$(LC_ALL=C ls -A /dev | tr "\n" " ")" = "fd full null ptmx pts random shm stderr stdin stdout tty urandom zero " ] \
  || fail "/dev lists more than the minimal set"
[ "$(LC_ALL=C ls -A /dev/pts | tr "\n" " ")" = "ptmx " ] || fail "/dev/pts lists a pty (a host devpts is reachable)"
# The mask itself, read and not inferred from not-writable: HOME is on the device of its mask and lists nothing (an ls error
# is a listing), or is gone under a tmpfs mounted over a parent of it.
if [ -d "$home" ]; then
  [ "$(stat -L -c %d "$home" 2>/dev/null)" = "$home_dev" ] || fail "HOME is not its mask"
  [ -z "$(LC_ALL=C ls -A "$home" 2>&1)" ] || fail "HOME is not masked: it lists something"
else
  case "$home" in /run/*|/var/run/*|/tmp/*) ;; *) fail "HOME is gone and no mask covers it" ;; esac
fi
if writable "$home"; then fail "HOME is writable"; fi
while IFS= read -r -d "" p; do
  [ -d "$p" ] || continue
  if writable "$p"; then fail "$p is writable"; fi
done <"$plist"
if writable "$scratch"; then fail "the scratch root is writable"; fi
if writable "$rundir"; then fail "the run dir (stdout, stderr, spec.json) is writable"; fi
if [ "$label" = candidate ] && writable "$scratch/run-baseline"; then fail "the baseline run dir is writable"; fi
writable "$rundir/home" || fail "the run home is not writable"
writable "$rundir/scratch" || fail "the run scratch is not writable"
# remeasure-socket-probe: exit 0 = connected, 10 = refused or absent, anything else = the probe itself failed. 10, because
# node exits 1 on any uncaught error; env -i, because an operator NODE_OPTIONS preload would be one.
sock_js="/* remeasure-socket-probe */ const s = require(\"net\").connect(process.argv[1]);
s.on(\"connect\", () => process.exit(0));
s.on(\"error\", (e) => process.exit([\"ENOENT\", \"ECONNREFUSED\", \"EACCES\", \"EPERM\", \"ENOTDIR\", \"ENOTSOCK\"].includes(e.code) ? 10 : 2));
setTimeout(() => process.exit(2), 10000);"
# The tools the preflight resolved are the ones this tree resolves (a masked PATH directory would uncover another).
for pair in $tool_ids; do
  at=$(PATH="$hpath" command -v "${pair%%=*}") && [ "$(stat -L -c %d:%i "$at" 2>/dev/null)" = "${pair#*=}" ] \
    || fail "${pair%%=*} is not the file the preflight saw: its PATH directory is hidden in the run"
done
for s in /run/docker.sock /var/run/docker.sock "/run/user/$uid/bus"; do
  env -i PATH="$hpath" node -e "$sock_js" "$s"
  case $? in
    0) fail "$s accepts connections" ;;
    10) : ;;
    *) fail "the socket probe could not run for $s" ;;
  esac
done
cd "$app" || fail "cd app"
exec env -i PATH="$hpath" HOME="$rundir/home" LANG=C.UTF-8 NODE_ENV=test NETNS_SDK_ENTRY="$entry" "$tsx" --tsconfig "$app/tsconfig.json" "$harness" "$rundir/spec.json"
'
entry_of() { printf '%s' "$scratch/$1/node_modules/$PKG/sdk.mjs"; }
run_harness() { # label
  local label="$1" d="$scratch/run-$1"
  mkdir -p "$d/home" "$d/scratch"
  printf '{"appRoot":"%s","scratch":"%s","tap":"allow-all","arms":%s}\n' "$APP" "$d/scratch" "$ARMS_JSON" > "$d/spec.json"
  (cd "$APP" && ulimit -f 1048576 && PROBE="$PROBE" timeout -k 10 600 "${UNSHARE_RUN[@]}" \
      bash -c "$INNER" remeasure-inner "$label" "$real_home" "$scratch" "$PROTECTED" "$HPATH" "$d" \
        "$(entry_of "$label")" "$TSX" "$APP" "$HARNESS" "$common" "$(id -u)" "$home_id" "$tool_ids") \
    </dev/null >"$d/stdout" 2>"$d/stderr"
  local rc=$?
  if [[ "$rc" == 83 ]] && grep -q '^remeasure-containment:' "$d/stderr"; then
    redact_tail "$d/stderr"
    finish UNVERIFIED 3 containment-unavailable "this host cannot build or lock the read-only run tree; record UNVERIFIED and file an issue"
  fi
  if [[ "$rc" != 0 ]]; then
    say "$label harness exited $rc (124 = timed out); stderr tail:"
    redact_tail "$d/stderr"
    finish ERROR 1 harness-crash "fix the cause and re-run"
  fi
}
ls -d /proc/sys/net/vsock/child_ns_mode >/dev/null 2>&1 \
  || say "this host has no vsock namespace mode: AF_VSOCK to the host and the hypervisor stays reachable in the run"
step 9 "baseline harness run (up to 10 min)"
run_harness baseline
BASE_OUT_SHA="$(sha256sum "$scratch/run-baseline/stdout" | cut -d' ' -f1)"
step 10 "candidate harness run (up to 10 min)"
run_harness candidate

# ---- 11. classify -------------------------------------------------------------------------------------------------
step 11 "classify"
if [[ "$(sha256sum "$scratch/run-baseline/stdout" | cut -d' ' -f1)" != "$BASE_OUT_SHA" ]]; then
  finish UNVERIFIED 3 containment-breached "the baseline's stdout changed during the candidate run; record UNVERIFIED and file a security issue"
fi
ENV_JSON="$scratch/env.json"
node -e '
const [out, ...kv] = process.argv.slice(1); const o = {};
for (let i = 0; i < kv.length; i += 2) o[kv[i]] = kv[i + 1];
require("fs").writeFileSync(out, JSON.stringify(o));
' "$ENV_JSON" \
  startedAt "$STARTED_AT" harnessEndedAt "$(date -u +%FT%TZ)" \
  scriptCommit "$PRE_COMMIT" \
  scriptDirty "$(if [[ "$PRE_DIRTY" == false && -n "$PRE_COMMIT" && "$(git_head)" == "$PRE_COMMIT" ]] && git_clean; then echo false; else echo true; fi)" \
  appHash "$PRE_HASH" \
  requested "$REQ" exactVersion "$EXACT" linuxX64Version "$X64_V" \
  candidateIntegritySdk "$C_INT_SDK" candidateIntegrityLinuxX64 "$C_INT_X64" \
  nodeVersion "$("$node_at" --version 2>/dev/null)" npmVersion "$(npmx --version 2>/dev/null)" \
  kernel "$(uname -r 2>/dev/null | grep -oE '^[0-9]+(\.[0-9]+)*')" \
  bwrap "$("$BWRAP" --version 2>/dev/null | head -n1)" \
  os "$(sed -n 's/^ID=//p' /etc/os-release 2>/dev/null | tr -d '"')"
cargs=(--baseline "$scratch/run-baseline/stdout" --candidate "$scratch/run-candidate/stdout"
  --baseline-sdk "$BASE_V" --baseline-cli "$BASE_CLI" --candidate-sdk "$EXACT" --candidate-cli "$CAND_CLI"
  --baseline-entry "$(entry_of baseline)" --candidate-entry "$(entry_of candidate)"
  --requested "$REQ" --command "$CMD_LINE" --scratch-root "$scratch" --scratch-root "$scratch_l"
  --app-root "$APP" --app-root "$APP_L" --env "$ENV_JSON")
cargs+=(--out "$scratch/verdict.json")
[[ -n "$MD" ]] && cargs+=(--markdown "$scratch/md")
classifier "${cargs[@]}" > "$scratch/classify.out" 2>"$scratch/classify.err"
crc=$?
grep -v '^REMEASURE ' "$scratch/classify.out" | strip_ctl
line="$(grep '^REMEASURE ' "$scratch/classify.out")"
if [[ -z "$line" ]]; then
  redact_tail "$scratch/classify.err"
  finish ERROR 1 classifier-crash "fix the classifier and re-run"
fi
# Exactly one line, in its closed grammar, whose verdict and exit agree with the classifier's EXIT map and process exit.
re='^REMEASURE verdict=([A-Z-]+) exit=([0-9]) reason=([A-Za-z0-9:,-]+) next=([^[:cntrl:]]+)$'
if ! [[ "$line" != *$'\n'* && "$line" =~ $re ]]; then
  finish ERROR 1 classifier-crash "the classifier printed no single well-formed REMEASURE line"
fi
v="${BASH_REMATCH[1]}" e="${BASH_REMATCH[2]}" r="${BASH_REMATCH[3]}" n="${BASH_REMATCH[4]}"
if [[ "$e" != "$crc" || "$(read_json "$v" <<<"$EXIT_JSON")" != "$crc" ]]; then
  finish ERROR 1 classifier-crash "the classifier exited $crc but its REMEASURE line says verdict=$v exit=$e"
fi
[[ "$r" == classifier-crash ]] && redact_tail "$scratch/classify.err"
CLASSIFIED=1
finish "$v" "$crc" "$r" "$n"
