#!/usr/bin/env bash
# Suite for plugins/soleur/skills/work/scripts/push-after-commit.sh (Guard 1) and for the Phase 4
# Entry-Guard block of plugins/soleur/skills/work/SKILL.md (Guard 2), Ref #14799. The two mutation
# tables are in knowledge-base/project/plans/2026-12-28-feat-work-push-after-each-commit-plan.md.
#
# THE WORLD. Every row gets a local bare repository as `origin` and a clone of it. The verdict of a
# row is what the REMOTE holds afterwards, then the printed line; never the line alone.
# THE STUB SCAN sits where ship's prepush-secret-scan.sh sits, in a copied plugin tree. Like the real
# one it accepts only --base and --no-fetch and exits 64 on anything else, and it counts its calls.
# One row runs the REAL scan script on a PATH without gitleaks.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$SCRIPT_DIR/.." && pwd)"
SUT_SRC="$PLUGIN/skills/work/scripts/push-after-commit.sh"
SCAN_SRC="$PLUGIN/skills/ship/scripts/prepush-secret-scan.sh"
WORK_MD="$PLUGIN/skills/work/SKILL.md"
# shellcheck source=lib/git-fixture-env.sh
source "$SCRIPT_DIR/lib/git-fixture-env.sh"

passes=0; fails=0
pass() { passes=$((passes + 1)); printf '  [ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  [FAIL] %s\n' "$1" >&2; }

# Instrument self-test: both helpers must record before any row is trusted.
{ pass self-test; fail self-test; } >/dev/null 2>&1
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] instrument self-test: pass/fail did not both record\n' >&2; exit 1
fi
passes=0; fails=0

for f in "$SUT_SRC" "$SCAN_SRC" "$WORK_MD"; do
  [[ -f "$f" ]] || { printf '[FATAL] missing: %s\n' "$f" >&2; exit 1; }
done

for t in perl jq; do command -v "$t" >/dev/null 2>&1 || { printf '[FATAL] this suite needs %s on PATH\n' "$t" >&2; exit 1; }; done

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
SANDBOX="$(mktemp -d "$TMPDIR/push-after-commit.XXXXXXXX")" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
assert_fixture_dir "$SANDBOX"
SANDBOX="$(cd "$SANDBOX" && pwd -P)"
trap 'rm -rf "$SANDBOX"' EXIT
git_fixture_env "$SANDBOX" || exit 1

script() { # <file> — an executable from stdin
  assert_fixture_dir "$1"
  cat > "$1"
  chmod +x "$1"
}
empty() {
  assert_fixture_dir "$1"
  : > "$1"
}

# --- the copied plugin tree with the stub scan ---------------------------------------------------
STUB="$SANDBOX/stub-scan.sh"
script "$STUB" <<'SCAN'
#!/usr/bin/env bash
base=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-fetch) shift ;;
    --base) base="${2:-}"; shift; shift ;;
    *) exit 64 ;;
  esac
done
printf 'base=%s timeout=%s\n' "$base" "${SOLEUR_PREPUSH_SCAN_TIMEOUT:-}" >> "$STUB_CALLS"
head="${STUB_HEAD:-$(git rev-parse HEAD)}"
[ -z "${STUB_DO:-}" ] || bash "$STUB_DO" >/dev/null 2>&1
if [ -n "${STUB_FIND:-}" ] && git log -p --format= "$base..$head" | grep "^+.*$STUB_FIND" >/dev/null; then STUB_RC=1; fi
[ -z "${STUB_ERR:-}" ] || printf '%s\n' "$STUB_ERR" >&2
printf 'PREPUSH_SECRET_SCAN verdict=X base=none head=%s range=1%s\n' "$head" "${STUB_REASON+ reason=$STUB_REASON}"
exit "${STUB_RC:-0}"
SCAN

plugin_tree() { # <dir> <scan script> — prints the path of the SUT copy
  assert_fixture_dir "$1"
  mkdir -p "$1/skills/work/scripts" "$1/skills/ship/scripts"
  cp "$SUT_SRC" "$1/skills/work/scripts/push-after-commit.sh"
  cp "$2" "$1/skills/ship/scripts/prepush-secret-scan.sh"
  printf '%s' "$1/skills/work/scripts/push-after-commit.sh"
}
SUT="$(plugin_tree "$SANDBOX/plugin" "$STUB")"
export STUB_CALLS="$SANDBOX/calls"

