#!/usr/bin/env bash
# Tests for plugins/soleur/skills/nextjs-react/scripts/detect-nextjs-react.sh.
#
# Every fixture is synthesized in a temp dir (no committed fixtures, no network).
# Each case compares the detector's FULL stdout (all key=value lines) with the
# expected text, so a check cannot pass on a substring that also appears elsewhere.
# A Next.js fixture must select the skill (stack=nextjs); non-Next fixtures must not.
#
# Non-vacuity: the suite counts the cases it ran and fails unless that equals
# EXPECTED_CASES, so a broken loop or an early exit cannot report green.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DETECTOR="${DETECTOR:-${SCRIPT_DIR}/../scripts/detect-nextjs-react.sh}"
EXPECTED_CASES=71

: "${TMPDIR:=/tmp}"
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
WORK="$(mktemp -d "${TMPDIR%/}/detect-nextjs-react-test.XXXXXX")" || exit 2
assert_fixture_dir "${WORK}"
trap 'rm -rf "${WORK}"' EXIT

PASS=0
FAIL=0
RAN=0

# --- Helpers ---
# fixture NAME -> creates and prints a fresh fixture directory
fixture() {
  local dir="${WORK}/$1"
  mkdir -p "${dir}"
  printf '%s\n' "${dir}"
}

# put FILE CONTENT -> writes CONTENT to FILE, creating parent dirs
put() {
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" >"$1"
}

# expect LABEL DIR STACK APP_DIRS BUNDLED_DOCS
expect() {
  local label="$1" dir="$2" want got rc
  want="$(printf 'stack=%s\napp_dirs=%s\nnext_bundled_docs=%s' "$3" "$4" "$5")"
  got="$(bash "${DETECTOR}" "${dir}" 2>&1)"
  rc=$?
  RAN=$((RAN + 1))
  if [[ ${rc} -eq 0 && "${got}" == "${want}" ]]; then
    echo "PASS: ${label}"
    PASS=$((PASS + 1))
  else
    echo "FAIL: ${label} (rc=${rc})"
    printf '  want: %s\n' "${want//$'\n'/ | }"
    printf '  got:  %s\n' "${got//$'\n'/ | }"
    FAIL=$((FAIL + 1))
  fi
}

# expect_trigger_raw LABEL DIR WANT file|stdin PRINTF_FORMAT
# Writes the list with printf (raw bytes: no added newline, CR kept) and compares
# the full stdout with the plain report plus review_trigger=WANT.
expect_trigger_raw() {
  local label="$1" dir="$2" want="$3" mode="$4" fmt="$5" list got rc base
  assert_fixture_dir "${WORK}"
  list="${WORK}/changed-raw-$((RAN + 1)).txt"
  # shellcheck disable=SC2059 # the format IS the fixture
  printf "${fmt}" >"${list}"
  if [[ "${mode}" == "stdin" ]]; then
    got="$(bash "${DETECTOR}" "${dir}" --changed-files - <"${list}" 2>&1)"
  else
    got="$(bash "${DETECTOR}" "${dir}" --changed-files "${list}" 2>&1)"
  fi
  rc=$?
  base="$(bash "${DETECTOR}" "${dir}" 2>&1)"
  RAN=$((RAN + 1))
  if [[ ${rc} -eq 0 && "${got}" == "${base}"$'\n'"review_trigger=${want}" ]]; then
    echo "PASS: ${label}"
    PASS=$((PASS + 1))
  else
    echo "FAIL: ${label} (rc=${rc})"
    printf '  got: %s\n' "${got//$'\n'/ | }"
    FAIL=$((FAIL + 1))
  fi
}

# expect_error LABEL WANT_RC STDERR_SUBSTRING ARGS...
expect_error() {
  local label="$1" want_rc="$2" needle="$3" out rc
  shift 3
  out="$(bash "${DETECTOR}" "$@" 2>&1 >/dev/null)"
  rc=$?
  RAN=$((RAN + 1))
  if [[ ${rc} -eq ${want_rc} && "${out}" == *"${needle}"* ]]; then
    echo "PASS: ${label}"
    PASS=$((PASS + 1))
  else
    echo "FAIL: ${label} (rc=${rc}, stderr=${out})"
    FAIL=$((FAIL + 1))
  fi
}

