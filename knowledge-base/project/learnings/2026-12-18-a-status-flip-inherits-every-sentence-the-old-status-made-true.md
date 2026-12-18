---
title: A status flip inherits every sentence the old status made true
date: 2026-12-18
category: workflow-issues
module: knowledge-base/legal, knowledge-base/engineering/architecture/decisions
tags: [append-only, status-flip, claim-sweep, legal-record, evidence-anchor]
issues: ["#12867", "#14359", "#10136", "#14368"]
---

# Learning: a status flip inherits every sentence the old status made true

## Problem

PR #14359 changed four ADR-327 addenda from "adopting" to "live" after the bastion became the second tunnel connector (C-b, 2026-12-17). It also recorded that the #10136 zot accepted risk is void, because it counted five servers and the bastion is a sixth. Review found 26 findings. None was in the flips themselves. Most were in sentences the flips had made false or that the new text copied without checking:

- The new #10136 addendum said the bastion now carries "the read-only pull credential". It copied that wording from the 2026-11-05 record. But link (2) is the live registry-**push** path (`tunnel.tf` "LIVE registry-push path"; the bridge runs `docker login` with `ZOT_PUSH_*`). So the write-scoped push credential crosses the cleartext leg (security S-1).
- Several places still assumed the old state: ADR-331, ADR-343, two workflow step summaries ("no role until step 3"), the M4 bullet, and three ADR-327 premises ("acceptable while nothing dials the bastion"). None was marked, because the sweep followed the files the plan named, not the claim.
- A `FIRED` marker went on the end of a trigger list, so it attached to the TLS clause and not to the server-count clause that actually fired (GH-4).
- A Status header cited "tail proven 2026-12-17", but the only source was a CTO agent's read that nothing durable held (GH-2).
- A template `<D>` stood for both the edit date and the ruling date (S3).

## Solution

- Every correction stayed append-only. Each got a `> **Superseded 2026-12-18 (#12867), as to "<quoted words>":**` marker. ADR-327 obligations got "(Discharged …)" parentheticals. In the PR's own new text, the wording was corrected directly.
- Technical forks went to the CTO agent and legal-record wording went to the CLO agent, in one batched spawn each. The rulings are in `decision-challenges.md` § Review rulings.
- The J-log read was run again (read-only) and posted to #12867 (comment 7826482317), so the Status line now cites a durable ID.
- The census fields were checked against run 50144948389's log, which confirmed them; no edit was needed.
- The `FIRED` marker now sits on the clause it describes: "joins the network (FIRED 2026-11-28: …)".

## Key Insight

When a status changes, the claim to sweep is "nothing uses X yet", not "X is adopting". Grep for the old state's consequences ("nothing dials", "no role until", "keeps its accepted exception", "expiring <date>", "read-only credential") across the whole repo, then decide each hit. A file list from the plan cannot see a twin in a workflow summary or in another ADR.

A sentence copied from an older record carries that record's blind spots. Before re-stating what a link carries, read the code path that uses it (who logs in with which credential), not the record that described it.

An annotation belongs to the clause it qualifies. Appending to the end of a list attaches it to the last item.

## Session Errors

1. **Plan `model.c4` line hints were stale.** Recovery: anchors were reconciled in the plan. **Prevention:** cite content anchors, not line numbers (`cq-cite-content-anchor-not-line-number`).
2. **`decision-challenges.md` failed the technical-ruling gate on 3 rows.** Recovery: the rows were fixed and the gate passed. **Prevention:** run the gate before committing the first draft.
3. **deepen-plan Phase 4.7 observability block was wrong for a `scripts/` ledger path.** Recovery: the section was rewritten. **Prevention:** none beyond the existing gate, which caught it.
4. **The worktree-creation call timed out and went to the background.** Recovery: it completed. **Prevention:** one-off.
5. **Plan AC8, AC10 and AC11 measured the wrong thing.** AC11 counted column-0 markers, but the markers are indented inside list items. Recovery: corrected at work, and AC11 again at review. **Prevention:** run every AC command against the finished tree before ticking it. An indent-tolerant pattern (`^ *> `) is the right shape for a marker count.
6. **The issue hook rejected the #14368 body for lacking a `Mandated-By:` line.** Recovery: the line was added. **Prevention:** the hook already enforces this.
7. **The addendum inherited "read-only pull credential" from the 2026-11-05 record (S-1).** Recovery: CLO ruling, corrected wording, a marker and a ledger fix. **Prevention:** before re-stating what a connection carries, grep the code that authenticates on it.
8. **The `<D>` template conflated edit date and ruling date (S3).** Recovery: the dates were corrected. **Prevention:** a ruling citation carries the ruling's own date, read from the ruling file.
9. **The `FIRED` marker was attached to the wrong clause (GH-4).** Recovery: it was moved. **Prevention:** insert an annotation directly after the clause it qualifies.
10. **The status-flip sweep was keyed on files, not on the claim (S-4, PAT-1, PAT-3, Q7).** Recovery: append-only markers, each under a ruling. **Prevention:** sweep the old state's consequences repo-wide (see Key Insight). The rule is already in `work` ("PROPAGATED IS A MEASUREMENT"); this is a recurrence.
11. **A Status header rested on an agent read with no durable anchor (GH-2).** Recovery: the read was re-run and posted to the issue. **Prevention:** post an agent-performed read to the tracking issue before citing it in a dated record.
12. **My own `timeout 280` cut a test suite off at rc=124.** Recovery: the affected gate was run with no cap. **Prevention:** never wrap a suite in a timeout shorter than its known runtime, and read `RC=` rather than the tail.
13. **The local affected gate ran out of its 2400 s budget under sibling-suite contention.** Recovery: CI is the verdict. **Prevention:** existing contention banner; recurring infrastructure, already tracked by the runner.

## Tags

category: workflow-issues
module: legal records, ADRs
