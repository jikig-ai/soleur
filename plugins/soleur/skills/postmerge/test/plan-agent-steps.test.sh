#!/usr/bin/env bash
# Suite for postmerge/scripts/plan-agent-steps.sh (P7 of the r13707 retro, plan decisions D5, D5-amend,
# D5-script; Guard 4 "postmerge runs only classifier-approved, opt-in plan steps").
#
# PROPERTY. The classifier prints `step=<n> run <cmd>` only for a plan line that, after `<N>` and
# `<MAIN_ROOT>` substitution, carries no other placeholder, no metacharacter and no refused flag, and is
# either a read-only gh/git verb or a call of a regular, in-tree, `# postmerge-safe`-marked script under
# plugins/, scripts/ or .claude/. It executes nothing, and any internal error exits non-zero with no
# `run` line on stdout (fail closed). The plan is found from the merge's own diff (plans it ADDED) first,
# and by the `branch:` key of a plan's leading frontmatter only when the merge added none.
#
# ROWS (plan Test Scenarios): PS1 this plan's own post-merge block shape, run from a detached linked
# worktree, all 10 lines asserted byte-identical after substitution (H1/H2); PS2 no plan; PS3 many added
# plans; PS4 `branch:` fallback; PS5 an edited plan does not count, an archived one (an ADD under
# --no-renames) does; PS6 not-allowlisted commands; PS7/PS7b/PS7c placeholders and an unsafe or
# missing main root; PS8 one row per refused metacharacter; PS9 unmarked scripts; PS10 symlink, `..`,
# absent, directory and locally modified scripts; PS11 refused flags; PS12 gh api read/write forms;
# PS13 fail closed (unterminated fence, dangling continuation, a failing git, bad arguments); PS14
# heading matching; PS15 every matched section is classified.
#
# FIXTURES are synthesized (cq-test-fixtures-synthesized-only): scratch git repositories under one
# mktemp root, environment scrubbed by git_fixture_env, with stub scripts that carry or lack the marker.
# Nothing here reads the real plan or the real proposal-queue.sh.
#
# Run via:  bash plugins/soleur/skills/postmerge/test/plan-agent-steps.test.sh
# shellcheck disable=SC2016,SC2015  # SC2016: fixture plans carry literal markdown backticks and placeholders; SC2015: every
#   `a && b || { FATAL; exit; }` is meant to abort when EITHER step fails.
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)" || { echo "FATAL: cannot resolve the suite dir" >&2; exit 2; }
SUT="$SCRIPT_DIR/../scripts/plan-agent-steps.sh"

# shellcheck source=../../../test/test-helpers.sh
source "$SCRIPT_DIR/../../../test/test-helpers.sh"
# test-helpers.sh turns errexit on; every SUT run here is EXPECTED to exit non-zero in some rows, and each
# such rc is captured and asserted, so errexit is off again (nounset and pipefail stay on).
set +e

command -v python3 >/dev/null 2>&1 || { echo "FATAL: python3 missing; this suite asserted nothing" >&2; exit 3; }

WORK="$(mktemp -d -t plan-agent-steps.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT
# git reports the PHYSICAL path of a repository, so every expected path is built from the physical root.
WORK="$(cd -P "$WORK" && pwd -P)" || { echo "FATAL: cannot resolve $WORK" >&2; exit 2; }
assert_fixture_dir "$WORK"
git_fixture_env "$WORK" || { echo "FATAL: git_fixture_env refused $WORK" >&2; exit 2; }
case "$WORK" in
  *[!A-Za-z0-9_./-]*) echo "FATAL: fixture root $WORK has a character outside [A-Za-z0-9_./-]; PS1 needs a safe <MAIN_ROOT>" >&2; exit 2 ;;
esac

PR=13813
PLANS=knowledge-base/project/plans
SAFE=plugins/soleur/skills/x/scripts/safe.sh
PQ=plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh

