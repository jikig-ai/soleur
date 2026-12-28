#!/usr/bin/env bash
# push-after-commit.sh — push the feature branch after a commit `soleur:work` made (Ref #14799).
#
# WHAT. Takes no arguments. Always exits 0 and prints exactly one line on stdout, starting with
# `[work-push]` and then `pushed`, `skipped`, `NOT PUSHED`, `up to date` or `usage`. A push that
# fails never blocks the build: the commit is still local and the next commit's push carries it.
# The one exception is a debugging run (`bash -x`): it refuses with exit 78.
# `SOLEUR_DISABLE_WORK_PUSH=1` turns it off.
#
# NEVER: a push to the default branch, a force push, a merge, a push of a commit the secret scan
# (ship's prepush-secret-scan.sh) rejected, or git's own error text and URLs in the line (both can
# carry a credential, and a server's `remote:` text would read as an instruction). When no scan can
# run, files that usually hold keys are refused and the rest is pushed with a note. The scan itself
# does not read merge commits or commit messages.
#
# ONE QUESTION TO THE REMOTE. `git ls-remote --symref` on the push URL gives the live default branch,
# its commit (the base of the scan) and the real branch tip. Local copies are not trusted for any of
# them: they can be stale, and the fetch URL can name another repository. When the default branch's
# commit is not here, one bounded fetch gets it.
#
# The decisions behind each arm (R1 to R10) are recorded in decision-challenges.md, in the archived
# spec folder of #14799 (knowledge-base/project/specs/archive/).
# Works on bash 3.2.

set -uo pipefail

case "$-" in
  *x*)
    # A push URL can hold a credential and a trace would print it (see #7797).
    printf '[FATAL] refusing to run traced: the push URL can hold a live credential\n' >&2
    exit 78
    ;;
esac

SHA_RE='^[0-9a-f]{40,64}$'
# Same allowlist filter as prepush-secret-scan.sh: a branch name is the only outside text printed.
san() { printf '%s' "$1" | LC_ALL=C tr -cd '[:alnum:]._/@+=-' | LC_ALL=C cut -c1-120; }
say() { printf '[work-push] %s\n' "$1"; exit 0; }

[ "$#" -eq 0 ] || say "usage: push-after-commit.sh (no arguments; run it after a commit)"

HERE="$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)" || HERE=""
[ -n "$HERE" ] || say "NOT PUSHED: cannot find this script's own directory"

# A local `git replace` must not decide what counts as an ancestor of what is sent.
export GIT_NO_REPLACE_OBJECTS=1
# The scan inherits this: with an exported CDPATH its own `cd` prints a path and it stops.
unset CDPATH

# --- skips that need no network ---------------------------------------------------------------
[ "${SOLEUR_DISABLE_WORK_PUSH:-}" != 1 ] || say "skipped: turned off by SOLEUR_DISABLE_WORK_PUSH"
[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || say "skipped: not a git work tree"

# Hosted web session: every push there asks the Owner for an approval. The path test is the one that
# always holds, because some hosted sessions remove the token.
HOSTED_PREFIX=/app/
if [ -n "${GIT_INSTALLATION_TOKEN:+x}" ]; then say "skipped: web platform session"; fi
case "$HERE/" in "$HOSTED_PREFIX"*) say "skipped: web platform session" ;; esac

if [ -n "${GROK_HOME:-}${GROK_AGENT:-}${GROK_DEFAULT_MODEL:-}${GROK_SUBAGENTS:-}" ] \
  && [ -z "${CLAUDECODE:-}${OPENCODE:-}${VIBE_SESSION:-}" ]; then
  say "skipped: on Grok Build the pre-push gate has to run first"
fi

REF="$(git symbolic-ref -q HEAD 2>/dev/null)" || say "skipped: detached HEAD"
BRANCH="${REF#refs/heads/}"
B="$(san "$BRANCH")"

