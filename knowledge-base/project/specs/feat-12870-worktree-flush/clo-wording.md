# Drafted legal wording for unsaved-work snapshots (#12870)

Drafted by the CLO agent on 2026-12-27. Draft material and a v1 internal sign-off, not counsel review.
This is the fourth and current version of that day. Nothing here is published. It must be live
before the first production snapshot. The agent ruled on a description; it saw no code.

## Article 30 register, PA-36 (dated markers in the cells)

> **[Amended <date> (#12870; fires on the merge of PR #<N>; describes processing only from the first production snapshot)]**
>
> **(b)** Also: keep a short-lived snapshot of a workspace's unsaved changes, taken during each deploy before the earlier working copies are deleted, and before a web host is retired, so that a later session can restore them. Where a snapshot cannot be proven saved, that workspace's working copy is kept on the host's encrypted volume and the snapshot is retried at the next deploy. Same service-continuity purpose.
>
> **(c)** Also: uncommitted changes to tracked files, and untracked files git does not ignore, which may contain personal data or credentials. Git-ignored files are excluded. Where the workspace is not proven to have only ever had one member, the snapshot is unattributed and held under the reserved id `soleur-shared`, never a member's id.
>
> **(d)** No new recipient. Snapshots are excluded from store backups (#14799).
>
> **(f)** Superseded for snapshots, as to "there is no time-based purge": each snapshot runs to its own expiry, 30 days after its capture date, and several can coexist. It is deleted earlier only when (i) a restore record shows that a later save or snapshot carries its work (for a shared snapshot, only a later shared snapshot); (ii) a sole member discards it; or (iii) the user under whose id it is held deletes their account, even if the workspace is kept for other members. A warning goes by email and inbox item at least 7 days before expiry; if the email cannot be sent and the in-product warning was not seen, expiry is held once, for up to 30 days. A new capture date is set only where a restore receipt shows that a member's session carried the work into a later working copy. An identical tree with no such session keeps its date, and an expired snapshot is not re-captured, except once, on record, where the restore offer or notice cannot be shown. Unreachable objects are normally pruned within about three further weeks, later if a clean-up run fails. Repository erasure removes snapshots. A retired web host's volume is destroyed within 28 days after its application stops; erasure requests stay open for that host until then.
>
> **(g)** Access to a shared snapshot is limited to current members. Restore writes uncommitted files only, never a branch or commit. Expiry runs hourly on each web host, with an alert for any snapshot more than one day past its expiry, including any hold.
>
> **(h)** The self-serve export includes a solo snapshot. A shared snapshot is excluded, declared in the manifest and handled on request (Art. 15(4)).

## Public paragraph

For Privacy Policy 5.7 and 11, DPD 4.2 and 6.4, and GDPR Policy 2.2:

> From <date>, each time we update a web server, and before we permanently retire one, we try to save to our repository store a copy of changes in a workspace's working copy that were not yet saved: edits to files git tracks, and new files git does not ignore. We do this before the old working copy is deleted. If we cannot confirm that the copy was saved, we keep that working copy on the server's encrypted volume and try again at the next update. In a later session we offer to put the changes back. In some cases, and only if our records show that nobody else is or was a member of the workspace, we put them back automatically and tell you. They always come back as unsaved changes. Saving or restoring can fail, so please save work you want to keep. Files that git ignores (often including `.env` files) are not copied, and are deleted with the working copy.
>
> If our records show that nobody else is or was a member of the workspace when we make the copy, it is kept with your own saved work and offered only to you, even if others join later. Otherwise it is kept for the workspace as a whole, because we cannot tell whose changes are whose, and any current member can put it back.
>
> We keep each copy for 30 days after the day we made it, so there can be more than one. We remove a copy sooner only if our records show that its changes were put back and have since been saved or copied again, if it is kept only for you and you discard it, or if it is kept only for you and you delete your account. We email you at least 7 days before a copy expires. If we cannot send that email and you have not seen the warning in the app, we keep the copy for up to 30 more days. If the changes were put back and are still unsaved when we next make a copy, the 30 days start again. Routine clean-up then normally deletes the underlying data within about three weeks, or later if a clean-up run fails. These copies are not included in backups of the repository store.

## Published retained-copy passage

Replace "if a session's last save of a workspace's working copy to our repository store failed and no later save succeeded" with:

> if a session's last save of a workspace's working copy to our repository store failed and no later save succeeded, or (from <date>) if we could not confirm that a copy of its unsaved changes was saved there

## Export text

For Privacy Policy 8.1, DPD 5.3(a) and GDPR Policy 5.3, after "changes not saved there are not included":

> , except that, if we hold a copy of unsaved changes (Section <5.7 / 4.2 / 2.2>), the export includes it in a separate, dated folder where our records show that nobody else is or was a member of the workspace. Otherwise the copy is not included, because it may contain other members' work; the manifest says so, and you can ask us about it at <legal@jikigai.com>.

## Account-deletion text

For Privacy Policy 4.16, DPD 10.3(b) and GDPR Policy 3.18, after the passage on workspaces kept for remaining members:

> A copy of unsaved changes that is kept only for you (Section <5.7 / 4.2 / 2.2>) is deleted with your account, even if the workspace is kept for its other members. When we retire a web server, we may keep its storage, out of use, for up to 28 days before we destroy it. If you delete your account during that time, any copy on that storage is deleted when the storage is destroyed, and we keep the pending-erasure record open until then.

## Open points

- Whether the register already covers the expiry and retirement emails. If not, add them.
- The retirement notice should also name session transcripts: the count does not see them (ADR-357), and they go
  with the server. Messages and tool calls stay in the database. The wording is the CLO's.

- The three-week clean-up time is inferred from the clean-up script and timer, not measured.
- Account classes were last read on 2026-12-09. Re-read before go-live.
