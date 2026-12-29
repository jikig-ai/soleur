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