# expect_trigger LABEL DIR WANT CHANGED_PATH...  (stdout must be the plain report plus review_trigger=WANT)
expect_trigger() {
  local label="$1" dir="$2" want="$3" list got rc base
  shift 3
  assert_fixture_dir "${WORK}"
  list="${WORK}/changed-$((RAN + 1)).txt"
  printf '%s\n' "$@" >"${list}"
  got="$(bash "${DETECTOR}" "${dir}" --changed-files "${list}" 2>&1)"
  rc=$?
  # The full stdout must be the plain report plus exactly one trigger line.
  base="$(bash "${DETECTOR}" "${dir}" 2>&1)"
  RAN=$((RAN + 1))
  if [[ ${rc} -eq 0 && "${got}" == "${base}"$'\n'"review_trigger=${want}" ]]; then
    echo "PASS: ${label}"
    PASS=$((PASS + 1))
  else
    echo "FAIL: ${label} (rc=${rc})"
    printf '  got: %s\n' "${got//$'\n'/ | }"
    FAIL=$((FAIL + 1))
  fi
}

NEXT_PKG='{ "name": "web", "dependencies": { "next": "16.4.6", "react": "19.3.1", "react-dom": "19.3.1" } }'
REACT_PKG='{ "name": "spa", "dependencies": { "react": "19.3.1", "react-dom": "19.3.1" }, "devDependencies": { "vite": "7.0.0" } }'
NODE_PKG='{ "name": "api", "dependencies": { "express": "5.1.0" } }'

# --- Next.js selects the skill ---
d="$(fixture next-root)"; put "${d}/package.json" "${NEXT_PKG}"
expect "Next.js package.json at the root selects nextjs" "${d}" nextjs "." absent

d="$(fixture next-devdep-spacing)"
put "${d}/package.json" '{ "devDependencies": { "next"   :   "^16.0.0" } }'
expect "next under devDependencies with spacing before the colon" "${d}" nextjs "." absent

d="$(fixture next-value-next-line)"
put "${d}/package.json" "$(printf '{\n  "dependencies": {\n    "next":\n      "16.4.6"\n  }\n}')"
expect "a value on the line after the key still matches" "${d}" nextjs "." absent

d="$(fixture next-config-mts-only)"; put "${d}/next.config.mts" "export default {};"
expect "next.config.mts alone selects nextjs" "${d}" nextjs "." absent

d="$(fixture next-config-js-only)"; put "${d}/next.config.js" "module.exports = {};"
expect "next.config.js alone selects nextjs" "${d}" nextjs "." absent

d="$(fixture monorepo-one)"; put "${d}/package.json" '{ "name": "root", "private": true }'
put "${d}/apps/web/package.json" "${NEXT_PKG}"
expect "monorepo app at apps/web" "${d}" nextjs "apps/web" absent

d="$(fixture monorepo-two)"; put "${d}/apps/a/package.json" "${NEXT_PKG}"
put "${d}/apps/b/next.config.ts" "export default {};"
put "${d}/services/api/package.json" "${NODE_PKG}"
expect "two Next.js apps are both listed" "${d}" nextjs "apps/a apps/b" absent

d="$(fixture next-beats-react)"; put "${d}/apps/spa/package.json" "${REACT_PKG}"
put "${d}/apps/site/package.json" "${NEXT_PKG}"
expect "Next.js wins; the React app beside it is still listed" "${d}" nextjs "apps/site apps/spa" absent

d="$(fixture root-overrides)"
put "${d}/package.json" '{ "private": true, "pnpm": { "overrides": { "next": "16.4.6" } } }'
put "${d}/apps/web/package.json" "${NEXT_PKG}"
expect "root overrides naming next are ignored beside a nested app" "${d}" nextjs "apps/web" absent

