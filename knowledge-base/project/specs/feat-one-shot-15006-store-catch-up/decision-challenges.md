# Decisions, #15006

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Should a session's end record an undo (`git reset` of saved work) in the store? | technical | Ruled by CTO agent, 2026-12-31: no, open an issue (177 lines / 5 files) - moving the store back does not hold while the other host still has the commit, and a design that holds needs its own review. This PR counts undos (`undo_kept`). |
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
| Register text for part B, `undo_kept` with a keyed user hash | technical | Reviewed by CLO agent, 2026-12-31: acceptable under its R1 to R3, all accepted; a final read follows on the code. |
| Registry check for existing community skills, and external research | technical | Skipped by the lead, 2026-12-31: internal server change; a registry query would send project details outside, and git itself was measured. |
| Only a copy that is behind takes the two workspace locks | technical | Lead's reading of R18, open for the CTO in the next batch. |
