#!/bin/sh
# lfs-get <oid> <size> [ext]: one Git LFS object of the current repository, by the two values in its pointer file.
# Prints the path of the file. Installs no hook, keeps one copy, and never prints a login, or more
# of a link than its host.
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
case $size in '' | *[!0-9]* | 0[0-9]*) fail "bad size" ;; esac
[ "${#size}" -le 15 ] || fail "bad size"
case $ext in *[!A-Za-z0-9]*) fail "bad extension" ;; esac
case ${GIT_INSTALLATION_TOKEN:-} in soleur-stand-in-*) ;; *) fail "not available in this conversation" ;; esac
common=$(git rev-parse --path-format=absolute --git-common-dir)
case $common in /*) ;; *) fail "no absolute git directory" ;; esac
dir=/${common#/}/lfs-files
mkdir -p "$dir"
file=$dir/$oid.$ext
is_object() { [ -f "$1" ] && [ "$(sha256sum <"$1" | cut -c1-64)" = "$oid" ]; }
if [ ! -L "$file" ] && is_object "$file"; then
  echo "$file"
  exit 0
fi
# git-lfs asks again without end when GitHub answers 401 (a token that ended) and something can still give it a login. The hook
# attaches the token itself, so nothing needs to: an empty GIT_ASKPASS also stands before core.askPass and SSH_ASKPASS, and an empty
# credential.helper drops every helper a git config names. The time limit catches anything else: 2 minutes and what the size takes at
# 500 kB/s, below the 10 minutes a command may run; LFS_LIMIT (1 to 99) can only shorten it. In the foreground: a signal to this
# script's process group must reach git-lfs too.
limit=$((120 + size / 500000))
[ "$limit" -le 540 ] || limit=540
case ${LFS_LIMIT:-} in [1-9] | [1-9][0-9]) limit=$LFS_LIMIT ;; esac
tmp=$(mktemp -d "$dir/.tmp.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
unset GIT_TRACE GIT_TRANSFER_TRACE GIT_CURL_VERBOSE # each writes whole requests, signed links included
if printf 'version https://git-lfs.github.com/spec/v1\noid sha256:%s\nsize %s\n' "$oid" "$size" |
  GIT_ASKPASS='' GIT_TERMINAL_PROMPT=0 timeout --foreground -k 5 "$limit" git -c credential.helper= -c core.hooksPath=/dev/null -c "lfs.storage=$tmp/store" -c lfs.fetchinclude= -c lfs.fetchexclude= lfs smudge >/dev/null 2>"$tmp/err"; then :; else
  case $? in 124 | 137) echo "lfs-get: stopped after $limit seconds" >&2 ;; esac
  sed -E -e 's|([a-z][a-z0-9+.-]*://)([^/?#[:space:]"]*@)?([a-z0-9.-]*(:[0-9]+)?)[^[:space:]"]*|\1\3/...|Ig' \
    -e 's|\?[^[:space:]"]*=[^[:space:]"]*|?...|g' -e '/^Errors logged to /d' -e '/lfs logs last/d' "$tmp/err" >&2
  fail "download failed"
fi
got=$tmp/store/objects/$(printf %s "$oid" | cut -c1-2)/$(printf %s "$oid" | cut -c3-4)/$oid
is_object "$got" || fail "download failed"
mv -f "$got" "$file"
echo "$file"
