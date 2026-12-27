#!/usr/bin/env bash
# Suite for postmerge/scripts/plan-agent-steps.sh (P7 of the r13707 retro, plan decisions D5, D5-amend,
# D5-script; Guard 4 "postmerge runs only classifier-approved, opt-in plan steps").
#
# PROPERTY. The classifier prints `step=<n> run <cmd>` only for a plan line that, after `<N>` and
# `<MAIN_ROOT>` substitution, carries no other placeholder, no metacharacter and no refused flag, and is
# a call of a regular, in-tree, `# postmerge-safe`-marked script under plugins/, scripts/ or .claude/
# with a subcommand that script allows (R-S1: no gh or git arm). --list executes nothing; --run execs
# exactly the `run` steps as argv arrays (R-585). Any internal error exits non-zero with no `run` line
# on stdout (fail closed). The plan is found from the merge's own diff (plans it ADDED, renames
# excluded, R-LOOKUP) first, and by the `branch:` key of a plan's leading frontmatter only when the
# merge added none.
#
# ROWS (plan Test Scenarios, amended by the R-S1/R-585 review rulings): PS1 this plan's own post-merge
# block shape, run from a detached linked worktree, all 10 lines asserted byte-identical after
# substitution (H1/H2); PS2 no plan; PS3 many added plans; PS4 `branch:` fallback (kept: R-S1 keeps the
# lookup); PS5 an edited plan does not count, nor a renamed, archived or moved-and-rewritten earlier
# plan, while a plan created and archived inside one PR does (R-LOOKUP); PS6
# not-allowlisted commands; PS7/PS7b/PS7c placeholders and an unsafe or missing main root; PS8 one row
# per refused metacharacter; PS9 unmarked scripts; PS10 symlink, `..`, absent, directory and locally
# modified scripts; PS11 refused flags; PS13 fail closed (unterminated fence, dangling continuation, a
# failing git, bad arguments); PS14 heading matching and the prose-only section; PS15 every matched
# section is classified; PS16 verb-not-allowed in --list and --run; PS17 the marker census (--census,
# the classifier's own predicate); PS18 --run argv fidelity, printed commands and prefixed child output;
# PS19 (SEC-1) apply pinned to <MAIN_ROOT>'s queue and the merged PR; PS20 the SKILL.md Phase 5.85 wire.
# Skip lines carry the step's command (AN-1); Q-2 trailing comments; SEC-3 control characters in a plan
# path; PAT-5 --help and named usage errors.
#
# FIXTURES are synthesized (cq-test-fixtures-synthesized-only): scratch git repositories under one
# mktemp root, environment scrubbed by git_fixture_env, with stub scripts that carry or lack the marker.
# Nothing here reads the real plan or runs the real proposal-queue.sh; only PS17 reads the real repository
# (a read-only `git grep` census).
#
# Run via:  bash plugins/soleur/skills/postmerge/test/plan-agent-steps.test.sh
# shellcheck disable=SC2016,SC2015  # SC2016: fixture plans carry literal markdown backticks and placeholders; SC2015: every
#   `a && b || { FATAL; exit; }` is meant to abort when EITHER step fails.
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)" || { echo "FATAL: cannot resolve the suite dir" >&2; exit 2; }
SUT="$SCRIPT_DIR/../scripts/plan-agent-steps.sh"

# PAT-2: the EXIT trap is set BEFORE sourcing test-helpers.sh, which composes its sandbox cleanup with it
# (a trap set after the source would replace that cleanup and leak the sandbox, the #8644 class).
WORK=""
_pas_cleanup() {
  [ -n "${WORK:-}" ] || return 0
  assert_fixture_dir "$WORK"
  rm -rf "$WORK"
}
trap _pas_cleanup EXIT
# shellcheck source=../../../test/test-helpers.sh
source "$SCRIPT_DIR/../../../test/test-helpers.sh"
# test-helpers.sh turns errexit on; every SUT run here is EXPECTED to exit non-zero in some rows, and each
# such rc is captured and asserted, so errexit is off again (nounset and pipefail stay on).
set +e

command -v python3 >/dev/null 2>&1 || { echo "FATAL: python3 missing; this suite asserted nothing" >&2; exit 3; }

WORK="$(mktemp -d -t plan-agent-steps.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
# git reports the PHYSICAL path of a repository, so every expected path is built from the physical root.
WORK="$(cd -P "$WORK" && pwd -P)" || { echo "FATAL: cannot resolve $WORK" >&2; exit 2; }
assert_fixture_dir "$WORK"
# PS17 census, read from the real repository BEFORE git_fixture_env scopes git to the fixture root. It is the
# SUT's own --census (the classifier's header predicate over every tracked file), not a second regex.
REPO_TOP="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)" || { echo "FATAL: cannot resolve the repo root" >&2; exit 2; }
assert_fixture_dir "$REPO_TOP"
CENSUS="$(cd "$REPO_TOP" && bash "$SUT" --census 2>"$WORK/census.err")"
CENSUS_RC=$?
CENSUS_ERR="$(cat "$WORK/census.err" 2>/dev/null)"
SKILL_MD="$SCRIPT_DIR/../SKILL.md"
git_fixture_env "$WORK" ||{ echo "FATAL: git_fixture_env refused $WORK" >&2; exit 2; }
case "$WORK" in
  *[!A-Za-z0-9_./-]*) echo "FATAL: fixture root $WORK has a character outside [A-Za-z0-9_./-]; PS1 needs a safe <MAIN_ROOT>" >&2; exit 2 ;;
esac

PR=13813
FIXTURE_PLANS=knowledge-base/project/plans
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

