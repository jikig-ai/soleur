#!/usr/bin/env bash
# write-ssh-config.sh -- the cf-tunnel-ssh-bridge's ONLY ssh_config writer (J-a, #12867, ADR-327).
#
#   write-ssh-config.sh --holder <web-N|bastion> --ci-key <file> --out <file>
#                       [--git-data-key <file> --git-data-pin <file>]
#                       [--allowed-hosts <csv> | --rehearsal-via web-2]
#   write-ssh-config.sh --print-jump-port
#   write-ssh-config.sh --print-web-targets     (one "<target> <private-ip> <forward-port>" per web host)
#
# REHEARSAL (J-b1, #12867, plan U2): `--rehearsal-via web-2`, accepted only with `--holder bastion`, emits the same
# config with only the jump block changed -- HostName 10.0.1.70, Port 22, `ProxyJump via-web-2` -- and two hop aliases
# written right after it: `via-entry` (today's web-1 jump block: 127.0.0.1:<jump port>, web-1's login, alias and pin)
# and `via-web-2` (web-2's login, alias and pin at its private address, `ProxyJump via-entry`). Each hop alias has one
# name and no address, so it never matches a target pattern; both reuse the web-1/web-2 pins the target rows already
# write. The bastion only accepts the tunnel connector's address (web-2), so this is how a holder-web-1 world proves
# the bastion hop before J-b2 flips it. Only jump-dial-probe.yml passes the flag (census: test-no-tofu-ssh.sh), into
# a second file; the bridge's own config never carries it. Without the flag the output is J-a's golden, byte for byte.
#
# Its callers are the bridge's "Generate the jump ssh_config" step (R8) and jump-dial-probe.yml (--print-web-targets,
# and the rehearsal config above); Guard 2
# (tests/scripts/test-no-tofu-ssh.sh) keeps every other site from writing a raw dial.
#
# WHAT IT EMITS, in this order (ssh_config is first-match, so the order is the contract):
#   1. `Host jump <holder> <holder-ip>` -- 127.0.0.1:<jump port> (cloudflared's listener), the holder's
#      login, host-key alias, algorithm and pin. The holder's own target is an ALIAS of this block, so
#      there is no self-hop (R1): with holder web-1, `web-1` and web-1's private address resolve here.
#   2. `Host <t> <t-ip>` per non-holder target -- `ProxyJump jump`, port 22, its own login, alias,
#      algorithm and pin, `ClearAllForwardings yes`. On `Host jump`, `ClearAllForwardings yes` is
#      emitted only when `--allowed-hosts` is set (bash mode, where no `-L` forwards are opened;
#      ProxyJump `-W` stdio forwarding is unaffected); omitted without `--allowed-hosts` because
#      ClearAllForwardings clears command-line `-L` forwards that Terraform mode needs.
#   3. A final `Host *` so no unlisted host falls through to ssh's defaults. It sets NO IdentityFile,
#      CertificateFile or HostKeyAlias: identity files ACCUMULATE across matching blocks, so an identity
#      here would be offered to every host.
#   git-data is emitted only when --git-data-pin is given. With a pin and no key (the probe), its block
#   sets `IdentityFile none`, `PubkeyAuthentication no` and `PreferredAuthentications none`, so no key
#   is ever offered to git-data.
#
# PINS. Every hop's pin goes through write-known-hosts.sh (next to this file), one call per alias, into
# <out>.known_hosts. The bastion pin is read ONLY when the holder is the bastion, so the header-only draft
# pin (T2 hold) breaks nothing that runs while the holder is web-1. A refusal anywhere fails this script
# with NOTHING written: both files are built in a scratch directory next to <out> and moved into place
# last. Paths must match ^/[A-Za-z0-9/_.-]+$ (the config is consumed as `ssh -F <out>` and the values
# land in ssh_config, where a space or `%` would split or expand). <out> is left mode 0600.
#
# Guard 1 (write-ssh-config.test.sh) asserts what `ssh -G -F <out>` RESOLVES per host, and cross-checks
# every constant in the two tables below against its defining source.
set -euo pipefail

# The jump listener: cloudflared's local port, today's 2222 (kept so the tests and comments that pin it
# stay true). Defined here once; the bridge reads it with --print-jump-port.
JUMP_PORT=2222