# --- worlds --------------------------------------------------------------------------------------
W=""; O=""; X=""; N=0
w() { assert_fixture_dir "$W"; git -C "$W" "$@"; }
o() { assert_fixture_dir "$O"; git -C "$O" "$@"; }
x() { assert_fixture_dir "$X"; git -C "$X" "$@"; }
add() { # <repo> <file> [message]
  assert_fixture_dir "$1"
  mkdir -p "$(dirname "$1/$2")"
  printf 'line %s\n' "$RANDOM$RANDOM" >> "$1/$2"
  git -C "$1" add -- "$2"
  git -C "$1" commit -q -m "${3:-change $2}"
}
world() { # [default branch] [feature branch] — sets W (clone, on the feature branch, 1 commit), O (bare)
  local def="${1:-main}" br="${2:-feat}"
  N=$((N + 1)); O="$SANDBOX/w$N/origin.git"; W="$SANDBOX/w$N/work"; X="$SANDBOX/w$N/other"
  assert_fixture_dir "$O"
  mkdir -p "$SANDBOX/w$N"
  git init -q --bare -b "$def" "$O"
  git init -q -b "$def" "$W"
  add "$W" base.txt base
  w remote add origin "$O"
  w push -q origin "$def"
  w fetch -q origin
  w remote set-head origin "$def" >/dev/null
  w checkout -q -b "$br"
  add "$W" src/one.txt
  empty "$STUB_CALLS"
}
other() { git clone -q "$O" "$X" 2>/dev/null; }   # a colleague's clone
tip() { o rev-parse --verify --quiet "refs/heads/$1" || printf 'none'; }
head_of() { w rev-parse HEAD; }

