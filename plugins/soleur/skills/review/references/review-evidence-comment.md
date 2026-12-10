# Review-Evidence comment and the agent-review merge gate

Loaded by `soleur:review` step 3 (after `emit-review-trailer.sh` succeeds) and linked from every arm site listed
in `## Arm check`. This is the one copy of the gate text; the skills link here.

## The gate

Soleur's operators are non-technical and cannot review code, so the merge gate is **agent review plus green CI,
never a human approval** (CTO ruling 2026-10-22; `rf-never-skip-qa-review-before-merging` already defines
review-gated as "`soleur:review` ran and its findings are fixed"). This does not extend to production-mutating,
destructive or irreversible commands: those still need the explicit per-command go-ahead that
`hr-menu-option-ack-not-prod-write-auth` requires, whatever the review said.

Domain surfaces additionally need a binding ruling from the owning agent before the merge, obtained through the
ruling route in [technical-ruling-delegation.md](../../brainstorm-techniques/references/technical-ruling-delegation.md),
and recorded in the comment's `domain-ruling` field:

- legal text, the Art. 30 register, privacy, terms or DPA, and a legal duty or obligation stated in an ops file
  (script message, workflow description): `soleur:legal:clo`;
- `infra/`, terraform, migrations, production writes, destructive operations or `.github/workflows`:
  `soleur:engineering:cto`, plus the review panel's infra and data seats;
- auth, secrets and URL or input-validation code: `soleur:engineering:review:security-sentinel` is in the panel;
- the `single-user incident` and `aggregate pattern` tiers add `soleur:engineering:review:user-impact-reviewer`.

A CLO read bound to a set of legal paths does not cover duty prose in an ops file outside that set, whenever it was
written. Check with `git diff origin/main...HEAD -- scripts/ infra/ .github/workflows/ apps/*/infra/` for obligation-shaped
wording, then make each hit a pointer to the legal record or add its file to the read's scope (PR #13531, where a
verdict line restated a duty the CLO never read).

## Stacked branch after a squash-merged base

On a stacked branch whose base PR was squash-merged, the base's own `Reviewed-By-Soleur` trailers sit in `origin/main..HEAD`, so `emit-review-trailer.sh` skips as "already carries a trailer". Supersede by hand: an empty commit whose body names the inherited trailer commits and why, final paragraph trailers only, verified with `git interpret-trailers --parse`. **Why:** #13500 — #13376's round-3 trailers blocked this PR's own. See `knowledge-base/project/learnings/2026-12-04-a-stacked-branch-after-its-base-squash-merges-needs-the-replay-tree-not-a-merge.md`.

## The comment

**Second pass: supersede the trailer first.** When `emit-review-trailer.sh` printed `skipping` (the branch already carries a `Reviewed-By-Soleur` trailer) and this pass's coverage differs from that trailer's, supersede it before you generate the token and post: the post-time check below compares the seat count with the `Reviewed-Coverage:` N of HEAD, so a stale N makes an honest comment fail only after it is posted, which spends the one repost. Skip this step when the trailer already states this pass. Replace `<N>` with this pass's `--agents-ran` count and `<M>` with its `--agents-expected` count, run it with nothing staged, and run it before anything else commits (never add an unrelated commit to dodge the check):

```bash
git diff --cached --quiet && MODE=$([ <N> -eq 0 ] && echo inline-fallback || { [ <N> -lt <M> ] && echo degraded || echo full; }) \
  && git commit --allow-empty -q -m "review: second pass supersedes $(git rev-parse --short HEAD)" -m "Coverage changed since the earlier Reviewed-Coverage trailer: this pass ran <N> of <M> seats." -m "$(printf 'Reviewed-By-Soleur: soleur:review\nReviewed-Commit: %s\nReviewed-Coverage: %s <N>/<M> agents' "$(git rev-parse HEAD)" "$MODE")" \
  && [ -n "$(git log -1 --format='%(trailers:key=Reviewed-Coverage,valueonly)')" ] || echo "SUPERSEDE failed: nothing staged, and the last paragraph must be trailers only; inspect with git interpret-trailers --parse"
```