# The holder set (Ruled by CTO agent, 2026-12-08, D4) is tunnel.tf's local.jump_role_private_ips keys: every web host
# plus "bastion". A WEB holder is any row of the target table below with a forward port (every web host; git-data has
# none and is never a holder), and takes its login, alias, algorithm, pin and address from that row. The bastion,
# which is no target, has the one row of this table. Anything else is holder_unknown.
#   holder | User | HostKeyAlias | HostKeyAlgorithms | pin (repo-relative) | private address
HOLDERS=(
  "bastion|soleur-jump|bastion|ssh-ed25519|apps/web-platform/infra/bastion-ssh-host-key.pub|10.0.1.70"
)
# ONE target table. Keys == variables.tf web_hosts keys + git-data (Guard 1 row C6).
#   target | private address | User | HostKeyAlgorithms | pin (repo-relative, or @git-data-pin) | forward port
# The forward port is the runner-local -L port the bridge's Terraform mode opens for a non-holder web
# host (git-data has none: Terraform never dials it).
TARGETS=(
  "web-1|10.0.1.10|root|ecdsa-sha2-nistp256|apps/web-platform/infra/web-1-ssh-host-key.pub|2231"
  "web-2|10.0.1.11|root|ecdsa-sha2-nistp256|apps/web-platform/infra/web-2-ssh-host-key.pub|2232"
  "git-data|10.0.1.20|root|ssh-ed25519|@git-data-pin|-"
)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
WRITER="$SCRIPT_DIR/write-known-hosts.sh"
PATH_RE='^/[A-Za-z0-9/_.-]+$'

die() {
  printf '::error title=write-ssh-config::verdict=ssh_config_refused reason=%s\n' "$1"
  printf 'write-ssh-config: refused (%s): %s\n' "$1" "$2" >&2
  exit 1
}

# The fixture-dir assertion, byte-equal to the canonical definition in
# plugins/soleur/test/test-helpers.sh (plugins/soleur/test/fixture-dir-operand-assert.test.sh
# compares every tracked copy against it). Copied rather than sourced: this runs in CI from the
# action directory. It backs safe_path before every write, rm and mv (exit 2 on a relative path).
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

safe_path() {
  [[ "$1" =~ $PATH_RE ]] || return 1
  case "$1" in */../*|*/..|*/./*|*/.|*//*|/proc/*|/sys/*|/dev/*) return 1 ;; esac
  return 0
}

case "${1:-}" in
  --print-jump-port)
    [[ $# -eq 1 ]] || die usage "--print-jump-port takes no other argument"
    printf '%s\n' "$JUMP_PORT"; exit 0 ;;
  --print-web-targets)
    [[ $# -eq 1 ]] || die usage "--print-web-targets takes no other argument"
    for row in "${TARGETS[@]}"; do
      IFS='|' read -r t ip _u _a _p fwd <<<"$row"
      [[ "$fwd" == - ]] || printf '%s %s %s\n' "$t" "$ip" "$fwd"
    done
    exit 0 ;;
esac

holder="" ci_key="" out="" gd_key="" gd_pin=""
rehearsal=""
allowed_hosts_csv=""
allowed_hosts_set=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --holder|--ci-key|--out|--git-data-key|--git-data-pin|--rehearsal-via|--allowed-hosts)
      [[ $# -ge 2 ]] || die usage "$1 needs a value"
      case "$1" in
        --holder) holder="$2" ;; --ci-key) ci_key="$2" ;; --out) out="$2" ;;
        --git-data-key) gd_key="$2" ;; --git-data-pin) gd_pin="$2" ;;
        --rehearsal-via) rehearsal="$2" ;;
        --allowed-hosts)
          [[ "$allowed_hosts_set" == 0 ]] || die allowed_hosts_duplicate "--allowed-hosts may be given at most once"
          allowed_hosts_csv="$2"
          allowed_hosts_set=1 ;;
      esac
      shift 2 ;;
    *) die usage "unknown argument (want --holder --ci-key --out [--git-data-key --git-data-pin] [--allowed-hosts <csv> | --rehearsal-via web-2])" ;;
  esac
done

H_ROW=""
for row in "${HOLDERS[@]}"; do [[ "${row%%|*}" == "$holder" ]] && H_ROW="$row"; done
if [[ -n "$H_ROW" ]]; then
  IFS='|' read -r _h H_USER H_ALIAS H_ALG H_PIN H_IP <<<"$H_ROW"
