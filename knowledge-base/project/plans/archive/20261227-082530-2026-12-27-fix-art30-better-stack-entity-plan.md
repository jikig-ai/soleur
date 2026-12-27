---
title: "fix(legal): correct the Better Stack entity name in the Article 30 register outside PA-42"
type: fix
date: 2026-12-27
slug: fix-art30-better-stack-entity
branch: feat-one-shot-14460-art30-better-stack-entity
issue: 14460
closes: []
priority: p3
domain: legal
lane: cross-domain
brand_survival_threshold: none
pr: 14783
---

# Correct the Better Stack entity name in the Article 30 register outside PA-42

## Overview

`knowledge-base/legal/article-30-register.md` still names `Better Stack s.r.o.` as a current recipient outside PA-42.
The verified contracting entity is `Better Stack, Inc.` (verified 2026-12-16, #7529 and #7825, both closed). This plan
adds one dated Superseded bracket at each of **six** places and changes no existing wording there. It also corrects one
bullet of a live runbook and two lines of a counsel pack that is marked ready to send (added at review, ruling L11).

The task named seven places. The CLO ruled that the seventh, PA-8 (d), already does the job: its 2026-12-16 note names
the new entity, says the prior `Better Stack s.r.o.` text "is preserved unaltered as the historical record", and points
at the Vendor / Sub-Processor Mapping row. State this in the PR body so that six is not read as a miss.

The PR body says `Ref #14460` and never closes it. PR: #14783.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-27, sized to a six-line text change.

- Every deepen-plan gate was checked. The user-impact and scope sections pass; the observability, encryption, wireframe,
  guard-contract, downtime and task-design gates do not apply to a documentation-only diff.
- `origin/main` moved to `d6436717f4` during planning (#14745 merged and edits the register). All ten lines this plan
  relies on are byte-identical there and at the same line numbers, and the counts of the old name are unchanged.
- The bracket claims were read back against the mapping row and each cell. The four quoted statements in B1 each occur
  once in PA-8 (c), in the blocks the bracket names.
- The text check was run on the scratch copy: it passes the ruled edit, and it fails when one original word is removed
  and when one bracket word is changed.
- Not run: the plan-review panel, the per-section research agents and the full review-agent fan-out. One legal owner
  ruled on the exact text, and there is no code to review.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing in the product. A reader of the register (CNIL, counsel) would
  see a garbled table row or a wrong processor name.
- **If this leaks, the user's data is exposed via:** no vector. The file is already public and the added text holds no
  personal data, secret or invoice detail.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** a correction to an internal record of an unchanged recipient, with no code,
  no public legal page and no sensitive path in the diff.

## Files to Edit

- `knowledge-base/legal/article-30-register.md`: six insertions, listed below.
- `knowledge-base/engineering/operations/runbooks/registry-clientip-rfc1918-7530.md`: one bullet. It told readers to
  quote the old name and a **PENDING** DPA in legal records; it now points at the mapping row (added at review, ruling
  L11).
- `knowledge-base/legal/audits/2026-12-26-d7-02b-french-counsel-retention-pack.md`: two lines. The pack is marked ready
  for outside counsel and still placed the log storage in Germany, a locality withdrawn on 2026-09-04. Line 62 now also
  names the Art. 28 DPA (added at review, ruling L11).
- `knowledge-base/project/learnings/2026-12-16-vendor-invoice-entity-check-and-append-only-dpa-status.md` and
  `plugins/soleur/skills/plan/references/plan-sharp-edges.md`: the learning and its one-line rule (added by the compound
  step).

## Files to Create

None beyond the pipeline's own plan and spec artifacts.

## Exact text (ruled by the CLO agent, 2026-12-27)

Paste verbatim. Pick each line by its Processing Activity heading and row label, not by line number: #14745 has just
merged an edit to this file, and #14725 and #8626 are open with more. Do not use a global string replace: the PA-31 and PA-39 endings also
occur in PA-42, and the PA-8 amendment ending occurs twice.

### B1. PA-8 (c) Categories of personal data (line 203 at `f2e63bbe6a`)

Insert inside the cell, before the trailing ` |`. The existing text ends with:

```text
...is not known to have run in production.
```

Bracket:

```text
**[Superseded 2026-12-27 (Ref #14460, PR #14783), as to the name `Better Stack s.r.o.` and the statements that its processor instrument is missing, in this cell only:** the recipient is `Better Stack, Inc.` (Delaware, US; entity verified 2026-12-16, #7529/#7825), as the Vendor / Sub-Processor Mapping row records. This corrects the recorded name of an existing recipient and adds no recipient. That row also records the Art. 28(3) DPA as auto-incorporated through the vendor's Terms (verified 2026-12-16), so four statements above are no longer current: "no executed Art. 28(3) instrument" (2026-09-20 block), "remains NOT EXECUTED (#7529)" (2026-10-14 block), "remains PENDING (#7529)" (2026-10-15 block) and "DPA not executed, #7529" (2026-11-02 block). They are kept as the record at their dates; nothing is stated here about the period before 2026-12-16, and nothing else in this cell is changed.]
```

### B2. PA-8 (e) Third-country transfers + safeguards (line 207 at `f2e63bbe6a`)

Insert inside the cell, before the trailing ` |`. The existing text ends with:

```text
...without requiring a separate EEA-only-support letter.]
```

Bracket:

```text
**[Superseded 2026-12-27 (Ref #14460, PR #14783), as to the name `Better Stack s.r.o.` and its establishment in the Czech Republic ("CZ"), in this cell only:** the processor is `Better Stack, Inc.` (Delaware, US; entity verified 2026-12-16, #7529/#7825), as the Vendor / Sub-Processor Mapping row records. This corrects the recorded name of an existing recipient and adds no recipient. The intra-EU, no-Chapter-V and "NOT EXECUTED" conclusions above, including the sentence that begins "Read this cell as", were already superseded by the 2026-12-16 note directly above, which governs. The original wording is kept above as the record, and nothing else in this cell is changed.]
```

### B3. PA-8, the paragraph that begins `**[2026-10-15 AMENDMENT (#9545, PR #10349` (line 211 at `f2e63bbe6a`)

Insert after the closing `]`, same line, one space. The existing text ends with:

```text
...ADR-288-aggregated-egress-audit-spool-via-vector-to-app-ingest.md`.]
```

Bracket:

```text
**[Superseded 2026-12-27 (Ref #14460, PR #14783), as to the name `Better Stack s.r.o.` in this paragraph only:** the processor is `Better Stack, Inc.` (Delaware, US; entity verified 2026-12-16, #7529/#7825), as the Vendor / Sub-Processor Mapping row records. This corrects the recorded name of an existing recipient and adds no recipient. The original wording is kept above as the record, and nothing else in this paragraph is changed.]
```

### B4. PA-31 (d) Recipients (line 691 at `f2e63bbe6a`)

Insert inside the cell, before the trailing ` |`. The existing text ends with:

```text
...per PA-8 & Vendor Mapping.]**
```

Bracket:

```text
**[Superseded 2026-12-27 (Ref #14460, PR #14783), as to the name `Better Stack s.r.o.` and the words "CZ" and "ingest cluster `eu-fsn-3`, DE" beside it, in this cell only:** the recipient is `Better Stack, Inc.` (Delaware, US; entity verified 2026-12-16, #7529/#7825), as the Vendor / Sub-Processor Mapping row records. This corrects the recorded name of an existing recipient and adds no recipient. That row also records the storage region as `eu-central-1a` (formerly identified as `eu-fsn-3`, retained as a CNAME alias to the same cluster) and the German locality as withdrawn (#7772). The original wording is kept above as the record, and nothing else in this cell is changed.]
```

### B5. PA-36 (d) Recipients (line 809 at `f2e63bbe6a`)

Insert inside the cell, before the trailing ` |`. The existing text ends with:

```text
...(boot-stage diagnostics only; no repository bytes).]**
```

Bracket:

```text
**[Superseded 2026-12-27 (Ref #14460, PR #14783), as to the name `Better Stack s.r.o.` in this cell only:** the vendor is `Better Stack, Inc.` (Delaware, US; entity verified 2026-12-16, #7529/#7825), as the Vendor / Sub-Processor Mapping row records. As stated above, it is a recipient under PA-8 and not of this activity's personal data; this corrects its recorded name and adds no recipient to this activity. The original wording is kept above as the record, and nothing else in this cell is changed.]
```

### B6. PA-39 (d) Recipients (line 888 at `f2e63bbe6a`)

Insert inside the cell, before the trailing ` |`. The existing text ends with:

```text
...per PA-8 & Vendor Mapping.]**
```

Bracket:

```text
**[Superseded 2026-12-27 (Ref #14460, PR #14783), as to the name `Better Stack s.r.o.` and the words "Art. 28(3) instrument not executed, #7529" beside it, in this cell only:** the recipient is `Better Stack, Inc.` (Delaware, US; entity verified 2026-12-16, #7529/#7825), as the Vendor / Sub-Processor Mapping row records. This corrects the recorded name of an existing recipient and adds no recipient. That row also records the Art. 28(3) DPA as auto-incorporated through the vendor's Terms (verified 2026-12-16). The original wording is kept above as the record, and nothing else in this cell is changed.]
```

### Leave unchanged

- PA-8 (d) (line 206): the existing 2026-12-16 note already meets the ruling.
- The Vendor / Sub-Processor Mapping row (479) and PA-42 (d) (973): already corrected.
- PA-8 (g) (209): stale DPA wording but no old entity name; see Follow-ups.
- `last_reviewed` and `version`: a bump would claim a full review that did not happen.

## Implementation

1. Merge `origin/main` first if it moved, then re-run
   `grep -n 'Better Stack s\.r\.o\.' knowledge-base/legal/article-30-register.md` and confirm that the same nine lines
   carry the name. If a new one appeared, stop and ask the CLO agent.
2. Insert the six brackets.
3. Run the check below, then the light local lints. CI runs the full battery.

Text check, run from the repo root as `python3 -I <script> <this plan file>`. Keep the script in the scratchpad and do
not commit it. It compares with the merge base, but it pins six line numbers: if merged commits from `main` move those
lines, it fails loudly and the numbers must be derived again.

```python
import subprocess, sys
F = "knowledge-base/legal/article-30-register.md"
OLD = "Better Stack s.r.o."
base = subprocess.run(["git", "merge-base", "origin/main", "HEAD"], capture_output=True, text=True, check=True).stdout.strip()
a = subprocess.run(["git", "show", f"{base}:{F}"], capture_output=True, text=True, check=True).stdout.split("\n")
b = open(F, encoding="utf-8").read().split("\n")
plan = open(sys.argv[1], encoding="utf-8").read()
ruled = [x for x in plan.split("\n") if x.startswith("**[Superseded 2026-12-27")]  # B1 to B6, in line order
assert len(a) == len(b), "line count changed"
ch = [(o, n) for o, n in zip(a, b) if o != n]
at = [k for k, (o, n) in enumerate(zip(a, b), 1) if o != n]
assert at == [203, 207, 211, 691, 809, 888], "wrong lines: " + str(at)  # at merge base d6436717f4; re-derive if main moves them
assert len(ch) == len(ruled) == 6, "expected six brackets"
for (o, n), want in zip(ch, ruled):
    i = n.rindex(" **[Superseded 2026-12-27 (Ref #14460, PR #14783), as to ")
    tail = " |" if o.endswith(" |") else ""
    assert n[:i] + tail == o, "original wording changed: " + o[:60]
    assert n[i + 1 : len(n) - len(tail)] == want, "not the ruled text for this cell: " + o[:60]
    assert n.endswith("]" + tail) and n[i:].count("**") == 2 and n[i:].count(OLD) == 1, "bad bracket: " + o[:60]
print("changed", len(ch), "old-name", sum(x.count(OLD) for x in a), "->", sum(x.count(OLD) for x in b))
```

## Verification: existing checks that read the register

Run locally under `systemd-run --user --scope -p CPUQuota=200% -p MemoryMax=4G`:

- `bash scripts/lint-legal-registers.sh` (rejects unresolved placeholders; checks that pointers resolve)
- `bash scripts/check-pa-22.sh`
- `bash scripts/check-tom4-rls-posture.sh`
- `node_modules/.bin/markdownlint --config .markdownlint.json knowledge-base/legal/article-30-register.md`

Left to CI:

- The unit suites of the three scripts above.
- `scripts/lint-art30-reverification.sh` in `pr-quality-guards.yml`: no watched path is in this diff, so it does nothing.
- `apps/web-platform/test/legal-doc-consistency.test.ts` and `apps/web-platform/test/seo-config-rules.test.ts`.
- `tests/scripts/argv-bearer-sweep`: `scripts/lib/test-affected-paths.sh` lists the register among its inputs, so this
  diff selects it.
- For the runbook: `infra-validation.yml` lists it, so that workflow runs, but no Terraform plan does (its plan job covers
  only roots with a changed file under `infra`). `apps/web-platform/test/infra/registry-clientip-not-rfc1918-alert.test.sh`
  and `scripts/followthroughs/registry-clientip-alert-7530.test.sh` read text the edit does not touch.

The source and cluster parity step in `validate-vector-config.yml` also reads the register, but its `paths:` filter does
not include the register, so it does not run here. The edit removes no text, so its two strings stay.

No new test or guard. The CLO ruled that one would be wrong: the old name must stay as history, so a ban on the string
would fail on correct text.

## Follow-ups (not in this PR)

This planning phase writes nothing to GitHub, so the parent session files them.

1. **Transfer memo, own issue, linked to #14053, needed before Gate 3 and before the memo goes to counsel.**
   `knowledge-base/legal/audits/2026-12-15-cloudflare-factory-tia-controller-memo.md` flow leg 7 lists Better Stack as
   `Better Stack s.r.o. (CZ / EU)` and "Intra-EU". Register PA-42 (e) says the same telemetry engages Chapter V, so the
   memo never assesses Better Stack as a US importer. It needs a transfer assessment, not only a name change. No
   present harm: PA-42 is not live for personal data. The counsel brief
   `knowledge-base/legal/drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md` lists the memo as ready for review.
2. **Low priority, comment on #14460.** Stale wording that gives the wrong entity name, status, transfer basis or location. One item
   is on public pages.
   - Register PA-8 (g), line 209: one bracket for three statements: the DPA "remains **NOT EXECUTED**", it "remains
     PENDING (#7529)", and "intra-EU per §(e), Chapter V not engaged".
   - Register line 474 (Hetzner mapping row, note of 2026-07-24): "A separate Better Stack log-ingest cluster in
     `eu-fsn-3` (Falkenstein)". The German locality was withdrawn on 2026-09-04 (#7772).
     `knowledge-base/legal/compliance-posture.md` line 212 says the same and needs the same marker.
   - `knowledge-base/legal/audits/2026-08-counsel-review-7440.md` line 21: a re-evaluation trigger still waits for
     "Execution of the Better Stack s.r.o. Vendor DPA (currently PENDING)", which row 479 records as done.
   - `knowledge-base/legal/audits/2026-09-04-betterstack-source-split-7772.md` lines 61-62 and 181-192: the transfer
     reasoning rests on "Better Stack s.r.o. is established in the Czech Republic (EEA)", and the open items still ask for
     the DPA and put the Chapter V question to counsel. Both were settled on 2026-12-16. It needs a forward marker.
   - `knowledge-base/legal/audits/2026-10-15-dpia-screening-addendum-egress-audit-rollup.md` line 196: a draft for counsel
     that says "Better Stack s.r.o. is its processor under PA-8".
   - `knowledge-base/finance/cost-model.md` line 104, `knowledge-base/product/roadmap.md` lines 32 and 375 and
     `knowledge-base/product/business-validation.md` line 32: they still list the Better Stack DPA (#7529) as outstanding.
     Mark it as met on 2026-12-16; do not delete it.
   - `knowledge-base/legal/audits/2026-08-counsel-review-7440.md` lines 159-160: "intra-EU (CZ controller)" is superseded; the
     marker for line 21 can cover it.
   - `knowledge-base/legal/audits/2026-09-07-clo-attestation-7786-off-host-log-claims.md` line 30: the trigger was met on
     2026-12-16 and nothing records it. Append that it fired, and re-check limbs 1 and 2 of its conclusion.
   - `apps/web-platform/infra/vector.toml` line 955 and `apps/web-platform/infra/zot-registry.tf` line 118: comments that
     call `eu-fsn-3` a Falkenstein cluster. Fix each with the next edit of its file, because a PR that touches this root
     starts a Terraform plan.
   - Public pages: the note of 2026-09-07 in `docs/legal/data-protection-disclosure.md` (line 26),
     `docs/legal/gdpr-policy.md` (27) and `docs/legal/privacy-policy.md` (25), and in their three mirrors, says "that
     instrument is not executed, so that incorporation is retracted". Each page gives the current status elsewhere. That PR
     also updates `LEGAL_DOC_SHAS`, and first checks that the Better Stack entry on the pages has not changed. The CLO's
     text to append: "**[Superseded December 16, 2026 (#7529, #7825), as to "that instrument is not executed" and the
     retraction that rests on it (a sentence added to this note on October 19, 2026):** the Better Stack DPA is
     auto-incorporated through Better Stack's Terms of Service, and it provides for the EU Standard Contractual Clauses as
     the fallback to the EU-US Data Privacy Framework. The Better Stack entry in this document gives the current status and
     transfer basis.**]**"
   - `knowledge-base/engineering/architecture/decisions/ADR-198-baking-the-better-stack-ingest-token-into-git-data-user-data.md`
     lines 277-278. The CLO's text to append: "**[Superseded 2026-12-16 (#7529, #7825), as to "Chapter V is not engaged:
     both sinks are EU-resident", for Better Stack only:** log storage is in Europe, but the contracting entity is
     `Better Stack, Inc.` (Delaware, United States), so Chapter V applies, under the EU-US DPF with EU SCCs as
     fallback.**]**"

One live runbook, `knowledge-base/engineering/operations/runbooks/registry-clientip-rfc1918-7530.md`, is corrected in
this PR, and so are two lines of the counsel pack. The verdict on every other mention, the searched scope and the kinds
of mention left out are in
`knowledge-base/project/specs/feat-one-shot-14460-art30-better-stack-entity/decision-challenges.md`.

## Open Code-Review Overlap

None.

## Domain Review

**Domains relevant:** Legal

### Legal

**Status:** reviewed (CLO agent, 2026-12-27)
**Assessment:** approved with the text above. No notice, `TC_VERSION` bump, register date bump, compliance-posture row,
breach entry or new check is needed.

## Research Insights

- **Premise check:** #14460 is open; #7529 and #7825 are closed; #14442 merged 2026-12-21. The nine lines and their
  counts match the task. The collision check names #14783 (this PR) and #14742 (a separate branch, not touched).
- **Properties wanted:** a reader of any cell learns the current entity from that cell; the earlier wording stays
  readable; nothing suggests a new recipient.
- **Cut list:** a lint that bans the old name (would fail on correct text); a bracket in PA-8 (d) (already covered).
- **Learning applied:** `knowledge-base/project/learnings/2026-12-16-vendor-invoice-entity-check-and-append-only-dpa-status.md`:
  sweep every sibling mention, append and never delete.
- **Dry run:** the six edits were applied to a scratch copy. Six lines changed, the original wording was intact, the old
  name went from 15 to 21 occurrences (each bracket quotes it once), and markdownlint passed.
- **Release effect:** no path under `apps/*/infra`, so no terraform plan starts.

## Scope Check

### Ask Mapping

| # | Ask in the planning brief (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "one dated Superseded bracket per cell pointing at the Vendor / Sub-Processor Mapping row" | B1 to B6 | mapped; PA-8 (d) descoped — justification: the CLO ruled its existing note already meets this |
| 2 | "keeping the original wording as the record" | B1 to B6, text check | mapped |
| 3 | "do not widen this PR to public legal pages [...] record it as a follow-up in the plan rather than editing it" | Follow-ups | mapped: no public page is edited; the runbook is not one |
| 4 | "find which existing tests or lints read the register" | Verification | mapped |

### Plan-Item Provenance

| Plan item | Brief words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| B1 to B6 | asks 1–2 | asked |
| Stale words beside the name (DPA status, "CZ", storage region) in B1, B2, B4, B6 | — | inferred — justification: the CLO ruled that correcting only the name would leave the words next to it looking confirmed |
| Runbook bullet | — | inferred — justification: review found it and the CLO ruled it in (L11), because it told readers to write the wrong name and status into legal records |
| Counsel pack, two lines | — | inferred — justification: a review-time search on the old location found them and the CLO ruled them in (L11), because the pack is marked ready to send |
| Learning and its one-line planning rule | — | inferred — justification: the pipeline's compound step records what the review found |
| Text check | ask 2 | asked |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base`, `plugins/soleur`
- Planned files: 5 (register, runbook, counsel pack, learning, planning rule), plus the plan and spec files | Estimated changed lines: about 60
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] The text check prints `changed 6 old-name 15 -> 21` and exits 0. This proves that each bracket is the ruled text for
      its cell, that no original wording changed, and that no line was added or removed. (`changed` is always 6. If
      `main` changed the count of the old name, the first count moves and the second must be six higher.)
- [x] The changed lines are PA-8 (c), PA-8 (e), the PA-8 2026-10-15 amendment, PA-31 (d), PA-36 (d) and PA-39 (d).
- [ ] The four local checks pass, and the required CI checks are green on the pushed head.
- [x] The diff touches only the register, the runbook and the counsel pack named under Files to Edit, the learning and its rule, this plan, the branch's spec directory, and any index the pipeline generates.
- [x] The PR body says `Ref #14460`, has no closing keyword for it, and explains why there are six brackets, not seven.
- [x] Follow-up 1 has its own issue linked to #14053 (#14785), and follow-up 2 is recorded on #14460 (comment 8114197835).