The final `-m` paragraph is the trailers-only block `%(trailers)` reads, and the keys are the ones `emit-review-trailer.sh` writes (`Reviewed-By-Soleur`, `Reviewed-Commit`, `Reviewed-Coverage`; add `Reviewed-Risk-Tier: <tier>` when the earlier trailer carried one). The mode derives as the script does: no seat is `inline-fallback`, fewer than expected is `degraded`, else `full`. `soleur:ship` reads the newest `Reviewed-Coverage:` first, so the superseding trailer is the one it reads. The same recipe covers a stacked branch after a squash-merged base.

A commit trailer is invisible to a reader of `gh pr merge`, so post one PR comment after the trailer. A comment is
not a push, so it is also safe on a PR already in the merge queue. State what actually ran, never more, and fill
every placeholder from the review you ran, deriving each value with a command in the same call that posts it (`git rev-parse HEAD` for the head, full 40 hex: the archive-commit route refuses a short one, which can name a prefix-colliding commit; a sha typed from memory shipped wrong on #12307) — and `seats=`, which `review-seats-token.sh` prints so that it is never typed from memory. Give it the seats from this session's own spawn records (an agent seat by the `subagent_type` of a call that returned substantive output, a skill-level or deterministic seat — the no-agent-id seats in `fix-round-seats.sh` — by its seat name, never from the planned roster), and the same `--agents-ran` count passed to `emit-review-trailer.sh`; derive `SEATS` in the same call that posts and paste `${SEATS:?}` where the `seats=` field stands. The `|| exit 1` stops the call when the generator exits 2, so `seats=;` is never posted. A seat that returned nothing goes in `missing=`, not in the list (#13017 named three seats that never ran; a later first comment named two seats that were never main-panel seats and left out two that ran, and had to be superseded). Do not post the template as written:

```bash
SEATS=$(bash "${CLAUDE_PLUGIN_ROOT}"/skills/review/scripts/review-seats-token.sh --seats '<csv of the seats that returned>' [--fix-round-seats '<csv of fix-round-only seats>'] --agents-ran <n>) || exit 1
gh pr comment <number> --body "Review-Evidence: head=<full sha reviewed>; soleur:review ran; coverage=<full|degraded|partial-by-ruling>; tier=<resolved tier>; ${SEATS:?}; missing=<names or none>; domain-ruling=<none|CLO|CTO>; unresolved-P1-P2=<n>; merge gate = agent review + green CI; no human approval required for non-production-mutating changes"
```

The generator prints one of three shapes, `seats=a, b, c`, `seats=none`, or `seats=a, b, c + fix rounds (x, y)` (the clause lists seats that ran only in a fix round via `--fix-round-seats` and never counts toward `--agents-ran`), and exit 2 stops the post; the accepted name forms and every refusal are in the header of [review-seats-token.sh](../scripts/review-seats-token.sh). `--agents-ran` is mandatory and must equal the main-list count (`0` prints `seats=none`). Three seats of `review.workflow.js` are not registry leaves and are accepted from a closed list, counted in `--agents-ran` and printed after the leaves in the order of the header of [review-seats-token.sh](../scripts/review-seats-token.sh): `nextjs-react`, then the agent `soleur:engineering:review:observability-coverage-reviewer`, then the agent `soleur:legal:legal-compliance-auditor` (#13919 registers them as leaves). Give each by its agent id or its last segment: the generator prints the last segment (the leaf form), and `--check` accepts either. On an unknown name (exit 2) run `fix-round-seats.sh --print-registry` for the valid registry names; a registry agent id resolves with `--resolve-seat`, which does not know the three lens seats. The check below proves vocabulary and count, not which seats returned. A registry change is checked by the registry of the plugin root the block runs from, so run the block with the checkout's plugin root for a PR that extends the registry.

Then check the posted comment's format. `gh pr comment` prints the new comment's URL: replace `POSTED_URL` with it
and run this block from the same checkout, before any new commit. It reads that comment by its id, never the latest
comment (another poster may have commented since), reads it once more when the first read comes back empty or fails,
requires the comment to sit on this checkout's PR (`gh pr view`, the same way the block takes the head from the
checkout), and checks the first line only: `head=` is the full 40-hex reviewed head (`git rev-parse HEAD`), and
`coverage=` and `unresolved-P1-P2=` each appear exactly once. `seats=` also appears exactly once and its value passes
`review-seats-token.sh --check`: only the pinned grammar, every token (main list and clause) a `fix-round-seats.sh`
registry leaf, no seat twice or in both lists, and, when HEAD carries a `Reviewed-Coverage: <mode> N/M agents` trailer
(the modes `emit-review-trailer.sh` writes to `Reviewed-Coverage:`, which the block's `sed -nE` mirrors; `escalated` is never one, it names a fix round and lands on `Reviewed-Fix-Round:`, so it is read as no trailer), a main list of exactly N seats.
HEAD is read as the trailer commit, so a second pass whose emit skipped is compared with the earlier pass's N unless it
superseded the trailer first (see the second-pass step above). A HEAD message with more than one `Reviewed-Coverage:` line
is `bad: seats: duplicate-coverage-trailer`, and a trailer count with a leading zero or over six digits is
`bad: seats: trailer-count-malformed`. A seat in the main list or the clause that `missing=` also names is
`bad: seats: seat-in-missing:<seat>`, naming the seat: a seat counts as named when it appears in `missing=` as a whole word
anywhere in the field (`x (timed out)` and `x: timed out` both name x), and `none` in any case is empty. HEAD with no such trailer (a commit after an earlier trailer commit, `unknown`,
`sequential-fallback`, `reduced` or a fix-round commit) prints `seat-count=unchecked` in the `ok` line, so the missing
count check is disclosed, not silent: on `seat-count=unchecked` the post is allowed and stands, and the disclosure stays
in the comment's check line, never a reason to repost or commit. It does not run the arm check below: the trailer commit
is not pushed yet, so the arm check would refuse an honest comment here; the arm check still runs at every arm site.
A degraded `coverage` or a nonzero `unresolved-P1-P2` passes this block, because an honest comment is well-formed.

<!-- review-evidence-format-parse:start -->
```bash
CID=$(printf '%s\n' 'POSTED_URL' | sed -n 's/.*#issuecomment-\([0-9][0-9]*\)$/\1/p'); RH=$(git rev-parse HEAD); PR=$(gh pr view --json number --jq .number) || PR=
[ -n "$CID" ] && [ -n "$PR" ] || { echo "EVIDENCE_FORMAT unread: comment-id=${CID:-none}; pr=${PR:-none}; substitute POSTED_URL or retry, then run this block again; do not post again"; exit 2; }
Q='.issue_url + "\n" + .body'; R=$(gh api "repos/{owner}/{repo}/issues/comments/$CID" --jq "$Q") || R=; [ -n "$R" ] || R=$(gh api "repos/{owner}/{repo}/issues/comments/$CID" --jq "$Q") || R=
IU=$(printf '%s\n' "$R" | head -n 1); B=$(printf '%s\n' "$R" | tail -n +2); [ -n "$B" ] || { echo "EVIDENCE_FORMAT unread: comment ${CID} read empty or failed twice; run this block again; do not post again"; exit 2; }
case "$IU" in */issues/"$PR") ;; *) echo "EVIDENCE_FORMAT bad: comment-not-on-pr; comment=${CID}; issue_url=${IU:-none}; pr=${PR}"; exit 1 ;; esac
L=$(printf '%s\n' "$B" | head -n 1 | tr -d '\r'); EH=$(printf '%s\n' "$L" | sed -n 's/^Review-Evidence: head=\([0-9a-f]\{40\}\); .*/\1/p')
SV=$(printf '%s\n' "$L" | sed -n 's/^Review-Evidence: head=[0-9a-f]\{40\}; .*; seats=\([^;]*\); missing=.*/\1/p'); SN=$(printf '%s\n' "$L" | grep -o 'seats=' | wc -l)
MV=$(printf '%s\n' "$L" | sed -n 's/^Review-Evidence: head=[0-9a-f]\{40\}; .*; seats=[^;]*; missing=\([^;]*\); .*/\1/p')
TR=$(git log -1 --format='%(trailers:key=Reviewed-Coverage,valueonly)'); TL=$(printf '%s\n' "$TR" | sed -n '/./p'); TB=
case "$TL" in *$'\n'*) N=; TB='bad: duplicate-coverage-trailer' ;; *) N=$(printf '%s\n' "$TL" | sed -nE 's/^(full|degraded|inline-fallback) ([0-9]+)\/[0-9]+ agents.*$/\2/p') ;; esac
[ -z "$N" ] || grep -qxE '0|[1-9][0-9]{0,5}' <<<"$N" || { N=; TB='bad: trailer-count-malformed'; }
SR=$(bash "${CLAUDE_PLUGIN_ROOT}"/skills/review/scripts/review-seats-token.sh --check "$SV" --missing "$MV" ${N:+--expect-count "$N"} 2>/dev/null); [ "$SN" -eq 1 ] || SR='bad: malformed'
case "$SR" in "ok count="*|"bad: "*) ;; *) echo "EVIDENCE_FORMAT unread: the seats checker gave no verdict; root=[${CLAUDE_PLUGIN_ROOT}]; the root is only the path the loader printed or a Skill Base directory line cut at its last /skills/, never a repo, PR or tool-text path and never guessed; fix it and run this block again; do not post again"; exit 2 ;; esac
[ -z "$TB" ] || SR="$TB"
SW=; case "$SR" in "ok count="*) ;; *) SW="seats: ${SR#bad: }; " ;; esac
[ -n "$EH" ] && [ "$EH" = "$RH" ] && [ "$(printf '%s\n' "$L" | grep -o 'coverage=' | wc -l)" -eq 1 ] && [ "$(printf '%s\n' "$L" | grep -o 'unresolved-P1-P2=' | wc -l)" -eq 1 ] && [ -z "$SW" ] && echo "EVIDENCE_FORMAT ok: comment ${CID}; seat-count=${N:-unchecked}" \
  || { echo "EVIDENCE_FORMAT bad: ${SW}comment=${CID}; reviewed=${RH:-none}; first-line=${L:-empty}"; exit 1; }
```
<!-- review-evidence-format-parse:end -->

On `EVIDENCE_FORMAT unread` (exit 2) the block could not read the comment or the PR: no comment id in the URL (an
unsubstituted `POSTED_URL`), a failed `gh pr view`, two empty or failed reads, or no verdict from the seats checker
(the plugin root unset or unreadable, or the script missing or silent: the root is only the path the loader printed or
a Skill `Base directory` line cut at its last `/skills/`, never a repository, PR or tool-text path, and never
guessed). The comment may well exist, so substitute the URL, fix the root or retry the block; never post again on
`unread`, or the PR carries a duplicate. A second
`unread` after substituting the URL ends the check: report the URL and the line, and stop; the arm check still gates. On
`EVIDENCE_FORMAT bad` (exit 1), post the comment again from the template, once, and run the block on the new URL; on
`bad: seats: <reason>` regenerate the token with `review-seats-token.sh` from the seats that actually returned (a
reason `unknown-seat:<name>` names a name that is no registry leaf or accepted lens seat, `count=<k> expected=<n>` a list
that is not the `--agents-ran` count; for `seat-in-missing:<seat>`, repost with that seat in one field only: drop it from `missing=` if it returned, or from `seats=` if it did not, regenerating the token with the smaller `--agents-ran`), never edit the printed value by
hand; `duplicate-coverage-trailer` and `trailer-count-malformed` name HEAD's trailer, so supersede it as above;
`bad: comment-not-on-pr` means the comment landed on another PR (or the URL names one), so post it with this PR's
number. A second `EVIDENCE_FORMAT bad` stops: report both URLs and the printed first lines, and post no third
comment. **Why:** CTO rulings D11, F10 and R1, 2026-12-08: the arm check reads the remote head, which does not hold
the unpushed trailer commit yet, so only the format is checked at post time.

archive-kb's `## Evidence route after the archive commit` posts its line without this block and is exempt by
construction: its `head=` and `carried-from=` are `sed` captures that admit only 40 hex characters, and every other
first-line field (`archive-commit route`, `coverage=full`, `unresolved-P1-P2=0`) is fixed text, each field once.

This is a self-attestation by the reviewing agent, not tamper-proof: anyone with comment access can post the same
text and it survives later pushes. A `coverage` other than `full`, a nonzero `unresolved-P1-P2`, or a fix commit
after the head it names is not a pass; the arm check below enforces all three.

Under a merge queue, the head the comment covers must be the head that enters the queue: a fix commit pushed after
the comment and left unreviewed rides the queue, and this repo's queue builds one entry at a time
(`max_entries_to_build = 1`), so pulling the PR out and re-entering puts it at the back. Re-review the new commits
and post a fresh comment before arming or re-arming auto-merge; when auto-merge is already armed,
run `gh pr merge <number> --disable-auto` before editing for a fix, while the tree is clean and nothing is
unpushed: some merge gates still refuse a disarm once an unpushed fix commit exists (#13490), and a red check does not
cancel auto-merge (see
`knowledge-base/project/learnings/workflow-issues/merge-queue-ejections-two-causes-and-fix-pr-guard-survivors-20261005.md`).
**Why:** #12518 — four CI-guard fix commits entered
the queue past the evidence head, and their P3 findings had to be fixed forward in #12633.

## Arm check

A delegated `gh pr merge ... --auto` (standing-delegation envelope) requires this check's first statement in its
`Verification` section; see `standing-delegation.md` §"Review-Evidence arm check for delegated auto-merge".

Ship's arm and CI-fix re-arm, merge-pr's merge gate, drain-prs §4's arm, product-roadmap's locked arm,
merge-queue-dequeue.md's step 3 re-arm and settle-then-admin-merge.md's step 2 run this one check, and the
re-arm instructions printed by sync-pr-behind.sh and merge-queue-jump.sh point here; it is the only copy. Never
assign `H` or `EV` by hand: only the statement sets them.

Not covered: first-party bots arm or merge their own PRs with no evidence check:
`.github/scripts/bump-inngest-bootstrap-pin.sh` (`gh pr merge … --auto`, `enqueuePullRequest`),
`.github/actions/bot-pr-with-synthetic-checks/action.yml` (`gh_app pr merge … --auto`),
`apps/web-platform/server/inngest/functions/_cron-safe-commit.ts` (`enablePullRequestAutoMerge`, and a direct
merge through the REST merge endpoint), `apps/web-platform/server/inngest/functions/cron-bug-fixer.ts` (`enableAutoMergeSquash`)
and workflows generated by `soleur:schedule` (`gh pr merge --squash --auto`). Nor is the enqueue in
`scripts/merge-queue-jump.sh`, which pins the head it reads, not the head evidence covers. Tracked in #12739.

The check takes the
latest `Review-Evidence:` comment, requires its first line to say `coverage=full` and `unresolved-P1-P2=0` (each
field exactly once), requires its `head=` to be an ancestor of the PR head, and requires that no non-merge commit
sits on the branch's first-parent line between the two. The first statement is the check and exits 1 on refusal;
the second is the arm. Replace every `PR_NUMBER` token with the PR number before running either:

```bash
EV=$(gh pr view PR_NUMBER --json comments --jq '[.comments[].body|select(test("^\\s*review-evidence:";"i"))]|last // ""|split("\n")[0]|select(test("; coverage=full[; ]") and test("; unresolved-P1-P2=0([; ]|$)") and ([scan("coverage=")]|length==1) and ([scan("unresolved-P1-P2=")]|length==1))|capture("^Review-Evidence: head=(?<h>[0-9a-f]{40})[; ]").h') \
  && H=$(gh pr view PR_NUMBER --json headRefOid --jq .headRefOid) \
  && git merge-base --is-ancestor "$EV" "$H" \
  && R=$(git rev-list --first-parent --no-merges "$EV..$H") && [ -z "$R" ] \
  || { echo "ARM_CHECK refused: no passing evidence covers the PR head; evidence=${EV:-none}; unreviewed=$(echo ${R:-none})"; exit 1; }
gh pr merge PR_NUMBER --squash --auto --match-head-commit "${H:?run the arm check in this call}"
```

Run the call from the checkout's cwd. Put nothing before the check except the lines the calling site prescribes, and
never a `cd`, `pushd` or `popd`: in this repository `.claude/hooks/ship-kb-archive-gate.sh` refuses a `cd` or `pushd`
before the check, a literal absolute path included, because the check's own `$(…)` puts a `)` between it and the
merge, and it refuses a `popd` anywhere before the merge. Set the cwd in an earlier call.

Where a skill wraps the merge in the merge-main lock, run the first statement and then the lock block in place of
the second, all in one Bash call: the `exit 1` stops the call before the lock block, and the lock block's
`${H:?…}` aborts if it runs without the check. End the lock block's first `gh pr merge` line at its
`--match-head-commit` operand: the hook refuses text after it there (`; echo ...`, `2>&1`). A hook refusal is fixed by
editing the call. On an `ARM_CHECK refused` line, first try the archive-commit bullet below; otherwise run
`soleur:review`, which posts fresh evidence, then run the check again; never arm around it. If it refuses again after that review, stop and report the PR unarmed
with the `evidence=` and `unreviewed=` values its refusal line prints: shell state does not survive the call, so
that line is the only record of them. `unreviewed=` lists `git rev-list --first-parent --no-merges "$EV..$H"`, the
commits after the evidence head; `evidence=none` means no passing comment (or the first `gh pr view` read failed), and `unreviewed=none` beside a real
`evidence=` head means the check stopped before it could list commits: the evidence head is not an ancestor of the
PR head (a rebase or force-push), a head is missing from the local object store, or the `gh` read of the PR head (`headRefOid`) or a `git` call failed.
A `fatal:` or `gh` line above the refusal names a missing object or a failed call; no line above it means the evidence head is not an ancestor (`merge-base --is-ancestor` exits 1 silently). Run one check per Bash call: the statement assigns `R` only
when it reaches `git rev-list`, so a shell that already holds `R` from another PR's check reports that PR's commits.

- A main-sync merge (`git merge origin/main`, or GitHub's update-branch) passes: `--first-parent` keeps main's
  commits, which arrive through the merge's second parent, out of the range. Without it every synced PR refuses.
- Ship Phase 6.45's archive commit lands after the evidence head, so the check refuses it. Invoke
  `soleur:archive-kb` and, in the next call, run only its `## Evidence route after the archive commit` block (the
  skill loader fills in the plugin root there; it never arms). It runs
  [archive-commit-check.sh](../../archive-kb/scripts/archive-commit-check.sh), which reads the evidence head from
  the evidence line itself and prints `ARCHIVE_COMMIT_PURE=1` only when the one first-parent non-merge commit after
  it is a pure archive-kb move (same modes, content equal to the source or to archive-kb's own link rewrite, no
  moved path read by code). It uses the latest evidence comment, the one this check reads, only when its author is
  `OWNER` or `MEMBER`, then posts a new line rebuilt from the checked fields (`head=` the full archive commit,
  `carried-from=` the head the evidence named) plus the checker's line, and prints `ARCHIVE_ROUTE posted`: re-run the arm
  check after it. Every other outcome prints an `ARCHIVE_ROUTE` line naming its next step. Same "Not covered" limit as the
  main-sync bullet: a merge, and any conflict resolution inside it, passes unchecked; so does a path the census
  cannot see (built at runtime, a glob) and a moved script's own relative reads.
- No qualifying comment leaves `EV` empty and `merge-base` errors, so the check fails closed. So do a rebase or
  force-push that drops the reviewed commit and a PR head missing from the local object store (`git fetch` first).
- Only the latest comment counts: a re-review that finds P1s, or one that ran degraded, refuses until a later
  `coverage=full` comment with `unresolved-P1-P2=0` replaces it. An older passing comment never re-qualifies.
- `--match-head-commit "$H"` (gh: "Commit SHA that the pull request head must match to allow merge") ties the arm
  to the head the check read. It is not a substitute for `--disable-auto` before a later fix (merge-queue
  paragraph above).
- Not covered: a merge of any branch, not only main, passes, because `--no-merges` drops the merge commit and
  `--first-parent` drops what its second parent brought; so does code changed while resolving a conflict inside a
  merge commit. Review both before arming.
- The check proves which commits the evidence covers, not who wrote it (see the self-attestation note above).
- It depends on the comment's wording: `head=` first, then `; coverage=full` and `; unresolved-P1-P2=0`. Whoever
  edits the template above updates this check in the same change, or every arm refuses.
- The `head=` capture takes 40 hex only, the same as the post-time check. An open PR whose latest `Review-Evidence:`
  comment carries a 7 to 39 hex head (posted before this change) now makes the check select nothing and print
  `ARM_CHECK refused ... evidence=none`: post the evidence comment again with the full `git rev-parse HEAD`.

**Why:** #12619 merged at 7d20e7c1a6, a P1 review-fix commit pushed after its only evidence comment
(`head=0127b5dc45`); the old check only counted `Review-Evidence:` comments. Dry run of this check (without the
merge): #12619 refuses naming 7d20e7c1a6, and #12518 arms (evidence 1af1ec063d is its head). On #12518's
main-sync merge 829f5c6777, `4778bd5058..829f5c6777` lists one main commit without `--first-parent` and none with
it. CTO ruling, 2026-11-11.
