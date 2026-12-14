#!/usr/bin/env bash
# Reproducible keyward-host build (slice B plan R5/D5, ADR-341 amendment 2026-12-10).
#
#   build.sh [--check [--host-arch-only]] [--verified-toolchain] [--out DIR]
#
# Release mode (no --check) refuses an empty, malformed or test recipient slot and
# implies --verified-toolchain. --check builds with testdata/recipient-test.txt
# instead (CI's reproducibility comparison); --host-arch-only (check builds only)
# skips the other architecture. --verified-toolchain requires GOROOT to be exactly
# $GOMODCACHE/golang.org/toolchain@v0.0.1-<go.mod version>.<hostos>-<hostarch>,
# the module GOTOOLCHAIN=go1.N.P downloads, never a preinstalled copy, with GOSUMDB
# and GOPROXY at their sum.golang.org / proxy.golang.org defaults. That checks the
# running toolchain sits where GOTOOLCHAIN downloads it; the path is under the
# caller's GOMODCACHE, so it is a setup check, not a proof of origin. The download
# was checked against sum.golang.org only if the module cache was empty at the time
# (CI's repro job: setup-go cache off). A verified build also uses a fresh GOCACHE.
# Where release builds run (D5, as amended by B-2 C6): only in keyward-host.yml's
# repro job, once recipient.txt is filled, on both runner images, with cache off,
# GOPROXY/GOSUMDB explicit and --verified-toolchain implied. The publish job builds
# nothing: it downloads the ubuntu-24.04 repro artifacts and runs sha256sum -c
# against the committed keyward-host.sha256 before any release call, so the bytes
# it publishes are the bytes the pin names. The pin file is this script's release
# stdout minus the `out` line.
# Only git-tracked files are built: untracked .go, go.work or default.pgo files in
# the tree never reach the compiler.
# After building, the host-arch binary's own `info` must agree with the mode
# (recipient_present, check_build, recipient_sha256) before anything is written.
# Output goes only to a temp dir or --out, never under apps/keyward/ (keyward-admin
# deploy refuses a dirty or ignored path there).
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
KEYWARD_ROOT=$(realpath "$HERE/..")
TEST_RECIPIENT_SHA=62a05e73540233503c0f56167e87cef3a0b10b6a3f498743a498c8a0527b68f8