# pq_stub: the proposal-queue.sh stand-in. It prints each argv word bracketed, its HEADLESS_MODE and whether stdin
# held data, appends its argv to <queue-dir>/queue.jsonl when given one, and exits 3 on --fail. Every marker line in
# this suite sits inside a printf, never in this file's own header, so the suite stays out of the PS17 census.
# It prints `step=99 rc=0` too: --run prefixes child output, so a step cannot forge a result line.
pq_stub() {
  printf '%s\n' '#!/usr/bin/env bash' '# fixture stub of proposal-queue.sh' '# postmerge-safe'
  cat <<'STUB'
set -uo pipefail
q="" prev="" rc=0
for a in "$@"; do
  printf 'argv=[%s]\n' "$a"
  [ "$prev" = --queue-dir ] && q="$a"
  [ "$a" = --fail ] && rc=3
  prev="$a"
done
printf 'HEADLESS_MODE=%s\n' "${HEADLESS_MODE:-unset}"
if IFS= read -r _; then echo stdin=data; else echo stdin=eof; fi
[ -z "$q" ] || printf '%s\n' "$*" >> "$q/queue.jsonl"
echo 'step=99 rc=0'
printf 'no trailing newline'
exit "$rc"
STUB
}

# new_repo <dir>: a repository whose `main` holds the base tree (stub scripts, a symlink, two old plans).
new_repo() {
  local r="$1"
  assert_fixture_dir "$r"
  mkdir -p "$r" && git -C "$r" init -q -b main || { echo "FATAL: git init $r" >&2; exit 2; }
  pq_stub | write_file "$r" "$PQ" 755
  marked_script | write_file "$r" "$SAFE" 755
  marked_script | write_file "$r" scripts/safe-tool.sh 755
  marked_script | write_file "$r" .claude/hooks/safe-hook.sh 755
  marked_script | write_file "$r" apps/tool.sh 755
  printf '#!/usr/bin/env bash\n# fixture stub, no opt-in marker\necho stub\n' | write_file "$r" plugins/soleur/skills/x/scripts/unsafe.sh 755
  printf '#!/usr/bin/env bash\n# fixture stub\nset -euo pipefail\n# postmerge-safe\necho stub\n' | write_file "$r" plugins/soleur/skills/x/scripts/late-marker.sh 755
  printf '#!/usr/bin/env bash\n# fixture stub\n  \t# postmerge-safe\necho stub\n' | write_file "$r" plugins/soleur/skills/x/scripts/indented-marker.sh 755
  ln -s safe-tool.sh "$r/scripts/link.sh" || { echo "FATAL: symlink" >&2; exit 2; }
  printf -- '---\ntitle: old\nbranch: feat-ps4\n---\n# Old\n\n### Post-merge (agent-run)\n\n```bash\nbash %s show --id 404\n```\n' "$PQ" | write_file "$r" "$FIXTURE_PLANS/2026-01-02-ps4-plan.md" 644
  printf -- '---\ntitle: edited\nbranch: feat-ps5\n---\n# Edited\n' | write_file "$r" "$FIXTURE_PLANS/2026-01-03-ps5-plan.md" 644
  printf '# Decoy\n\nThe body says\nbranch: feat-ps4\nbut there is no frontmatter.\n' | write_file "$r" "$FIXTURE_PLANS/2026-01-04-decoy-plan.md" 644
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
} | write_file "$R" "$FIXTURE_PLANS/2026-12-09-ps1-plan.md" 644
commit_all "$R" "feat: ps1 plan"
git -C "$R" checkout -q main && git -C "$R" merge -q --no-ff -m "Merge feat-ps1" feat-ps1 || { echo "FATAL: ps1 merge" >&2; exit 2; }
PS1_SHA="$(head_sha "$R")" || exit 2
WT="$WORK/wt-ps1"
assert_fixture_dir "$WT"
git -C "$R" worktree add -q --detach "$WT" "$PS1_SHA" || { echo "FATAL: worktree add" >&2; exit 2; }
run_sut "$WT" --merge-sha "$PS1_SHA" --pr "$PR" --list
Q="$R/.soleur/retrospective-proposals"
P1="bash $PQ"
WANT_PS1="plan=$FIXTURE_PLANS/2026-12-09-ps1-plan.md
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
printf -- '---\nbranch: feat-ps3\n---\n### Post-merge (agent-run)\n\n```bash\nbash %s show --id 31\n```\n' "$PQ" | write_file "$R" "$FIXTURE_PLANS/2026-12-01-ps3a-plan.md" 644
printf -- '---\nbranch: feat-ps3b\n---\n### Post-merge (agent-run)\n\n```bash\nbash %s show --id 32\n```\n' "$PQ" | write_file "$R" "$FIXTURE_PLANS/archive/20261201-000000-ps3b-plan.md" 644
commit_all "$R" "feat: two plans"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps4
assert_eq "0|many: $FIXTURE_PLANS/2026-12-01-ps3a-plan.md $FIXTURE_PLANS/archive/20261201-000000-ps3b-plan.md" "$RC|$OUT" \
  "PS3: two added plans -> exactly 'many: <paths>' even when --branch matches an older plan"
assert_eq "0" "$(run_lines)" "PS3: no run line when the lookup is ambiguous"

