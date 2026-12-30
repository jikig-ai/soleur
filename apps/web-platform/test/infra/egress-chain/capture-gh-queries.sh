#!/usr/bin/env bash
# Writes test/credential-broker/fixtures/gh-queries.json: the GraphQL reads that the pinned gh sends (#14892).
# gh runs against gh-query-stub.mjs over a Unix socket. No login, no network and no real repository data.
#
# Usage: capture-gh-queries.sh
#   The version and the sha256 come from ARG GH_VERSION and ARG GH_DEB_SHA256 in the Dockerfile.
#   It is run by hand, when gh changes. graphql-reach.mjs and its test read the result.
# Needs: node, git, curl, ar, tar, and the app's node_modules.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WP="$(cd "$HERE/../../.." && pwd)"
# shellcheck source=../../../../../plugins/soleur/test/lib/git-fixture-env.sh
source "$WP/../../plugins/soleur/test/lib/git-fixture-env.sh"
die() { echo "capture-gh-queries.sh: $*" >&2; exit 1; }

version="$(sed -n 's/^ARG GH_VERSION=\([0-9.]*\)$/\1/p' "$WP/Dockerfile")"
sha256="$(sed -n 's/^ARG GH_DEB_SHA256=\([0-9a-f]*\)$/\1/p' "$WP/Dockerfile")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$sha256" =~ ^[0-9a-f]{64}$ ]] || die "the Dockerfile has no GH_VERSION and GH_DEB_SHA256: '$version' '$sha256'"

WORK="$(mktemp -d)"
stub_pid=""
# shellcheck disable=SC2329  # invoked by the EXIT trap
cleanup() {
  [[ -z "$stub_pid" ]] || kill "$stub_pid" 2>/dev/null || true
  rm -rf "${WORK:?}"
}
trap cleanup EXIT

deb="$WORK/gh.deb"
curl --proto '=https' -fsSL --retry 5 --retry-all-errors -m 300 -o "$deb" \
  "https://github.com/cli/cli/releases/download/v${version}/gh_${version}_linux_amd64.deb" || die "cannot download gh $version"
echo "$sha256  $deb" | sha256sum -c - >/dev/null || die "the gh package does not match the sha256"
mkdir "$WORK/gh" "$WORK/home" "$WORK/config" "$WORK/captures" "$WORK/refused" "$WORK/json"
ar p "$deb" data.tar.gz | tar -xz -C "$WORK/gh" ./usr/bin/gh
GH="$WORK/gh/usr/bin/gh"

# A local repository stands in for github.com, and git may use no other transport. The wrapper redirects only the commands that
# connect, because gh must still read the github.com address from `git remote -v`.
mkdir "$WORK/bin"
cat > "$WORK/bin/git" <<SH
#!/bin/sh
case " \$* " in
  *" fetch "*|*" clone "*|*" push "*)
    exec "$(command -v git)" -c "url.file://$WORK/origin.git.insteadOf=https://github.com/example-owner/example-repo.git" "\$@" ;;
esac
exec "$(command -v git)" "\$@"
SH
chmod +x "$WORK/bin/git"
PATH="$WORK/bin:$PATH"
repo="$WORK/repo"
git_fixture_env "$repo"
export HOME="$WORK/home" GIT_CONFIG_GLOBAL="$WORK/home/.gitconfig" GIT_ALLOW_PROTOCOL=file
git config --global user.name example
git config --global user.email example@example.invalid
git config --global init.defaultBranch main
git init -q "$repo"
git -C "$repo" commit -q --allow-empty -m first
git -C "$repo" branch feature
git clone -q --bare "$repo" "$WORK/origin.git"
git -C "$WORK/origin.git" update-ref refs/pull/1/head main
git -C "$repo" remote add origin https://github.com/example-owner/example-repo.git
git -C "$repo" fetch -q origin
git -C "$repo" checkout -q -B feature --track origin/feature
git -C "$repo" checkout -q -b new-feature
git -C "$repo" commit -q --allow-empty -m second
git -C "$repo" push -q -u origin new-feature

echo "http_unix_socket: $WORK/socket" > "$WORK/config/config.yml"
requests="$WORK/requests"
(cd "$WP" && exec node "$HERE/gh-query-stub.mjs" "$WORK/socket" "$requests") &
stub_pid=$!
for _ in $(seq 100); do [[ -S "$WORK/socket" ]] && break; sleep 0.1; done
[[ -S "$WORK/socket" ]] || die "the stub did not start"

