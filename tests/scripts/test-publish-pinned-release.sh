#!/usr/bin/env bash
# Behavioural rows for scripts/lib/publish-pinned-release.sh (keyward slice B-2, #13890; CTO
# rulings T3, C5, D2). Both B-2 publishers call it: the `publish` job of
# .github/workflows/keyward-host.yml and .github/workflows/publish-git-data-assets.yml.
#
# The contract: this repo's releases are IMMUTABLE (`gh api repos/jikig-ai/soleur/immutable-releases`
# answered {"enabled":true} on 2026-12-14), so a published release can never take an upload and a
# deleted tag can never be reused (learning 2026-09-28-this-repos-releases-are-immutable-and-my-stub-
# could-not-know.md). The lib therefore (1) checks the local files against the committed pin before
# any gh call, (2) on an absent tag deletes stale drafts, creates a draft prerelease, uploads, then
# publishes `--prerelease --latest=false`, and (3) on an existing tag never uploads: it downloads the
# assets and runs `sha256sum -c` against the pin, exit 0 on a match, fail on a mismatch naming the
# release author (the squat runbook, D2).
#
# The stub `gh` routes on argv POSITION and REFUSES every call it was not told to expect; refusals go
# to $STUB_ERR, which every row checks. Fixtures are synthesized (cq-test-fixtures-synthesized-only).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SUT="$ROOT/scripts/lib/publish-pinned-release.sh"