# ── PS4: no added plan, one frontmatter branch: match (the decoy names it only in its body) ──
printf 'again\n' >> "$R/README.md"
commit_all "$R" "chore: no plan again"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps4
assert_eq "0|plan=$FIXTURE_PLANS/2026-01-02-ps4-plan.md
step=1 run bash $PQ show --id 404" "$RC|$OUT" "PS4: fallback selects the one plan whose leading frontmatter carries branch: feat-ps4"
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps3
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-01-ps3a-plan.md
step=1 run bash $PQ show --id 31" "$RC|$OUT" "PS4: the fallback reads the merge tree, so an earlier-added plan is found by branch"
printf -- '---\nbranch: "feat-ps3"\n---\n# second claimant\n' | write_file "$R" "$FIXTURE_PLANS/2026-12-02-ps3-dup-plan.md" 644
commit_all "$R" "feat: duplicate branch claimant"
printf 'third\n' >> "$R/README.md"
commit_all "$R" "chore: no plan, duplicate branch in tree"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps3
assert_eq "0|many: $FIXTURE_PLANS/2026-12-01-ps3a-plan.md $FIXTURE_PLANS/2026-12-02-ps3-dup-plan.md" "$RC|$OUT" \
  "PS4: two frontmatter claimants of one branch (one quoted) -> many"

# ── PS5: an EDITED plan does not count; the added one is selected; an archived (moved) plan is an ADD ──
printf '\n### Post-merge (agent-run)\n\n```bash\nbash %s show --id 55\n```\n' "$PQ" >> "$R/$FIXTURE_PLANS/2026-01-03-ps5-plan.md"
printf -- '---\nbranch: other\n---\n### Post-merge (agent-run)\n\n```bash\nbash %s show --id 56\n```\n' "$PQ" | write_file "$R" "$FIXTURE_PLANS/2026-12-05-ps5-new-plan.md" 644
commit_all "$R" "feat: edit one plan, add another"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list --branch feat-ps5
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-05-ps5-new-plan.md
step=1 run bash $PQ show --id 56" "$RC|$OUT" "PS5: the added plan wins over the edited plan that carries the PR's branch"
printf '\nmore text\n' >> "$R/$FIXTURE_PLANS/2026-01-03-ps5-plan.md"
commit_all "$R" "docs: edit only"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|no plan found" "$RC|$OUT" "PS5: a merge that only EDITS a plan has no added plan"
# R-LOOKUP: renames are detected (-M) and excluded, so a merge that only moves an EARLIER PR's plan never re-runs it
# under the new PR number; a heavily edited move (which -M sees as delete + add) is dropped by the archive-name rule.
git -C "$R" mv "$R/$FIXTURE_PLANS/2026-12-05-ps5-new-plan.md" "$R/$FIXTURE_PLANS/2026-12-05-ps5-renamed-plan.md" || exit 2
commit_all "$R" "chore: rename a plan"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|no plan found" "$RC|$OUT" "PS5: a pure rename of an earlier plan (outside archive/) is not an add (-M)"
git -C "$R" mv "$R/$FIXTURE_PLANS/2026-12-05-ps5-renamed-plan.md" "$R/$FIXTURE_PLANS/archive/20261205-000000-ps5-renamed-plan.md" || exit 2
commit_all "$R" "chore: archive"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|no plan found" "$RC|$OUT" "PS5: a merge that only archives an earlier PR's plan selects nothing (R-LOOKUP)"
git -C "$R" mv "$R/$FIXTURE_PLANS/2026-01-03-ps5-plan.md" "$R/$FIXTURE_PLANS/archive/20261205-130000-2026-01-03-ps5-plan.md" || exit 2
printf -- '---\ntitle: rewritten while archiving\n---\n# Entirely new body\n\nNothing of the old text survives here, so rename\ndetection cannot pair it with its source.\n\n### Post-merge (agent-run)\n\n```bash\nbash %s show --id 57\n```\n\nClosing prose that is also new.\n' "$PQ" \
  > "$R/$FIXTURE_PLANS/archive/20261205-130000-2026-01-03-ps5-plan.md" || exit 2
commit_all "$R" "chore: archive and rewrite"
SHA="$(head_sha "$R")" || exit 2
assert_eq "A" "$(git -C "$R" diff --name-status -M "$SHA^1" "$SHA" -- "$FIXTURE_PLANS/archive" | cut -c1)" \
  "PS5 precondition: the heavily edited move is an ADD even under -M"
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|no plan found" "$RC|$OUT" "PS5: a moved-and-heavily-edited plan is excluded (plans/<name> exists at <sha>^1)"
git -C "$R" checkout -q -b feat-ps5c || exit 2
printf -- '---\nbranch: feat-ps5c\n---\n### Post-merge (agent-run)\n\n```bash\nbash %s show --id 58\n```\n' "$PQ" | write_file "$R" "$FIXTURE_PLANS/2026-12-05-ps5c-plan.md" 644
commit_all "$R" "feat: ps5c plan"
git -C "$R" mv "$R/$FIXTURE_PLANS/2026-12-05-ps5c-plan.md" "$R/$FIXTURE_PLANS/archive/20261205-140000-2026-12-05-ps5c-plan.md" || exit 2
commit_all "$R" "chore: archive ps5c inside its own PR"
git -C "$R" checkout -q main && git -C "$R" merge -q --no-ff -m "Merge feat-ps5c" feat-ps5c || { echo "FATAL: ps5c merge" >&2; exit 2; }
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$FIXTURE_PLANS/archive/20261205-140000-2026-12-05-ps5c-plan.md
step=1 run bash $PQ show --id 58" "$RC|$OUT" "PS5: a plan created and archived inside one PR is still selected"

