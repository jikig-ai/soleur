#!/usr/bin/env bash
# assert-browser-sentry-start.test.sh — Guard 1 of #14616: the bundle check and its wiring.
#
# The numbers are the rows of the plan's Guard 1 matrix. Row 1 (the start moved back to a file Turbopack
# ignores) needs a real `next build`; the red `web-platform-build` run linked in PR #14646 is its proof.
# Every other row runs here on a synthesized build. The check resolves `.next` from its own location, so
# each fixture gets a copy of it. No request leaves this machine: --url runs against a stub curl.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$(cd "$HERE/.." && pwd)"
CHECK_NAME="assert-browser-sentry-start.sh"
CHECK="$HERE/$CHECK_NAME"
[[ -f "$CHECK" ]] || { echo "FATAL: check not found: $CHECK"; exit 2; }

PASSES=0; FAILS=0
pass() { PASSES=$((PASSES + 1)); printf '[pass] %s\n' "$1"; }
fail() { FAILS=$((FAILS + 1)); printf '[FAIL] %s\n' "$1"; }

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
TMP="$(mktemp -d "$TMPDIR/t14616.XXXXXX")" || exit 2
assert_fixture_dir "$TMP"
trap 'rm -rf "$TMP"' EXIT

# Instrument self-test: both verdict helpers must move their counters, or nothing below means anything.
_p0=$PASSES; _f0=$FAILS
{ pass "instrument: pass() moves its counter"; fail "instrument: fail() moves its counter (expected)"; } >/dev/null
if (( PASSES == _p0 + 1 && FAILS == _f0 + 1 )); then
  PASSES=$_p0; FAILS=$_f0
else
  echo "FATAL: verdict helpers do not move their counters"; exit 2
fi

# Placeholder values only. The all-zero key belongs to no project.
KEY="00000000000000000000000000000000"
DSN="https://${KEY}@o0.ingest.de.sentry.io/0"
OTHER_DSN="https://${KEY}@o1.ingest.us.sentry.io/0"
VERSION="9.8.7-fixture"
SHA="feedfacefeedfacefeedfacefeedfacefeedface"

# A build whose second root script holds the start, and whose page script does not.
mk_build() {  # <name>  -> sets B
  B="$TMP/$1"
  assert_fixture_dir "$B"
  mkdir -p "$B/scripts" "$B/.next/static/chunks" || exit 2
  cp "$CHECK" "$B/scripts/$CHECK_NAME" || exit 2
  printf '%s' 'console.log("framework")' > "$B/.next/static/chunks/a.js"
  printf 'init({dsn:"%s",release:"web-platform@%s+%s"})' "$DSN" "$VERSION" "$SHA" > "$B/.next/static/chunks/b.js"
  printf '%s' 'console.log("page")' > "$B/.next/static/chunks/page.js"
  printf '%s' '{"rootMainFiles":["static/chunks/a.js","static/chunks/b.js"],"rootMainFilesTree":{}}' > "$B/.next/build-manifest.json"
}

run_check() {  # <dir> [VAR=value ...]  -> sets OUT RC
  local d="$1"; shift
  RC=0
  OUT="$(env NEXT_PUBLIC_SENTRY_DSN="$DSN" BUILD_VERSION="$VERSION" BUILD_SHA="$SHA" "$@" bash "$d/scripts/$CHECK_NAME" 2>&1)" || RC=$?
}

expect_red() {  # <label> <text the message must hold>
  if [[ $RC -eq 1 && "$OUT" == *"browser Sentry start missing"* && "$OUT" == *"$2"* ]]; then
    pass "$1"
  else
    fail "$1 (rc=$RC)"; sed 's/^/    /' <<<"$OUT"
  fi
  if [[ "$OUT" == *"$KEY"* ]]; then fail "$1: the message prints the DSN"; fi
}

mk_build good; run_check "$B"
if [[ $RC -eq 0 ]]; then pass "control: a build that holds the start passes"; else fail "control: a good build is refused (rc=$RC)"; sed 's/^/    /' <<<"$OUT"; fi
if [[ "$OUT" == *"$KEY"* ]]; then fail "control: the message prints the DSN"; else pass "control: the DSN is not printed"; fi

run_check "$B" NEXT_PUBLIC_SENTRY_DSN=;              expect_red "row 2a: empty DSN" "NEXT_PUBLIC_SENTRY_DSN"
run_check "$B" NEXT_PUBLIC_SENTRY_DSN=not-a-dsn;     expect_red "row 2b: malformed DSN" "NEXT_PUBLIC_SENTRY_DSN"