# run [VAR=value ...] — runs the SUT in $D (default $W); sets OUT and RC, and checks the line's shape
# on every single run: exit 0, exactly one line, a known first word, nothing on stderr.
D=""
run() {
  local err="$SANDBOX/stderr" dir="${D:-$W}"
  assert_fixture_dir "$dir"
  OUT="$(cd "$dir" && env -u GIT_INSTALLATION_TOKEN -u GROK_HOME -u GROK_AGENT -u CLAUDECODE -u OPENCODE \
    -u VIBE_SESSION -u GROK_DEFAULT_MODEL -u GROK_SUBAGENTS -u SOLEUR_DISABLE_WORK_PUSH "$@" bash "$SUT" ${ARGS+"${ARGS[@]}"} 2>"$err" </dev/null)"
  RC=$?
  if [[ "$RC" -eq 0 && "$OUT" != *$'\n'* && ! -s "$err" ]] \
    && [[ "$OUT" =~ ^\[work-push\]\ (pushed|skipped|NOT\ PUSHED|up\ to\ date|usage) ]]; then :
  else SHAPE_BAD=$((SHAPE_BAD + 1)); printf '  bad shape: rc=%s out=%s err=%s\n' "$RC" "$OUT" "$(head -n 2 "$err")" >&2
  fi
  RUNS=$((RUNS + 1))
}
RUNS=0; SHAPE_BAD=0
eq()  { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: got '$2', want '$3'"; fi; }
has() { if [[ "$OUT" == *"$2"* ]]; then pass "$1"; else fail "$1: '$2' not in: $OUT"; fi; }
not() { if [[ "$OUT" != *"$2"* ]]; then pass "$1"; else fail "$1: '$2' is in: $OUT"; fi; }
calls() { grep -c '' "$STUB_CALLS"; }

echo "== Guard 1: skips"
world; D="$SANDBOX/plain"; mkdir -p "$D"; run; D=""
has "not a work tree: skipped" "skipped: not a git work tree"

run GIT_INSTALLATION_TOKEN=t
has "hosted token: skipped" "skipped: web platform session"; eq "hosted token: remote untouched" "$(tip feat)" none

run SOLEUR_DISABLE_WORK_PUSH=1
has "switched off: skipped" "skipped: turned off by SOLEUR_DISABLE_WORK_PUSH"; eq "switched off: remote untouched" "$(tip feat)" none

# A push URL can hold a credential and a trace would print it, so every traced run refuses first.
w remote set-url origin "https://u:SYNTH-TOKEN@127.0.0.1:1/x.git"
OUT="$(cd "$W" && env -u GIT_INSTALLATION_TOKEN bash -x "$SUT" 2>&1 </dev/null)"; RC=$?
eq "traced run: refuses" "$RC" 78; not "traced run: the URL's token is never printed" "SYNTH-TOKEN"
w remote set-url origin "$O"

HOSTED="$(plugin_tree "$SANDBOX/hosted/app/plugin" "$STUB")"
sed -i.bak "s|^HOSTED_PREFIX=/app/\$|HOSTED_PREFIX=$SANDBOX/hosted/app/|" "$HOSTED"
eq "hosted path: the stand-in prefix landed" "$(grep -c "^HOSTED_PREFIX=$SANDBOX/hosted/app/\$" "$HOSTED")" 1
KEEP="$SUT"; SUT="$HOSTED"; run; SUT="$KEEP"
has "hosted path, no token: skipped" "skipped: web platform session"; eq "hosted path: remote untouched" "$(tip feat)" none

run GROK_HOME=/g
has "Grok home: skipped" "skipped: on Grok Build"
run GROK_AGENT=1
has "Grok agent: skipped" "skipped: on Grok Build"; eq "Grok: remote untouched" "$(tip feat)" none
for v in GROK_DEFAULT_MODEL GROK_SUBAGENTS; do run "$v=1"; has "$v alone: skipped" "skipped: on Grok Build"; done
eq "Grok, all four markers: remote untouched" "$(tip feat)" none
run GROK_HOME=/g CLAUDECODE=1
has "Claude Code beside a Grok home: pushed" "pushed $(head_of) to feat"; eq "Claude Code beside a Grok home: arrived" "$(tip feat)" "$(head_of)"

w checkout -q --detach; run; has "detached HEAD: skipped" "skipped: detached HEAD"
world; w remote remove origin; run; has "no origin: skipped" "skipped: no remote named origin"
world; w remote set-url --add --push origin "$O"; w remote set-url --add --push origin "$SANDBOX/second.git"; run
has "two push URLs: not pushed, and said" "NOT PUSHED: origin has several push URLs"; eq "two push URLs: untouched" "$(tip feat)" none
world; w checkout -q --orphan empty; run; has "unborn branch: skipped" "skipped: no commit yet"

for b in main master; do
  world develop "$b"; run
  has "branch $b, default develop: skipped" "skipped: $b is a default branch name"; eq "branch $b: not created on the remote" "$(tip "$b")" none
done
for b in staging production prod gh-pages; do
  world main "$b"; run
  has "branch $b: skipped" "skipped: $b is usually deployed on every push"; eq "branch $b: not created on the remote" "$(tip "$b")" none
done
world develop; w checkout -q develop; before="$(tip develop)"; add "$W" more.txt; run
has "default branch develop: skipped" "skipped: develop is the default branch"; eq "develop did not move" "$(tip develop)" "$before"

world main trunk; w push -q origin trunk; before="$(tip trunk)"; o symbolic-ref HEAD refs/heads/trunk; add "$W" more.txt
eq "stale local copy still says main" "$(w symbolic-ref refs/remotes/origin/HEAD)" refs/remotes/origin/main
run; has "default changed on the remote: skipped" "skipped: trunk is the default branch"; eq "trunk did not move" "$(tip trunk)" "$before"

ARGS=(--help); run; unset ARGS
has "an argument prints usage" "[work-push] usage"

echo "== Guard 1: pushes"
world; run; first="$(head_of)"
eq "first push: line" "$OUT" "[work-push] pushed $first to feat"; eq "first push: arrived" "$(tip feat)" "$first"
eq "first push: one scan, against the live default branch" "$(cat "$STUB_CALLS")" "base=$(tip main) timeout=60"
run; eq "nothing new: up to date" "$OUT" "[work-push] up to date: feat is at $first"; eq "nothing new: no scan" "$(calls)" 1
add "$W" src/two.txt; add "$W" src/three.txt; run
eq "two more commits, one push" "$(tip feat)" "$(head_of)"; eq "second push scanned again" "$(calls)" 2

world main feat/deep/name; run; eq "slashes in the branch name" "$(tip feat/deep/name)" "$(head_of)"
has "slashes: printed whole" "to feat/deep/name"

world; w config push.followTags true; w tag -a v1 -m v1; run
eq "followTags: branch arrived" "$(tip feat)" "$(head_of)"; eq "followTags: the tag stayed local" "$(o tag -l)" ""

# A git shim that logs argv, then runs the real git; SHIM_FAIL makes a push report failure after it arrived.
REAL_GIT="$(command -v git)"; export REAL_GIT
mkdir -p "$SANDBOX/shim"
script "$SANDBOX/shim/git" <<'SHIM'
#!/usr/bin/env bash
[ "${1:-}" != push ] || printf '%s\n' "$*" >> "$SHIM_LOG"
[ "${1:-}" != fetch ] || [ -z "${SHIM_NOFETCH:-}" ] || exit 1
[ "${1:-}" != remote ] || [ -z "${SHIM_SWITCH:-}" ] || "$REAL_GIT" checkout -q "$SHIM_SWITCH"
"$REAL_GIT" "$@"; rc=$?
if [ "${1:-}" = push ] && [ -n "${SHIM_FAIL:-}" ]; then exit 1; fi
exit "$rc"
SHIM
world; empty "$SANDBOX/shim.log"; run PATH="$SANDBOX/shim:$PATH" SHIM_LOG="$SANDBOX/shim.log"
eq "the one push, word for word" "$(cat "$SANDBOX/shim.log")" "push --no-follow-tags --recurse-submodules=no origin $(head_of):refs/heads/feat"
world; run PATH="$SANDBOX/shim:$PATH" SHIM_LOG="$SANDBOX/shim.log" SHIM_FAIL=1
has "push arrived but reported failure: pushed" "pushed $(head_of) to feat"

world; w checkout -q -b feat2; add "$W" private.txt; w checkout -q feat; run PATH="$SANDBOX/shim:$PATH" SHIM_LOG="$SANDBOX/shim.log" SHIM_SWITCH=feat2
has "the branch is switched meanwhile: not pushed" "NOT PUSHED: the secret scan read another commit"; eq "switched: the other branch's commit stayed here" "$(tip feat)" none

echo "== Guard 1: which repository, which base"
mirror() { git clone -q --bare "$O" "$SANDBOX/w$N/$1.git"; printf '%s' "$SANDBOX/w$N/$1.git"; }
world; P="$(mirror public)"; assert_fixture_dir "$P"; w remote set-url --push origin "$P"; run; add "$W" src/two.txt; run
eq "another push URL: both commits arrived there" "$(git -C "$P" rev-parse refs/heads/feat)" "$(head_of)"; eq "another push URL: the fetch side is untouched" "$(tip feat)" none
w checkout -q main; script "$W/secret.txt" <<<SECRETMARK; w add secret.txt; w commit -q -m private; w push -q "$O" main; w fetch -q origin
w checkout -q -b feat3; add "$W" src/three.txt; run STUB_FIND=SECRETMARK
has "private main, public push URL: the scan sees it" "NOT PUSHED: the secret scan found a possible password or key"
if git -C "$P" rev-parse --verify --quiet refs/heads/feat3 >/dev/null; then fail "private main: it was published"; else pass "private main: nothing published"; fi

world; w checkout -q main; script "$W/secret.txt" <<<SECRETMARK; w add secret.txt; w commit -q -m oops; w push -q origin main; w fetch -q origin
w checkout -q -b late; add "$W" src/late.txt; other; x reset -q --hard HEAD~1; x push -q -f origin main
run STUB_FIND=SECRETMARK
has "main was purged on the remote: a stale clone does not bring it back" "NOT PUSHED: the secret scan found a possible password or key"; eq "purged main: untouched" "$(tip late)" none

world; other; add "$X" theirs.txt; x push -q origin main; run PATH="$SANDBOX/shim:$PATH" SHIM_LOG="$SANDBOX/shim.log" SHIM_NOFETCH=1
has "the base cannot be fetched: not pushed" "NOT PUSHED: could not fetch the remote's default branch"; eq "no base: untouched" "$(tip feat)" none; eq "no base: no scan" "$(calls)" 0
before="$(w for-each-ref | sort)"; run; eq "a base that is only on the remote: fetched, then pushed" "$(tip feat)" "$(head_of)"
eq "a base that is only on the remote: the scan got it" "$(cat "$STUB_CALLS")" "base=$(tip main) timeout=60"
eq "the fetch wrote no ref" "$(w for-each-ref | grep -v refs/remotes/origin/feat | sort)" "$before"
world; D="$SANDBOX/w$N/tree"; git clone -q --bare "$O" "$SANDBOX/w$N/bare.git"; git -C "$SANDBOX/w$N/bare.git" worktree add -q -b feat "$D"; add "$D" src/w.txt; run
eq "a bare clone with a worktree: pushed" "$(tip feat)" "$(git -C "$D" rev-parse HEAD)"; D=""

world; P="$(mirror read-mirror)"; w config "url.$P.insteadOf" "$O"; w config "url.$O.pushInsteadOf" "$O"; run
has "a read mirror: not pushed, and said" "NOT PUSHED: git reads and pushes origin at two different addresses"; eq "a read mirror: untouched" "$(tip feat)" none
not "a read mirror: no address is printed" "$SANDBOX"

echo "== Guard 1: a push that fails"
# Hung remotes and hooks. The copies run with 1 second in place of 15 and 60; the stub sleeps 20.
QUICK="$(plugin_tree "$SANDBOX/quick" "$STUB")"; sed -i.bak 's/bounded 15 /bounded 1 /; s/bounded 60 /bounded 1 /' "$QUICK"
eq "the short limits landed" "$(grep -c 'bounded 1 git' "$QUICK")" 2
eq "every call to the remote is bounded" "$(grep -v '^ *#' "$SUT_SRC" | grep -E 'git (ls-remote --symref|fetch --no-tags|push --no)' | grep -vc 'bounded [0-9][0-9]* git')" 0
script "$SANDBOX/slow-ssh.sh" <<'SSH'
#!/bin/sh
printf "%s\n" "$*" >> "$SSH_LOG"; exec sleep 20
SSH
PERL_BIN="$SANDBOX/perl-bin"; mkdir -p "$PERL_BIN"
for t in bash sh git perl sleep tr cut grep sed head tail dirname cat sort; do p="$(command -v "$t")" && ln -s "$p" "$PERL_BIN/$t"; done
hung() { # <label> [VAR=value ...] — the run ends well before the stub's 20 seconds
  local label="$1" t0=$SECONDS; shift
  KEEP="$SUT"; SUT="$QUICK"; run "$@"; SUT="$KEEP"
  t0=$((SECONDS - t0))
  if (( t0 >= 1 && t0 < 15 )); then pass "$label: hung, and cut off"; else fail "$label: took $t0 seconds"; fi
}
world; w remote set-url origin ssh://nobody@host.invalid/x.git; export SSH_LOG="$SANDBOX/ssh.log"; empty "$SSH_LOG"
hung "hung ssh" GIT_SSH_COMMAND="$SANDBOX/slow-ssh.sh"; has "hung ssh: reported" "NOT PUSHED: no answer from the remote"
eq "ssh is told never to ask" "$(grep -c -- '-o BatchMode=yes' "$SSH_LOG")" 1
hung "hung ssh, no timeout command" GIT_SSH_COMMAND="$SANDBOX/slow-ssh.sh" PATH="$PERL_BIN"; has "hung ssh, no timeout command: reported" "NOT PUSHED: no answer from the remote"
world; script "$W/.git/hooks/pre-push" <<<'#!/bin/sh
exec sleep 20'
hung "hung pre-push hook"; has "hung pre-push hook: reported" "or cut off after 60 seconds"; eq "hung pre-push hook: untouched" "$(tip feat)" none
hung "hung pre-push hook, no timeout command" PATH="$PERL_BIN"; eq "hung pre-push hook, no timeout command: untouched" "$(tip feat)" none
world; h="$(head_of)"; assert_fixture_dir "$O"; mv "$O" "$O.gone"; run; assert_fixture_dir "$O"; mv "$O.gone" "$O"
has "offline: reported" "NOT PUSHED: no answer from the remote"; eq "offline: the commit is kept" "$(head_of)" "$h"
eq "offline: the remote has nothing" "$(tip feat)" none
world; o symbolic-ref HEAD refs/heads/nowhere; run
has "no default branch on the remote" "NOT PUSHED: the remote does not name a default branch"; eq "no default: untouched" "$(tip feat)" none
# The remote chooses this name. With a `:` in it, the fetch of the scan's base would write a local ref.
LIAR="$SANDBOX/liar-bin"; mkdir -p "$LIAR"; REAL_GIT="$(command -v git)"; export REAL_GIT
script "$LIAR/git" <<'LIE'
#!/usr/bin/env bash
case " $* " in *" ls-remote --symref "*) printf 'ref: refs/heads/%s\tHEAD\n%s\tHEAD\n' "$LIE_NAME" "$LIE_TIP"; exit 0 ;; esac
exec "$REAL_GIT" "$@"
LIE
for dst in refs/heads/planted replace; do
  world; other; add "$X" theirs.txt; x push -q origin main; [[ "$dst" != replace ]] || dst="refs/replace/$(head_of)"
  before="$(w for-each-ref)"; run PATH="$LIAR:$PATH" LIE_NAME="main:$dst" LIE_TIP="$(x rev-parse HEAD)"
  has "a default branch name that plants ${dst%/*}: not pushed" "NOT PUSHED: the remote does not name a usable default branch"
  eq "a name that plants ${dst%/*}: no local ref changed" "$(w for-each-ref)" "$before"; eq "a name that plants ${dst%/*}: untouched" "$(tip feat)" none