else
  for row in "${TARGETS[@]}"; do
    IFS='|' read -r t ip user alg pinf fwd <<<"$row"
    [[ "$t" == "$holder" && "$fwd" != - ]] || continue
    H_ROW="$row"; H_USER="$user"; H_ALIAS="$t"; H_ALG="$alg"; H_PIN="$pinf"; H_IP="$ip"
  done
fi
[[ -n "$H_ROW" ]] || die holder_unknown "--holder must be bastion or a web target of the target table (a forward port; git-data is never a holder)"

# The rehearsal's two hops, from the target table: the entry is web-1 (the tunnel's landing while the holder is
# web-1; the bridge refuses any other server-ip), the second hop is the bastion's one admitted source.
E_USER="" E_ALG="" V_IP="" V_USER="" V_ALG=""
if [[ -n "$rehearsal" ]]; then
  [[ "$rehearsal" == web-2 ]] || die rehearsal_via_invalid "--rehearsal-via takes only web-2 (the bastion's one admitted source)"
  [[ "$holder" == bastion ]] || die rehearsal_holder_not_bastion "--rehearsal-via is accepted only with --holder bastion"
  for row in "${TARGETS[@]}"; do
    IFS='|' read -r t ip user alg _pinf _fwd <<<"$row"
    [[ "$t" == web-1 ]] && { E_USER="$user"; E_ALG="$alg"; }
    [[ "$t" == "$rehearsal" ]] && { V_IP="$ip"; V_USER="$user"; V_ALG="$alg"; }
  done
  [[ -n "$E_USER" && -n "$V_IP" ]] || die rehearsal_via_invalid "the target table lacks web-1 or $rehearsal"
fi

safe_path "$out" || die out_path_invalid "--out must match $PATH_RE with no dot or empty segment"
safe_path "$ci_key" || die ci_key_path_invalid "--ci-key must match $PATH_RE"
[[ -f "$ci_key" && -r "$ci_key" ]] || die ci_key_unreadable "--ci-key is missing or unreadable"
if [[ -n "$gd_key" && -z "$gd_pin" ]]; then
  die git_data_pin_absent "--git-data-key without --git-data-pin would dial git-data unpinned"
fi
if [[ -n "$gd_key" ]]; then
  safe_path "$gd_key" || die git_data_key_path_invalid "--git-data-key must match $PATH_RE"
  [[ -f "$gd_key" && -r "$gd_key" ]] || die git_data_key_unreadable "--git-data-key is missing or unreadable"
fi
if [[ -n "$gd_pin" ]]; then
  safe_path "$gd_pin" || die git_data_pin_path_invalid "--git-data-pin must match $PATH_RE"
fi
declare -A ALLOWED_HOSTS=()
if [[ "$allowed_hosts_set" == 1 ]]; then
  [[ -z "$rehearsal" ]] || die allowed_hosts_rehearsal_conflict "--allowed-hosts cannot be combined with --rehearsal-via"
  [[ -n "$allowed_hosts_csv" ]] || die allowed_hosts_empty "--allowed-hosts must be a non-empty comma-separated list of targets"
  if [[ "$allowed_hosts_csv" == *$'\n'* || "$allowed_hosts_csv" == *$'\r'* ]]; then
    die allowed_hosts_unknown "--allowed-hosts must be single-line"
  fi
  if [[ "$allowed_hosts_csv" == ,* || "$allowed_hosts_csv" == *, || "$allowed_hosts_csv" == *,,* ]]; then
    die allowed_hosts_empty_token "--allowed-hosts contains an empty entry"
  fi
  declare -A KNOWN_TARGETS=()
  for row in "${TARGETS[@]}"; do
    IFS='|' read -r _kt _ <<<"$row"
    KNOWN_TARGETS["$_kt"]=1
  done
  IFS=',' read -ra _ah_tokens <<<"$allowed_hosts_csv"
  for _tok in "${_ah_tokens[@]}"; do
    [[ -n "$_tok" ]] || die allowed_hosts_empty_token "--allowed-hosts contains an empty entry"
    [[ -n "${KNOWN_TARGETS[$_tok]:-}" ]] || die allowed_hosts_unknown "--allowed-hosts token '$_tok' is not a known target (bastion/jump are not targets)"
    [[ -z "${ALLOWED_HOSTS[$_tok]:-}" ]] || die allowed_hosts_duplicate_target "--allowed-hosts repeats target '$_tok'"
    ALLOWED_HOSTS["$_tok"]=1
  done
  if [[ -n "${ALLOWED_HOSTS[git-data]:-}" && -z "$gd_pin" ]]; then
    die allowed_hosts_git_data_pin_absent "--allowed-hosts includes git-data without --git-data-pin"
  fi
  if [[ ( -n "$gd_pin" || -n "$gd_key" ) && -z "${ALLOWED_HOSTS[git-data]:-}" ]]; then
    die allowed_hosts_git_data_excluded "--git-data-pin/--git-data-key given without git-data in --allowed-hosts"
  fi
