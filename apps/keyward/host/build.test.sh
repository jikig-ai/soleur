#!/usr/bin/env bash
# build.sh refusals and --check behaviour (slice B plan AC7), plus test.sh's
# fail-closed tool gates. Registered on its own in scripts/test-all.sh (bun
# shard). Refusal rows run on a copy of the module under a fresh mktemp dir
# outside the repo, so the tracked slot is never edited; the one real build runs
# --check --host-arch-only on the tracked module and asserts it changed nothing.
# Last: the D-6 O1 merge gate (recipient-pin-gate.sh), red until O1 by design.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if ! command -v go >/dev/null 2>&1; then
  if [[ -n "${CI:-}" ]]; then echo "build.test.sh: go is required under CI (actions/setup-go in the test-bun job)" >&2; exit 1; fi
  echo "build.test.sh: SKIP (go not installed; CI runs this suite)"
  exit 0
fi
REPO=$(cd "$HERE/../../.." && pwd)
# The caller's Go settings must not decide a row: each row sets what it tests.
unset GOFLAGS GOEXPERIMENT GONOSUMDB GONOPROXY GOINSECURE GOPRIVATE GOWORK GOSUMDB GOPROXY GOROOT GOENV RUNNER_TEMP \
  GOFIPS140 GOCACHEPROG GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_PREFIX
export GOTOOLCHAIN=local

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
ko() { fail=$((fail + 1)); echo "FAIL $1" >&2; }

# The body below is a COPY. The canonical definition lives in
# plugins/soleur/test/test-helpers.sh; plugins/soleur/test/fixture-dir-operand-assert.test.sh
# asserts this copy is byte-equal to it. Do not reword it in one file only. #7652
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

# realpath: build.sh reports resolved paths, and the needles below quote them. Each root is
# guarded before the trap that removes it, and the first trap names $tmp alone, so a failing
# second mktemp still removes $tmp (#13942 T3; under set -u a trap naming an unset $outbase
# would abort before removing anything). `|| exit 2`: this file runs without set -e, so a guard
# whose definition moved below this point (rc 127) would otherwise be skipped silently.
tmp=$(realpath "$(mktemp -d "${TMPDIR:-/tmp}/kh-build-test.XXXXXX")") || exit 1
assert_fixture_dir "$tmp" || exit 2
trap 'rm -rf "$tmp"' EXIT
outbase=$(realpath "$(mktemp -d "${TMPDIR:-/tmp}/kh-build-out.XXXXXX")") || exit 1
assert_fixture_dir "$outbase" || exit 2
trap 'rm -rf "$tmp" "$outbase"' EXIT
# The copy sits at <tmp>/keyward/host, so the copy's build.sh treats <tmp>/keyward
# as apps/keyward; every --out below is under $outbase, outside it.
mod="$tmp/keyward/host"
mkdir -p "$mod"
tar -C "$HERE" -cf - . | tar -C "$mod" -xf -
out="$outbase/out"
log="$tmp/log"

# --- test.sh / build.test.sh tool gates ---------------------------------------
shim="$tmp/shim"
mkdir -p "$shim/nogo" "$shim/nobun"
for d in nogo nobun; do
  ln -s "$(command -v bash)" "$shim/$d/bash"
  ln -s "$(command -v dirname)" "$shim/$d/dirname"
done
ln -s "$(command -v go)" "$shim/nobun/go"
gate_row() { # name, want_rc, needle, PATH dir, extra env..., -- script
  local name=$1 want=$2 needle=$3 dir=$4 rc; shift 4
  local envs=(); while [[ $1 != -- ]]; do envs+=("$1"); shift; done; shift
  env -i PATH="$dir" ${envs[@]+"${envs[@]}"} "$dir/bash" "$1" >"$log" 2>&1; rc=$?
  if ((rc == want)) && grep -qF -- "$needle" "$log"; then ok "$name"; else ko "$name (rc=$rc, want $want: $(tail -1 "$log"))"; fi
}
gate_row "test.sh: CI without go exits 1" 1 "keyward-host: go is required under CI" "$shim/nogo" CI=1 -- "$HERE/test.sh"
gate_row "test.sh: CI without bun exits 1" 1 "keyward-host: bun is required under CI" "$shim/nobun" CI=1 -- "$HERE/test.sh"
gate_row "test.sh: no go outside CI skips" 0 "keyward-host: SKIP (go not installed" "$shim/nogo" -- "$HERE/test.sh"
gate_row "build.test.sh: CI without go exits 1" 1 "build.test.sh: go is required under CI" "$shim/nogo" CI=1 -- "$HERE/build.test.sh"

