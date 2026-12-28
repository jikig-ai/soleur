#!/usr/bin/env bash
# push-after-commit.sh — push the feature branch after a commit `soleur:work` made (Ref #14799).
#
# WHAT. Takes no arguments. Always exits 0 and prints exactly one line on stdout, starting with
# `[work-push]` and then `pushed`, `skipped`, `NOT PUSHED`, `up to date` or `usage`. A push that
# fails never blocks the build: the commit is still local and the next commit's push carries it.
# The one exception is a debugging run (`bash -x`) with a hosted token set: it refuses with exit 78.
#
# NEVER: a push to the default branch, a force push, a merge, a push of a commit the secret scan
# (ship's prepush-secret-scan.sh) rejected or did not see, or git's own error text and URLs in the
# line (both can carry a credential, and a server's `remote:` text would read as an instruction).
#
# ONE QUESTION TO THE REMOTE. `git ls-remote --symref` on the push URL gives the live default branch
# and the real branch tip. Local copies are not trusted for either: git never refreshes a local
# `origin/HEAD`, and the fetch URL can name another repository.
#
# The decisions behind each arm (R1 to R10) are recorded in
# knowledge-base/project/specs/feat-one-shot-14799-push-each-commit/decision-challenges.md.
# Works on bash 3.2 and creates no temporary files.

set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${GIT_INSTALLATION_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

SHA_RE='^[0-9a-f]{40,64}$'
# Same allowlist filter as prepush-secret-scan.sh: a branch name is the only outside text printed.
san() { printf '%s' "$1" | LC_ALL=C tr -cd '[:alnum:]._/@+=-' | LC_ALL=C cut -c1-120; }
say() { printf '[work-push] %s\n' "$1"; exit 0; }

[ "$#" -eq 0 ] || say "usage: push-after-commit.sh (no arguments; run it after a commit)"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)" || HERE=""
[ -n "$HERE" ] || say "NOT PUSHED: cannot find this script's own directory"

# --- skips that need no network ---------------------------------------------------------------
[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || say "skipped: not a git work tree"

# Hosted web session: every push there asks the Owner for an approval. The path test is the one that
# always holds, because some hosted sessions remove the token.
HOSTED_PREFIX=/app/
if [ -n "${GIT_INSTALLATION_TOKEN:+x}" ]; then say "skipped: web platform session"; fi
case "$HERE/" in "$HOSTED_PREFIX"*) say "skipped: web platform session" ;; esac

if [ -n "${GROK_HOME:-}${GROK_AGENT:-}" ] \
  && [ -z "${CLAUDECODE:-}${OPENCODE:-}${VIBE_SESSION:-}" ]; then
  say "skipped: on Grok Build the pre-push gate has to run first"
fi

REF="$(git symbolic-ref -q HEAD 2>/dev/null)" || say "skipped: detached HEAD"
BRANCH="${REF#refs/heads/}"
B="$(san "$BRANCH")"

URLS="$(git remote get-url --push --all origin 2>/dev/null)" || say "skipped: no remote named origin"
[ -n "$URLS" ] || say "skipped: no remote named origin"
case "$URLS" in *$'\n'*) say "skipped: origin has several push URLs" ;; esac
case "$BRANCH" in main | master) say "skipped: $B is a default branch name" ;; esac

HEAD_SHA="$(git rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null)" || say "skipped: no commit yet"

# --- remote calls: no prompt, no stdin, bounded -------------------------------------------------
export GIT_TERMINAL_PROMPT=0
SSH_BASE="${GIT_SSH_COMMAND:-$(git config --get core.sshCommand 2>/dev/null || true)}"
if [ -n "$SSH_BASE" ] || [ -z "${GIT_SSH:-}" ]; then
  export GIT_SSH_COMMAND="${SSH_BASE:-ssh} -o BatchMode=yes"
fi

TO_CMD=""
if command -v timeout >/dev/null 2>&1; then
  TO_CMD="timeout"
elif command -v gtimeout >/dev/null 2>&1; then
  TO_CMD="gtimeout"
fi
# A host with neither runs unbounded; the caller's own tool timeout is the bound there.
bounded() {
  local secs=$1
  shift
  if [ -n "$TO_CMD" ]; then
    "$TO_CMD" -k 5 "$secs" "$@"
  else
    "$@"
  fi
}

# ask_remote — sets R_DEFAULT (live default branch) and R_TIP (this branch's tip, empty when absent).
ask_remote() {
  local out sha name
  R_DEFAULT=""
  R_TIP=""
  out="$(bounded 15 git ls-remote --symref -- "$URLS" HEAD "$REF" </dev/null 2>/dev/null)" || return 1
  while IFS=$'\t' read -r sha name; do
    case "$sha" in
      "ref: refs/heads/"*) [ "$name" = HEAD ] && R_DEFAULT="${sha#ref: refs/heads/}" ;;
      *) if [ "$name" = "$REF" ] && [[ "$sha" =~ $SHA_RE ]]; then R_TIP="$sha"; fi ;;
    esac
  done <<<"$out"
  return 0
}

