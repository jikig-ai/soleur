---
title: Verify SaaS vendor contracting entity on the actual billing document before asserting intra-EU residency, and relocate historical brackets verbatim into Notes when flipping DPA Status to AUTO
date: 2026-12-16
category: compliance
module: knowledge-base/legal/compliance-posture.md, knowledge-base/legal/article-30-register.md, scripts/lint-subprocessors-parity.py
tags: [gdpr, chapter-v, dpa, append-only, better-stack, sub-processors, legal-corpus]
pr: 14267
issues: [7529, 7825, 13980, 4330]
---

# Learning: verify SaaS vendor contracting entity on the actual billing document, and relocate historical brackets verbatim into Notes when flipping `DPA Status` to `AUTO`

## Problem

While closing `#7529` / `#7825` (Wave 3A-2, PR `#14267`), two distinct legal-register traps surfaced:

1. **EU log storage does not imply an EU contracting entity or zero Chapter V transfer:** Earlier disclosures assumed Better Stack's EU subsidiary (`Better Stack s.r.o.`, Czech Republic) was Jikigai's contracting entity because logs were stored in Europe (`eu-central-1a`). Checking Jikigai's actual Pay-as-you-go billing relationship and live `https://betterstack.com/terms` + `https://betterstack.com/dpa` proved the opposite: the contracting entity is **`Better Stack, Inc.`** (Delaware, United States), the DPA is auto-incorporated via Terms of Service (`AUTO`), and DPA §7.1 permits US/sub-processor access — meaning GDPR Chapter V IS engaged despite Europe log storage and relies on EU-US DPF + EU SCCs (Decision (EU) 2021/914, Schedule D) fallback.
2. **Updating `DPA Status` to `AUTO` can accidentally drop append-only history or leave stale present-tense limbs in sibling sections:** Because `scripts/lint-subprocessors-parity.py` classifies `compliance-posture.md` `DPA Status` cells strictly (e.g., `AUTO`), replacing a long `NOT EXECUTED ... [2026-09-03 CORRECTION (#7717): ...]` cell with `AUTO` silently deleted the verbatim `#7717` and `#7772` historical markers until the 12-seat review caught it. Separately, flipping `Better Stack` to `AUTO` left present-tense `#7529` phrasing in DPD §2.3(m)(ii) and un-updated recipient/transfer references in Article 30 PA-31, PA-36, PA-39, and PA-42.

## Solution

1. **Always ground vendor entity + DPA incorporation in the billing document + live vendor Terms/DPA** (never commit private invoice identifiers, card digits, amounts, or personal emails to git — record only the verified legal entity, region, incorporation mechanism, and Chapter V transfer safeguard).
2. **Relocate, never delete, historical cell brackets when normalizing a machine-parsed column:** When `compliance-posture.md` `DPA Status` or `Data Region` must be normalized for `_classify_dpa_status` / `lint-encryption-posture.py`, copy the prior cell text verbatim into a dated `[Preserved verbatim ...]` block in the row's `Notes` column (checking balanced `**` bold delimiters!) right before the `[YYYY-MM-DD CLOSED ...]` note.
3. **Sweep every sibling occurrence before closing a vendor DPA issue:** Grep the vendor name across `docs/legal/*.md`, `plugins/soleur/docs/pages/legal/*.md`, and all `PA-*` rows in `knowledge-base/legal/article-30-register.md` to recast historical Art. 33/34 assessment sentences into past tense and append dated closure brackets to every PA referencing that vendor.
4. **Keep parity linters symmetric:** Reject `_NOT_EXECUTED_CUE_RE` in `scripts/lint-subprocessors-parity.py` under both `p_status == "auto"` and `p_status == "signed"` so a vendor flipped to `AUTO`/`SIGNED` in `compliance-posture.md` cannot stay stale as `"Not executed"` on `/legal/sub-processors/`.

## Addendum — 2026-12-27 (#14460, PR #14783): search the whole repository, then sort each leftover mention

Six register cells still named the old entity eleven days after the correction above, so step 3 of the Solution had not
been finished. The follow-up sweep then made its own mistake. It listed only the legal folders and the web app, yet
claimed to cover every mention outside the register. A live runbook, `registry-clientip-rfc1918-7530.md`, was therefore
never listed. It told the reader to write the old name and a pending DPA status into the legal records. Followed, it
would have undone the fix.

- **Search the whole repository first, and state the scope you searched.** Step 3 of the Solution names only legal paths,
  which is too narrow. Search for the old name, one distinctive word of it (a name that wraps over two lines escapes
  a phrase search) and the tracking issue number. Then search for the topic of every other fact that changed (status,
  location, transfer basis: "DPA", "Chapter V") within a few lines of the vendor's name: a status word alone matches
  thousands of lines, and the exact old wording misses paraphrases. Give each hit that still states an old value a
  verdict, and say which kinds of hit you left out. Searching for the old location later found a counsel pack, marked
  ready to send, that a search for the name alone could not find; searching for the topic words found several more.
- **Then sort each hit by what it does, not by its folder or filename.** A record says what was true on a date: leave it,
  or add a dated bracket. An instruction tells someone what to write next: correct it now, and point it at the source row
  instead of quoting the value, so it cannot go stale again. A document that people still rely on and that states the old
  value as current (a draft, a transfer memo, a cost model, a roadmap) is neither: correct it, or file a tracked
  follow-up, even when its filename carries a date.
- **Read a correction bracket against its own cell and against the source row.** Two of the six brackets were true alone
  and wrong in place. One called the vendor "the recipient" in a cell that says it is not a recipient of that activity's
  data. One called a hostname old while the source row keeps it as an alias that is still in use.

## Session Errors

1. **The sweep outside the register searched only some folders and missed a live runbook.** Recovery: legal ruling
   amended, runbook corrected. **Prevention:** the first two bullets above, routed to `plan-sharp-edges.md`.
2. **Two brackets contradicted the cell or the row beside them.** Recovery: reworded at review.
   **Prevention:** the third bullet above.
3. **The issue comment listed seven places; one was already corrected.** Recovery: legal ruling, six brackets.
   **Prevention:** existing rule in the work skill: a claim lifted from an issue comment is a precondition, not a source.
4. **The planning agent skipped its research and review seats.** Recovery: six review seats read the text independently.
   **Prevention:** none needed; the plan disclosed it, and the session state named the review as the independent read.
5. **The plan recorded a sentence of the session's own brief as a user request.** Recovery: relabelled.
   **Prevention:** quote the user's message when filling the Ask Mapping table.
6. **A commit was refused because the same command piped a script into a shell.** Recovery: committed in its own call.
   **Prevention:** already enforced by the commit hook.
7. **A slow search was stopped and replaced by a script.** One-off. **Prevention:** none needed.