URLS="$(git remote get-url --push --all origin 2>/dev/null)" || say "skipped: no remote named origin"
[ -n "$URLS" ] || say "skipped: no remote named origin"
case "$URLS" in *$'\n'*) say "NOT PUSHED: origin has several push URLs, so one answer does not cover them all" ;; esac
# With an insteadOf read mirror, ls-remote would ask another repository than the one git push updates.
[ "$(git ls-remote --get-url -- "$URLS" 2>/dev/null)" = "$URLS" ] \
  || say "NOT PUSHED: git reads and pushes origin at two different addresses (insteadOf), so the remote cannot be checked"
case "$BRANCH" in
  main | master) say "skipped: $B is a default branch name" ;;
  staging | production | prod | gh-pages) say "skipped: $B is usually deployed on every push" ;;
esac

HEAD_SHA="$(git rev-parse --verify --quiet "$REF^{commit}" 2>/dev/null)" || say "skipped: no commit yet"

# --- remote calls: no terminal prompt, no stdin, bounded -------------------------------------------------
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
  elif command -v perl >/dev/null 2>&1; then
    { perl -e 'alarm shift; exec @ARGV or exit 127' "$secs" "$@"; } 2>/dev/null
  else
    "$@"
  fi
}

# ask_remote — sets R_DEFAULT (live default branch) and R_TIP (this branch's tip, empty when absent).
ask_remote() {
  local out sha name
  R_DEFAULT=""
  R_TIP=""
  R_BASE=""
  out="$(bounded 15 git ls-remote --symref -- "$URLS" HEAD "$REF" </dev/null 2>/dev/null)" || return 1
  while IFS=$'\t' read -r sha name; do
    case "$sha" in
      "ref: refs/heads/"*) [ "$name" = HEAD ] && R_DEFAULT="${sha#ref: refs/heads/}" ;;
      *)
        [[ "$sha" =~ $SHA_RE ]] || continue
        case "$name" in HEAD) R_BASE="$sha" ;; "$REF") R_TIP="$sha" ;; esac
        ;;
    esac
  done < <(printf '%s\n' "$out")
  return 0
}

ask_remote || say "NOT PUSHED: no answer from the remote (offline, no access or timed out); the commit is saved, but only on this machine"
[ -n "$R_DEFAULT" ] || say "NOT PUSHED: the remote does not name a default branch"
# The remote chose this name and the fetch below uses it: with a `:` in it, it would write a local ref.
git check-ref-format "refs/heads/$R_DEFAULT" >/dev/null 2>&1 || say "NOT PUSHED: the remote does not name a usable default branch"
[ "$BRANCH" != "$R_DEFAULT" ] || say "skipped: $B is the default branch"
[ "$R_TIP" != "$HEAD_SHA" ] || say "up to date: $B is at $HEAD_SHA"

TRACKED="$(git rev-parse --verify --quiet "refs/remotes/origin/$BRANCH^{commit}" 2>/dev/null)" || TRACKED=""
if [ -z "$R_TIP" ] && [ -n "$TRACKED" ]; then
  say "NOT PUSHED: $B was deleted on the remote and a push would bring it back; if that is wanted, run \`git fetch --prune origin\`, then this script again"
fi

# --- the remote has commits HEAD does not contain: advise, never merge ---------------------------
if [ -n "$R_TIP" ] && ! git merge-base --is-ancestor "$R_TIP" "$HEAD_SHA" 2>/dev/null; then
  # The merge below drops the remote side's content, so every commit it would drop must have been made
  # here (a reflog entry that starts with `commit`; a pull or a reset writes others). An equal patch in
  # HEAD's history is no proof that the content is still there: it can have been reverted.
  MINE=" $(git reflog show --no-abbrev-commit --format='%H %gs' "$REF" -- 2>/dev/null | sed -n 's/^\([0-9a-f]*\) commit.*/\1/p' | tr '\n' ' ')"
  DROPS="$(git rev-list --right-only "$HEAD_SHA...$R_TIP" 2>/dev/null)" || DROPS=unknown
  own=1
  for sha in $R_TIP $DROPS; do
    case "$MINE" in *" $sha "*) ;; *) own=0 ;; esac
  done
  if [ "$own" -eq 1 ] && ! git merge-base --is-ancestor "$HEAD_SHA" "$R_TIP" 2>/dev/null; then
    say "NOT PUSHED: $B was amended or rebased after a push. Run \`git merge -s ours --no-edit $R_TIP\` once, then this script again. If the rewrite removed a secret or private data, do not merge: stop and report"
  fi
  say "NOT PUSHED: $B on the remote has commits that are not in this branch now; look at them before pushing"