PASS=0; FAIL=0; FAILURES=()
pass() { echo "  pass: $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); FAILURES+=("$1"); }

TMP="$(mktemp -d)" || exit 2
trap 'rm -rf "$TMP"' EXIT

TAG=keyward-host-0123456789abcdef-g1
mkdir -p "$TMP/bin" "$TMP/src"
printf 'AMD64-BYTES' > "$TMP/src/keyward-host-linux-amd64"
printf 'ARM64-BYTES' > "$TMP/src/keyward-host-linux-arm64"
sha() { sha256sum "$1" | cut -d' ' -f1; }
A_SHA=$(sha "$TMP/src/keyward-host-linux-amd64")
B_SHA=$(sha "$TMP/src/keyward-host-linux-arm64")
RSHA=$(printf 'r%.0s' {1..64} | sha256sum | cut -d' ' -f1)
# The keyward pin: build.sh release stdout minus `out` (two sha256sum lines + recipient_sha256).
PIN="$TMP/keyward-host.sha256"
printf '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\nrecipient_sha256 %s\n' "$A_SHA" "$B_SHA" "$RSHA" > "$PIN"

cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
refuse() { printf 'stub-gh: %s\n' "$*" >> "$STUB_ERR"; exit 64; }
R=repos/jikig-ai/soleur
case " $* " in *" --clobber "*) refuse "clobber is forbidden: $*" ;; esac
arg_after() { local k="$1"; shift; local prev=""; for a in "$@"; do [[ "$prev" == "$k" ]] && { printf '%s' "$a"; return; }; prev="$a"; done; }
assets_json() { # the uploaded assets the release holds in this mode
  case "$STUB_MODE" in
    noasset) echo '[{"name":"keyward-host-linux-amd64","state":"uploaded"}]' ;;
    partial) echo '[{"name":"keyward-host-linux-amd64","state":"uploaded"},{"name":"keyward-host-linux-arm64","state":"starter"}]' ;;
    extra) echo '[{"name":"keyward-host-linux-amd64","state":"uploaded"},{"name":"keyward-host-linux-arm64","state":"uploaded"},{"name":"evil.sh","state":"uploaded"}]' ;;
    *) echo '[{"name":"keyward-host-linux-amd64","state":"uploaded"},{"name":"keyward-host-linux-arm64","state":"uploaded"}]' ;;
  esac
}
case "${1:-} ${2:-}" in
  "api $R/releases/tags/$STUB_TAG")
    [[ $# -eq 2 ]] || refuse "tag read with extra args: $*"
    if [[ -f "$STUB_STATE/published" ]]; then
      echo "{\"author\":{\"login\":\"squatter-bot\"},\"prerelease\":true,\"assets\":$(assets_json)}"; exit 0
    fi
    case "$STUB_MODE" in
      absent|draft|postmismatch) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      apierr) echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1 ;;
      *) touch "$STUB_STATE/published"; echo "{\"author\":{\"login\":\"squatter-bot\"},\"prerelease\":true,\"assets\":$(assets_json)}"; exit 0 ;;
    esac ;;
  "api --paginate")
    [[ "${3:-}" == "$R/releases?per_page=100" ]] || refuse "draft listing on an unexpected url: $*"
    q="$(arg_after --jq "$@")"
    [[ "$q" == *'.draft == true'* && "$q" == *"$STUB_TAG"* ]] || refuse "draft listing not filtered by draft+tag: $q"
    [[ "$STUB_MODE" == draft ]] && echo 4242
    exit 0 ;;
  "api -X")
    [[ "${3:-} ${4:-}" == "DELETE $R/releases/4242" && "$STUB_MODE" == draft ]] || refuse "unexpected delete: $*"
    touch "$STUB_STATE/deleted"; exit 0 ;;
  "release create")
    [[ "${3:-}" == "$STUB_TAG" ]] || refuse "create for tag [${3:-}]"
    [[ "$(arg_after --repo "$@")" == jikig-ai/soleur ]] || refuse "create without --repo: $*"
    [[ "$STUB_MODE" == absent || "$STUB_MODE" == postmismatch || ( "$STUB_MODE" == draft && -f "$STUB_STATE/deleted" ) ]] \
      || refuse "create in mode $STUB_MODE (stale draft not deleted?)"
    [[ " $* " == *" --draft "* && " $* " == *" --prerelease "* ]] || refuse "create not as a draft prerelease: $*"
    [[ "$(arg_after --target "$@")" == abc123 ]] || refuse "create without --target abc123: $*"
    touch "$STUB_STATE/created"; exit 0 ;;
  "release upload")
    [[ "${3:-}" == "$STUB_TAG" && -f "$STUB_STATE/created" && ! -f "$STUB_STATE/published" ]] || refuse "upload for tag [${3:-}], before create or after publish"
    shift 3; n=0
    while (($#)); do
      case "$1" in
        --repo) shift 2; continue ;;
        *) b=$(basename "$1"); [[ "$b" == keyward-host-linux-amd64 || "$b" == keyward-host-linux-arm64 ]] || refuse "upload of [$1]"
           cp "$1" "$STUB_STATE/up-$b"; n=$((n+1)) ;;
      esac
      shift
    done
    ((n == ${STUB_NFILES:-2})) || refuse "upload of $n files, want ${STUB_NFILES:-2}"
    touch "$STUB_STATE/uploaded"; exit 0 ;;
  "release edit")
    [[ "${3:-}" == "$STUB_TAG" && -f "$STUB_STATE/uploaded" ]] || refuse "edit for tag [${3:-}] or before upload"
    [[ " $* " == *" --draft=false "* && " $* " == *" --prerelease "* && " $* " == *" --latest=false "* ]] || refuse "publish flags: $*"
    touch "$STUB_STATE/published"; exit 0 ;;
  "release download")
    [[ "${3:-}" == "$STUB_TAG" && -f "$STUB_STATE/published" ]] || refuse "download before publish or for [${3:-}]"
    p="$(arg_after --pattern "$@")"; d="$(arg_after --dir "$@")"
    [[ "$p" == keyward-host-linux-amd64 || "$p" == keyward-host-linux-arm64 ]] || refuse "download pattern [$p]"
    [[ -n "$d" && -d "$d" ]] || refuse "download without an existing --dir: $*"
    case "$STUB_MODE" in
      mismatch|postmismatch) printf 'SQUATTED-%s' "$p" > "$d/$p" ;;
      present|extra|noasset|partial) cp "$STUB_SRC/$p" "$d/$p" ;;
      *) cp "$STUB_STATE/up-$p" "$d/$p" ;;
    esac
    exit 0 ;;