# write_file <repo> <relpath> <mode>: stdin -> <repo>/<relpath>
write_file() {
  assert_fixture_dir "$1"
  mkdir -p "$(dirname "$1/$2")" || { echo "FATAL: mkdir for $2" >&2; exit 2; }
  cat > "$1/$2" || { echo "FATAL: write $2" >&2; exit 2; }
  chmod "$3" "$1/$2" || { echo "FATAL: chmod $2" >&2; exit 2; }
}

marked_script() { printf '#!/usr/bin/env bash\n# fixture stub\n# postmerge-safe\nset -euo pipefail\necho stub\n'; }

# new_repo <dir>: a repository whose `main` holds the base tree (stub scripts, a symlink, two old plans).
new_repo() {
  local r="$1"
  assert_fixture_dir "$r"
  mkdir -p "$r" && git -C "$r" init -q -b main || { echo "FATAL: git init $r" >&2; exit 2; }
  marked_script | write_file "$r" "$PQ" 755
  marked_script | write_file "$r" "$SAFE" 755
  marked_script | write_file "$r" scripts/safe-tool.sh 755
  marked_script | write_file "$r" .claude/hooks/safe-hook.sh 755
  marked_script | write_file "$r" apps/tool.sh 755
  printf '#!/usr/bin/env bash\n# fixture stub, no opt-in marker\necho stub\n' | write_file "$r" plugins/soleur/skills/x/scripts/unsafe.sh 755
  printf '#!/usr/bin/env bash\n# fixture stub\nset -euo pipefail\n# postmerge-safe\necho stub\n' | write_file "$r" plugins/soleur/skills/x/scripts/late-marker.sh 755
  ln -s safe-tool.sh "$r/scripts/link.sh" || { echo "FATAL: symlink" >&2; exit 2; }
  printf -- '---\ntitle: old\nbranch: feat-ps4\n---\n# Old\n\n## Post-merge (agent-run)\n\n```bash\ngh pr view 404\n```\n' | write_file "$r" "$PLANS/2026-01-02-ps4-plan.md" 644
  printf -- '---\ntitle: edited\nbranch: feat-ps5\n---\n# Edited\n' | write_file "$r" "$PLANS/2026-01-03-ps5-plan.md" 644
  printf '# Decoy\n\nThe body says\nbranch: feat-ps4\nbut there is no frontmatter.\n' | write_file "$r" "$PLANS/2026-01-04-decoy-plan.md" 644
  printf 'readme\n' | write_file "$r" README.md 644
  git -C "$r" add -A && git -C "$r" commit -q -m base || { echo "FATAL: base commit in $r" >&2; exit 2; }
}

commit_all() { # <repo> <message>
  assert_fixture_dir "$1"
  git -C "$1" add -A && git -C "$1" commit -q -m "$2" || { echo "FATAL: commit '$2' in $1" >&2; exit 2; }
}

head_sha() { assert_fixture_dir "$1"; git -C "$1" rev-parse HEAD; }

# run_sut <cwd> <args...> -> OUT, ERR, RC
run_sut() {
  local d="$1"
  shift
  assert_fixture_dir "$d"
  OUT="$(cd "$d" && bash "$SUT" "$@" 2>"$WORK/sut.err")"
  RC=$?
  ERR="$(cat "$WORK/sut.err" 2>/dev/null)"
}

# step_line <n>: the stdout line whose first field is step=<n> (empty when absent)
step_line() { printf '%s\n' "$OUT" | awk -v k="step=$1" '$1 == k'; }
run_lines() { printf '%s\n' "$OUT" | grep -c '^step=[0-9][0-9]* run ' || true; }

R="$WORK/repo"
assert_fixture_dir "$R"
new_repo "$R"