# ── PS6-PS11: one classification plan, one step per row ──
# label <TAB> expected verdict (`run` = run with <N> substituted) <TAB> step line
CLASS_ROWS="$(cat <<'TSV'
PS6 terraform apply	skipped=not-allowlisted	terraform apply
PS6 python3 interpreter	skipped=not-allowlisted	python3 scripts/safe-tool.sh
PS6 bash -c	skipped=not-allowlisted	bash -c ls
PS6 bare bash	skipped=not-allowlisted	bash
PS6 path outside plugins/scripts/.claude	skipped=not-allowlisted	bash apps/tool.sh
PS6 dot-slash path	skipped=not-allowlisted	./scripts/safe-tool.sh
PS6 env assignment prefix	skipped=not-allowlisted	FOO=bar gh pr view 1
PS6 bash marked plugins script	run	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh list --pr <N>
PS6 direct marked plugins script	run	plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh show --id x
PS6 quoted rationale with commas	run	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --rationale "a, b, PR <N>" --pr <N> --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
PS19 SEC-1 apply into another queue dir	skipped=arg-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id v --pr <N> --rationale x --queue-dir /var/tmp/elsewhere
PS19 SEC-1 apply under another PR number	skipped=arg-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id v --pr 1 --rationale x --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
PS19 SEC-1 apply with no --queue-dir	skipped=arg-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id v --pr <N> --rationale x
PS19 SEC-1 apply with no --pr	skipped=arg-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id v --rationale x --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
PS19 SEC-1 apply with a second --queue-dir	skipped=arg-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id v --pr <N> --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals --queue-dir /var/tmp/elsewhere
PS19 SEC-1 apply with a second --pr	skipped=arg-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id v --pr <N> --pr 1 --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
PS19 SEC-1 apply escaping the main root	skipped=arg-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id v --pr <N> --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals/../../x
PS19 SEC-1 apply with a --queue-dir= form	skipped=arg-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id v --pr <N> --queue-dir=<MAIN_ROOT>/.soleur/retrospective-proposals
PS9 indented header marker counts as marked	skipped=verb-not-allowed	bash plugins/soleur/skills/x/scripts/indented-marker.sh list
PS6 quoted glob characters	run	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh show --q "a*b?" --r '[x]'
PS6 R-S1 gh read verb is not allowlisted	skipped=not-allowlisted	gh pr view <N> --json state
PS6 R-S1 git read verb is not allowlisted	skipped=not-allowlisted	git log --oneline -1
PS6 verb decide	skipped=verb-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh decide --id r1 --decision approve
PS6 verb enqueue	skipped=verb-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh enqueue --id r1
PS6 no subcommand	skipped=verb-not-allowed	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh
PS6 marked script with no SUBCOMMANDS entry	skipped=verb-not-allowed	bash plugins/soleur/skills/x/scripts/safe.sh list --pr <N>
PS6 marked scripts/ tool with no entry	skipped=verb-not-allowed	scripts/safe-tool.sh list
PS6 marked .claude hook with no entry	skipped=verb-not-allowed	bash .claude/hooks/safe-hook.sh check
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
PS8 metachar after a substituted placeholder	skipped=metachar	bash plugins/soleur/skills/x/scripts/safe.sh list <N>; terraform apply
PS8 metachar $ inside quotes	skipped=metachar	bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh list "$HOME"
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
TSV
)"
CPLAN="$FIXTURE_PLANS/2026-12-06-class-plan.md"
{
  printf -- '---\nbranch: feat-class\n---\n# Class\n\n### Post-merge (agent-run, no operator step)\n\n```bash\n# a comment line is not a step\n\n'
  while IFS=$'\t' read -r _label _want step; do printf '%s\n' "$step"; done <<<"$CLASS_ROWS"
  # continuation join, unbalanced quote, control character (tab)
  printf 'bash %s list \\\n    --status approved\n' "$PQ"
  printf 'bash plugins/soleur/skills/x/scripts/safe.sh list "x\n'
  printf 'bash plugins/soleur/skills/x/scripts/safe.sh list\tx\n'
  # Q-2: a word-initial unquoted # starts a comment, as in bash; a mid-word or quoted # is literal
  printf 'bash %s list --status approved # trailing note; with (metachars) $X\n' "$PQ"
  printf 'bash %s show --id a#b --q "x # y"\n' "$PQ"
  # FR-1: a comment ending in a backslash does not continue the step (bash ends a comment at its line)
  printf 'bash %s list # note \\\n' "$PQ"
  printf 'terraform apply -auto-approve\n'
  printf '```\n'
} | write_file "$R" "$CPLAN" 644
commit_all "$R" "feat: class plan"
CLASS_SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR" --list
assert_eq "0" "$RC" "PS6-PS11: the classification plan exits 0 (stderr: ${ERR:0:200})"
assert_eq "plan=$CPLAN" "$(printf '%s\n' "$OUT" | head -n 1)" "PS6-PS11: the first line names the selected plan"
i=0
# AN-1: a skipped line carries the step's command text as written in the plan (placeholders unsubstituted).
while IFS=$'\t' read -r label want step; do
  i=$((i + 1))
  if [ "$want" = run ]; then exp="step=$i run ${step//<N>/$PR}"; exp="${exp//<MAIN_ROOT>/$R}"; else exp="step=$i $want $step"; fi
  assert_eq "$exp" "$(step_line "$i")" "$label"
done <<<"$CLASS_ROWS"
N_TABLE=$i
assert_eq "step=$((N_TABLE + 1)) run bash $PQ list --status approved" "$(step_line $((N_TABLE + 1)))" \
  "steps: a backslash continuation is joined into one step"
