# Tasks: flush web-1's unsaved work and count what is left (#12870)

Derived from `knowledge-base/project/plans/archive/20261228-222608-2026-12-27-feat-web1-worktree-flush-and-unflushed-count-plan.md`,
which holds the rulings, guards and acceptance criteria. Plan only: each phase is one pull request and
starts on the owner's go. No production act runs without the owner's typed go naming the exact command.

## Before Phase 1

- [ ] 0.1 CPO sign-off holds (signed off with conditions, 2026-12-27; PR 1 may start).
- [ ] 0.2 Run each phase's tests through the affected gate, and rely on CI's required `test` check on the
      pushed head.

## Phase 1 (PR 1): the read-only count

- [x] 1.1 Real-git tests first, over a store built by the real push path, including a shallow one.
- [x] 1.2 `worktree-snapshot.ts`: the reproducible snapshot of one tree, computed from a server-owned git
      directory on the encrypted volume, ignoring the tree's own git config. Needs a snapshot environment
      and linked-worktree support that `git-isolated-push-dir.ts` and `git-hardened-env.ts` lack today.
- [x] 1.3 `git-data-flush-refs.ts`: the only builder and parser of the R1 grammar.
- [x] 1.4 `worktree-flush-count.ts`: `CountResult` is `complete` with totals or `unknown` with reasons, so a
      zero without a full read cannot be expressed. An empty listing needs proof that the roots were read.
- [x] 1.5 Build the executor as `dist/server/worktree-flush.cjs` in `build:server`; smoke-test it in the
      image. It starts Sentry and flushes it before exit.
- [x] 1.6 `flush-count` in `ci-deploy.sh` and the workflow verb `count`. It names its host, refuses on any
      other and is never fanned out. The host adds up one result per root; a missing one is `unknown`.
      Add `scripts/worktree-flush-status.sh`, which reads the latest result; `--self-test` fails if it cannot.
- [x] 1.7 ADR, C4 and census corrections.
- [ ] 1.8 Run the count on web-1 (typed go). Record duration and memory. Before Phase 2 every unsaved tree
      reads as unflushed: this first number measures scale, not progress. Record the app's latency too, and set
      the 40-minute budget and the 300 seconds per copy from the measured times. Nothing but the time limits can stop a count without
      SSH, so choose a quiet hour; if the app's latency doubles, lower the budget before the next count.
      Not before the corrected Privacy Policy, DPD and GDPR Policy of PR 1 are live (CLO, 2026-12-28).
- [ ] 1.9 After the merge: `mint-inngest-bootstrap-tag.yml` cuts the next `vinngest-v*` tag, because `vector.toml` changed; a small PR then
      moves the pin. Until then exactly one row (GuardA, drifted: `vector.toml`) of `cloud-init-inngest-bootstrap.test.sh` is red by design.

## Phase 1b (two code PRs, then the text PR): keep unsaved copies across a deploy

The owner gave the go to start on 2026-12-29. Switching on needs its own typed go. Binding rulings of 2026-12-29:
`cto-ruling-phase-1b.md` and its amendment `cto-ruling-pr-1b-1.md` beside this file (design, guard contract, alerts) and
`knowledge-base/legal/audits/2026-12-29-clo-ruling-14806-unsaved-copies-across-deploy.md` (conditions A1 to A11, B1 to B8, R1 to R5, and Addendum 3).
`cpo-signoff-phase-1b.md` beside this file holds the CPO's conditions for each PR and for switching on.
They replace the single 60 s check of the first draft. Each task starts with its failing test.

PR 1b-1, disconnect record and session start:

- [x] 1b.1 Migration: `workspaces.repo_disconnected_at`, set by a trigger when a non-null `repo_url` changes; with its down file (A4). A corrected
      address of the same repository sets nothing (S1). Cleared at account deletion where no member is left.
- [x] 1b.2 Session start deletes a copy older than that time, in both dispatchers. An unreadable time (S3), or times too
      close to order (S2, 10 minutes), deletes nothing and is reported (A4).
- [x] 1b.2a In the same PR: the five published sentences, their mirrors and hashes, and the PA-17 register paragraph (CLO follow-up).
- 1b.3 moved to PR 1b-2 (CTO ruling Q11), and from there to #15006.

