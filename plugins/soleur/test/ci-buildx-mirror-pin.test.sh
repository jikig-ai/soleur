#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Guard 1 UNIT suite (#14288, plan 2026-12-16-ci-eliminate-unauthenticated-docker-hub-pulls, Guard Contract):
# every docker/setup-buildx-action step bootstraps BuildKit only from the pinned mirror.gcr.io image.
#
# HOW. Runs the shared checker plugins/soleur/test/lib/check-buildx-pins.sh over synthetic mini-trees built
# from one compliant step template (tag v0.0.0, digest sha256: + 64 x `a`), so this suite is NOT a rotation
# follower and no row moves on an unrelated workflow edit. The one exception is row 23, the integration row
# over copies of the four real files that carry a setup-buildx step. The tracked-tree property is the
# sibling ci-buildx-mirror-pin-live.test.sh (always-on).
#
# Every RED row asserts rc 1 AND that one violation line names the mutated file AND cites the rotation
# runbook (harness row a). Every must-PASS row asserts rc 0 AND that the output is exactly the
# `<N> setup-buildx steps checked` line (harness row b). Every mutation is applied by `rewrite`, which
# refuses (rc 2) when the edit did not change the file, so a stale anchor cannot turn a RED row into a
# fixture that never mutated. The assertion floor is checked with printf + exit 1 before print_results,
# never through the assert helpers, and an instrument self-test at the top proves a known pass and a known
# fail each move their counter (ADR-193; harness row c).
#
# CHECKER-MUTANT AUDIT (harness row d) -- run 2026-12-16, each mutant applied in place to the checker from a
# pristine copy, which was restored and cmp-verified byte-identical after every row. Instrument control:
# unmutated, GREEN 122/122, rc 0, both before and after the matrix. Every mutant exited 1 with the rows below RED:
#   C1   clause 1 neutered (per-step pin count never checked)      rows 1, 4, 8, 12a, 12b, 14, 16, 17, 19, 23
#   C1b  clause 1 second half neutered (driver-opts outside a step) row 15
#   C2   clause 2 neutered (non-canonical driver-opts allowed)      rows 3, 9, 20, 21a, 21b
#   C3a  clause 3 neutered (distinct pin values allowed)            rows 6, 18
#   C3b  clause 3 step-total floor neutered                         rows 5a, 5b
#   C4   clause 4 neutered (driver/append/endpoint/buildkitd-*/config keys allowed)  rows 7, 10 (all six), 11
#   C5   clause 5 neutered (buildx create allowed)                  rows 13a, 13b, 13c
#   C6   clause 6 neutered (registry overrides allowed)             rows 22a, 22b, 22c
#   W1   case-sensitive `uses:` match                               row 8
#   W2   per-tree counting (pins == steps over the tree, no step scoping)  rows 1, 4, 8, 12a, 12b, 14, 15, 16, 17, 19, 23
#   W3   digest-only set key                                        row 18
#   W4   `*.yml`-only glob                                          rows 12a, 12b
#   W5   step boundary split on every dash-space line               must-PASS P6
#   W6   clause 5 without trailing-backslash joining                row 13c
#   W7   unescaped dots in the mirror host                          row 20
#   W8   `{64,}` digest length                                      row 21a
#   W9   comment lines not excluded                                 must-PASS P1, P8
#   W10  clause 5 allowlist widened to a plugins/soleur/test/ prefix  row 13b
#   W11  clause 6 exclusion widened from fixtures-* to .github/scripts/test/  row 22c
#   H1   the runbook citation dropped from the failure message      every RED row (harness row a)
# Second audit, 2026-12-17 (review fixes TD-2, G1-ESCAPE-COMPOSITE, structural 1c/3a, AN-4, TD-6), run on a
# sandbox copy of the checker/suite, never the live tree. Instrument control: unmutated, GREEN 164/164, rc 0.
# Each mutant exited 1 with the rows below RED:
#   C1w  pin counted anywhere in the step (no with: parent check)  rows 24a, 24b, 24c
#   C1c  with: parent accepted at any column (no step-key column)  row 24c
#   C3m  old "Expected: image=<reference>" not-identical message   row 6
#   S1   clause 1-4 scope back to .github/workflows|actions only   P11, rows 25a, 25b
#   C5r  BX_CREATE_RE back to buildx[[:space:]]+create             rows 13d, 13e, 13f, 13g
#   C5b  BX_CREATE_RE without its word boundaries                  must-PASS P12
#   W6'  clause 5 awk continuation join removed                    rows 13c, 13g
#   C6d  docker-image:// dropped from BX_RELAX_RE                  row 22d
#   I1   assert helpers forced to PASS++ and the checker stubbed   instrument self-test (exit 1)
#   I2   a block of rows deleted                                   assertion floor (exit 1)
# Rows 2 and 19 survive C2 / W9 on purpose: the step still has no canonical pin, so clause 1 keeps them RED.
#
# Run: bash plugins/soleur/test/ci-buildx-mirror-pin.test.sh