assert_eq "step=$((N_TABLE + 2)) skipped=unbalanced-quote bash plugins/soleur/skills/x/scripts/safe.sh list \"x" \
  "$(step_line $((N_TABLE + 2)))" "steps: an unbalanced quote is skipped, with its command"
assert_eq "step=$((N_TABLE + 3)) skipped=metachar bash plugins/soleur/skills/x/scripts/safe.sh list\\x09x" \
  "$(step_line $((N_TABLE + 3)))" "PS8 control character (tab), printed escaped"
assert_eq "step=$((N_TABLE + 4)) run bash $PQ list --status approved" "$(step_line $((N_TABLE + 4)))" \
  "Q-2: a trailing # comment (even one holding metachars) is dropped, not passed as argv words"
assert_eq "step=$((N_TABLE + 5)) run bash $PQ show --id a#b --q \"x # y\"" "$(step_line $((N_TABLE + 5)))" \
  "Q-2: a mid-word or quoted # is literal, as in bash"
assert_eq "step=$((N_TABLE + 6)) run bash $PQ list" "$(step_line $((N_TABLE + 6)))" \
  "FR-1: a backslash inside a trailing comment ends the step there"
assert_eq "step=$((N_TABLE + 7)) skipped=not-allowlisted terraform apply -auto-approve" "$(step_line $((N_TABLE + 7)))" \
  "FR-1: the line after a backslash-ending comment is its own step, reported, never swallowed"
assert_eq "$((N_TABLE + 8))" "$(printf '%s\n' "$OUT" | grep -c .)" \
  "steps: one line per step plus the plan line (comment and blank fence lines are not steps)"

# PS10: a script whose working copy differs from the merge tree is not the reviewed script
MOD_N="$(awk -F'\t' '$1 == "PS6 bash marked plugins script" { print NR }' <<<"$CLASS_ROWS")"
MOD_STEP="$(awk -F'\t' '$1 == "PS6 bash marked plugins script" { print $3 }' <<<"$CLASS_ROWS")"
printf 'echo locally modified\n' >> "$R/$PQ"
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR" --list
assert_eq "step=$MOD_N skipped=not-in-tree $MOD_STEP" "$(step_line "$MOD_N")" "PS10: a locally modified working copy of a marked script is not-in-tree"
git -C "$R" checkout -q -- "$PQ" || exit 2

# ── PS7b / PS7c: <MAIN_ROOT> outside [A-Za-z0-9_./-]+, or no main checkout root ──
SP="$WORK/main root"
new_repo "$SP"
printf -- '---\nbranch: feat-ps7b\n---\n### Post-merge (agent-run)\n\n```bash\nbash %s list --queue-dir <MAIN_ROOT>/q\nbash %s list\n```\n' "$PQ" "$PQ" \
  | write_file "$SP" "$FIXTURE_PLANS/2026-12-07-ps7b-plan.md" 644
commit_all "$SP" "feat: ps7b"
SHA="$(head_sha "$SP")" || exit 2
run_sut "$SP" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-07-ps7b-plan.md
step=1 skipped=unsafe-main-root bash $PQ list --queue-dir <MAIN_ROOT>/q
step=2 run bash $PQ list" "$RC|$OUT" "PS7b: a main root with a space skips only the step that names <MAIN_ROOT>"
SEP_WT="$WORK/sepwt"
assert_fixture_dir "$SEP_WT"
git init -q -b main --separate-git-dir="$WORK/sep.git" "$SEP_WT" || { echo "FATAL: separate-git-dir init" >&2; exit 2; }
marked_script | write_file "$SEP_WT" "$SAFE" 755
printf -- '---\nbranch: feat-ps7c\n---\n### Post-merge (agent-run)\n\n```bash\nbash %s list --queue-dir <MAIN_ROOT>/q\n```\n' "$SAFE" \
  | write_file "$SEP_WT" "$FIXTURE_PLANS/2026-12-07-ps7c-plan.md" 644
printf 'x\n' | write_file "$SEP_WT" README.md 644
git -C "$SEP_WT" add README.md && git -C "$SEP_WT" commit -q -m root || exit 2
commit_all "$SEP_WT" "feat: ps7c"
SHA="$(head_sha "$SEP_WT")" || exit 2
run_sut "$SEP_WT" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-07-ps7c-plan.md
step=1 skipped=unsafe-main-root bash $SAFE list --queue-dir <MAIN_ROOT>/q" "$RC|$OUT" "PS7c: a git dir not named .git yields no main root, so the step is skipped"

