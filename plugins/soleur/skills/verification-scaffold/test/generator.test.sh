#!/usr/bin/env bash
# Generator coverage for verification-scaffold.sh (#10404) against HERMETIC
# fixture repos — a throwaway `git init` per arm under a mktemp dir. Covers the
# flag/exit-matrix paths that need no gitleaks:
#   64  --mode bogus; unknown guard
#   65  --target outside a git work tree
#   66  refuse-if-exists (pre-placed artifact; full second run)
#   69  malformed .claude/settings.json refused BEFORE any write
#   settings merge: absent created, unrelated keys preserved, re-run dedupe
#   --dry-run writes nothing; --uninstall is surgical + idempotent
#   --guards subset emits only that guard's artifacts
# Runs in the scripts shard. Accumulate-then-exit.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../../.." && pwd)"
GEN="$REPO_ROOT/plugins/soleur/skills/verification-scaffold/scripts/verification-scaffold.sh"

passes=0; fails=0
pass() { printf 'ok   - %s\n' "$1"; passes=$((passes + 1)); }
fail() { printf 'FAIL - %s\n' "$1"; fails=$((fails + 1)); }

TMPROOT="$(mktemp -d)"
# The body below is the CANONICAL copy of assert_fixture_dir (#7652) — do not reword.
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
trap 'rm -rf "$TMPROOT"' EXIT

mkrepo() { # mkrepo <name> -> fixture git repo path (empty tree, one commit)
  local d="$TMPROOT/$1"
  mkdir -p "$d"
  git -C "$d" init -q
  git -C "$d" config user.email t@t
  git -C "$d" config user.name t
  local t c
  t="$(git -C "$d" write-tree)"
  c="$(echo init | git -C "$d" commit-tree "$t")"
  git -C "$d" update-ref refs/heads/main "$c"
  git -C "$d" symbolic-ref HEAD refs/heads/main
  printf '%s' "$d"
}

run_gen() { # run_gen <repo> <args...> -> rc (never aborts the suite)
  local root="$1"; shift
  local rc=0
  bash "$GEN" --target "$root" "$@" >/dev/null 2>&1 || rc=$?
  printf '%s' "$rc"
}

# Setup-only installs (rows whose subject is --uninstall / merge / doc refresh): same generator, same
# emitted files, but gitleaks is off PATH so bite_secret_scan takes its own documented SKIP arm. The
# secret-scan bite-proof runs in the full installs above, on secret-scan alone in `neverci` below (which
# must keep gitleaks: it is the only install without the other guards' files), and in bite-proof.test.sh.
_NOGL="$TMPROOT/nogl-bin"; mkdir -p "$_NOGL"
for tool in bash git awk sed grep mkdir rm rmdir mv cp chmod cat tr wc head tail dirname basename uname mktemp printf env date \
            node jq python3 find sort diff cmp cut tee touch ls ln stat readlink realpath id sleep xargs uniq comm; do
  tpath="$(command -v "$tool" 2>/dev/null || true)"
  [[ -n "$tpath" ]] && ln -sf "$tpath" "$_NOGL/$tool"
done
run_gen_setup() { local PATH="$_NOGL"; run_gen "$@"; }

run_gen_out() { # run_gen_out <repo> <args...> -> "rc|stdout"
  local root="$1"; shift
  local rc=0 out
  out="$(bash "$GEN" --target "$root" "$@" 2>/dev/null)" || rc=$?
  printf '%s|%s' "$rc" "$out"
}

# --- 65: not a git work tree ---------------------------------------------------
NOTREPO="$TMPROOT/notrepo"; mkdir -p "$NOTREPO"
RC="$(run_gen "$NOTREPO" --headless)"
[[ "$RC" == "65" ]] && pass "exit 65: target outside a git work tree refused" \
  || fail "expected 65 for non-repo target, got $RC"

# --- 64: --mode bogus / unknown guard -------------------------------------------
FX="$(mkrepo modebogus)"; assert_fixture_dir "$FX"
RC="$(run_gen "$FX" --mode bogus --headless)"
[[ "$RC" == "64" ]] && pass "exit 64: --mode bogus refused pre-write" \
  || fail "expected 64 for --mode bogus, got $RC"