# ── PS1: this plan's own post-merge block shape, from a detached linked worktree of a --no-ff merge ──
git -C "$R" checkout -q -b feat-ps1 || exit 2
{
  printf -- '---\ntitle: "fixture: ps1"\nbranch: feat-ps1\n---\n\n# PS1 fixture\n\n## Acceptance Criteria\n\n### Post-merge (agent)\n\n'
  printf -- '- [ ] AC15 ran exactly once.\n\n### Post-merge (agent-run, no operator step)\n\nRun this block once.\n\n```bash\n'
  cat <<'BLOCK'
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh list --status approved --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id fixture-apply-1 --pr <N> --rationale "Merge-gate denies now name the bare disarm form, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id fixture-apply-2 --pr <N> --rationale "pkill/pgrep arm skips sink-owned heredoc bodies and gives the bracket hint, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id fixture-apply-3 --pr <N> --rationale "Redaction gate failures name their cause and apply prints its result line, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id fixture-apply-4 --pr <N> --rationale "AP1b and GQ1-GQ5 pin the gate cause and apply stdout, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id fixture-apply-5 --pr <N> --rationale "Phase 7 shard_red line tells the agent to disarm before any edit, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id fixture-apply-6 --pr <N> --rationale "Seat replies capped at 1,500 chars with findings in the run-dir seat file, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id fixture-apply-7 --pr <N> --rationale "postmerge Phase 5.85 runs the agent-run post-merge steps of a plan, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id fixture-apply-8 --pr <N> --rationale "Learning on the 20,000-char skill re-injection cutoff added, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh list --status applied --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
BLOCK
  printf '```\n\nEach apply prints its result line.\n\n## Domain Review\n\nNone.\n'
} | write_file "$R" "$PLANS/2026-12-09-ps1-plan.md" 644
commit_all "$R" "feat: ps1 plan"
git -C "$R" checkout -q main && git -C "$R" merge -q --no-ff -m "Merge feat-ps1" feat-ps1 || { echo "FATAL: ps1 merge" >&2; exit 2; }
PS1_SHA="$(head_sha "$R")" || exit 2
WT="$WORK/wt-ps1"
assert_fixture_dir "$WT"
git -C "$R" worktree add -q --detach "$WT" "$PS1_SHA" || { echo "FATAL: worktree add" >&2; exit 2; }
run_sut "$WT" --merge-sha "$PS1_SHA" --pr "$PR" --list
Q="$R/.soleur/retrospective-proposals"
P1="bash $PQ"
WANT_PS1="plan=$PLANS/2026-12-09-ps1-plan.md
step=1 run $P1 list --status approved --queue-dir $Q
step=2 run $P1 apply --id fixture-apply-1 --pr $PR --rationale \"Merge-gate denies now name the bare disarm form, PR $PR\" --queue-dir $Q
step=3 run $P1 apply --id fixture-apply-2 --pr $PR --rationale \"pkill/pgrep arm skips sink-owned heredoc bodies and gives the bracket hint, PR $PR\" --queue-dir $Q
step=4 run $P1 apply --id fixture-apply-3 --pr $PR --rationale \"Redaction gate failures name their cause and apply prints its result line, PR $PR\" --queue-dir $Q
step=5 run $P1 apply --id fixture-apply-4 --pr $PR --rationale \"AP1b and GQ1-GQ5 pin the gate cause and apply stdout, PR $PR\" --queue-dir $Q
step=6 run $P1 apply --id fixture-apply-5 --pr $PR --rationale \"Phase 7 shard_red line tells the agent to disarm before any edit, PR $PR\" --queue-dir $Q
step=7 run $P1 apply --id fixture-apply-6 --pr $PR --rationale \"Seat replies capped at 1,500 chars with findings in the run-dir seat file, PR $PR\" --queue-dir $Q
step=8 run $P1 apply --id fixture-apply-7 --pr $PR --rationale \"postmerge Phase 5.85 runs the agent-run post-merge steps of a plan, PR $PR\" --queue-dir $Q
step=9 run $P1 apply --id fixture-apply-8 --pr $PR --rationale \"Learning on the 20,000-char skill re-injection cutoff added, PR $PR\" --queue-dir $Q
step=10 run $P1 list --status applied --queue-dir $Q"
assert_eq "0" "$RC" "PS1: exit 0 from a detached linked worktree of the merge (stderr: ${ERR:0:200})"
assert_eq "$WANT_PS1" "$OUT" "PS1: all 10 lines byte-identical after <N> and <MAIN_ROOT> substitution (H1/H2)"
assert_eq "10" "$(run_lines)" "PS1: exactly 10 run lines"