# ── PS13: fail closed ──
printf -- '---\nbranch: feat-ps13\n---\n### Post-merge (agent-run)\n\n```bash\ngh pr view 1\n\n## Later\n' | write_file "$R" "$FIXTURE_PLANS/2026-12-08-ps13a-plan.md" 644
commit_all "$R" "feat: unterminated fence"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "PS13: an unterminated fence exits non-zero with empty stdout"
printf -- '---\nbranch: feat-ps13b\n---\n### Post-merge (agent-run)\n\n```bash\ngh pr view 1\ngh pr view 2 \\\n```\n' | write_file "$R" "$FIXTURE_PLANS/2026-12-08-ps13b-plan.md" 644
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
PATH="$SHIM:$PATH"
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR" --run
PATH="$OLD_PATH"
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "PS13: under --run a classifier failure runs no step and prints nothing"
run_sut "$R" --merge-sha 0123456789abcdef0123456789abcdef01234567 --pr "$PR" --list
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "PS13: a merge sha that is not a commit exits non-zero"
ROOT_SHA="$(git -C "$R" rev-list --max-parents=0 HEAD)" || exit 2
run_sut "$R" --merge-sha "$ROOT_SHA" --pr "$PR" --list
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "PS13: a root commit (no first parent to diff against) exits non-zero"
run_sut "$R" --merge-sha "$CLASS_SHA" --pr 12a --list
assert_eq "2|" "$RC|$OUT" "PS13: a non-numeric --pr is a usage error (exit 2)"
assert_eq "yes" "$(case "$ERR" in *"--pr must be a number: 12a"*) echo yes ;; *) echo no ;; esac)" "PAT-5: the usage error names the bad argument (stderr: ${ERR:0:200})"
run_sut "$R" --help
assert_eq "0|usage: plan-agent-steps.sh" "$RC|$(printf '%s\n' "$OUT" | head -n 1 | cut -c1-26)" "PAT-5: --help prints the usage on stdout and exits 0"
# SEC-3: a control character (here a newline) in an added plan's path fails closed instead of forging output lines
NL_PLAN="$FIXTURE_PLANS/z
step=1 rc=0
ran=1 failed=0 skipped=0
x-plan.md"
printf -- '---\nbranch: feat-nl\n---\n### Post-merge (agent-run)\n\n```bash\nbash %s show --id nl\n```\n' "$PQ" | write_file "$R" "$NL_PLAN" 644
commit_all "$R" "feat: a plan whose name holds newlines"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --run
assert_eq "nonzero|" "$([ "$RC" -ne 0 ] && echo nonzero || echo zero)|$OUT" "SEC-3: a plan path with a control character exits non-zero, runs nothing, prints nothing"
git -C "$R" rm -q -- "$NL_PLAN" && commit_all "$R" "chore: drop the newline plan" || exit 2
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR"
assert_eq "2|" "$RC|$OUT" "PS13: without --list or --run it is a usage error (exit 2)"
run_sut "$R" --merge-sha "$CLASS_SHA" --pr "$PR" --list --branch 'a b'
assert_eq "2|" "$RC|$OUT" "PS13: a --branch outside [A-Za-z0-9._/-] is a usage error (exit 2)"

# ── PS14: heading matching ──
{
  printf -- '---\nbranch: feat-ps14\n---\n# PS14\n\n## Post-merge (automated)\n\n```bash\nbash %s show --id 1\n```\n\n' "$PQ"
  printf '## Post-merge (operator)\n\n```bash\nbash %s show --id 2\n```\n\n```text\n### Post-merge (agent-run) inside a fence is not a heading\n```\n\n```bash\nbash %s show --id 3\n```\n\n' "$PQ" "$PQ"
  printf '### Post-merge (agent-run, no operator step)\n\n```text\nbash %s show --id 99\n```\n\n```sh\nbash %s show --id 98\n```\n\n```bash\nbash %s show --id 4\n```\n\n' "$PQ" "$PQ" "$PQ"
  printf '## Next section\n\n```bash\nbash %s show --id 5\n```\n\n#### POST-MERGE checks, AGENT-RUN\n\n```bash\nbash %s show --id 6\n```\n' "$PQ" "$PQ"
} | write_file "$R" "$FIXTURE_PLANS/2026-12-08-ps14-plan.md" 644
commit_all "$R" "feat: ps14"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-08-ps14-plan.md
step=1 run bash $PQ show --id 4" "$RC|$OUT" \
  "PS14: only bash fences under a '### Post-merge (agent-run' heading; automated, operator, in-fence, other-level and merely-naming headings and non-bash fences ignored"
# structural F3: three shapes that name the words but are not the documented heading
{
  printf -- '---\nbranch: feat-ps14b\n---\n# PS14b\n\n### Phase 6 — P7: postmerge runs the plan'"'"'s agent-run post-merge steps\n\n```bash\nbash %s show --id 61\n```\n\n' "$PQ"
  printf '<!--\n### Post-merge (agent-run)\n\n```bash\nbash %s show --id 62\n```\n-->\n\n' "$PQ"
  printf '## Post-merge (agent-run)\n\n### Sub-steps\n\n```bash\nbash %s show --id 63\n```\n\n' "$PQ"
  printf '### Post-merge (agent-run) <!-- a same-line comment does not hide a heading -->\n\n```bash\nbash %s show --id 64\n```\n' "$PQ"
} | write_file "$R" "$FIXTURE_PLANS/2026-12-08-ps14b-plan.md" 644
commit_all "$R" "feat: ps14b"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-08-ps14b-plan.md
step=1 run bash $PQ show --id 64" "$RC|$OUT" \
  "PS14 (F3): a feature heading naming the words, a heading inside an HTML comment, and a ### nested under a matching ## do not match"
printf -- '---\nbranch: feat-none\n---\n# No agent-run section\n\n## Post-merge (operator)\n\n```bash\nbash %s show --id 1\n```\n' "$PQ" | write_file "$R" "$FIXTURE_PLANS/2026-12-08-none-plan.md" 644
commit_all "$R" "feat: no agent-run section"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-08-none-plan.md
none" "$RC|$OUT" "PS14: a plan without an agent-run section prints 'none'"
printf -- '---\nbranch: feat-prose\n---\n# Prose only\n\n### Post-merge (agent-run)\n\n1. Open the dashboard and check the row.\n\n```text\nnot a step\n```\n' | write_file "$R" "$FIXTURE_PLANS/2026-12-08-prose-plan.md" 644
commit_all "$R" "feat: prose-only agent-run section"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-08-prose-plan.md
none (prose steps: run by hand)" "$RC|$OUT" "PS14: an agent-run section with no bash fence prints 'none (prose steps: run by hand)'"
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --run
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-08-prose-plan.md
none (prose steps: run by hand)" "$RC|$OUT" "PS14: --run on a prose-only section runs nothing and prints no ran= line"

