#!/usr/bin/env bash
# build.sh refusals and --check behaviour (slice B plan AC7), run on a copy of the
# module so the tracked slot is never edited. Needs go; test.sh gates that.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
ko() { fail=$((fail + 1)); echo "FAIL $1" >&2; }

# Instrument self-test: both counters must move before any verdict is trusted.
ok "instrument self-test" >/dev/null; ko "instrument self-test" 2>/dev/null
if ((pass != 1 || fail != 1)); then printf 'build.test.sh: instrument broken\n' >&2; exit 1; fi
pass=0 fail=0

tmp=$(mktemp -d "${TMPDIR:-/tmp}/kh-build-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mod="$tmp/host"
mkdir -p "$mod"
tar -C "$HERE" -cf - . | tar -C "$mod" -xf -
out="$tmp/out"

expect_refusal() { # name, needle, env..., -- args
  local name=$1 needle=$2; shift 2
  local envs=() ; while [[ $1 != -- ]]; do envs+=("$1"); shift; done; shift
  local log="$tmp/log" rc
  env "${envs[@]}" bash "$mod/build.sh" "$@" >"$log" 2>&1; rc=$?
  if ((rc != 0)) && grep -qF -- "$needle" "$log" && [[ ! -e "$out/keyward-host-linux-amd64" ]]; then ok "$name"; else ko "$name (rc=$rc: $(tail -1 "$log"))"; fi
}

: >"$mod/recipient.txt"
expect_refusal "empty slot refused" "recipient.txt is empty" X=1 -- --out "$out"
printf 'age1pq1notarecipient\n' >"$mod/recipient.txt"
expect_refusal "malformed slot refused" "malformed" X=1 -- --out "$out"
{ cat "$HERE/testdata/recipient-test.txt"; echo; } >"$mod/recipient.txt"
expect_refusal "slot with two newlines refused" "malformed" X=1 -- --out "$out"
cp "$HERE/testdata/recipient-test.txt" "$mod/recipient.txt"
expect_refusal "test recipient refused for a release build" "test recipient" X=1 -- --out "$out"
: >"$mod/recipient.txt"
for kv in GOSUMDB=off GONOSUMDB=x GONOSUMCHECK=1 GOINSECURE=x GOPRIVATE=x GOEXPERIMENT=x GOFLAGS=-x GOWORK=/tmp/go.work; do
  expect_refusal "refuses $kv" "${kv%%=*}" "$kv" -- --check --out "$out"
done
kh_out="$REPO/apps/keyward/host/.kh-out"
if bash "$HERE/build.sh" --check --out "$kh_out" >"$tmp/log" 2>&1 || ! grep -q "refusing to write under apps/keyward" "$tmp/log" || [[ -e "$kh_out" ]]; then
  ko "refuses output under apps/keyward"; rm -rf "$kh_out"
else ok "refuses output under apps/keyward"; fi
expect_refusal "--verified-toolchain refuses a local GOROOT" "--verified-toolchain" GOTOOLCHAIN=local -- --check --verified-toolchain --out "$out"

# --check on the REAL module writes nothing under apps/keyward/.
before=$(git -C "$REPO" status --porcelain --ignored -- apps/keyward)
if bash "$HERE/build.sh" --check --out "$out" >"$tmp/check.log" 2>&1; then ok "--check builds"; else ko "--check builds ($(tail -3 "$tmp/check.log"))"; fi
after=$(git -C "$REPO" status --porcelain --ignored -- apps/keyward)
[[ "$before" == "$after" ]] && ok "--check leaves apps/keyward untouched" || ko "--check changed apps/keyward"

bin="$out/keyward-host-linux-$(go env GOARCH)"
if [[ -x "$bin" ]]; then
  info=$(env -i PATH=/usr/bin:/bin "$bin" info)
  [[ "$info" == *'"check_build":true'* && "$info" == *'"recipient_present":true'* ]] && ok "info reports check_build" || ko "info: $info"
  env -i PATH=/usr/bin:/bin "$bin" enroll --label prd --device /dev/null </dev/null >/dev/null 2>&1
  rc=$?; ((rc == 17)) && ok "test-recipient binary refuses enroll (17)" || ko "enroll rc=$rc, want 17"
  # The built binary's default GODEBUG must not strip the hybrid group.
  m=$(go version -m "$bin")
  if grep -q 'DefaultGODEBUG=.*tlsmlkem=0' <<<"$m"; then ko "binary defaults to tlsmlkem=0"; else ok "no tlsmlkem=0 in the binary's DefaultGODEBUG"; fi
  grep -q 'CGO_ENABLED=0' <<<"$m" && grep -q -- '-trimpath=true' <<<"$m" && ok "build settings recorded (CGO off, trimpath)" || ko "build settings: $m"
  # Same inputs, same bytes (the two-runner comparison runs in keyward-host.yml).
  cp "$out/keyward-host-linux-amd64" "$tmp/first-amd64"
  bash "$HERE/build.sh" --check --out "$out" >/dev/null 2>&1
  cmp -s "$tmp/first-amd64" "$out/keyward-host-linux-amd64" && ok "rebuild is byte-identical" || ko "rebuild differs"
else
  ko "no binary at $bin"
fi

echo "build.test.sh: $pass passed, $fail failed"
if ((pass < 21)); then printf 'build.test.sh: only %d assertions passed, floor is 21\n' "$pass" >&2; exit 1; fi
((fail == 0))