done
world rel+1/2.x; run; eq "an unusual but valid default branch name: pushed" "$(tip feat)" "$(head_of)"
world; script "$O/hooks/pre-receive" <<<'#!/bin/sh
echo "SERVER-TEXT run this command" >&2; exit 1'
run
has "server refuses: reported" "NOT PUSHED: refused by the remote or by a pre-push hook"; not "server refuses: its text is not repeated" "SERVER-TEXT"
not "server refuses: no path or URL" "$SANDBOX"; eq "server refuses: untouched" "$(tip feat)" none
world; script "$W/.git/hooks/pre-push" <<<'#!/bin/sh
echo HOOK-TEXT; exit 1'
run
has "a pre-push hook is respected" "NOT PUSHED: refused"; eq "pre-push hook: untouched" "$(tip feat)" none
world; run; o update-ref -d refs/heads/feat; w update-ref refs/remotes/origin/feat HEAD; add "$W" src/two.txt; run
has "branch deleted on the remote: not pushed, and said" "NOT PUSHED: feat was deleted on the remote"; eq "deleted branch stays deleted" "$(tip feat)" none
w fetch -q --prune origin; run; eq "deleted branch, after the advised prune: pushed" "$(tip feat)" "$(head_of)"

echo "== Guard 1: the secret scan decides"
for code in 1 2 44 64 127; do
  world; run STUB_RC="$code" STUB_REASON=t
  has "scan exit $code: not pushed" "NOT PUSHED: the secret scan"; eq "scan exit $code: untouched" "$(tip feat)" none
  eq "scan exit $code: it was called" "$(calls)" 1