set -euo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CHECKER="$SCRIPT_DIR/lib/check-buildx-pins.sh"
RUNBOOK="knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md"

case "$SCRIPT_DIR" in
  /?*) : ;;
  *) echo "FATAL: SCRIPT_DIR is not absolute: ${SCRIPT_DIR:-<empty>}" >&2; exit 2 ;;
esac

# Owning trap installed BEFORE the helper is sourced: test-helpers.sh composes its incident-sandbox cleanup
# over an existing EXIT trap, whereas a trap installed afterwards replaces it (#8659).
TMP_ROOT=$(mktemp -d -t buildx-mirror-pin.XXXXXXXX) || { echo "FATAL: cannot create scratch root" >&2; exit 2; }
: "${TMP_ROOT:?}"
[[ "$TMP_ROOT" == /* && -d "$TMP_ROOT" && ! -L "$TMP_ROOT" ]] || { echo "FATAL: bad scratch root" >&2; exit 2; }
readonly TMP_ROOT
trap 'rm -rf -- "$TMP_ROOT"' EXIT INT TERM

# shellcheck source=test-helpers.sh
source "$SCRIPT_DIR/test-helpers.sh"
assert_fixture_dir "$TMP_ROOT"
[[ -f "$CHECKER" ]] || { echo "FATAL: checker missing at $CHECKER" >&2; exit 2; }
# shellcheck source=lib/check-buildx-pins.sh
source "$CHECKER"

# Instrument self-test (ADR-193): a known pass and a known fail must each move their counter, so an
# assert helper forced to always pass (or always fail) cannot report this suite green. Reset after.
assert_eq instrument instrument "instrument self-test: known pass" >/dev/null
assert_contains "instrument" "tampered" "instrument self-test: known fail" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf 'INSTRUMENT SELF-TEST FAILED: known pass/fail moved PASS=%s FAIL=%s (want 1/1); the assert helpers are broken\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS=0; FAIL=0

A64="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
B64="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
[[ ${#A64} -eq 64 && ${#B64} -eq 64 ]] || { echo "FATAL: synthetic digest is not 64 hex" >&2; exit 2; }
PIN="driver-opts: image=mirror.gcr.io/moby/buildkit:v0.0.0@sha256:$A64"

# ---------------------------------------------------------------- fixture helpers
T=""
# new_tree <name>: a compliant mini-tree -- two pinned files plus one workflow without buildx. Sets T.
new_tree() {
  T="$TMP_ROOT/$1"
  assert_fixture_dir "$T"
  [[ ! -e "$T" ]] || { echo "FATAL: tree $1 already exists" >&2; exit 2; }
  mkdir -p "$T/.github/workflows"
  cat > "$T/.github/workflows/reusable-release.yml" <<'YAML'
name: release
on: workflow_call
jobs:
  release:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout
        uses: actions/checkout@0000000000000000000000000000000000000000 # v4.2.2
      - name: Set up Docker Buildx
        if: inputs.docker_image != ''
        uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
        with:
          driver-opts: image=mirror.gcr.io/moby/buildkit:v0.0.0@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa

      - name: Build and push
        uses: docker/build-push-action@2222222222222222222222222222222222222222 # v6.19.2
        with:
          context: app
          push: true
YAML
  cat > "$T/.github/workflows/ci.yml" <<'YAML'
name: ci
on: pull_request
jobs:
  web-platform-build:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout
        uses: actions/checkout@0000000000000000000000000000000000000000 # v4.2.2
      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
        with:
          driver-opts: image=mirror.gcr.io/moby/buildkit:v0.0.0@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa

      - name: Build the builder stage
        uses: docker/build-push-action@2222222222222222222222222222222222222222 # v6.19.2
        with:
          context: app
          push: false
YAML
  cat > "$T/.github/workflows/other.yml" <<'YAML'
name: other
on: push
jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - name: Setup node
        uses: actions/setup-node@3333333333333333333333333333333333333333 # v4
        with:
          node-version: 24
      - name: Lint
        run: |
          echo lint
YAML
}

# put <relpath>: write stdin to $T/<relpath>.
put() {
  mkdir -p "$(dirname "$T/$1")"
  cat > "$T/$1"
}

# rewrite <relpath> <from> <to>: replace the first literal occurrence; refuse when nothing changed.
rewrite() {
  local f="$T/$1" c n
  [[ -f "$f" ]] || { echo "FATAL: rewrite target $1 missing" >&2; exit 2; }
  c="$(<"$f")"
  n="${c/"$2"/"$3"}"
  [[ "$n" != "$c" ]] || { echo "FATAL: rewrite of $1 did not apply (anchor not found)" >&2; exit 2; }
  printf '%s\n' "$n" > "$f"
}

OUT=""
RC=0
# run_check [--empty]: run the checker over every file of $T (or over no file at all).
run_check() {
  local -a files=()
  if [[ "${1-}" != "--empty" ]]; then
    mapfile -t files < <(find "$T" -type f | LC_ALL=C sort)
  fi
  RC=0
  OUT="$(check_buildx_pins "$T" ${files[@]+"${files[@]}"})" || RC=$?
}

# names <path>: "yes" when one violation line starts with <path>: and cites the rotation runbook.
names() {
  local l
  while IFS= read -r l; do
    if [[ "$l" == "$1:"* && "$l" == *"Rotation: $RUNBOOK" ]]; then printf yes; return 0; fi
  done <<< "$OUT"
  printf no
}

# expect_red <label> <path> [needle]
expect_red() {
  run_check
  assert_eq 1 "$RC" "$1: checker exits 1"
  assert_eq yes "$(names "$2")" "$1: a violation line names $2 and cites the runbook"
  if [[ -n "${3-}" ]]; then assert_contains "$OUT" "$3" "$1: violation says '$3'"; fi
}

# expect_pass <label> <steps>
expect_pass() {
  run_check
  assert_eq 0 "$RC" "$1: checker exits 0"
  assert_eq "$2 setup-buildx steps checked" "$OUT" "$1: no violation, $2 steps counted"
}

echo "=== ci-buildx-mirror-pin (Guard 1 unit) ==="

# ---------------------------------------------------------------- control + must-PASS rows (harness b)
new_tree control
expect_pass "control (P3: the real 'uses: ...@<sha> # v3.12.0' trailing-comment shape)" 2

new_tree p1
rewrite .github/workflows/other.yml "      - name: Lint" "      # - name: Set up Docker Buildx
      #   uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
      - name: Lint"
expect_pass "P1 commented-out setup-buildx uses: line" 2

new_tree p2
rewrite .github/workflows/ci.yml "        with:
          $PIN" "        with:
          install: false
          $PIN"
expect_pass "P2 install: false on a pinned step" 2

new_tree p4
rewrite .github/workflows/ci.yml "      - name: Build the builder stage" "      - name: Set up a second Docker Buildx
        uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
        with:
          $PIN
      - name: Build the builder stage"
expect_pass "P4 a file with two pinned steps" 3

new_tree p5
rewrite .github/workflows/ci.yml "        uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
        with:
          $PIN" "        with:
          $PIN
        uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0"
expect_pass "P5 with: listed before uses:" 2

new_tree p6
rewrite .github/workflows/ci.yml "        with:
          $PIN" "        run: |
          - a dash-space line inside a run block
          echo done
        with:
          $PIN"
expect_pass "P6 dash-space line inside run: | between uses: and driver-opts:" 2

new_tree p7
put apps/web-platform/scripts/buildkit-cache-ab.sh <<'SH'
#!/usr/bin/env bash
docker buildx create --driver docker-container --name ab-arm
SH
put knowledge-base/notes.md <<'MD'
Run `docker buildx create --use` locally to reproduce.
MD
expect_pass "P7 buildx create in the allowlisted A/B tool and under knowledge-base/" 2

new_tree p8
put .github/scripts/test/fixtures-registry.sh <<'SH'
#!/usr/bin/env bash
printf '{"insecure-registries": ["10.0.0.1:5000"]}\n'
SH
rewrite .github/workflows/other.yml "          echo lint" "          echo lint
          # registry-mirrors and BUILDX_CONFIG are never set here"
expect_pass "P8 registry override only in .github/scripts/test/fixtures-* and in a comment" 2

new_tree p9
rewrite .github/workflows/ci.yml "        with:
          $PIN" "        with:
          install: false

          # a comment between sibling inputs
          $PIN
          use: true
          platforms: linux/amd64"
expect_pass "P9 with: pin with sibling inputs before and after, a blank and a comment line" 2

new_tree p10
rewrite .github/workflows/ci.yml "      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0" "      - uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
        name: Set up Docker Buildx"
expect_pass "P10 uses: on the step's dash line, with: at the step key column" 2

new_tree p11
put ci/build/action.yml <<YAML
name: build
description: synthetic composite action outside .github/
runs:
  using: composite
  steps:
    - name: Set up Docker Buildx
      uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
      with:
        $PIN
YAML
expect_pass "P11 compliant composite action at ci/build/action.yml is scanned and counted" 3

new_tree p12
put scripts/prose.sh <<'SH'
#!/usr/bin/env bash
echo "the builder creates a cache, then the builder will create layers"
docker buildx build --builder ci-builder --push .
docker buildx inspect --bootstrap && echo create
echo "rebuilder create is not docker"
# docker buildx create --use   (a comment is not a command)
SH
expect_pass "P12 builder/buildx prose and non-create commands in a script" 2

new_tree p13
put .github/scripts/test/fixtures-ctx.sh <<'SH'
#!/usr/bin/env bash
printf 'build-contexts: base=docker-image://alpine:3.20\n'
SH
expect_pass "P13 docker-image:// only in .github/scripts/test/fixtures-*" 2

# ---------------------------------------------------------------- mutation matrix (RED rows)
new_tree r1
rewrite .github/workflows/ci.yml "        with:
          $PIN
" ""
expect_red "row 1 driver-opts deleted from one of two pinned files" .github/workflows/ci.yml "no pinned driver-opts line"

new_tree r2
rewrite .github/workflows/ci.yml "image=mirror.gcr.io/moby/buildkit:" "image=moby/buildkit:"
expect_red "row 2 implicit docker.io image" .github/workflows/ci.yml

new_tree r3
rewrite .github/workflows/ci.yml "image=mirror.gcr.io/moby/buildkit:v0.0.0@sha256:$A64" "image=mirror.gcr.io/moby/buildkit:buildx-stable-1"
expect_red "row 3 tag-only mirror image" .github/workflows/ci.yml "single-line pinned mirror form"

new_tree r4
rewrite .github/workflows/ci.yml "      - name: Build the builder stage" "      - name: Set up another Docker Buildx
        uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
      - name: Build the builder stage"
expect_red "row 4 second unpinned setup-buildx step in a pinned file" .github/workflows/ci.yml "no pinned driver-opts line"

new_tree r5a
run_check --empty
assert_eq 1 "$RC" "row 5a empty file list: checker exits 1"
assert_eq yes "$(names .github/workflows)" "row 5a empty file list: floor violation cites the runbook"
assert_contains "$OUT" "0 setup-buildx steps checked" "row 5a empty file list: zero steps reported"

new_tree r5b
rm -f -- "$T/.github/workflows/ci.yml" "$T/.github/workflows/reusable-release.yml"
expect_red "row 5b no setup-buildx step in the tree" .github/workflows "no docker/setup-buildx-action step found"

new_tree r6
rewrite .github/workflows/ci.yml "sha256:$A64" "sha256:$B64"
expect_red "row 6 one file with a different well-formed digest" .github/workflows/ci.yml "disagree"
assert_contains "$OUT" "for reference only, the value in reusable-release.yml" "row 6: the reference value is labelled reference-only, not as the expected pin"
assert_contains "$OUT" "rotate EVERY setup-buildx site to it per the runbook" "row 6: the fix says rotate every site per the runbook"

new_tree r7
rewrite .github/workflows/ci.yml "        with:
          $PIN" "        with:
          driver: docker
          $PIN"
expect_red "row 7 driver: docker added" .github/workflows/ci.yml "key 'driver'"

new_tree r8
rewrite .github/workflows/ci.yml "        uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
        with:
          $PIN
" "        uses: Docker/Setup-Buildx-Action@1111111111111111111111111111111111111111 # v3.12.0
"
expect_red "row 8 mixed-case uses: without a pin" .github/workflows/ci.yml "no pinned driver-opts line"

new_tree r9
rewrite .github/workflows/ci.yml "          $PIN" "          driver-opts: |
            image=mirror.gcr.io/moby/buildkit:v0.0.0@sha256:$A64
            network=host"
expect_red "row 9 driver-opts block scalar plus network=host" .github/workflows/ci.yml "single-line pinned mirror form"

for key in buildkitd-config-inline config-inline config buildkitd-config buildkitd-flags endpoint; do
  new_tree "r10-$key"
  rewrite .github/workflows/ci.yml "        with:
          $PIN" "        with:
          $key: synthetic-value
          $PIN"
  expect_red "row 10 $key: in a buildx file" .github/workflows/ci.yml "key '$key'"
done

new_tree r11
rewrite .github/workflows/ci.yml "        with:
          $PIN" "        with:
          $PIN
          append: |
            - name: node2"
expect_red "row 11 append: with a second node" .github/workflows/ci.yml "key 'append'"

new_tree r12a
put .github/actions/a/b/action.yaml <<'YAML'
name: nested
description: synthetic composite action
runs:
  using: composite
  steps:
    - name: Set up Docker Buildx
      uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
YAML
expect_red "row 12a unpinned step in nested .github/actions/a/b/action.yaml" .github/actions/a/b/action.yaml "no pinned driver-opts line"

new_tree r12b
put .github/workflows/x.yaml <<'YAML'
name: x
on: push
jobs:
  x:
    runs-on: ubuntu-latest
    steps:
      - uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
YAML
expect_red "row 12b unpinned step in .github/workflows/x.yaml" .github/workflows/x.yaml "no pinned driver-opts line"

new_tree r13a
put scripts/x.sh <<'SH'
#!/usr/bin/env bash
docker buildx create --use
SH
expect_red "row 13a buildx create in scripts/x.sh" scripts/x.sh "buildx create"

new_tree r13b
put plugins/soleur/test/other.test.sh <<'SH'
#!/usr/bin/env bash
docker buildx create --use
SH
expect_red "row 13b buildx create in plugins/soleur/test/other.test.sh" plugins/soleur/test/other.test.sh "buildx create"

new_tree r13c
put scripts/y.sh <<'SH'
#!/usr/bin/env bash
docker buildx \
  create --use
SH
expect_red "row 13c buildx create split across a trailing backslash" scripts/y.sh "buildx create"

new_tree r13d
put scripts/d.sh <<'SH'
#!/usr/bin/env bash
docker buildx --debug create --use
SH
expect_red "row 13d buildx --debug create (global flag before create)" scripts/d.sh "builder create"

new_tree r13e
put scripts/e.sh <<'SH'
#!/usr/bin/env bash
docker buildx --builder ci-builder create --use
SH
expect_red "row 13e buildx --builder <name> create (flag with a separate value)" scripts/e.sh "builder create"

new_tree r13f
put scripts/f.sh <<'SH'
#!/usr/bin/env bash
docker builder create --use
SH
expect_red "row 13f docker builder create" scripts/f.sh "builder create"

new_tree r13g
put scripts/g.sh <<'SH'
#!/usr/bin/env bash
docker buildx --builder=ci --debug \
  create --use
SH
expect_red "row 13g buildx --builder=x --debug create split across a backslash" scripts/g.sh "builder create"

new_tree r14
rewrite .github/workflows/ci.yml "        with:
          $PIN
" ""
rewrite .github/workflows/other.yml "          node-version: 24" "          node-version: 24
          $PIN"
expect_red "row 14 pin moved from A's buildx step to B's non-buildx step (counts equal)" .github/workflows/ci.yml "no pinned driver-opts line"

new_tree r15
rewrite .github/workflows/ci.yml "        with:
          $PIN
" ""
rewrite .github/workflows/ci.yml "          push: false" "          push: false
          $PIN"
expect_red "row 15 pin moved under the NEXT step's with:" .github/workflows/ci.yml "outside every setup-buildx step"

new_tree r16
rewrite .github/workflows/ci.yml "          $PIN" "          $PIN
          $PIN"
expect_red "row 16 two pin lines in one step" .github/workflows/ci.yml "2 pinned driver-opts lines"

new_tree r17
rewrite .github/workflows/ci.yml "        uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
        with:
          $PIN
" "        uses: \"docker/setup-buildx-action@1111111111111111111111111111111111111111\" # v3.12.0
"
expect_red "row 17 quoted uses: without a pin" .github/workflows/ci.yml "no pinned driver-opts line"

new_tree r18
rewrite .github/workflows/ci.yml "buildkit:v0.0.0@sha256:$A64" "buildkit:v0.0.1@sha256:$A64"
expect_red "row 18 same digest, different tag" .github/workflows/ci.yml "disagree"

new_tree r19
rewrite .github/workflows/ci.yml "          $PIN" "          # $PIN"
expect_red "row 19 pin line commented out" .github/workflows/ci.yml "no pinned driver-opts line"

new_tree r20
rewrite .github/workflows/ci.yml "image=mirror.gcr.io/" "image=mirrorXgcrXio/"
expect_red "row 20 unescaped-dot host mirrorXgcrXio" .github/workflows/ci.yml "single-line pinned mirror form"

new_tree r21a
rewrite .github/workflows/ci.yml "sha256:$A64" "sha256:${A64}a"
expect_red "row 21a 65-hex digest" .github/workflows/ci.yml "single-line pinned mirror form"

new_tree r21b
rewrite .github/workflows/ci.yml "sha256:$A64" "sha256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
expect_red "row 21b uppercase-hex digest" .github/workflows/ci.yml "single-line pinned mirror form"

new_tree r22a
rewrite .github/workflows/other.yml "          echo lint" "          echo lint
          printf '[registry]\n' > /etc/buildkit/buildkitd.default.toml"
expect_red "row 22a run: step writes buildkitd.default.toml" .github/workflows/other.yml "BuildKit registry/config override"

new_tree r22b
rewrite .github/workflows/other.yml "      - name: Lint" "      - name: Lint
        env:
          BUILDX_CONFIG: /tmp/buildx"
expect_red "row 22b env: BUILDX_CONFIG entry" .github/workflows/other.yml "BuildKit registry/config override"

new_tree r22c
put .github/scripts/test/run-fixtures.sh <<'SH'
#!/usr/bin/env bash
printf '{"registry-mirrors": ["https://mirror.example.invalid"]}\n'
SH
expect_red "row 22c override in .github/scripts/test/ outside fixtures-*" .github/scripts/test/run-fixtures.sh "BuildKit registry/config override"

new_tree r22d
rewrite .github/workflows/ci.yml "          context: app
          push: false" "          context: app
          push: false
          build-contexts: base=docker-image://alpine:3.20"
expect_red "row 22d build-contexts docker-image:// named-context override" .github/workflows/ci.yml "docker-image:// named context"

# ---------------------------------------------------------------- the pin must be an input under with:
new_tree r24a
rewrite .github/workflows/ci.yml "        with:
          $PIN" "        env:
          $PIN"
expect_red "row 24a pin under env: instead of with:" .github/workflows/ci.yml "not an input under this setup-buildx step's with:"

new_tree r24b
rewrite .github/workflows/ci.yml "          $PIN" "          platforms: |
            $PIN"
expect_red "row 24b pin inside another input's block scalar" .github/workflows/ci.yml "not an input under this setup-buildx step's with:"

new_tree r24c
rewrite .github/workflows/ci.yml "        with:
          $PIN" "        env:
          with:
            $PIN"
expect_red "row 24c pin under a with: nested below the step key column" .github/workflows/ci.yml "not an input under this setup-buildx step's with:"

# ---------------------------------------------------------------- composite actions outside .github/
new_tree r25a
put ci/build/action.yml <<'YAML'
name: build
description: synthetic composite action outside .github/
runs:
  using: composite
  steps:
    - name: Set up Docker Buildx
      uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
YAML
expect_red "row 25a unpinned step in ci/build/action.yml (used as ./ci/build)" ci/build/action.yml "no pinned driver-opts line"

new_tree r25b
put tools/x/action.yaml <<'YAML'
name: x
description: synthetic composite action outside .github/
runs:
  using: composite
  steps:
    - uses: docker/setup-buildx-action@1111111111111111111111111111111111111111 # v3.12.0
YAML
expect_red "row 25b unpinned step in tools/x/action.yaml" tools/x/action.yaml "no pinned driver-opts line"

# ---------------------------------------------------------------- row 23: integration over the four real files
REAL=(
  .github/workflows/ci.yml
  .github/workflows/reusable-release.yml
  .github/workflows/build-inngest-config-bundle.yml
  .github/workflows/egress-chain-measure.yml
)
T="$TMP_ROOT/r23"
assert_fixture_dir "$T"
for r in "${REAL[@]}"; do
  [[ -f "$REPO_ROOT/$r" ]] || { echo "FATAL: real workflow $r missing" >&2; exit 2; }
  mkdir -p "$(dirname "$T/$r")"
  cp -- "$REPO_ROOT/$r" "$T/$r"
done
expect_pass "row 23 control: copies of the four real setup-buildx files" 4
before=$(wc -l < "$T/.github/workflows/egress-chain-measure.yml")
kept=""
while IFS= read -r l || [[ -n "$l" ]]; do
  [[ "$l" =~ ^[[:space:]]*driver-opts: ]] && continue
  kept+="$l"$'\n'
done < "$T/.github/workflows/egress-chain-measure.yml"
printf '%s' "$kept" > "$T/.github/workflows/egress-chain-measure.yml"
after=$(wc -l < "$T/.github/workflows/egress-chain-measure.yml")
[[ $((before - after)) -eq 1 ]] || { echo "FATAL: row 23 mutation removed $((before - after)) lines, expected 1" >&2; exit 2; }
expect_red "row 23 pin deleted from the real egress-chain-measure.yml copy" .github/workflows/egress-chain-measure.yml "no pinned driver-opts line"

# Assertion floor (ADR-193): reported directly, never through the assert helpers.
UNIT_FLOOR=164
if (( PASS + FAIL < UNIT_FLOOR )); then
  printf 'ANTI-VACUITY FLOOR TRIPPED: %s assertion(s) ran, expected %s\n' "$((PASS + FAIL))" "$UNIT_FLOOR" >&2
  exit 1
fi

echo ""
print_results "$UNIT_FLOOR"