# ── PS15: every matched section is classified, not only the first ──
{
  printf -- '---\nbranch: feat-ps15\n---\n# PS15\n\n### Post-merge (agent-run, no operator step)\n\n```bash\nbash %s show --id 7\n```\n\n## Other\n\ntext\n\n' "$PQ"
  printf '### Post-merge (agent-run) part two\n\n#### a deeper subsection stays inside\n\n```bash\nterraform apply\nbash %s show --id 8\n```\n' "$PQ"
} | write_file "$R" "$FIXTURE_PLANS/2026-12-08-ps15-plan.md" 644
commit_all "$R" "feat: ps15"
SHA="$(head_sha "$R")" || exit 2
run_sut "$R" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-08-ps15-plan.md
step=1 run bash $PQ show --id 7
step=2 skipped=not-allowlisted terraform apply
step=3 run bash $PQ show --id 8" "$RC|$OUT" "PS15: the second agent-run section's terraform apply is skipped=not-allowlisted"

# ── PS16 (R-585): proposal-queue.sh subcommands outside list|show|apply never run, in --list or --run ──
RR="$WORK/run-repo"
new_repo "$RR"
QD="$WORK/queue"
assert_fixture_dir "$QD"
assert_fixture_dir "$WORK"
mkdir -p "$QD" && printf '{"id":"r1","status":"pending"}\n' > "$QD/queue.jsonl" && cp "$QD/queue.jsonl" "$WORK/queue.before" || exit 2
{
  printf -- '---\nbranch: feat-ps16\n---\n### Post-merge (agent-run)\n\n```bash\n'
  printf 'bash %s decide --id r1 --decision approve --rationale "operator approved" --queue-dir %s\n' "$PQ" "$QD"
  printf 'bash %s enqueue --id r2 --queue-dir %s\n' "$PQ" "$QD"
  printf 'bash %s apply --id r1 --pr <N> --rationale x --queue-dir %s\n' "$PQ" "$QD"
  printf '```\n'
} | write_file "$RR" "$FIXTURE_PLANS/2026-12-09-ps16-plan.md" 644
commit_all "$RR" "feat: ps16 plan"
SHA="$(head_sha "$RR")" || exit 2
run_sut "$RR" --merge-sha "$SHA" --pr "$PR" --list
PS16_WANT="plan=$FIXTURE_PLANS/2026-12-09-ps16-plan.md
step=1 skipped=verb-not-allowed bash $PQ decide --id r1 --decision approve --rationale \"operator approved\" --queue-dir $QD
step=2 skipped=verb-not-allowed bash $PQ enqueue --id r2 --queue-dir $QD
step=3 skipped=arg-not-allowed bash $PQ apply --id r1 --pr <N> --rationale x --queue-dir $QD"
assert_eq "0|$PS16_WANT" "$RC|$OUT" \
  "PS16: decide/enqueue are verb-not-allowed and an apply into a queue dir other than <MAIN_ROOT>/.soleur/retrospective-proposals is arg-not-allowed (--list)"
run_sut "$RR" --merge-sha "$SHA" --pr "$PR" --run
assert_eq "0|$PS16_WANT
ran=0 failed=0 skipped=3" "$RC|$OUT" "PS16: --run passes the skipped lines through, with their commands, and runs nothing (stderr: ${ERR:0:200})"
assert_eq "same" "$(cmp -s "$WORK/queue.before" "$QD/queue.jsonl" && echo same || echo changed)" \
  "PS16/SEC-1: --run leaves the other queue dir byte-unchanged when the plan's steps are decide/enqueue and an apply aimed at it"

# ── PS17 (R-585): the `# postmerge-safe` census is pinned ──
assert_eq "0|$PQ" "$CENSUS_RC|$CENSUS" \
  "PS17: --census (the classifier's own header predicate) over the real plugins scripts .claude is exactly proposal-queue.sh (stderr: ${CENSUS_ERR:0:200})"
run_sut "$R" --census
assert_eq "0|.claude/hooks/safe-hook.sh
$PQ
plugins/soleur/skills/x/scripts/indented-marker.sh
$SAFE
scripts/safe-tool.sh" "$RC|$OUT" \
  "PS17: --census lists an INDENTED header marker, not a marker below the header, a symlink, an unmarked script or a file outside plugins scripts .claude (stderr: ${ERR:0:200})"

# ── PS18 (R-585): --run execs each run line as an argv array: quoted words exact, nothing glob-expanded,
#    HEADLESS_MODE=true, stdin from /dev/null, a failing step reported not fatal ──
AR="$WORK/argv-repo"
new_repo "$AR"
assert_fixture_dir "$AR"
: > "$AR/axb" && : > "$AR/cd" || exit 2
{
  printf -- '---\nbranch: feat-ps18\n---\n### Post-merge (agent-run)\n\n```bash\n'
  printf 'bash %s show --title "two  words" --glob "a?b" --star '"'"'c*'"'"' --empty "" --pr <N>\n' "$PQ"
  printf '%s list --fail\n' "$PQ"
  printf 'bash %s decide --id r1\n' "$PQ"
  printf 'bash %s show --id a#b # a trailing note\n' "$PQ"
  printf '```\n'
} | write_file "$AR" "$FIXTURE_PLANS/2026-12-09-ps18-plan.md" 644
commit_all "$AR" "feat: ps18 plan"
SHA="$(head_sha "$AR")" || exit 2
assert_fixture_dir "$WORK"
printf 'stdin must not reach a step\n' > "$WORK/stdin.txt" || exit 2
unset HEADLESS_MODE
run_sut "$AR" --merge-sha "$SHA" --pr "$PR" --run < "$WORK/stdin.txt"
# H-P3-1: each run step's command is printed before it runs; Q-5: every child output line is prefixed `  | `
# (the stub's own `step=99 rc=0` and its unterminated last line included), so a step cannot forge a result line.
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-09-ps18-plan.md
step=1 run bash $PQ show --title \"two  words\" --glob \"a?b\" --star 'c*' --empty \"\" --pr $PR
  | argv=[show]
  | argv=[--title]
  | argv=[two  words]
  | argv=[--glob]
  | argv=[a?b]
  | argv=[--star]
  | argv=[c*]
  | argv=[--empty]
  | argv=[]
  | argv=[--pr]
  | argv=[$PR]
  | HEADLESS_MODE=true
  | stdin=eof
  | step=99 rc=0
  | no trailing newline
