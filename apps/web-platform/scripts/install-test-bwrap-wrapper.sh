#!/usr/bin/env bash
# TEST ONLY. Write the sandbox wrapper of the real-SDK suites and the admin file that names it.
#
#   install-test-bwrap-wrapper.sh --ci          into /etc of a throwaway CI runner (root, GITHUB_ACTIONS=true)
#   install-test-bwrap-wrapper.sh --into <dir>  into <dir>, laid out as /etc (scripts/run-with-test-bwrap-wrapper.sh uses this)
#
# NEVER into /etc of a person's machine: the admin file would send their own Claude Code through a test wrapper.
set -euo pipefail

die() { echo "install-test-bwrap-wrapper: $1" >&2; exit "${2:-1}"; }

# Copy of the helper in plugins/soleur/test/test-helpers.sh.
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

app="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
case "${1:-}" in
  --ci)
    [[ "${GITHUB_ACTIONS:-}" == true && "$(id -u)" == 0 ]] \
      || die "--ci is for a CI runner, as root. Locally use scripts/run-with-test-bwrap-wrapper.sh <command>" 2
    etc=/etc
    ;;
  --into)
    [[ -d "${2:-}" ]] || die "--into needs an existing directory" 2
    etc="$(cd "$2" && pwd -P)"
    [[ "$etc" != / && "$etc" != /etc && "$etc" != /etc/* ]] || die "refusing to write into $etc" 2
    ;;
  *) die "usage: --ci | --into <dir>" 2 ;;
esac

shim="$app/infra/bwrap-shim/bwrap"
bpf="$app/infra/bwrap-userns-clone3-deny.bpf"
[[ -x "$shim" && -s "$bpf" ]] || die "the shim or its filter is missing in $app/infra"
# Both paths go through sed into a single-quoted shell string.
[[ "$app" =~ ^[A-Za-z0-9/._+-]+$ ]] || die "unsupported character in the checkout path $app"
[[ ! -e "$etc/claude-code/managed-settings.json" ]] || die "$etc/claude-code/managed-settings.json exists; not replacing it"

assert_fixture_dir "$etc"
umask 022
mkdir -p "$etc/soleur-test-bwrap" "$etc/claude-code"
sed -e "s|@SHIM@|$shim|" -e "s|@BPF@|$bpf|" "$app/test/helpers/bwrap-test-wrapper.sh" > "$etc/soleur-test-bwrap/bwrap"
chmod 0755 "$etc/soleur-test-bwrap/bwrap"
printf '{"sandbox":{"bwrapPath":"/etc/soleur-test-bwrap/bwrap"}}\n' > "$etc/claude-code/managed-settings.json"
chmod 0644 "$etc/claude-code/managed-settings.json"
echo "install-test-bwrap-wrapper: ok ($etc)"