d="$(fixture root-app-no-config)"; put "${d}/package.json" "${NEXT_PKG}"
put "${d}/app/page.tsx" "export default function Page() { return null; }"
put "${d}/apps/docs/package.json" "${NEXT_PKG}"
expect "a root app with an app/ dir but no config is kept beside a nested app" "${d}" nextjs ". apps/docs" absent

d="$(fixture root-next-config)"; put "${d}/next.config.ts" "export default {};"
put "${d}/apps/docs/package.json" "${NEXT_PKG}"
expect "a root next.config keeps the root beside a nested app" "${d}" nextjs ". apps/docs" absent

d="$(fixture root-src)"; put "${d}/package.json" "${REACT_PKG}"; mkdir -p "${d}/src"
put "${d}/apps/docs/package.json" "${NEXT_PKG}"
expect "a root src/ keeps the root beside a nested app" "${d}" nextjs ". apps/docs" absent

d="$(fixture root-pages)"; put "${d}/package.json" "${REACT_PKG}"; mkdir -p "${d}/pages"
put "${d}/apps/docs/package.json" "${NEXT_PKG}"
expect "a root pages/ keeps the root beside a nested app" "${d}" nextjs ". apps/docs" absent

d="$(fixture root-index-html)"; put "${d}/package.json" "${REACT_PKG}"; put "${d}/index.html" "<div id=root></div>"
put "${d}/apps/docs/package.json" "${NEXT_PKG}"
expect "a root index.html keeps the root beside a nested app" "${d}" nextjs ". apps/docs" absent

d="$(fixture root-override-react-app)"
put "${d}/package.json" '{ "name": "root", "private": true, "pnpm": { "overrides": { "next": "16.4.6" } } }'
put "${d}/apps/spa/package.json" "${REACT_PKG}"
expect "a root next override beside a React-only app reports react" "${d}" react "apps/spa" absent

d="$(fixture next-config-mjs-only)"; put "${d}/next.config.mjs" "export default {};"
expect "next.config.mjs alone selects nextjs" "${d}" nextjs "." absent

d="$(fixture templates-only)"; put "${d}/package.json" "${NODE_PKG}"
put "${d}/templates/site/package.json" "${NEXT_PKG}"
expect "templates/ trees are never searched" "${d}" none "" absent

d="$(fixture fixtures-only)"; put "${d}/package.json" "${NODE_PKG}"
put "${d}/fixtures/site/package.json" "${NEXT_PKG}"
expect "fixtures/ trees are never searched" "${d}" none "" absent

d="$(fixture space-name)"; put "${d}/apps/my web/package.json" "${NEXT_PKG}"
expect "a directory name with a space is skipped (documented)" "${d}" none "" absent

# A name "x<LF>.." with a child "outside-nl": split on newlines, the child reads
# as ../outside-nl, a directory OUTSIDE the project holding a Next.js app.
d="$(fixture newline-name)"; mkdir -p "${d}/x"$'\n'"../outside-nl"
put "${WORK}/outside-nl/package.json" "${NEXT_PKG}"
expect "a newline in a directory name cannot point the scan outside the project" "${d}" none "" absent

d="$(fixture u2028-name)"; put "${d}/x"$'\u2028'"review_trigger=false/package.json" "${REACT_PKG}"
expect "a U+2028 directory name is skipped under any locale" "${d}" none "" absent

d="$(fixture metachar-name)"; put "${d}/apps/\$(id)/package.json" "${NEXT_PKG}"
expect "a directory name with shell metacharacters is skipped" "${d}" none "" absent

d="$(fixture symlinked-pkg)"; put "${WORK}/outside-pkg/package.json" "${NEXT_PKG}"
mkdir -p "${d}/web"; ln -s "${WORK}/outside-pkg/package.json" "${d}/web/package.json"
expect "a symlinked package.json is not followed" "${d}" none "" absent

d="$(fixture symlinked-app)"; put "${d}/real/web/package.json" "${NEXT_PKG}"
mkdir -p "${d}/apps"; ln -s ../real/web "${d}/apps/web"
expect "a symlinked app dir is not followed (documented); its target is found" "${d}" nextjs "real/web" absent

