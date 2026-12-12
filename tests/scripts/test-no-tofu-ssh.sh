#!/usr/bin/env bash
# Guard 1 (#7226 / #5914, ADR-237): no tracked file configures an SSH client to trust
# whatever host key the peer presents.
#
# PROPERTY. Outside the allow-list below, no file in the universe:
#   * sets StrictHostKeyChecking to accept-new, no, off or false (ssh parses `false` as
#     `off`);
#   * points UserKnownHostsFile at /dev/null (or `none`), which discards the pin;
#   * sets the known-hosts command option (KnownHostsCommand) to anything but `none` (a
#     command that prints host keys is a second trust source no committed pin constrains);
#   * sends keyscan output into a file: a stdout redirect (`>`, `>>`, `1>`, `&>`), a pipe
#     (`|` or `|&`) into tee, dd, or sponge (optionally through sudo/doas with flags), or any
#     pipe on a line that also names the known-hosts file. A keyscan captured into a variable
#     with command substitution and then validated is not a known-hosts write and is not
#     flagged (stderr-only redirects such as 2>/dev/null are ignored).
# The match is case-insensitive and covers every spelling: `-o K=V`, `-oK=V`,
# `-o "K V"`, ssh_config `K V`, YAML `K: V`, TS/JSON string literals and GIT_SSH_COMMAND
# strings. GlobalKnownHostsFile=/dev/null is ALLOWED: it removes a trust source, where
# the user-file form removes the pin.
#
# OUT OF REACH. This is a TEXT guard. A literal assembled at runtime (string concatenation,
# a variable holding the value, an ssh_config written by a heredoc with an interpolated
# value) never appears as one string and cannot be seen here. The RESOLVED-value tests cover
# those paths instead: the app transport's `ssh -G` assertions (apps/web-platform/test/
# git-data-host-key-pin.test.ts) and the bridge/writer rows (tests/scripts/
# test-write-known-hosts.sh, git-data-cutover-access.test.sh).
#
# UNIVERSE. `git ls-files --cached --others --exclude-standard` (tracked files plus new
# files not yet added, so a local run sees the same thing CI will) minus
# knowledge-base/**, where docs quote the old literals on purpose. Binary files are
# skipped. A hit is one MATCH (`git grep -o`), so a second literal appended to an
# allow-listed line raises that file's count. The keyscan arms are counted per LINE (their
# patterns span the line, so one line is one keyscan write).
#
# ALLOW-LIST. `path|expected-count|reason`. Each entry must hit EXACTLY its count: a
# zero-hit entry is RED (a stale exemption is an invisible hole), and so is a count
# that grew. There is no stored hash; the allow-list is anchored by review of this file
# (CODEOWNERS).
#
# Test files that need a literal build it by concatenation so it never counts here.
#
# Banned spellings, as documentation. Each of the next 5 lines holds exactly one hit of
# this script against itself; together they are the `self` allow-list count:
#   ssh -o StrictHostKeyChecking=accept-new host
#   ssh -o "StrictHostKeyChecking off" host
#   ssh_config:  UserKnownHostsFile /dev/null
#   GIT_SSH_COMMAND="ssh -o UserKnownHostsFile=/dev/null"
#   ssh-keyscan host >> known_hosts
#
# Env:
#   NO_TOFU_ROOT       tree to scan (default: the git toplevel containing this script).
#   NO_TOFU_MIN_FILES  scanned-file floor (default 4750, ~90% of the ~5.3k-file tree).
#                      An enumeration that silently returns nothing, or loses a top-level
#                      directory, must not read green.
#
# Guards 2 and 7 (J-a, #12867) follow guard 1 below, each with its own PROPERTY block.
#
# Mutation harness: tests/scripts/test-no-tofu-ssh-mutation.sh.
set -euo pipefail
export LC_ALL=C

SELF="${BASH_SOURCE[0]}"
SELF_DIR="$(cd "$(dirname "$SELF")" && pwd)"
SELF_REL="tests/scripts/test-no-tofu-ssh.sh"
ROOT="${NO_TOFU_ROOT:-$(git -C "$SELF_DIR" rev-parse --show-toplevel)}"
MIN_FILES="${NO_TOFU_MIN_FILES:-4750}"

# --- The allow-list (path|expected-count|reason). Edit counts HERE. -----------------
ALLOWLIST="$(cat <<'ALLOW'
apps/web-platform/infra/git-data-ownership.test.sh|2|throwaway local container on 127.0.0.1:2222, never a real host (SHKC=no + UKHF=/dev/null on one line)
apps/web-platform/infra/infra-config-gate.test.sh|1|detector fixture string inside the infra-config-gate test, never executed
.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh|1|Guard 1 mutation MV2 (J-b1): a permissive Host * spliced into a sandbox copy of the rehearsal config, only ever read by ssh -G
tests/scripts/test-no-tofu-ssh.sh|5|this guard's own banned-spellings documentation block
ALLOW
)"

# --- Patterns (POSIX ERE, matched case-insensitively). ------------------------------
Q="[\"'\`]?"                                   # optional quote around key or value
SEP="${Q}[[:space:]]*[=:[:space:]][[:space:]]*${Q}"
P_STRICT="stricthostkeychecking${SEP}(accept-new|no|off|false)([^a-z0-9_-]|\$)"
P_USERKH="userknownhostsfile${SEP}(/dev/null|none)([^a-z0-9_/.-]|\$)"
# Any value; the `none` value is dropped by the filter below (ERE has no negative lookahead).
P_KHC="knownhostscommand${SEP}[^[:space:]\"'\`,;)]*"
KS="ssh-""keyscan"                            # split so these lines never self-match
P_KS_REDIR="${KS}.*([^0-9]|[^0-9]1)>([^&]|\$)"
P_KS_SINK="${KS}.*\\|&?[[:space:]]*((sudo|doas)([[:space:]]+[^[:space:]|]+)*[[:space:]]+)?(tee|dd|sponge)([[:space:]]|\$)"
P_KS_KH="${KS}.*\\|.*known""_hosts"
ALL_PATTERNS=(-e "$P_STRICT" -e "$P_USERKH" -e "$P_KHC" -e "$P_KS_REDIR" -e "$P_KS_SINK" -e "$P_KS_KH")