step=1 rc=0
step=2 run $PQ list --fail
  | argv=[list]
  | argv=[--fail]
  | HEADLESS_MODE=true
  | stdin=eof
  | step=99 rc=0
  | no trailing newline
step=2 rc=3
step=3 skipped=verb-not-allowed bash $PQ decide --id r1
step=4 run bash $PQ show --id a#b
  | argv=[show]
  | argv=[--id]
  | argv=[a#b]
  | HEADLESS_MODE=true
  | stdin=eof
  | step=99 rc=0
  | no trailing newline
step=4 rc=0
ran=3 failed=1 skipped=1" "$RC|$OUT" \
  "PS18: --run passes exact words (quotes removed, ? and * literal though axb and cd exist, a trailing # comment dropped), HEADLESS_MODE=true, stdin </dev/null; rc 3 is reported, exit 0 (stderr: ${ERR:0:200})"
run_sut "$AR" --merge-sha "$SHA" --pr "$PR" --list
assert_eq "0|plan=$FIXTURE_PLANS/2026-12-09-ps18-plan.md
step=1 run bash $PQ show --title \"two  words\" --glob \"a?b\" --star 'c*' --empty \"\" --pr $PR
step=2 run $PQ list --fail
step=3 skipped=verb-not-allowed bash $PQ decide --id r1
step=4 run bash $PQ show --id a#b" "$RC|$OUT" "PS18: a glob character inside quotes is not a metachar; --list prints the line byte-identical (less a trailing comment)"
run_sut "$AR" --merge-sha "$SHA" --pr "$PR" --list --run
assert_eq "2|" "$RC|$OUT" "PS18: --list and --run together are a usage error (exit 2)"

# ── PS20 (testdesign P2-2, history H-P2-3): postmerge/SKILL.md Phase 5.85 is wired to --run, from the merge tree ──
P585="$(awk '/^## Phase 5\.85/ { inside = 1; next } inside && /^## / { exit } inside { print }' "$SKILL_MD")"
P585_FENCE="$(printf '%s\n' "$P585" | awk '/^```bash$/ && !seen { f = 1; seen = 1; next } f && /^```$/ { exit } f { print }')"
CALLS="$(printf '%s\n' "$P585_FENCE" | grep -F 'plan-agent-steps.sh' || true)"
assert_eq "1" "$(printf '%s\n' "$CALLS" | grep -c .)" "PS20: the Phase 5.85 fence calls plan-agent-steps.sh exactly once"
# The installed classifier, run inside the merge-tree worktree the fence cd's into (CTO ruling 2026-12-09:
# a `$wt/plugins/soleur` prefix is the dynamic prefix plugin-root-anchoring.test.ts W2 refuses, a relative
# one the CWD anchor R2 refuses, and a customer repo's merge tree has no such file).
CALL_FORM='bash "${CLAUDE_PLUGIN_ROOT}/skills/postmerge/scripts/plan-agent-steps.sh" --merge-sha <merge-sha> --pr <number> --branch <branch> --run'
assert_eq "$CALL_FORM" "$(printf '%s\n' "$CALLS" | sed -E 's/^[[:space:]]+//; s/[[:space:]]*(\\|\|\|.*)$//')" \
  "PS20: the call is the installed classifier with --run (not --list)"
assert_eq "0|0" "$(printf '%s\n' "$P585_FENCE" | grep -c -e '--list' -e 'eval')|$(grep -c 'bash -c' "$SKILL_MD")" \
  "PS20: the fence has no --list or eval, and the whole SKILL.md has no 'bash -c'"
CD_LN="$(printf '%s\n' "$P585_FENCE" | grep -nxE '[[:space:]]*cd "\$wt" \|\| exit 1' | head -1 | cut -d: -f1)"
CALL_LN="$(printf '%s\n' "$P585_FENCE" | grep -nF 'plan-agent-steps.sh' | head -1 | cut -d: -f1)"
assert_eq "yes" "$([[ -n "$CD_LN" && -n "$CALL_LN" && "$CALL_LN" -eq $((CD_LN + 1)) ]] && echo yes || echo no)" \
  "PS20: the call is the line right after \`cd \"\$wt\" || exit 1\`, so the classifier reads the merge tree (no cd between them)"
assert_eq "yes|yes" "$(case "$P585_FENCE" in *"git worktree add --detach"*) echo yes ;; *) echo no ;; esac)|$(case "$P585_FENCE" in *classifier-error*) echo yes ;; *) echo no ;; esac)" \
  "PS20: the fence makes a detached worktree and reports classifier-error on failure"

print_results 124
