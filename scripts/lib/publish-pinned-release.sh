#!/usr/bin/env bash
# publish-pinned-release.sh: publish files as one immutable GitHub prerelease whose bytes equal a
# committed pin (keyward slice B-2, #13890; CTO rulings T3, C5, D2).
#
#   publish-pinned-release.sh <tag> <expected-sha256-file> <file>...
#
# Callers: the `publish` job of .github/workflows/keyward-host.yml (the pin is
# apps/keyward/host/keyward-host.sha256) and .github/workflows/publish-git-data-assets.yml (a
# one-line pin per liveness file, derived from the checked-out file). Tested by
# tests/scripts/test-publish-pinned-release.sh with a stub gh.
#
# <expected-sha256-file> is in sha256sum format; each <file> must have exactly one line
# `<64 lowercase hex>  <basename>`. Other lines (keyward's `recipient_sha256 <hex>`) are ignored.
# Asset name = the file's basename.
#
# This repo's releases are IMMUTABLE: a published release never takes an upload and a deleted tag is
# never reusable. So:
#   1. Before any gh call, the local files are checked against the pin (sha256sum -c --strict).
#   2. Absent tag (HTTP 404): delete stale drafts for the tag (/releases/tags/ never returns drafts),
#      `gh release create --draft --prerelease --target $GITHUB_SHA`, upload, then
#      `gh release edit --draft=false --prerelease --latest=false` (a non-prerelease would become the
#      docs site's version, plugins/soleur/docs/_data/github.js).
#   3. Existing tag: never upload. The asset set must be exactly the pinned names, all uploaded; each
#      is downloaded and checked with sha256sum -c. Match: exit 0. Mismatch: fail naming the release
#      author (squat runbook, D2: delete the squatted release, then a reviewed PR bumps the caller's
#      release-generation file so the next merge publishes under a new -g<N> tag).
#   4. After a publish, the same download-and-check runs on what was published.
# Any other gh read error fails closed. Env: GITHUB_REPOSITORY, GITHUB_SHA (required);
# RELEASE_TITLE, RELEASE_NOTES (optional); RUNNER_TEMP (optional scratch root).
set -euo pipefail

die() { echo "::error::publish-pinned-release: $*" >&2; exit 1; }
# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (the fixture-dir-operand-assert suite
# pins every tracked copy byte-identical). It guards the scratch root, which comes from the environment
# ($RUNNER_TEMP / $TMPDIR).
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
usage() { echo "publish-pinned-release: $*" >&2; echo "usage: publish-pinned-release.sh <tag> <expected-sha256-file> <file>..." >&2; exit 2; }