PATHSPEC=(-- . ':(exclude)knowledge-base/**')

fail=0
_red() { fail=1; printf 'FAIL: %s\n' "$*" >&2; }

if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  printf 'FAIL: %s is not a git work tree; nothing to enumerate\n' "$ROOT" >&2
  exit 1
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

_SCAN_TMP="$(mktemp -d -t no-tofu-scan.XXXXXX)"
assert_fixture_dir "$_SCAN_TMP"
_PIDS=()
trap 'for _p in "${_PIDS[@]}"; do kill "$_p" 2>/dev/null || true; done; for _p in "${_PIDS[@]}"; do wait "$_p" 2>/dev/null || true; done; rm -rf "$_SCAN_TMP"' EXIT

# git grep exits 0 on match, 1 on no match, >=2 on error (bad ERE, corrupt index, I/O error).
# Return 0 on 0 or 1; propagate >=2 so parallel workers fail loud instead of failing open.
_git_grep() {
  local _rc=0
  git -C "$ROOT" grep "$@" || _rc=$?
  if (( _rc <= 1 )); then return 0; fi
  return "$_rc"
}
# Two-stage `-o -z` scan helper: reads NUL-delimited paths from a fixed-string `--and` prefilter
# and runs exact per-match `-o -z` only on those candidate files.
_grep_o_files() {
  local -a _files=()
  local _f
  while IFS= read -r -d '' _f; do _files+=("$_f"); done
  (( ${#_files[@]} > 0 )) || return 0
  _git_grep --untracked -I -i -E --no-color -o -z "$@" -- "${_files[@]}"
}
_grep() { _git_grep --untracked -I -i -E --no-color "$@" "${PATHSPEC[@]}"; }
(git -C "$ROOT" ls-files --cached --others --exclude-standard "${PATHSPEC[@]}" | wc -l | tr -d ' ' >"$_SCAN_TMP/g1_scanned") & _PIDS+=($!)
(_grep -o -z -e "$P_STRICT" -e "$P_USERKH" >"$_SCAN_TMP/g1_strict") & _PIDS+=($!)
(_grep -o -z -e "$P_KHC" >"$_SCAN_TMP/g1_khc") & _PIDS+=($!)
(_grep -c -z -e "$P_KS_REDIR" -e "$P_KS_SINK" -e "$P_KS_KH" >"$_SCAN_TMP/g1_ks") & _PIDS+=($!)

# ══ GUARD 2 (J-a, #12867, R9; D7 #13764): no raw dial outside the generator, and no role field ═══
# PROPERTY. Outside the generator (.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh), the bridge's
# teardown.sh, scripts/lib/jump-dial.sh, the exact-count allow-list below and the explicit zero-stale-hole
# test allow-lists, no file in the DIAL universe carries:
#   * a direct-tcpip hop to a private host, variable host or :ssh port (`-W 10.0.1.N:22`, `-W "$VAR":22|ssh`, `-W host:ssh`);
#   * a local port forward (`-L [bind:]port:target:22|ssh`) to a private/loopback/fleet/variable host;
#   * a host-key alias of a fleet host on a command line or in an ssh_config (HostKey-Alias web-1|web-2|bastion|git-data);
#   * a proxy directive (Proxy-Jump, Proxy-Command);
#   * a login to the runner-local jump listener (root at 127.0.0.1/localhost, `-l root`, `-p 22NN`);
#   * a second cloudflared listener (`--hostname ssh.` / `--hostname=ssh.`);
#   * a NAT redirect to a runner-local 22NN port (`--to-ports 22NN`).
# The OVERRIDE arm (zero allowed hits outside OVERRIDE_EXEMPT + G2_OVR_TESTS) bans any command-line override of
# the pin, port, or forwarding: `-o` (including bundled short flags such as `-no`) with StrictHost-KeyChecking
# (no|accept-new|off|false), Port <N|$VAR>, Local-Forward, Dynamic-Forward, UserKnown-HostsFile, GlobalKnown-HostsFile,
# HostKey-Algorithms, KnownHosts-Command (both `=` and space forms), or a `-J` jump (spaced, attached, or bundled).
# A `-o` beats every config block, so one appended to `ssh -F <generated>` would silently unpin a hop.
# A Terraform `connection {}` `bastion_host` census (zero allowed hits in `*.tf`, `*.tftest.hcl`, and `*.tf.json`,
# word-bounded so `bastion_host_ssh` never matches) blocks raw Terraform bastion hops.
# A ROLE-FIELD census (zero allowed hits) finds no `jump = true|false` (or `"jump": true|false`) and no `h.jump` in
# any *.tf, *.tftest.hcl, *.tf.json or *.test.sh: the holder is tunnel.tf local.jump_holder, never a field of a web host.
# DIAL and OVERRIDE universes are derived INDEPENDENTLY from BASE_PATHSPEC (tracked + new non-doc files minus
# DIAL_EXEMPT): blanket test globs are gone, replaced by G2_DIAL_TESTS and G2_OVR_TESTS where every entry must
# exist on disk AND carry >=1 hit on its own arm (so dial-only tests stay scanned by the override arm and stale
# exemptions fail RED). Counted per MATCH on the dial arm.
# Every pattern literal in this file is built by concatenation, so pattern definitions never match themselves.
#
# Env: NO_TOFU_DIAL_MIN_FILES (default 6500, ~89% of the ~7275 measured 2026-12-12), NO_TOFU_CENSUS_MIN_FILES
# (default 900, ~87% of the 1030 measured 2026-12-08): an enumeration that returns nothing must not read green.
DIAL_MIN_FILES="${NO_TOFU_DIAL_MIN_FILES:-6500}"
CENSUS_MIN_FILES="${NO_TOFU_CENSUS_MIN_FILES:-900}"

# The dial arm's allow-list (path|expected-count|reason). A zero-hit entry is RED; so is a count that grew.
DIAL_ALLOWLIST="$(cat <<'ALLOW'
.github/actions/cf-tunnel-ssh-bridge/action.yml|6|header and comments describing the generated ProxyJump/ProxyCommand route, the one cloudflared listener for ssh., and the single -L forward through jump; the bridge dials only through the generated config
apps/web-platform/infra/tunnel.tf|1|comment naming the bridge's cloudflared listener for the ssh. route
apps/web-platform/infra/git-data-cutover.sh|1|its -W banner read goes through the bridge's generated config (WEB_HOST_SSH = ssh -F <config>)
apps/web-platform/infra/scripts/jump-dial-probe.sh|2|its two -W banner reads go through a generated config: the holder arm's (ssh -F "$CFG" ... jump) and the via-web-2 rehearsal arm's (ssh -F "$rcfg" ... jump)
apps/web-platform/infra/git-data-container-probe.sh|1|runs ON a web host (inside the app container) and dials git-data directly over the private NIC with its own pinned known_hosts; never a CI dial
apps/web-platform/infra/server.tf|1|comment: Terraform's Go SSH client ignores ssh_config and its proxy directives
scripts/encryption-posture-ledger.json|1|the git-data ledger row names the generated ProxyJump route (J-a)
ALLOW
)"
# Whole files outside both dial arms: the generator, the teardown and the shared dial check ARE the dial.
DIAL_EXEMPT=(
  .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh
  .github/actions/cf-tunnel-ssh-bridge/teardown.sh
  scripts/lib/jump-dial.sh
)
# The override arm's non-test exemptions: whole files that never dial through the bridge.
OVERRIDE_EXEMPT=(
  "apps/web-platform/infra/git-data-container-probe.sh|runs ON a web host and dials git-data over the private NIC with a per-run known_hosts and its own -o pins; the bridge's generated config never reaches it"
  ".claude/hooks/lib/sh-tok.pl|a shell tokenizer for the hook guards; its option table lists -J as a value-taking flag, and it runs no ssh at all"
)
# Explicit test-file allow-lists (path|reason), derived independently for the dial and override arms
# (CTO Ruling T4, #13764). Every entry must exist on disk AND produce >=1 hit on its own arm; a stale
# zero-hit entry is RED.
G2_DIAL_TESTS=(
  ".github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh|asserts bridge step bodies, -L forwards, proxy directives and --hostname ssh. wiring"
  ".github/actions/cf-tunnel-ssh-bridge/teardown.test.sh|asserts iptables --to-ports 22NN rule teardown"
  ".github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh|asserts generated ssh_config proxy directives and HostKey-Alias output"
  "apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh|rehearsal fixture exercising ssh jump/host-key options against an ephemeral container"
  "apps/web-platform/infra/bastion.test.sh|asserts sshd -p 2222 fixture in bastion config suite"
  "apps/web-platform/infra/git-data-cutover-access.test.sh|asserts cutover SSH invocation and generated bridge config shapes"
  "apps/web-platform/infra/git-data-ownership.test.sh|local throwaway container ssh -p 2222 test fixture"
  "apps/web-platform/infra/git-data-wipe-access.test.sh|asserts wipe workflow bridge and SSH invocation shapes"
  "apps/web-platform/infra/scripts/jump-dial-probe.test.sh|asserts jump-dial-probe -W and proxy config fixtures"
  "apps/web-platform/infra/workspaces-luks-header.test.sh|comment referencing a -l root session regression"
  "apps/web-platform/test/git-auth.test.ts|asserts git-auth HostKey-Alias=git-data option"
  "apps/web-platform/test/host-git-consumers-real-git.test.ts|asserts git consumer HostKey-Alias=git-data option"
  "scripts/jump-flip-preflight.test.sh|fixture log line containing root at 127.0.0.1 stderr sample"
  "tests/scripts/test-no-tofu-ssh.sh|this guard's own DIAL_ALLOWLIST reason strings and diagnostic text"
  "tests/scripts/test-no-tofu-ssh-mutation.sh|this guard's mutation harness header and dial fixture rows"
)
G2_OVR_TESTS=(
  "apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh|ephemeral-container ssh rehearsal harness using explicit -o host-key pins"
  "apps/web-platform/infra/git-data-cutover-access.test.sh|asserts legacy and container-probe -o host-key pin argv shapes"
  "apps/web-platform/infra/git-data-ownership.test.sh|local throwaway container ssh -o fixture (also Guard 1 allow-listed)"
  "apps/web-platform/infra/infra-config-gate.test.sh|detector fixture string inside the infra-config-gate test (also Guard 1 allow-listed)"
  "tests/scripts/test-no-tofu-ssh.sh|this guard's Guard 1 banned-spellings doc block and OVERRIDE_EXEMPT -J note"
  "tests/scripts/test-no-tofu-ssh-mutation.sh|this guard's mutation harness header and override fixture rows"
)

BASE_PATHSPEC=(-- . ':(exclude)knowledge-base/**' ':(exclude)*.md')
for _x in "${DIAL_EXEMPT[@]}"; do BASE_PATHSPEC+=(":(exclude)$_x"); done
DIAL_PATHSPEC=("${BASE_PATHSPEC[@]}")
for _x in "${G2_DIAL_TESTS[@]}"; do DIAL_PATHSPEC+=(":(exclude)${_x%%|*}"); done
OVR_PATHSPEC=("${BASE_PATHSPEC[@]}")
for _x in "${OVERRIDE_EXEMPT[@]}"; do OVR_PATHSPEC+=(":(exclude)${_x%%|*}"); done
for _x in "${G2_OVR_TESTS[@]}"; do OVR_PATHSPEC+=(":(exclude)${_x%%|*}"); done

# Patterns, split so pattern definitions never match themselves.
# OpenSSH getopt accepts bundled boolean short flags before option-taking flags (-NL, -fNL, -nW, -nJ, -no, -np, -nl).
SSH_BFLAGS="[46AaCfGgKkMNnqsTtVvXxYy]*"
TOK_PRE="(^|[[:space:]\"'(])"
P_W="${TOK_PRE}-${SSH_BFLAGS}""W[[:space:]]*[\"']?(10\\.0\\.1\\.[0-9]{1,3}|web-[0-9]+|git-data|bastion|127\\.0\\.0\\.1|localhost)[\"']?:[\"']?(22|\\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?)([^A-Za-z0-9_-]|\$)"
P_HKA="host""keyalias[= ]+(web-1|web-2|bastion|git-data)"
P_PROXY="proxy""(jump|command)"
P_ROOTLO="root""@(127\\.0\\.0\\.1|localhost)"
# Review 2026-12-08 (#20) + Review D7 (#13764): raw dials spelled other ways, -L local forwards, and a second ssh. listener.
P_LROOT="${TOK_PRE}-${SSH_BFLAGS}""l[[:space:]]+root([[:space:]]|\$)"
P_LPORT="${TOK_PRE}-${SSH_BFLAGS}""p[[:space:]]*22[0-9]{2}([^0-9]|\$)"
P_CFSSH="--host""name[=[:space:]]+[\"']?ssh\\."
P_WVAR="${TOK_PRE}-${SSH_BFLAGS}""W[[:space:]]*[\"']?\\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?[\"']?:[\"']?(22|ssh|\\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?)([^A-Za-z0-9_-]|\$)"
P_WSSH="${TOK_PRE}-${SSH_BFLAGS}""W[[:space:]]*[\"']?[A-Za-z0-9._-]+[\"']?:ssh([^A-Za-z0-9_-]|\$)"
P_LPORTFWD="${TOK_PRE}-${SSH_BFLAGS}""L[[:space:]]*[\"']?[^[:space:]\"']+:[\"']?(10\\.0\\.1\\.[0-9]{1,3}|127\\.0\\.0\\.1|localhost|web-[0-9]+|git-data|bastion|\\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?)[\"']?:[\"']?(22|ssh|\\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?)([^A-Za-z0-9_-]|\$)"
P_NAT="--to""-ports[[:space:]]+22[0-9]{2}"
# Split into four disjoint prefix groups for parallel scanning (no token can match more than one;
# separating fixed-literal prefixes from `--and`-prefiltered flag groups keeps git grep fast).
DIAL_PATTERNS_A=(-e "$P_HKA" -e "$P_PROXY" -e "$P_ROOTLO" -e "$P_NAT" -e "$P_CFSSH")
DIAL_PATTERNS_W=(-e "$P_W" -e "$P_WVAR" -e "$P_WSSH")
DIAL_PATTERNS_B=(-e "$P_LROOT" -e "$P_LPORT")
DIAL_PATTERNS_C=(-e "$P_LPORTFWD")
DIAL_PATTERNS=("${DIAL_PATTERNS_A[@]}" "${DIAL_PATTERNS_W[@]}" "${DIAL_PATTERNS_B[@]}" "${DIAL_PATTERNS_C[@]}")
P_OVR_PRE=(-e "strict""hostkeychecking" -e "port" -e "local""forward" -e "dynamic""forward" -e "user""knownhostsfile" -e "global""knownhostsfile" -e "host""keyalgorithms" -e "known""hostscommand")
P_OVR="${TOK_PRE}-${SSH_BFLAGS}""o[[:space:]]*[\"']?(strict""hostkeychecking[=[:space:]]+[\"']?(no|accept-new|off|false)|port[=[:space:]]+[\"']?(\\$|[0-9]+)|(local""forward|dynamic""forward|user""knownhostsfile|global""knownhostsfile|host""keyalgorithms|known""hostscommand)[=[:space:]]+)"
# Case-SENSITIVE: `-j REDIRECT` is iptables, not a jump. Bundled attached form requires >=3 host chars,
# a `$var`, or a quote so `tar -xJf` / `tar -xJvf` never false-positive.
P_J="${TOK_PRE}-(${SSH_BFLAGS}""J[[:space:]]|""J[A-Za-z0-9@._\\\$\"'-]|${SSH_BFLAGS}""J([A-Za-z0-9@._\\$-]{3,}|[\"']?\\\$|[\"'][A-Za-z0-9@._\\$-]))"
P_TF_BASTION="(^|[^A-Za-z0-9_])(bastion_""host[[:space:]]*=|\"bastion_""host\"[[:space:]]*:)"
P_ROLE="(^|[^A-Za-z0-9_])(ju""mp[[:space:]]*=|\"ju""mp\"[[:space:]]*:)[[:space:]]*(true|false)"
P_HJUMP="(^|[^A-Za-z0-9_])h\\.ju""mp([^A-Za-z0-9_]|\$)"

G2_DIAL_PATHS=()
for _x in "${G2_DIAL_TESTS[@]}"; do G2_DIAL_PATHS+=("${_x%%|*}"); done
G2_OVR_EXEMPT_PATHS=()
for _x in "${OVERRIDE_EXEMPT[@]}"; do G2_OVR_EXEMPT_PATHS+=("${_x%%|*}"); done
G2_OVR_PATHS=()
for _x in "${G2_OVR_TESTS[@]}"; do G2_OVR_PATHS+=("${_x%%|*}"); done
G2_OVR_ALL_PATHS=("${G2_OVR_EXEMPT_PATHS[@]}" "${G2_OVR_PATHS[@]}")

(git -C "$ROOT" ls-files --cached --others --exclude-standard "${DIAL_PATHSPEC[@]}" | wc -l | tr -d ' ' >"$_SCAN_TMP/g2_dial_scanned") & _PIDS+=($!)
(_git_grep --untracked -I -i -E --no-color -o -z "${DIAL_PATTERNS_A[@]}" "${DIAL_PATHSPEC[@]}" >"$_SCAN_TMP/g2_dial_a") & _PIDS+=($!)
(_git_grep --untracked -I -i -E -l -z -e 'W' --and -e ':' --and \( "${DIAL_PATTERNS_W[@]}" \) "${DIAL_PATHSPEC[@]}" | _grep_o_files "${DIAL_PATTERNS_W[@]}" >"$_SCAN_TMP/g2_dial_w") & _PIDS+=($!)
(_git_grep --untracked -I -i -E -l -z \( -e 'root' -e '22' \) --and \( "${DIAL_PATTERNS_B[@]}" \) "${DIAL_PATHSPEC[@]}" | _grep_o_files "${DIAL_PATTERNS_B[@]}" >"$_SCAN_TMP/g2_dial_b") & _PIDS+=($!)
(_git_grep --untracked -I -i -E -l -z -e 'L' --and -e ':' --and \( "${DIAL_PATTERNS_C[@]}" \) "${DIAL_PATHSPEC[@]}" | _grep_o_files "${DIAL_PATTERNS_C[@]}" >"$_SCAN_TMP/g2_dial_c") & _PIDS+=($!)
(git -C "$ROOT" ls-files -z --cached --others --exclude-standard -- "${G2_DIAL_PATHS[@]}" >"$_SCAN_TMP/g2_dial_exist") & _PIDS+=($!)
(_git_grep --untracked -I -i -l -z -E "${DIAL_PATTERNS[@]}" -- "${G2_DIAL_PATHS[@]}" >"$_SCAN_TMP/g2_dial_hit") & _PIDS+=($!)
(_git_grep --untracked -I -i -n -E --no-color \( "${P_OVR_PRE[@]}" \) --and -e "$P_OVR" "${OVR_PATHSPEC[@]}" >"$_SCAN_TMP/g2_ovr_o") & _PIDS+=($!)
(_git_grep --untracked -I -n -E --no-color -e 'J' --and -e "$P_J" "${OVR_PATHSPEC[@]}" >"$_SCAN_TMP/g2_ovr_j") & _PIDS+=($!)
(git -C "$ROOT" ls-files -z --cached --others --exclude-standard -- "${G2_OVR_ALL_PATHS[@]}" >"$_SCAN_TMP/g2_ovr_exist") & _PIDS+=($!)
(_git_grep --untracked -I -i -l -z -E -e "$P_OVR" -- "${G2_OVR_ALL_PATHS[@]}" >"$_SCAN_TMP/g2_ovr_hit_o") & _PIDS+=($!)
(_git_grep --untracked -I -l -z -E -e "$P_J" -- "${G2_OVR_ALL_PATHS[@]}" >"$_SCAN_TMP/g2_ovr_hit_j") & _PIDS+=($!)
(_git_grep --untracked -I -i -n -E --no-color -e "$P_TF_BASTION" -- '*.tf' '*.tftest.hcl' '*.tf.json' >"$_SCAN_TMP/g2_tf_bastion") & _PIDS+=($!)
(git -C "$ROOT" ls-files --cached --others --exclude-standard -- '*.tf' '*.tftest.hcl' '*.tf.json' '*.test.sh' | wc -l | tr -d ' ' >"$_SCAN_TMP/g2_census_scanned") & _PIDS+=($!)
(_git_grep --untracked -I -n -E --no-color -e "$P_ROLE" -e "$P_HJUMP" -- '*.tf' '*.tftest.hcl' '*.tf.json' '*.test.sh' >"$_SCAN_TMP/g2_role") & _PIDS+=($!)

# ══ GUARD 7 (J-a, T9): every bridge job tears the bridge down with teardown.sh, if: always() ═══════
# PROPERTY. Every job under .github/workflows/ that `uses: ./.github/actions/cf-tunnel-ssh-bridge` has, after the
# bridge step, a step with `if: always()` whose run invokes `bash .github/actions/cf-tunnel-ssh-bridge/teardown.sh`;
# no later step dials through the bridge (WEB_HOST_SSH, GIT_DATA_SSH, BRIDGE_SSH_CONFIG); a teardown that runs
# under `env -i` passes PATH, HOME and all six bridge variables on that same command; and every bash-mode bridge
# caller (non-empty `with.server-ip`) passes a non-empty `with.allowed-hosts` while Terraform-mode callers omit it.
# The bridge-job count has a floor equal to the measured count (9 on 2026-12-08: the 8 callers plus jump-dial-probe.yml),
# and the bash-mode bridge-step count has a floor of 6 (the 6 bash-mode callers across 4 workflows).
# Env: NO_TOFU_MIN_BRIDGE_JOBS (default 9), NO_TOFU_MIN_BASH_BRIDGE_STEPS (default 6).
MIN_BRIDGE_JOBS="${NO_TOFU_MIN_BRIDGE_JOBS:-9}"
MIN_BASH_BRIDGE_STEPS="${NO_TOFU_MIN_BASH_BRIDGE_STEPS:-6}"
(
  rc=0
  python3 -I - "$ROOT/.github/workflows" "$MIN_BRIDGE_JOBS" "$MIN_BASH_BRIDGE_STEPS" >"$_SCAN_TMP/g7_out" <<'PY' || rc=$?
import glob, os, re, sys
import yaml
Loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
wfdir, floor, bash_floor = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
BRIDGE = "./.github/actions/cf-tunnel-ssh-bridge"
TD = re.compile(r'(^|[\s;&|(])bash\s+("?\$\{?GITHUB_WORKSPACE\}?/)?\.github/actions/cf-tunnel-ssh-bridge/teardown\.sh"?(\s|$)')
USE = re.compile(r'\b(WEB_HOST_SSH|GIT_DATA_SSH|BRIDGE_SSH_CONFIG)\b')
NEED = ["PATH", "HOME", "BRIDGE_NAT_RULES", "JUMP_FORWARD_PID", "CLOUDFLARED_PID", "CI_SSH_KEYFILE", "BRIDGE_SSH_CONFIG", "BRIDGE_SCRUB_FILES"]
def code(run):
    # comments dropped, continuation lines joined: one logical command per line
    out = []
    for ln in run.replace("\\\n", " ").splitlines():
        s = ln.strip()
        if not s.startswith("#"): out.append(ln)
    return "\n".join(out)
jobs = 0; bash_steps = 0; bad = []
for path in sorted(glob.glob(os.path.join(wfdir, "*.yml"))):
    base = os.path.basename(path)
    try:
        with open(path) as fh:
            doc = yaml.load(fh, Loader=Loader)
    except yaml.YAMLError as e:
        bad.append("%s: UNPARSEABLE (%s)" % (base, e)); continue
    if not isinstance(doc, dict): continue
    for jn, job in (doc.get("jobs") or {}).items():
        steps = job.get("steps") if isinstance(job, dict) else None
        if not isinstance(steps, list): continue
        bi = [i for i, s in enumerate(steps) if isinstance(s, dict) and str(s.get("uses", "")).strip() == BRIDGE]
        if not bi: continue
        jobs += 1
        where = "%s job=%s" % (base, jn)
        for idx in bi:
            w = steps[idx].get("with")
            w = w if isinstance(w, dict) else {}
            sip = str(w.get("server-ip") or "").strip()
            ah = str(w.get("allowed-hosts") or "").strip()
            if sip:
                bash_steps += 1
                if not ah:
                    bad.append("%s: bash-mode bridge step %r sets server-ip without with.allowed-hosts" % (where, steps[idx].get("name")))
            elif ah:
                bad.append("%s: Terraform-mode bridge step %r sets with.allowed-hosts without server-ip" % (where, steps[idx].get("name")))
        tds = []
        for i, s in enumerate(steps):
            if i <= max(bi) or not isinstance(s, dict) or not isinstance(s.get("run"), str): continue
            if TD.search(code(s["run"])): tds.append(i)
        if not tds:
            bad.append("%s: no step after the bridge runs bash .github/actions/cf-tunnel-ssh-bridge/teardown.sh" % where); continue
        t = tds[-1]; st = steps[t]
        if "always()" not in str(st.get("if", "")):
            bad.append("%s: the teardown step %r is not if: always() (a failed job would leave the bridge up)" % (where, st.get("name")))
        c = code(st["run"])
        for ln in c.splitlines():
            if re.search(r'(^|\s)env\s+-i(\s|$)', ln) and TD.search(ln):
                miss = [n for n in NEED if not re.search(r'(^|\s)%s=' % n, ln)]
                if miss:
                    bad.append("%s: the env -i teardown in %r does not pass %s" % (where, st.get("name"), ",".join(miss)))
        for s in steps[t + 1:]:
            if not isinstance(s, dict): continue
            txt = code(s.get("run") or "") + " " + " ".join(str(v) for v in (s.get("env") or {}).values())
            if USE.search(txt) or str(s.get("uses", "")).strip() == BRIDGE:
                bad.append("%s: step %r dials through the bridge AFTER its teardown %r" % (where, s.get("name"), st.get("name")))
for b in bad: print("TEARDOWN " + b)
print("BRIDGE_JOBS=%d" % jobs)
print("BASH_BRIDGE_STEPS=%d" % bash_steps)
if jobs < floor: print("TEARDOWN floor: %d bridge job(s) found, floor %d (0 bridge jobs proves nothing)" % (jobs, floor))
if bash_steps < bash_floor: print("TEARDOWN bash-mode floor: %d bash-mode bridge step(s) found, floor %d" % (bash_steps, bash_floor))
PY
  printf '%s\n' "$rc" >"$_SCAN_TMP/g7_rc"
) & _PIDS+=($!)

# ══ GUARD 8 (J-b1, #12867, plan U2): only jump-dial-probe.yml passes --rehearsal-via ═══════════════
# PROPERTY. The rehearsal config (jump through web-1 then web-2 to the bastion) is emitted only for the probe's
# via-web-2 arm: outside tests and docs, the flag appears in exactly two files, the generator that defines it and
# the probe workflow that passes it. The census requires BOTH to be found (an empty match set proves nothing), so
# deleting the arm or renaming the flag turns it red as surely as a second caller does. Tests are not excluded
# wholesale: a test file may name the flag only if it is on RH_TESTS, so a helper under tests/ that a workflow
# could run is a caller like any other. Out of reach for any text guard (#13786): a spelling split across
# strings, and a branch workflow run directly; those are bounded by who can run a workflow, not by this census.
RH_ALLOWED=$'.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh\n.github/workflows/jump-dial-probe.yml'
RH_TESTS=$'.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh\napps/web-platform/infra/scripts/jump-dial-probe.test.sh\ntests/scripts/test-no-tofu-ssh.sh\ntests/scripts/test-no-tofu-ssh-mutation.sh'
(_git_grep --untracked -I -l -F -e '--rehearsal-via' -- . ':(exclude)knowledge-base/**' ':(exclude)*.md' \
  | LC_ALL=C sort >"$_SCAN_TMP/g8_all") & _PIDS+=($!)

for _pid in "${_PIDS[@]}"; do
  _wrc=0
  wait "$_pid" || _wrc=$?
  if (( _wrc != 0 )); then
    _red "parallel scan worker (pid $_pid) failed (rc=$_wrc)"
  fi
done
_PIDS=()

# ── Guard 1 evaluation ─────────────────────────────────────────────────────────────────────────────
scanned="$(cat "$_SCAN_TMP/g1_scanned")"
echo "scanned files: $scanned (floor $MIN_FILES)"
if (( scanned < MIN_FILES )); then
  _red "scanned-file floor: $scanned < $MIN_FILES under $ROOT. An empty or truncated enumeration cannot prove absence."
fi

# path -> hit count, summed over the arms.
declare -A HITS=()
_add() { HITS["$1"]=$(( ${HITS[$1]:-0} + $2 )); }
# Per-MATCH arms: `git grep -o -z` prints `path\0match` once per match.
while IFS= read -r -d '' path && IFS= read -r _m; do
  _add "$path" 1
done <"$_SCAN_TMP/g1_strict"
while IFS= read -r -d '' path && IFS= read -r m; do
  v="${m,,}"
  v="${v#knownhostscommand}"
  v="${v#[\"\'\`]}"
  v="${v#"${v%%[![:space:]]*}"}"
  v="${v#[=:]}"
  v="${v#"${v%%[![:space:]]*}"}"
  v="${v#[\"\'\`]}"
  [[ "$v" == none ]] && continue
  _add "$path" 1
done <"$_SCAN_TMP/g1_khc"
# Per-LINE arm (keyscan writes): `git grep -c -z` prints `path\0count`.
while IFS= read -r -d '' path && IFS= read -r count; do
  _add "$path" "$count"
done <"$_SCAN_TMP/g1_ks"

_show() { git -C "$ROOT" grep --untracked -I -i -n -E --no-color "${ALL_PATTERNS[@]}" -- "$1" 2>/dev/null | sed 's/^/    /' >&2 || true; }

# `grep -n` exits 1 on no match; that is an answer here (the line is shown as `?`), not an error.
_line_of() { local l; l="$( { grep -nF -- "$1" "$SELF" || true; } | head -n1 | cut -d: -f1)"; printf '%s' "${l:-?}"; }

declare -A ALLOWED=()
while IFS='|' read -r a_path a_count a_reason; do
  [[ -z "$a_path" ]] && continue
  ALLOWED["$a_path"]=1
  lineno="$(_line_of "$a_path|$a_count|")"
  got="${HITS[$a_path]:-0}"
  if [[ "$got" != "$a_count" ]]; then
    if [[ "$got" == 0 ]]; then
      _red "allow-list entry '$a_path' ($a_reason) expects $a_count hit(s) and has 0. A zero-hit exemption is a stale hole: delete ${SELF_REL} line ${lineno}."
    else
      _red "allow-list entry '$a_path' ($a_reason) expects $a_count hit(s) and has $got. Remove the new unpinned SSH option(s) from $a_path, or (with review) change the count on ${SELF_REL} line ${lineno}."
    fi
    _show "$a_path"
  else
    echo "[ok] allow-list $a_path = $got"
  fi
done <<< "$ALLOWLIST"

# shellcheck disable=SC2016  # the single-quoted text is the literal line to find
allow_start="$(_line_of 'ALLOWLIST="$(cat')"
for path in "${!HITS[@]}"; do
  [[ -n "${ALLOWED[$path]:-}" ]] && continue
  _red "$path: ${HITS[$path]} unpinned SSH host-key hit(s). Pin the host key (StrictHostKeyChecking=yes + a written known_hosts) instead. If this is a genuinely local/never-real-host use, add an entry to the ALLOWLIST in ${SELF_REL} (starts line ${allow_start}) with its exact count and reason."
  _show "$path"
done

# ── Guard 2 evaluation ─────────────────────────────────────────────────────────────────────────────
dial_scanned="$(cat "$_SCAN_TMP/g2_dial_scanned")"
echo "guard 2 dial universe: $dial_scanned files scanned (floor $DIAL_MIN_FILES)"
if (( dial_scanned < DIAL_MIN_FILES )); then
  _red "guard 2 scanned-file floor: $dial_scanned < $DIAL_MIN_FILES under $ROOT (0 files scanned proves nothing)."
fi

declare -A DHITS=()
while IFS= read -r -d '' path && IFS= read -r _m; do
  DHITS["$path"]=$(( ${DHITS[$path]:-0} + 1 ))
done <"$_SCAN_TMP/g2_dial_a"
while IFS= read -r -d '' path && IFS= read -r _m; do
  DHITS["$path"]=$(( ${DHITS[$path]:-0} + 1 ))
done <"$_SCAN_TMP/g2_dial_w"
while IFS= read -r -d '' path && IFS= read -r _m; do
  DHITS["$path"]=$(( ${DHITS[$path]:-0} + 1 ))
done <"$_SCAN_TMP/g2_dial_b"
while IFS= read -r -d '' path && IFS= read -r _m; do
  DHITS["$path"]=$(( ${DHITS[$path]:-0} + 1 ))
done <"$_SCAN_TMP/g2_dial_c"

declare -A DALLOWED=()
while IFS='|' read -r a_path a_count a_reason; do
  [[ -z "$a_path" ]] && continue
  DALLOWED["$a_path"]=1
  got="${DHITS[$a_path]:-0}"
  if [[ "$got" != "$a_count" ]]; then
    if [[ "$got" == 0 ]]; then
      _red "guard 2 dial allow-list entry '$a_path' ($a_reason) expects $a_count hit(s) and has 0. A zero-hit exemption is a stale hole: delete it from DIAL_ALLOWLIST in ${SELF_REL}."
    else
      _red "guard 2 dial allow-list entry '$a_path' ($a_reason) expects $a_count hit(s) and has $got. Dial through the bridge's generated config (ssh -F \"\$BRIDGE_SSH_CONFIG\" <alias>) instead, or (with review) change the count in DIAL_ALLOWLIST."
    fi
  else
    echo "[ok] guard 2 dial allow-list $a_path = $got"
  fi
done <<< "$DIAL_ALLOWLIST"
for path in "${!DHITS[@]}"; do
  [[ -n "${DALLOWED[$path]:-}" ]] && continue
  _red "$path: ${DHITS[$path]} raw SSH dial hit(s) outside the generator (guard 2: -W to a private/var host or :ssh, -L local port forward, a fleet HostKey-Alias, a proxy directive, a login to 127.0.0.1/localhost or -l root, a -p 22NN, a --to-ports 22NN NAT, or a second --hostname ssh. listener). Every CI hop is dialled through .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh's generated config."
  git -C "$ROOT" grep --untracked -I -i -n -E --no-color "${DIAL_PATTERNS[@]}" -- "$path" 2>/dev/null | sed 's/^/    /' >&2 || true
done
declare -A _G2_DIAL_EXIST=() _G2_DIAL_HIT=()
while IFS= read -r -d '' _p; do _G2_DIAL_EXIST["$_p"]=1; done <"$_SCAN_TMP/g2_dial_exist"
while IFS= read -r -d '' _p; do _G2_DIAL_HIT["$_p"]=1; done <"$_SCAN_TMP/g2_dial_hit"
for _p in "${G2_DIAL_PATHS[@]}"; do
  if [[ -z "${_G2_DIAL_EXIST[$_p]:-}" ]]; then
    _red "guard 2 dial test allow-list entry '$_p' names no file in the tree: a stale exemption is a hole; delete it from G2_DIAL_TESTS in ${SELF_REL}."
  elif [[ -z "${_G2_DIAL_HIT[$_p]:-}" ]]; then
    _red "guard 2 dial test allow-list entry '$_p' has 0 dial hit(s): a stale zero-hit exemption is a hole; delete it from G2_DIAL_TESTS in ${SELF_REL}."
  fi
done

ovr="$(cat "$_SCAN_TMP/g2_ovr_o" "$_SCAN_TMP/g2_ovr_j")"
if [[ -n "$ovr" ]]; then
  _red "guard 2 override arm: $(wc -l <<<"$ovr" | tr -d ' ') line(s) override the pin on an ssh command line (zero allowed; a -o beats every config block):"
  printf '%s\n' "$ovr" | sed 's/^/    /' >&2
else
  echo "[ok] guard 2 override arm: no command-line pin override"
fi
declare -A _G2_OVR_EXIST=() _G2_OVR_HIT=()
while IFS= read -r -d '' _p; do _G2_OVR_EXIST["$_p"]=1; done <"$_SCAN_TMP/g2_ovr_exist"
while IFS= read -r -d '' _p; do _G2_OVR_HIT["$_p"]=1; done <"$_SCAN_TMP/g2_ovr_hit_o"
while IFS= read -r -d '' _p; do _G2_OVR_HIT["$_p"]=1; done <"$_SCAN_TMP/g2_ovr_hit_j"
for _p in "${G2_OVR_EXEMPT_PATHS[@]}"; do
  if [[ -z "${_G2_OVR_EXIST[$_p]:-}" ]]; then
    _red "guard 2 override exemption '$_p' names no file in the tree: a stale exemption is a hole; delete it."
  elif [[ -z "${_G2_OVR_HIT[$_p]:-}" ]]; then
    _red "guard 2 override exemption '$_p' has 0 override hit(s): a stale zero-hit exemption is a hole; delete it from OVERRIDE_EXEMPT in ${SELF_REL}."
  fi
done
for _p in "${G2_OVR_PATHS[@]}"; do
  if [[ -z "${_G2_OVR_EXIST[$_p]:-}" ]]; then
    _red "guard 2 override test allow-list entry '$_p' names no file in the tree: a stale exemption is a hole; delete it from G2_OVR_TESTS in ${SELF_REL}."
  elif [[ -z "${_G2_OVR_HIT[$_p]:-}" ]]; then
    _red "guard 2 override test allow-list entry '$_p' has 0 override hit(s): a stale zero-hit exemption is a hole; delete it from G2_OVR_TESTS in ${SELF_REL}."
  fi
done

tf_bastion="$(cat "$_SCAN_TMP/g2_tf_bastion")"
if [[ -n "$tf_bastion" ]]; then
  _red "guard 2 terraform bastion_host census: a Terraform file sets connection bastion_host (zero allowed; CI dials through the bridge):"
  printf '%s\n' "$tf_bastion" | sed 's/^/    /' >&2
else
  echo "[ok] guard 2 terraform bastion_host census: no connection bastion_host attribute"
fi

census_scanned="$(cat "$_SCAN_TMP/g2_census_scanned")"
echo "guard 2 role-field census: $census_scanned files scanned (floor $CENSUS_MIN_FILES)"
if (( census_scanned < CENSUS_MIN_FILES )); then
  _red "guard 2 role-field census floor: $census_scanned < $CENSUS_MIN_FILES (0 files scanned proves nothing)."
fi
role="$(cat "$_SCAN_TMP/g2_role")"
if [[ -n "$role" ]]; then
  _red "guard 2 role-field census: a web host carries a jump role field again (zero allowed; the holder is local.jump_holder):"
  printf '%s\n' "$role" | sed 's/^/    /' >&2
else
  echo "[ok] guard 2 role-field census: no jump role field"
fi

# ── Guard 7 evaluation ─────────────────────────────────────────────────────────────────────────────
g7_rc="$(cat "$_SCAN_TMP/g7_rc" 2>/dev/null || printf '1')"
td_out="$(cat "$_SCAN_TMP/g7_out" 2>/dev/null || true)"
td_jobs="$(sed -n 's/^BRIDGE_JOBS=//p' <<<"$td_out")"
td_bash="$(sed -n 's/^BASH_BRIDGE_STEPS=//p' <<<"$td_out")"
if [[ "$g7_rc" != 0 ]]; then
  _red "guard 7 teardown sweep: the parser failed (rc=$g7_rc)"
elif grep -q '^TEARDOWN ' <<<"$td_out"; then
  _red "guard 7 teardown sweep (${td_jobs:-?} bridge job(s)):"
  grep '^TEARDOWN ' <<<"$td_out" | sed 's/^/    /' >&2
else
  echo "[ok] guard 7 teardown sweep: ${td_jobs} bridge job(s) (${td_bash} bash-mode with allowed-hosts), each torn down by teardown.sh under if: always() after its last bridge use"
fi

# ── Guard 8 evaluation ─────────────────────────────────────────────────────────────────────────────
rh_all="$(cat "$_SCAN_TMP/g8_all")"
rh_hits="$(grep -vxF -f <(printf '%s\n' "$RH_TESTS") <<<"$rh_all" || true)"
if [[ "$rh_hits" == "$RH_ALLOWED" ]]; then
  echo "[ok] guard 8 rehearsal census: --rehearsal-via is passed only by jump-dial-probe.yml (and defined by the generator)"
else
  _red "guard 8 rehearsal census: --rehearsal-via outside docs and the RH_TESTS suites must appear in exactly the generator and jump-dial-probe.yml; found:"
  printf '%s\n' "${rh_hits:-<none>}" | sed 's/^/    /' >&2
fi

if (( fail )); then
  echo "test-no-tofu-ssh: FAIL" >&2
  exit 1
fi
echo "test-no-tofu-ssh: PASS ($scanned files scanned, ${#HITS[@]} file(s) with hits, all allow-listed at exact counts; guard 2: ${dial_scanned} dial files, ${census_scanned} census files; guard 7: ${td_jobs} bridge jobs)"