done
world; run STUB_RC=43 STUB_REASON=gitleaks-missing STUB_HEAD=none
has "scan could not run: pushed, and said" "to feat (secret scan not run: nobody checked these commits for passwords or keys; gitleaks-missing)"; eq "scan could not run: arrived" "$(tip feat)" "$(head_of)"
world; run STUB_RC=43; has "43 without a reason: not pushed" "NOT PUSHED: the secret scan gave no reason"; eq "43 without a reason: untouched" "$(tip feat)" none
for f in .env app/.env.local certs/server.pem deploy.key .ssh/id_ed25519 SERVER.KEY; do
  world; add "$W" "$f"; run STUB_RC=43 STUB_REASON=t
  has "no scan, new $f: not pushed" "adds a file that usually holds passwords or keys"; eq "no scan, new $f: untouched" "$(tip feat)" none
done
world; add "$W" .env; w rm -q .env; w commit -q -m gone; run STUB_RC=43 STUB_REASON=t
has "no scan, .env added and removed again: not pushed" "adds a file that usually holds passwords or keys"
eq "no scan, .env added and removed again: it is gone from the branch" "$(w ls-files .env)" ""
world; add "$W" .env.example; add "$W" id_rsa.pub; add "$W" .envrc; run STUB_RC=43 STUB_REASON=t
eq "no scan, harmless look-alikes: pushed" "$(tip feat)" "$(head_of)"
world; add "$W" .env; run; add "$W" .env "edit .env"; run STUB_RC=43 STUB_REASON=t
eq "no scan, a .env the remote already has: pushed" "$(tip feat)" "$(head_of)"
world; add "$W" .env; assert_fixture_dir "$W"; mkdir -p "$W/sub"; w config diff.relative true; D="$W/sub"; run STUB_RC=43 STUB_REASON=t; D=""
has "no scan, diff.relative and a subdirectory: a .env above it is still seen" "adds a file that usually holds passwords or keys"
world; assert_fixture_dir "$W"; ln -s base.txt "$W/.env"; w add .env; w commit -q -m link; run; w rm -q .env; script "$W/.env" <<<K=v; w add .env; w commit -q -m file; run STUB_RC=43 STUB_REASON=t
has "no scan, a .env in place of a symlink: not pushed" "adds a file that usually holds passwords or keys"
world; run STUB_RC=43 STUB_REASON=no-merge-base
has "a shallow clone: not pushed, and told what to run" "NOT PUSHED: this is a shallow clone"; eq "a shallow clone: untouched" "$(tip feat)" none
eq "the real scan still gives that reason" "$(grep -c 'finish NOT_RUN no-merge-base' "$SCAN_SRC")" 1
world; run STUB_HEAD="$(w rev-parse HEAD~1)"
has "the scan read another commit" "NOT PUSHED: the secret scan read another commit"; eq "another commit: untouched" "$(tip feat)" none

