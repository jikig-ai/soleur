#!/usr/bin/env bash
# Reproducible keyward-host build (slice B plan R5/D5, ADR-341 amendment 2026-12-10).
#
#   build.sh [--check] [--verified-toolchain] [--out DIR]
#
# Release mode refuses an empty, malformed or test recipient slot. --check builds
# with testdata/recipient-test.txt instead (CI's reproducibility comparison).
# --verified-toolchain requires GOROOT to be the golang.org/toolchain module that
# GOTOOLCHAIN=go1.N.P downloaded and verified against sum.golang.org (never a
# preinstalled copy). Output goes only to a temp dir or --out, never under
# apps/keyward/ (keyward-admin deploy refuses a dirty or ignored path there).
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_KEYWARD=$(cd "$HERE/.." && pwd)
TEST_RECIPIENT_SHA=62a05e73540233503c0f56167e87cef3a0b10b6a3f498743a498c8a0527b68f8

die() { echo "build.sh: $*" >&2; exit 2; }

check=0 verified=0 out=""
while (($#)); do
  case "$1" in
    --check) check=1 ;;
    --verified-toolchain) verified=1 ;;
    --out) [[ $# -ge 2 ]] || die "--out needs a directory"; out=$2; shift ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done

# printenv, not ${!v}: an indirect expansion reads as a credential binding to
# lint-shell-trace-credential-refusal, and nothing here is a credential.
for v in GONOSUMDB GONOSUMCHECK GOINSECURE GOPRIVATE GOEXPERIMENT GOFLAGS GOWORK; do
  [[ -z "$(printenv "$v" || true)" ]] || die "refusing to build with $v set (unverified modules or a non-reproducible build)"
done
[[ "${GOSUMDB:-}" != "off" ]] || die "refusing to build with GOSUMDB=off"
command -v go >/dev/null || die "go is not installed"

want_go=$(awk '$1=="go"{print "go"$2; exit}' "$HERE/go.mod")
[[ "$want_go" =~ ^go1\.[0-9]+\.[0-9]+$ ]] || die "go.mod must name the full patch version (got '$want_go')"
have_go=$(go env GOVERSION)
[[ "$have_go" == "$want_go" ]] || die "toolchain $have_go, go.mod pins $want_go"
if ((verified)); then
  goroot=$(go env GOROOT)
  [[ "$goroot" == */golang.org/toolchain@v0.0.1-"$want_go".* ]] \
    || die "--verified-toolchain: GOROOT $goroot is not the module-verified golang.org/toolchain $want_go"
fi

# The slot: exactly the recipient plus at most one trailing newline.
check_slot() {
  local f=$1 s
  [[ -s "$f" ]] || { echo "empty"; return; }
  s=$(cat "$f"; printf x); s=${s%x}; s=${s%$'\n'}
  if [[ ${#s} -ne 1959 || ! "$s" =~ ^age1pq1[02-9ac-hj-np-z]+$ ]]; then echo "malformed"; return; fi
  if [[ $(printf '%s' "$s" | sha256sum | cut -d' ' -f1) == "$TEST_RECIPIENT_SHA" ]]; then echo "test"; return; fi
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

if [[ -z "$out" ]]; then
  out=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/keyward-host.XXXXXX")
fi
out=$(realpath -m "$out")
case "$out/" in
  "$(realpath "$REPO_KEYWARD")"/*) die "refusing to write under apps/keyward/ ($out)" ;;
esac
mkdir -p "$out"

# Build from a copy so the tracked slot is never touched; -trimpath makes the
# copy's location irrelevant to the bytes.
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/keyward-host-src.XXXXXX")
trap 'rm -rf "$work"' EXIT
tar -C "$HERE" --exclude='./testdata/census-bypass' -cf - . | tar -C "$work" -xf -
cp "$slot_src" "$work/recipient.txt"

cd "$work"
export GOTOOLCHAIN="${GOTOOLCHAIN:-local}" CGO_ENABLED=0 GOOS=linux GOAMD64=v1 GOARM64=v8.0 \
  GOPROXY="${GOPROXY:-https://proxy.golang.org}" GOSUMDB="${GOSUMDB:-sum.golang.org}"
go mod verify >&2
for arch in amd64 arm64; do
  GOARCH=$arch GOFLAGS="-mod=readonly -trimpath -buildvcs=false" \
    go build -ldflags "-s -w -buildid=" -o "$out/keyward-host-linux-$arch" .
done
cd "$out"
sha256sum keyward-host-linux-amd64 keyward-host-linux-arm64
s=$(cat "$slot_src"; printf x); s=${s%x}; s=${s%$'\n'}
echo "recipient_sha256 $(printf '%s' "$s" | sha256sum | cut -d' ' -f1)"
echo "out $out"
