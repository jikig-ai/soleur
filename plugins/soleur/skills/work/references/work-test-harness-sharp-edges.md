# Test-harness sharp edges (work)

Loaded from `work/SKILL.md` §9 on demand. Measured traps, as sections and bullets; most
name the issue they come from.

## Mid-run commits trip the repo-write boundary, not only mid-run edits

The boundary check samples `[head]` and `[refs]` as well as the worktree, so
`git commit` (or a merge, a push that moves refs, an amended tree) inside a
running `test-all.sh` reads as "A SUITE WROTE TO THE LIVE REPOSITORY" with no
attribution to you — the suites were innocent, the FATAL still fires (#10161
QA run: two commits during a shard, twice). A QUEUED run counts as running
for this rule only once it acquires the lock: the snapshot is taken after
`tc_acquire`, so an edit made while `LOCK_WAIT_HEARTBEAT` is printing is safe,
and one made after acquire is not. Recovery: queue the commit until the
terminal marker, or commit first and restart the run — a discarded run costs
minutes, a misattributed one costs the investigation.

## A new `.claude/hooks/*.sh` policy hook reaches ~15 registration/ratchet surfaces

Run each surface's own suite standalone BEFORE the shard, not as shard
discoveries — each is a seconds-long standalone run and every one has its own
enforcer; the shard merely makes the misses expensive. The enumerated list
lives in
`knowledge-base/project/learnings/workflow-issues/2026-10-13-gh-pr-merge-shipped-live-kb-artifacts-archival-needed-a-gate.md`
(Session Errors, item 4):

- `settings.json` matcher entry + `.devin/config.json` `^exec$` twin +
  `devin-dispositions.tsv` bind row
- `INSCOPE21`/`REWRITERS` classification in `hook-input-contract.test.sh`
  when the hook sources `lib/hook-input.sh` (README "Scope of the mandate"
  list + count too)