# A new cache each time, so gh asks for the schema's fields again.
gh_stub() {
  rm -rf "$WORK/cache"
  (cd "$repo" && env -i PATH="$PATH" HOME="$HOME" XDG_CACHE_HOME="$WORK/cache" XDG_STATE_HOME="$WORK/state" GH_CONFIG_DIR="$WORK/config" \
    GH_TOKEN=stub GH_TELEMETRY=false GH_NO_UPDATE_NOTIFIER=1 GH_PROMPT_DISABLED=1 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$GIT_CONFIG_GLOBAL" \
    GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0 "$GH" "$@" < /dev/null)
}
# record <file in $WORK> <expected exit code> <gh arguments...>: the first line is the command, then one request body on each line.
record() {
  local file="$1" want="$2" rc=0
  shift 2
  : > "$requests"
  gh_stub "$@" > "$WORK/out" 2>&1 || rc=$?
  [[ "$rc" == "$want" && -s "$requests" ]] || { cat "$WORK/out" >&2; die "gh $* ended with $rc, expected $want and a GraphQL request"; }
  { echo "gh $*"; cat "$requests"; } > "$WORK/$file"
}
capture() { record "captures/$1" 0 "${@:2}"; }

R=example-owner/example-repo
URL="https://github.com/$R"
# Pull request 1 fits on one page. Item 2 has a second page of checks, comments and reviews.
for view in view checks diff; do
  capture "pr-$view-number" pr "$view" 1
  capture "pr-$view-branch" pr "$view" feature
  capture "pr-$view-url" pr "$view" "$URL/pull/1"
  capture "pr-$view-repo-flag" pr "$view" 1 -R "$R"
done
capture pr-view-comments pr view 1 --comments
capture pr-view-many pr view 2 --comments
capture pr-checks-many pr checks 2
git -C "$repo" checkout -q feature
capture pr-view-current-branch pr view
capture pr-checks-current-branch pr checks
git -C "$repo" checkout -q new-feature
for target in "number 1" "branch feature" "url $URL/pull/1"; do capture "pr-checkout-${target%% *}" pr checkout "${target#* }"; done
capture pr-checkout-repo-flag pr checkout 1 -R "$R"
git -C "$repo" checkout -q new-feature

capture pr-list pr list
capture pr-list-repo-flag pr list -R "$R"
capture pr-list-many pr list -L 150
capture pr-list-all pr list --state all
capture pr-list-head pr list --head feature
capture pr-list-base pr list --base main
capture issue-list issue list
capture issue-list-repo-flag issue list -R "$R"
capture issue-list-many issue list -L 150
capture issue-list-all issue list --state all
capture issue-list-author issue list --author example-user
capture issue-list-assignee issue list --assignee example-user
# The hook refuses these. They go through GitHub's search, or ask who the login is; gh may ask something else first.
refused() { record "refused/$1" 0 "${@:2}"; }
refused pr-list-label pr list --label synthetic
refused pr-list-draft pr list --draft
refused pr-list-search pr list --search synthetic
refused issue-list-label issue list --label synthetic
refused issue-list-milestone issue list --milestone 1
refused issue-list-type issue list --type synthetic
refused issue-list-assignee-me issue list --assignee @me

capture issue-view-number issue view 1
capture issue-view-url issue view "$URL/issues/1"
capture issue-view-repo-flag issue view 1 -R "$R"
capture issue-view-comments issue view 1 --comments
capture issue-view-many issue view 2 --comments

capture repo-view repo view
capture repo-view-name repo view "$R"
capture repo-view-url repo view "$URL"
capture repo-clone-name repo clone "$R"
rm -rf "${repo:?}/example-repo"
capture repo-clone-url repo clone "$URL"

# The stub refuses the mutation, so gh fails after its reads.
record "captures/pr-create" 1 pr create --title synthetic --body synthetic
record "captures/pr-create-repo-flag" 1 pr create -R "$R" --head new-feature --title synthetic --body synthetic

# One query for each --json field.
for view in "pr 1" "issue 1" "repo $R"; do
  noun="${view%% *}"
  mapfile -t fields < <(gh_stub "$noun" view "${view#* }" --json 2>&1 | sed -n 's/^  \([A-Za-z0-9]*\)$/\1/p')
  [[ ${#fields[@]} -gt 10 ]] || die "gh did not list the --json fields of gh $noun view"
  mkdir "$WORK/json/$noun view"
  for field in "${fields[@]}"; do record "json/$noun view/$field" 0 "$noun" view "${view#* }" --json "$field"; done
done

out="$WP/test/credential-broker/fixtures/gh-queries.json"
mkdir -p "$(dirname "$out")"
# Some requests go out at the same time, so they are sorted. Writes are left out.
node --input-type=module - "$WORK" "$version" "$sha256" "$out" <<'JS'
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
const [work, version, debSha256, out] = process.argv.slice(2);
const read = (file) => {
  const [command, ...bodies] = readFileSync(file, "utf8").trim().split("\n");
  return { command, requests: bodies.sort().map((body) => JSON.parse(body)).filter(({ query }) => !/^\s*mutation\b/.test(query)) };
};
const readAll = (dir) => Object.fromEntries(readdirSync(dir).sort().map((name) => [name, read(`${dir}/${name}`)]));
const jsonFields = Object.fromEntries(readdirSync(`${work}/json`).sort().map((view) => [view, readAll(`${work}/json/${view}`)]));
const fixture = { writtenBy: "test/infra/egress-chain/capture-gh-queries.sh", gh: version, debSha256, captures: readAll(`${work}/captures`), refused: readAll(`${work}/refused`), jsonFields };
writeFileSync(out, `${JSON.stringify(fixture, null, 2)}\n`);
JS
echo "wrote $out"