PR 1b-2 (#14944), the carry step, merged with `WORKTREE_CARRY_UNSAVED` absent. First 1b.5 below, then:

- [x] 1b.6 Dirty tree, deploy, tree gone: kept as the "off" case. The setting's parser table (A1).
- [x] 1b.7 `worktree-carry.ts`: one verdict per copy in a file, pre-check and recheck, no per-copy log row (A3, A4, A9, A11).
- [x] 1b.8 The root helper: tombstones, marks, moves (A2, A3, A6, A8).
- [x] 1b.9 The reap keeps marked copies; a failed marking skips the reap (A1, A6).
- [x] 1b.10 Order in the swap; a failed start keeps the generation (A5, A7).
- [x] 1b.11 A moved copy is erased by the reconciler after a deletion on another host (A5).
- 1b.3 moved to its own PR, #15006, due 2027-01-12 (CTO ruling C8, `cto-ruling-pr-1b-2-review.md`): session start fast-forwards an existing copy to the store with `--ff-only --no-overwrite-ignore --no-autostash`; refused or
      diverged shows the stale-work card and alerts; level, ahead or nothing stored shows nothing (CPO conditions 6 and 7).
- [x] 1b.12 First-carried date, last use, and the 30-day alert (A10).
- [x] 1b.13 No id or path in any log; the unfinished-check alert (A9, A11).
- [x] 1b.14 ADR-358 and ADR-068 amendments, and the runbook.
- [x] 1b.14a The five changes of the CLO follow-up (section 4 of the audit's addendum): `carry-pending*` counts only in the deploy that wrote
      it; a proven leftover goes despite `backup-pending`; `overlay-pending-*` not copied; verdict files deleted after use; S1 and S2
      apply to the deploy verdict `disconnected`. The 6-hourly loop also asks whether a carried copy's owner is gone.
- [x] 1b.14b PA-2 register text, with the "Working files" paragraph.
- [x] 1b.14c Amended rows of tasks 7 to 13 and guard rows 17 to 24 in `cto-ruling-pr-1b-1.md` (log classes, `carry_setting_dropped`, `carry-stranded`).
- [x] 1b.14d CLO answers before merge: a doubtful copy proven saved may be deleted; the register sentence on the 8-character prefix;
      whether a setting that vanishes after `true` should keep copies. Answered in the audit's Addendum 4.

Before switching on:

- [x] 1b.15 The CLO confirmed: `report` may run before the text is live, under R1 to R5; register lines in the audit's addendum.
- [x] 1b.16 Text PR with the CLO's wording, after a deploy with PR 1b-1 has completed on every serving host (B2 to B4, B7).
      Section 5.3(a) of the Data Protection Disclosure gets the sentence on the status files (audit, Addendum 5, decision 5). It is due on 2027-01-12 whatever happens to this PR
      and #15006: if both are later, it ships alone by then. It also carries the sentence G1 of the CLO audit, Addendum 9, and G2 of Addendum 10, in all three documents; that is a condition for `true`.
      **Changed by the CLO (audit, Addendum 11, 2026-12-31, PR #15058):** it publishes an advance notice without a date, the search-index sentences and the
      status-file sentences. The full rules, G1 and G2 are not in it: the start-date PR in 1b.17 publishes them.
- [ ] 1b.17 Owner's typed go for `report`; one real deploy observed on each serving host, with `outage_s` of 15 or less. Then a separate typed go for `true`. The full list is in the runbook `unsaved-copies-at-a-redeploy.md`, "The setting". Switch it off when Phase 4 has taken over (B5). Rolling `ci-deploy.sh` back counts as switching off (B8). #14949 and #14950 close before `true`, and #15006 is live on both hosts, with a runbook section on a stale-work card that stays. The helper ran once in the released image on made-up files (C20). `carry_reap_skipped` gets a closed cause word before `true` (C47). CLO condition B9, due before the first value other than absent or `false` (audit, Addendum 10): a procedure to return a copy that was not moved, or to delete it, also at the owner's request, within 30 days of the first alert; it also covers a marker folder to repair, `carry-older` to remove, and a newer copy in `first-boot` (C26). The go for `true` also authorises the hold of deploys after a host replacement (C25) and starting the two workflows once after it (C43). Before the first `report` deploy, the stored value is read back exactly.
      **The start-date PR (audit, Addendum 11, answers 2 and 6), a condition for `true`:** it replaces the advance notice with the full rules (text T, which contains G1 and G2)
      and the start date, on both surfaces, after all other conditions for `true` are met and the owner has given the typed go for it. The register gets its dated note then. The
      CLO reads that PR, and is asked again by 2027-06-30 if there is no start date by then.
      If the plan is dropped, remove the notice (PP 5.7, DPD 4.2, GDPR 2.2) and its pointers (PP 11, DPD 6.4) on both surfaces promptly, at the latest 30 days after the decision,
      with a dated "Amended" paragraph and a release note. If the plan changes so that the notice is no longer right, correct it within the same time. The search-index wording and
      the status-file text stay, because they do not depend on the plan. If the code that writes a status file is removed, correct that text too. The CLO reads the PR.
      From the CLO's "Supplement 2, after the review panel" (audit, after Addendum 11; "Supplement 3" and "Supplement 4, after the second fix round" follow it, and the latest one wins):
      - Text T and the five storage entries use December 14, 2026, not December 13, 2026. In step 3 of answer 6 the string to replace is "One exception applies from December 14, 2026"; the note on the corrected date stays behind it, and the result reads "One further exception applies from December 14, 2026".
      - Text T also says what happens to a former member's work in a kept copy when that person asks for erasure or deletes their account. Check the code and the return procedure (B9) first; the CLO then gives the sentence.
      - Extend the GDPR Policy 5.3 bullet on status files like the one in Data Protection Disclosure 5.3(a): after "did not complete," add "whether and when a redeploy moved the copy or left one behind,".
      - Before the start date is chosen, check whether an arms-length account exists, from the owner's recorded classification. If one does, or an account is unclassified, ask the CLO first (answer 8).
      - Before the start date is published, #15067 is closed or the two sentences that it names are corrected (W13).
      - By 2027-06-30 at the latest, if there is no start date, ask the CLO again. A dated reminder for this exists outside this archived file.
      From the verification seat of PR #14944 (all P3), before the first `report` deploy or the go for `true`, in one text PR with the runbook:
      a. the runbook's list for `true` also names the cause word of `carry_reap_skipped` (C47);
      b. the observed `report` deploy has `check=finished` and counts, not only a small `outage_s`: with `counts=unknown` it does not count;
      c. the register (H4) and ADR-358 say that a folder of erasure records that cannot be read stops all deletion. For a link or a file in its place the code goes on (C44).
         The CLO reads the text or the CTO changes the code, before `true` (B1);
      d. "A replacement is a finished run" of `apply-web-platform-infra.yml`: only a successful one, without `plan_only`;
      e. the comment above `writeWorkspaceErasureTombstone` in `git-data-markers.ts` still says "marker or not": add the exception under "Carry marks" in `ci-deploy.sh`.

Housekeeping, its own PR at any time (1b.4 and the rest of the P3 list on #12870); 1b.5 goes first in PR 1b-2:

- [ ] 1b.18 Rights of the three older root containers in `ci-deploy.sh` (`soleur-worktrees-prep`, `soleur-worktrees-reap`, `soleur-plugin-seed`; CTO ruling C20): `--cap-drop ALL`, only what each needs, `no-new-privileges`, the same in `docker-run-tuple.py`. Not in PR 1b-2, because they run in every live deploy. Try each in the released image on made-up files of uid 1001, modes 0600 and 0700: a missing right can make a clean-up find nothing, without an error.
- [ ] 1b.4 Messages of the count that promise too much (verification pass of PR 1, all P3):
      a. `flush_count_next UNKNOWN` and the ADR-358 row: `root_missing` has no log line of its own and `generation_unrecognised` names no
         entry. Give `root_missing` its own row ("a defect in `ci-deploy.sh`") and log the type of an unrecognised entry.
      b. ADR-358 `executor_failed`: without a Sentry event it can also be Node out of heap. Log the scrubbed tail of the error file for it.
      c. `reduce_failed`: `ci-deploy.sh` does not log the error of `jq`. Log it.
      d. `flush_count_next UNFLUSHED`: put the sentence about the deploy before the command; its full stop sticks to the last search term.
         `executor_absent`: "the next routine release brings it".
      e. `op=rollback`, flip state `rollback`: the stop is not confirmed, so "NO scheduler does" is not certain. Goes with #14694.
      f. The reap, with the setting absent: a marker folder that its shell pattern does not give, although it is listed, keeps no `backup-pending` copy (CTO
         ruling C34, later part). PR 1b-2 closes it only where a carry mark is in use.
      g. The reap: a failed hash, or a pattern over the tombstones that gives nothing, reads as "not erased" without raising `delete_failed_count`, so a tombstone can go
         while its copy stays (panel finding PAT4-5, older code).
- [x] 1b.5 `walkCopy`: except `objects` only directly below a git directory; today a branch named `HEAD` beside `objects/x` hides a change
      of that branch during the read.

## Phase 2 (PR 2): writer and data export

- [ ] 2.1 `git-data-flush.ts`: owner resolution, the R2 lease protocol, chunked push, proof. Reuses the
      namespace, transport, slot limiter, retry and erased-during-save check of `git-data-replication.ts`,
      which are private today. An isolated push over the git-data transport is new; the helper allows only
      HTTPS.
- [ ] 2.2 `worktree-write-lease.ts`: an acquire result of `held`, `held_elsewhere` or `error` (today both
      failures are `null`), and a reader of every row of a workspace that fails closed.
- [ ] 2.3 Data export: solo snapshots in a dated folder, also when the export reads the local copy; shared
      ones declared by count only.
- [ ] 2.4 Erasure: account deletion removes the user's own snapshots in workspaces kept for others, found
      through their `.flush` lease rows.
- [ ] 2.5 `git-data-refs-assert.sh` accepts both R1 shapes, live before the first snapshot is pushed.

- [ ] 2.6 Before the first snapshot is stored: `readPlainFile` must not follow a link in a parent folder either (it would store another
      workspace's bytes), and `publish` needs a time limit.
- [ ] 2.7 Cost of the first saves: `git am` patches start one git process per file, and `core.compression = 0` also packs uncompressed.
- [ ] 2.8 Decide what a save does with `changedWhileRead`: a busy copy must still be saved, and must not be called flushed.
- [ ] 2.9 Other readers of web-1's one status slot: the release poll takes a failed count's frame for its own failure (arm `*)`, no tag
      check), and the probe before a rerun reads a refused loser as "no deploy in flight". Both end red or late, never falsely green.

## Phase 3 (PR 3): restore

- [ ] 3.1 Wireframe (`.pen`) and copy approved before code (`wg-ui-feature-requires-pen-wireframe`).
- [ ] 3.2 Restore per R3 from a new, resumed or sidebar chat. "Not now" keeps the snapshot and offers a way
      back; "Discard" is offered only on a solo snapshot, asks for confirmation and is final. The agent can restore on request.
- [ ] 3.3 States: restoring, restored, partly restored, failed, expired, already restored by a colleague,
      agent running, sessions paused, still being saved, and kept on the server but not saved yet. One card
      lists several snapshots by date.
- [ ] 3.4 Replace `checkout-index -a -f`, which can overwrite a git-ignored file. Correct
      `CHECKPOINT_REFUSED_MESSAGE`.
- [ ] 3.5 Ships before Phase 4, so no snapshot exists that a user cannot get back (CPO condition).

## Phase 4 (PR 4): stop the everyday loss, expire old snapshots

- [ ] 4.1 Failing test first: dirty tree, deploy, reap; the work must survive and be restorable.
- [ ] 4.2 The deploy sweep per R5. It closes #13997 and is checked against #14713.
- [ ] 4.3 Hourly expiry loop on each web host, live before the first capture. The warning is one inbox row
      per snapshot and recipient, sent under the flush lease, read back after writing. Expiry is the later
      of 30 days after capture and 7 days after the last recipient was reached, at most 60 days.
- [ ] 4.4 The notices for saved work, for expiry and for git-ignored files.
- [ ] 4.5 Merges switched off (`WORKTREE_FLUSH_ENABLED` absent). Switching it on is a production act and
      waits for every PR 4 precondition.
- [ ] 4.6 Relax `reflog_only_commits` and `ignored_trees` in `tests/scripts/lib/web1-quiesce-gate.sh`, which PR 1 made required zeros;
      step 7 of #9421 cannot pass before that. The CLO rules what proves that their owners were told.
- [ ] 4.7 `ignored_trees` stops counting tracked files that match an ignore rule, so that no owner is told of a loss that does not exist.
- [ ] 4.8 The numbers beside the total are read again after the quiesce gate's Q2, not only the total.

## Phase 5 (PR 5): hold, flush and rehearsal

- [ ] 5.1 `run` takes the hold itself: a root-owned file checked straight after the `flock`. A deploy to a
      held web-1 skips its own swap, still fans out to peers and reports `held_fanout_only`, which the
      release workflow accepts. `run` frees the deploy lock once the hold is written.
- [ ] 5.2 `run` with `scope=all` refuses to start unless every act 5 condition in Preconditions reads true. A root check proves that
      `/mnt/data/lost+found` is empty and that each generation holds only `worktrees` and `claude`; the count sees neither.
- [ ] 5.3 `run`: stop web-1's app container, flush every generation, erase tombstoned trees,
      verify content (5.6), count. At zero it writes a seal, and web-1 can never restart after that.
- [ ] 5.4 `release` restarts the same container and removes the hold. It refuses once the seal exists.
- [ ] 5.5 A synthetic scope of `run` is the rehearsal: no hold, no app stop, one ref deletion.
- [ ] 5.6 Fetch each pushed ref into an empty repository and compare tree ids.
- [ ] 5.7 Runbook with the exact command for each production act.

## Before Phase 4 goes live

- [ ] 6.1 Publish the amendments in `clo-wording.md` and file the assessment, DPIA screening and
      determination supplement named in the plan's Preconditions. Confirm export support is live, users
      can get saved work back, and they are told about git-ignored files.
- [ ] 6.2 Get the CLO agent's ruling on how long receipts are kept.

## Follow-up issues (filed)

- #14806 (closed by Phase 4), #14807, #14808, #14809 (needed before Phase 4 goes live)