fi

# --- secret scan of everything the push would publish -------------------------------------------
# The base is what the remote's default branch holds now: a local copy can be stale after a history
# rewrite, can come from another fetch URL, and does not exist in a bare or single-branch clone.
have_base() { [ -n "$R_BASE" ] && git cat-file -e "$R_BASE^{commit}" 2>/dev/null; }
have_base || bounded 40 git fetch --no-tags -q --recurse-submodules=no -- "$URLS" "refs/heads/$R_DEFAULT" </dev/null >/dev/null 2>&1
have_base || say "NOT PUSHED: could not fetch the remote's default branch to compare with; the commit is saved, but only on this machine"
SCAN="$HERE/../../ship/scripts/prepush-secret-scan.sh"
# stderr is captured with stdout for one fixed sentence; nothing from it is ever printed.
S_OUT="$(SOLEUR_PREPUSH_SCAN_TIMEOUT=60 bash "$SCAN" --no-fetch --base "$R_BASE" 2>&1 </dev/null)"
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
    # A scan is set up here, but a shallow clone hides the commit it compares with.
    [ "$REASON" != no-merge-base ] \
      || say "NOT PUSHED: this is a shallow clone, so the secret scan has nothing to compare with; run \`git fetch --unshallow origin\`, then this script again"
    # A floor for a repository without a scan, by file name only: a second content scanner would drift.
    NAMES="$(git log --no-relative --no-renames --ignore-submodules=none --diff-filter=AT --name-only --format= -z "$HEAD_SHA" --not "$R_BASE" ${R_TIP:+"$R_TIP"} 2>/dev/null | tr '\0' '\n')" \
      || say "NOT PUSHED: could not list the files in the unpushed commits"
    if printf '%s\n' "$NAMES" | LC_ALL=C grep -Ei '(^|/)(\.env(\.[^/]+)?|[^/]+\.(pem|key)|id_(rsa|dsa|ecdsa|ed25519))$' \
      | LC_ALL=C grep -Eiv '\.(example|sample|template|dist)$' >/dev/null; then
      say "NOT PUSHED: no secret scan ran ($REASON) and an unpushed commit adds a file that usually holds passwords or keys (.env, .pem, .key, an SSH key); take it out of the unpushed commits"
    fi
    NOTE=" (secret scan not run: nobody checked these commits for passwords or keys; $REASON)"
    ;;
  1)
    KEEP=""
    [ -z "$R_TIP" ] || KEEP="; rewrite only commits after $R_TIP"
    # The scan judges "published" from the local copy of the remote branch, so its word counts only
    # when that copy is what the remote holds now, and not when the scan could not tell (`?`, or no
    # jq: it then cannot see that a parent branch already published the commit).
    case "$S_OUT" in
      *"No finding commit is on origin"*)
        if command -v jq >/dev/null 2>&1 && [ "$(field published)" != '?' ] && { [ -z "$R_TIP" ] || [ "$R_TIP" = "$TRACKED" ]; }; then
          say "NOT PUSHED: the secret scan found a possible password or key; it is not published yet, so remove it from the commit$KEEP"
        fi
        ;;
    esac
    say "NOT PUSHED: the secret scan found a possible password or key; it may already be public, so first replace it with a new one at the service it belongs to$KEEP"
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
  ask_remote || say "NOT PUSHED as far as we can tell: the remote stopped answering during the push; the commit is saved on this machine"
  [ "$R_TIP" = "$HEAD_SHA" ] \
    || say "NOT PUSHED: refused by the remote or by a pre-push hook, or cut off after 60 seconds; the commit is saved, but only on this machine. If it happens again, find the cause (a secret in a commit is one): every later push will fail too"
fi
say "pushed $HEAD_SHA to $B$NOTE"