# --- build.sh refusals (module copy) ------------------------------------------
expect_refusal() { # name, needle, env..., -- args
  local name=$1 needle=$2 rc; shift 2
  local envs=(); while [[ $1 != -- ]]; do envs+=("$1"); shift; done; shift
  env ${envs[@]+"${envs[@]}"} bash "$mod/build.sh" "$@" >"$log" 2>&1; rc=$?
  if ((rc == 2)) && grep -qF -- "$needle" "$log" && [[ ! -e "$out" ]]; then ok "$name"; else ko "$name (rc=$rc: $(tail -1 "$log"))"; fi
}
test_slot="$HERE/testdata/recipient-test.txt"

: >"$mod/recipient.txt"
# GOPROXY=direct would fail the (implied) --verified-toolchain checks: the slot is named first.
expect_refusal "empty slot refused, ahead of the toolchain checks" "build.sh: recipient.txt is empty: B-2 commits the operator's recipient before any release build" \
  GOPROXY=direct -- --out "$out"
printf 'age1pq1notarecipient\n' >"$mod/recipient.txt"
expect_refusal "malformed slot refused" "build.sh: recipient.txt is malformed (want age1pq1 + 1952 bech32 characters and at most one newline)" -- --out "$out"
{ cat "$test_slot"; echo; } >"$mod/recipient.txt"
expect_refusal "slot with two newlines refused" "build.sh: recipient.txt is malformed" -- --out "$out"
cp "$test_slot" "$mod/recipient.txt"
expect_refusal "test recipient refused for a release build" "build.sh: recipient.txt holds the test recipient; refusing a release build" -- --out "$out"
# A well-formed, non-test slot (synthesized: shape only, no valid checksum) gets
# past every slot check; a release build then demands the verified toolchain.
q=$(printf '%1952s' '')
printf 'age1pq1%s\n' "${q// /q}" >"$mod/recipient.txt"
expect_refusal "release build implies --verified-toolchain (local toolchain refused)" \
  "build.sh: --verified-toolchain (implied by a release build): GOROOT" GOTOOLCHAIN=local -- --out "$out"
: >"$mod/recipient.txt"

for kv in GONOSUMDB=x GONOPROXY=x GOINSECURE=x GOPRIVATE=x GOEXPERIMENT=jsonv2 GOFLAGS=-x GOWORK=/tmp/go.work \
  GOFIPS140=latest GOCACHEPROG=/bin/true; do
  expect_refusal "refuses $kv" "build.sh: refusing to build with ${kv%%=*} set (unverified modules or a non-reproducible build)" "$kv" -- --check --out "$out"
done
expect_refusal "refuses GOSUMDB=off" "build.sh: refusing to build with GOSUMDB=off" GOSUMDB=off -- --check --out "$out"
expect_refusal "--verified-toolchain refuses another GOSUMDB" \
  "build.sh: --verified-toolchain: GOSUMDB must be unset or exactly sum.golang.org (got 'sum.example.org')" \
  GOSUMDB=sum.example.org -- --check --verified-toolchain --out "$out"
expect_refusal "--verified-toolchain refuses another GOPROXY" \
  "build.sh: --verified-toolchain: GOPROXY must be unset or exactly https://proxy.golang.org (got 'https://proxy.golang.org,direct')" \
  GOPROXY=https://proxy.golang.org,direct -- --check --verified-toolchain --out "$out"
expect_refusal "--verified-toolchain refuses a local GOROOT" "build.sh: --verified-toolchain: GOROOT" \
  GOTOOLCHAIN=local -- --check --verified-toolchain --out "$out"
# Must-pass twin: the documented defaults get past both checks (the refusal names GOROOT).
expect_refusal "--verified-toolchain accepts GOSUMDB/GOPROXY at their defaults" "build.sh: --verified-toolchain: GOROOT" \
  GOTOOLCHAIN=local GOSUMDB=sum.golang.org GOPROXY=https://proxy.golang.org -- --check --verified-toolchain --out "$out"