ask_remote || say "NOT PUSHED: no answer from the remote (offline, no access or timed out); the commit is safe locally"
[ -n "$R_DEFAULT" ] || say "NOT PUSHED: the remote does not name a default branch"
[ "$BRANCH" != "$R_DEFAULT" ] || say "skipped: $B is the default branch"
[ "$R_TIP" != "$HEAD_SHA" ] || say "up to date: $B is at $HEAD_SHA"

TRACKED="$(git rev-parse --verify --quiet "refs/remotes/origin/$BRANCH^{commit}" 2>/dev/null)" || TRACKED=""
if [ -z "$R_TIP" ] && [ -n "$TRACKED" ]; then
  say "skipped: $B was deleted on the remote; a push would bring it back"
fi

# --- the remote has commits HEAD does not contain: advise, never merge ---------------------------
if [ -n "$R_TIP" ] && ! git merge-base --is-ancestor "$R_TIP" "$HEAD_SHA" 2>/dev/null; then
  # Only a reflog entry that starts with `commit` proves the tip was made here: a pull, a reset and
  # a fast-forward rebase write the reflog too, and the merge below drops the remote side's content.
  own=0
  while IFS=' ' read -r sha text; do
    [ "$sha" = "$R_TIP" ] || continue
    case "$text" in commit*) own=1 ;; esac
  done < <(git reflog show --no-abbrev-commit --format='%H %gs' "$REF" -- 2>/dev/null)
  if [ "$own" -eq 1 ] && ! git merge-base --is-ancestor "$HEAD_SHA" "$R_TIP" 2>/dev/null; then
    say "NOT PUSHED: $B was amended or rebased after a push. Run \`git merge -s ours --no-edit $R_TIP\` once, then this script again. If the rewrite removed a secret or private data, do not merge: stop and report"
  fi
  say "NOT PUSHED: $B on the remote has commits this branch did not make; look at them before pushing"
fi

# --- secret scan of everything the push would publish -------------------------------------------
SCAN="$HERE/../../ship/scripts/prepush-secret-scan.sh"
# stderr is captured with stdout for one fixed sentence; nothing from it is ever printed.
S_OUT="$(SOLEUR_PREPUSH_SCAN_TIMEOUT=60 bash "$SCAN" --no-fetch --base "refs/remotes/origin/$R_DEFAULT" 2>&1 </dev/null)"
S_RC=$?
RECEIPT="$(printf '%s\n' "$S_OUT" | grep '^PREPUSH_SECRET_SCAN verdict=' | tail -n 1)"
field() { printf '%s\n' "$RECEIPT" | tr ' ' '\n' | sed -n "s/^$1=//p" | head -n 1; }
REASON="$(san "$(field reason)")"
NOTE=""
case "$S_RC" in
  0)
    [ "$(field head)" = "$HEAD_SHA" ] \
      || say "NOT PUSHED: the secret scan read another commit than this one; run this script again"
    ;;
  43)
    [ -n "$REASON" ] || say "NOT PUSHED: the secret scan gave no reason for not running"
    [ "$REASON" != base-unresolvable ] \
      || say "NOT PUSHED: the secret scan has nothing to compare with; run \`git fetch origin\`, then this script again"
    NOTE=" (secret scan not run: $REASON)"
    ;;
  1)
    KEEP=""
    [ -z "$R_TIP" ] || KEEP="; rewrite only commits after $R_TIP"
    # The scan judges "published" from the local copy of the remote branch, so its word counts only
    # when that copy is what the remote holds now.
    case "$S_OUT" in
      *"No finding commit is on origin"*)
        if [ -z "$R_TIP" ] || [ "$R_TIP" = "$TRACKED" ]; then
          say "NOT PUSHED: the secret scan found something; it is not published yet, so remove it from the commit$KEEP"
        fi
        ;;
    esac
    say "NOT PUSHED: the secret scan found something; treat it as published and rotate it first$KEEP"
    ;;
  *) say "NOT PUSHED: the secret scan did not finish (exit $S_RC ${REASON:-no reason})" ;;
esac

# --- push exactly the scanned commit ------------------------------------------------------------
# The two options stop a user's push.followTags / push.recurseSubmodules from publishing more than
# the scanned commit. The status is the command's own, never a pipe's.
bounded 60 git push --no-follow-tags --recurse-submodules=no origin "$HEAD_SHA:$REF" </dev/null >/dev/null 2>&1
P_RC=$?
if [ "$P_RC" -ne 0 ]; then
  # A push can arrive and still report failure (a dropped connection, a timeout).
  if ! ask_remote || [ "$R_TIP" != "$HEAD_SHA" ]; then
    say "NOT PUSHED: refused, offline or timed out (a pre-push hook can also cause this)$NOTE; the commit is safe locally"
  fi
fi
say "pushed $HEAD_SHA to $B$NOTE"
