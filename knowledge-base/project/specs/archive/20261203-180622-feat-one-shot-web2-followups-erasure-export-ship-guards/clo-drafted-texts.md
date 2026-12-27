# CLO-drafted texts: web-2 follow-ups (#13364, #13365, #13366, #13351)

These are copied verbatim from the CLO agent rulings of 2026-12-02, made during planning for PR #13387.
Angle-bracket placeholders are filled at the time the text is applied; nothing else changes. The rulings
themselves are in `decision-challenges.md` in this directory.

## L1: ledger disclosure (applied in #13387)

Targets: DPD 10.3(k); Privacy Policy 4.16; GDPR Policy 3.18 and its retention paragraph, DPIA bullet
and register item 14; Art. 30 PA-39 (c), (d), (f), (g). Each target gets the canonical and the mirror
edit, and each is SHA re-pinned.

> Since <date>, account deletion also asks each of our other web servers to delete the working copy of your workspace and the record the agent keeps to resume a conversation. Until every one of our web servers has confirmed, we keep one pending-erasure record for the deletion (the workspace identifier and when deletion was requested) and, for each server that has confirmed, a confirmation record (the workspace identifier, the server's name and when it confirmed). These records are removed together once every server has confirmed, are not removed on a timer, and leave behind only a monthly count that identifies no one. Monitoring events for a server that has not confirmed carry a shortened one-way code of the identifier, not the identifier itself.

*(L1 re-ruled by the CLO agent, 2026-12-02, after CTO B-3 changed the ledger to request plus done rows. PA-39: (c) `workspace_id`, `requested_at`, `host_key`, `done_at`; (f) kept until finalize, never on a timer, and the counter holds no identifier; (g) RLS with no policy, service_role only, hash prefixes only in Sentry and Better Stack, and the report-only orphan sweep. **New condition:** a server may be removed from the roster only after a destruction record for its disk has been filed, because finalize closes a request once every server still on the roster is done. L2's later revert text needs the same "until every server confirms … (item (k))" fix.)*

Conditions on the code:
- Sentry and Better Stack carry hash prefixes only.
- The counter carries no identifier and no per-event timestamp.
- A host removed from the roster resolves its rows only through a destruction record, never on a timer.
- The report-only orphan sweep is added to PA-39 (g).

Migration header:

```
-- LAWFUL_BASIS: legal obligation, Art. 6(1)(c) (completing on every web host the Art. 17 erasure the subject requested); the same basis and posture as migration 182 (#9066), ruled by the CLO agent 2026-12-02 (#13364). The disclosure update (DPD 10.3(k), Privacy Policy 4.16, GDPR Policy 3.18 and register item 14, Art. 30 PA-39) lands in the same PR as the write path. Nothing here edits any legal document.
```

## L7: export temp copy sentence (applied in #13387)

Placement: after the December 2 working-copy sentence in DPD 4.2 and 6.4, Privacy Policy 5.7 and 11,
and the GDPR Policy 2.2 Hetzner entry. In the PP and GDPR versions, "Section 5.3(a)" becomes their
own export section (PP 8.1, GDPR 5.3).

*(L7 re-confirmed by the CLO agent, 2026-12-02: the temp dir name `.dsar-export-<workspace_id>-<uuid>` is acceptable, provided any log line from the remove helper about these dirs carries the hash prefix only, never the raw path.)*

> When a data export is prepared from the repository store (Section 5.3(a)), the web server preparing it writes a temporary copy of your workspace files to that same system disk and deletes it once the export is built, or, if preparing the export fails, within <bound>; deleting it does not overwrite that disk *(added <date>, ref #13366)*.

## L6: runbook replacement for "This condition is prose only …" (applied in #13387)

> Since PR #<N> (#13351), `cf-lb-overlay.yml` enforces this condition's mechanically checkable parts: a `mode=serve` dispatch requires the `predispatch_audit` input, and a serve-only step refuses (exit 1, nothing planned) unless the named file matches `knowledge-base/legal/audits/<YYYY-MM-DD>-clo-predispatch-<issue>.md`, exists on `main`, is dated today (UTC), records a classification read no more than 12 hours old, has no `unclassified` row, carries an `external_counsel` value if any row is `arms-length`, shows #13364 and #13365 closed or carries the per-dispatch acceptance keys for findings A and B, and was not named by an earlier successful serve. The gate checks the file's form, not the truth of what it says: whether each class has the owner provenance (b) requires, whether the query returns only hash prefixes and months, and whether a (c)(2) acceptance is sound remain the CLO agent's attestation in the file. The dispatch itself remains an operator authorization.

## L2: DPD §10.3(b) revert (docs PR-A, after the five L2 conditions; NOT in #13387)

> Account deletion deletes the working copy of your workspace (Section 4.2) and the record the agent keeps to resume a conversation on every web server: the server that runs the deletion deletes them at once, and each other web server deletes them the next time it checks (every <interval> while its application runs, and at start-up). Until each server confirms, we keep a pending-erasure record for it (item (k)) *(since <D_live>, ref #13364)*. From November 5, 2026 until <D_live>, deletion reached the working copy only on the web server that ran it; a copy on another web server stayed there until that server's application was next redeployed, and deleting it then did not overwrite that server's system disk (Section 4.2). [count = 0:] *A check on <date> of our web servers' workspace volumes found no copy left from an account deleted in that period; the check did not read unused disk space.* [count > 0:] *Copies left from accounts deleted in that period are being removed; this item will record when that is done.* *(Amended <D_live>, ref #13364: this sentence previously said that account deletion deletes the working copy only on the web server that runs the deletion.)*

The five L2 conditions:
1. PR-2 is merged.
2. Better Stack shows reconciler lines from the merged build for both `soleur-web-1` and `soleur-web-2`.
3. The reconciler deletes transcripts.
4. The D39 read is recorded on #13364.
5. The orphan-sweep count is recorded on #13364.

If the count is above 0, #13364 stays open until the #13388 reap runs and a count-only destruction record is filed.

## L4: export text replacement (docs PR-B, after the fix is live on both hosts; NOT in #13387)

Targets: DPD 5.3(a), mirrored in PP 8.1 and GDPR 5.3. DPD 2.3(l), PP 4.7 and GDPR 3.7 change to "as described in Section 5.3(a)".

> Workspace files: if the web server that prepares the export is the one currently running your workspace, the files are read from its working copy (Section 4.2), including changes not yet saved; otherwise they are read from the copy of your repository in our repository store, at the latest saved state of each working copy, and changes not saved there are not included. The manifest says which source was used and whether unsaved changes are missing. If neither source can be read, the export says that workspace files are missing, and you can request it again or write to <legal@jikigai.com> *(since <D_E>, ref #13366)*. From November 5, 2026 until <D_E>, the export read workspace files only from the working copy on the web server that prepared it: if that copy was not present the export contained no workspace files and did not say so, and an export prepared on another web server could contain an older copy, also without saying so. If you exported in that period, you can request a new export or ask us for the repository-store copy. *(Amended <D_E>, ref #13366: …)*

The re-offer email is an operator act, tracked in #13390, which carries the CLO-drafted message.

## L3: at-rest revert (docs PR-C, after PR-3's deploy evidence; NOT in #13387)

Targets: DPD 4.2/6.4, PP §5.7/§11, GDPR §2.2. Keep the #8624 passphrase sentence.

> The working copy of your workspace that agent sessions read and write, and the record the agent keeps to resume a conversation, are kept on that web server's LUKS-encrypted volume, in a folder that is replaced at each redeploy; the server refuses to serve if that folder is not on the encrypted volume *(since <D_A>, ref #13365)*. From November 5, 2026 until <D_A>, the working copy was kept on the system disk of the web server that ran the session, which is not LUKS-encrypted, and from <T0> until <D_A> so was the record the agent keeps to resume a conversation; the application deleted them at each redeploy, but the disk space they used was not overwritten, so their contents may remain recoverable from that disk until the space is reused or the server is replaced. [snapshot clause per the #13365 read] *(Amended <D_A>, ref #13365: from December 2, 2026 this entry said the working copy is kept on the system disk; it did not mention the record the agent keeps to resume a conversation.)*

At this revert, the L7 history is added: "from <PR-2 date> until <D_A>, a temporary copy made to prepare a data export was also written to the system disk". The encryption-posture row converts to `luks`; it is not deleted.

## L3 (present tense): transcript correction (applied in #13387)

The December 2 working-copy qualification is extended to say that, since `<T0>`, the record the agent
keeps to resume a conversation has also been on the system disk. It follows the L3 historical sentence
pattern in the present tense and reverts nothing. A counsel-review addendum records it as a Finding A
extension, conditional on #13387's merge. Runbook condition (c) widens finding A to name transcripts.