RC="$(run_gen "$FX" --guards nosuchguard --headless)"
[[ "$RC" == "64" ]] && pass "exit 64: unknown guard refused" \
  || fail "expected 64 for unknown guard, got $RC"

# --- 69: malformed settings.json refused BEFORE any write -----------------------
FX="$(mkrepo badsettings)"; assert_fixture_dir "$FX"
mkdir -p "$FX/.claude"
printf '{not json' > "$FX/.claude/settings.json"
RC="$(run_gen "$FX" --headless)"
if [[ "$RC" == "69" ]] && [[ ! -e "$FX/.claude/hooks/secret-scan.sh" ]] \
   && [[ "$(cat "$FX/.claude/settings.json")" == '{not json' ]]; then
  pass "exit 69: malformed settings.json refused before any write (file untouched)"
else
  fail "malformed settings.json arm: rc=$RC settings=$(cat "$FX/.claude/settings.json" 2>/dev/null)"
fi

# --- 66: pre-existing artifact refuses -------------------------------------------
FX="$(mkrepo collides)"; assert_fixture_dir "$FX"
mkdir -p "$FX/.claude/hooks"
printf '# mine\n' > "$FX/.claude/hooks/secret-scan.sh"
RC="$(run_gen "$FX" --headless)"
[[ "$RC" == "66" && "$(cat "$FX/.claude/hooks/secret-scan.sh")" == '# mine' ]] \
  && pass "exit 66: pre-existing hook refuses, zero writes (file untouched)" \
  || fail "expected 66 with untouched file, got rc=$RC"