esac
refuse "unrouted gh call: $*"
STUB
chmod +x "$TMP/bin/gh"

# run <mode> [pin] [files...] → rc in $rc; output in $TMP/out.txt
run() {
  local mode="$1" pin="${2:-$PIN}"; shift 2 2>/dev/null || shift $#
  local files=("$@")
  ((${#files[@]})) || files=("$TMP/src/keyward-host-linux-amd64" "$TMP/src/keyward-host-linux-arm64")
  rm -rf "$TMP/state" "$TMP/rt"; mkdir -p "$TMP/state" "$TMP/rt"
  : > "$TMP/gh.log"; : > "$TMP/stub.err"
  env "${EXTRA_ENV[@]}" STUB_MODE="$mode" STUB_TAG="$TAG" STUB_STATE="$TMP/state" STUB_SRC="$TMP/src" GH_LOG="$TMP/gh.log" STUB_ERR="$TMP/stub.err" \
    PATH="$TMP/bin:$PATH" RUNNER_TEMP="$TMP/rt" GITHUB_REPOSITORY=jikig-ai/soleur GITHUB_SHA=abc123 \
    RELEASE_TITLE="keyward-host (infrastructure artifact)" RELEASE_NOTES="Infrastructure artifact." \
    bash "$SUT" "$TAG" "$pin" "${files[@]}" > "$TMP/out.txt" 2>&1
  rc=$?
}
EXTRA_ENV=()
clean() { [[ ! -s "$TMP/stub.err" ]]; }
why() { printf 'rc=%s | %s | stub:%s | gh:%s' "$rc" "$(tr '\n' ' ' < "$TMP/out.txt")" "$(tr '\n' ' ' < "$TMP/stub.err")" "$(tr '\n' ';' < "$TMP/gh.log")"; }
called() { grep -q "^$1" "$TMP/gh.log"; }

[[ -f "$SUT" ]] || { echo "  FATAL: $SUT does not exist"; echo "=== Results: 0/1 passed, 1 failed ==="; exit 1; }

# P1 — absent tag: draft prerelease at GITHUB_SHA, both assets uploaded, published --prerelease
# --latest=false, then the published assets are downloaded and verified against the pin.
run absent
if ((rc == 0)) && clean && [[ -f "$TMP/state/published" ]] && called 'release download' \
   && [[ "$(grep -n '^release create' "$TMP/gh.log" | cut -d: -f1)" -lt "$(grep -n '^release upload' "$TMP/gh.log" | cut -d: -f1)" ]] \
   && [[ "$(grep -n '^release upload' "$TMP/gh.log" | cut -d: -f1)" -lt "$(grep -n '^release edit' "$TMP/gh.log" | cut -d: -f1)" ]]; then
  pass "P1 absent tag -> draft prerelease, upload, publish --prerelease --latest=false, read-back verified"
else fail "P1 absent arm: $(why)"; fi

# P2 — a stale draft for the tag (an interrupted run) is deleted before the create.
run draft
if ((rc == 0)) && clean && [[ -f "$TMP/state/deleted" && -f "$TMP/state/published" ]]; then
  pass "P2 a stale draft for the tag is deleted first, then created and published"
else fail "P2 draft arm: $(why)"; fi

# P3 — existing tag with matching assets: exit 0, never create/upload/edit.
run present
if ((rc == 0)) && clean && ! called 'release create' && ! called 'release upload' && ! called 'release edit' \
   && grep -q 'already published' "$TMP/out.txt"; then
  pass "P3 existing tag whose downloaded assets match the pin -> exit 0, nothing uploaded"
else fail "P3 present arm: $(why)"; fi

# P4 — existing tag with mismatching assets: fail, name the release author, never upload.
run mismatch
if ((rc != 0)) && clean && ! called 'release upload' && grep -q 'squatter-bot' "$TMP/out.txt" \
   && grep -q 'release-generation' "$TMP/out.txt"; then
  pass "P4 existing tag whose assets differ from the pin -> fails naming the author and the release-generation bump"
else fail "P4 mismatch arm: $(why)"; fi

# P5 — a published release lacking an uploaded asset (absent or state != uploaded) fails: immutable.
r5=""
for m in noasset partial; do
  run "$m"
  ((rc != 0)) || r5="$r5 $m:accepted"
  called 'release upload' && r5="$r5 $m:uploaded"
  clean || r5="$r5 $m:stub-refused($(tr '\n' ' ' < "$TMP/stub.err"))"
done
if [[ -z "$r5" ]]; then pass "P5 a published release missing an uploaded asset fails without uploading"; else fail "P5:$r5"; fi

# P6 — a published release carrying an asset outside the pinned set is not ours: fail naming the author.
run extra
if ((rc != 0)) && clean && grep -q 'squatter-bot' "$TMP/out.txt" && ! called 'release upload'; then
  pass "P6 an existing release with an extra asset fails naming the author"
else fail "P6 extra arm: $(why)"; fi

# P7 — a non-404 read error fails closed, never creating anything.
run apierr
if ((rc != 0)) && ! called 'release create'; then
  pass "P7 a non-404 release read error fails closed without creating"
else fail "P7 apierr arm: $(why)"; fi

# P8 — a local file that does not match the pin fails BEFORE any gh call.
cp "$TMP/src/keyward-host-linux-arm64" "$TMP/arm64.keep"
printf 'TAMPERED' > "$TMP/src/keyward-host-linux-arm64"
run absent
cp "$TMP/arm64.keep" "$TMP/src/keyward-host-linux-arm64"
if ((rc != 0)) && [[ ! -s "$TMP/gh.log" ]]; then
  pass "P8 a local file differing from the pin fails before any gh call"
else fail "P8 local mismatch: $(why)"; fi

# P9 — pin defects fail before any gh call: no line for a file, two lines for one file, a malformed
# hex, an empty pin, and a name that only suffix-matches.
r9=""
bad="$TMP/bad.sha256"
for c in noline dup badhex empty suffix; do
  case "$c" in
    noline) printf '%s  keyward-host-linux-amd64\n' "$A_SHA" > "$bad" ;;
    dup) printf '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\n%s  keyward-host-linux-arm64\n' "$A_SHA" "$B_SHA" "$B_SHA" > "$bad" ;;
    badhex) printf '%s  keyward-host-linux-amd64\n%sZ  keyward-host-linux-arm64\n' "$A_SHA" "${B_SHA:0:63}" > "$bad" ;;
    empty) : > "$bad" ;;
    suffix) printf '%s  keyward-host-linux-amd64\n%s  x-keyward-host-linux-arm64\n' "$A_SHA" "$B_SHA" > "$bad" ;;
  esac
  run absent "$bad"
  { ((rc != 0)) && [[ ! -s "$TMP/gh.log" ]]; } || r9="$r9 $c"