fi
[[ ! -L "$out" ]] || die out_symlink "--out is a symlink"
[[ ! -L "$out.known_hosts" ]] || die out_symlink "--out.known_hosts is a symlink"

# Hybrid-PQ-first KexAlgorithms filtered against the local ssh binary (#13771, CTO Ruling T3).
# Runs after argument/path validation and before creating scratch or writing any file; fails closed
# if the local ssh supports none of the three hybrid-PQ algorithms.
KEX_ALGORITHMS=""
resolve_kex_algorithms() {
  local ssh_bin="${WRITE_SSH_CONFIG_SSH:-ssh}" raw kex_list="" has_pq=0 alg
  raw="$("$ssh_bin" -Q kex </dev/null 2>/dev/null || true)"
  raw="$(tr -d '\r' <<<"$raw")"
  for alg in \
    mlkem768x25519-sha256 \
    sntrup761x25519-sha512 \
    sntrup761x25519-sha512@openssh.com \
    curve25519-sha256 \
    curve25519-sha256@libssh.org; do
    if grep -qxF -- "$alg" <<<"$raw"; then
      kex_list="${kex_list:+$kex_list,}$alg"
      case "$alg" in
        mlkem768x25519-sha256|sntrup761x25519-sha512|sntrup761x25519-sha512@openssh.com) has_pq=1 ;;
      esac
    fi
  done
  if [[ "$has_pq" -ne 1 ]]; then
    die kex_pq_unavailable "local ssh supports no hybrid PQ KEX algorithm"
  fi
  KEX_ALGORITHMS="$kex_list"
}
resolve_kex_algorithms

KH="$out.known_hosts"
SCRATCH="$(mktemp -d "$out.d.XXXXXXXX")" || die write_failed "cannot create a scratch directory next to --out"
assert_fixture_dir "$SCRATCH"
trap 'chmod -R u+w "$SCRATCH" 2>/dev/null; rm -rf "$SCRATCH"' EXIT
safe_path "$SCRATCH" || die write_failed "the scratch directory path is not path-safe"

# pin <alias> <pin-file>: one validated known_hosts line through the shared writer.
# The writer's success line stays quiet; on a refusal its `::error ... alias=<a> reason=<r>` annotation is re-printed.
pin() {
  local o rc=0
  o="$(bash "$WRITER" "$1" "$2" "$SCRATCH/kh")" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    printf '%s\n' "$o" | grep -E '^::error' || true
    die pin_refused "write-known-hosts.sh refused the $1 pin (its annotation above names the alias and reason)"
  fi
}

# Every jump and target block carries these (Guard 1's per-host rows).
# Keepalive 30 s x 6 = 180 s of silence before ssh drops a hop (review 2026-12-08, K): the pre-J-a Terraform
# forward used 30 x 6, and a 60 s budget would cut a luks cutover or remote-exec through a 60-180 s stall.
common() { # <user> <alias> <alg> <identity>
  printf '  User %s\n' "$1"
  printf '  IdentityFile %s\n' "$4"
  printf '  IdentitiesOnly yes\n  IdentityAgent none\n  BatchMode yes\n'
  printf '  StrictHostKeyChecking yes\n  UserKnownHostsFile %s\n  GlobalKnownHostsFile /dev/null\n' "$KH"
  printf '  %s\n' 'UpdateHostKeys no' 'KnownHostsCommand none'
  printf '  HostKeyAlias %s\n  HostKeyAlgorithms %s\n' "$2" "$3"
  printf '  KexAlgorithms %s\n' "$KEX_ALGORITHMS"
  printf '  ForwardAgent no\n  PermitLocalCommand no\n  ControlMaster no\n  ControlPath none\n  CheckHostIP no\n'
  printf '  ServerAliveInterval 30\n  ServerAliveCountMax 6\n  ConnectTimeout 15\n'
}

