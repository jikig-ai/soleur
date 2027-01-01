# Decisions, #15006

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Should a session's end record an undo (`git reset` of saved work) in the store? | technical | Ruled by CTO agent, 2026-12-31: no, open an issue (177 lines / 5 files) - moving the store back does not hold while the other host still has the commit, and a design that holds needs its own review. (A count of undos was planned and cut again in the third ruling.) |
| The agent text of C6 is false for three of the causes of `copy_behind` | technical | Ruled by CTO agent, 2026-12-31: closed cause `local_change`, `filter_config`, `undo_unknown`; the local-file text only for the first - exit 1 alone does not prove a local file. |
| A lock file, a changed `mergeoptions`, and what counts as `forwarded` | technical | Ruled by CTO agent, 2026-12-31: wait up to 2 s, then `copy_update_failed`; `--no-squash --commit`; the branch has to equal the tip - git can exit 0 without moving the branch. |
| Which branches the deepen fetches | technical | Ruled by CTO agent, 2026-12-31: named ones, at most 20, listed with `ls-remote` first - all branches of a large repository do not fit in 45 s. |
| Where the agent text gets the cause from | technical | Ruled by CTO agent, 2026-12-31: the in-process map, bound to the copy's identity - no new status file. |
| Reflog that expired, a branch made again, the longest wait | technical | Ruled by CTO agent, 2026-12-31: first and last accepted, the second refuses as `undo_unknown` - see Q6. |
| How the `forwarded` line leaves the host | technical | Ruled by CTO agent, 2026-12-31: `infoSilentFallback` - the log shipper drops info lines. |
| A new chat within 60 s after the user moved the file | technical | Ruled by CTO agent, 2026-12-31: `local_change` is shared only between runs that overlap - otherwise the retry does nothing. |
| The card's text for a copy with a local file in the way | taste | Approved by CPO agent, 2026-12-31: one new shared body, no new variant - see `cpo-ruling.md` B. |
| 21 findings of the plan review (locks, undo after new commits, hidden deletions, symbolic refs, lease, queue, and more) | technical | Ruled by CTO agent, 2026-12-31: R1 to R21 in `cto-ruling.md` - reasons are with each. |
| On the leader path the end-of-turn save commits a `knowledge-base/` file that was in the way | technical | Ruled by CTO agent, 2026-12-31: `syncPull` is skipped after a refusal, `syncPush` stays - without it a deploy could delete that work (R3). |
| What the user and the agent do in that case | taste | Approved by CPO agent, 2026-12-31: the agent raises the rescue branch itself once and merges it only after the user agrees (condition 4b). |
| Wording of the local-change text and of the text for card and rescue branch together | taste | Approved by CPO agent, 2026-12-31: the two texts in `cpo-ruling.md`, second ruling. |
| Register text for part B | technical | Ruled by CLO agent, 2026-12-31: acceptable under its R1 to R3 - `undo_kept` was cut afterwards, so its conditions fall away; a final read follows on the code. |
| Only a copy that is behind takes the two workspace locks | technical | Ruled by CTO agent, 2026-12-31: confirmed - every other outcome writes nothing to the copy (S10). |
| A config that changes between the check and git can receive the GitHub token | technical | Ruled by CTO agent, 2026-12-31: a read-only token for the one repository, guards repeated before the deepen - what remains reads only what the copy already holds (S1). |
| The SSH fetch can be sent to another workspace's store path in the same way | technical | Ruled by CTO agent, 2026-12-31: fix the address in the SSH command, in this PR - a teammate could otherwise read the caller's other work (S2). |
| 14 more findings of the security and second architecture review | technical | Ruled by CTO agent, 2026-12-31: S3 to S16 in `cto-ruling.md`. |
| "Sync now" can report a failure while a save holds the git lock | technical | Ruled by CTO agent, 2026-12-31: accepted and recorded in ADR-358 (S14). |
| The findings of the 16 review seats on the code | technical | Ruled by CTO agent, 2027-01-01: V1 to V13 in `cto-ruling-review.md` - reasons are with each. |
| Agent texts after the review, the runbook cells, and how to stop the step in production | taste | Approved by CPO agent, 2027-01-01: `cpo-ruling-review.md` with its addendum; the card does not change. |
| An agent that was already running may not know why the card shows | taste | Accepted by CPO agent, 2027-01-01: until `WORKTREE_CARRY_UNSAVED=true`, tracked in #14011 - no work is lost, and a new chat knows. |
| Register and audit text after the review | technical | Ruled by CLO agent, 2027-01-01: E1 to E21 in `clo-review-read.md` - applied word for word. |
| The card can go while a rescue branch exists only in the store | technical | Ruled by CTO agent, 2027-01-01: not in this PR (V6). Recorded on #14011 and not as an issue of its own, because there is no design to measure. |
| Node reports a git that ended just as its timeout fired as a success with cut output; the session-end and GitHub runners have that gap too | technical | Ruled by CTO agent, 2027-01-01: fixed in this PR for reads only (status, remote, rev-list, diff, ls-files, rev-parse, ls-remote); writes, fetch and push still succeed - a cut `diff` reads as "no collision" and an empty rescue list clears the card. |
| The fresh clone's `show-ref` read every failure as "no saved branch" | technical | Ruled by CTO agent, 2027-01-01: only exit 1 means absent, every other failure keeps the card - otherwise a late "yes" would clear it. |
| Staged work, or a `.git` in a folder of tracked files, is deleted when a file or link takes the folder's place | technical | Ruled by CTO agent, 2027-01-01: one rule for what may stand where the merge puts a file (W1), in place of V1's special case - the seat's fix left three shapes open. Changed while it was built: nothing staged may lie below a new submodule either, because git then exits 0 and leaves the submodule out of the index (measured with plain git); nothing of the user's is lost there, but the next commit would remove the submodule. |
| What a failed merge leaves, and its name in the log | technical | Ruled by CTO agent, 2027-01-01: W2 - `git_lock_file` and `checks_timeout` in code, the rare rest as text. |
| The other host frees its leases at shutdown before the last saves end | technical | Ruled by CTO agent, 2027-01-01: text here, code in #14713 (W3). |
| A planted ref can change a teammate's card in a shared copy | technical | Ruled by CTO agent, 2027-01-01: text (W4) - only the reason we gave was wrong. |
| A card stays on a branch that was never saved, after an outage | technical | Ruled by CTO agent, 2027-01-01: after a fetch that succeeded the existing check may remove it, and the outcome stays `not_compared` (W5); the CLO agent approved this form (E27 to E29). |
| The cut-off answer in the KB sync's runner | technical | Ruled by CTO agent, 2027-01-01: fixed here (W6). `SnapshotRepo.git` (`worktree-snapshot.ts`), `runGit` in `compound-promote-create-gates.ts` and the `ls-files` of `context-queries-hook.ts` have the gap too and are not changed. |
| The agent forgets a local change after an outage | technical | Ruled by CTO agent, 2027-01-01: text, no code (W7); the CPO agent's new sentence removes the false denial. |
| Can the user's agent remove a setting from the copy's git config | technical | Ruled by CTO agent, 2027-01-01: no, the sandbox protects that file (W8); the runbook says so. |
| Register text after fix round 1 | technical | Ruled by CLO agent, 2027-01-01: E22 to E35 in `clo-review-read.md` - applied word for word. |
| Staged and other unsaved work that git drops beside the changed paths (third time) | technical | Ruled by CTO agent, 2027-01-01: one rule around every path that the saved work changes or deletes, in the index and on the disk (X1, X3), and no sparse copies (X2) - W1 was a list of the shapes that somebody had tried. `cto-ruling-fix-round-2.md` |
| A `.git` in a folder where the saved work adds a submodule (VF2) | technical | Ruled by CTO agent, 2027-01-01: any `.git` there stops the step (X9) - asking git whether the repository works accepts broken ones, and the user can clear the stop |
| An ignore rule in the saved work hides unsaved files (VF1) | technical | Ruled by CTO agent, 2027-01-01: text only (X10) - every `git pull` does the same, and a stop would hold up harmless copies for good. Wording: CLO E42 to E44 |
| Nobody replaces a copy on a guess | taste | Ruled by CPO agent, 2027-01-01: each member with work in the copy first confirms that they see it elsewhere - no log line proves that one user's save worked. `cpo-ruling-review.md`, item 7 |
| Register text after fix round 2 | technical | Ruled by CLO agent, 2027-01-01: E36 to E41 in `clo-review-read.md` - the register names what is protected instead of each case, and the runbook's new rule never holds up an erasure. Applied word for word. |
| How long the look at the files may take (SEC9, PERF-10, PERF-11) | technical | Ruled by CTO agent, 2027-01-01: no count; it pauses every 10 ms and ends with the 20 s of the checks (Y1) - no number separates an attack from an honest large save |
| A setting that makes git merge without the content (SE17) | technical | Ruled by CTO agent, 2027-01-01: pin `pull.twohead=ort`, and refuse merge options for a branch with `=` in its name (Y2) - these are the only two places besides our own command line |
| A repository of the user's where the saved work adds a submodule (AN12) | technical | Ruled by CTO agent, 2027-01-01: a working one stays; any other is moved as a whole folder (Y3, changes X3 and X9) - the agent's sandbox cannot move one that lies directly in the workspace folder |
| The token's `scope` after the merge of `main` (H1) | technical | Ruled by CTO agent, 2027-01-01: no code (Y4) - the only caller asks for read permission, and GitHub enforces it |
| "Write to us" for a repository that the agent cannot move | taste | Ruled by CPO agent, 2027-01-01: good enough for this merge, if the text names hello@soleur.ai, we answer the same day, and a server-side way is on record - it is rare and nothing is lost; the second user who writes ends it. `cpo-ruling-review.md`, item 9 |
| Register text after the full panel | technical | Ruled by CLO agent, 2027-01-01: E45 to E48 in `clo-review-read.md` - a deletion is kept under the same name only, and the register no longer counts the limits. Applied word for word. |
| A failed `git status` leaves knowledge-base files unsaved without a word (OB17) | technical | Ruled by CTO agent, 2027-01-01: one warning, in this PR (Y10, replaces the last part of Y8) - 38 lines, and today nobody learns of it |
| The server moves a repository aside when the user asks | technical | Ruled by CTO agent, 2027-01-01: not in this PR, issue #15110 (Y11) - a new write path at an agent's word needs its own security read. Trigger: the second user who writes |
| The automatic commit takes the files of another git repository under `knowledge-base/` | technical | Ruled by CLO agent, 2027-01-01: the release waits until it does not - a push cannot be taken back, and the user never gave us these files (`clo-review-read.md`, section 10) |
| How it stops doing that | technical | Ruled by CTO agent, 2027-01-01: the commit leaves out new files below any folder with a `.git` (Y12, replaces Y6) - it also closes the same way in through the pull from GitHub, which is open on `main` |
| Is the condition of the CLO met | technical | Ruled by CLO agent, 2027-01-01: yes, in form 1 - each fault of the rule ends on the side of not publishing (`clo-review-read.md`, section 11, E54 to E56) |
| Does the agent get a sentence on new files that the automatic commit leaves out | taste | Ruled by CPO agent, 2027-01-01: no - its text shows only with a card or a rescue branch. A daily check and an issue instead: #15115 (`cpo-ruling-review.md`, item 10) |

## Not decisions

The planning agent skipped the registry check for community skills and external research on 2026-12-31: this is an internal server change, a registry query would send project details outside, and git itself was measured.