done
if [[ -z "$r9" ]]; then pass "P9 pin defects (no line, duplicate, bad hex, empty, suffix-only name) fail before any gh call"; else fail "P9 accepted:$r9"; fi

# P10 — the read-back after publishing is verified too: bytes that differ after publish fail the run.
run postmismatch
if ((rc != 0)) && clean && [[ -f "$TMP/state/published" ]]; then
  pass "P10 a published release whose downloaded assets differ from the pin fails the run"
else fail "P10 post-publish read-back: $(why)"; fi

# P11 — usage: no files, a missing file, a malformed tag, a duplicate basename → exit 2, no gh call.
r11=""
for c in nofiles missing badtag dupname; do
  rm -rf "$TMP/state"; mkdir -p "$TMP/state"; : > "$TMP/gh.log"; : > "$TMP/stub.err"
  case "$c" in
    nofiles) set -- "$TAG" "$PIN" ;;
    missing) set -- "$TAG" "$PIN" "$TMP/src/nope" ;;
    badtag) set -- "keyward host;rm" "$PIN" "$TMP/src/keyward-host-linux-amd64" ;;
    dupname) mkdir -p "$TMP/dup"; cp "$TMP/src/keyward-host-linux-amd64" "$TMP/dup/"
             set -- "$TAG" "$PIN" "$TMP/src/keyward-host-linux-amd64" "$TMP/dup/keyward-host-linux-amd64" ;;
  esac
  env STUB_MODE=absent STUB_TAG="$TAG" STUB_STATE="$TMP/state" STUB_SRC="$TMP/src" GH_LOG="$TMP/gh.log" STUB_ERR="$TMP/stub.err" \
    PATH="$TMP/bin:$PATH" RUNNER_TEMP="$TMP/rt" GITHUB_REPOSITORY=jikig-ai/soleur GITHUB_SHA=abc123 \
    bash "$SUT" "$@" > "$TMP/out.txt" 2>&1
  rc=$?
  { ((rc == 2)) && [[ ! -s "$TMP/gh.log" ]]; } || r11="$r11 $c:rc=$rc"