mk_build empty-list; printf '%s' '{"rootMainFiles":[]}' > "$TMP/empty-list/.next/build-manifest.json"
run_check "$B"; expect_red "row 3a: rootMainFiles empty" "rootMainFiles"
mk_build no-list; printf '%s' '{}' > "$TMP/no-list/.next/build-manifest.json"
run_check "$B"; expect_red "row 3b: rootMainFiles absent" "rootMainFiles"
mk_build no-manifest; rm "$TMP/no-manifest/.next/build-manifest.json"
run_check "$B"; expect_red "row 3c: manifest missing" "build-manifest.json"
mk_build tree; printf '%s' '{"rootMainFiles":["static/chunks/b.js"],"rootMainFilesTree":{"/x":["static/chunks/a.js"]}}' > "$TMP/tree/.next/build-manifest.json"
run_check "$B"; expect_red "row 3d: a second list of page scripts" "rootMainFilesTree"

mk_build gone; rm "$TMP/gone/.next/static/chunks/a.js"
run_check "$B"; expect_red "row 4: a named script is missing on disk" "a.js"

mk_build elsewhere; mv "$TMP/elsewhere/.next/static/chunks/b.js" "$TMP/elsewhere/.next/static/chunks/page.js"
printf '%s' 'console.log("b")' > "$TMP/elsewhere/.next/static/chunks/b.js"
run_check "$B"; expect_red "row 5: the start sits only in a page's own script" "DSN"

mk_build other-host
printf 'init({dsn:"%s"})' "$OTHER_DSN" > "$TMP/other-host/.next/static/chunks/a.js"
printf 'x("web-platform@%s+%s")' "$VERSION" "$SHA" > "$TMP/other-host/.next/static/chunks/b.js"
run_check "$B"; expect_red "row 6: only a DSN with another host" "DSN"

run_check "$TMP/good" BUILD_SHA=;        expect_red "row 7a: BUILD_SHA not passed" "BUILD_SHA"
run_check "$TMP/good" BUILD_SHA=dev;     expect_red "row 7b: BUILD_SHA is dev" "BUILD_SHA"
run_check "$TMP/good" BUILD_SHA=0000aaa; expect_red "row 7c: the scripts hold another SHA" "BUILD_SHA"
run_check "$TMP/good" BUILD_VERSION=;    expect_red "row 8a: BUILD_VERSION not passed" "BUILD_VERSION"
run_check "$TMP/good" BUILD_VERSION=dev; expect_red "row 8b: BUILD_VERSION is dev" "BUILD_VERSION"
run_check "$TMP/good" BUILD_VERSION=1.1; expect_red "row 8c: the scripts hold another version" "BUILD_VERSION"

# ── Wiring: the builder stage declares both arguments before the build and runs the check after it. ──
wired() {  # <dockerfile>
  awk '
    /^FROM / { inb = ($0 ~ / AS builder$/) }
    !inb { next }
    /^ARG NEXT_PUBLIC_SENTRY_DSN$/ && !built { dsn = 1 }
    /^ARG BUILD_VERSION=dev$/ && !built { ver = 1 }
    /^ARG BUILD_SHA=dev$/ && !built { sha = 1 }
    /^RUN npm run build$/ { built = 1 }
    /^RUN bash scripts\/assert-browser-sentry-start\.sh$/ && built { check = 1 }
    END { exit !(dsn && ver && sha && check) }
  ' "$1"
}
DF="$APP/Dockerfile"
if wired "$DF"; then pass "wiring: the Dockerfile builder stage runs the check"; else fail "wiring: the Dockerfile builder stage does not run the check with its arguments"; fi

mutant_red() {  # <label> <awk program>
  local m="$TMP/Dockerfile.mutant"
  assert_fixture_dir "$TMP"
  awk "$2" "$DF" > "$m" || exit 2
  if cmp -s "$DF" "$m"; then fail "$1: the mutation did not land"; return; fi
  if wired "$m"; then fail "$1: still counts as wired"; else pass "$1"; fi
}
mutant_red "row 7: the builder's ARG BUILD_SHA line is deleted"         '/^FROM /{b=/ AS builder$/} b && /^ARG BUILD_SHA/{next} {print}'
mutant_red "row 8: the builder's ARG BUILD_VERSION line is deleted"     '/^FROM /{b=/ AS builder$/} b && /^ARG BUILD_VERSION/{next} {print}'
mutant_red "row 9a: the check's RUN line is deleted"                    '/^RUN bash scripts\/assert-browser-sentry-start/{next} {print}'
mutant_red "row 9b: the check's RUN line moves out of the builder stage" '/^RUN bash scripts\/assert-browser-sentry-start/{held=$0; next} {print} END{print held}'