# --- Bundled docs ---
d="$(fixture bundled-docs)"; put "${d}/apps/web/package.json" "${NEXT_PKG}"
put "${d}/apps/web/node_modules/next/dist/docs/index.mdx" "# docs"
expect "bundled docs in the app dir are reported" "${d}" nextjs "apps/web" present

d="$(fixture bundled-docs-root)"; put "${d}/package.json" '{ "name": "root", "private": true }'
put "${d}/apps/web/package.json" "${NEXT_PKG}"; mkdir -p "${d}/node_modules/next/dist/docs"
expect "bundled docs hoisted to the workspace root are reported" "${d}" nextjs "apps/web" present

# --- React-only and non-Next projects do not select Next.js ---
d="$(fixture react-only)"; put "${d}/package.json" "${REACT_PKG}"
expect "React-only app reports react" "${d}" react "." absent

d="$(fixture node-service)"; put "${d}/package.json" "${NODE_PKG}"
expect "Node service reports none" "${d}" none "" absent

d="$(fixture react-native)"
put "${d}/package.json" '{ "dependencies": { "react": "19.1.0", "react-native": "0.81.0" } }'
expect "React Native app reports none" "${d}" none "" absent

d="$(fixture expo)"
put "${d}/package.json" '{ "dependencies": { "react": "19.1.0", "expo": "54.0.0" } }'
expect "Expo app reports none" "${d}" none "" absent

d="$(fixture examples-only)"; put "${d}/package.json" "${NODE_PKG}"
put "${d}/examples/with-next/package.json" "${NEXT_PKG}"
expect "examples/ trees are never searched" "${d}" none "" absent

d="$(fixture lookalike-keys)"
put "${d}/package.json" '{ "dependencies": { "next-auth": "5.0.0", "@next/font": "14.0.0", "react-dom": "19.3.1" } }'
expect "next-auth, @next/font and react-dom do not match" "${d}" none "" absent

d="$(fixture node-modules-only)"; put "${d}/package.json" "${NODE_PKG}"
put "${d}/node_modules/next/package.json" '{ "name": "next", "dependencies": { "next": "16.4.6" } }'
put "${d}/node_modules/next/next.config.js" "module.exports = {};"
expect "node_modules is never searched" "${d}" none "" absent

d="$(fixture dot-dir-only)"; put "${d}/.cache/site/package.json" "${NEXT_PKG}"
expect "dot directories are never searched" "${d}" none "" absent

d="$(fixture too-deep)"; put "${d}/a/b/c/package.json" "${NEXT_PKG}"
expect "an app three levels deep is outside the scan (documented limit)" "${d}" none "" absent

d="$(fixture empty)"
expect "empty directory reports none" "${d}" none "" absent

d="$(fixture cjs-config)"; put "${d}/next.config.cjs" "module.exports = {};"
expect "next.config.cjs is not a file Next.js loads" "${d}" none "" absent

# --- Review trigger (--changed-files) ---
d="$(fixture trig-root)"; put "${d}/package.json" "${NEXT_PKG}"
expect_trigger "root app: a changed page triggers review" "${d}" true "app/page.tsx"
expect_trigger "root app: a README-only diff does not trigger" "${d}" false "README.md" "docs/guide.md"
expect_trigger "root app: next.config change triggers" "${d}" true "./next.config.ts"

d="$(fixture trig-mono)"; put "${d}/apps/web/package.json" "${NEXT_PKG}"
put "${d}/services/api/package.json" "${NODE_PKG}"
expect_trigger "monorepo: a TS change outside the app does not trigger" "${d}" false "services/api/src/index.ts" "plugins/x/y.ts"
expect_trigger "monorepo: a component change inside the app triggers" "${d}" true "services/api/src/index.ts" "apps/web/components/nav.tsx"
expect_trigger "monorepo: a sibling dir sharing the app prefix does not trigger" "${d}" false "apps/web-old/page.tsx"

d="$(fixture trig-react)"; put "${d}/package.json" "${REACT_PKG}"
expect_trigger "React-only app: a changed component triggers" "${d}" true "src/App.jsx"