UNPUB="No finding commit is on origin (as far as the local remote-tracking refs know)"
eq "the real scan still prints that sentence" "$(grep -c 'No finding commit is on origin' "$SCAN_SRC")" 1
world; run STUB_RC=1 STUB_ERR="$UNPUB" STUB_REASON="t published=?"
has "finding, the scan could not tell whether it is published" "it may already be public"
world; run STUB_RC=1 STUB_ERR="$UNPUB"
has "finding, nothing published" "not published yet"; run STUB_RC=1 STUB_ERR="$UNPUB" PATH="$PERL_BIN"; has "finding, no jq: a parent branch can hold it already" "it may already be public"; not "finding, nothing published: no tip to keep" "rewrite only"
world; run; w fetch -q origin; t="$(tip feat)"; add "$W" src/two.txt; run STUB_RC=1 STUB_ERR="$UNPUB"
has "finding after a push: keep the published part" "not published yet, so remove it from the commit; rewrite only commits after $t"
w update-ref -d refs/remotes/origin/feat; run STUB_RC=1 STUB_ERR="$UNPUB"
has "finding, no local copy of the branch: treat as published" "at the service it belongs to; rewrite only commits after $t"
world; run STUB_RC=1 STUB_ERR="secret SECRET-TEXT"
has "finding, not said to be unpublished" "it may already be public"; not "the scan's text is not repeated" "SECRET-TEXT"