die() { echo "build.sh: $*" >&2; exit 2; }
under_keyward() { case "$1/" in "$KEYWARD_ROOT"/*) return 0 ;; esac; return 1; }

check=0 verified=0 host_only=0 out=""
while (($#)); do
  case "$1" in
    --check) check=1 ;;
    --verified-toolchain) verified=1 ;;
    --host-arch-only) host_only=1 ;;
    --out) [[ $# -ge 2 ]] || die "--out needs a directory"; out=$2; shift ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done
((check || !host_only)) || die "--host-arch-only is a --check option (a release builds every architecture)"
# A release is never built on an unverified toolchain.
((check)) || verified=1

# Paths first: nothing below may create a directory under apps/keyward/.
if [[ -n "$out" ]]; then
  out=$(realpath -m "$out")
  ! under_keyward "$out" || die "refusing to write under apps/keyward/ ($out)"
fi
tmp_base=$(realpath -m "${RUNNER_TEMP:-${TMPDIR:-/tmp}}")
! under_keyward "$tmp_base" || die "refusing a temp dir under apps/keyward/ ($tmp_base)"

# printenv, not ${!v}: an indirect expansion reads as a credential binding to
# lint-shell-trace-credential-refusal, and nothing here is a credential.
for v in GONOSUMDB GONOPROXY GOINSECURE GOPRIVATE GOEXPERIMENT GOFLAGS GOWORK GOFIPS140 GOCACHEPROG; do
  [[ -z "$(printenv "$v" || true)" ]] || die "refusing to build with $v set (unverified modules or a non-reproducible build)"
done
[[ "${GOSUMDB:-}" != "off" ]] || die "refusing to build with GOSUMDB=off"

# The slot: exactly the recipient plus at most one trailing newline. This shape
# check gives each refusal its own message before any compile. It does not parse
# the recipient; the built binary's `info` (below) does.
# read_slot sets $slot (not a command substitution: that would strip every
# trailing newline, and a second one must read as malformed).
read_slot() { slot=$(cat "$1"; printf x); slot=${slot%x}; slot=${slot%$'\n'}; }
check_slot() {
  [[ -s "$1" ]] || { echo "empty"; return; }
  read_slot "$1"
  if [[ ${#slot} -ne 1959 || ! "$slot" =~ ^age1pq1[02-9ac-hj-np-z]+$ ]]; then echo "malformed"; return; fi
  if [[ $(printf '%s' "$slot" | sha256sum | cut -d' ' -f1) == "$TEST_RECIPIENT_SHA" ]]; then echo "test"; return; fi
  echo "ok"
}

if ((check)); then
  slot_src="$HERE/testdata/recipient-test.txt"
  [[ $(check_slot "$slot_src") == test ]] || die "--check: testdata/recipient-test.txt is not the deny-listed test recipient"
else
  slot_src="$HERE/recipient.txt"
  case $(check_slot "$slot_src") in
    ok) ;;
    empty) die "recipient.txt is empty: B-2 commits the operator's recipient before any release build" ;;
    malformed) die "recipient.txt is malformed (want age1pq1 + 1952 bech32 characters and at most one newline)" ;;
    test) die "recipient.txt holds the test recipient; refusing a release build" ;;
  esac
fi
read_slot "$slot_src"
slot_sha=$(printf '%s' "$slot" | sha256sum | cut -d' ' -f1)

# The toolchain: these checks follow the slot checks, so a bad slot is named first.
if ((verified)); then
  [[ -z "${GOSUMDB:-}" || "$GOSUMDB" == "sum.golang.org" ]] \
    || die "--verified-toolchain: GOSUMDB must be unset or exactly sum.golang.org (got '$GOSUMDB')"
  [[ -z "${GOPROXY:-}" || "$GOPROXY" == "https://proxy.golang.org" ]] \
    || die "--verified-toolchain: GOPROXY must be unset or exactly https://proxy.golang.org (got '$GOPROXY')"
fi

# GOENV=off: no user go.env (GOFLAGS, GOEXPERIMENT, GOPROXY, ...)
# reaches any go call below. GOROOT unset: go finds its own root, so the
# --verified-toolchain comparison reads the toolchain actually running.
export GOENV=off GOWORK=off
unset GOROOT
export GOTOOLCHAIN="${GOTOOLCHAIN:-local}" \
  GOPROXY="${GOPROXY:-https://proxy.golang.org}" GOSUMDB="${GOSUMDB:-sum.golang.org}"
command -v go >/dev/null || die "go is not installed"
cd "$HERE"
want_go=$(awk '$1=="go"{print "go"$2; exit}' go.mod)
[[ "$want_go" =~ ^go1\.[0-9]+\.[0-9]+$ ]] || die "go.mod must name the full patch version (got '$want_go')"
have_go=$(go env GOVERSION)
[[ "$have_go" == "$want_go" ]] || die "toolchain $have_go, go.mod pins $want_go"
mapfile -t genv < <(go env GOROOT GOMODCACHE GOHOSTOS GOHOSTARCH)
((${#genv[@]} == 4)) || die "go env GOROOT GOMODCACHE GOHOSTOS GOHOSTARCH failed"
goroot=${genv[0]} modcache=${genv[1]} hostos=${genv[2]} hostarch=${genv[3]}
if ((verified)); then
  want_root="$modcache/golang.org/toolchain@v0.0.1-$want_go.$hostos-$hostarch"
  why="--verified-toolchain"
  ((check)) || why="--verified-toolchain (implied by a release build)"
  [[ "$goroot" == "$want_root" ]] \
    || die "$why: GOROOT $goroot is not the module-verified toolchain $want_root (run with GOTOOLCHAIN=$want_go on an empty module cache)"
fi
case "$hostarch" in
  amd64 | arm64) ;;
  *) die "host architecture $hostarch cannot run the built binary's info check" ;;
esac
arches=(amd64 arm64)
if ((host_only)); then arches=("$hostarch"); fi

# Build from a copy of the tracked files so the tracked slot is never touched;
# -trimpath makes the copy's location irrelevant to the bytes.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY TAR_OPTIONS # tar reads TAR_OPTIONS
git -C "$HERE" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "build from a git checkout (only tracked files are built)"
work=$(mktemp -d "$tmp_base/keyward-host-build.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/src" "$work/bin"
git -C "$HERE" ls-files -z -- . ':!:testdata/census-bypass' | tar -C "$HERE" --null -T - -cf - | tar -C "$work/src" -xf -
cp "$slot_src" "$work/src/recipient.txt"
if ((verified)); then export GOCACHE="$work/cache"; fi

cd "$work/src"
export CGO_ENABLED=0 GOOS=linux GOAMD64=v1 GOARM64=v8.0
go mod verify >&2
for arch in "${arches[@]}"; do
  GOARCH=$arch GOFLAGS="-mod=readonly -trimpath -buildvcs=false -pgo=off" \
    go build -ldflags "-s -w -buildid=" -o "$work/bin/keyward-host-linux-$arch" .
done

# info parses the embedded slot with the built binary's own code and reports
# recipient_present, check_build and recipient_sha256. It shows what that parse
# returns when info runs; it does not run enroll or encrypt anything.
info=$(env -i PATH=/usr/bin:/bin "$work/bin/keyward-host-linux-$hostarch" info) \
  || die "the built binary's info failed"
want_check=false
if ((check)); then want_check=true; fi
for want in '"recipient_present":true' "\"check_build\":$want_check" "\"recipient_sha256\":\"$slot_sha\""; do
  [[ "$info" == *"$want"* ]] || die "the built binary's info does not report $want: $info"
done

if [[ -z "$out" ]]; then
  out=$(mktemp -d "$tmp_base/keyward-host.XXXXXX")
fi
mkdir -p "$out"
cd "$work/bin"
for arch in "${arches[@]}"; do cp "keyward-host-linux-$arch" "$out/"; done
cd "$out"
for arch in "${arches[@]}"; do sha256sum "keyward-host-linux-$arch"; done
echo "recipient_sha256 $slot_sha"
echo "out $out"
