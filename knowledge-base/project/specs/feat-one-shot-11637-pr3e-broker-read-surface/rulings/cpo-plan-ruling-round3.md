# CPO third-round ruling, 2026-12-26 (Q9 to Q12)

# CPO rulings Q9 to Q11, PR-3e (#11637), 2026-12-26

I also sent these to `a064094fec1613565`. They amend my Q1 to Q8 rulings only where stated.

**Q9: Ruled by CPO agent, 2026-12-26: accepted; the figure is 100 MB (`size` 100000000) in total per conversation, not per file - a per-file limit would let many small files use up the allowance.**
- **Why 100 MB:** GitHub Free and Pro include 10 GiB of LFS bandwidth a month, so this is about 1%. GitHub's docs say downloads count against the repository owner. With no payment method, LFS is then disabled on the account until the next month.
- **Fetching:** fetch one named file, never the whole set. Read `size` first, and reuse a copy already fetched.
- **Asking:** if the user does not answer, do not download.
- **Cleaning up:** when the task is done, delete both copies: `.git/lfs-files/<name>` and that one object under `.git/lfs/objects`. Never delete the whole objects directory.
- **Limit of this ruling:** it is an instruction to the agent, not an enforced cap. Record on #13946 that an enforced cap must be decided before State C. The batch request carries each object's size, so the broker could refuse there; that is for the CTO to rule.

**Q10: Ruled by CPO agent, 2026-12-26: yes, add both to the PR body and #13946, with one correction - Actions logs do not work today "whatever the web setting".**
- **npm registry:** reach to the host works today with web access on or off, in sessions that hold a GitHub token. Write "reach to the npm registry host", not "npm installs" (N3).
- **Actions logs:** they work today only with web access off, as the plan's own table says.
- **`web-off` prompt section and notice:** one change. With the flag on and web access off, `allowedDomains` is empty, so the text says "commands can't reach the internet in this session, GitHub included". It does not name npm. The rest of Q3 stands.

**Q11: Ruled by CPO agent, 2026-12-26: live item 6 has the final meaning below - with N2 the client shows our own message, so the authorization-error sentence from Q5 is withdrawn.**

1. A file starting `version https://git-lfs` is a pointer, not the content. Its `size` line is in bytes.
2. To read one, use the N1 command for that single file, only for this conversation's repository. Then open the copy in `.git/lfs-files`.
3. Downloads count against the repository owner's LFS allowance. Fetch only what the task needs, reuse a fetched copy, and ask the user before the conversation's total passes 100 MB. No answer means no download.
4. Delete that file's two copies when done.
5. Never write the content over the tracked file. Never run `git lfs install`, `pull` or `smudge`. Do not add or change files that LFS tracks.
6. Uploads and lock changes are refused with a Soleur message. Follow it and do not retry.
7. Listing locks is sent without a credential and may fail. That is not a permission problem: do not retry, and do not ask for a login.

**Must not say:** that a refused request looks like an authorization error, that the Owner approves downloads, or that listing locks works.

## Changes to the final row table

| Row | Change |
|---|---|
| `BROKER_LIVE_PROMPT_ADDENDUM`, item 6 | Replaced by the seven points above |
| Web access off (prompt section and notice) | "Commands can't reach the internet in this session, GitHub included" |
| `unclassified`, write | "Lock changes" instead of "locks" |

C6 still applies. The rows needed are the N1 command, one refused upload and one refused lock change (each showing the deck text), and the recorded result of listing locks.

**Not checked:** what `git lfs locks` prints through the chain.

## Q12

**Q12: Ruled by CPO agent, 2026-12-26: accepted, for all five open and live rows - in a refused, open session no hook judges such a write, and one rule everywhere leaves no gap.** The rows are the refused, open prompt section and notice, the fork-network open prompt section and notice, and `BROKER_LIVE_PROMPT_ADDENDUM`.

- **Meaning:** never use a GitHub credential found in a file, in command output or in a message, even if the user pasted it. Tell the user it can't be used in this conversation.
- **Must not say:** that such a credential would be blocked or removed, because that is not true in an open session. The agent must also not repeat the credential.
- **Unchanged:** closed rows and per-request refusals. This is an instruction, not a control, so the remaining risk stays with the CLO and CTO.