# ── PS2: no added plan and no branch match ──
printf 'more\n' >> "$R/README.md"
commit_all "$R" "chore: no plan"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|no plan found" "$RC|$OUT" "PS2: no added plan and no --branch -> exactly 'no plan found'"
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-nobody
assert_eq "0|no plan found" "$RC|$OUT" "PS2: no added plan and an unmatched --branch -> exactly 'no plan found'"

# ── PS3: the merge adds two plans (one archived) -> many, nothing runs ──
printf -- '---\nbranch: feat-ps3\n---\n## Post-merge (agent-run)\n\n```bash\ngh pr view 31\n```\n' | write_file "$R" "$PLANS/2026-12-01-ps3a-plan.md" 644
printf -- '---\nbranch: feat-ps3b\n---\n## Post-merge (agent-run)\n\n```bash\ngh pr view 32\n```\n' | write_file "$R" "$PLANS/archive/20261201-000000-ps3b-plan.md" 644
commit_all "$R" "feat: two plans"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps4
assert_eq "0|many: $PLANS/2026-12-01-ps3a-plan.md $PLANS/archive/20261201-000000-ps3b-plan.md" "$RC|$OUT" \
  "PS3: two added plans -> exactly 'many: <paths>' even when --branch matches an older plan"
assert_eq "0" "$(run_lines)" "PS3: no run line when the lookup is ambiguous"

# ── PS4: no added plan, one frontmatter branch: match (the decoy names it only in its body) ──
printf 'again\n' >> "$R/README.md"
commit_all "$R" "chore: no plan again"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps4
assert_eq "0|plan=$PLANS/2026-01-02-ps4-plan.md
step=1 run gh pr view 404" "$RC|$OUT" "PS4: fallback selects the one plan whose leading frontmatter carries branch: feat-ps4"
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps3
assert_eq "0|plan=$PLANS/2026-12-01-ps3a-plan.md
step=1 run gh pr view 31" "$RC|$OUT" "PS4: the fallback reads the merge tree, so an earlier-added plan is found by branch"
printf -- '---\nbranch: "feat-ps3"\n---\n# second claimant\n' | write_file "$R" "$PLANS/2026-12-02-ps3-dup-plan.md" 644
commit_all "$R" "feat: duplicate branch claimant"
printf 'third\n' >> "$R/README.md"
commit_all "$R" "chore: no plan, duplicate branch in tree"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps3
assert_eq "0|many: $PLANS/2026-12-01-ps3a-plan.md $PLANS/2026-12-02-ps3-dup-plan.md" "$RC|$OUT" \
  "PS4: two frontmatter claimants of one branch (one quoted) -> many"

# ── PS5: an EDITED plan does not count; the added one is selected; an archived (moved) plan is an ADD ──
printf '\n## Post-merge (agent-run)\n\n```bash\ngh pr view 55\n```\n' >> "$R/$PLANS/2026-01-03-ps5-plan.md"
printf -- '---\nbranch: other\n---\n## Post-merge (agent-run)\n\n```bash\ngh pr view 56\n```\n' | write_file "$R" "$PLANS/2026-12-05-ps5-new-plan.md" 644
commit_all "$R" "feat: edit one plan, add another"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps5
assert_eq "0|plan=$PLANS/2026-12-05-ps5-new-plan.md
step=1 run gh pr view 56" "$RC|$OUT" "PS5: the added plan wins over the edited plan that carries the PR's branch"
printf '\nmore text\n' >> "$R/$PLANS/2026-01-03-ps5-plan.md"
commit_all "$R" "docs: edit only"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|no plan found" "$RC|$OUT" "PS5: a merge that only EDITS a plan has no added plan"
git -C "$R" mv "$R/$PLANS/2026-12-05-ps5-new-plan.md" "$R/$PLANS/archive/20261205-000000-ps5-new-plan.md" || exit 2
commit_all "$R" "chore: archive"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$PLANS/archive/20261205-000000-ps5-new-plan.md
step=1 run gh pr view 56" "$RC|$OUT" "PS5: an archived plan (a rename, listed as an ADD under --no-renames) is selected"