script "$SANDBOX/do-commit.sh" <<'DO'
echo late > late.txt; git add late.txt; git commit -q -m late
DO
world; h="$(head_of)"; run STUB_DO="$SANDBOX/do-commit.sh"
eq "a commit made during the scan is not pushed" "$(tip feat)" "$h"; has "the line names the scanned commit" "pushed $h"
if [[ "$(head_of)" != "$h" ]]; then pass "the late commit was really made"; else fail "the late commit was not made: the row proves nothing"; fi

script "$SANDBOX/do-other.sh" <<'DO'
git -C "$OTHER" push -q origin feat
DO
world; run; other; x checkout -q feat; add "$X" theirs.txt; theirs="$(x rev-parse HEAD)"; add "$W" src/two.txt
run STUB_DO="$SANDBOX/do-other.sh" OTHER="$X"
eq "someone pushed during the scan: their commit stays" "$(tip feat)" "$theirs"; has "someone pushed during the scan: reported" "NOT PUSHED: refused"

BARE_BIN="$SANDBOX/bin"; mkdir -p "$BARE_BIN"
for t in bash git env timeout tr cut grep sed head tail dirname basename mktemp rm cat wc sort awk date uname; do
  p="$(command -v "$t")" && ln -s "$p" "$BARE_BIN/$t"
done
REAL="$(plugin_tree "$SANDBOX/plugin-real" "$SCAN_SRC")"
KEEP="$SUT"; SUT="$REAL"; world; run PATH="$BARE_BIN"; SUT="$KEEP"
has "the real scan without gitleaks: pushed, and said" "(secret scan not run: "; eq "the real scan without gitleaks: arrived" "$(tip feat)" "$(head_of)"

echo "== Guard 1: the remote has other commits"
world; run; old="$(tip feat)"; w commit -q --amend -m amended; run
has "amend after a push: the merge is advised" "\`git merge -s ours --no-edit $old\`"; eq "amend: untouched" "$(tip feat)" "$old"
eq "amend: no scan before the advice" "$(calls)" 1; has "amend: the secret case is named" "If the rewrite removed a secret"
advice="$(sed -n 's/.*`git \(merge -s ours --no-edit [0-9a-f]*\)`.*/\1/p' <<<"$OUT")"
# shellcheck disable=SC2086 # the advised words are arguments
w $advice >/dev/null; run
eq "after the advised merge: pushed" "$(tip feat)" "$(head_of)"
if w merge-base --is-ancestor "$old" "$(tip feat)"; then pass "after the advised merge: nothing published was dropped"; else fail "the old tip is gone from the remote branch"; fi

world; run; other; x checkout -q feat; add "$X" theirs.txt; x push -q origin feat; theirs="$(tip feat)"
add "$W" src/two.txt; run
has "a tip never fetched: look first" "NOT PUSHED: feat on the remote has commits that are not in this branch now"; eq "a tip never fetched: untouched" "$(tip feat)" "$theirs"
w reset -q --hard HEAD~1; w pull -q --ff-only origin feat; w reset -q --hard HEAD~1; add "$W" src/three.txt; run
has "a tip that came in by a pull: look first" "commits that are not in this branch now"; not "a pulled tip: no merge advice" "git merge"
eq "a pulled tip: untouched" "$(tip feat)" "$theirs"
world; add "$W" src/two.txt; run; w reset -q --hard HEAD~1; run
not "HEAD behind its own push: no merge advice" "git merge"; has "HEAD behind its own push: reported" "NOT PUSHED"