done
if [[ -z "$r11" ]]; then pass "P11 usage errors (no files, missing file, malformed tag, duplicate basename) exit 2 before any gh call"; else fail "P11:$r11"; fi

# P12 — a single-file publish against a one-line pin (the git-data asset shape) works end to end.
LIV="$TMP/liv"; mkdir -p "$LIV"; printf 'liveness' > "$LIV/keyward-host-linux-amd64"
printf '%s  keyward-host-linux-amd64\n' "$(sha "$LIV/keyward-host-linux-amd64")" > "$TMP/one.sha256"
EXTRA_ENV=(STUB_NFILES=1)
run absent "$TMP/one.sha256" "$LIV/keyward-host-linux-amd64"
EXTRA_ENV=()
if ((rc == 0)) && clean && [[ -f "$TMP/state/published" ]] && cmp -s "$TMP/state/up-keyward-host-linux-amd64" "$LIV/keyward-host-linux-amd64"; then
  pass "P12 a one-file publish against a one-line pin uploads exactly that file and publishes"
else fail "P12 single-file shape: $(why)"; fi

# P13 — static: no --clobber, and no `gh release upload` outside the absent-tag branch.
if ! grep -q -- '--clobber' "$SUT" && [[ "$(grep -c 'gh release upload' "$SUT")" -eq 1 ]] && grep -q -- '--latest=false' "$SUT"; then
  pass "P13 static: no --clobber, one upload site, --latest=false present"
else fail "P13 static shape"; fi

# --- anti-vacuity ---------------------------------------------------------------------------------
_cp=$PASS; _cf=$FAIL; _cl=${#FAILURES[@]}
pass "canary: pass() counts"; fail "canary: fail() counts (EXPECTED)"
if [[ "$PASS" -ne $((_cp+1)) || "$FAIL" -ne $((_cf+1)) || "${#FAILURES[@]}" -ne $((_cl+1)) ]]; then
  printf '  FATAL: the assertion helpers are not counting; every verdict above is void.\n' >&2; exit 2
fi
PASS=$((PASS-1)); FAIL=$((FAIL-1)); unset 'FAILURES[-1]'
if [[ "$((PASS + FAIL))" -ne 13 ]]; then
  printf '  FATAL: anti-vacuity: %s assertions ran; exactly 13 are expected.\n' "$((PASS + FAIL))" >&2
  exit 1
fi
echo "=== Results: $PASS/$((PASS+FAIL)) passed, $FAIL failed ==="
[[ "${#FAILURES[@]}" -eq 0 ]]