expect_refusal "refuses to build outside a git checkout" "build.sh: build from a git checkout (only tracked files are built)" \
  GIT_CEILING_DIRECTORIES="$tmp" -- --check --host-arch-only --out "$out"
expect_refusal "--host-arch-only refused for a release" \
  "build.sh: --host-arch-only is a --check option (a release builds every architecture)" -- --host-arch-only --out "$out"
expect_refusal "refuses --out under apps/keyward" "build.sh: refusing to write under apps/keyward/ ($mod/.kh-out)" \
  -- --check --out "$mod/.kh-out"
if [[ -e "$mod/.kh-out" ]]; then ko "--out under apps/keyward was created"; else ok "--out under apps/keyward not created"; fi
mkdir "$mod/.kh-tmp"
expect_refusal "refuses a TMPDIR under apps/keyward" "build.sh: refusing a temp dir under apps/keyward/ ($mod/.kh-tmp)" \
  TMPDIR="$mod/.kh-tmp" -- --check --out "$out"
if [[ -z "$(ls -A "$mod/.kh-tmp")" ]]; then ok "nothing created in a TMPDIR under apps/keyward"; else ko "a TMPDIR under apps/keyward got $(ls -A "$mod/.kh-tmp")"; fi

# --- one real --check build of the tracked module -----------------------------
# A hostile GOENV file (an unknown GOEXPERIMENT) and a bogus GOROOT both break
# every go call unless build.sh sets GOENV=off and unsets GOROOT.
printf 'GOEXPERIMENT=nosuchexperiment\n' >"$tmp/goenv"
if ! before=$(git -C "$REPO" status --porcelain --ignored -- apps/keyward); then ko "git status before the build failed"; fi
if env GOENV="$tmp/goenv" GOROOT="$tmp/no-goroot" bash "$HERE/build.sh" --check --host-arch-only --out "$out" >"$tmp/check.log" 2>&1; then
  ok "--check builds despite a hostile GOENV file and GOROOT"
else
  ko "--check builds ($(tail -3 "$tmp/check.log"))"
fi
if ! after=$(git -C "$REPO" status --porcelain --ignored -- apps/keyward); then ko "git status after the build failed"
elif [[ "$before" == "$after" ]]; then ok "--check leaves apps/keyward untouched"
else ko "--check changed apps/keyward"; fi

# X3: rebuild the host-arch binary here, with the reviewed environment and go
# build command written out below (census_test.go's buildShExport and
# buildShGoBuild), from the same tracked files and test slot, and require the
# same bytes as build.sh's. A build.sh whose go build runs anything else (a shell
# function or alias named go, another flag, another file) builds other bytes for
# the host architecture. This compares the host architecture only (#13942): a
# change confined to the other architecture's build passes here and is caught by
# keyward-host.yml's two-runner repro-compare and, once the slot is filled, by its
# byte equality with the committed pin (keyward-host.sha256, both arches).
hostarch=$(go env GOHOSTARCH)
gobin=$(type -P go)
ref="$tmp/ref"
mkdir -p "$ref/src"
if git -C "$HERE" ls-files -z -- . ':!:testdata/census-bypass' | tar -C "$HERE" --null -T - -cf - | tar -C "$ref/src" -xf - &&
  cp "$test_slot" "$ref/src/recipient.txt" &&
  (cd "$ref/src" && env -u GOROOT GOENV=off GOWORK=off GOTOOLCHAIN=local CGO_ENABLED=0 GOOS=linux GOAMD64=v1 GOARM64=v8.0 \
    GOARCH="$hostarch" GOFLAGS="-mod=readonly -trimpath -buildvcs=false -pgo=off" \
    "$gobin" build -ldflags "-s -w -buildid=" -o "$ref/keyward-host-linux-$hostarch" .) >"$log" 2>&1; then
  want_sum=$(cd "$ref" && sha256sum "keyward-host-linux-$hostarch")
  got_sum=$(cd "$out" && sha256sum "keyward-host-linux-$hostarch" 2>/dev/null)
  if [[ -n "$got_sum" && "$got_sum" == "$want_sum" ]]; then ok "build.sh's binary is byte-identical to the reviewed go build"
  else ko "build.sh's binary differs from the reviewed go build (got '$got_sum', want '$want_sum')"; fi
else
  ko "reference build failed ($(tail -3 "$log"))"
fi