emit_config() {
  local row t ip user alg pinf _fwd ident
  if [[ -z "$rehearsal" ]]; then
    printf '# Generated by .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh (holder %s). Do not edit.\n\n' "$holder"
    printf 'Host jump %s %s\n  HostName 127.0.0.1\n  Port %s\n' "$holder" "$H_IP" "$JUMP_PORT"
    if [[ "$allowed_hosts_set" == 1 ]]; then
      printf '  ClearAllForwardings yes\n'
    fi
    common "$H_USER" "$H_ALIAS" "$H_ALG" "$ci_key"
  else
    printf '# Generated by .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh (holder %s, rehearsal via %s). Do not edit.\n\n' "$holder" "$rehearsal"
    printf 'Host jump %s %s\n  HostName %s\n  Port 22\n  ProxyJump via-%s\n' "$holder" "$H_IP" "$H_IP" "$rehearsal"
    common "$H_USER" "$H_ALIAS" "$H_ALG" "$ci_key"
    printf '\nHost via-entry\n  HostName 127.0.0.1\n  Port %s\n' "$JUMP_PORT"
    common "$E_USER" web-1 "$E_ALG" "$ci_key"
    printf '\nHost via-%s\n  HostName %s\n  Port 22\n  ProxyJump via-entry\n  ClearAllForwardings yes\n' "$rehearsal" "$V_IP"
    common "$V_USER" "$rehearsal" "$V_ALG" "$ci_key"
  fi
  for row in "${TARGETS[@]}"; do
    IFS='|' read -r t ip user alg pinf _fwd <<<"$row"
    [[ "$t" == "$holder" ]] && continue
    [[ "$allowed_hosts_set" == 1 && -z "${ALLOWED_HOSTS[$t]:-}" ]] && continue
    [[ "$pinf" == @git-data-pin && -z "$gd_pin" ]] && continue
    ident="$ci_key"
    [[ "$t" == git-data ]] && ident="${gd_key:-none}"
    printf '\nHost %s %s\n  HostName %s\n  Port 22\n  ProxyJump jump\n  ClearAllForwardings yes\n' "$t" "$ip" "$ip"
    if [[ "$ident" == none ]]; then
      printf '  PreferredAuthentications none\n  PubkeyAuthentication no\n'
    fi
    common "$user" "$t" "$alg" "$ident"
  done
  # An unlisted host is checked against the same pins, by its own name, so it fails closed (no pin is
  # keyed by anything but an alias). Each directive is its own printf argument, so the no-TOFU text
  # guard (tests/scripts/test-no-tofu-ssh.sh) reads a bare value, never one followed by an escape.
  printf '\nHost *\n'
  printf '  %s\n' 'ProxyCommand none' 'KnownHostsCommand none' 'RemoteCommand none' 'LocalCommand none'
  printf '  %s\n' 'StrictHostKeyChecking yes' 'BatchMode yes'
  printf '  UserKnownHostsFile %s\n' "$KH"
  printf '  %s\n' 'GlobalKnownHostsFile /dev/null'
  printf '  KexAlgorithms %s\n' "$KEX_ALGORITHMS"
  printf '  UpdateHostKeys no\n  ForwardAgent no\n  PermitLocalCommand no\n  ControlPath none\n'
}

# Pins first (any refusal stops here with nothing in place), holder before targets.
pin "$H_ALIAS" "$REPO_ROOT/$H_PIN"
for row in "${TARGETS[@]}"; do
  IFS='|' read -r t _ip _user _alg pinf _fwd <<<"$row"
  [[ "$t" == "$holder" ]] && continue
  [[ "$allowed_hosts_set" == 1 && -z "${ALLOWED_HOSTS[$t]:-}" ]] && continue
  if [[ "$pinf" == @git-data-pin ]]; then
    [[ -n "$gd_pin" ]] || continue
    pin "$t" "$gd_pin"
  else
    pin "$t" "$REPO_ROOT/$pinf"
  fi
done

assert_fixture_dir "$SCRATCH"
assert_fixture_dir "$KH"
assert_fixture_dir "$out"
( umask 077; emit_config > "$SCRATCH/cfg" ) || die write_failed "cannot write the config"
chmod 0600 "$SCRATCH/cfg"
mv -f "$SCRATCH/kh" "$KH" || die write_failed "cannot move the known_hosts into place"
mv -f "$SCRATCH/cfg" "$out" || die write_failed "cannot move the config into place"
printf 'write-ssh-config: holder=%s config=%s known_hosts=%s%s\n' "$holder" "$out" "$KH" "${rehearsal:+ rehearsal_via=$rehearsal}"