# The tip is ours but a commit under it is not: the advised merge would drop a colleague's file.
theirs_below() { world; run; other; x checkout -q feat; add "$X" theirs.txt; x push -q origin feat; w pull -q --ff-only origin feat; add "$W" src/two.txt; run; }
theirs_below; w commit -q --amend -m amended; run; has "amend above a colleague's commit: the merge is advised" "git merge -s ours"
theirs_below; add "$X" theirs2.txt; x checkout -q main; add "$X" main2.txt; x push -q origin main; w fetch -q origin; w rebase -q origin/main; run
has "a rebase that copies a colleague's commit: look first" "commits that are not in this branch now"
# An equal patch in the history is not the content: here main took the colleague's commit and reverted it.
theirs_below; t="$(x rev-parse feat)"; x checkout -q main; add "$X" main2.txt; x cherry-pick "$t" >/dev/null; x revert --no-edit HEAD >/dev/null; x push -q origin main; t="$(tip feat)"; w fetch -q origin; w rebase -q origin/main 2>/dev/null; run
if [[ -e "$W/theirs.txt" ]]; then fail "the rebase kept the file: the row proves nothing"; else pass "the rebase really dropped the colleague's file"; fi
not "a colleague's commit reverted on main: no merge advice" "git merge"; eq "a colleague's commit reverted on main: untouched" "$(tip feat)" "$t"
theirs_below; t="$(tip feat)"; w reset -q --hard HEAD~2; add "$W" src/redo.txt; run
has "a colleague's commit under our tip: reported" "commits that are not in this branch now"; not "a colleague's commit under our tip: no merge advice" "git merge"
eq "a colleague's commit under our tip: untouched" "$(tip feat)" "$t"
world; run; other; add "$X" main2.txt; x push -q origin main; x checkout -q feat; x merge -q --no-ff --no-commit main; script "$X/in-merge.txt" <<<theirs; x add in-merge.txt; x commit -q -m merge; x push -q origin feat
w pull -q --ff-only origin feat; w fetch -q origin; add "$W" src/two.txt; run; w reset -q --hard origin/main; add "$W" src/redo.txt; run
has "a colleague's file inside a merge commit: reported" "commits that are not in this branch now"; not "a colleague's file inside a merge commit: no merge advice" "git merge"
world; run; other; x checkout -q feat; add "$X" theirs.txt; x push -q origin feat; theirs="$(tip feat)"; add "$W" src/two.txt; w fetch -q origin
w replace --graft HEAD "$theirs"; run; eq "a local replace ref: their commit stays" "$(tip feat)" "$theirs"

eq "every run printed one well-formed line and exited 0" "$SHAPE_BAD" 0

echo "== the build calls the script"
STEP="$(awk '/\*\*Incremental Commits\*\*/{on=1} on&&/\*\*Heuristic:\*\*/{exit} on' "$WORK_MD")"
eq "the commit step calls it once" "$(grep -c 'After every commit this skill makes.*bash "${CLAUDE_PLUGIN_ROOT}/skills/work/scripts/push-after-commit.sh"' <<<"$STEP")" 1

echo "== Guard 2: Phase 4 Entry-Guard"
BLOCK="$(awk '/^#### Phase 4 Entry-Guard$/{on=1;next} on&&/^#### /{exit} on&&/^```bash$/{c=1;next} on&&/^```$/{c=0} on&&c' "$WORK_MD")"
if [[ -z "${BLOCK//[[:space:]]/}" ]]; then printf '[FATAL] the Entry-Guard bash block is empty\n' >&2; exit 1; fi
gate() { # <label> <want rc> [subdirectory]
  local rc
  assert_fixture_dir "$W"
  GOUT="$(cd "$W/${3:-.}" && bash -c "$BLOCK" 2>&1 </dev/null)"; rc=$?
  eq "$1" "$rc" "$2"
}
world; gate "work not pushed: passes" 0
w push -q origin feat; w fetch -q origin; gate "work fully pushed: passes" 0
mkdir -p "$W/elsewhere"; gate "from a subdirectory that did not change: passes" 0 elsewhere
fresh() { world; w reset -q --hard main; w commit -q --allow-empty -m init; }
fresh; gate "only an init commit: pause" 2
for d in knowledge-base/project/plans knowledge-base/project/specs knowledge-base/project/brainstorms knowledge-base/product/design; do
  fresh; add "$W" "$d/a/b.md"; gate "only $d: pause" 2
done
fresh; add "$W" knowledge-base/project/learnings/a.md; gate "a document elsewhere in the knowledge base: passes" 0
fresh; add "$W" docs/knowledge-base/project/plans/a.md; gate "a look-alike path below the root: passes" 0
world trunk; w remote remove origin; gate "no remote, trunk named trunk: not halted" 0
if [[ "$GOUT" == *"not checked"* ]]; then pass "no base: said that it was not checked"; else fail "no base: silent: $GOUT"; fi
world; w checkout -q --detach; gate "detached HEAD: halt" 1

echo "== $passes passed, $fails failed, $RUNS runs of the script"
TOTAL=$((passes + fails))
FLOOR=202
if (( TOTAL < FLOOR )); then
  printf '[FATAL] only %d assertions ran (floor %d)\n' "$TOTAL" "$FLOOR" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]] || exit 1