- `suite-shard-legs.tsv` + `regenerate-shard-manifest.py --incremental --write`
- `PROMOTED_FILES` promotion only *after `git add`* — the derivation reads
  `git ls-files` and cannot see untracked files. A floor-bearing suite under
  a DEFERRED dir (`DEFERRED_DIRS` in `guard-vacuity-floor.test.sh`, e.g.
  `plugins/soleur/skills/*/test/`, `apps/web-platform/infra/`, `.claude/hooks/`)
  grows the deferred ledger and reddens ARM 5c: add the file to `PROMOTED_FILES`
  (one edit to the single canonical line there; on merge conflict keep main's
  set plus yours), never raise `MAX_DEFERRED` (#12146)
- no `producer | grep -q` in a policy hook (`grep-q-pipe-guard`)
- `mktemp` needs an owning EXIT trap (`lint-trap-tempfile-ownership`)
- `assert_fixture_dir` on same-function `git -C "${work}"` fixture writes
  (`fixture-dir-operand-assert`)
- `fixture-relative-assert --write-baseline` in the same commit as a new
  fixture-relative test file
- `--no-tags` on any `git fetch`/`pull` inside a battery closure
  (`battery-tag-authorship` measures authorship by tag presence)
- every `knowledge-base/` path literal on a non-comment line of a suite file
  or a script it names, a quoted prose pin included, is charged to your suite
  (`test-affected-kb-consumers`; its header lists the fixture exemptions): a
  real read needs a covering edge in `scripts/lib/test-affected-paths.sh` or
  an `ALWAYS_ON_SUITES` entry; a non-read should drop the literal, else add a
  `scripts/test-affected-kb-consumers.baseline.txt` row (`--write-baseline`;
  a directory registration's row also needs `false-positive: <reason>`) in
  the same commit
- rule-corpus index+body pair, body ≤600B (`lint-agents-rule-budget`)

**Why:** #10161 — the hook suite was 84/84 green at the first shard and still
produced six separate shard-discovered surfaces, one FAIL per cycle.

## A pipe into a program that may exit unread is a random red

A program under test may exit before it reads its input (a kill switch, a missing tool). A late writer then gets
SIGPIPE, and `pipefail` reports 141 (or 1 with `Broken pipe` where SIGPIPE is ignored, as in CI) although the program
exited 0. Use `prog < <(printf '%s' "$in" 2>/dev/null)`, and find siblings by that question, not by the first case's
spelling (#14391). See
`knowledge-base/project/learnings/test-failures/2026-12-25-a-pipe-into-a-program-that-may-exit-unread-is-a-random-red.md`.

## A commit in a fixture repository starts background maintenance that edits `.git`

`git commit` starts a detached `git maintenance run --auto`. It can run after your next line, and it prunes a hand-made
`.git/worktrees/<name>` that has no `gitdir` file. Set `maintenance.auto false` and `gc.auto 0` in the fixture before its
first commit whenever the test then writes to, copies or lists `.git` (#14252). See
`knowledge-base/project/learnings/test-failures/2026-12-25-a-commit-in-a-fixture-starts-maintenance-that-prunes-hand-made-worktree-entries.md`.

## A nested `test-all.sh` sandbox inherits whatever selection env its parent exported

A suite's own `bash sandbox/test-all.sh` inherits the selection env its parent process exported.
Since #11939 the runner drops the export attribute of `TEST_GROUP` (and unsets `SCRIPTS_SHARD`, #7902),
so a suite the runner spawns inherits neither; the cases that still bite are a suite run outside the
runner (standalone, `bun test`, a hook) from a shell that exported them, and an operator-exported
`SOLEUR_TEST_FORCE_ALL`. With `TEST_GROUP=affected` inherited (a `--affected` alias since #8621) the
sandbox takes the affected path against a sandbox diff that selects zero suites and exits 0 — reading
as "the refusal arm never fired" in every arm that measures refusal. Keep the scrub as defence:
`env -u TEST_GROUP -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL`:
empty assignments like `TEST_GROUP=` are NOT equivalent — the runner's enum
validation rejects an empty-but-set value with rc=2 — and the `-u` forms must
precede the arm's own vars so an intentional `TEST_GROUP=affected` still
lands. Same class as the `SOLEUR_SUBAGENT` scrub every nested-runner suite
already carries — see
`knowledge-base/project/learnings/2026-09-28-an-exported-session-env-var-forked-nested-runner-behavior.md`
(#8940). **Why:** #10161 — `test-all-orphan-log-retention` and
`fanout-suite-scope` were green standalone and red (18 and 26 arms) inside
`TEST_GROUP=affected`; both needed the scrub.

- **A "never raises" stderr helper needs a `sys.stderr is None` case, and a baseline run must come from a pristine tree.** `cmd 2>&-` sets `sys.stderr` to `None`, so `except (OSError, ValueError)` does not catch the `AttributeError`; run the helper's probe with `None`, a closed file and a raising stream. Take a baseline for a before/after diff from a detached `git worktree add` at `HEAD`, never the live tree you are about to edit (#10375).

## A mutation row is vacuous until a fixture distinguishes the mutant

**A mutation row is vacuous until a fixture distinguishes the mutant — fabricate the discriminating state when the live corpus can't produce it.** Before writing a sed-and-diff mutation row, name the input on which the mutant's verdict differs; if the live tree can't supply it, inject synthetic module state (`o._TRACKED = (real | {synthetic}, …)` in an importlib-probed module) or build a scratch `git init`+`git add` index under TESTROOT (`rm -rf` after staging yields the index-dir-absent-on-disk shape). A mutant that lands and emits the same vector is the quietest green. Twin trap: a stale-expectation guard must assert the vector the OLD rule actually emits — a hand-extended "stale" string that no rule produces can never match, and `!=` on it passes vacuously on empty output; shape-pin instead (`=~ ^([01] ){N}[01]$`). **Why:** #10117's review found three mutation rows whose distinguishing fixtures could not exist in the live index. See `knowledge-base/project/learnings/test-failures/2026-10-14-a-mutation-row-is-vacuous-until-a-fixture-distinguishes-the-mutant.md`.

- **The expected text of a mutation row is a claim about what the whole pipe prints: run that one row before the commit**, also when the full battery is left to CI. A battery that calls `rows_parse_args` takes `--rows A-A`, where A is the row's position, not its label; any other battery may ignore it and run in full. When a guard reads a child through `child | grep | cut`, return the child's own status first (copy `PIPESTATUS` directly after the pipe): under `pipefail`, a `grep` that finds nothing turns the child's 2 into 1. **Why:** #14955 — a row expected `exited 2`, the guard printed `exited 1`, and the job that would have shown it is skipped on a draft PR. See `knowledge-base/project/learnings/2026-12-31-my-mutation-row-expected-the-runners-exit-code-and-the-pipe-reported-greps.md`.

- **A cleanup that deletes a selector or code block is verified by what it LEAVES.** After removing CSS/JS/markup, `git grep -n '<removed selector>'` across gates and tests: a check guarded by `if (element exists)` goes vacuous and keeps passing, so assert presence where the element is expected. Then check the remainder still parses AND hashes. For an inline `<script>`, `bun test plugins/soleur/test/seo-aeo-drift-guard.test.ts -t 'every inline'` parses every inline script (the same file also runs `validate-seo.sh` and `validate-csp.sh` on the build); the seo-aeo skill's `validate-csp.sh`, run on `_site` after `npx @11ty/eleventy`, checks hashes and inline event-handler attributes, never JS syntax, so on its own it passes a hash-only fix. **Why:** PR #14082 — a stray `});` broke the site-wide signup script, and a screenshot-gate font check skipped every route after `.landing-cta` was removed. See `knowledge-base/project/learnings/2026-12-13-dead-code-cleanup-disarms-gates-that-read-the-deleted-selector.md`.

- **An empty `$(…)` file list handed to a test runner that defaults to "run everything" runs EVERYTHING.** `vitest run $(git grep -ln … -- test)` with no match is `vitest run`: the whole suite, which loads the machine and can void a concurrent mutation battery (its unmutated control reads red). Capture the list first, `[ -n "$files" ] || { echo none; exit 1; }`, then run. **Why:** #10194 — a stray full run turned a 7-row battery's control red and cost a re-run. See `knowledge-base/project/learnings/2026-10-25-a-framing-guard-for-a-channel-nobody-feeds-ships-green-and-inert.md`.

- **In awk, never test `(k in m)` inside the assignment to `m[k]`: `m[k] = (k in m) ? … : …` takes the first branch for every key under mawk (CI) and BusyBox, which create the element before they evaluate the right side; gawk does not.** Write `if (k in m) …; else …`, and run a changed awk program once under `docker run --rm -i alpine awk` when the host has only gawk. **Why:** #14990 — a failure message was right locally and wrong in CI. See `knowledge-base/project/learnings/2026-12-30-splitting-a-shared-total-moves-the-defects-into-the-text-and-the-failure-path.md`.
- **An empty operand array handed to `awk`/`sed`/`grep`/`cat` reads STDIN (`grep -r` instead searches `.`), and inside a `while read … done < <(…)` loop that is the rest of the loop's input: the remaining items vanish with no error.** Guard the empty array, fixture it with two loop items, and before a mutation battery tabulate the fixture AXES (position, key kind, holder, duplicates) so no cell is empty. **Why:** #14399 — a 7/7-red battery missed four contract breaks and this swallow; see `knowledge-base/project/learnings/test-failures/2026-12-20-my-mutation-battery-mutated-the-code-and-never-moved-the-fixtures.md`.
- **Before writing "none found among N", read the scan's exit status and stderr, and plant one known hit as its LAST input.** `git check-ignore --stdin` stops at the first path that git reads as pathspec magic (`:!x`, `:(exclude)x`), so a count taken from its output looked complete. **Why:** #13221/PR #14605 — a ruling and an ADR limit rested on 25 hits; the full scan had 772. See `knowledge-base/project/learnings/2026-12-24-none-found-came-from-a-scan-that-had-stopped-early-and-the-prefilters-had-no-guard-row.md`.

- **A section-only fast runner is an iteration tool, never a verdict, and a shared helper's cleanup glob must match only what its own section creates.** A harness helper that `rm -f`s a broad pattern (`ERR4*RL_*`) deletes fixtures an EARLIER section creates for a LATER one; the later row then stays green on a stub miss (which also retries) and its mutant survives, visible only in the full-file run (469 of 470) and never in the section-only runner. Before committing a change to a shared helper's cleanup or fixture set, run the whole file once; scope the glob to the section's own marker paths. **Why:** #10865 probe fix, 2026-10-27 — see `knowledge-base/project/learnings/2026-10-27-a-section-only-runner-cannot-see-a-cleanup-glob-deleting-another-sections-fixture.md`.

- **Curl mock URL logs must record transfer targets, not URL-shaped option values.** Parse positional, `--url`/`--url=` operands across schemes; consume curl proxy selectors (`--proxy`, `--proxy1.0`, `--preproxy`, SOCKS4/4a/5/5-hostname, `-x`, and clustered `-sSx`), capture original argv before shifting, and test each selector/form alone and beside a real target. Pin exactly one `--noproxy '*'` per request, exact target counts, and the proxy-option deny check so proxy destinations cannot masquerade as requests or re-enable proxy routing.

- **A suite deferred to a later phase is the suite the current edit needs.** When a task list schedules "run the named suites directly" but delegates one file's own suite to a later pipeline phase (affected-run delegation), re-check the deferred set against the files actually edited before moving on — `bash -n` plus green sibling suites cannot see a semantic break (a `#` line interposed inside a `\`-continuation splits the command; the file's argv-shape rows are what catch it). Run the edited file's suite WITH the edit, or record the gap in the deviation note so the next phase knows it is uncovered. **Why:** PR #11735 (#11553) — the exemption comment inside a curl continuation silently killed the Sentry cross-check while `anthropic-admin-key-6297.test.sh` sat deferred; shellcheck SC2215 caught it in review. See `knowledge-base/project/learnings/2026-10-31-a-comment-inside-a-backslash-continuation-splits-the-command-the-fold-thought-was-one.md`.

- **A check whose good answer is "nothing" accepts only an explicit nothing (`null`, an empty list, a denial), and a twin run by someone who may see the target must see it.** Before its first real run, feed it an empty object and an unknown error: neither may pass. **Why:** #14892 — a token probe took a missing field for a hidden one, and its first run on GitHub decided nothing. See `knowledge-base/project/learnings/test-failures/2026-12-29-my-probe-took-a-missing-field-for-a-hidden-one.md`.
- **A bash regex RANGE follows the locale, and a probe that tests a LINE must prove the token is absent from that line's prose.** `[[ x =~ ^[0-9a-f]{40}$ ]]` accepted 39 hex digits plus an accented letter under `LC_ALL=en_US.utf8` (bash 5.3) and rejected it under `C`/`C.UTF-8`: pin `LC_ALL=C` function-locally for any security-relevant validation and fixture a non-ASCII letter under a collating locale (a mutant that deletes the pin is killable only where that locale exists, so fail rather than skip on CI). A follow-through probe grepping a command line for `headSha` returned PASS on the unfixed tree because the same line carries the prose "by headSha/createdAt": parse the `--json` field list, require exactly one matching line, and run the probe once against the real file expecting the UNFIXED verdict plus a lookalike and a decoy-comment fixture. **Why:** #12320/PR #12350 — see `knowledge-base/project/learnings/2026-11-08-a-locale-ordered-regex-range-and-a-probe-that-matched-the-prose-on-its-own-line.md`.

- **When a verification's VERDICT is the deliverable, do not bound its wall — a timeout kill is `unknown`, never pass or fail.** A `ratchet`/suite verify re-run under a self-imposed `timeout`/bounded exec was killed at 120 s mid-run and could have been misread either direction; re-run unbounded and let it finish. Bound the SUT's per-invocation calls (a `REPLAY_SUT_TIMEOUT`-style knob), never the verification harness itself. **Why:** PR #12419 — see `knowledge-base/project/learnings/performance-issues/mutant-side-runaway-read-as-pristine-site-cost-ci-replay-20261108.md` session error 4.
- **A test that compares times must own the clock, and a check that replaces another must fail for everything the old one caught.** In bash, `unset EPOCHSECONDS; EPOCHSECONDS=1000` freezes it for code that reads the variable; give cases that are not about a limit one that no slow machine reaches. When you swap a per-case check for a suite-wide one, mutate with the old check's failures (a crash) as well as the new one's subject (a hang). **Why:** PR #14670 — see `knowledge-base/project/learnings/test-failures/2026-12-25-a-timed-test-is-only-stable-when-the-clock-it-compares-against-is-its-own.md`.
- **Never edit a bash script while a background run of it is in flight — bash reads the file as it executes, so the run parses your new bytes at a shifted offset.** Commit first, `git fetch origin main` if the script reads main's tip, then start the run and leave the file alone until it exits. **Why:** PR #14495 — a live preflight died with `syntax error near unexpected token ';'` (RC=2) after review fixes landed mid-run. See `knowledge-base/project/learnings/2026-12-21-i-edited-the-script-my-live-run-was-still-reading.md`.
- **A deny-by-default TEXT guard scans the repository, so the PR that adds it is its own first input — re-run its always-on/live suites after the LAST commit, not after the guard's commit.** Ledger rows, ADRs, runbooks and comments that explain the guard quote the very phrase it forbids; when one does, describe the forbidden token instead of quoting it, or keep the text where the guard's scope ends. **Why:** #14288/PR #14289 — the `always-on-justifications.tsv` row registering Guard 1 named the hand-rolled builder-creation command it forbids and tripped clause 5, so the always-on live suite was red at HEAD until a review seat ran it. See `knowledge-base/project/learnings/2026-12-17-my-guard-reddened-on-its-own-ledger-row-and-each-fix-round-found-the-next-spelling.md`.

- **A suite run is evidence for the tree it ran on — re-run the touched suites after the LAST edit of the commit, comment-only edits included.** A comment can trip a strict substring pin: a test-all.sh comment naming an array that contains a refused prefix turned the lint's unit suite red at the pushed head, after the suite had run green one edit earlier. **Why:** #12348/PR #12561 — all 11 escalation seats found it; see `knowledge-base/project/learnings/2026-11-11-each-fix-round-found-the-next-sibling-until-the-test-stated-its-residuals.md`.

- **Prove new rows with one mutant per edit, in two forms: the old value, and the line deleted.** One copy with every edit reverted only shows that each row can fail for some reason; a row that a neighbouring line can satisfy still goes red in it. A compare helper that skips an empty value passes when its producer is deleted, so match the consumer's own line and require a value there. **Why:** #14501/PR #14561 — five edits reverted together turned all five new rows red, while deleting only the `START` assignment left all of them green. See `knowledge-base/project/learnings/2026-12-23-i-reverted-five-fixes-in-one-mutant-and-the-row-that-pinned-nothing-looked-covered.md`.
- **After a change to a script, run every suite that names it (`git grep -l <script> -- '*.test.sh'`), and let a command stub find the real tool on the suite's own base `PATH`, never with `command -v`.** A mutant of another suite can quote a text that your new line now repeats, so it no longer builds. `command -v rm` can be a session wrapper that runs the next `rm` on `PATH`: the stub itself, for ever. **Why:** #14944, see `knowledge-base/project/learnings/2026-12-30-a-clean-up-that-reads-absence-as-permission-needs-proof-that-it-looked.md`.
- **A value that crosses several hops needs a hop table before the first review: hop, test for a value, test for null.** Fixtures use a value that shows each transform the code must not make (`Trunk+next`, not `trunk`), and each hop compares the whole message. **Why:** PR #14940 — ten hops, all suites green, and four review rounds each found the next one-line edit that survived. See `knowledge-base/project/learnings/test-failures/2026-12-29-every-review-round-found-the-next-hop-because-all-fixtures-shared-one-name.md`.

- **A mutation copy must assert the mutant's own failure line, not a non-zero rc — and must carry every file the original resolves.** A scratch copy that resolves `REPO` from its own location loses any lib extracted after it was written; it then fails for the missing file and stays green on rc alone. Rewrite `REPO` in the copy, pass each lib path, and grep for the specific line (`[FATAL] assertion floor`) plus the absence of unrelated `[FAIL]` rows. **Why:** #10479/PR #12737 — `mutate_floor_red` measured nothing after `logtail-pair-census.awk` was extracted. See `knowledge-base/project/learnings/2026-11-15-a-gate-on-one-boot-path-and-a-stripper-that-ate-live-claims.md`.

## `0 issues in 0 files` is a skipped lint, not a clean one

`markdownlint-cli2` never reads a path matched by `.markdownlintignore` (for
example `knowledge-base/project/`), and still prints a clean-looking summary.
Lint a `/var/tmp` copy with the pinned binary and `-c .markdownlint.json`, and
confirm a known-bad copy fails, before reporting clean. **Why:** #12536 — see
`knowledge-base/project/learnings/2026-11-10-a-verify-only-key-slot-guard-anchors-on-what-every-signer-needs.md`
session error 5.

## markdownlint parses `$…$` as inline math

This repo's markdownlint parses `$…$` as inline math: two unescaped dollar
amounts on one line pair up and swallow the code-span backticks between them,
so a well-formed span reports MD038/MD034. Escape `$` as `\$` outside code
spans. **Why:** #12844 — see
`knowledge-base/project/learnings/2026-11-18-the-adoption-gate-forbade-the-import-and-the-lint-read-my-dollar-signs-as-math.md`.

- **A signal trap runs inside the redirections of the command it interrupted, when bash applied them itself** (a shell function, a builtin or a `{ }` group; an external command's redirect lives in the child, so the trap's fd 2 is untouched) — a handler that reports to fd 2 while `my_fn >/dev/null 2>&1` is in flight writes into /dev/null. Take a private dup at startup (`exec 9>&2`) and report on it (`printf '...\n' >&9`); close it for children that may daemonize (`9>&-`). **Why:** #12736 — the rotation script's partial-store report was silently lost on SIGTERM until a stub-driven signal row caught it. See `knowledge-base/project/learnings/2026-11-13-a-log-marker-gate-matched-the-echoed-workflow-source-and-a-trap-inherited-the-writes-redirect.md`.
- **"Back up, then replace" needs `backup || return`, also under `set -e`.** bash ignores `set -e` in a function that is called
  in a condition (`f || return 1`, `if ! f`), so a failed backup is followed by the overwrite. Test the pair with a `cp` that
  fails for the backup only. See `knowledge-base/project/learnings/2026-12-26-the-backup-failed-and-the-overwrite-ran-because-the-caller-had-switched-set-e-off.md`.
- **Do not TERM a forked child that still carries the parent's destructive EXIT trap.** On bash 5.2 (the ubuntu-24.04 runners) a TERM that lands before the fork drops the inherited traps runs the parent's cleanup in the child and deletes the suite's own directory; bash 5.3.20 lost nothing in 23,729 calls, so a dev host can stay green. A delay before the TERM only narrows the window. Poll with `kill -0` against a deadline, then `wait` for the status (copy `bounded_wait()` in `tests/scripts/test-scratch-residue.sh` and read `BW_RC`, since the function itself always returns 0; under `set -e` its wait line becomes `BW_RC=0; wait "$p" 2>/dev/null || BW_RC=$?`), or stop the watchdog with KILL, which can leave the watchdog's own `sleep` running until it ends. As a second layer, a suite's own EXIT-only cleanup function, set by its top-level shell, can start with `[[ "$BASHPID" == "$$" ]] || return 0` (a `[ ]` test there does not hold, and `return` does not work in an inline trap string). Do not add that guard to a trap set inside `( )`, to a handler that also traps TERM, or to `_soleur_scratch_cleanup`, which a watchdog subshell calls on purpose. **Why:** #13330; see `knowledge-base/project/learnings/test-failures/2026-12-24-a-watchdog-killed-right-after-fork-ran-the-suites-own-exit-trap.md`.
- **A guard must observe EXECUTION, not the decision, and must assert the primary mechanism's own effect, not an end state a backstop also produces.** A ledger the routing function writes before it branches certifies the branch it meant to take (a mutant that skips the branch leaves it green); record where the work actually ran, at the point of execution. A final `kill -KILL` behind a TERM-and-drain reaper leaves the same "no process, no sandbox" end state when the TERM or the drain is deleted, so prove the TERM landed (a marker the job's trap writes outside the cleaned tree). And run a suite whose parallelism knob defaults by core count at the value CI resolves, not the one your machine picks. **Why:** #13051 — three such mutants survived, and the pool-mode signal row passed at 3 jobs locally but would have failed at CI's 1; see `knowledge-base/project/learnings/2026-11-25-my-guards-recorded-what-the-code-meant-to-do-and-my-backstop-hid-the-mechanism.md`.
- **Two limits that give the same answer: a test that reads only the answer does not show which one refused.** When you add or tighten a check before or after another, run the mutants of both again in the same commit, and use an input that only the check under test can refuse, or show that the refused input was still within the other limit. **Why:** #14892 — a final size check hid a size count that charged nothing for strings. See `knowledge-base/project/learnings/test-failures/2026-12-29-a-second-limit-with-the-same-answer-hid-the-first-from-its-tests.md`.
- **A suite that runs a cleanup command gets private roots before its first run, and every "is kept" row gets a removed twin that differs only in the property under test.** Set each sweep-root, state and temp variable the command reads, or mount a private `/tmp`; otherwise the first run sweeps the developer's machine. **Why:** #14608 — the suite swept the real `/tmp`, and its live-owner row stayed green because the sweep never owned the name. See `knowledge-base/project/learnings/2026-12-23-repairing-a-cleanup-command-switched-on-its-wrong-idea-of-dead.md`.
- **A test that observes a runner must run it in the environment its caller gives it, built from an allowlist (`env -i` plus named variables) and proved with a parent sentinel the stand-ins record.** A suite that the runner itself dispatches inherits the leg's exports, so a change keyed on top-level-only state is invisible to it. Make the stand-ins' outputs (exit codes, including 137) cover every branch the runner can take, and require each one to be drawn. **Why:** #13796 — two escalated panels each found a P1 that the nested observation could not see; see `knowledge-base/project/learnings/2026-12-18-a-bound-ratchet-must-observe-the-runner-in-cis-environment-and-enforce-at-dispatch.md`.
- **Splitting or moving a test file: run every guard that selects by name, and compare sets, not counts.** Byte conservation and a green suite say nothing about the readers of the old name. `git grep` the old path and basename, plus the `test-*`, `*.test.*`, `tests/scripts/*.sh` and one-sourced-hop selectors, and run each owning suite by hand: a draft PR's CI skips `test-scripts`. Never re-pin a derived count without a set diff against main. **Why:** #13101 — three registered suites were red and five more silently stopped reading 7,600 lines; see `knowledge-base/project/learnings/workflow-patterns/2026-11-29-a-moved-test-file-leaves-every-guard-that-selects-by-name.md`.
- **When one test process becomes several, give each guarantee of its end an owner that sees the whole family.** The row floor, the line that turns a `FAIL` row red and the list of sourced files each become local. Pin an exact row count per suite, set a failing EXIT trap above the first `source`, and let the shared footer check every sibling against one index. Size the parts from the slowest of several CI runs. **Why:** #13062 — three ways to lose rows and stay green, and two extra cuts; see `knowledge-base/project/learnings/2026-12-30-a-split-suite-needs-a-check-that-sees-the-whole-family.md`.
- **A suite that drives a script with a fixed default path (`${X:-/tmp/name}`) sets a private value once for the whole suite, and one row checks the paths really used.** Setting it per row protects only the rows whose author remembered; the rest share one file with every other copy of the suite, and a mutation battery runs such a copy in the same CI shard. Have the stub log each path it writes, and fail on an empty log. **Why:** #12867/PR #14729; see `knowledge-base/project/learnings/test-failures/2026-12-26-a-suite-inherited-the-scripts-fixed-tmp-default-and-raced-its-own-copy.md`.
- **Read `/proc/<pid>/status` once into a variable (`st="$(</proc/$$/status)"`), and count a stub's records before judging them.** The kernel rebuilds the file for each `read()`, so a `while read` loop on it can skip a line, and a check that looks only for a bad record passes when no record was written. **Why:** #14555 — the loop lost 26 to 42 of 3,000 reads and a mutation row failed at random, twelve weeks after the same fact was first written down. See `knowledge-base/project/learnings/2026-12-26-a-lost-record-read-as-a-clean-run-and-the-shipped-template-was-the-fixture-i-never-ran.md`.
- **A new PATH stub needs one check that the runs resolve it, and a call-log predicate must bound the whole log.** Bash skips a non-executable file on PATH, so a stub left out of the `chmod` line silently runs the real tool and the row can pass either way: assert `[[ "$(PATH="$BIN:$PATH" type -P <name>)" == "$BIN/<name>" ]]` before the first run. Counting lines by verb (`^issue edit`) cannot see any other call; count every line. After adding a signal to a test file, run `scan-ancestor-signal-helpers.py` with `--baseline` (without it the scan only lists and exits 0; see [work-scratch-sandboxes.md](./work-scratch-sandboxes.md)). **Why:** #13127/PR #13168; see `knowledge-base/project/learnings/test-failures/2026-11-30-my-sleep-stub-was-never-executable-and-the-suite-stayed-green.md`.
- **In mutation tests copied to `$TMP`, mutate boolean/constant markers (`s/True/False/`) rather than embedding `cp`/`mv` inside a `sed` replacement on a `>`-redirected line, and pass every `$SCRIPT_DIR`-relative sibling asset via an env-var override on every mutant call.** `fixture-scan.py --rule relative` flags `cp`/`mv` tokens on a redirected line even inside a single-quoted `sed` string, and hardening a sibling-file check from fail-open to fail-closed (`exit 2`) breaks any `$TMP`-copied mutant that lacks the env-var override. **Why:** #12532/PR #13126 — see `knowledge-base/project/learnings/2026-11-30-fail-closed-dependency-path-in-copied-sandbox-mutants-and-completion-floor-trailer-tip.md`.
- **A new kind member (a host, a systemd unit, a credentialed `curl`, a syslog tag) is graded by every repo census of that kind, and path-selected tests never run them.** Before the first push, run the census suites named in the learning's two tables (a keyword grep matches hundreds of files and does not say which are censuses), then push early and read the required `test` check; a `curl` inside a printed string counts as a call site to the credential-trace lint. **Why:** #13157/PR #13376 — four CI reds (Vector AC3, the #7695 walker, credential-persist-home-guard, lint-shell-trace-credential-refusal) from suites the PR never touched. See `knowledge-base/project/learnings/2026-12-03-a-new-host-artifact-is-enumerated-by-repo-census-guards-its-own-suites-never-run.md`.
- **An EXIT trap, and every statement that feeds the state it reports, uses no fallible external — and a runbook remedy command must be checked against what the workflow keys its action on.** Record state the trap prints in pure bash (`LIST="${LIST:+$LIST,}$item"`) at the moment it becomes true; build JSON only on the success path. A dispatch that changes no input is a no-op for a trigger-hash resource, so "re-run the workflow" is not a remedy until you have read the plan condition it waits on. **Why:** #13369 — a fix round swapped `ARR+=(...)` for a jq-built list and the failure report lost its archived ids; the same round told operators to re-dispatch a push that only runs when `deploy_pipeline_fix` is replaced. See `knowledge-base/project/learnings/2026-12-02-the-fix-commits-reintroduced-the-classes-they-closed-and-the-rollback-op-only-re-armed-the-defect.md`.
- **A test whose name says "every" loops over the set, not over inputs you list again, and the set's size is pinned.** Look first for the set in the same file. **Why:** #14892 — "every refusal names the Owner or Soleur" looped over reasons without their subreasons and read 38 of 63 texts, while the complete `REFUSALS` stood in the same `describe`. See `knowledge-base/project/learnings/test-failures/2026-12-29-my-test-said-every-refusal-and-read-the-defaults.md`.
- **A sanitizer or allowlist test needs one fixture character from EVERY class the allowlist keeps and one from EVERY class it strips, plus a pair whose cleaned forms collide.** A fixture that only shows bad characters being removed cannot see drift in the other direction. Also ratchet any verdict floor to the GREEN total in the commit that lands GREEN. **Why:** #13543 — with only lowercase, metacharacter-free names, three allowlist mutants passed the full suite (dropping `A-Z`, keeping `$;|&<>*?`, keeping `\`/`$`), and a floor left at 2966 let the new rows run as no-ops and stay green. See `knowledge-base/project/learnings/2026-12-04-a-retry-bound-counted-windows-nobody-sized-and-a-diagnose-step-that-refuses-mid-run.md`.
- **A shape assertion for a guard pins the condition and its effect as one anchored unit.** Matching only the effect (`RAISE ... USING ERRCODE = 'AP431'`) stays green when the guard becomes `IF false THEN`, so the mutant dies only through a broader body pin and the battery judges it MISATTRIBUTED. Move a census list or a per-file control floor in the same edit as the set it counts, and take every count pin from a measured run. **Why:** #11637, see `knowledge-base/project/learnings/2026-12-07-a-shape-row-anchored-on-the-effect-cannot-see-its-guard-disabled.md`.
- **A test that extracts one block of a document starts on the heading it means and ends on the next sibling of any shape.** Ending on one particular next heading (`/^4\. \*\*/`) lets an edit to that heading run the block on into later sections, so a line moved out of the block still passes. End the block on any column-0 numbered line, bound the enclosing section on its next same-level heading (`/^## /`), and keep the start anchor specific so a reworded start fails closed. **Why:** PR #13876 fix-round (R3b in `cf-access-deploy-token-rotate.test.sh` ends its step on `/^[0-9]+\. /`; the section extract it reads from ends on `/^## /`). See `knowledge-base/project/learnings/workflow-patterns/2026-12-10-a-conflicted-count-pin-is-recomputed-on-the-merged-tree-not-summed.md`.

## A composite action's `inputs.* -> env:` line is a third component, not part of either end

A suite that extracts a composite step's `run:` body and drives it with the env pre-set tests the
script; a census of callers' `with:` values tests the callers. Neither sees the step's `env:` binding,
so `OPT_IN: "true"` (or a binding to the wrong input) stays green in both. Parse the step's `env:`,
require each exact `${{ inputs.<name> }}` expression, and mutate that line in the same row. When the
census reads `with:` values, read raw scalars (a `SafeLoader` without the bool resolver), because
`safe_load` turns `yes`/`on`/`True` into `true` before you can check them. **Why:** #13199/PR #13615
(review P2), a recurrence of #7969/PR #8092 one layer up. See
`knowledge-base/project/learnings/2026-12-06-the-opt-in-was-tested-at-both-ends-and-the-env-binding-between-them-was-not.md`.