# B-5: a binary whose own info disagrees with the mode is refused. The module copy
# becomes a git checkout whose main.go inverts check_build.
gitc() { env GIT_CEILING_DIRECTORIES="$tmp" git -C "$mod" -c user.name=t -c user.email=t@example.invalid "$@"; }
cp "$test_slot" "$mod/recipient.txt"
sed -i 's/ri.present, ri.checkOnly, readHostState()/ri.present, !ri.checkOnly, readHostState()/' "$mod/main.go"
if grep -q '!ri.checkOnly' "$mod/main.go" && gitc init -q && gitc add -A; then
  out_main=$out out="$outbase/out-b5"
  expect_refusal "a binary whose info disagrees with the mode is refused" \
    "build.sh: the built binary's info does not report \"check_build\":true" -- --check --host-arch-only --out "$out"
  out=$out_main
else
  ko "could not prepare the B-5 info-gate row"
fi

# Only tracked files reach the compiler, and no profile does: an untracked .go
# file that does not compile and an untracked default.pgo leave the build green.
sed -i 's/ri.present, !ri.checkOnly, readHostState()/ri.present, ri.checkOnly, readHostState()/' "$mod/main.go"
printf 'package main\n\nfunc broken( {\n' >"$mod/zz_untracked.go"
printf 'not a profile\n' >"$mod/default.pgo"
if gitc add -u && TAR_OPTIONS=--exclude=main.go bash "$mod/build.sh" --check --host-arch-only --out "$outbase/out-untracked" >"$log" 2>&1; then
  ok "untracked files, default.pgo and TAR_OPTIONS never reach the compiler"
else
  ko "untracked files reached the build ($(tail -3 "$log"))"
fi
rm -f "$mod/zz_untracked.go" "$mod/default.pgo"

bin="$out/keyward-host-linux-$hostarch"
other=amd64
if [[ $hostarch == amd64 ]]; then other=arm64; fi
if [[ -e "$out/keyward-host-linux-$other" ]]; then ko "--host-arch-only built linux/$other too"; else ok "--host-arch-only builds only linux/$hostarch"; fi
if [[ -x "$bin" ]]; then
  info=$(env -i PATH=/usr/bin:/bin "$bin" info)
  if [[ "$info" == *'"check_build":true'* && "$info" == *'"recipient_present":true'* ]]; then ok "info reports check_build"; else ko "info: $info"; fi
  env -i PATH=/usr/bin:/bin "$bin" enroll --label prd --device /dev/null </dev/null >/dev/null 2>&1
  rc=$?
  if ((rc == 17)); then ok "test-recipient binary refuses enroll (17)"; else ko "enroll rc=$rc, want 17"; fi
  # The built binary's default GODEBUG must not strip the hybrid group.
  m=$(go version -m "$bin")
  if grep -q 'DefaultGODEBUG=.*tlsmlkem=0' <<<"$m"; then ko "binary defaults to tlsmlkem=0"; else ok "no tlsmlkem=0 in the binary's DefaultGODEBUG"; fi
  if grep -q 'CGO_ENABLED=0' <<<"$m" && grep -q -- '-trimpath=true' <<<"$m"; then ok "build settings recorded (CGO off, trimpath)"; else ko "build settings: $m"; fi
  # S1: the baseline architecture level, as census_test.go's target() audits it.
  level=GOAMD64=v1
  if [[ $hostarch == arm64 ]]; then level=GOARM64=v8.0; fi
  if awk -F'\t' -v w="$level" '$2 == "build" && $3 == w { f = 1 } END { exit !f }' <<<"$m"; then ok "binary built at $level"
  else ko "binary not built at $level: $m"; fi
  # S1: no build setting beyond build.sh's own (-gcflags, -asmflags, -tags would be
  # recorded here). -trimpath keeps -ldflags out of the record, so the -X checks
  # are the byte comparison above (X3) and census_test.go's
  # TestCensusBuildShLinkFlags on build.sh's go build line.
  extra=$(awk -F'\t' '$2 == "build" { split($3, kv, "="); k = kv[1]
    if (k != "-buildmode" && k != "-compiler" && k != "-trimpath" && k != "DefaultGODEBUG" && k != "CGO_ENABLED" &&
        k != "GOARCH" && k != "GOOS" && k != "GOAMD64" && k != "GOARM64") print $3 }' <<<"$m")
  if [[ -z "$extra" ]]; then ok "no build setting beyond build.sh's"; else ko "unexpected build settings: $extra"; fi
