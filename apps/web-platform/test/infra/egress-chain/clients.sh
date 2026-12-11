#!/usr/bin/env bash
# Egress chain premise probe (PR-3b2 of #11637; CTO F6, R4, R12): every git and gh process the probe starts, by action.
# Test path only. premise-probe.mjs calls this script instead of spawning git itself, so each git process gets its
# environment from the shared fixture helper (git_fixture_env: prefix sweep of GIT_*, discovery ceiling, no system or
# global config, synthesized identity), never from the caller's.
#
# Usage: clients.sh <action> [args...]
#   setup-repo <git-root>          bare synthetic repositories <git-root>/o/r.git (one commit on main; push enabled)
#                                  and <git-root>/o/big.git (one random 20 MiB blob)
#   http-backend                   `git http-backend` as a CGI for the stub upstream (CGI variables from the caller;
#                                  PROBE_GIT_PROJECT_ROOT names the root)
#   git-ls-remote <url>
#   git-clone <url> <dest>
#   git-push <clone-dir>           one synthesized commit, pushed to origin main
#   gh-api <path>                  `gh api <path>`
#   gh-repo-view <owner/name>      `gh repo view` (GraphQL)
#
# Required environment: PROBE_FIXTURE (an absolute directory: the fixture ceiling's anchor). Optional: PROBE_CA (the
# session CA certificate the clients trust; exported as GIT_SSL_CAINFO after the sweep, which would remove it).
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../../../.." && pwd)"
# shellcheck source=../../../../../plugins/soleur/test/lib/git-fixture-env.sh
# shellcheck source=/dev/null  # resolved from REPO_ROOT at run time
source "$REPO_ROOT/plugins/soleur/test/lib/git-fixture-env.sh" || { echo "clients.sh: cannot source git-fixture-env.sh" >&2; exit 70; }

[[ $# -ge 1 ]] || { echo "usage: clients.sh <action> [args...]" >&2; exit 64; }
action="$1"; shift
[[ -n "${PROBE_FIXTURE:-}" && "$PROBE_FIXTURE" == /* ]] || { echo "clients.sh: PROBE_FIXTURE must be an absolute path" >&2; exit 64; }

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

# The CGI variables `git http-backend` reads are GIT_-prefixed and the sweep removes them: keep them across it.
cgi_root="${PROBE_GIT_PROJECT_ROOT:-}"
git_fixture_env "$PROBE_FIXTURE" || { echo "clients.sh: git_fixture_env refused $PROBE_FIXTURE" >&2; exit 70; }
if [[ -n "${PROBE_CA:-}" ]]; then export GIT_SSL_CAINFO="$PROBE_CA"; fi

case "$action" in
  setup-repo)
    [[ $# -eq 1 ]] || exit 64
    root="$1"
    bare="$root/o/r.git"
    seed="$PROBE_FIXTURE/seed"
    assert_fixture_dir "$root"
    assert_fixture_dir "$bare"
    assert_fixture_dir "$seed"
    mkdir -p "$root/o" "$seed" || exit 1
    git init -q --bare -b main "$bare" || exit 1
    git -C "$bare" config http.receivepack true || exit 1
    git init -q -b main "$seed" || exit 1
    printf 'synthesized probe fixture\n' > "$seed/README" || exit 1
    git -C "$seed" add README || exit 1
    git -C "$seed" commit -q -m "probe fixture" || exit 1
    git -C "$seed" push -q "$bare" main || exit 1
    # o/big.git: one incompressible 20 MiB blob, so a clone's upload-pack response is larger than 16 MiB (CTO Q7 row).
    big="$root/o/big.git"
    bigseed="$PROBE_FIXTURE/bigseed"
    assert_fixture_dir "$big"
    assert_fixture_dir "$bigseed"
    mkdir -p "$bigseed" || exit 1
    git init -q --bare -b main "$big" || exit 1
    git init -q -b main "$bigseed" || exit 1
    head -c 20971520 /dev/urandom > "$bigseed/blob.bin" || exit 1
    git -C "$bigseed" add blob.bin || exit 1
    git -C "$bigseed" commit -q -m "probe large fixture" || exit 1
    git -C "$bigseed" push -q "$big" main || exit 1
    ;;
  http-backend)
    [[ -n "$cgi_root" ]] || { echo "clients.sh: PROBE_GIT_PROJECT_ROOT is required" >&2; exit 64; }
    export GIT_PROJECT_ROOT="$cgi_root" GIT_HTTP_EXPORT_ALL=1
    exec git http-backend
    ;;
  git-ls-remote)
    [[ $# -eq 1 ]] || exit 64
    exec git ls-remote "$1"
    ;;
  git-clone)
    [[ $# -eq 2 ]] || exit 64
    exec git clone -q "$1" "$2"
    ;;
  git-push)
    [[ $# -eq 1 ]] || exit 64
    printf 'probe push %s\n' "$(date +%s%N)" > "$1/pushed" || exit 1
    git -C "$1" add pushed || exit 1
    git -C "$1" commit -q -m "probe push" || exit 1
    exec git -C "$1" push -q origin main
    ;;
  gh-api)
    [[ $# -eq 1 ]] || exit 64
    exec gh api "$1"
    ;;
  gh-repo-view)
    [[ $# -eq 1 ]] || exit 64
    exec gh repo view "$1" --json name
    ;;
  *)
    echo "clients.sh: unknown action $action" >&2
    exit 64
    ;;
esac
