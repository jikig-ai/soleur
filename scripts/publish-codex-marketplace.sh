#!/usr/bin/env bash
# Only the main-branch publish job runs this against GitHub. The verification
# job supplies one Git tree ID, never executable artifacts or credentials.
set -euo pipefail

fail() { echo "Codex marketplace: $*" >&2; exit 1; }
[[ $# == 2 && -d "$1" && "$2" =~ ^[0-9a-f]{40}$ ]] || fail "expected BUNDLE and a tested tree ID"
bundle=$(cd "$1" && pwd -P)
tested=$2
ref=refs/heads/codex-marketplace
source_commit=$(git rev-parse HEAD)
git fetch --quiet --no-tags origin refs/heads/main
git merge-base --is-ancestor "$source_commit" FETCH_HEAD || fail "source is outside origin/main"

# Build an independent root tree. Leave the main checkout and its index intact.
git_dir=$(git rev-parse --absolute-git-dir)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
tree=$(
  export GIT_DIR="$git_dir" GIT_WORK_TREE="$bundle" GIT_INDEX_FILE="$scratch/index"
  cd "$bundle"
  git read-tree --empty
  git add -f -- .agents/plugins/marketplace.json plugins/soleur plugins/soleur-hooks
  git write-tree
)
[[ "$tree" == "$tested" ]] || fail "rebuilt tree $tree differs from tested tree $tested"

# A slower job can finish after a more recent merge. Compare the source
# revisions, since the published commits have their own linear history.
parent=()
remote=$(git ls-remote --heads origin "$ref")
if [[ -n "$remote" ]]; then
  git fetch --quiet --no-tags origin "$ref"
  tip=$(git rev-parse FETCH_HEAD)
  subject=$(git log -1 --format=%s "$tip")
  [[ "$subject" =~ ^Soleur\ Codex\ marketplace\ from\ ([0-9a-f]{40})$ ]] || fail "unrecognized $ref history"
  previous=${BASH_REMATCH[1]}
  if [[ "$previous" == "$source_commit" ]]; then
    [[ "$(git rev-parse "$tip^{tree}")" == "$tree" ]] || fail "same source produced different content"
    echo "Already published $source_commit at $tip"
    exit 0
  fi
  if git merge-base --is-ancestor "$source_commit" "$previous"; then
    echo "Skipping superseded revision $source_commit"
    exit 0
  fi
  git merge-base --is-ancestor "$previous" "$source_commit" || fail "divergent source revisions"
  parent=(-p "$tip")
fi

commit=$(git commit-tree "$tree" "${parent[@]}" -m "Soleur Codex marketplace from $source_commit")
git push origin "$commit:$ref"
remote=$(git ls-remote --heads origin "$ref")
[[ "${remote%%[[:space:]]*}" == "$commit" ]] || fail "published revision could not be verified"
echo "Published $source_commit as $commit (tree $tree)"