# pre-existing .gitleaks.toml also refuses (AC5)
FX="$(mkrepo glcollide)"; assert_fixture_dir "$FX"
printf '[extend]\nuseDefault = false\n' > "$FX/.gitleaks.toml"
RC="$(run_gen "$FX" --headless)"
[[ "$RC" == "66" && "$(cat "$FX/.gitleaks.toml")" == "[extend]
useDefault = false" ]] \
  && pass "exit 66: pre-existing .gitleaks.toml refuses (never overwrites a user ruleset)" \
  || fail "expected 66 for pre-existing .gitleaks.toml, got rc=$RC"

# --- --guards subset -------------------------------------------------------------
FX="$(mkrepo subset)"; assert_fixture_dir "$FX"
RC="$(run_gen "$FX" --guards block-stash --headless)"
if [[ "$RC" == "0" && -f "$FX/.claude/hooks/block-stash.sh" \
   && ! -e "$FX/.claude/hooks/secret-scan.sh" && ! -e "$FX/.github/workflows/verification-gates.yml" ]]; then
  pass "--guards block-stash emits only that guard's artifacts"
else
  fail "subset install wrong: rc=$RC $(ls "$FX/.claude/hooks" 2>/dev/null | tr '\n' ' ')"
fi
grep -q 'block-stash' "$FX/.claude/settings.json" 2>/dev/null \
  && pass "subset install registered the hook in settings.json" \
  || fail "subset install: no settings.json hook entry"

# --- --dry-run writes nothing ----------------------------------------------------
FX="$(mkrepo dryrun)"; assert_fixture_dir "$FX"
OUT="$(run_gen_out "$FX" --dry-run)"
if [[ "${OUT%%|*}" == "0" && ! -e "$FX/.claude/hooks/secret-scan.sh" && ! -e "$FX/.claude/settings.json" ]]; then
  pass "--dry-run exits 0 and writes nothing"
else
  fail "dry-run arm: rc=${OUT%%|*}"
fi

# --- full install + advisory markers (AC3) ---------------------------------------
FX="$(mkrepo full)"; assert_fixture_dir "$FX"
RC="$(run_gen "$FX" --headless)"
[[ "$RC" == "0" ]] || fail "advisory install failed rc=$RC"
G=1
for p in .claude/hooks/secret-scan.sh .claude/hooks/commit-on-main.sh .claude/hooks/block-stash.sh \
         scripts/verification/precommit-guard.sh scripts/verification/lib/wrapper-boundary.sh \
         scripts/verification/orphan-test-check.sh scripts/verification/pqc-crypto-lint.py \
         .gitleaks.toml .github/workflows/verification-gates.yml \
         .github/verification-known-orphans.txt .claude/settings.json VERIFICATION.md; do
  [[ -f "$FX/$p" ]] || { G=0; fail "missing emitted artifact: $p"; }
done
[[ "$G" == "1" ]] && pass "advisory install emits all v1 artifacts"
grep -q 'MODE="advisory"' "$FX/.claude/hooks/secret-scan.sh" \
  && grep -q 'MODE="advisory"' "$FX/.claude/hooks/commit-on-main.sh" \
  && grep -q 'MODE="advisory"' "$FX/.claude/hooks/block-stash.sh" \
  && grep -q 'DEFAULT_MODE = "advisory"' "$FX/scripts/verification/pqc-crypto-lint.py" \
  && pass "advisory install stamps advisory mode in every hook and pqc-crypto-lint" \
  || fail "advisory mode stamp missing in an emitted guard"
test "$(grep -c 'continue-on-error: true' "$FX/.github/workflows/verification-gates.yml")" = 3 \
  && pass "advisory workflow carries continue-on-error: true on all three CI jobs" \
  || fail "advisory workflow continue-on-error wrong: $(grep -c 'continue-on-error' "$FX/.github/workflows/verification-gates.yml")"
if grep -rqE '@(MODE|CI_CONTINUE_ON_ERROR|DEFAULT_BRANCHES|GUARD_LIST|GUARD_TABLE|DATE)@' \
     "$FX/.claude/hooks" "$FX/scripts/verification" "$FX/.github/workflows/verification-gates.yml" "$FX/VERIFICATION.md" 2>/dev/null; then
  fail "unsubstituted placeholder leaked into emitted artifacts"
else
  pass "no unsubstituted @PLACEHOLDER@ leaks into emitted artifacts"
fi
grep -q 'verification-scaffold:readme:start' "$FX/VERIFICATION.md" \
  && pass "VERIFICATION.md created with the marker-keyed doc block" \
  || fail "VERIFICATION.md doc block missing"

# settings.json: hook entries present, dedupe on command string
node -e '
  const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
  const cmds = d.hooks.PreToolUse.flatMap(m => m.hooks.map(h => h.command));
  for (const n of ["secret-scan", "commit-on-main", "block-stash"])
    if (!cmds.some(c => c.includes("/.claude/hooks/" + n + ".sh"))) process.exit(3);
' "$FX/.claude/settings.json" \
  && pass "settings.json registers all three hook commands" \
  || fail "settings.json hook entries missing"

# --- enforce mode flips only the decision verb (AC3/Guard 6) ---------------------
FX="$(mkrepo enforce)"; assert_fixture_dir "$FX"
RC="$(run_gen "$FX" --mode enforce --headless)"
if [[ "$RC" == "0" ]]; then
  grep -q 'MODE="enforce"' "$FX/.claude/hooks/block-stash.sh" \
    && grep -q 'DEFAULT_MODE = "enforce"' "$FX/scripts/verification/pqc-crypto-lint.py" \
    && test "$(grep -c 'continue-on-error: false' "$FX/.github/workflows/verification-gates.yml")" = 3 \
    && pass "enforce install stamps enforce mode + continue-on-error: false on all three CI jobs" \
    || fail "enforce stamps wrong"
else
  fail "enforce install failed rc=$RC"
fi

# --- re-run refuses (AC5) ---------------------------------------------------------
RC="$(run_gen "$FX" --headless)"
[[ "$RC" == "66" ]] && pass "second full run refuses (66), zero writes" \
  || fail "expected 66 on second run, got $RC"

# --- idempotent merge: manually re-add the same command -> stays single ----------
# (The generator refuses before reaching the merge, so prove dedupe via a repo
# whose ONLY drift is a missing settings entry while artifacts exist is refused
# anyway — instead assert the emitted file itself: a merge that ran twice would
# carry two identical command strings.)
node -e '
  const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
  const cmds = d.hooks.PreToolUse.flatMap(m => m.hooks.map(h => h.command));
  if (new Set(cmds).size !== cmds.length) process.exit(3);
' "$FX/.claude/settings.json" \
  && pass "settings.json has no duplicate hook commands" \
  || fail "duplicate hook commands in settings.json"

# --- merge preserves unrelated entries ------------------------------------------
FX="$(mkrepo preserve)"; assert_fixture_dir "$FX"
mkdir -p "$FX/.claude"
printf '%s\n' '{"permissions":{"allow":["Bash(ls:*)"]},"hooks":{"PreToolUse":[{"matcher":"Write","hooks":[{"type":"command","command":"keepme"}]}]}}' > "$FX/.claude/settings.json"
RC="$(run_gen "$FX" --guards block-stash --headless)"
if [[ "$RC" == "0" ]]; then
  node -e '
    const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
    const ok = d.permissions.allow.includes("Bash(ls:*)")
      && d.hooks.PreToolUse.some(m => m.hooks.some(h => h.command === "keepme"))
      && d.hooks.PreToolUse.some(m => m.hooks.some(h => h.command.includes("block-stash")));
    process.exit(ok ? 0 : 3);
  ' "$FX/.claude/settings.json" \
    && pass "merge preserves unrelated permissions + hook entries" \
    || fail "merge clobbered unrelated settings.json entries"
else
  fail "preserve install failed rc=$RC"
fi

# --- --uninstall: surgical + idempotent (AC5/SpecFlow 5) --------------------------
RC="$(run_gen "$FX" --uninstall block-stash)"
if [[ "$RC" == "0" && ! -e "$FX/.claude/hooks/block-stash.sh" ]]; then
  node -e '
    const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
    const cmds = d.hooks.PreToolUse.flatMap(m => m.hooks.map(h => h.command));
    process.exit(cmds.some(c => c.includes("block-stash")) || !cmds.includes("keepme") ? 3 : 0);
  ' "$FX/.claude/settings.json" \
    && pass "--uninstall removes the artifact + settings entry, leaves siblings" \
    || fail "uninstall left a block-stash settings entry or removed keepme"
else
  fail "uninstall block-stash: rc=$RC artifact=$(ls "$FX/.claude/hooks" 2>/dev/null | tr '\n' ' ')"
fi
RC="$(run_gen "$FX" --uninstall block-stash)"
[[ "$RC" == "0" ]] && pass "--uninstall on a removed guard is a clean no-op (exit 0)" \
  || fail "idempotent uninstall expected rc=0, got $RC"

# --- --list ----------------------------------------------------------------------
OUT="$(run_gen_out "$FX" --list)"
[[ "${OUT%%|*}" == "0" ]] && grep -q 'secret-scan' <<<"${OUT#*|}" \
  && pass "--list prints the guard manifest" \
  || fail "--list failed: ${OUT%%|*}"

# --- 64: a v2-candidate guard is refused (#10759) --------------------------------
FX="$(mkrepo v2refuse)"; assert_fixture_dir "$FX"
RC="$(run_gen "$FX" --guards block-rm-rf --headless)"
[[ "$RC" == "64" && ! -e "$FX/.claude/hooks/block-rm-rf.sh" ]] \
  && pass "exit 64: v2-candidate guard refused, nothing emitted" \
  || fail "expected 64 for v2-tier guard, got $RC"

# --- 69: TMPDIR resolving inside the repo is refused pre-write (#10759) ----------
FX="$(mkrepo tmpinside)"; assert_fixture_dir "$FX"
mkdir -p "$FX/tmp"
RC=0; TMPDIR="$FX/tmp" bash "$GEN" --target "$FX" --headless >/dev/null 2>&1 || RC=$?
if [[ "$RC" == "69" && ! -e "$FX/.claude/hooks/secret-scan.sh" && ! -e "$FX/.claude/settings.json" ]]; then
  pass "exit 69: TMPDIR inside the target repo refused before any artifact"
else
  fail "TMPDIR-inside-repo arm: expected 69, got rc=$RC"
fi

# --- --uninstall secret-scan: strip only its job from the shared workflow --------
FX="$(mkrepo jobstrip)"; assert_fixture_dir "$FX"
RC="$(run_gen_setup "$FX" --guards secret-scan,orphan-test --headless)"
[[ "$RC" == "0" ]] || fail "secret-scan+orphan-test install failed rc=$RC"
OUT="$(run_gen_out "$FX" --uninstall secret-scan)"
if [[ "${OUT%%|*}" == "0" && "${OUT#*|}" == *job-stripped* \
   && -f "$FX/.github/workflows/verification-gates.yml" \
   && -f "$FX/scripts/verification/orphan-test-check.sh" \
   && ! -e "$FX/.claude/hooks/secret-scan.sh" && ! -e "$FX/.gitleaks.toml" ]]; then
  pass "--uninstall secret-scan strips only its job block from the shared workflow"
else
  fail "shared-artifact uninstall arm: rc=${OUT%%|*} out=${OUT#*|}"
fi
WF="$FX/.github/workflows/verification-gates.yml"
if grep -qF '# verification-scaffold:begin:orphan-test' "$WF" \
   && ! grep -qF 'verification-scaffold:begin:secret-scan' "$WF"; then
  pass "shared workflow keeps the orphan-test job, drops secret-scan's"
else
  fail "shared workflow job blocks wrong after strip: $(grep -c 'begin:' "$WF" 2>/dev/null)"
fi

# --- --uninstall of a never-installed ci guard: no phantom job-strip (#10759) -----
FX="$(mkrepo neverci)"; assert_fixture_dir "$FX"
RC="$(run_gen "$FX" --guards secret-scan --headless)"
[[ "$RC" == "0" ]] || fail "secret-scan-only install failed rc=$RC"
OUT="$(run_gen_out "$FX" --uninstall orphan-test)"
if [[ "${OUT%%|*}" == "0" && "${OUT#*|}" == *"not installed"* && "${OUT#*|}" != *"job-stripped"* ]]; then
  pass "--uninstall of a never-installed ci guard reports not-installed (no phantom job-strip)"
else
  fail "never-installed ci guard arm: rc=${OUT%%|*} out=${OUT#*|}"
fi
grep -qF 'verification-scaffold:begin:secret-scan' "$FX/.github/workflows/verification-gates.yml" \
  && ! grep -qF 'verification-scaffold:begin:pqc-crypto-lint' "$FX/.github/workflows/verification-gates.yml" \
  && pass "shared workflow has only secret-scan (no pqc-crypto-lint leak) and untouched by phantom uninstall" \
  || fail "workflow blocks wrong on secret-scan-only subset"

# --list and --uninstall never-installed CI guard must not falsely claim installed:pqc-crypto-lint
OUT="$(run_gen_out "$FX" --uninstall pqc-crypto-lint)"
if [[ "${OUT%%|*}" == "0" && "${OUT#*|}" == *"not installed"* && "${OUT#*|}" != *"installed:pqc-crypto-lint"* ]]; then
  pass "--uninstall never-installed pqc-crypto-lint does not falsely report installed via shared workflow"
else
  fail "false installed:pqc-crypto-lint on shared workflow: rc=${OUT%%|*} out=${OUT#*|}"
fi

# --- doc block is pruned once no v1 artifact remains (#10759) --------------------
OUT="$(run_gen_out "$FX" --uninstall secret-scan)"
if [[ "${OUT%%|*}" == "0" && ! -e "$FX/VERIFICATION.md" \
   && ! -e "$FX/.github/workflows/verification-gates.yml" ]]; then
  pass "last-guard uninstall prunes the stale VERIFICATION.md marker block"
else
  fail "doc-block prune arm: rc=${OUT%%|*} VERIFICATION.md=$(ls "$FX/VERIFICATION.md" 2>/dev/null || echo absent)"
fi

# --- default branch named a&b still emits a working regex (#10759) ----------------
FX="$(mkrepo ampbranch)"; assert_fixture_dir "$FX"
git -C "$FX" update-ref refs/remotes/origin/a\&b "$(git -C "$FX" rev-parse HEAD)"
git -C "$FX" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/a\&b
RC="$(run_gen "$FX" --guards commit-on-main --mode enforce --headless)"
if [[ "$RC" == "0" ]] && ! grep -qF '@DEFAULT_BRANCHES@' "$FX/scripts/verification/precommit-guard.sh"; then
  pass "default branch 'a&b': emitted regex is literal — enforce install + bite green"
else
  fail "a&b default-branch arm: rc=$RC"
fi

# --- --guards pqc-crypto-lint: subset install (no settings.json, legacy debt safe) -
FX="$(mkrepo pqconly)"; assert_fixture_dir "$FX"
printf 'const legacy = { maxVersion: "TLSv1.2" };\n' > "$FX/legacy.js"
git -C "$FX" add legacy.js
git -C "$FX" -c commit.gpgsign=false commit -q -m "pre-existing legacy tls"
RC="$(run_gen "$FX" --guards pqc-crypto-lint --headless)"
if [[ "$RC" == "0" && -x "$FX/scripts/verification/pqc-crypto-lint.py" \
   && -f "$FX/.github/workflows/verification-gates.yml" \
   && ! -e "$FX/.claude/settings.json" ]] \
   && grep -qF '# verification-scaffold:begin:pqc-crypto-lint' "$FX/.github/workflows/verification-gates.yml" \
   && ! grep -qF '# verification-scaffold:begin:secret-scan' "$FX/.github/workflows/verification-gates.yml" \
   && ! grep -qF '# verification-scaffold:begin:orphan-test' "$FX/.github/workflows/verification-gates.yml"; then
  pass "--guards pqc-crypto-lint installs cleanly on repo with pre-existing legacy crypto debt (no settings.json)"
else
  fail "pqc-crypto-lint subset/legacy-debt arm: rc=$RC"
fi

# --- incremental merge into existing scaffold-owned verification-gates.yml (CTO Ruling 6)
FX="$(mkrepo incmerge)"; assert_fixture_dir "$FX"
RC="$(run_gen_setup "$FX" --guards secret-scan,commit-on-main,block-stash,orphan-test --headless)"
[[ "$RC" == "0" ]] || fail "4-guard baseline install failed rc=$RC"
WF="$FX/.github/workflows/verification-gates.yml"
# Simulate user promoting orphan-test and customizing RUNNER_GLOBS
sed 's/continue-on-error: true/continue-on-error: false/' "$WF" > "$TMPROOT/wf-prom" && mv "$TMPROOT/wf-prom" "$WF"
printf 'custom.test.sh # user orphan row\n' >> "$FX/.github/verification-known-orphans.txt"
RC="$(run_gen "$FX" --guards pqc-crypto-lint --headless)"
if [[ "$RC" == "0" && -x "$FX/scripts/verification/pqc-crypto-lint.py" ]] \
   && grep -qF '# verification-scaffold:begin:pqc-crypto-lint' "$WF" \
   && grep -qF '# verification-scaffold:begin:secret-scan' "$WF" \
   && grep -qF '# verification-scaffold:begin:orphan-test' "$WF" \
   && test "$(grep -c 'continue-on-error: false' "$WF")" = 2 \
   && test "$(grep -c 'continue-on-error: true' "$WF")" = 1 \
   && grep -qF 'custom.test.sh # user orphan row' "$FX/.github/verification-known-orphans.txt" \
   && grep -qF '`pqc-crypto-lint`' "$FX/VERIFICATION.md" \
   && grep -qF '`secret-scan`' "$FX/VERIFICATION.md" \
   && [[ ! -e "$FX/README.md" ]]; then
  pass "incremental --guards pqc-crypto-lint merges workflow, refreshes VERIFICATION.md in-place (all 5 guards, no README.md), preserves promotions & orphan list"
else
  fail "incremental merge arm failed: rc=$RC readme_exists=$(test -e "$FX/README.md" && echo yes || echo no)"
fi
# Running pqc-crypto-lint --strict on the scaffolded repo itself must pass (no self-scan FP)
RC=0; python3 -I "$FX/scripts/verification/pqc-crypto-lint.py" --repo-root "$FX" --strict >/dev/null 2>&1 || RC=$?
[[ "$RC" == "0" ]] && pass "pqc-crypto-lint --strict on freshly scaffolded repo exits 0 (no self-scan FP)" \
  || fail "pqc-crypto-lint self-scan failed on scaffolded repo rc=$RC"
# Re-installing already-present pqc-crypto-lint still refuses exit 66
RC="$(run_gen "$FX" --guards pqc-crypto-lint --headless)"
[[ "$RC" == "66" ]] && pass "exit 66: re-installing already-merged pqc-crypto-lint refused" \
  || fail "expected 66 on duplicate pqc-crypto-lint install, got $RC"

# --- user-authored / dangling-symlink / col-0-between-blocks workflow refuses exit 66
FX="$(mkrepo userwf)"; assert_fixture_dir "$FX"
mkdir -p "$FX/.github/workflows"
printf 'name: custom\non: push\njobs:\n  build:\n    runs-on: ubuntu-latest\n' > "$FX/.github/workflows/verification-gates.yml"
RC="$(run_gen "$FX" --guards pqc-crypto-lint --headless)"
[[ "$RC" == "66" ]] && pass "exit 66: user-authored verification-gates.yml (no markers) refused" \
  || fail "expected 66 for user-authored workflow, got $RC"

FX="$(mkrepo dangsym)"; assert_fixture_dir "$FX"
mkdir -p "$FX/scripts/verification"
ln -s "$TMPROOT/nonexistent-pqc-target" "$FX/scripts/verification/pqc-crypto-lint.py"
RC="$(run_gen "$FX" --guards pqc-crypto-lint --headless)"
if [[ "$RC" == "66" && ! -e "$TMPROOT/nonexistent-pqc-target" ]]; then
  pass "exit 66: dangling symlink at emit target refused without creating external target"
else
  fail "dangling symlink arm failed: rc=$RC external=$(test -e "$TMPROOT/nonexistent-pqc-target" && echo created || echo absent)"
fi

FX="$(mkrepo col0wf)"; assert_fixture_dir "$FX"
mkdir -p "$FX/.github/workflows"
cat > "$FX/.github/workflows/verification-gates.yml" <<'YAML'
name: Verification gates
on: push
jobs:
  # verification-scaffold:begin:secret-scan
  secret-scan:
    runs-on: ubuntu-latest
  # verification-scaffold:end:secret-scan
env:
  FOO: bar
  # verification-scaffold:begin:orphan-test
  orphan-test:
    runs-on: ubuntu-latest
  # verification-scaffold:end:orphan-test
YAML
RC="$(run_gen "$FX" --guards pqc-crypto-lint --headless)"
[[ "$RC" == "66" ]] && pass "exit 66: workflow with col-0 key between marker blocks refused" \
  || fail "expected 66 for col-0 key between marker blocks, got $RC"

# --- --uninstall with missing end: marker fails closed without truncating workflow
FX="$(mkrepo truncwf)"; assert_fixture_dir "$FX"
RC="$(run_gen_setup "$FX" --guards secret-scan,pqc-crypto-lint --headless)"
[[ "$RC" == "0" ]] || fail "truncwf install failed rc=$RC"
WF="$FX/.github/workflows/verification-gates.yml"
grep -vF '# verification-scaffold:end:secret-scan' "$WF" > "$TMPROOT/wf-noend" && mv "$TMPROOT/wf-noend" "$WF"
BEFORE_LINES="$(wc -l < "$WF")"
OUT="$(run_gen_out "$FX" --uninstall secret-scan)"
AFTER_LINES="$(wc -l < "$WF")"
if [[ "${OUT%%|*}" == "0" && "$BEFORE_LINES" == "$AFTER_LINES" ]] \
   && grep -qF '# verification-scaffold:begin:pqc-crypto-lint' "$WF"; then
  pass "--uninstall with missing end: marker warns and leaves workflow untruncated"
else
  fail "missing-end uninstall arm failed: rc=${OUT%%|*} before=$BEFORE_LINES after=$AFTER_LINES"
fi

# --- inverted README.md doc markers fail closed without truncating trailing user content
FX="$(mkrepo invdoc)"; assert_fixture_dir "$FX"
cat > "$FX/README.md" <<'MD'
# My App
<!-- verification-scaffold:readme:end -->
<!-- verification-scaffold:readme:start -->
## Important User Docs After Start
MD
cp "$FX/README.md" "$TMPROOT/invdoc-before.md"
RC="$(run_gen "$FX" --guards pqc-crypto-lint --headless)"
if [[ "$RC" == "0" ]] && cmp -s "$TMPROOT/invdoc-before.md" "$FX/README.md"; then
  pass "emit_doc with inverted readme:end before readme:start fails closed without truncating README.md"
else
  fail "inverted README.md markers arm failed: rc=$RC"
fi

# --- shared workflow uninstall with trailing whitespace/comment on end: marker + custom .gitleaks.toml
FX="$(mkrepo pqcuninstall)"; assert_fixture_dir "$FX"
RC="$(run_gen_setup "$FX" --guards secret-scan,pqc-crypto-lint --headless)"
[[ "$RC" == "0" ]] || fail "secret-scan+pqc-crypto-lint install failed rc=$RC"
printf '# user-customized gitleaks\n' >> "$FX/.gitleaks.toml"
WF="$FX/.github/workflows/verification-gates.yml"
# Add trailing space + comment on end:secret-scan to prove awk uninstall does NOT truncate to EOF
sed 's/# verification-scaffold:end:secret-scan/# verification-scaffold:end:secret-scan # trailing note/' "$WF" > "$TMPROOT/wf-ws" && mv "$TMPROOT/wf-ws" "$WF"
OUT="$(run_gen_out "$FX" --uninstall secret-scan)"
if [[ "${OUT%%|*}" == "0" && -f "$WF" && -f "$FX/.gitleaks.toml" ]] \
   && grep -qF '# verification-scaffold:begin:pqc-crypto-lint' "$WF" \
   && ! grep -qF '# verification-scaffold:begin:secret-scan' "$WF"; then
  pass "--uninstall secret-scan with trailing comment on end: marker preserves pqc-crypto-lint job and .gitleaks.toml"
else
  fail "pqc shared-workflow uninstall arm 1: rc=${OUT%%|*} out=${OUT#*|}"
fi
OUT="$(run_gen_out "$FX" --uninstall pqc-crypto-lint)"
if [[ "${OUT%%|*}" == "0" && ! -e "$WF" && ! -e "$FX/scripts/verification/pqc-crypto-lint.py" \
   && -f "$FX/.gitleaks.toml" ]]; then
  pass "--uninstall pqc-crypto-lint deletes verification-gates.yml cleanly even when custom .gitleaks.toml remains"
else
  fail "pqc shared-workflow uninstall arm 2: rc=${OUT%%|*} wf_exists=$(test -e "$WF" && echo yes || echo no)"
fi

# --- --guards pqc-crypto-lint without python3 on PATH loud-SKIPs bite-proof cleanly
FX="$(mkrepo nopy)"; assert_fixture_dir "$FX"
NOPATH="$TMPROOT/nopy-bin"; mkdir -p "$NOPATH"
for tool in bash git awk sed grep mkdir rm rmdir mv cp chmod cat tr wc head tail dirname basename uname mktemp printf env date; do
  tpath="$(command -v "$tool" 2>/dev/null || true)"
  [[ -n "$tpath" ]] && ln -sf "$tpath" "$NOPATH/$tool"
done
RC=0; OUT="$(PATH="$NOPATH" bash "$GEN" --target "$FX" --guards pqc-crypto-lint --headless 2>&1)" || RC=$?
if [[ "$RC" == "0" && "$OUT" == *"bite-proof pqc-crypto-lint: SKIP"* \
   && "$OUT" != *"command not found"* \
   && -x "$FX/scripts/verification/pqc-crypto-lint.py" ]] \
   && grep -qE '[0-9]{4}-[0-9]{2}-[0-9]{2}' "$FX/VERIFICATION.md"; then
  pass "--guards pqc-crypto-lint succeeds without node/jq/python3 on PATH, loud-SKIPs bite-proof, stamps ISO date with zero command-not-found"
else
  fail "no-python3/no-node arm failed: rc=$RC out=$OUT"
fi

printf '\n%d pass(es), %d fail(s)\n' "$passes" "$fails"
[[ "$fails" -eq 0 ]]