else
  ko "no binary at $bin (info, enroll, DefaultGODEBUG and build-settings rows not run)"
fi

# --- D-6: the O1 merge gate (recipient-pin-gate.sh) -----------------------------
# Fixture rows prove the gate both ways on synthesized dirs; the last row runs it on
# this directory and stays red until operator act O1 commits the recipient and the pin.
pg="$HERE/recipient-pin-gate.sh"
pd="$tmp/pin-gate"
zh=$(printf '0%.0s' {1..64})
h1=$(printf 'kh-a' | sha256sum | cut -d' ' -f1) h2=$(printf 'kh-b' | sha256sum | cut -d' ' -f1)
h3=$(printf 'kh-r' | sha256sum | cut -d' ' -f1)
pin_fx() { # pin_fx <slot: full|empty> <pin text, or - for no pin file>
  assert_fixture_dir "$pd" || exit 2
  rm -rf "$pd"; mkdir -p "$pd"
  if [[ $1 == full ]]; then printf 'fixture-slot-not-a-recipient\n' >"$pd/recipient.txt"; else : >"$pd/recipient.txt"; fi
  if [[ $2 != - ]]; then printf '%s' "$2" >"$pd/keyward-host.sha256"; fi
}
pin_row() { # pin_row <name> <want_rc> <needle> ; runs the gate on $pd
  assert_fixture_dir "$log" || exit 2
  local rc; bash "$pg" "$pd" >"$log" 2>&1; rc=$?
  if ((rc == $2)) && grep -qF -- "$3" "$log"; then ok "$1"; else ko "$1 (rc=$rc: $(tr '\n' ' ' <"$log"))"; fi
}
good="$h1  keyward-host-linux-amd64
$h2  keyward-host-linux-arm64
recipient_sha256 $h3
"
pin_fx full "$good"; pin_row "D-6 gate: filled slot + build.sh-shaped pin passes" 0 "ok   O1 done"
pin_fx empty "$good"; pin_row "D-6 gate: empty recipient.txt fails" 1 "FAIL O1 pending: recipient.txt empty"
pin_fx full -; pin_row "D-6 gate: missing pin fails" 1 "FAIL O1 pending: keyward-host.sha256 absent"
pin_fx full "$h1  keyward-host-linux-amd64
$h2  keyward-host-linux-arm64
"; pin_row "D-6 gate: two-line pin fails" 1 "want exactly three newline-terminated lines, got 2"
pin_fx full "${good}out /tmp/x
"; pin_row "D-6 gate: pin with build.sh's out line fails" 1 "got 4"
pin_fx full "${good%$'\n'}"; pin_row "D-6 gate: pin without a final newline fails" 1 "newline-terminated"
pin_fx full "$h2  keyward-host-linux-arm64
$h1  keyward-host-linux-amd64
recipient_sha256 $h3
"; pin_row "D-6 gate: reordered arches fail" 1 "line 1 is not"
pin_fx full "${good/$h1/${h1^^}}"; pin_row "D-6 gate: uppercase hex fails" 1 "line 1 is not"
pin_fx full "${good/linux-arm64/linux-arm}"; pin_row "D-6 gate: a wrong line-2 name fails" 1 "line 2 is not"
pin_fx full "${good/recipient_sha256 /recipient_sha256: }"; pin_row "D-6 gate: a 'recipient_sha256:' line 3 fails" 1 "line 3 is not"
pin_fx full "${good/$h1/$zh}"; pin_row "D-6 gate: an all-zero amd64 hash fails" 1 "carries an all-zero hash"
pin_fx full "${good/$h2/$zh}"; pin_row "D-6 gate: an all-zero arm64 hash fails" 1 "carries an all-zero hash"
pin_fx full "${good/$h3/$zh}"; pin_row "D-6 gate: an all-zero recipient hash fails" 1 "carries an all-zero hash"
# The real slot and pin. Red until O1 (CTO ruling D-6): blocks merge until the operator acts.
assert_fixture_dir "$log" || exit 2
if bash "$pg" >"$log" 2>&1; then ok "D-6 O1 gate: recipient.txt and keyward-host.sha256 committed and well-formed"
else ko "D-6 O1 gate: $(tr '\n' ';' <"$log")"; fi

echo "build.test.sh: $pass passed, $fail failed"
((fail == 0))