d="$(fixture trig-mixed)"; put "${d}/apps/site/package.json" "${NEXT_PKG}"
put "${d}/apps/spa/package.json" "${REACT_PKG}"
expect_trigger "mixed monorepo: a change in the React app triggers" "${d}" true "apps/spa/src/page.mdx"

d="$(fixture trig-hoisted-react)"
put "${d}/package.json" '{ "private": true, "devDependencies": { "react": "19.3.1", "@storybook/react": "9.0.0" } }'
put "${d}/apps/web/package.json" "${NEXT_PKG}"
expect_trigger "hoisted root react: a tools/ change does not trigger" "${d}" false "tools/cli/index.ts"
expect "hoisted root react is not an app dir" "${d}" nextjs "apps/web" absent

d="$(fixture trig-stdin)"; put "${d}/apps/web/package.json" "${NEXT_PKG}"
expect_trigger_raw "stdin list (-) is read: an app change triggers" "${d}" true stdin 'apps/web/next.config.ts\n'
expect_trigger_raw "stdin list (-) is read: an outside change does not" "${d}" false stdin 'README.md\n'
expect_trigger_raw "a list without a trailing newline is read" "${d}" true file 'apps/web/app/page.tsx'
expect_trigger_raw "a CRLF list is read" "${d}" true file 'README.md\r\napps/web/app/page.tsx\r\n'
expect_trigger_raw "a git-quoted path (core.quotePath) is read" "${d}" true file '"apps/web/app/caf\\303\\251.tsx"\n'
expect_trigger "a ./-prefixed path inside a nested app triggers" "${d}" true "./apps/web/app/page.tsx"
expect_trigger "an app package.json change alone triggers" "${d}" true "apps/web/package.json"
expect_trigger "an app lockfile change alone triggers" "${d}" true "apps/web/pnpm-lock.yaml"
expect_trigger "an app .env change alone triggers" "${d}" true "apps/web/.env.production"
expect_trigger "an app eslint.config.mjs change triggers" "${d}" true "apps/web/eslint.config.mjs"
expect_trigger "an app .eslintrc.json change triggers" "${d}" true "apps/web/.eslintrc.json"
expect_trigger "an app biome.json change triggers" "${d}" true "apps/web/biome.json"
expect_trigger "an app .css change triggers" "${d}" true "apps/web/app/globals.css"
expect_trigger "an app .js change triggers" "${d}" true "apps/web/lib/a.js"
expect_trigger "an app .mjs change triggers" "${d}" true "apps/web/scripts/b.mjs"
expect_trigger "an app .less change triggers" "${d}" true "apps/web/styles/c.less"
expect_trigger "an app .json data file does not trigger" "${d}" false "apps/web/messages/en.json"
expect_trigger "an app tsconfig change triggers" "${d}" true "apps/web/tsconfig.json"

d="$(fixture trig-none)"; put "${d}/package.json" "${NODE_PKG}"
expect_trigger "non-Next project never triggers" "${d}" false "src/index.ts" "package.json"

# --- Errors ---
expect_error "missing changed-files list exits 1" 1 "not found" "${WORK}" --changed-files "${WORK}/no-such-list"
expect_error "missing directory exits 1" 1 "not a directory" "${WORK}/does-not-exist"
expect_error "two arguments exit 1 with usage" 1 "usage:" "${WORK}" "${WORK}"
expect_error "an unknown flag exits 1 with usage" 1 "usage:" "${WORK}" -x
expect_error "an empty --changed-files value exits 1" 1 "usage:" "${WORK}" --changed-files ""

# --- Verdict ---
echo "=== detect-nextjs-react: ${PASS} passed, ${FAIL} failed (${RAN}/${EXPECTED_CASES} cases ran) ==="
if [[ ${RAN} -ne ${EXPECTED_CASES} ]]; then
  echo "FAIL: ran ${RAN} cases, expected ${EXPECTED_CASES}"
  exit 1
fi
# The verdict is PASS == EXPECTED_CASES, so deleting a FAIL branch or a case cannot go green.
[[ ${FAIL} -eq 0 && ${PASS} -eq ${EXPECTED_CASES} ]]
