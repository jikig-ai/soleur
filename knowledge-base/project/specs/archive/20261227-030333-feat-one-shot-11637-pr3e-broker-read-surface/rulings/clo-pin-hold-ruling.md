# CLO ruling: merge while main pins v0.56.0 (2026-12-26)

Applies only if the owner lifts the merge condition of the brief. Given on the report that no published iron-proxy release meets the CVE bar.

Ruled by CLO agent, 2026-12-26: **yes, if the owner lifts the condition, PR #14745 may merge dark while main pins v0.56.0** - L13 exists so that the version proven is the version shipped, and here both are v0.56.0. With the flag off nothing starts the injector, so it handles no personal data. Holding the PR would not take the binary out of the production image. The known vulnerabilities become a hard stop on turning the flag on, not on the merge.

**What the owner must lift.** The brief (`session-state.md`, Operator Constraints) says two things: "Prove the path rules on the new version" and "do not merge before that update is on main". Ask about both:
- The first is postponed until before flag-on.
- The second is lifted for this merge.

Record the owner's own typed words and the date. If they lift neither or only one, the original order stands. If the re-pin reaches main before the merge, this ruling lapses and the original L13 order applies.

## 1. L13 as amended

Leave the earlier ruling files as delivered and save this one beside them. These changes apply only once the owner has lifted the condition.

**Order (replaces the L13 and round 2 lists):**
1. PR #14744 is on main (done, on your report).
2. The owner's words lifting both parts are recorded.
3. This branch contains current main, and main still pins v0.56.0.
4. The code review and its fixes are finished. The verification pass that was waiting for #14436 runs now.
5. `egress-chain-measure.yml` is green on the final head, with every expected row run on the pinned version. Run 52001186228 is on an earlier commit, so it does not count for this step.
6. The CLO attests.
7. The workflow is green on the last head, and the PR is marked ready.

**Related sentences:**

| Sentence | Now reads as |
|---|---|
| L13: "A-5 mirror and verify runs for the new pin" | the recorded runs for v0.56.0: mirror 47706845678, verify 47725888587 and 47901194358 |
| L13: "B-3 output scrub and core limits re-run on the new version" | rows `b3-real-output-scrub` and `core-dump-limits` green on v0.56.0 on the final head |
| K12: the B-9 rows "pass on the new pin" | the same four rows pass on the pinned version |
| L13: re-opened by "an iron-proxy version other than the one measured" | **unchanged**: the re-pin re-opens the attestation |
| L8, r7: B-2 measures "the versions deployed after this PR and #14436" | **unchanged** |

CTO rulings E15 and N12 set the same order. E15's own flip condition is "the operator accepts proof on v0.56.0 only", so the owner's words meet it. The CTO still has to record that; I do not rule for the CTO.

## 2. Texts

**Memo, section 17 item 10** (it was item 9 before renumbering). File: `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`
- Old: `Gate B-2 must measure the versions deployed after PR #14745 and the re-pin of #14436.`
- New: `PR #14745 is proven on iron-proxy v0.56.0 only, the version pinned when it merges. That version has known vulnerabilities, so there is no flag-on in production on it, the gate B-2 measurement run included. First the re-pin of #14436 is deployed, the probe and session rows are green on the new version, and the CLO's re-check of this section on that version is recorded. Gate B-2 must then measure the versions deployed after PR #14745 and that re-pin.`

**ADR-325, "Not proven yet", first bullet** (CTO to confirm). File: `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
- Old: `The probe and session rows must pass on that version before merge (CTO E15, N12).`
- New: `The merge rests on the version pinned today. The probe and session rows must pass on the re-pinned version before any flag-on in production (CTO E15, N12, as amended after the owner lifted the merge condition; CLO ruling of 2026-12-26 on L13).`

**No change:**
- **Notice:** it names no version and no issue. It stays `b11-v1`.
- **Memo markers, frontmatter key, and the rest of section 17:** none names #14436 or a version. Item 12 stands.
- **Memo sections 1 and 14:** "v0.56.0" stays true. #14436 still owes its markers there.
- **`compliance-posture.md` comment:** it names neither.

**Working records in this PR** (your wording; content as follows):
- `decision-challenges.md`: a new row with the owner's words, this ruling and the CTO's confirmation.
- `tasks.md` 9.1, `session-state.md` (merge order and review state), and plan Phase 9 steps 1, 2 and 5: the order above.
- Plan acceptance criterion 2: proven on the pinned version. Criterion 16: replaced for #14436, unchanged for #14744.
- `guard-mutations.md`, the open `require_tls` row: moved to #14436, which must add the field and keep this PR's path rules.
- PR body: say that it was proven on v0.56.0 and that flag-on waits for the re-pin.

## 3. Conditions to record on #13946

All of these come before any flag-on in production, the B-2 run included:
1. The re-pin is on main and deployed.
2. The new version has no open advisory and no fixable critical or high CVE. Any exception needs a written CTO ruling on why it cannot be reached here, and a CLO acceptance. Without that route an upstream delay could block for ever.
3. `egress-chain-measure.yml` is green on the re-pin's final head with every row run. That includes the path-rule rows, the four B-9 rows, `b3-real-output-scrub` and `core-dump-limits`. The `require_tls` test is written if the new version has that field.
4. Gate A-5 is met again for the new pin: a mirror run, a verify run at least three hours later, both packages `private`, and the dependency and licence review repeated.
5. **CLO re-check at the re-pin,** as a dated addendum to the PR-3e attestation. It covers section 17, its markers and the notice against the new version, above all the log fields, the `replace` rules and the signed-link sentences. It is not a full new re-screen unless something refuses less, sends more or logs more.
6. If the re-check shows a notice sentence must change after this PR has merged, the notice gets the next version number before its first delivery.
7. B-2 runs after all of this. A later version change re-arms it (r7).
8. The alert for the daily injector watch is connected. It is still listed as unrouted in `cron-monitor-alerts.tf`, so a new advisory pages nobody today.

If the owner lifts the condition, the merge itself needs no further operator legal decision.

## 4. What the attestation must say

Use this text, with the brackets filled in:

> **Version proven.** This attestation rests on iron-proxy v0.56.0, index digest `sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff`, the version `iron-proxy-image.provenance.md` pins on main at the attested head. `egress-chain-measure.yml` run [id] on [head] finished green with all [n] session rows and [n] probe rows run. It proves nothing about any other version. The probe on v0.65.0 counts for no gate.
>
> **Known vulnerabilities.** On [date] the pinned version has [n] open advisories and fixable critical and high CVEs. They do not block this merge: the flag reads 0 in dev and prd, no Flagsmith override is on, and no production path starts the injector while the flag is off. PR #14745 changes neither the pin nor the flag. They block any flag-on in production, the gate B-2 run included.
>
> **Order.** L13 first required the re-pin of #14436 on main. The owner lifted that condition on [date], in these words: "[quote]". L13 was amended by the CLO ruling of 2026-12-26.
>
> **Re-opens.** Any change of the iron-proxy version re-opens this attestation. It is answered by the re-check recorded on #13946.

- Give counts only. Do not write CVE names or package names, because the repository is public and the daily watch withholds them for that reason.
- Put the version change in the frontmatter `re_evaluation_triggers` too.

## Not verified

- **Taken from your message:** the state of v0.65.0, the advisory and CVE findings on v0.56.0, both workflow runs, and the flag values. The attestation must read the runs and the flag itself.
- **Read by me:** the pin on `origin/main` is still `v0.56.0`. I ran no tests and read no live system.
- This is an internal ruling on draft material, not external legal advice.