# ── Row 10: the DSN marks the start module only while no other client file reads it. ──
START_FILE="instrumentation-client.ts"
dsn_readers() {  # <app dir>
  (cd "$1" && grep -rlF 'NEXT_PUBLIC_SENTRY_DSN' . \
    --include='*.ts' --include='*.tsx' --include='*.js' --include='*.jsx' --include='*.mjs' \
    --exclude-dir=node_modules --exclude-dir=.next --exclude-dir=test --exclude-dir=_plugin-vendored | sort)
}
readers="$(dsn_readers "$APP")"
if [[ "$readers" == "./$START_FILE" ]]; then pass "row 10: only $START_FILE reads the DSN"; else fail "row 10: files that read the DSN: ${readers//$'\n'/ }"; fi
SRC="$TMP/src"
assert_fixture_dir "$SRC"
mkdir -p "$SRC/components" || exit 2
printf '%s\n' 'const d = process.env.NEXT_PUBLIC_SENTRY_DSN;' > "$SRC/$START_FILE"
printf '%s\n' 'const d = process.env.NEXT_PUBLIC_SENTRY_DSN;' > "$SRC/components/second.tsx"
readers="$(dsn_readers "$SRC")"
if [[ "$readers" == *second.tsx* ]]; then pass "row 10: a second reader is seen"; else fail "row 10: a second reader goes unseen"; fi

# ── --url: a stub curl serves files named after the last part of the address. ──
WEB="$TMP/web"
assert_fixture_dir "$WEB"
mkdir -p "$WEB/bin" || exit 2
cat > "$WEB/bin/curl" <<'STUB'
#!/usr/bin/env bash
[[ " $* " == *" --globoff "* ]] || exit 3  # else a script name could make curl fetch a range
for last; do :; done
name="${last##*/}"
cat "${STUB_WEB:?}/${name%%\?*}" 2>/dev/null || exit 22
STUB
chmod +x "$WEB/bin/curl"
printf '%s' '<script src="/_next/static/chunks/one.js?dpl=1&amp;x=2" async=""></script><script nonce="n" src="/_next/static/chunks/two.js"></script>' > "$WEB/full"
printf '%s' '<script src="/_next/static/chunks/one.js"></script>' > "$WEB/without"
printf '%s' '<script src="/_next/static/chunks/one.js"></script><script src="/_next/static/chunks/lost.js"></script>' > "$WEB/broken"
printf '%s' '<p>no script here</p><script src="https://cdn.example/x.js"></script>' > "$WEB/bare"
printf '%s' 'console.log(1)' > "$WEB/one.js"
printf 'init({dsn:"%s"})' "$DSN" > "$WEB/two.js"

url_case() {  # <label> <page> <want-rc> <want-stdout>
  RC=0
  OUT="$(PATH="$WEB/bin:$PATH" STUB_WEB="$WEB" bash "$CHECK" --url "https://app.example/$2" 2>/dev/null)" || RC=$?
  if [[ $RC -eq $3 && "$OUT" == "$4" ]]; then pass "$1"; else fail "$1 (rc=$RC out=$OUT)"; fi
}
url_case "--url: a page whose script holds a DSN"        full    0 present
url_case "--url: a page whose scripts hold none"         without 0 missing
url_case "row 11a: a page without framework scripts"     bare    2 ""
url_case "row 11b: the page cannot be fetched"           absent  2 ""
url_case "row 11c: one of its scripts cannot be fetched" broken  2 ""

# Anti-vacuity floor, reported without the helpers it backstops.
TOTAL=$((PASSES + FAILS))
FLOOR=29
if (( TOTAL < FLOOR )); then
  printf '[FATAL] only %d assertions ran (floor %d) — the suite is not exercising what it claims\n' "$TOTAL" "$FLOOR"
  exit 1
fi
echo ""
echo "=== assert-browser-sentry-start: $PASSES passed, $FAILS failed ==="
(( FAILS == 0 )) || exit 1
exit 0