(($# >= 3)) || usage "need a tag, a pin file and at least one file"
tag=$1 pin=$2
shift 2
[[ "$tag" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]] || usage "malformed tag [$tag]"
[[ -f "$pin" ]] || usage "pin file not found: $pin"
declare -A seen=()
files=() names=()
for f in "$@"; do
  [[ -f "$f" ]] || usage "file not found: $f"
  b=$(basename "$f")
  [[ "$b" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || usage "asset name [$b] is not a plain file name"
  [[ -z "${seen[$b]:-}" ]] || usage "two files share the asset name $b"
  seen[$b]=1
  files+=("$f") names+=("$b")
done
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}" "${GITHUB_SHA:?GITHUB_SHA is required}"
repo=$GITHUB_REPOSITORY

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/publish-pinned.XXXXXX")
assert_fixture_dir "$work"
trap 'rm -rf "$work"' EXIT
mkdir "$work/local" "$work/dl"

# The expected lines, one per file, in argument order.
expected="$work/expected.sha256"
: > "$expected"
for b in "${names[@]}"; do
  n=$(awk -v b="$b" '$2 == b && NF == 2' "$pin" | wc -l)
  ((n == 1)) || die "pin $pin has $n lines for $b (want exactly one '<sha256>  $b')"
  line=$(awk -v b="$b" '$2 == b && NF == 2' "$pin")
  [[ "$line" =~ ^[0-9a-f]{64}\ \ ${b//./\\.}$ ]] || die "pin line for $b is malformed: [$line]"
  printf '%s\n' "$line" >> "$expected"
done

# verify_dir <dir> <what>: sha256sum -c --strict of every pinned file in <dir>; prints the result.
verify_dir() {
  assert_fixture_dir "$work"
  local rc=0
  (cd "$1" && sha256sum -c --strict "$expected") > "$work/check.out" 2>&1 || rc=$?
  sed "s/^/  $2: /" "$work/check.out"
  return "$rc"
}

# 1. Local bytes against the pin, before any release call.
for i in "${!files[@]}"; do cp "${files[$i]}" "$work/local/${names[$i]}"; done
verify_dir "$work/local" local || die "the local files do not match the pin $pin; nothing was published"

# download_and_verify <what>: fetch every pinned asset of $tag into a fresh dir and check it.
download_and_verify() {
  assert_fixture_dir "$work"
  rm -rf "$work/dl"; mkdir "$work/dl"
  local b
  for b in "${names[@]}"; do
    gh release download "$tag" --repo "$repo" --pattern "$b" --dir "$work/dl"
  done
  verify_dir "$work/dl" "$1"
}

rc=0
gh api "repos/${repo}/releases/tags/${tag}" > "$work/rel.json" 2> "$work/rel.err" || rc=$?
if ((rc != 0)); then
  grep -q 'HTTP 404' "$work/rel.err" || die "could not read release ${tag}: $(head -c 400 "$work/rel.err")"
  # 2. Absent: stale drafts first.
  gh api --paginate "repos/${repo}/releases?per_page=100" \
    --jq ".[] | select(.draft == true and .tag_name == \"${tag}\") | .id" > "$work/drafts.txt"
  while read -r draft_id; do
    [[ -n "$draft_id" ]] || continue
    [[ "$draft_id" =~ ^[0-9]+$ ]] || die "unexpected draft id [${draft_id}]"
    gh api -X DELETE "repos/${repo}/releases/${draft_id}"
    echo "deleted stale draft ${draft_id} for ${tag}"
  done < "$work/drafts.txt"
  printf '%s\n' "${RELEASE_NOTES:-Infrastructure artifact, not a Soleur release. Do not delete or replace it.}" > "$work/notes.md"
  {
    echo
    echo "Pinned sha256:"
    echo
    sed 's/^/    /' "$expected"
  } >> "$work/notes.md"
  gh release create "$tag" --repo "$repo" --target "$GITHUB_SHA" --draft --prerelease \
    --title "${RELEASE_TITLE:-$tag}" --notes-file "$work/notes.md"
  local_paths=()
  for b in "${names[@]}"; do local_paths+=("$work/local/$b"); done
  gh release upload "$tag" "${local_paths[@]}" --repo "$repo"
  gh release edit "$tag" --repo "$repo" --draft=false --prerelease --latest=false
  # 4. Read back what was published.
  download_and_verify published || die "published ${tag}, but its downloaded assets do not match the pin; the release is immutable: delete it and bump release-generation"
  echo "published ${tag} (prerelease, not latest) with ${names[*]}; read-back matches the pin"
  exit 0
fi

# 3. Existing tag: compare, never upload.
author=$(jq -r '.author.login // "unknown"' "$work/rel.json")
have=$(jq -r '[.assets[]? | .name] | sort | join(" ")' "$work/rel.json")
want=$(printf '%s\n' "${names[@]}" | sort | paste -sd' ' -)
uploaded=$(jq -r '[.assets[]? | select(.state == "uploaded") | .name] | sort | join(" ")' "$work/rel.json")
if [[ "$have" != "$want" ]]; then
  die "release ${tag} (author ${author}) holds assets [${have}], not exactly [${want}]. It is immutable and is not this commit's: delete it and bump release-generation in a reviewed PR"
fi
[[ "$uploaded" == "$want" ]] \
  || die "release ${tag} (author ${author}) is published (immutable) but its assets are not all uploaded ([${uploaded}] of [${want}]); it cannot take an upload: delete it and bump release-generation"
download_and_verify existing \
  || die "release ${tag} exists (author ${author}) and its assets do not match the pin. It is immutable: if ${author} is not this repo's CI, treat it as a squat, delete the release, and bump release-generation in a reviewed PR"
echo "${tag} is already published and its assets match the pin; nothing to do"