# ── PS6-PS12: one classification plan, one step per row ──
# label <TAB> expected verdict (`run` = run with <N> substituted) <TAB> step line
CLASS_ROWS="$(cat <<'TSV'
PS6 gh workflow run	skipped=not-allowlisted	gh workflow run x.yml
PS6 terraform apply	skipped=not-allowlisted	terraform apply
PS6 python3 interpreter	skipped=not-allowlisted	python3 scripts/safe-tool.sh
PS6 bash -c	skipped=not-allowlisted	bash -c ls
PS6 bare bash	skipped=not-allowlisted	bash
PS6 path outside plugins/scripts/.claude	skipped=not-allowlisted	bash apps/tool.sh
PS6 dot-slash path	skipped=not-allowlisted	./scripts/safe-tool.sh
PS6 env assignment prefix	skipped=not-allowlisted	FOO=bar gh pr view 1
PS6 gh pr merge	skipped=not-allowlisted	gh pr merge 1
PS6 gh secret list	skipped=not-allowlisted	gh secret list
PS6 gh global flag before the group	skipped=not-allowlisted	gh -R a/b pr view 1
PS6 git push	skipped=not-allowlisted	git push origin main
PS6 git -c before the verb	skipped=not-allowlisted	git -c core.pager=less log
PS6 git diff --output	skipped=not-allowlisted	git diff --output=x.txt HEAD
PS6 git diff --output abbreviated	skipped=not-allowlisted	git diff --outp=x.txt HEAD
PS6 git grep -O pager	skipped=not-allowlisted	git grep -Oless foo
PS6 git diff --no-index	skipped=not-allowlisted	git diff --no-index a b
PS6 git log read	run	git log --oneline -1
PS6 gh pr view read	run	gh pr view <N> --json state,number
PS6 gh issue list read	run	gh issue list --label bug
PS6 gh pr checks read	run	gh pr checks <N>
PS6 bash marked plugins script	run	bash plugins/soleur/skills/x/scripts/safe.sh list --pr <N>
PS6 direct marked plugins script	run	plugins/soleur/skills/x/scripts/safe.sh list
PS6 direct marked scripts/ tool	run	scripts/safe-tool.sh
PS6 bash marked .claude hook	run	bash .claude/hooks/safe-hook.sh check
PS6 quoted rationale with commas	run	bash plugins/soleur/skills/x/scripts/safe.sh apply --rationale "a, b, PR <N>"
PS7 unresolved placeholder	skipped=unresolved-placeholder	bash plugins/soleur/skills/x/scripts/safe.sh list --id <SOME_VALUE>
PS7 lowercase placeholder	skipped=unresolved-placeholder	gh pr view <merge-sha>
PS8 metachar ;	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list; terraform apply
PS8 metachar &	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list & terraform apply
PS8 metachar |	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list | sh
PS8 metachar $	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list $HOME
PS8 metachar backtick	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list `id`
PS8 metachar <	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list < in.txt
PS8 metachar >	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list > out.txt
PS8 metachar (	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list (x
PS8 metachar )	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list x)
PS8 metachar after a substituted placeholder	skipped=metachar	gh pr view <N>; terraform apply
PS8 brace expansion	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh {--ap,--x}ply
PS8 glob *	skipped=metachar	bash plugins/soleur/skills/x/scripts/*.sh
PS8 glob ?	skipped=metachar	bash plugins/soleur/skills/x/scripts/saf?.sh
PS8 glob [	skipped=metachar	bash plugins/soleur/skills/x/scripts/[s]afe.sh
PS8 tilde	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list ~
PS8 backslash	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh --ap\ply
PS9 unmarked script	skipped=not-marked	bash plugins/soleur/skills/x/scripts/unsafe.sh list
PS9 unmarked script called directly	skipped=not-marked	plugins/soleur/skills/x/scripts/unsafe.sh list
PS9 marker below the header	skipped=not-marked	bash plugins/soleur/skills/x/scripts/late-marker.sh
PS10 symlinked script	skipped=not-in-tree	bash scripts/link.sh
PS10 dot-dot path	skipped=not-in-tree	bash plugins/../scripts/safe-tool.sh
PS10 absent script	skipped=not-in-tree	bash plugins/soleur/skills/x/scripts/absent.sh
PS10 directory	skipped=not-in-tree	bash plugins/soleur/skills/x/scripts
PS10 empty path segment	skipped=not-in-tree	bash plugins//soleur/skills/x/scripts/safe.sh
PS11 refused --apply	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run --apply
PS11 refused --yes	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run --yes
PS11 refused -y	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run -y
PS11 refused --force	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run --force
PS11 refused --confirm	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run --confirm
PS11 refused --execute	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run --execute
PS11 refused --prd	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run --prd
PS11 refused --force=1	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run --force=1
PS11 refused quote-split --apply	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run --ap"ply"
PS11 refused bundled -qy	skipped=refused-flag	bash plugins/soleur/skills/x/scripts/safe.sh run -qy
PS12 gh api read	run	gh api repos/x/y
PS12 gh api read with --jq	run	gh api repos/x/y/pulls/<N> --jq .state
PS12 gh api -f	skipped=not-allowlisted	gh api repos/x/y -f a=b
PS12 gh api -F	skipped=not-allowlisted	gh api repos/x/y -F a=b
PS12 gh api --field	skipped=not-allowlisted	gh api repos/x/y --field a=b
PS12 gh api --raw-field	skipped=not-allowlisted	gh api repos/x/y --raw-field a=b
PS12 gh api --input	skipped=not-allowlisted	gh api repos/x/y --input body.json
PS12 gh api --method	skipped=not-allowlisted	gh api repos/x/y --method POST
PS12 gh api -X	skipped=not-allowlisted	gh api repos/x/y -X POST
PS12 gh api graphql	skipped=not-allowlisted	gh api graphql
PS12 gh api attached -XPOST	skipped=not-allowlisted	gh api -XPOST repos/x/y
PS12 gh api attached -fa=b	skipped=not-allowlisted	gh api repos/x/y -fa=b
PS12 gh api --method=POST	skipped=not-allowlisted	gh api repos/x/y --method=POST
PS12 gh api bare	skipped=not-allowlisted	gh api
TSV
)"
CPLAN="$PLANS/2026-12-06-class-plan.md"
{
  printf -- '---\nbranch: feat-class\n---\n# Class\n\n## Post-merge (agent-run, no operator step)\n\n```bash\n# a comment line is not a step\n\n'
  while IFS=$'\t' read -r _label _want step; do printf '%s\n' "$step"; done <<<"$CLASS_ROWS"
  # continuation join, unbalanced quote, control character (tab)
  printf 'bash plugins/soleur/skills/x/scripts/safe.sh list \\\n    --status approved\n'
  printf 'bash plugins/soleur/skills/x/scripts/safe.sh list "x\n'
  printf 'bash plugins/soleur/skills/x/scripts/safe.sh list\tx\n'
  printf '```\n'
} | write_file "$R" "$CPLAN" 644
commit_all "$R" "feat: class plan"
CLASS_SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR" --list
assert_eq "0" "$RC" "PS6-PS12: the classification plan exits 0 (stderr: ${ERR:0:200})"
assert_eq "plan=$CPLAN" "$(printf '%s\n' "$OUT" | head -n 1)" "PS6-PS12: the first line names the selected plan"
i=0
while IFS=$'\t' read -r label want step; do
  i=$((i + 1))
  if [ "$want" = run ]; then exp="step=$i run ${step//<N>/$PR}"; else exp="step=$i $want"; fi
  assert_eq "$exp" "$(step_line "$i")" "$label"
done <<<"$CLASS_ROWS"
N_TABLE=$i
assert_eq "step=$((N_TABLE + 1)) run bash $SAFE list --status approved" "$(step_line $((N_TABLE + 1)))" \
  "steps: a backslash continuation is joined into one step"
assert_eq "step=$((N_TABLE + 2)) skipped=unbalanced-quote" "$(step_line $((N_TABLE + 2)))" "steps: an unbalanced quote is skipped"
assert_eq "step=$((N_TABLE + 3)) skipped=metachar" "$(step_line $((N_TABLE + 3)))" "PS8 control character (tab)"
assert_eq "$((N_TABLE + 4))" "$(printf '%s\n' "$OUT" | grep -c .)" \
  "steps: one line per step plus the plan line (comment and blank fence lines are not steps)"

# PS10: a script whose working copy differs from the merge tree is not the reviewed script
MOD_N="$(awk -F'\t' '$1 == "PS6 bash marked plugins script" { print NR }' <<<"$CLASS_ROWS")"
printf 'echo locally modified\n' >> "$R/$SAFE"
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR" --list
assert_eq "step=$MOD_N skipped=not-in-tree" "$(step_line "$MOD_N")" "PS10: a locally modified working copy of a marked script is not-in-tree"
git -C "$R" checkout -q -- "$SAFE" || exit 2

# ── PS7b / PS7c: <MAIN_ROOT> outside [A-Za-z0-9_./-]+, or no main checkout root ──
SP="$WORK/main root"
new_repo "$SP"
printf -- '---\nbranch: feat-ps7b\n---\n## Post-merge (agent-run)\n\n```bash\nbash %s list --queue-dir <MAIN_ROOT>/q\nbash %s list\n```\n' "$SAFE" "$SAFE" \
  | write_file "$SP" "$PLANS/2026-12-07-ps7b-plan.md" 644
commit_all "$SP" "feat: ps7b"
SHA="$(head_sha "$SP")" || exit 2
run_sut "$SP" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$PLANS/2026-12-07-ps7b-plan.md
step=1 skipped=unsafe-main-root
step=2 run bash $SAFE list" "$RC|$OUT" "PS7b: a main root with a space skips only the step that names <MAIN_ROOT>"
SEP_WT="$WORK/sepwt"
assert_fixture_dir "$SEP_WT"
git init -q -b main --separate-git-dir="$WORK/sep.git" "$SEP_WT" || { echo "FATAL: separate-git-dir init" >&2; exit 2; }
marked_script | write_file "$SEP_WT" "$SAFE" 755
printf -- '---\nbranch: feat-ps7c\n---\n## Post-merge (agent-run)\n\n```bash\nbash %s list --queue-dir <MAIN_ROOT>/q\n```\n' "$SAFE" \
  | write_file "$SEP_WT" "$PLANS/2026-12-07-ps7c-plan.md" 644
printf 'x\n' | write_file "$SEP_WT" README.md 644
git -C "$SEP_WT" add README.md && git -C "$SEP_WT" commit -q -m root || exit 2
commit_all "$SEP_WT" "feat: ps7c"
SHA="$(head_sha "$SEP_WT")" || exit 2
run_sut "$SEP_WT" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$PLANS/2026-12-07-ps7c-plan.md
step=1 skipped=unsafe-main-root" "$RC|$OUT" "PS7c: a git dir not named .git yields no main root, so the step is skipped"

# ── PS13: fail closed ──
printf -- '---\nbranch: feat-ps13\n---\n## Post-merge (agent-run)\n\n```bash\ngh pr view 1\n\n## Later\n' | write_file "$R" "$PLANS/2026-12-08-ps13a-plan.md" 644
commit_all "$R" "feat: unterminated fence"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "PS13: an unterminated fence exits non-zero with empty stdout"
printf -- '---\nbranch: feat-ps13b\n---\n## Post-merge (agent-run)\n\n```bash\ngh pr view 1\ngh pr view 2 \\\n```\n' | write_file "$R" "$PLANS/2026-12-08-ps13b-plan.md" 644
commit_all "$R" "feat: dangling continuation"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "PS13: a continuation that runs into the closing fence exits non-zero with empty stdout"
# A git that fails mid-classification (ls-tree) after a runnable step was already classified.
SHIM="$WORK/shim"
assert_fixture_dir "$SHIM"
mkdir -p "$SHIM" || exit 2
REAL_GIT="$(command -v git)" || exit 2
export REAL_GIT
printf '#!/usr/bin/env bash\ncase " $* " in *" ls-tree "*) echo "shim: ls-tree refused" >&2; exit 128 ;; esac\nexec "$REAL_GIT" "$@"\n' > "$SHIM/git"
chmod 755 "$SHIM/git" || exit 2
OLD_PATH="$PATH"
PATH="$SHIM:$PATH"
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR" --list
PATH="$OLD_PATH"
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "PS13: a git failure inside classification exits non-zero with no partial output"
run_sut "$R" --merge-sha 0123456789abcdef0123456789abcdef01234567 --pr "$PR" --list
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "PS13: a merge sha that is not a commit exits non-zero"
ROOT_SHA="$(git -C "$R" rev-list --max-parents=0 HEAD)" || exit 2
run_sut "$R" --merge-sha "$ROOT_SHA" --pr "$PR" --list
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "PS13: a root commit (no first parent to diff against) exits non-zero"
run_sut "$R" --merge-sha "$CLASS_SHA" --pr 12a --list
assert_eq "2|" "$RC|$OUT" "PS13: a non-numeric --pr is a usage error (exit 2)"
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR"
assert_eq "2|" "$RC|$OUT" "PS13: without --list it is a usage error (exit 2)"
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR" --list --branch 'a b'
assert_eq "2|" "$RC|$OUT" "PS13: a --branch outside [A-Za-z0-9._/-] is a usage error (exit 2)"

# ── PS14: heading matching ──
{
  printf -- '---\nbranch: feat-ps14\n---\n# PS14\n\n## Post-merge (automated)\n\n```bash\ngh pr view 1\n```\n\n'
  printf '## Post-merge (operator)\n\n```bash\ngh pr view 2\n```\n\n```text\n### Post-merge (agent-run) inside a fence is not a heading\n```\n\n```bash\ngh pr view 3\n```\n\n'
  printf '### Post-merge (agent-run, no operator step)\n\n```text\ngh pr view 99\n```\n\n```sh\ngh pr view 98\n```\n\n```bash\ngh pr view 4\n```\n\n'
  printf '## Next section\n\n```bash\ngh pr view 5\n```\n\n#### POST-MERGE checks, AGENT-RUN\n\n```bash\ngh pr view 6\n```\n'
} | write_file "$R" "$PLANS/2026-12-08-ps14-plan.md" 644
commit_all "$R" "feat: ps14"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$PLANS/2026-12-08-ps14-plan.md
step=1 run gh pr view 4
step=2 run gh pr view 6" "$RC|$OUT" \
  "PS14: only bash fences under agent-run headings (case-insensitive); automated, operator, in-fence headings and non-bash fences ignored"
printf -- '---\nbranch: feat-none\n---\n# No agent-run section\n\n## Post-merge (operator)\n\n```bash\ngh pr view 1\n```\n' | write_file "$R" "$PLANS/2026-12-08-none-plan.md" 644
commit_all "$R" "feat: no agent-run section"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$PLANS/2026-12-08-none-plan.md
none" "$RC|$OUT" "PS14: a plan without an agent-run section prints 'none'"

# ── PS15: every matched section is classified, not only the first ──
{
  printf -- '---\nbranch: feat-ps15\n---\n# PS15\n\n### Post-merge (agent-run, no operator step)\n\n```bash\ngh pr view 7\n```\n\n## Other\n\ntext\n\n'
  printf '### Post-merge (agent-run) part two\n\n#### a deeper subsection stays inside\n\n```bash\nterraform apply\ngh pr view 8\n```\n'
} | write_file "$R" "$PLANS/2026-12-08-ps15-plan.md" 644
commit_all "$R" "feat: ps15"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$PLANS/2026-12-08-ps15-plan.md
step=1 run gh pr view 7
step=2 skipped=not-allowlisted
step=3 run gh pr view 8" "$RC|$OUT" "PS15: the second agent-run section's terraform apply is skipped=not-allowlisted"

print_results 109
