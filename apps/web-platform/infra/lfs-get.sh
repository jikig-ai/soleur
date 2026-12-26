#!/bin/sh
# lfs-get <oid> <size> [ext]: one Git LFS object of the current repository, by the two values in its pointer file.
# Prints the path of the file. Installs no hook, keeps one copy, and never prints a storage link.
set -eu
case "$-" in
  *x*)
    if [ -n "${GIT_INSTALLATION_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
PATH="${LFS_DIR:-/usr/local/lib/soleur/git-lfs}:/usr/local/bin:/usr/bin:/bin"
fail() { echo "lfs-get: $1" >&2; exit 1; }
oid=${1:-} size=${2:-} ext=${3:-bin}
case $oid in *[!0-9a-f]*) fail "bad oid" ;; esac
[ "${#oid}" -eq 64 ] || fail "bad oid"
case $size in '' | *[!0-9]*) fail "bad size" ;; esac
case $ext in '' | *[!A-Za-z0-9]*) fail "bad extension" ;; esac
case ${GIT_INSTALLATION_TOKEN:-} in soleur-stand-in-*) ;; *) fail "not available in this conversation" ;; esac
common=$(git rev-parse --path-format=absolute --git-common-dir)
case $common in /*) ;; *) fail "no absolute git directory" ;; esac
dir=/${common#/}/lfs-files
mkdir -p "$dir"
tmp=$(mktemp -d "$dir/.tmp.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
if ! printf 'version https://git-lfs.github.com/spec/v1\noid sha256:%s\nsize %s\n' "$oid" "$size" |
  git -c core.hooksPath=/dev/null -c "lfs.storage=$tmp/store" -c lfs.fetchinclude= -c lfs.fetchexclude= lfs smudge >/dev/null 2>"$tmp/err"; then
  sed -E -e 's#(https?://[^/[:space:]"]+)[^[:space:]"]*#\1/...#g' -e '/^Errors logged to /d' -e '/lfs logs last/d' "$tmp/err" >&2
  fail "download failed"
fi
got=$tmp/store/objects/$(printf %s "$oid" | cut -c1-2)/$(printf %s "$oid" | cut -c3-4)/$oid
[ -f "$got" ] && [ "$(sha256sum <"$got" | cut -c1-64)" = "$oid" ] || fail "download failed"
mv -f "$got" "$dir/$oid.$ext"
echo "$dir/$oid.$ext"
